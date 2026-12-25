`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_camera : 整顆 top + 相機模型 (ov5640_model)，從上電開始跑到看見色筆
//   SYS_HZ 設成 1/100，讓毫秒等待縮短 100 倍；SCCB 也跟著快 100 倍
//   檢查: 兩種插法都能找到相機、暫存器一個都不漏、偶爾沒有 ACK 會重試、重新初始化隨時打斷都能恢復、
//         相機瞬間斷電後會自己恢復、FPGA 與相機不會同時驅動同一支腳 (對撞)、晶片溫度送到畫面
//   part.txt 寫 0..5 選擇其中一部分 (見 tools/run_tests.py)
//   相機模型與測試項目沿用 ARTY_A7_shape_color_distance_estimation 專題
// ---------------------------------------------------------------------------
module tb_camera;
    reg clk = 0; always #5 clk = ~clk;
    reg  ori = 0, plug = 1, power = 1; reg [9:0] nack = 0; reg [3:0] btn = 0, sw = 4'b1000;      // SW3 = 設定模式，BTN3 = 重新初始化
    wire [7:0] jc, jd; wire [2:0] l0;
    wire cp, ch, cv, sl; wire [7:0] cd;
    wire on = plug && power;
    // 插法: ori = 1 時上下兩排對調 (索引 ^ 4)
    genvar g;
    wire [7:0] cam_jc = {1'bz, cv, 1'bz, 1'bz, 1'bz, ch, cp, 1'bz};           // 相機驅動的 jc (SDA 另外處理)
    wire [7:0] cam_jd = {cd[0], cd[2], cd[4], cd[6], cd[1], cd[3], cd[5], cd[7]};
    generate for (g = 0; g < 8; g = g + 1) begin : g_p
        assign jc[g] = !on ? 1'bz : ori ? cam_jc[g ^ 4] : cam_jc[g];
        assign jd[g] = !on ? 1'bz : ori ? cam_jd[g ^ 4] : cam_jd[g];
    end endgenerate
    assign jc[7] = (on && !ori && sl) ? 1'b0 : 1'bz;
    assign jc[3] = (on &&  ori && sl) ? 1'b0 : 1'bz;
    pullup (jc[3]); pullup (jc[7]); pulldown (jc[0]); pulldown (jc[4]);
    ov5640_model cam (.power(on), .nack_pm(nack), .xclk(ori ? jc[1] : jc[5]), .scl(ori ? jc[7] : jc[3]), .sda(ori ? jc[3] : jc[7]),
                      .sda_low(sl), .pclk(cp), .href(ch), .vsync(cv), .d(cd));
    top #(.SYS_HZ(1_000_000), .BAUD(100_000), .COLOR_INIT(2'd0)) dut (.clk100(clk), .ck_rst_n(1'b1), .btn(btn), .sw(sw), .led(),      // 追蹤紅色
        .led0_r(l0[2]), .led0_g(l0[1]), .led0_b(l0[0]), .led1_r(), .led1_g(), .led1_b(), .led2_r(), .led2_g(), .led2_b(),
        .led3_r(), .led3_g(), .led3_b(), .uart_txd(), .jc(jc), .jd(jd), .jb());

    // 對撞: 兩邊同時驅動同一支腳而且電位不同 -> x
    real t_hit = 0.0; integer q;
    always @(posedge clk) #1 for (q = 0; q < 8; q = q + 1) if (jc[q] === 1'bx) t_hit = t_hit + 10.0;
    // XCLK 輸出的時間 (兩支腳合計)
    integer nxe = 0;
    always @(posedge clk) if ((jc[5] !== 1'bz && !(on && ori)) || (jc[1] !== 1'bz && !(on && !ori))) nxe = nxe + 1;

    `include "ov5640_regs.vh"
    integer errors = 0, i, k, w0, bad, n0, part, f;
    task chk(input [8*36-1:0] name, input integer got, input integer lo, input integer hi);
        if (^got === 1'bx || got < lo || got > hi) begin errors = errors + 1; $display("FAIL %0s: got %0d, expected %0d..%0d", name, got, lo, hi); end
        else $display("ok   %0s = %0d", name, got);
    endtask
    integer to; reg xc = 0;
    always #20 xc = ~xc;
    initial force dut.clk_xclk = xc;                               // stubs_display 的時脈產生器沒有 XCLK
    task wait_init(input integer us); begin to = 0; while (!dut.init_done && to < us) begin #1000 to = to + 1; end chk("init done", dut.init_done, 1, 1); end endtask
    reg [2:0] o; task led0; begin o = 0; repeat (32) @(posedge clk) o = o | l0; end endtask
    // 模型的畫面: 灰底，紅色方塊的中心在 (222.5, 52.5)
    task wait_pen(input integer us);
        begin
            to = 0; while (dut.dv !== 1'b1 && to < us) begin #1000 to = to + 1; end repeat (20) @(posedge clk);
            chk("red pen seen", dut.dv, 1, 1); chk("  x", dut.tx, 221, 224); chk("  y", dut.ty, 51, 54);
            repeat (3) @(posedge dut.res_new); chk("  still seen", dut.dv, 1, 1); led0; chk("LD0 (R G B)", o, 3'b010, 3'b010);
        end
    endtask
    // 相機收到的暫存器和表格比對 (不含延遲項)；w0 = 從第幾筆寫入開始
    task table_ok; begin
        bad = 0; k = w0;
        for (i = 0; i < REG_COUNT; i = i + 1) if (reg_rom(i) >> 8 != 16'hFFFF) begin
            if (cam.log[k] !== reg_rom(i)) begin bad = bad + 1; if (bad < 6) $display("     write %0d: got %h, expected %h", k, cam.log[k], reg_rom(i)); end
            k = k + 1;
        end
        chk("registers wrong or missing", bad, 0, 0); chk("number of writes", cam.n_wr - w0, k - w0, k - w0);
    end endtask
    task press; begin btn[3] = 1; #250_000 btn[3] = 0; #250_000 ; end endtask
    function last_of(input integer e); integer m; begin last_of = 1; for (m = e + 1; m < REG_COUNT; m = m + 1) if (reg_rom(m) >> 8 == reg_rom(e) >> 8) last_of = 0; end endfunction
    // 換插法: 相機斷電 + FPGA 重新開始
    task on_reset(input v); begin power = 0; ori = v; nack = 0; force dut.locked = 1'b0; #20_000 release dut.locked; t_hit = 0.0; power = 1; end endtask

    initial begin
        f = $fopen("part.txt", "r"); i = $fscanf(f, "%d", part); $fclose(f);
        case (part)
            0: begin
                $display("---- plugged one way");
                #1000 w0 = 0; wait_init(6000); chk("chip id", dut.chip_id, 16'h5640, 16'h5640); chk("pin map", dut.map_sel, 0, 0); table_ok;
                chk("starts = stops", cam.n_start - cam.n_stop, 0, 0); chk("SCCB errors", dut.sccb_err, 0, 0);
                wait_pen(12000); chk("pin conflict (ns)", t_hit, 0, 0); chk("chip temperature", dut.temp_bcd, 16'h0042, 16'h0042);
            end
            1: begin
                $display("---- re-init at random moments");
                on_reset(0); wait_init(6000);
                for (n0 = 0; n0 < 5; n0 = n0 + 1) begin press; #(600_000 + $urandom_range(900_000)); end
                press; wait_init(6000); chk("chip id", dut.chip_id, 16'h5640, 16'h5640); chk("SCCB errors", dut.sccb_err, 0, 0);
                wait_pen(12000); chk("pin conflict (ns)", t_hit, 0, 0);
            end
            2: begin
                $display("---- plugged the other way");
                on_reset(1); w0 = cam.n_wr; wait_init(6000); chk("pin map", dut.map_sel, 1, 1); table_ok; wait_pen(12000); chk("pin conflict (ns)", t_hit, 0, 0);
            end
            3: begin
                $display("---- camera loses power for a moment while running");
                on_reset(1); wait_init(6000); wait_pen(12000); power = 0; #500_000 power = 1; #100_000 w0 = cam.n_wr; to = 0;
                while (!dut.no_sig && to < 12000) begin #1000 to = to + 1; end
                chk("no signal detected", dut.no_sig, 1, 1); repeat (20) @(posedge clk); chk("pen gone", dut.vis, 0, 0); led0; chk("LD0 (R G B)", o, 3'b100, 3'b100);
                @(negedge clk) dut.retry_cnt = 29'd2_990_000;                                                 // 快轉到 3 秒
                #200_000 chk("re-init started by itself", dut.init_done, 0, 0);
                wait_init(8000); table_ok; wait_pen(12000); chk("signal back", dut.no_sig, 0, 0);
            end
            4: begin
                $display("---- 1%% of bytes not acknowledged");
                on_reset(0); nack = 10; wait_init(20000); $display("     missing ACKs: %0d", cam.n_nack); chk("some ACKs were missing", cam.n_nack, 1, 100);
                bad = 0; for (i = 0; i < REG_COUNT; i = i + 1) if (reg_rom(i) >> 8 != 16'hFFFF && last_of(i) && cam.mem[reg_rom(i) >> 8] !== (reg_rom(i) & 24'hFF)) bad = bad + 1;
                chk("registers wrong", bad, 0, 0); chk("SCCB errors", dut.sccb_err, 0, 0); nack = 0; wait_pen(12000);
                $display("---- running camera stops answering, re-init pressed");
                t_hit = 0.0; nack = 1000; press; #5_000_000 $display("     tries %0d, map %0d", dut.id_tries, dut.map_sel);
                chk("pin conflict (ns)", t_hit, 0, 0); nack = 0; wait_init(12000); wait_pen(12000);
            end
            default: begin
                $display("---- no camera, then plugged in");
                on_reset(0); plug = 0; #3_500_000 nxe = 0; #10_000_000 $display("     tries %0d", dut.id_tries); chk("XCLK driven (%)", nxe / 10000, 0, 10);
                led0; chk("LD0 (R G B)", o, 3'b100, 3'b100); plug = 1; wait_init(16000); wait_pen(12000);
            end
        endcase
        if (errors == 0) $display("PASS"); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
