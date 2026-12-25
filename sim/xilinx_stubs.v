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

// 只有晶片溫度 (temp_c)
module XADC #(
    parameter [15:0] INIT_40 = 16'h0000, parameter [15:0] INIT_41 = 16'h0000, parameter [15:0] INIT_42 = 16'h0800
)(
    input  wire DCLK, input wire RESET, input wire DEN, input wire DWE, input wire [6:0] DADDR, input wire [15:0] DI,
    output reg  [15:0] DO, output reg DRDY,
    input  wire CONVST, input wire CONVSTCLK, input wire VP, input wire VN, input wire [15:0] VAUXP, input wire [15:0] VAUXN,
    output wire [7:0] ALM, output wire OT, output wire BUSY, output wire [4:0] CHANNEL, output wire EOC, output wire EOS,
    output wire [4:0] MUXADDR, output wire JTAGBUSY, output wire JTAGLOCKED, output wire JTAGMODIFIED
);
    real temp_c = 42.0;
    reg [2:0] d = 3'd0;
    integer code;
    initial begin DO = 16'h0000; DRDY = 1'b0; end
    always @(posedge DCLK) begin
        d <= {d[1:0], DEN && !DWE && !RESET};
        DRDY <= d[2];
        if (d[2]) begin code = (temp_c + 273.15) * 4096.0 / 503.975; DO <= (DADDR == 7'h00) ? {code[11:0], 4'h0} : 16'h0000; end
    end
    assign {ALM, OT, BUSY, CHANNEL, EOC, EOS, MUXADDR, JTAGBUSY, JTAGLOCKED, JTAGMODIFIED} = 25'd0;
endmodule
