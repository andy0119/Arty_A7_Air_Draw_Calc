`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// cam_fb : 640x480 相機畫面緩衝，可左右 / 上下翻轉
//
//   為了用 BRAM 放下整張 640x480，每 2 個水平像素存成 18 bit:
//     {色差 C[5:0], 右點亮度[5:0], 左點亮度[5:0]}
//     亮度 Y = (R + 2G + B) / 4，加上 2x2 抖動後取 6 bit (每點都有，保留清晰度)
//     色差取兩點平均: 偶數列存 Co = R - B，奇數列存 Cg = G - (R + B) / 2
//   共 153600 x 18 bit = 75 塊 RAMB36；顯示時缺的那個色差取自上一列
//
//   寫入: PCLK 域；讀出: 像素時脈域，(rx, ry) 之後 5 個時脈得到 rgb
//   overlay = 1 時 (設定模式)，被當成色筆的點標成洋紅色，被忽略的背景標成深灰色
// ---------------------------------------------------------------------------
module cam_fb (
    input  wire        pclk,
    input  wire        s1_valid,
    input  wire [15:0] s1_pix,
    input  wire [10:0] s1_x,
    input  wire [10:0] s1_y,
    input  wire        s1_match,
    input  wire        s1_ign,
    input  wire        overlay,      // 以下三個為非同步、準靜態
    input  wire        flip_x,
    input  wire        flip_y,
    input  wire        clk_pix,
    input  wire [9:0]  rx,
    input  wire [9:0]  ry,
    output reg  [23:0] rgb
);
    localparam integer NB = 75;                     // 75 x 2048 = 153600

    // ================================================================ 寫入
    (* ASYNC_REG = "TRUE" *) reg [2:0] c0 = 3'd0, c1 = 3'd0;
    always @(posedge pclk) begin c0 <= {overlay, flip_x, flip_y}; c1 <= c0; end
    wire ovl = c1[2], fx = c1[1], fy = c1[0];

    // 第 1 級: 展開成 8 bit、翻轉座標
    wire [15:0] pin = (ovl && s1_match) ? 16'hF81F : (ovl && s1_ign) ? 16'h4208 : s1_pix;
    reg         va = 1'b0;
    reg  [7:0]  ra, ga, ba;
    reg  [8:0]  xa;                                 // 每兩點一組的編號 (已翻轉)
    reg  [8:0]  ya;
    reg         sa, x0a;                            // sa: 一組中的第二點；x0a: 翻轉後 x 的最低位
    always @(posedge pclk) begin
        va  <= s1_valid && (s1_x < 11'd640) && (s1_y < 11'd480);
        ra  <= {pin[15:11], pin[15:13]};
        ga  <= {pin[10:5],  pin[10:9]};
        ba  <= {pin[4:0],   pin[4:2]};
        xa  <= fx ? 9'd319 - s1_x[9:1] : s1_x[9:1];
        ya  <= fy ? 9'd479 - s1_y[8:0] : s1_y[8:0];
        sa  <= s1_x[0];
        x0a <= s1_x[0] ^ fx;
    end

    // 第 2 級: 亮度 (含抖動) 與色差
    wire [9:0] ysum = {2'd0, ra} + {1'd0, ga, 1'b0} + {2'd0, ba};
    wire [1:0] dith = ya[0] ? {1'b1, ~x0a} : {x0a, 1'b0};             // [0 2; 3 1]
    wire [8:0] ydit = {1'b0, ysum[9:2]} + {7'd0, dith};
    wire [8:0] rb   = {1'b0, ra} + {1'b0, ba};
    reg        vb = 1'b0, sb, x0b;
    reg  [8:0] xb, yb;
    reg  [5:0] y6;
    reg  signed [8:0] cb;
    always @(posedge pclk) begin
        vb <= va; sb <= sa; x0b <= x0a; xb <= xa; yb <= ya;
        y6 <= ydit[8] ? 6'd63 : ydit[7:2];
        cb <= ya[0] ? $signed({1'b0, ga}) - $signed({1'b0, rb[8:1]})
                    : $signed({1'b0, ra}) - $signed({1'b0, ba});
    end

    // 第 3 級: 湊滿兩點寫入一次
    reg  [5:0]  y_first;
    reg  signed [8:0] c_first;
    wire signed [9:0] c_sum = c_first + cb;
    wire signed [8:0] c_avg = c_sum[9:1];
    wire signed [9:0] c_rnd = c_avg + 10'sd4;
    wire signed [6:0] c_q   = c_rnd[9:3];
    reg         we = 1'b0;
    reg  [17:0] wa, wd;
    always @(posedge pclk) begin
        we <= vb && sb;
        if (vb && !sb) begin y_first <= y6; c_first <= cb; end
        wa <= {1'b0, yb, 8'd0} + {3'd0, yb, 6'd0} + {9'd0, xb};        // y*320 + x/2
        wd <= {(c_q > 7'sd31) ? 6'h1F : c_q[5:0], x0b ? {y6, y_first} : {y_first, y6}};
    end

    // ================================================================ 記憶體: 75 塊，每塊剛好一個 RAMB36
    wire        ren = (rx < 10'd640) && (ry < 10'd480);
    wire [17:0] rad = {1'b0, ry[8:0], 8'd0} + {3'd0, ry[8:0], 6'd0} + {9'd0, rx[9:1]};
    wire [17:0] q [0:127];
    genvar b;
    generate
        for (b = 0; b < 128; b = b + 1) begin : g_bank
            if (b < NB) begin : g_ram
                (* ram_style = "block" *) reg [17:0] mem [0:2047];
                reg [17:0] qr;
                always @(posedge pclk)    if (we && wa[17:11] == b) mem[wa[10:0]] <= wd;
                always @(posedge clk_pix) if (ren && rad[17:11] == b) qr <= mem[rad[10:0]];
                assign q[b] = qr;
            end else begin : g_none
                assign q[b] = 18'd0;
            end
        end
    endgenerate

    // ================================================================ 讀出
    reg  [6:0]  bk1;
    reg  [9:0]  x1, x2;
    reg         y01, y02, y03, e1, e2;
    reg  [17:0] w2;
    reg  [5:0]  yy3;
    reg  signed [5:0] cn3, cp3;
    (* ram_style = "distributed" *) reg [5:0] lb [0:511];              // 上一列的色差
    reg  signed [9:0] yy4, cg4, co4;
    wire signed [9:0] t  = yy4 - cg4;
    wire signed [9:0] r5 = t + co4, g5 = yy4 + cg4, b5 = t - co4;
    function [7:0] clip(input signed [9:0] v);
        clip = v[9] ? 8'd0 : v[8] ? 8'd255 : v[7:0];
    endfunction
    wire signed [5:0] co3 = y03 ? cp3 : cn3, cg3 = y03 ? cn3 : cp3;
    always @(posedge clk_pix) begin
        bk1 <= rad[17:11]; x1 <= rx; y01 <= ry[0]; e1 <= ren;                         // 1: BRAM 輸出
        w2  <= q[bk1];     x2 <= x1; y02 <= y01;   e2 <= e1;                          // 2: 選擇記憶體塊
        yy3 <= x2[0] ? w2[11:6] : w2[5:0];                                            // 3: 亮度、本列與上一列色差
        cn3 <= w2[17:12]; cp3 <= lb[x2[9:1]]; y03 <= y02;
        if (e2 && x2[0]) lb[x2[9:1]] <= w2[17:12];
        yy4 <= {2'b00, yy3, yy3[5:4]};                                                // 4: 還原成 8 bit 尺度
        co4 <= {{2{co3[5]}}, co3, 2'b00};                                             //    Co/2 = 4*co
        cg4 <= {{2{cg3[5]}}, cg3, 2'b00};                                             //    Cg/2 = 4*cg
        rgb <= {clip(r5), clip(g5), clip(b5)};                                        // 5
    end
endmodule
