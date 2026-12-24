`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// bg_mask : 自動忽略背景裡不會動的同色物品 (綠色的盆栽、藍色的椅子 ...)
//   畫面分成 80x60 格，每格 8x8 點，每 16 張影格 (約 1 秒) 統計一次:
//     格內至少 DENSE 個點是目標顏色 -> 計數加 1 (最多 15)，否則減 6
//   計數到 12 (同一個位置大約 12 秒都是目標顏色) 就視為背景，這一格的 ign = 1
//   筆會移動，所以不會被忽略；真的停在同一處太久時，移動一下就恢復
//   valid / x / y 是原始像素；match 與 ign 都晚一個時脈，彼此對齊
// ---------------------------------------------------------------------------
module bg_mask #(
    parameter [6:0] DENSE = 7'd16
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        valid,
    input  wire [10:0] x,
    input  wire [10:0] y,
    input  wire        match,
    input  wire        frame_sync,
    output wire        ign
);
    (* ram_style = "block" *)       reg [3:0] st   [0:8191];      // 每格的計數
    (* ram_style = "distributed" *) reg [6:0] rowc [0:127];       // 目前這一排格子累積的點數
    integer i;
    initial begin
        for (i = 0; i < 8192; i = i + 1) st[i] = 4'd0;
        for (i = 0; i < 128;  i = i + 1) rowc[i] = 7'd0;
    end

    reg        v1;
    reg [9:0]  x1;
    reg [8:0]  y1;
    reg [3:0]  q, acc, fc;
    assign ign = &q[3:2];

    wire [3:0] acc_n = ((x1[2:0] == 3'd0) ? 4'd0 : acc) + {3'd0, match};
    wire [6:0] sum   = ((y1[2:0] == 3'd0) ? 7'd0 : rowc[x1[9:3]]) + {3'd0, acc_n};
    wire       h_end = v1 && (&x1[2:0]);
    wire [3:0] q_n   = (sum >= DENSE) ? ((q == 4'd15) ? 4'd15 : q + 4'd1) : ((q > 4'd6) ? q - 4'd6 : 4'd0);

    always @(posedge clk) begin
        if (valid) begin
            q  <= st[{y[8:3], x[9:3]}];
            x1 <= x[9:0]; y1 <= y[8:0];
        end
        if (h_end && (&y1[2:0]) && fc == 4'd0) st[{y1[8:3], x1[9:3]}] <= q_n;
        if (h_end) rowc[x1[9:3]] <= sum;
        if (v1) acc <= acc_n;
    end
    always @(posedge clk)
        if (rst) begin v1 <= 1'b0; fc <= 4'd0; end
        else begin
            v1 <= valid && (x < 11'd640) && (y < 11'd480);
            if (frame_sync) fc <= fc + 4'd1;
        end
endmodule
