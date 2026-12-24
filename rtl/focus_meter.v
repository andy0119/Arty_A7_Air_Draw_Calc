`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// focus_meter : 對焦數值 = 畫面中央 320x240 範圍內，相隔 2 點的亮度差平方和
//   畫面越清楚邊緣越銳利，數值越大。對著同一個景物轉鏡頭，轉到數值最大就是對好焦了
//   val 每個影格在第 360 列更新一次，其他時間不變，所以系統時脈域可以直接取樣
// ---------------------------------------------------------------------------
module focus_meter (
    input  wire        clk,          // PCLK
    input  wire        rst,
    input  wire        valid,
    input  wire [15:0] pix,
    input  wire [10:0] x,
    input  wire [10:0] y,
    output reg  [13:0] val           // 0..9999
);
    reg  [5:0]  g1, g2;              // 前兩點的綠色
    reg  signed [6:0]  df;
    reg  [11:0] sq;
    reg         v1, v2, last;
    reg  [28:0] sum;
    wire        in = valid && (x >= 11'd160) && (x < 11'd480) && (y >= 11'd120) && (y < 11'd360);
    always @(posedge clk)
        if (rst) begin
            g1 <= 6'd0; g2 <= 6'd0; df <= 7'sd0; sq <= 12'd0; v1 <= 1'b0; v2 <= 1'b0; last <= 1'b0; sum <= 29'd0; val <= 14'd0;
        end else begin
            if (valid) begin g1 <= pix[10:5]; g2 <= g1; end
            df <= $signed({1'b0, pix[10:5]}) - $signed({1'b0, g2});
            sq <= df * df;
            v1 <= in; v2 <= v1;
            last <= valid && (x == 11'd8) && (y == 11'd360);
            if (last) begin val <= (sum[28:10] > 19'd9999) ? 14'd9999 : sum[23:10]; sum <= 29'd0; end
            else if (v2) sum <= sum + {17'd0, sq};
        end
endmodule

// ---------------------------------------------------------------------------
// bin2bcd : 二進位 -> 4 位 BCD，逐位元轉換，不斷重做
// ---------------------------------------------------------------------------
module bin2bcd (
    input  wire        clk,
    input  wire        rst,
    input  wire [13:0] bin,
    output reg  [15:0] bcd
);
    reg [3:0]  n;
    reg [13:0] b;
    reg [15:0] d, a;
    integer i;
    always @(*) for (i = 0; i < 4; i = i + 1) a[i*4 +: 4] = (d[i*4 +: 4] >= 4'd5) ? d[i*4 +: 4] + 4'd3 : d[i*4 +: 4];
    always @(posedge clk)
        if (rst) begin n <= 4'd0; b <= 14'd0; d <= 16'd0; bcd <= 16'd0; end
        else if (n == 4'd0) begin b <= bin; d <= 16'd0; n <= 4'd15; end
        else if (n == 4'd1) begin bcd <= d; n <= 4'd0; end
        else begin {d, b} <= {a[14:0], b, 1'b0}; n <= n - 4'd1; end
endmodule
