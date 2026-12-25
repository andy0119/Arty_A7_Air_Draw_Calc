`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_gate : 只從腳位觀察整顆晶片，原始碼和合成後的電路 (netlist) 跑同一套，結果要相同
//   用法: python tools/gate_test.py
//   情境: BTN3 換到算術模式，按住 BTN0，相機送入 4 張影像 (筆尖沿著「7」移動)，放開後自動辨識；
//         再按住 BTN0 畫一條線，然後從 HDMI 腳位解碼第二張畫面 (有算式 7、筆跡、游標、相機影像)，存成 frame.ppm
//   合成後的電路模擬得很慢，所以 MS_CYC = 100 (介面的時間縮短成 1/1000)，影像只送筆尖附近的範圍，
//   而且畫面的內容決定之後就停掉系統時脈，只留顯示用的時脈
// ---------------------------------------------------------------------------
module tb_gate;
    reg clk = 0;  always #5 clk = ~clk;
    reg pclk = 0, pon = 1; always #10 if (pon || pclk) pclk = ~pclk;
    reg vs = 0, hr = 0; reg [7:0] d = 0; reg [3:0] btn = 0;
    wire [3:0] led; wire [7:0] jc, jb; wire [2:0] l0, l1, l2, l3; wire txd;
    assign jc[1] = pon ? pclk : 1'bz; assign jc[2] = pon ? hr : 1'bz; assign jc[6] = pon ? vs : 1'bz;
    pullup (jc[3]); pullup (jc[7]); pulldown (jc[0]); pulldown (jc[1]); pulldown (jc[2]); pulldown (jc[4]); pulldown (jc[5]); pulldown (jc[6]);
    top
`ifndef NETLIST
        #(.MS_CYC(100))
`endif
        dut (.clk100(clk), .ck_rst_n(1'b1), .btn(btn), .sw(4'b0001), .led(led),
        .led0_r(l0[2]), .led0_g(l0[1]), .led0_b(l0[0]), .led1_r(l1[2]), .led1_g(l1[1]), .led1_b(l1[0]),
        .led2_r(l2[2]), .led2_g(l2[1]), .led2_b(l2[0]), .led3_r(l3[2]), .led3_g(l3[1]), .led3_b(l3[0]), .uart_txd(txd),
        .jc(jc), .jd({d[0], d[2], d[4], d[6], d[1], d[3], d[5], d[7]}), .jb(jb));

    // FPGA 的記憶體開機時是 0；原始碼模擬時是未知值，要自己清掉，才能和合成後的電路比較
`ifndef NETLIST
    genvar g;
    generate for (g = 0; g < 75; g = g + 1) begin : g_zero
        integer a; initial for (a = 0; a < 2048; a = a + 1) dut.u_fb.g_bank[g].g_ram.mem[a] = 18'd0;
    end endgenerate
