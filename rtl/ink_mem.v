`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// ink_mem : 320x240 畫布。A 埠 (系統時脈) 畫圖 / 讀取，B 埠 (像素時脈) 顯示
//   兩埠讀取延遲都是 2 個時脈
// ---------------------------------------------------------------------------
module ink_mem #(parameter integer W = 2)(
    input  wire         clka,
    input  wire         wea,
    input  wire [16:0]  addra,
    input  wire [W-1:0] dina,
    output reg  [W-1:0] douta,
    input  wire         clkb,
    input  wire [16:0]  addrb,
    output reg  [W-1:0] doutb
);
    (* ram_style = "block" *) reg [W-1:0] mem [0:76799];
    integer i, j;
    initial for (j = 0; j < 240; j = j + 1) for (i = 0; i < 320; i = i + 1) mem[j*320 + i] = {W{1'b0}};
    reg [W-1:0] a0, b0;
    always @(posedge clka) begin
        if (wea) mem[addra] <= dina;
        else     a0 <= mem[addra];
        douta <= a0;
    end
    always @(posedge clkb) begin b0 <= mem[addrb]; doutb <= b0; end
endmodule
