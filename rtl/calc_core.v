`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// calc_core : 四則運算，小數固定兩位
//   數值 = 10 位 BCD，單位 0.01 (整數最多 8 位、小數 2 位)
//   op: 1 加, 2 減, 3 乘, 4 除；乘除的第三位小數四捨五入
//   err: 0 正常, 1 除以 0, 2 整數部分超過 8 位
//
//   做法: BCD -> 二進位 -> 逐位元運算 -> BCD -> 四捨五入，最久約 150 個時脈 (1.5 us)
// ---------------------------------------------------------------------------
module calc_core (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire [2:0]  op,
    input  wire        a_neg,
    input  wire [39:0] a_v,
    input  wire [39:0] b_v,
    output reg         done,           // 單一週期脈波，以下結果保持到下次 start
    output reg  [1:0]  err,
    output reg         r_neg,
    output reg  [39:0] r_d,            // 已去掉小數點後多餘的 0
    output reg  [1:0]  r_s,            // 小數位數 0..2
    output reg  [3:0]  r_n             // 要顯示的位數 (0.05 算 3 位)
);
    localparam S_IDLE = 4'd0, S_BIN = 4'd1, S_ADD = 4'd2, S_MUL = 4'd3, S_SCALE = 4'd4, S_DIV = 4'd5,
               S_QUO = 4'd6, S_BCD = 4'd7, S_FIT = 4'd8, S_OUT = 4'd9;
    reg [3:0]  st;
    reg [2:0]  o;
    reg        an;
    reg [39:0] da, db;
    reg [67:0] x;                      // 第一個數 / 被除數與商
    reg [33:0] y;                      // 第二個數 / 除數
    reg [67:0] m;                      // 結果 (二進位)
    reg [33:0] rem;
    reg [79:0] d;                      // 結果 (BCD)
    reg [1:0]  s;                      // 還要去掉幾位小數
    reg [6:0]  c;
    reg        rnd, ge;                // ge: x >= y (加減時兩個數都在 34 bit 以內)

    wire [67:0] x10 = {x[64:0], 3'b000} + {x[66:0], 1'b0} + {64'd0, (st == S_BIN) ? da[39:36] : 4'd0};
    wire [33:0] y10 = {y[30:0], 3'b000} + {y[32:0], 1'b0} + {30'd0, db[39:36]};
    wire [34:0] rsh = {rem, x[43]};
    wire [34:0] rsu = rsh - {1'b0, y};

    // BCD: 逐位元轉換用的「大於等於 5 就加 3」，以及四捨五入的加 1
    reg [79:0] adj;
    reg [43:0] inc;
    reg        cy;
    integer    i;
    always @(*) begin
        for (i = 0; i < 20; i = i + 1)
            adj[i*4 +: 4] = (d[i*4 +: 4] >= 4'd5) ? d[i*4 +: 4] + 4'd3 : d[i*4 +: 4];
        cy = 1'b1;
        for (i = 0; i < 11; i = i + 1) begin
            inc[i*4 +: 4] = !cy ? d[i*4 +: 4] : (d[i*4 +: 4] == 4'd9) ? 4'd0 : d[i*4 +: 4] + 4'd1;
            cy = cy && (d[i*4 +: 4] == 4'd9);
        end
    end
    function [3:0] ndig(input [31:0] v);            // 整數部分的位數，至少 1
        integer j;
        begin
            ndig = 4'd1;
            for (j = 1; j < 8; j = j + 1) if (v[j*4 +: 4] != 4'd0) ndig = j + 1;
        end
    endfunction

    always @(posedge clk) begin
        done <= 1'b0;
        ge   <= (x[33:0] >= y);
        if (rst) begin
            st <= S_IDLE; err <= 2'd0; r_neg <= 1'b0; r_d <= 40'd0; r_s <= 2'd0; r_n <= 4'd1;
        end else case (st)
            S_IDLE: if (start) begin
                o <= op; an <= a_neg; da <= a_v; db <= b_v;
                x <= 68'd0; y <= 34'd0; c <= 7'd9; err <= 2'd0; st <= S_BIN;
            end
            S_BIN: begin                                        // BCD -> 二進位
                x <= x10; y <= y10; da <= da << 4; db <= db << 4; c <= c - 7'd1;
                m <= 68'd0; rem <= 34'd0; d <= 80'd0; r_neg <= an;
                if (c == 7'd0) begin
                    c  <= 7'd2;
                    st <= (o == 3'd4) ? S_SCALE : (o == 3'd3) ? S_MUL : S_ADD;
                end
            end
            S_ADD: begin
                if (an == (o == 3'd2)) m <= {33'd0, {1'b0, x[33:0]} + {1'b0, y}};
                else begin             m <= {34'd0, ge ? x[33:0] - y : y - x[33:0]}; r_neg <= an ^ ~ge; end
                c <= c - 7'd1;                                  // 第一個時脈 ge 還沒比完，第二個時脈的結果才算數
                if (c == 7'd1) begin s <= 2'd0; c <= 7'd67; st <= S_BCD; end
            end
            S_MUL: begin                                        // 移位相加；兩位 x 兩位 = 四位小數，去掉 2 位
                if (y[0]) m <= m + x;
                x <= x << 1; y <= y >> 1;
                s <= 2'd2; c <= 7'd67;
                if (y == 34'd0) st <= S_BCD;
            end
            S_SCALE: begin                                      // 被除數先乘 1000，商就有三位小數
                x <= x10; c <= c - 7'd1;
                if (y == 34'd0) begin err <= 2'd1; done <= 1'b1; st <= S_IDLE; end
                else if (c == 7'd0) begin c <= 7'd43; st <= S_DIV; end
            end
            S_DIV: begin                                        // 移位相減，商從右邊移入 x
                x   <= {x[66:0], ~rsu[34]};
                rem <= rsu[34] ? rsh[33:0] : rsu[33:0];
                c   <= c - 7'd1;
                if (c == 7'd0) st <= S_QUO;
            end
            S_QUO: begin m <= {24'd0, x[43:0]}; s <= 2'd1; c <= 7'd67; st <= S_BCD; end
            S_BCD: begin                                        // 二進位 -> BCD
                d <= {adj[78:0], m[67]}; m <= m << 1; c <= c - 7'd1; rnd <= 1'b0;
                if (c == 7'd0) st <= S_FIT;
            end
            S_FIT:                                              // 四捨五入到兩位小數
                if (s != 2'd0) begin rnd <= (d[3:0] >= 4'd5); d <= d >> 4; s <= s - 2'd1; end
                else if (rnd) begin d[43:0] <= inc; rnd <= 1'b0; end
                else if (d[79:40] != 40'd0) begin err <= 2'd2; done <= 1'b1; st <= S_IDLE; end
                else st <= S_OUT;
            default: begin
                if (d[7:0] == 8'd0)      begin r_d <= d[39:0] >> 8; r_s <= 2'd0; r_n <= ndig(d[39:8]); end
                else if (d[3:0] == 4'd0) begin r_d <= d[39:0] >> 4; r_s <= 2'd1; r_n <= ndig(d[39:8]) + 4'd1; end
                else                     begin r_d <= d[39:0];      r_s <= 2'd2; r_n <= ndig(d[39:8]) + 4'd2; end
                if (d[39:0] == 40'd0) r_neg <= 1'b0;
                done <= 1'b1; st <= S_IDLE;
            end
        endcase
    end
endmodule
