`timescale 1ps/1ps
// ---------------------------------------------------------------------------
// fast_cells : 讓合成後的電路模擬得快一點 (tools/gate_test.py 使用，不會放進 FPGA)
//   Xilinx 的模型有很多這裡用不到的判斷 (反相的時脈、時序檢查)，這裡只留下功能，整體快約 2.5 倍。
//   名稱和腳位相同，編譯時會取代 unisims 的版本。沒有列出反相參數，電路要是用到，編譯時會直接報錯。
//   輸入是未知值 (x) 時，結果也要和 Xilinx 的模型相同: 例如 LUT 的其他輸入已經決定結果時，輸出就不是未知值。
//   少了這一點，記憶體同時讀寫產生的一個未知值會一直留在 HDMI 編碼器裡，整張畫面都變成未知。
// ---------------------------------------------------------------------------
package fast_cells_pkg;
    // 有未知的輸入: 所有可能的結果都一樣時才有確定的輸出
    function automatic logic lut_x(input logic [63:0] t, input logic [5:0] s);
        logic any = 1'b0;
        lut_x = 1'bx;
        for (int k = 0; k < 64; k++)
            if ((|(k[5:0] ^ s)) !== 1'b1) begin
                if (!any) lut_x = t[k]; else if (lut_x !== t[k]) return 1'bx;
                any = 1'b1;
            end
    endfunction
endpackage
import fast_cells_pkg::*;

module FDRE #(parameter [0:0] INIT = 1'b0) (output reg Q, input C, CE, D, R);
    initial Q = INIT;
    always @(posedge C) if (!glbl.GSR) begin
        if (R || (R === 1'bx && Q === 1'b0)) begin if (Q !== 1'b0) Q <= #100 1'b0; end
        else if (CE) begin if (Q !== D) Q <= #100 D; end
    end
endmodule

module FDSE #(parameter [0:0] INIT = 1'b1) (output reg Q, input C, CE, D, S);
    initial Q = INIT;
    always @(posedge C) if (!glbl.GSR) begin
        if (S || (S === 1'bx && Q === 1'b1)) begin if (Q !== 1'b1) Q <= #100 1'b1; end
        else if (CE) begin if (Q !== D) Q <= #100 D; end
    end
endmodule

module LUT1 #(parameter [1:0]  INIT = 2'd0)  (output O, input I0);
    wire s = I0;                             assign O = (s === 1'bx)  ? lut_x(INIT, {5'd0, s}) : INIT[s]; endmodule
module LUT2 #(parameter [3:0]  INIT = 4'd0)  (output O, input I0, I1);
    wire [1:0] s = {I1, I0};                 assign O = (^s === 1'bx) ? lut_x(INIT, {4'd0, s}) : INIT[s]; endmodule
module LUT3 #(parameter [7:0]  INIT = 8'd0)  (output O, input I0, I1, I2);
    wire [2:0] s = {I2, I1, I0};             assign O = (^s === 1'bx) ? lut_x(INIT, {3'd0, s}) : INIT[s]; endmodule
module LUT4 #(parameter [15:0] INIT = 16'd0) (output O, input I0, I1, I2, I3);
    wire [3:0] s = {I3, I2, I1, I0};         assign O = (^s === 1'bx) ? lut_x(INIT, {2'd0, s}) : INIT[s]; endmodule
module LUT5 #(parameter [31:0] INIT = 32'd0) (output O, input I0, I1, I2, I3, I4);
    wire [4:0] s = {I4, I3, I2, I1, I0};     assign O = (^s === 1'bx) ? lut_x(INIT, {1'd0, s}) : INIT[s]; endmodule
module LUT6 #(parameter [63:0] INIT = 64'd0) (output O, input I0, I1, I2, I3, I4, I5);
    wire [5:0] s = {I5, I4, I3, I2, I1, I0}; assign O = (^s === 1'bx) ? lut_x(INIT, s) : INIT[s]; endmodule

module MUXF7 (output reg O, input I0, I1, S);
    always @(*) if (S) O = I1; else O = I0;
endmodule

module CARRY4 (output [3:0] CO, O, input CI, CYINIT, input [3:0] DI, S);
    reg [4:0] c;
    always @(*) begin
        c[0] = ((CI !== 1'bz) && CI) || ((CYINIT !== 1'bz) && CYINIT);      // 沒有接的腳位當作 0
        c[1] = (S[0] & c[0]) | (~S[0] & DI[0]); c[2] = (S[1] & c[1]) | (~S[1] & DI[1]);
        c[3] = (S[2] & c[2]) | (~S[2] & DI[2]); c[4] = (S[3] & c[3]) | (~S[3] & DI[3]);
    end
    assign CO = c[4:1], O = S ^ c[3:0];
endmodule
