`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// 不看畫面的測試用: 以空模組取代顯示端與時脈產生器，加快模擬 (tb_ui、tb_cam_init)
// ---------------------------------------------------------------------------
module hdmi_phy (input wire clk_pix, clk_ser, input wire [23:0] rgb, input wire de, hs, vs, swap, output wire [7:0] jb);
    assign jb = 8'd0;
endmodule
module cam_fb (input wire pclk, s1_valid, input wire [15:0] s1_pix, input wire [10:0] s1_x, s1_y, input wire s1_match, s1_ign, overlay,
    flip_x, flip_y, clk_pix, input wire [9:0] rx, ry, output wire [23:0] rgb);
    assign rgb = 24'd0;
endmodule
module screen #(parameter integer UW = 429)(input wire clk, rst, input wire [UW-1:0] ui_in, output wire ui_req,
    input wire no_sig, output wire [9:0] cam_x, cam_y, input wire [23:0] cam_rgb, output wire [16:0] ink_addr,
    input wire [1:0] draw_q, input wire calc_q, cur_q, output wire [23:0] rgb, output wire de, hs, vs);
    assign ui_req = 1'b0; assign {cam_x, cam_y, ink_addr, rgb, de, hs, vs} = 0;
endmodule
module clk_gen (input wire clk100, output wire clk_sys, clk_xclk, locked, clk_pix, clk_ser, locked_hdmi);
    reg l = 0; initial #200 l = 1;
    assign clk_sys = clk100; assign clk_xclk = 1'b0; assign clk_pix = 1'b0; assign clk_ser = 1'b0; assign locked = l; assign locked_hdmi = l;
endmodule
