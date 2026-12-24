`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tmds_enc : DVI 1.0 TMDS 8b/10b 編碼 (2 級管線)
//   de = 1 時編碼 d，de = 0 時送控制碼 c[1:0]
// ---------------------------------------------------------------------------
module tmds_enc (
    input  wire       clk,
    input  wire [7:0] d,
    input  wire [1:0] c,
    input  wire       de,
    output reg  [9:0] q
);
    function [3:0] ones8(input [7:0] v);
        integer k;
        begin
            ones8 = 4'd0;
            for (k = 0; k < 8; k = k + 1) ones8 = ones8 + {3'd0, v[k]};
        end
    endfunction

    // 第 1 級: 轉換最少化 (XOR / XNOR)
    wire [3:0] n1d  = ones8(d);
    wire       xnr  = (n1d > 4'd4) || (n1d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm_w;
    assign qm_w[0] = d[0];
    genvar i;
    generate
        for (i = 1; i < 8; i = i + 1) begin : g_qm
            assign qm_w[i] = xnr ? ~(qm_w[i-1] ^ d[i]) : (qm_w[i-1] ^ d[i]);
        end
    endgenerate
    assign qm_w[8] = ~xnr;

    reg [8:0] qm;
    reg [1:0] c1;
    reg       de1;
    always @(posedge clk) begin
        qm <= qm_w; c1 <= c; de1 <= de;
    end

    // 第 2 級: DC 平衡
    wire [3:0]        n1q  = ones8(qm[7:0]);
    wire signed [5:0] diff = $signed({2'b00, n1q}) - 6'sd4;     // (1 的數量 - 0 的數量) / 2
    reg  signed [5:0] cnt;                                       // 累積偏差 (以 1 為單位)

    initial cnt = 6'sd0;
    always @(posedge clk) begin
        if (!de1) begin
            cnt <= 6'sd0;
            case (c1)
                2'b00: q <= 10'b1101010100;
                2'b01: q <= 10'b0010101011;
                2'b10: q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end else if (cnt == 6'sd0 || diff == 6'sd0) begin
            q <= {~qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]};
            cnt <= qm[8] ? cnt + 2*diff : cnt - 2*diff;
        end else if ((cnt > 0 && diff > 0) || (cnt < 0 && diff < 0)) begin
            q <= {1'b1, qm[8], ~qm[7:0]};
            cnt <= cnt + (qm[8] ? 6'sd2 : 6'sd0) - 2*diff;
        end else begin
            q <= {1'b0, qm[8], qm[7:0]};
            cnt <= cnt - (qm[8] ? 6'sd0 : 6'sd2) + 2*diff;
        end
    end
endmodule
