`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// debounce : 按鍵去彈跳，每 CNT 個時脈取樣一次，輸出按下瞬間的單一週期脈波與目前電位
// ---------------------------------------------------------------------------
module debounce #(
    parameter integer N   = 4,
    parameter integer CNT = 1_000_000
)(
    input  wire         clk,
    input  wire [N-1:0] in,
    output reg  [N-1:0] press,
    output wire [N-1:0] level         // 去彈跳後的電位 (按住 = 1)
);
    (* ASYNC_REG = "TRUE" *) reg [N-1:0] s0, s1;
    reg [N-1:0] state = {N{1'b0}};
    reg [31:0]  cnt   = 32'd0;
    assign level = state;
    always @(posedge clk) begin
        s0 <= in; s1 <= s0;
        press <= {N{1'b0}};
        if (cnt == CNT - 1) begin
            cnt   <= 32'd0;
            press <= s1 & ~state;
            state <= s1;
        end else cnt <= cnt + 32'd1;
    end
endmodule
