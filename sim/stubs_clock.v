`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_top 用: 頻率與相位和真正的 clk_gen 相同，但可以個別暫停，用不到的時脈先停掉，模擬快很多
// ---------------------------------------------------------------------------
module clk_gen (input wire clk100, output wire clk_sys, clk_xclk, locked, clk_pix, clk_ser, locked_hdmi);
    reg on_sys = 1, on_pix = 1, on_ser = 1;
    reg sy = 0, px = 0, se = 0, lk = 0;
    always #5  if (on_sys || sy) sy = ~sy;
    always #20 if (on_pix || px) px = ~px;
    always #4  if (on_ser || se) se = ~se;
    initial #200 lk = 1;
    assign clk_sys = sy; assign clk_pix = px; assign clk_ser = se; assign clk_xclk = 1'b0; assign locked = lk; assign locked_hdmi = lk;
endmodule
