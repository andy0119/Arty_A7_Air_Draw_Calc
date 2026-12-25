`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// cam_capture : OV5640 8-bit DVP -> RGB565 像素串流 (PCLK 時脈域)
//   RGB565 (暫存器 0x4300 = 0x61): 第一個 byte = {R[4:0],G[5:3]}，第二個 = {G[2:0],B[4:0]}
//   VSYNC 極性自動偵測：HREF 有效期間的 VSYNC 電位視為「非同步期間」電位。
//   排線上的短暫突波不會讓畫面錯位: HREF 取連續 3 次中的多數，VSYNC 要連續 8 個時脈才算
// ---------------------------------------------------------------------------
module cam_capture #(
    parameter HREF_ACTIVE_HIGH = 1
)(
    input  wire        pclk,
    input  wire        rst,
    input  wire        vsync_in,
    input  wire        href_in,
    input  wire [7:0]  d_in,
    output reg         pix_valid,
    output reg  [15:0] pix_data,
    output reg  [10:0] x,
    output reg  [10:0] y,
    output reg         frame_sync,   // 新影格開始 (單一週期脈波)
    output reg  [10:0] frame_w,      // 上一影格每列像素數
    output reg  [10:0] frame_h       // 上一影格列數
);
    reg       vs_i, vs_r;
    reg       hr_i, hr_1, hr_2;
    reg [7:0] d_i, d_r;

    always @(posedge pclk) begin
        vs_i <= vsync_in;
        hr_i <= HREF_ACTIVE_HIGH ? href_in : ~href_in;
        d_i  <= d_in;
        vs_r <= vs_i; hr_1 <= hr_i; hr_2 <= hr_1; d_r <= d_i;
    end
    wire      hr_r = (hr_i && hr_1) || (hr_1 && hr_2) || (hr_i && hr_2);     // 對齊 hr_1、d_r、vs_r

    reg  [3:0] vs_n;                                // VSYNC 已經連續幾個時脈
    reg        vs_idle, hr_d, byte_ph;
    reg [7:0]  hi;
    reg [10:0] xc, yc, line_w;

    wire vs_act = vs_r ^ vs_idle;

    always @(posedge pclk) begin
        if (rst) begin
            vs_idle <= 1'b0; vs_n <= 4'd0; hr_d <= 1'b0; byte_ph <= 1'b0;
            hi <= 8'h0; xc <= 11'd0; yc <= 11'd0; line_w <= 11'd0;
            pix_valid <= 1'b0; pix_data <= 16'h0; x <= 11'd0; y <= 11'd0;
            frame_sync <= 1'b0; frame_w <= 11'd0; frame_h <= 11'd0;
        end else begin
            vs_n       <= !vs_act ? 4'd0 : (vs_n == 4'd8) ? 4'd8 : vs_n + 4'd1;
            hr_d       <= hr_r;
            pix_valid  <= 1'b0;
            frame_sync <= 1'b0;

            if (hr_r) vs_idle <= vs_r;

            if (hr_r) begin
                byte_ph <= ~byte_ph;
                if (!byte_ph) begin
                    hi <= d_r;
                end else begin
                    pix_valid <= 1'b1;
                    pix_data  <= {hi, d_r};
                    x <= xc;
                    y <= yc;
                    if (xc != 11'h7FF) xc <= xc + 11'd1;
                end
            end else begin
                byte_ph <= 1'b0;
                if (hr_d) begin                 // 一列結束
                    line_w <= xc;
                    xc <= 11'd0;
                    if (yc != 11'h7FF) yc <= yc + 11'd1;
                end
            end

            if (vs_act && vs_n == 4'd7) begin   // 影格同步 (第 8 個時脈，每個 VSYNC 只有一次)
                frame_sync <= 1'b1;
                frame_w <= line_w;
                frame_h <= yc;
                yc <= 11'd0;
                xc <= 11'd0;
            end
        end
    end
endmodule
