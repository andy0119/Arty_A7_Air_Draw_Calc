`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_screen : 產生 HDMI 模擬畫面
//   相機影像 (cam.hex) -> marker_detect 找色筆 -> cam_fb；筆畫 (ink.hex) -> pen_draw -> ink_mem；
//   screen 輸出的一整個影格存成 frame.ppm
//   scene.hex: 0 mode 1 setup 2 color 3 size 4 pen 5 hold_r 6 cell_id 7 prog 8 has_ans 9 msg 10 empty 11 no_sig 60 可以復原 61 剛下筆 62 剛提筆
//              12..35 算式、36..59 答案 (字編號*2 + 右半邊)
// ---------------------------------------------------------------------------
module tb_screen;
    reg clk = 0, pclk = 0, cpix = 0;
    always #5 clk = ~clk;  always #4 pclk = ~pclk;  always #6 cpix = ~cpix;
    reg rst = 1;
    reg [31:0] sc [0:63];
    reg [15:0] img [0:307199];
    reg [31:0] v [0:19999];

    // ---- 相機
    reg pv = 0, fs = 0; reg [15:0] pd = 0; reg [10:0] px = 0, py = 0;
    wire s1v, s1m, rv, rt; wire [15:0] s1p; wire [10:0] s1x, s1y; wire [11:0] cx2, cy2;
    marker_detect u_det (.clk(pclk), .rst(rst), .pix_valid(pv), .pix(pd), .x(px), .y(py), .frame_sync(fs),
        .color(2'd1), .th(8'd96), .s1_valid(s1v), .s1_pix(s1p), .s1_x(s1x), .s1_y(s1y), .s1_match(s1m), .s1_ign(),
        .res_valid(rv), .res_cx2(cx2), .res_cy2(cy2), .res_tgl(rt));
    wire [9:0] cam_x, cam_y; wire [23:0] cam_rgb;
    cam_fb u_fb (.pclk(pclk), .s1_valid(s1v), .s1_pix(s1p), .s1_x(s1x), .s1_y(s1y), .s1_match(s1m), .s1_ign(1'b0),
        .overlay(sc[1][0]), .flip_x(1'b0), .flip_y(1'b0), .clk_pix(cpix), .rx(cam_x), .ry(cam_y), .rgb(cam_rgb));

    // ---- 筆刷與畫布
    reg start = 0; reg [8:0] x0, x1; reg [7:0] y0, y1; reg [3:0] r; reg [1:0] val; reg tc;
    reg com = 0; wire busy, we, wc, uwe, ud, uq, cur_q; wire [16:0] ea, ia, ua; wire [1:0] dq; wire cq;
    pen_draw u_pen (.clk(clk), .rst(rst), .start(start), .x0(x0), .x1(x1), .y0(y0), .y1(y1), .r(r), .commit(com), .lead(1'b0), .cancel(1'b0), .clr_req(1'b0),
        .track(1'b0), .busy(busy), .cur_we(uwe), .cur_d(ud), .cur_a(ua), .cur_q(uq), .cv_we(we), .cv_clr(wc), .cv_a(ea), .ink(), .bx0(), .bx1(), .by0(), .by1());
    ink_mem #(.W(1)) u_u (.clka(clk), .wea(uwe), .addra(ua), .dina(ud), .douta(uq), .clkb(cpix), .addrb(ia), .doutb(cur_q));
    ink_mem #(.W(2)) u_d (.clka(clk), .wea(we && (!tc || wc)), .addra(ea), .dina(wc ? 2'd0 : val), .douta(), .clkb(cpix), .addrb(ia), .doutb(dq));
    ink_mem #(.W(1)) u_c (.clka(clk), .wea(we && (tc || wc)),  .addra(ea), .dina(~wc), .douta(), .clkb(cpix), .addrb(ia), .doutb(cq));

    // ---- 介面與畫面
    reg [191:0] ex, an; integer i;
    wire [383:0] text;
    ui_text u_txt (.clk(clk), .mode(sc[0][0]), .setup(sc[1][0]), .saving(1'b0), .no_sig(sc[11][0]), .vis(rv), .pen(sc[4][0]), .fresh(sc[61][0]), .armed(~sc[62][0]), .stuck(sc[63][0]), .ink(1'b0), .pen_btn(1'b0),
        .on_key(sc[6][3:0] != 4'd15), .tcol(2'd1), .th_bcd(12'h096), .focus_bcd(16'h1234), .temp_bcd(8'h42), .expr(ex), .ans(an),
        .empty(sc[10][0]), .has_ans(sc[8][0]), .msg(sc[9][2:0]), .text(text));
    wire req; reg [2:0] rq = 0; reg [428:0] ui = 0;
    always @(posedge clk) begin
        rq <= {rq[1:0], req};
        if (rq[2] ^ rq[1])
            ui <= {sc[60][0], val, sc[0][0], sc[1][0], sc[2][1:0], sc[3][1:0], rv, sc[4][0], sc[5][3:0], sc[6][3:0], sc[7][6:0], cx2[10:1], cy2[9:1], text};
    end
    wire [23:0] rgb; wire de, hs, vs;
    screen u_scr (.clk(cpix), .rst(rst), .ui_in(ui), .ui_req(req), .no_sig(sc[11][0]),
        .cam_x(cam_x), .cam_y(cam_y), .cam_rgb(cam_rgb), .ink_addr(ia), .draw_q(dq), .calc_q(cq), .cur_q(cur_q),
        .rgb(rgb), .de(de), .hs(hs), .vs(vs));

    integer p, f, n, h; reg cam_done = 0, ink_done = 0;
    initial begin
        $readmemh("cam.hex", img); $readmemh("scene.hex", sc);
        for (i = 0; i < 24; i = i + 1) begin ex[i*8 +: 8] = sc[12+i][7:0]; an[i*8 +: 8] = sc[36+i][7:0]; end
        #200 @(posedge pclk) rst <= 0; repeat (10) @(posedge pclk);
        fs <= 1; @(posedge pclk); fs <= 0; repeat (20) @(posedge pclk);
        for (h = 0; h < 307200; h = h + 1) begin
            pv <= 1; pd <= img[h]; px <= h % 640; py <= h / 640; @(posedge pclk);
        end
        pv <= 0; repeat (10) @(posedge pclk); fs <= 1; @(posedge pclk); fs <= 0; repeat (100) @(posedge pclk);
        cam_done = 1; $display("marker: valid %0d at (%0d, %0d)", rv, cx2 / 2, cy2 / 2);
    end
    initial begin
        $readmemh("ink.hex", v); p = 0; #400; @(posedge clk); while (busy) @(posedge clk);
        while (v[p] != 0) begin
            tc <= v[p] == 2; val <= v[p+1]; r <= v[p+2]; x0 <= v[p+3]; y0 <= v[p+4]; x1 <= v[p+5]; y1 <= v[p+6];
            start <= 1; @(posedge clk); start <= 0; repeat (3) @(posedge clk); while (busy) @(posedge clk);
            // 換顏色時才併入畫布；最後一筆留在暫存層 (= 還在畫)
            if (v[p+7] != 0 && (v[p+7] != v[p] || v[p+8] != v[p+1])) begin
                com <= 1; @(posedge clk); com <= 0; @(posedge clk); while (busy) @(posedge clk);
            end
            p = p + 7;
        end
        ink_done = 1;
    end
    initial begin
        wait (cam_done && ink_done);
        repeat (2) begin @(negedge vs); end                      // 等介面狀態更新
        @(posedge vs);
        f = $fopen("frame.ppm", "wb"); $fwrite(f, "P6\n640 480\n255\n"); n = 0;
        while (n < 307200) begin
            @(posedge cpix); if (de) begin $fwrite(f, "%c%c%c", rgb[23:16], rgb[15:8], rgb[7:0]); n = n + 1; end
        end
        $fclose(f); $display("PASS (%0d pixels)", n); $finish;
    end
endmodule
