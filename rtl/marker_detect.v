`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// marker_detect : 找出指定顏色的色筆筆尖
//   color: 0 紅, 1 綠, 2 藍, 3 黃 (準靜態)
//   th   : 最低飽和度 (/256)，同時決定最低彩度 max - min >= th / 4，太暗的點顏色不可靠所以不算
//   第 1 級: RGB565 -> 依色相 + 飽和度判斷是否為目標顏色 (不看絕對亮度)
//            背景裡不會動的同色物品由 bg_mask 排除
//   第 2 級: blob_tracker 做連通區域，邊長在 MIN_SIDE ~ MAX_SIDE 之間、像素最多的就是筆尖
//            (大片的衣服、牆壁會因為太大而被排除)
//   結果為外框的 2 倍中心座標；每個影格結束時 res_tgl 翻轉一次 (沒找到也會翻轉)
// ---------------------------------------------------------------------------
module marker_detect #(
    parameter integer MIN_PIX  = 100,
    parameter integer MIN_SIDE = 8,
    parameter integer MAX_SIDE = 160,
    parameter integer HUE_R_Y  = 4,
    parameter integer HUE_R_M  = 6,
    parameter integer HUE_Y    = 7,
    parameter integer HUE_G_C  = 10,
    parameter integer HUE_B_C  = 12,
    parameter integer HUE_B_M  = 6
)(
    input  wire        clk,          // PCLK
    input  wire        rst,
    input  wire        pix_valid,
    input  wire [15:0] pix,
    input  wire [10:0] x,
    input  wire [10:0] y,
    input  wire        frame_sync,
    input  wire [1:0]  color,
    input  wire [7:0]  th,
    output reg         s1_valid,
    output reg  [15:0] s1_pix,
    output reg  [10:0] s1_x,
    output reg  [10:0] s1_y,
    output wire        s1_match,     // 可能是筆尖
    output wire        s1_ign,       // 顏色符合，但屬於不動的背景
    output wire        res_valid,
    output wire [11:0] res_cx2,      // xmin + xmax
    output wire [11:0] res_cy2,      // ymin + ymax
    output reg         res_tgl
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] col_a, col_s;
    (* ASYNC_REG = "TRUE" *) reg [7:0] th_a, th_s;
    always @(posedge clk) begin col_a <= color; col_s <= col_a; th_a <= th; th_s <= th_a; end

    wire [7:0] r8 = {pix[15:11], pix[15:13]};
    wire [7:0] g8 = {pix[10:5],  pix[10:9]};
    wire [7:0] b8 = {pix[4:0],   pix[4:2]};
    wire [7:0]  mx  = (r8 >= g8) ? ((r8 >= b8) ? r8 : b8) : ((g8 >= b8) ? g8 : b8);
    wire [7:0]  mn  = (r8 <= g8) ? ((r8 <= b8) ? r8 : b8) : ((g8 <= b8) ? g8 : b8);
    wire [7:0]  cr  = mx - mn;
    wire [15:0] th_mx = th_s * mx;
    wire        sat_ok = (cr >= {2'd0, th_s[7:2]}) && ({cr, 8'd0} >= th_mx) && (cr != 8'd0);
    // d16 <= k * C  等同  d / C <= k/16
    wire [11:0] r_hi = {mx - r8, 4'd0}, g_hi = {mx - g8, 4'd0};
    wire [11:0] r_lo = {r8 - mn, 4'd0}, g_lo = {g8 - mn, 4'd0}, b_lo = {b8 - mn, 4'd0};
    wire [11:0] k_ry = cr * HUE_R_Y, k_rm = cr * HUE_R_M, k_y = cr * HUE_Y;
    wire [11:0] k_gc = cr * HUE_G_C, k_bc = cr * HUE_B_C, k_bm = cr * HUE_B_M;
    wire        yel = (r_hi <= k_y) && (g_hi <= k_y);
    wire [3:0]  m;
    assign m[3] = sat_ok && yel;
    assign m[0] = sat_ok && !yel && (r8 == mx) && (g_lo <= k_ry) && (b_lo <= k_rm);
    assign m[1] = sat_ok && !yel && (g8 == mx) && (r8 != mx) && (b_lo <= k_gc);
    assign m[2] = sat_ok && (b8 == mx) && (r8 != mx) && (g8 != mx) && (g_lo <= k_bc) && (r_lo <= k_bm);

    reg  s1_raw;
    wire ign;
    bg_mask u_bg (.clk(clk), .rst(rst), .valid(pix_valid), .x(x), .y(y), .match(s1_raw), .frame_sync(frame_sync), .ign(ign));
    assign s1_match = s1_raw && !ign;
    assign s1_ign   = s1_raw && ign;

    always @(posedge clk) begin
        if (rst) begin
            s1_valid <= 1'b0; s1_pix <= 16'h0; s1_x <= 11'd0; s1_y <= 11'd0; s1_raw <= 1'b0;
        end else begin
            s1_valid <= pix_valid;
            if (pix_valid) begin
                s1_pix <= pix; s1_x <= x; s1_y <= y; s1_raw <= m[col_s];
            end
        end
    end

    wire [10:0] x0, x1, y0, y1;
    wire        upd;
    blob_tracker #(.NS(1), .NA(5), .MIN_RUN(4), .MIN_PIX(MIN_PIX), .MIN_SIDE(MIN_SIDE), .MAX_SIDE(MAX_SIDE)) u_trk (
        .clk(clk), .rst(rst), .valid(s1_valid), .x(s1_x), .y(s1_y), .match(s1_match),
        .frame_sync(frame_sync), .res_valid(res_valid),
        .res_xmin(x0), .res_xmax(x1), .res_ymin(y0), .res_ymax(y1),
        .res_cnt(), .res_dp(), .res_dm(), .res_hull(), .res_oct(), .res_asym(), .res_upd(upd));
    assign res_cx2 = {1'b0, x0} + {1'b0, x1};
    assign res_cy2 = {1'b0, y0} + {1'b0, y1};

    always @(posedge clk)
        if (rst) res_tgl <= 1'b0; else if (upd) res_tgl <= ~res_tgl;
endmodule
