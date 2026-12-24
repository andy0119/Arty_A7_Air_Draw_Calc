`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// clk_gen : 100 MHz (Arty E3) -> 100 MHz 系統時脈 + 24 MHz 相機 XCLK
//   VCO = 100 MHz * 6 = 600 MHz
//   CLKOUT0 = 600 / 25 = 24 MHz  (OV5640 XCLK, 允許 6~27 MHz)
//   CLKOUT1 = 600 / 6  = 100 MHz (系統)
// 另一顆 PLL 給 HDMI:
//   VCO = 100 MHz * 10 = 1000 MHz
//   CLKOUT0 = 1000 / 40 = 25 MHz  (640x480@60 像素時脈，標準 25.175，螢幕都可接受)
//   CLKOUT1 = 1000 / 8  = 125 MHz (TMDS 序列，DDR -> 250 Mbps)
// ---------------------------------------------------------------------------
module clk_gen (
    input  wire clk100,
    output wire clk_sys,
    output wire clk_xclk,
    output wire locked,
    output wire clk_pix,
    output wire clk_ser,
    output wire locked_hdmi
);
    wire fb, c0, c1;

    MMCME2_BASE #(
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKIN1_PERIOD    (10.0),
        .DIVCLK_DIVIDE    (1),
        .CLKFBOUT_MULT_F  (6.0),
        .CLKOUT0_DIVIDE_F (25.0),
        .CLKOUT1_DIVIDE   (6),
        .STARTUP_WAIT     ("FALSE")
    ) u_mmcm (
        .CLKIN1   (clk100),
        .CLKFBIN  (fb),
        .CLKFBOUT (fb),
        .CLKFBOUTB(),
        .CLKOUT0  (c0),
        .CLKOUT0B (),
        .CLKOUT1  (c1),
        .CLKOUT1B (),
        .CLKOUT2  (), .CLKOUT2B(),
        .CLKOUT3  (), .CLKOUT3B(),
        .CLKOUT4  (), .CLKOUT5 (), .CLKOUT6(),
        .LOCKED   (locked),
        .PWRDWN   (1'b0),
        .RST      (1'b0)
    );

    wire pfb, p0, p1;
    PLLE2_BASE #(
        .BANDWIDTH      ("OPTIMIZED"),
        .CLKIN1_PERIOD  (10.0),
        .DIVCLK_DIVIDE  (1),
        .CLKFBOUT_MULT  (10),
        .CLKOUT0_DIVIDE (40),
        .CLKOUT1_DIVIDE (8),
        .STARTUP_WAIT   ("FALSE")
    ) u_pll (
        .CLKIN1  (clk100),
        .CLKFBIN (pfb),
        .CLKFBOUT(pfb),
        .CLKOUT0 (p0),
        .CLKOUT1 (p1),
        .CLKOUT2 (), .CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
        .LOCKED  (locked_hdmi),
        .PWRDWN  (1'b0),
        .RST     (1'b0)
    );
    BUFG u_bufg_p (.I(p0), .O(clk_pix));
    BUFG u_bufg_t (.I(p1), .O(clk_ser));

    BUFG u_bufg_x (.I(c0), .O(clk_xclk));
    BUFG u_bufg_s (.I(c1), .O(clk_sys));
endmodule
