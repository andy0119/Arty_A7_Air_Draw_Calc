`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_top : 整顆 top，影像從相機腳位送進去，再從 HDMI 腳位解碼回來
//   需要 cam.hex、expect.hex: python tools/gen_scene.py <資料夾> [種子] [開關值]
//   檢查: 找到的筆尖位置、TMDS 對齊與正負端互補、640x480@60 時序、畫面和原圖的誤差、游標 (提筆時是空心)、LED、相機斷線
//   相機的 HREF 與 VSYNC 會隨機加上短暫的突波 (排線干擾)，畫面不能因此錯位
//   解碼出來的畫面存成 frame.ppm
//   相機的 SCCB 設定流程由 tb_cam_init 測，這裡用 force 跳過；時脈由 stubs_clock.v 提供
// ---------------------------------------------------------------------------
module tb_top;
    wire clk = dut.clk;
    reg pclk = 0, pon = 1; always #10 if (pon || pclk) pclk = ~pclk;     // 50 MHz = 時序限制的上限 (實際約 28 MHz)
    reg vs = 0, hr = 0, gh = 0, gv = 0; reg [7:0] d = 0;                 // gh, gv = 突波
    reg [3:0] sw = 0; wire [3:0] led; wire [7:0] jc, jb; wire [2:0] l0, l1, l2, l3;
    // map 0: JC2 = PCLK, JC3 = HREF, JC9 = VSYNC；JD 上排 D7 D5 D3 D1，下排 D6 D4 D2 D0
    assign jc[1] = pclk; assign jc[2] = hr ^ gh; assign jc[6] = vs ^ gv;
    pullup (jc[3]); pullup (jc[7]);
    top dut (.clk100(1'b0), .ck_rst_n(1'b1), .btn(4'd0), .sw(sw), .led(led),
        .led0_r(l0[2]), .led0_g(l0[1]), .led0_b(l0[0]), .led1_r(l1[2]), .led1_g(l1[1]), .led1_b(l1[0]),
        .led2_r(l2[2]), .led2_g(l2[1]), .led2_b(l2[0]), .led3_r(l3[2]), .led3_g(l3[1]), .led3_b(l3[0]), .uart_txd(),
        .jc(jc), .jd({d[0], d[2], d[4], d[6], d[1], d[3], d[5], d[7]}), .jb(jb));
    wire fx = ~sw[1] ^ sw[2], fy = sw[2];

    integer errors = 0;
    task chk(input [8*36-1:0] name, input integer got, input integer lo, input integer hi);
        if (^got === 1'bx || got < lo || got > hi) begin errors = errors + 1; $display("FAIL %0s: got %0d, expected %0d..%0d", name, got, lo, hi); end
        else $display("ok   %0s = %0d", name, got);
    endtask

    // ---------------------------------------------------------------- 相機
    reg [15:0] cam [0:307199]; reg [11:0] ex [0:3]; integer i, j, k;
    task frame(input integer rows);
        begin
            @(negedge pclk) vs = 1; repeat (200) @(negedge pclk); vs = 0; repeat (50) @(negedge pclk);
            for (j = 0; j < rows; j = j + 1) begin
                for (i = 0; i < 640; i = i + 1) begin
                    @(negedge pclk) begin hr = 1; d = cam[j*640 + i][15:8]; end
                    @(negedge pclk) d = cam[j*640 + i][7:0];
                end
                @(negedge pclk) hr = 0; repeat (15) @(negedge pclk);
            end
        end
    endtask

    // HREF 的突波寬 1 個時脈，離邊緣至少 4 個時脈；VSYNC 的突波寬 1~7 個時脈
    integer ng = 0, hs_n = 0; reg hr_p = 0;
    always @(negedge pclk) begin
        #1 hs_n = (hr != hr_p) ? 0 : hs_n + 1; hr_p = hr; gh = 0;
        if (hs_n >= 4 && !(hr ? (i >= 636) : (hs_n > 8)) && $urandom_range(400) == 0) begin gh = 1; hs_n = 0; ng = ng + 1; end
    end
    initial forever begin repeat ($urandom_range(6000, 500)) @(negedge pclk); #1 if (!vs) begin gv = 1; repeat ($urandom_range(7, 1)) @(negedge pclk); #1 gv = 0; ng = ng + 1; end end

    // ---------------------------------------------------------------- HDMI: 收序列資料，用時脈線對齊
    //   HDMI_SWAP = 1: 正端 D0 = JB3, D1 = JB2, D2 = JB1, CLK = JB4
    localparam [9:0] CK = 10'b0000011111, C0 = 10'b1101010100, C1 = 10'b0010101011, C2 = 10'b0101010100, C3 = 10'b1010101011;
    reg [9:0] w0, w1, w2, wc; reg on = 0, al = 0, first = 0;
    integer nb = 0, e_pair = 0, e_clk = 0, e_ctl = 0;
    reg [23:0] img [0:307199];
    function [7:0] dec(input [9:0] s);
        reg [7:0] q; begin q = s[7:0] ^ {8{s[9]}}; dec = {q[7:1] ^ q[6:0] ^ {7{~s[8]}}, q[0]}; end
    endfunction
    always @(dut.clk_ser) if (on) begin
        #1 w0 = {jb[2], w0[9:1]}; w1 = {jb[1], w1[9:1]}; w2 = {jb[0], w2[9:1]}; wc = {jb[3], wc[9:1]}; nb = nb + 1;
        if (jb[7:4] !== ~jb[3:0]) e_pair = e_pair + 1;
        if (!al) begin if (nb >= 10 && wc === CK) begin al = 1; nb = 0; end end
        else if (nb == 10) begin nb = 0; symbol; end
    end
    // 時序: 以像素為單位量測；mn / mx = 各項的最小與最大值
    //   0 列週期 1 hsync 寬 2 有效寬 3 前廊 4 後廊 5 每張列數 6 vsync 寬 (列) 7 有效列數
    integer t = 0, th = 0, tr = 0, ts = -1, te = -1, ln = 0, la = 0, tv = 0, vw = 0, nfr = 0, mn [0:7], mx [0:7];
    reg hsd = 1, vsd = 1, de = 0, h, v, a;
    task m(input integer n, input integer val); begin if (val < mn[n]) mn[n] = val; if (val > mx[n]) mx[n] = val; end endtask
    initial for (k = 0; k < 8; k = k + 1) begin mn[k] = 1 << 30; mx[k] = -1; end
    task symbol;
        begin
            t = t + 1; h = hsd; v = vsd; a = 0;
            if (wc !== CK) e_clk = e_clk + 1;
            case (w0) C0: {v, h} = 0; C1: {v, h} = 1; C2: {v, h} = 2; C3: {v, h} = 3; default: a = 1; endcase
            if (!a && (w1 !== C0 || w2 !== C0)) e_ctl = e_ctl + 1;
            if (hsd && !h) begin                                   // hsync 開始 = 新的一列
                if (th > 0) m(0, t - th);
                if (te > th && th > 0) m(3, t - te);
                th = t; ln = ln + 1; if (!vsd) vw = vw + 1;
            end
            if (!hsd && h && th > 0) begin m(1, t - th); tr = t; end
            if (vsd && !v) begin                                   // vsync 開始 = 新的一張
                if (nfr > 0) begin m(5, ln - tv); m(7, la); end
                nfr = nfr + 1; tv = ln; la = 0; vw = 0;
            end
            if (!vsd && v) m(6, vw);
            if (a && !de) begin ts = t; if (tr > 0) m(4, t - tr); if (nfr > 0) la = la + 1; end
            if (!a && de) begin te = t; if (nfr > 0) m(2, t - ts); end
            if (a && nfr == 1 && la >= 1 && la <= 480 && t - ts < 640) img[(la - 1) * 640 + t - ts] = {dec(w2), dec(w1), dec(w0)};
            hsd = h; vsd = v; de = a;
        end
    endtask

    reg [11:0] o; reg [15:0] c; reg [23:0] q; real sse, sy, dy; integer f, n, cx, cy, white, in_c, out_c, dr, dg, db;
    initial begin
        $readmemh("cam.hex", cam); $readmemh("expect.hex", ex); sw = ex[3][3:0];
        force dut.init_done = 1'b1; force dut.chip_id = 16'h5640; force dut.sccb_err = 8'd0;
        // 1. 開機清除畫布 -> 送一張影像，下一張的 vsync 結算這一張
        #2000 dut.u_clk.on_ser = 0; dut.u_clk.on_pix = 0; wait (!dut.eng_busy); dut.u_clk.on_sys = 0;
        frame(480); dut.u_clk.on_sys = 1;
        @(negedge pclk) vs = 1; repeat (200) @(negedge pclk); vs = 0; pon = 0;
        repeat (400) @(posedge clk);
        chk("marker found", dut.dv, 1, 1); chk("glitches on HREF / VSYNC", ng, 100, 100000);
        cx = fx ? 639 - ex[0] : ex[0]; cy = fy ? 479 - ex[1] : ex[1];
        chk("cursor x - expected", dut.cur_x - cx, -3, 3); chk("cursor y - expected", dut.cur_y - cy, -3, 3);
        // 游標底下先放一塊筆跡 (半徑 17 點)
        for (j = 0; j < 240; j = j + 1) for (i = 0; i < 320; i = i + 1)
            if ((2*i - dut.cur_x) ** 2 + (2*j - dut.cur_y) ** 2 <= 289) dut.u_doodle.mem[j * 320 + i] = 2'd1;
        // 2. 顯示端直接跳到第 474 列 (不必等第一張空畫面)，從這次 vsync 收到下一次 vsync
        dut.u_scr.vc = 10'd474; dut.u_scr.va = 10'd474; dut.u_clk.on_pix = 1; dut.u_clk.on_ser = 1; on = 1;
        wait (dut.u_scr.vc == 10'd482); dut.u_clk.on_sys = 0;
        wait (nfr == 2); on = 0; dut.u_clk.on_ser = 0; dut.u_clk.on_pix = 0; dut.u_clk.on_sys = 1;
        chk("TMDS aligned", al, 1, 1); chk("differential errors", e_pair, 0, 0); chk("clock channel errors", e_clk, 0, 0); chk("control symbol errors", e_ctl, 0, 0);
        chk("line period min", mn[0], 800, 800); chk("line period max", mx[0], 800, 800); chk("hsync min", mn[1], 96, 96); chk("hsync max", mx[1], 96, 96);
        chk("active width min", mn[2], 640, 640); chk("active width max", mx[2], 640, 640); chk("front porch", mx[3], 16, 16); chk("back porch", mn[4], 48, 48);
        chk("lines per frame", mx[5], 525, 525); chk("vsync lines", mx[6], 2, 2); chk("active lines", mx[7], 480, 480);
        // 和原圖比較: 工具列之間、離游標 20 點以上的部分
        sse = 0; sy = 0; n = 0;
        for (j = 80; j < 400; j = j + 1) for (i = 0; i < 640; i = i + 1)
            if ((i - cx) * (i - cx) + (j - cy) * (j - cy) > 400) begin
                c = cam[(fy ? 479 - j : j) * 640 + (fx ? 639 - i : i)]; q = img[j * 640 + i]; n = n + 1;
                dr = {24'd0, c[15:11], c[15:13]}; dg = {24'd0, c[10:5], c[10:9]}; db = {24'd0, c[4:0], c[4:2]};
                dr = dr - {24'd0, q[23:16]}; dg = dg - {24'd0, q[15:8]}; db = db - {24'd0, q[7:0]};
                sse = sse + dr * dr + dg * dg + db * db; dy = (dr + 2.0 * dg + db) / 4.0; sy = sy + dy * dy;
            end
        if (!sw[3]) begin
            chk("picture PSNR (dB, RGB)",  $rtoi(10.0 * $ln(65025.0 * 3 * n / sse) / $ln(10.0)), 30, 99);
            chk("picture PSNR (dB, luma)", $rtoi(10.0 * $ln(65025.0 * n / sy) / $ln(10.0)), 34, 99);
        end
        // 游標: 半徑 12..14 的白圈
        white = 0;
        for (j = -14; j <= 14; j = j + 1) for (i = -14; i <= 14; i = i + 1)
            if (i*i + j*j >= 144 && i*i + j*j < 210 && cx + i >= 0 && cx + i < 640) white = white + (img[(cy + j) * 640 + cx + i] == 24'hFFFFFF);
        $display("     cursor ring: %0d white pixels", white);
        // 還沒下筆 = 空心: 圈外看得到底下的筆跡，圈內看不到 (設定模式不顯示筆跡)
        in_c = 0; out_c = 0; cx = dut.cur_x; cy = dut.cur_y;
        for (j = -17; j <= 17; j = j + 1) for (i = -17; i <= 17; i = i + 1) if (img[(cy + j) * 640 + cx + i] == 24'hFF3838) begin
            if (i*i + j*j < 100) in_c = in_c + 1; else if (i*i + j*j >= 256) out_c = out_c + 1;
        end
        chk("ink inside the hollow cursor", in_c, 0, 0); chk("ink around the cursor", out_c, sw[3] ? 0 : 30, sw[3] ? 0 : 200);
        // LED (RGB LED 只亮 1/16 的時間)
        o = 0; repeat (32) @(posedge clk) o = o | {l0, l1, l2, l3};
        chk("LD0 green (camera ok)", o[11:9], 3'b010, 3'b010); chk("LD2 blue (marker seen)", o[5:3], 3'b001, 3'b001);
        chk("LD3 (doodle / setup)", o[2:0], sw[3] ? 3'b110 : 3'b101, sw[3] ? 3'b110 : 3'b101); chk("LD4-7", led, sw[3] ? 2 : 1, sw[3] ? 2 : 1);
        f = $fopen("frame.ppm", "wb"); $fwrite(f, "P6\n640 480\n255\n");
        for (i = 0; i < 307200; i = i + 1) $fwrite(f, "%c%c%c", img[i][23:16], img[i][15:8], img[i][7:0]);
        $fclose(f);
        // 相機超過 1 秒沒有影像: 游標消失、LD0 變紅
        @(negedge clk) force dut.sig_cnt = 28'd99_999_999; repeat (3) @(negedge clk); release dut.sig_cnt; repeat (10) @(posedge clk);
        o = 0; repeat (32) @(posedge clk) o = o | {l0, l1, l2, l3};
        chk("no signal: LD0 red", o[11:9], 3'b100, 3'b100); chk("no signal: cursor hidden", dut.vis, 0, 0);
        if (errors == 0) $display("PASS"); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
