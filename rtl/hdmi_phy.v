`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// hdmi_phy : RGB + 同步訊號 -> TMDS (像素時脈 25 MHz，序列 125 MHz DDR)
//   PMOD-HDMI (MUSE LAB) 的差動對是上下兩排同一行 (JB1/JB7 ...)，不是 FPGA 的差動對，
//   所以每條 TMDS 線用兩支單端腳輸出互補訊號。
//   swap = 1: JB1-4 為正端 (已在 Arty 上實測可用)；swap = 0: JB7-10 為正端
// ---------------------------------------------------------------------------
module hdmi_phy (
    input  wire        clk_pix,
    input  wire        clk_ser,        // 5 x clk_pix，同一個 PLL
    input  wire [23:0] rgb,
    input  wire        de, hs, vs,
    input  wire        swap,
    output wire [7:0]  jb
);
    wire [9:0] sym0, sym1, sym2;
    tmds_enc u_b (.clk(clk_pix), .d(rgb[7:0]),   .c({vs, hs}), .de(de), .q(sym0));
    tmds_enc u_g (.clk(clk_pix), .d(rgb[15:8]),  .c(2'b00),    .de(de), .q(sym1));
    tmds_enc u_r (.clk(clk_pix), .d(rgb[23:16]), .c(2'b00),    .de(de), .q(sym2));

    reg [2:0] ph = 3'd0;
    reg [9:0] sh0, sh1, sh2, shc;
    always @(posedge clk_ser) begin
        ph <= (ph == 3'd4) ? 3'd0 : ph + 3'd1;
        if (ph == 3'd4) begin
            sh0 <= sym0; sh1 <= sym1; sh2 <= sym2; shc <= 10'b0000011111;
        end else begin
            sh0 <= sh0 >> 2; sh1 <= sh1 >> 2; sh2 <= sh2 >> 2; shc <= shc >> 2;
        end
    end

    // ch: 0 = D0, 1 = D1, 2 = D2, 3 = CLK
    wire [1:0] tb [0:3];
    assign tb[0] = sh0[1:0];
    assign tb[1] = sh1[1:0];
    assign tb[2] = sh2[1:0];
    assign tb[3] = shc[1:0];
    localparam [11:0] N_IDX = {3'd3, 3'd0, 3'd1, 3'd2};   // ch3..ch0 -> jb 索引
    localparam [11:0] P_IDX = {3'd7, 3'd4, 3'd5, 3'd6};
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_ser
            ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) u_p (
                .Q(jb[P_IDX[g*3 +: 3]]), .C(clk_ser), .CE(1'b1),
                .D1(tb[g][0] ^ swap), .D2(tb[g][1] ^ swap), .R(1'b0), .S(1'b0));
            ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) u_n (
                .Q(jb[N_IDX[g*3 +: 3]]), .C(clk_ser), .CE(1'b1),
                .D1(~tb[g][0] ^ swap), .D2(~tb[g][1] ^ swap), .R(1'b0), .S(1'b0));
        end
    endgenerate
endmodule
