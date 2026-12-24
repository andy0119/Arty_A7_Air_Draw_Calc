`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_cam_init : 相機開機流程，OV5640 模型直接接在 JC 腳位上
//   1. 沒插相機: LD0 變紅，持續重試
//   2. 以兩種腳位接法插上: 自動判斷接法，讀到晶片 ID，暫存器表的每一筆都照順序寫對
//   3. 設定模式按 BTN3: 重新初始化
//   4. 初始化後 3 秒沒有影像: 自動重新初始化
//   系統時脈以 1 MHz 計算 (SCCB 每 1/4 位元 5 個時脈)
// ---------------------------------------------------------------------------
module tb_cam_init;
    `include "ov5640_regs.vh"
    reg clk = 0; always #5 clk = ~clk;
    reg [3:0] btn = 0, sw = 0; wire [7:0] jc; wire [2:0] l0;
    top #(.SYS_HZ(1_000_000), .BAUD(100_000)) dut (.clk100(clk), .ck_rst_n(1'b1), .btn(btn), .sw(sw), .led(),
        .led0_r(l0[2]), .led0_g(l0[1]), .led0_b(l0[0]), .led1_r(), .led1_g(), .led1_b(), .led2_r(), .led2_g(), .led2_b(),
        .led3_r(), .led3_g(), .led3_b(), .uart_txd(), .jc(jc), .jd(8'd0), .jb());
    pullup (jc[3]); pullup (jc[7]); pulldown (jc[1]); pulldown (jc[2]); pulldown (jc[5]); pulldown (jc[6]);

    // ---------------------------------------------------------------- OV5640 (只有 SCCB)
    //   plug: 0 = 沒插, 1 = map 0 (SCL = JC4, SDA = JC10), 2 = map 1 (上下排對調)
    integer plug = 0; reg oe = 0;
    wire scl = (plug == 1) ? jc[3] : (plug == 2) ? jc[7] : 1'b1;
    wire sda = (plug == 1) ? jc[7] : (plug == 2) ? jc[3] : 1'b1;
    assign jc[7] = (plug == 1 && oe) ? 1'b0 : 1'bz;
    assign jc[3] = (plug == 2 && oe) ? 1'b0 : 1'bz;
    reg [7:0] sh = 0, out = 0; reg [15:0] ad = 0; integer bn = 0, by = 0, nw = 0, idx = 0, bad = 0, runs = 0; reg act = 0, rd = 0;
    always @(negedge sda) if (scl === 1'b1) begin act = 1; bn = 0; by = 0; rd = 0; oe = 0; end          // START
    always @(posedge sda) if (scl === 1'b1) begin act = 0; oe = 0; end                                  // STOP
    always @(posedge scl) if (act && bn < 8) begin if (!rd) sh = {sh[6:0], sda}; bn = bn + 1; end else if (act) bn = 9;
    always @(negedge scl) if (act) begin
        if (bn == 8 && !rd) begin                                   // 收滿一個 byte -> ACK
            oe = (by != 0) || (sh[7:1] == 7'h3C);
            case (by)
                1: ad[15:8] = sh; 2: ad[7:0] = sh;
                3: begin                                            // 寫入暫存器: 和暫存器表逐筆比對
                    nw = nw + 1;
                    while (reg_rom(idx) >> 8 == 16'hFFFF) idx = idx + 1;
                    if ({ad, sh} !== reg_rom(idx)) begin bad = bad + 1; $display("FAIL write %0d: %h, expected %h", nw, {ad, sh}, reg_rom(idx)); end
                    idx = idx + 1;
                end
            endcase
        end else if (bn == 8) oe = 0;                               // 讀取: 主控端回 NACK
        else if (bn == 9) begin
            bn = 0; oe = 0; by = by + 1;
            if (by == 1 && sh[0]) begin rd = 1; out = (ad == 16'h300A) ? 8'h56 : (ad == 16'h300B) ? 8'h40 : 8'h00; end
            if (rd && by == 1) begin oe = ~out[7]; out = out << 1; end
        end else if (rd) begin oe = ~out[7]; out = out << 1; end
    end

    integer errors = 0, i, n_reg = 0; reg [2:0] o;
    task chk(input [8*36-1:0] name, input integer got, input integer exp);
        if (got !== exp) begin errors = errors + 1; $display("FAIL %0s: got %0d, expected %0d", name, got, exp); end
        else $display("ok   %0s = %0d", name, got);
    endtask
    task led0; begin o = 0; repeat (32) @(posedge clk) o = o | l0; end endtask
    task inited(input integer map, input [2:0] led);                // 等初始化完成並檢查
        begin
            wait (!dut.init_done); wait (dut.init_done); repeat (20) @(posedge clk);
            chk("chip id", dut.chip_id, 16'h5640); chk("pin map", dut.map_sel, map); chk("SCCB errors", dut.sccb_err, 0);
            chk("registers written", nw, n_reg); chk("wrong writes", bad, 0); led0; chk("LD0 (R G B)", o, led);
            nw = 0; idx = 0;
        end
    endtask
    initial begin
        for (i = 0; i < REG_COUNT; i = i + 1) if (reg_rom(i) >> 8 != 16'hFFFF) n_reg = n_reg + 1;
        repeat (30_000) @(posedge clk); led0; chk("starting: LD0 (R G B)", o, 3'b001);
        wait (dut.id_tries >= 4); repeat (20) @(posedge clk); led0; chk("no camera: LD0 (R G B)", o, 3'b100);
        plug = 2; $display("--- plugged in, map 1"); inited(1, 3'b010);
        sw = 4'b1000; repeat (100) @(posedge clk); btn = 4'b1000; repeat (15_000) @(posedge clk); btn = 0;
        chk("BTN3 restarts the camera", dut.init_done, 0); plug = 1; $display("--- plugged in, map 0"); inited(0, 3'b010);
        sw = 0; dut.sig_cnt = 28'd999_990; repeat (200) @(posedge clk); led0; chk("no picture: LD0 (R G B)", o, 3'b100);
        dut.retry_cnt = 29'd2_990_000; $display("--- no picture for 3 s"); inited(0, 3'b100);      // 還沒收到影像，維持紅燈
        if (errors == 0) $display("PASS"); else $display("FAILED with %0d errors", errors);
        $finish;
    end
    initial begin #60_000_000 $display("FAIL timeout"); $finish; end
endmodule
