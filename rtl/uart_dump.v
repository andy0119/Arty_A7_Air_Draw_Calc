`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// uart_dump : 選用的電腦傳輸 (不接電腦也能正常操作)
//   save : 55 AA "IMC" + 38400 bytes，塗鴉畫布 320x240，每點 4 bit (顏色 0..7，0 = 空白)，先傳的點在高位
//   digit: 55 AA "DIG" + 辨識結果 (bit7 = 1 表示沒把握) + 400 bytes (20x20，每格 0..16)
// ---------------------------------------------------------------------------
module uart_dump (
    input  wire        clk,
    input  wire        rst,
    input  wire        save,
    input  wire        dig,
    input  wire [7:0]  dig_res,
    output wire        saving,          // 傳塗鴉中 (畫布讀取埠被佔用)
    output reg  [16:0] ink_addr,        // 位址後 2 個時脈有資料
    input  wire [2:0]  ink_q,
    output reg  [8:0]  img_addr,        // 位址後 1 個時脈有資料
    input  wire [4:0]  img_q,
    output reg         tx_v,
    output reg  [7:0]  tx_d,
    input  wire        tx_busy
);
    localparam S_IDLE = 3'd0, S_HDR = 3'd1, S_RES = 3'd2, S_RD = 3'd3, S_BYTE = 3'd4, S_NEXT = 3'd5;
    reg [2:0] st, n;
    reg       px;                       // 一個位元組的第幾點
    reg [2:0] wt;
    reg       is_dig;
    reg [7:0] sh;
    assign saving = (st != S_IDLE) && !is_dig;
    wire rdy = !tx_busy && !tx_v;
    always @(posedge clk) begin
        tx_v <= 1'b0;
        if (rst) begin
            st <= S_IDLE; n <= 3'd0; px <= 1'b0; wt <= 3'd0; is_dig <= 1'b0; sh <= 8'd0; tx_d <= 8'd0;
            ink_addr <= 17'd0; img_addr <= 9'd0;
        end else case (st)
            S_IDLE: if (save || dig) begin
                is_dig <= !save; n <= 3'd0; ink_addr <= 17'd0; img_addr <= 9'd0; px <= 1'b0; wt <= 3'd0; st <= S_HDR;
            end
            S_HDR: if (rdy) begin
                tx_v <= 1'b1; n <= n + 3'd1;
                case (n)
                    3'd0: tx_d <= 8'h55;
                    3'd1: tx_d <= 8'hAA;
                    3'd2: tx_d <= is_dig ? "D" : "I";
                    3'd3: tx_d <= is_dig ? "I" : "M";
                    default: begin tx_d <= is_dig ? "G" : "C"; st <= is_dig ? S_RES : S_RD; end
                endcase
            end
            S_RES: if (rdy) begin tx_v <= 1'b1; tx_d <= dig_res; st <= S_RD; end
            S_RD: begin
                wt <= wt + 3'd1;
                if (wt == 3'd3) begin
                    wt <= 3'd0; sh <= {sh[3:0], 1'b0, ink_q}; px <= ~px;
                    if (is_dig) begin sh <= {3'd0, img_q}; px <= 1'b0; st <= S_BYTE; end
                    else if (px) st <= S_BYTE;
                    else ink_addr <= ink_addr + 17'd1;
                end
            end
            S_BYTE: if (rdy) begin tx_v <= 1'b1; tx_d <= sh; st <= S_NEXT; end
            default: begin
                st <= S_RD; ink_addr <= ink_addr + 17'd1; img_addr <= img_addr + 9'd1;
                if (is_dig ? (img_addr == 9'd399) : (ink_addr == 17'd76799)) st <= S_IDLE;
            end
        endcase
    end
endmodule
