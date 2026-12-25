`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// chip_temp : 用 FPGA 內建的 XADC 讀晶片溫度，顯示在設定模式的畫面上 (上限 85 度)
//   XADC 的預設模式會自己一直量晶片溫度 (16 次平均)，這裡每 0.1 秒讀一次結果 (暫存器 0x00)
//   溫度 (攝氏) = 代碼 * 503.975 / 4096 - 273.15；0 度以下顯示 0
//   沿用 ARTY_A7_shape_color_distance_estimation 專題
// ---------------------------------------------------------------------------
module chip_temp #(
    parameter integer PERIOD = 10_000_000           // 每幾個時脈讀一次
)(
    input  wire       clk,
    input  wire       rst,
    output reg  [7:0] temp
);
    reg  [23:0] cnt;
    reg         den, got;
    wire        drdy;
    wire [15:0] dout;
    reg  [20:0] m;                                  // 代碼 * 504，[20:12] = 絕對溫度
    always @(posedge clk) begin
        if (rst) begin
            cnt <= 24'd0; den <= 1'b0; got <= 1'b0; m <= 21'd0; temp <= 8'd0;
        end else begin
            den <= (cnt == PERIOD - 1);
            cnt <= (cnt == PERIOD - 1) ? 24'd0 : cnt + 24'd1;
            got <= drdy;
            if (drdy) m <= dout[15:4] * 9'd504;
            if (got)  temp <= (m[20:12] > 9'd273) ? m[20:12] - 9'd273 : 8'd0;
        end
    end

    XADC #(
        .INIT_40(16'h0000), .INIT_41(16'h0000),     // 預設模式
        .INIT_42(16'h0400)                          // ADC 時脈 = clk / 4 = 25 MHz (上限 26 MHz)
    ) u_xadc (
        .DCLK(clk), .RESET(rst), .DEN(den), .DWE(1'b0), .DADDR(7'h00), .DI(16'h0000), .DO(dout), .DRDY(drdy),
        .CONVST(1'b0), .CONVSTCLK(1'b0), .VP(1'b0), .VN(1'b0), .VAUXP(16'h0000), .VAUXN(16'h0000),
        .ALM(), .OT(), .BUSY(), .CHANNEL(), .EOC(), .EOS(), .MUXADDR(),
        .JTAGBUSY(), .JTAGLOCKED(), .JTAGMODIFIED());
endmodule
