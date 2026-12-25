`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_ui 用: 相機設定視為已完成
// ---------------------------------------------------------------------------
module ov5640_ctrl #(parameter integer SYS_HZ = 0, SCCB_HZ = 0)(input wire clk, rst, restart, live, output wire xclk_en, cam_rst_n, cam_pwdn, scl, sda_oe,
    input wire sda_in, output wire init_done, output wire [15:0] chip_id, output wire [7:0] err_cnt, output wire map_sel, output wire [7:0] tries);
    assign xclk_en = 1'b1; assign {cam_rst_n, cam_pwdn, scl, sda_oe, map_sel} = 5'b10100; assign init_done = 1'b1; assign chip_id = 16'h5640; assign err_cnt = 8'd0; assign tries = 8'd1;
endmodule
