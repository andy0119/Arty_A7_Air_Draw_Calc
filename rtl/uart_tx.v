`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// uart_tx : 序列埠傳送，8N1 (DIV = SYS_HZ / BAUD)
// ---------------------------------------------------------------------------
module uart_tx #(
    parameter integer DIV = 108
)(
    input  wire       clk,
    input  wire       rst,
    input  wire       valid,
    input  wire [7:0] data,
    output reg        busy,
    output reg        txd
);
    reg [9:0]  sh;
    reg [3:0]  n;
    reg [15:0] cnt;

    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; txd <= 1'b1; sh <= 10'h3FF; n <= 4'd0; cnt <= 16'd0;
        end else if (!busy) begin
            txd <= 1'b1;
            if (valid) begin
                sh <= {1'b1, data, 1'b0};
                busy <= 1'b1; n <= 4'd0; cnt <= 16'd0;
            end
        end else begin
            txd <= sh[0];
            if (cnt == DIV - 1) begin
                cnt <= 16'd0;
                sh  <= {1'b1, sh[9:1]};
                if (n == 4'd9) busy <= 1'b0;
                else n <= n + 4'd1;
            end else cnt <= cnt + 16'd1;
        end
    end
endmodule
