`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// screen : 640x480 @ 60 Hz 畫面合成
//   疊圖順序: 游標 > 工具列 > 筆跡 (邊緣平滑) > 相機畫面
//   每格 80x80 點: 上排 8 格 (格號 0..7)；下排塗鴉模式有 7 格 (8..14)，最右邊一格是提示；
//                 算術模式只有左邊 1 格 (8)，其餘是兩行文字
//   ui 匯流排來自系統時脈域: 每張畫面結束前 4 列翻轉 ui_req，系統端收到後放上最新狀態，
//   這裡在垂直遮沒開始時 (約 0.13 ms 後，資料早已穩定) 鎖存，整張畫面都不變，不會撕裂
//   管線共 6 級: 相機 5 級；筆跡用提早 2 點的位址，在第 5 級對齊；最後一級合成
// ---------------------------------------------------------------------------
module screen #(parameter integer UW = 431)(
    input  wire          clk,            // 像素時脈
    input  wire          rst,
    input  wire [UW-1:0] ui_in,
    output reg           ui_req,
    input  wire          no_sig,         // 非同步
    output wire [9:0]    cam_x, cam_y,
    input  wire [23:0]   cam_rgb,        // 5 個時脈後
    output wire [16:0]   ink_addr,       // 320x240
    input  wire [2:0]    draw_q,         // 2 個時脈後
    input  wire          calc_q,
    input  wire          cur_q,          // 正在畫的這一筆
    output reg  [23:0]   rgb,
    output reg           de, hs, vs
);
    `include "glyph_ids.vh"
    localparam integer H_VIS = 640, H_FP = 16, H_SYNC = 96, H_TOT = 800;
    localparam integer V_VIS = 480, V_FP = 10, V_SYNC = 2,  V_TOT = 525;

    reg [9:0] hc, vc, ha, va;                       // (ha, va) = 提早 2 點
    always @(posedge clk)
        if (rst) begin hc <= 10'd0; vc <= 10'd0; ha <= 10'd2; va <= 10'd0; end
        else begin
            if (hc == H_TOT - 1) begin hc <= 10'd0; vc <= (vc == V_TOT - 1) ? 10'd0 : vc + 10'd1; end
            else hc <= hc + 10'd1;
            if (ha == H_TOT - 1) begin ha <= 10'd0; va <= (va == V_TOT - 1) ? 10'd0 : va + 10'd1; end
            else ha <= ha + 10'd1;
        end
    assign cam_x = hc;
    assign cam_y = vc;

    // ---------------------------------------------------------------- 介面狀態
    (* ASYNC_REG = "TRUE" *) reg [1:0] ns_s = 2'd0;
    reg [UW-1:0] ui;
    always @(posedge clk) begin
        ns_s <= {ns_s[0], no_sig};
        if (rst) begin ui_req <= 1'b0; ui <= {UW{1'b0}}; end
        else if (hc == 10'd0) begin
            if (vc == V_VIS - 4) ui_req <= ~ui_req;
            if (vc == V_VIS)     ui <= ui_in;
        end
    end
    wire         mode, vis, pen, setup, undo_ok;
    wire [2:0]   color, cur_c;                      // cur_c = 暫存層那一筆的顏色 (0 = 橡皮擦)
    wire [1:0]   size;
    wire [3:0]   hold_r, cell_id;
    wire [6:0]   prog;
    wire [9:0]   cur_x;
    wire [8:0]   cur_y;
    wire [383:0] text;                              // 2 行 x 24 個半形格，每格 {字編號[6:0], 左右半邊}
    assign {undo_ok, cur_c, mode, setup, color, size, vis, pen, hold_r, cell_id, prog, cur_x, cur_y, text} = ui;

    // ---------------------------------------------------------------- 筆跡: 2 倍放大並平滑邊緣
    //   奇偶點輪流讀「本列」與「相鄰列」，用 9:3:3:1 加權後加強對比，斜線不會有鋸齒
    wire [8:0]  iy  = va[9:1], iyn = va[0] ? iy + 9'd1 : iy - 9'd1;
    wire [8:0]  ir  = ha[0] ? iyn : iy;
    wire        iok = (ha < H_VIS) && (ir < 9'd240);
    assign ink_addr = {1'b0, ir[7:0], 8'd0} + {3'd0, ir[7:0], 6'd0} + {8'd0, ha[9:1]};
    reg  [1:0]  iok_d;
    wire [2:0]  iq = !iok_d[1] ? 3'd0 : cur_q ? (mode ? 3'd1 : cur_c) : mode ? {2'b00, calc_q} : draw_q;
    reg  [2:0]  a_new, a_nx, a_cu, a_pv, b_nx, b_cu, b_pv;
    always @(posedge clk) begin
        iok_d <= {iok_d[0], iok};
        if (!hc[0]) a_new <= iq;
        else begin a_nx <= a_new; a_cu <= a_nx; a_pv <= a_cu; b_nx <= iq; b_cu <= b_nx; b_pv <= b_cu; end
    end
    wire [2:0]  an = hc[0] ? a_nx : a_pv, bn = hc[0] ? b_nx : b_pv;    // 第 4 級 (奇偶與 hc 相同)
    wire [4:0]  wsum = ((a_cu != 0) ? 5'd9 : 5'd0) + ((an != 0) ? 5'd3 : 5'd0) +
                       ((b_cu != 0) ? 5'd3 : 5'd0) + ((bn != 0) ? 5'd1 : 5'd0);
    reg  [4:0]  ia5;
    reg  [2:0]  ic5;
    reg         rim5;                               // 1 = 黑色筆跡外圍的白邊，在暗的背景上也看得到
    wire [2:0]  ic4 = (a_cu != 0) ? a_cu : (an != 0) ? an : (b_cu != 0) ? b_cu : bn;
    always @(posedge clk) begin
        rim5 <= (wsum < 5'd9);
        ia5 <= (ic4 == 3'd7) ? 5'd16 : (wsum <= 5'd4) ? 5'd0 : (wsum >= 5'd12) ? 5'd16 : {wsum[3:0], 1'b0} - 5'd8;
        ic5 <= ic4;
    end

    // ---------------------------------------------------------------- 第 1 級: 格號與格內座標
    function [9:0] div80(input [9:0] h);            // {格號[2:0], 餘數[6:0]}
        reg [2:0] k;
        begin
            k = (h >= 10'd560) ? 3'd7 : (h >= 10'd480) ? 3'd6 : (h >= 10'd400) ? 3'd5 : (h >= 10'd320) ? 3'd4 :
                (h >= 10'd240) ? 3'd3 : (h >= 10'd160) ? 3'd2 : (h >= 10'd80)  ? 3'd1 : 3'd0;
            div80 = {k, 7'd0} | (h - {k, 6'd0} - {2'd0, k, 4'd0});
        end
    endfunction
    wire        top0 = (vc < 10'd80), bot0 = (vc >= 10'd400) && (vc < 10'd480);
    wire [9:0]  hd0  = div80(hc);
    wire        wide = mode || setup;                                   // 文字有 24 個半形格寬；否則只有最右邊 4 格
    wire [9:0]  txl  = wide ? 10'd248 : 10'd568;
    reg         top1, bot1, key1, txt1;
    reg  [3:0]  cel1;
    reg  [6:0]  lx1, ly1;
    reg  [9:0]  tx1;
    always @(posedge clk) begin
        top1 <= top0; bot1 <= bot0;
        key1 <= (top0 || (bot0 && hc < (mode ? 10'd80 : 10'd560))) && (hc < H_VIS) && !setup;
        txt1 <= bot0 && (hc >= txl) && (hc < 10'd632);
        cel1 <= {bot0, hd0[9:7]}; lx1 <= hd0[6:0];
        ly1  <= bot0 ? vc - 10'd400 : vc[6:0];
        tx1  <= hc - txl;
    end

    // 按鍵上的字: 1 個或 2 個全形字
    function [13:0] label(input m, input [3:0] k);
        case ({m, k})
            {1'b0, 4'd0}: label = {BLANK, C_RED};      {1'b1, 4'd0}: label = {BLANK, F_ADD};
            {1'b0, 4'd1}: label = {BLANK, C_ORANGE};   {1'b1, 4'd1}: label = {BLANK, F_SUB};
            {1'b0, 4'd2}: label = {BLANK, C_YELLOW};   {1'b1, 4'd2}: label = {BLANK, F_MUL};
            {1'b0, 4'd3}: label = {BLANK, C_GREEN};    {1'b1, 4'd3}: label = {BLANK, F_DIV};
            {1'b0, 4'd4}: label = {BLANK, C_BLUE};     {1'b1, 4'd4}: label = {BLANK, F_DOT};
            {1'b0, 4'd5}: label = {BLANK, C_PURPLE};   {1'b1, 4'd5}: label = {BLANK, F_EQ};
            {1'b0, 4'd6}: label = {BLANK, C_BLACK};    {1'b1, 4'd6}: label = {C_GE, C_TUI};
            {1'b0, 4'd7}: label = {C_PI, C_XIANG};     {1'b1, 4'd7}: label = {C_CHU, C_QING};
            {1'b0, 4'd8}, {1'b1, 4'd8}: label = {C_SHI, C_MO};
            {1'b0, 4'd9}: label = {C_TU, C_CUN};
            {1'b0, 4'd10}: label = {C_YUAN, C_FU};
            {1'b0, 4'd11}: label = {BLANK, C_THIN};
            {1'b0, 4'd12}: label = {BLANK, C_MID};
            {1'b0, 4'd13}: label = {BLANK, C_THICK};
            {1'b0, 4'd14}: label = {C_CHU, C_QING};
            default:      label = {2{BLANK}};
        endcase
    endfunction
    wire [13:0] lab  = label(mode, cel1);
    wire        two  = (lab[13:7] != BLANK);
    wire [6:0]  lx   = lx1 - (two ? 7'd8 : 7'd24);
    wire [6:0]  lrow = ly1 - 7'd24;
    wire        tl2  = (ly1 >= 7'd41);                                  // 文字第 2 行
    wire [6:0]  trow = ly1 - (tl2 ? 7'd42 : 7'd6);
    wire [5:0]  tci  = {1'b0, tx1[8:4]} + (tl2 ? 6'd24 : 6'd0);
    wire [7:0]  tc   = text[tci*8 +: 8];
    reg  [6:0]  g1;
    reg  [4:0]  row1, col1;
    always @(*) begin
        g1 = BLANK; row1 = lrow[4:0]; col1 = lx[4:0];
        if (txt1) begin
            row1 = trow[4:0]; col1 = {tc[0], tx1[3:0]};
            if (trow < 7'd32) g1 = tc[7:1];
        end else if (key1 && lrow < 7'd32) begin
            if (lx < 7'd32) g1 = lab[6:0];
            else if (two && lx < 7'd64) g1 = lab[13:7];
        end
    end

    // ---------------------------------------------------------------- 第 2、3 級: 字型、按鍵圓角、游標距離
    (* rom_style = "distributed" *) reg [31:0] glyph [0:4095];
    initial $readmemh("glyphs.mem", glyph);
    reg  [31:0] gq2;
    reg  [4:0]  col2;
    reg         bit3;
    reg  [5:0]  ux2, uy2;                                               // 離格子中心線的距離 0..39
    reg  [6:0]  lx2;
    reg  [3:0]  cel2, cel3;
    reg         key2, key3, txt2, txt3, tl22, tl23, in3, edge3, fil3;
    wire [4:0]  qx = (ux2 > 6'd26) ? ux2 - 6'd26 : 5'd0, qy = (uy2 > 6'd26) ? uy2 - 6'd26 : 5'd0;
    wire [8:0]  q2 = qx * qx + qy * qy;
    wire        in_k = (ux2 <= 6'd37) && (uy2 <= 6'd37) && (q2 <= 9'd121);        // 圓角半徑 11
    wire        in_i = (ux2 <= 6'd34) && (uy2 <= 6'd34) && (q2 <= 9'd64);         // 內框
    wire [9:0]  pw = {3'd0, prog} * 3'd5;                                          // 進度寬度 = prog * 5/8
    reg signed [10:0] cdx1, cdy1;
    reg [21:0]  cd2;
    reg         ring3, dark3, core3, fill3;
    always @(posedge clk) begin
        gq2  <= glyph[{g1, row1}]; col2 <= col1; bit3 <= gq2[5'd31 - col2];
        ux2  <= (lx1 < 7'd40) ? 6'd39 - lx1[5:0] : lx1 - 7'd40;
        uy2  <= (ly1 < 7'd40) ? 6'd39 - ly1[5:0] : ly1 - 7'd40;
        lx2  <= lx1; cel2 <= cel1; cel3 <= cel2; key2 <= key1; key3 <= key2;
        txt2 <= bot1; txt3 <= txt2; tl22 <= tl2; tl23 <= tl22;
        in3  <= in_k; edge3 <= in_k && !in_i; fil3 <= ({lx2, 3'd0} < pw + 10'd8);
        cdx1 <= $signed({1'b0, hc}) - $signed({1'b0, cur_x});
        cdy1 <= $signed({1'b0, vc}) - $signed({2'b0, cur_y});
        cd2  <= cdx1 * cdx1 + cdy1 * cdy1;
        ring3 <= (cd2 >= 22'd144) && (cd2 < 22'd210);
        dark3 <= (cd2 >= 22'd100) && (cd2 < 22'd144) || (cd2 >= 22'd210) && (cd2 < 22'd256);
        core3 <= (cd2 < 22'd100);
        fill3 <= (cd2 < hold_r * hold_r);
    end

    // ---------------------------------------------------------------- 第 4 級: 疊圖顏色
    function [23:0] pcol(input [2:0] c);
        case (c)
            3'd0: pcol = 24'hFF3838; 3'd1: pcol = 24'hFF9018; 3'd2: pcol = 24'hFFF030; 3'd3: pcol = 24'h30F048;
            3'd4: pcol = 24'h4890FF; 3'd5: pcol = 24'hC860FF; 3'd6: pcol = 24'h000000; default: pcol = 24'hFFFFFF;
        endcase
    endfunction
    function [23:0] kcol(input m, input [3:0] k);                       // 按鍵底色
        case ({m, k})
            {1'b0, 4'd0}: kcol = 24'hC02828;
            {1'b0, 4'd1}: kcol = 24'hC86008;
            {1'b0, 4'd2}: kcol = 24'h988000;
            {1'b0, 4'd3}: kcol = 24'h188830;
            {1'b0, 4'd4}: kcol = 24'h2858C8;
            {1'b0, 4'd5}: kcol = 24'h8030B0;
            {1'b0, 4'd6}: kcol = 24'h000000;
            {1'b0, 4'd7}: kcol = 24'h707880;
            {1'b0, 4'd11}, {1'b0, 4'd12}, {1'b0, 4'd13}: kcol = 24'h404858;
            {1'b1, 4'd0}, {1'b1, 4'd1}, {1'b1, 4'd2}, {1'b1, 4'd3}: kcol = 24'h305890;
            {1'b1, 4'd4}: kcol = 24'h404858;
            {1'b1, 4'd5}: kcol = 24'hC07010;
            {1'b0, 4'd14}, {1'b1, 4'd7}: kcol = 24'h803050;
            {1'b0, 4'd8}, {1'b1, 4'd8}: kcol = 24'h107070;
            {1'b0, 4'd10}: kcol = 24'h604088;
            default:      kcol = 24'h505868;
        endcase
    endfunction
    wire        sel3 = !mode && ((cel3 == {1'b0, color}) || (cel3 == 4'd11 + {2'b00, size}));   // 目前筆色與粗細
    wire        hov3 = vis && (cel3 == cell_id);
    wire        blk3 = !mode && (cel3 == 4'd6);                         // 黑色按鍵: 平常也畫外框，才看得出邊緣
    wire [23:0] bar3 = (!mode && (cel3 == 4'd1 || cel3 == 4'd2)) ? 24'h504000 : 24'hB08800;      // 停留進度，橙與黃的按鍵用深色
    wire [23:0] pen4 = mode ? 24'hFFFFFF : (color == 3'd6) ? 24'h484848 : pcol(color);           // 游標的顏色，黑色用深灰代替
    wire        dim3 = (cel3 == 4'd10) && !undo_ok;                     // 沒有可以復原的筆劃: 變暗
    reg         ov4, ov5;                                               // 1 = 蓋掉底下的畫面
    reg         hol4, hol5;                                             // 1 = 提筆時的游標中心: 不畫筆跡，停在自己畫的線上也看得出是空心
    reg  [23:0] oc4, oc5;
    always @(posedge clk) begin
        ov4 <= 1'b0; oc4 <= 24'h14181C;
        if (key3 || txt3) begin
            ov4 <= 1'b1;
            if (key3) begin
                if (in3) begin
                    oc4 <= (hov3 && fil3 && prog != 7'd0) ? bar3 : dim3 ? 24'h302840 : kcol(mode, cel3);
                    if (edge3 && (sel3 || hov3 || blk3)) oc4 <= hov3 ? 24'hFFE040 : sel3 ? 24'hFFFFFF : 24'h606870;
                    if (bit3) oc4 <= dim3 ? 24'h807890 : 24'hFFFFFF;
                end
            end else if (bit3) oc4 <= (tl23 || !wide) ? 24'hFFE060 : 24'hFFFFFF;
        end
        if (vis) begin                                                  // 游標
            if (ring3) begin ov4 <= 1'b1; oc4 <= 24'hFFFFFF; end
            else if (dark3) begin ov4 <= 1'b1; oc4 <= 24'h000000; end
            else if (core3 && pen)   begin ov4 <= 1'b1; oc4 <= !fill3 ? pen4 : (!mode && color == 3'd6) ? 24'hFFFFFF : 24'h000000; end
            else if (core3 && fill3) begin ov4 <= 1'b1; oc4 <= pen4; end
        end
        ov5 <= ov4; oc5 <= oc4;
        hol4 <= vis && core3 && !pen; hol5 <= hol4;
    end

    // ---------------------------------------------------------------- 第 6 級: 合成與同步訊號
    reg [9:0] h1, h2, h3, h4, h5, v1, v2, v3, v4, v5;
    always @(posedge clk) begin
        h1 <= hc; h2 <= h1; h3 <= h2; h4 <= h3; h5 <= h4;
        v1 <= vc; v2 <= v1; v3 <= v2; v4 <= v3; v5 <= v4;
    end
    wire [23:0] cam = ns_s[1] ? 24'h101850 : cam_rgb;
    wire [23:0] bg  = (mode && !setup) ? {1'b0, cam[23:17], 1'b0, cam[15:9], 1'b0, cam[7:1]} : cam;   // 算術模式背景調暗
    wire [23:0] ink = (mode || ic5 == 3'd7 && rim5) ? 24'hFFFFFF : pcol(ic5 - 3'd1);
    wire [4:0]  al  = (setup || hol5) ? 5'd0 : ia5;
    function [7:0] mix(input [7:0] a, input [7:0] b, input [4:0] k);    // a*(1-k/16) + b*k/16
        reg [12:0] s;
        begin s = a * (5'd16 - k) + b * k; mix = s[11:4]; end
    endfunction
    wire de5 = (h5 < H_VIS) && (v5 < V_VIS);
    always @(posedge clk) begin
        rgb <= !de5 ? 24'd0 : ov5 ? oc5 :
               {mix(bg[23:16], ink[23:16], al), mix(bg[15:8], ink[15:8], al), mix(bg[7:0], ink[7:0], al)};
        de  <= de5 && !rst;
        hs  <= ~((h5 >= H_VIS + H_FP) && (h5 < H_VIS + H_FP + H_SYNC));
        vs  <= ~((v5 >= V_VIS + V_FP) && (v5 < V_VIS + V_FP + V_SYNC));
    end
endmodule
