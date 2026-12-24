`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// sccb_master : OV5640 SCCB (I2C 相容) 主控端，16-bit 暫存器位址
//   寫入: START, DEV_W, ADDR_H, ADDR_L, DATA, STOP
//   讀取: START, DEV_W, ADDR_H, ADDR_L, STOP, START, DEV_R, (讀 1 byte + NACK), STOP
//   SDA 為開汲極 (sda_oe=1 時拉低)，SCL 為推挽輸出。
// ---------------------------------------------------------------------------
module sccb_master #(
    parameter integer SYS_HZ   = 100_000_000,
    parameter integer SCCB_HZ  = 50_000,
    parameter [7:0]   DEV_ADDR = 8'h78          // OV5640 寫入位址 (7-bit 0x3C)
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        start,      // 單一週期脈波
    input  wire        rw,         // 1 = 讀, 0 = 寫
    input  wire [15:0] addr,
    input  wire [7:0]  wdata,
    output reg         busy,
    output reg         done,       // 單一週期脈波
    output reg  [7:0]  rdata,
    output reg         nack,       // 本次交易中出現過 NACK
    output reg         scl,
    output reg         sda_oe,
    input  wire        sda_in
);
    localparam integer QDIV = SYS_HZ / (SCCB_HZ * 4);   // 每 1/4 位元時間

    localparam [2:0] OP_START = 3'd0, OP_STOP = 3'd1, OP_TX = 3'd2,
                     OP_RX    = 3'd3, OP_END  = 3'd4;

    reg [15:0] qcnt;
    reg [3:0]  step;
    reg [1:0]  ph;
    reg [3:0]  bitn;
    reg [8:0]  sh;
    reg        r_rw;
    reg [15:0] r_addr;
    reg [7:0]  r_wd;
    (* ASYNC_REG = "TRUE" *) reg [1:0] sda_s;

    // ---- 依步驟產生操作 -------------------------------------------------
    reg [2:0] op;
    reg [7:0] ob;
    always @* begin
        op = OP_END; ob = 8'h00;
        if (!r_rw) begin
            case (step)
                4'd0: op = OP_START;
                4'd1: begin op = OP_TX; ob = DEV_ADDR;      end
                4'd2: begin op = OP_TX; ob = r_addr[15:8];  end
                4'd3: begin op = OP_TX; ob = r_addr[7:0];   end
                4'd4: begin op = OP_TX; ob = r_wd;          end
                4'd5: op = OP_STOP;
                default: op = OP_END;
            endcase
        end else begin
            case (step)
                4'd0: op = OP_START;
                4'd1: begin op = OP_TX; ob = DEV_ADDR;         end
                4'd2: begin op = OP_TX; ob = r_addr[15:8];     end
                4'd3: begin op = OP_TX; ob = r_addr[7:0];      end
                4'd4: op = OP_STOP;
                4'd5: op = OP_START;
                4'd6: begin op = OP_TX; ob = DEV_ADDR | 8'h01; end
                4'd7: op = OP_RX;
                4'd8: op = OP_STOP;
                default: op = OP_END;
            endcase
        end
    end

    wire       tick = (qcnt == QDIV - 1);
    wire [8:0] cur  = (bitn == 4'd0) ? {ob, 1'b1} : sh;   // 第 9 位元 = 釋放 (ACK 位置)

    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; done <= 1'b0; nack <= 1'b0; rdata <= 8'h00;
            scl <= 1'b1; sda_oe <= 1'b0; qcnt <= 16'd0;
            step <= 4'd0; ph <= 2'd0; bitn <= 4'd0; sh <= 9'h1FF;
            r_rw <= 1'b0; r_addr <= 16'h0; r_wd <= 8'h0; sda_s <= 2'b11;
        end else begin
            sda_s <= {sda_s[0], sda_in};
            done  <= 1'b0;

            if (!busy) begin
                qcnt <= 16'd0;
                scl  <= 1'b1;
                sda_oe <= 1'b0;
                if (start) begin
                    busy <= 1'b1; nack <= 1'b0;
                    r_rw <= rw; r_addr <= addr; r_wd <= wdata;
                    step <= 4'd0; ph <= 2'd0; bitn <= 4'd0;
                end
            end else if (tick) begin
                qcnt <= 16'd0;
                case (op)
                    OP_START: begin
                        case (ph)
                            2'd0: begin scl <= 1'b0; sda_oe <= 1'b0; end
                            2'd1: scl <= 1'b1;
                            2'd2: sda_oe <= 1'b1;           // SDA 下降 (SCL 高) = START
                            2'd3: begin scl <= 1'b0; step <= step + 4'd1; end
                        endcase
                        ph <= ph + 2'd1;
                    end
                    OP_STOP: begin
                        case (ph)
                            2'd0: begin scl <= 1'b0; sda_oe <= 1'b1; end
                            2'd1: scl <= 1'b1;
                            2'd2: sda_oe <= 1'b0;           // SDA 上升 (SCL 高) = STOP
                            2'd3: step <= step + 4'd1;
                        endcase
                        ph <= ph + 2'd1;
                    end
                    OP_TX: begin
                        case (ph)
                            2'd0: begin scl <= 1'b0; sda_oe <= ~cur[8]; sh <= cur; end
                            2'd1: scl <= 1'b1;
                            2'd2: if (bitn == 4'd8 && sda_s[1]) nack <= 1'b1;
                            2'd3: begin
                                scl <= 1'b0;
                                sh  <= {sh[7:0], 1'b1};
                                if (bitn == 4'd8) begin bitn <= 4'd0; step <= step + 4'd1; end
                                else bitn <= bitn + 4'd1;
                            end
                        endcase
                        ph <= ph + 2'd1;
                    end
                    OP_RX: begin
                        case (ph)
                            2'd0: begin scl <= 1'b0; sda_oe <= 1'b0; end   // 讀取及最後 NACK 都釋放 SDA
                            2'd1: scl <= 1'b1;
                            2'd2: if (bitn < 4'd8) rdata <= {rdata[6:0], sda_s[1]};
                            2'd3: begin
                                scl <= 1'b0;
                                if (bitn == 4'd8) begin bitn <= 4'd0; step <= step + 4'd1; end
                                else bitn <= bitn + 4'd1;
                            end
                        endcase
                        ph <= ph + 2'd1;
                    end
                    default: begin  // OP_END
                        busy <= 1'b0; done <= 1'b1;
                        scl <= 1'b1; sda_oe <= 1'b0;
                    end
                endcase
            end else begin
                qcnt <= qcnt + 16'd1;
            end
        end
    end
endmodule