`endif

    // ---- 相機: 每列只送前 COLS 點；ROW0 之前每列只送 2 點，ROW1 之後不送
    localparam integer COLS = 184, ROW0 = 80, ROW1 = 204;
    reg [15:0] cam [0:307199]; integer i, j, k;
    task frame;
        begin
            @(negedge pclk) vs = 1; repeat (200) @(negedge pclk); vs = 0; repeat (50) @(negedge pclk);
            for (j = 0; j < ROW1; j = j + 1) begin
                for (i = 0; i < (j < ROW0 ? 2 : COLS); i = i + 1) begin
                    @(negedge pclk) begin hr = 1; d = cam[j*640 + i][15:8]; end
                    @(negedge pclk) d = cam[j*640 + i][7:0];
                end
                @(negedge pclk) hr = 0; repeat (15) @(negedge pclk);
            end
        end
    endtask

    // ---- 螢幕: 和真的螢幕一樣，用 TMDS 時脈線對齊，每個時脈收 10 個位元 (每位元 4 ns)
    //   第一張畫面送完之後的 vsync 才算，接著收下一張。(合成後的電路剛開機時同步訊號是 0，看起來也像 vsync)
    localparam [9:0] C0 = 10'b1101010100, C1 = 10'b0010101011, C2 = 10'b0101010100, C3 = 10'b1010101011;
    reg [9:0] w0, w1, w2, wc; reg a, on = 0; integer b, n = 0, first = 0, bad = 0, pair = 0, unk = 0;
    reg [23:0] img [0:307199];
    function [7:0] dec(input [9:0] s);
        reg [7:0] q; begin q = s[7:0] ^ {8{s[9]}}; dec = {q[7:1] ^ q[6:0] ^ {7{~s[8]}}, q[0]}; end
    endfunction
    always @(posedge jb[3]) begin
        for (b = 0; b < 10; b = b + 1) begin
            if (b == 0) #2; else #4;
            w0[b] = jb[2]; w1[b] = jb[1]; w2[b] = jb[0]; wc[b] = jb[3]; if (jb[7:4] !== ~jb[3:0]) pair = pair + 1;
        end
        a = (w0 !== C0 && w0 !== C1 && w0 !== C2 && w0 !== C3);
        if (wc !== 10'b0000011111) bad = bad + 1;
        else if (w0 === C0 || w0 === C1) on = (first > 300_000);   // vsync (低電位)
        else if (a && !on) first = first + 1;
        else if (a && n < 307200) begin img[n] = {dec(w2), dec(w1), dec(w0)}; n = n + 1; if (^img[n-1] === 1'bx) unk = unk + 1; end
    end

    integer errors = 0, f, to; reg [11:0] o;
    task chk(input [8*36-1:0] name, input integer got, input integer exp);
        if (got !== exp) begin errors = errors + 1; $display("FAIL %0s: got %0d, expected %0d", name, got, exp); end
        else $display("ok   %0s = %0d", name, got);
    endtask
    task leds; begin o = 0; repeat (32) @(posedge clk) o = o | {l0, l1, l2, l3}; end endtask
    task show(input integer c);
        begin
            case (c) 0: $readmemh("cam0.hex", cam); 1: $readmemh("cam1.hex", cam); 2: $readmemh("cam2.hex", cam); default: $readmemh("cam3.hex", cam); endcase
            frame; $display("     frame %0d sent at %0t", c, $time);
        end
    endtask
    initial begin
        #1_000_000 btn = 4'b1000; #50_000 btn = 0; #50_000 btn = 4'b0001; #50_000 ;
        for (k = 0; k < 4; k = k + 1) begin show(k); if (k > 0) begin leds; chk("drawing: LD2 green", o[5:3], 3'b010); end end
        @(negedge pclk) vs = 1; repeat (200) @(negedge pclk); vs = 0; #50_000 btn = 0;
        // 提筆 1 秒 (縮短成 1 ms) 後辨識，沒把握時再多等 1 秒
        to = 0; while (led !== 4'd7 && to < 500) begin #10_000 to = to + 1; end
        chk("LD4-7 = digit", led, 7); $display("     recognised at %0t", $time);
        leds; chk("LD3 (arithmetic)", o[2:0], 3'b011);
        // 再畫一條線，按著不放，讓筆跡留在畫面上
        btn = 4'b0001; show(0); show(1);
        @(negedge pclk) vs = 1; repeat (200) @(negedge pclk); vs = 0; #200_000 pon = 0; leds; chk("drawing again: LD2 green", o[5:3], 3'b010);
        // 顯示電路在第一張畫面的第 476 列 (15.23 ms) 來要資料，480 列 (15.36 ms) 開始使用；這段時間以外不需要系統時脈
        chk("ready before the picture", $time < 15_100_000, 1);
        if (errors != 0) begin $display("FAILED with %0d errors", errors); $finish; end
        @(negedge clk) #1 force dut.u_clk.clk_sys = 1'b0;
        #(15_150_000 - $time) @(negedge clk) #1 release dut.u_clk.clk_sys;
        #350_000 @(negedge clk) #1 force dut.u_clk.clk_sys = 1'b0;
        wait (n == 307200); $display("     second picture done at %0t, clock pattern errors before lock: %0d", $time, bad);
        chk("differential errors", pair, 0); chk("unknown pixels", unk, 0);
        f = $fopen("frame.ppm", "wb"); $fwrite(f, "P6\n640 480\n255\n");
        for (i = 0; i < 307200; i = i + 1) $fwrite(f, "%c%c%c", img[i][23:16], img[i][15:8], img[i][7:0]);
        $fclose(f);
        if (errors == 0) $display("PASS"); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
