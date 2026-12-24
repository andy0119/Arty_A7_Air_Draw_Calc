`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// 給 Icarus 等非 Xilinx 模擬器用的簡化原語模型 (Vivado 模擬時不要加入此檔)
// ---------------------------------------------------------------------------
module BUFG (input wire I, output wire O);
    assign O = I;
endmodule

module ODDR #(
    parameter DDR_CLK_EDGE = "SAME_EDGE",
    parameter INIT = 1'b0,
    parameter SRTYPE = "SYNC"
)(
    output wire Q, input wire C, input wire CE, input wire D1, input wire D2,
    input wire R, input wire S
);
    assign Q = C ? D1 : D2;
endmodule

module MMCME2_BASE #(
    parameter BANDWIDTH = "OPTIMIZED",
    parameter real CLKIN1_PERIOD = 10.0,
    parameter integer DIVCLK_DIVIDE = 1,
    parameter real CLKFBOUT_MULT_F = 6.0,
    parameter real CLKOUT0_DIVIDE_F = 25.0,
    parameter integer CLKOUT1_DIVIDE = 6,
    parameter STARTUP_WAIT = "FALSE"
)(
    input  wire CLKIN1, input wire CLKFBIN, output wire CLKFBOUT, output wire CLKFBOUTB,
    output reg  CLKOUT0, output wire CLKOUT0B, output reg CLKOUT1, output wire CLKOUT1B,
    output wire CLKOUT2, output wire CLKOUT2B, output wire CLKOUT3, output wire CLKOUT3B,
    output wire CLKOUT4, output wire CLKOUT5, output wire CLKOUT6,
    output reg  LOCKED, input wire PWRDWN, input wire RST
);
    real vco_ns;
    initial begin
        vco_ns = CLKIN1_PERIOD * DIVCLK_DIVIDE / CLKFBOUT_MULT_F;
        CLKOUT0 = 0; CLKOUT1 = 0; LOCKED = 0;
        #200 LOCKED = 1;
    end
    always #(vco_ns * CLKOUT0_DIVIDE_F / 2.0) CLKOUT0 = ~CLKOUT0;
    always #(vco_ns * CLKOUT1_DIVIDE  / 2.0) CLKOUT1 = ~CLKOUT1;
    assign CLKFBOUT = CLKIN1;
    assign {CLKFBOUTB, CLKOUT0B, CLKOUT1B, CLKOUT2, CLKOUT2B, CLKOUT3, CLKOUT3B,
            CLKOUT4, CLKOUT5, CLKOUT6} = 10'd0;
endmodule

module PLLE2_BASE #(
    parameter BANDWIDTH = "OPTIMIZED",
    parameter real CLKIN1_PERIOD = 10.0,
    parameter integer DIVCLK_DIVIDE = 1,
    parameter integer CLKFBOUT_MULT = 10,
    parameter integer CLKOUT0_DIVIDE = 40,
    parameter integer CLKOUT1_DIVIDE = 8,
    parameter STARTUP_WAIT = "FALSE"
)(
    input  wire CLKIN1, input wire CLKFBIN, output wire CLKFBOUT,
    output reg  CLKOUT0, output reg CLKOUT1, output wire CLKOUT2, output wire CLKOUT3,
    output wire CLKOUT4, output wire CLKOUT5,
    output reg  LOCKED, input wire PWRDWN, input wire RST
);
    real vco_ns;
    initial begin
        vco_ns = CLKIN1_PERIOD * DIVCLK_DIVIDE / CLKFBOUT_MULT;
        CLKOUT0 = 0; CLKOUT1 = 0; LOCKED = 0;
        #200 LOCKED = 1;
    end
    always #(vco_ns * CLKOUT0_DIVIDE / 2.0) CLKOUT0 = ~CLKOUT0;
    always #(vco_ns * CLKOUT1_DIVIDE / 2.0) CLKOUT1 = ~CLKOUT1;
    assign CLKFBOUT = CLKIN1;
    assign {CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5} = 4'd0;
endmodule
