`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_ui : 整顆 top 的操作測試 (需要 play.hex: python tools/gen_play.py <劇本> <資料夾>)
//   色筆位置直接送進 top (取代相機與色塊偵測，那一段由 tb_top 測)，其餘全部是真正的電路:
//   游標平滑、停留選取、下筆 / 提筆、筆刷、數字辨識、計算、文字、存圖傳輸
//   時間縮短: 1 ms = 12 個時脈。筆刷、辨識、計算在板子上都不到 1 ms，所以它們忙碌時讓計時暫停
//   顯示端與相機設定用空模組代替 (stubs_*.v)，由 tb_top、tb_cam_init 測
// ---------------------------------------------------------------------------
module tb_ui;
    localparam integer MS = 12, FRAME = MS * 200 / 3;            // 15 fps
    `include "glyph_ids.vh"
    reg clk = 0; always #5 clk = ~clk;
    reg [3:0] btn = 0, sw = 0; wire [3:0] led; wire txd; wire [7:0] jc, jb;
    pullup (jc[3]); pullup (jc[7]);
    assign jc[1] = 1'b0;
    top #(.MS_CYC(MS), .BAUD(25_000_000)) dut (.clk100(clk), .ck_rst_n(1'b1), .btn(btn), .sw(sw), .led(led),
        .led0_r(), .led0_g(), .led0_b(), .led1_r(), .led1_g(), .led1_b(), .led2_r(), .led2_g(), .led2_b(),
        .led3_r(), .led3_g(), .led3_b(), .uart_txd(txd), .jc(jc), .jd(8'd0), .jb(jb));

    wire busy = dut.eng_busy || dut.calc_busy;
    always @(busy) if (busy) force dut.u_ui.mc = 20'd0; else release dut.u_ui.mc;

    // ---- 色筆 (畫面座標 -> 相機座標: SW1 = 0 時左右相反)
    integer frames = 0, k = 0;
    reg v = 0, tg = 0; reg [11:0] cx = 0, cy = 0;
    initial begin
        force dut.r_valid = v; force dut.r_tgl = tg; force dut.r_cx2 = cx; force dut.r_cy2 = cy;
        force dut.focus_p = 14'd1234;
    end
    task cam(input vis, input integer x, input integer y);
        begin @(posedge clk); v <= vis; cx <= 2 * (639 - x); cy <= 2 * y; tg <= ~tg;
            for (k = 0; k < FRAME; k = busy ? k : k + 1) @(posedge clk);
`ifdef TRACE
            $display("T %0d in %0d %0d cur %0d %0d pen %0d hold %0d armed %0d idle %0d ink %0d", frames, x, y, dut.cur_x, dut.cur_y, dut.pen, dut.u_ui.hold, dut.u_ui.armed, dut.u_ui.idle, dut.ink);
`endif
        end
    endtask

    // ---- 收序列埠 (DIV = 4)
    integer fu; initial fu = $fopen("uart.hex", "w");
    integer nrx = 0, nimg = 0, ndig = 0; reg [7:0] rb; reg [39:0] hd = 0; integer bi, ip = -1; reg [1:0] rx [0:76799];
    always begin
        @(negedge txd); #60;
        for (bi = 0; bi < 8; bi = bi + 1) begin rb[bi] = txd; #40; end
        nrx = nrx + 1; hd = {hd[31:0], rb}; $fwrite(fu, "%02x\n", rb);
        if (ip >= 0) begin
            for (bi = 0; bi < 4; bi = bi + 1) rx[ip*4 + bi] = rb[(3-bi)*2 +: 2];
            ip = ip + 1; if (ip == 19200) begin nimg = nimg + 1; ip = -1; end
        end else if (hd == {8'h55, 8'hAA, "IMG"}) ip = 0;
        else if (hd == {8'h55, 8'hAA, "DIG"}) ndig = ndig + 1;
    end


    // ---- 讀回畫面文字
    function automatic [7:0] ch(input [7:0] c);
        case (c[7:1])
            H_ADD: ch = "+"; H_SUB: ch = "-"; H_MUL: ch = "*"; H_DIV: ch = "/"; H_EQ: ch = "="; H_DOT: ch = "."; BLANK: ch = 0;
            default: ch = (c[7:1] < 10 && !c[0]) ? "0" + c[7:1] : "#";
        endcase
    endfunction
    function automatic [191:0] str(input [191:0] t);
        integer n; begin str = 0; for (n = 0; n < 24; n = n + 1) if (ch(t[n*8 +: 8]) != 0) str = {str[183:0], ch(t[n*8 +: 8])}; end
    endfunction

    reg [1:0] keep [0:76799];
    function [1:0] cv(input integer k); cv = dut.u_cur.mem[k] ? dut.dval : dut.u_doodle.mem[k]; endfunction      // 塗鴉畫布 + 還可以復原的那一筆
    reg [31:0] pl [0:65535]; integer p = 0, i, j, n, f, errors = 0, checks = 0;
    reg [191:0] e1, e2; reg [8*20-1:0] fn; integer lx = 320, ly = 240;
    task fail; errors = errors + 1; endtask
    always @(posedge clk) if (dut.rec_done) $display("     frame %0d: recognised %0d ok %0d tiny %0d box %0d x %0d", frames, dut.rec_digit, dut.rec_ok, dut.rec_small, dut.bx1 - dut.bx0 + 1, dut.by1 - dut.by0 + 1);
    initial begin
        $readmemh("play.hex", pl);
        repeat (2000) @(posedge clk); while (busy) @(posedge clk);  // 等開機清除畫布
        while (pl[p] != 0) case (pl[p])
            1: begin cam(1, pl[p+1], pl[p+2]); lx = pl[p+1]; ly = pl[p+2]; p = p + 3; frames = frames + 1; end
            2: begin for (i = 0; i < pl[p+1]; i = i + 1) cam(1, lx, ly); frames = frames + pl[p+1]; p = p + 2; end
            3: begin for (i = 0; i < pl[p+1]; i = i + 1) cam(0, 0, 0); frames = frames + pl[p+1]; p = p + 2; end
            4: begin btn <= pl[p+1]; repeat (30 * MS) @(posedge clk); btn <= 0; repeat (30 * MS) @(posedge clk); p = p + 2; end
            5: begin sw <= pl[p+1]; repeat (100) @(posedge clk); p = p + 2; end
            6: begin
                e1 = 0; e2 = 0; checks = checks + 1;
                for (i = 0; i < 24; i = i + 1) begin
                    if (pl[p+5+i] != 0) e1 = {e1[183:0], pl[p+5+i][7:0]};
                    if (pl[p+29+i] != 0) e2 = {e2[183:0], pl[p+29+i][7:0]};
                end
                if (dut.mode !== pl[p+1][0] || dut.color !== pl[p+2][1:0] || dut.size !== pl[p+3][1:0] || dut.msg !== pl[p+4][2:0] ||
                    str(dut.expr) !== e1 || str(dut.ans) !== e2) begin
                    fail; $display("FAIL frame %0d: mode %0d color %0d size %0d msg %0d '%0s' '%0s', expected %0d %0d %0d %0d '%0s' '%0s'", frames,
                        dut.mode, dut.color, dut.size, dut.msg, str(dut.expr), str(dut.ans), pl[p+1], pl[p+2], pl[p+3], pl[p+4], e1, e2);
                end else $display("ok   frame %0d: mode %0d color %0d size %0d msg %0d '%0s' '%0s'", frames, dut.mode, dut.color, dut.size, dut.msg, str(dut.expr), str(dut.ans));
                p = p + 53;
            end
            7: begin
                $sformat(fn, "state_%0d.hex", pl[p+1]); f = $fopen(fn, "w"); $fwrite(f, "%0108h\n", {dut.pend, dut.dval, dut.mode, dut.setup, dut.color, dut.size, dut.vis, dut.pen, dut.hold_r, dut.cell_id, dut.prog, dut.cur_x, dut.cur_y, dut.text}); $fclose(f);
                $sformat(fn, "ink_%0d.hex", pl[p+1]);
                if (dut.mode) $writememh(fn, dut.u_calc_ink.mem); else $writememh(fn, dut.u_doodle.mem);
                $sformat(fn, "cur_%0d.hex", pl[p+1]); $writememh(fn, dut.u_cur.mem);
                p = p + 2;
            end
            8: begin
                checks = checks + 1; n = 0;
                for (i = 0; i < 76800; i = i + 1) if (cv(i) == pl[p+1][1:0]) n = n + 1;
                if (pl[p+2] == 0 ? (n != 0) : (n < pl[p+2])) begin fail; $display("FAIL frame %0d: colour %0d has %0d pixels, expected %0d", frames, pl[p+1], n, pl[p+2]);
                    for (i = 0; i < 76800; i = i + 1) if (pl[p+2] == 0 && cv(i) == pl[p+1][1:0]) $write("(%0d,%0d) ", i % 320, i / 320); $write("\n"); end
                else $display("ok   frame %0d: colour %0d has %0d pixels", frames, pl[p+1], n);
                p = p + 3;
            end
            9: begin
                checks = checks + 1;
                if (({dut.stuck, dut.pen, dut.vis, led} & pl[p+1][6:0]) !== pl[p+2][6:0]) begin
                    fail; $display("FAIL frame %0d: stuck %0d pen %0d vis %0d led %b, mask %b expected %b", frames, dut.stuck, dut.pen, dut.vis, led, pl[p+1][6:0], pl[p+2][6:0]);
                end
                p = p + 3;
            end
            10: begin
                if (pl[p+1] == 0) for (i = 0; i < 76800; i = i + 1) keep[i] = cv(i);
                else begin
                    checks = checks + 1; n = 0;
                    for (i = 0; i < 76800; i = i + 1) if (keep[i] !== cv(i)) n = n + 1;
                    if (n != 0) begin fail; $display("FAIL frame %0d: canvas changed (%0d pixels)", frames, n); end
                    else $display("ok   frame %0d: canvas unchanged", frames);
                end
                p = p + 2;
            end
            11: begin
                checks = checks + 1; if (!dut.saving) begin fail; $display("FAIL frame %0d: not saving", frames); end
                while (dut.saving) @(posedge clk); repeat (200) @(posedge clk); n = 0;
                for (i = 0; i < 76800; i = i + 1) if (rx[i] !== keep[i]) n = n + 1;
                if (nimg != 1 || n != 0) begin fail; $display("FAIL frame %0d: %0d pictures, %0d wrong pixels", frames, nimg, n); end
                else $display("ok   frame %0d: received picture matches the canvas", frames);
                p = p + 2;
            end
            default: begin $display("FAIL bad opcode %h at %0d", pl[p], p); fail; pl[p] = 0; end
        endcase
        repeat (50 * MS) @(posedge clk);
        $display("uart: %0d bytes, %0d pictures, %0d digits", nrx, nimg, ndig);
        if (errors == 0 && checks > 0) $display("PASS (%0d checks, %0d frames)", checks, frames); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
