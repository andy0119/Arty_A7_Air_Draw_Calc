`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// ov5640_ctrl : 上電時序 -> 讀晶片 ID (0x300A/0x300B) -> 寫入初始化暫存器表
//   暫存器表在 ov5640_regs.vh (640x480 RGB565，和 ARTY_A7_shape_color_distance_estimation 專題相同)
//   表中位址 0xFFFF 代表「延遲 data 毫秒」
//   讀不到 ID 時換另一種接法 (map_sel) 再試；但在這個接法讀到過 ID、而且影像還在送的時候不換，
//     換過去會讓 XCLK 的輸出撞到相機的 PCLK 輸出 (兩邊同時驅動同一支腳)
//   連續 8 次讀不到 (沒接相機) 之後放慢: 每次試完把 XCLK 關掉 480 ms
//   寫暫存器時相機沒有回應 (NACK)，同一個再寫，最多 4 次
// ---------------------------------------------------------------------------
module ov5640_ctrl #(
    parameter integer SYS_HZ  = 100_000_000,
    parameter integer SCCB_HZ = 50_000
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        restart,     // 重新初始化相機
    input  wire        live,        // 影像正在送
    output reg         xclk_en,     // 1 = 輸出 XCLK 給相機
    output reg         cam_rst_n,
    output reg         cam_pwdn,
    output wire        scl,
    output wire        sda_oe,
    input  wire        sda_in,
    output reg         init_done,
    output reg  [15:0] chip_id,
    output reg  [7:0]  err_cnt,
    output reg         map_sel,     // 腳位接法 (讀不到 ID 時自動切換)
    output reg  [7:0]  tries        // 嘗試讀 ID 的次數
);
    `include "ov5640_regs.vh"

    localparam integer MS = SYS_HZ / 1000;

    localparam [3:0] S_DLY   = 4'd0,  S_PWR1 = 4'd1, S_PWR2 = 4'd2,
                     S_ID_H  = 4'd3,  S_ID_HW = 4'd4,
                     S_ID_L  = 4'd5,  S_ID_LW = 4'd6,
                     S_TBL   = 4'd7,  S_TBL_W = 4'd8,
                     S_DONE  = 4'd9,  S_WAKE = 4'd10;

    reg [3:0]  st, st_next;
    reg [31:0] ms_cnt;
    reg [8:0]  ms_left;
    reg [9:0]  idx;
    reg [1:0]  retry;
    reg        map_ok;               // 目前的接法讀到過正確的 ID
    wire       keep = map_ok && live && !tries[7];

    reg        s_start, s_rw;
    reg [15:0] s_addr;
    reg [7:0]  s_wdata;
    wire       s_busy, s_done, s_nack;
    wire [7:0] s_rdata;

    sccb_master #(.SYS_HZ(SYS_HZ), .SCCB_HZ(SCCB_HZ)) u_sccb (
        .clk(clk), .rst(rst | restart),
        .start(s_start), .rw(s_rw), .addr(s_addr), .wdata(s_wdata),
        .busy(s_busy), .done(s_done), .rdata(s_rdata), .nack(s_nack),
        .scl(scl), .sda_oe(sda_oe), .sda_in(sda_in)
    );

    wire [23:0] ent = reg_rom(idx);

    always @(posedge clk) begin
        if (rst || restart) begin
            cam_pwdn  <= 1'b1;
            cam_rst_n <= 1'b0;
            init_done <= 1'b0;
            chip_id   <= 16'h0000;
            err_cnt   <= 8'd0;
            tries     <= 8'd0;
            if (rst) begin map_sel <= 1'b0; map_ok <= 1'b0; end   // 重新初始化時保留目前接法
            xclk_en   <= 1'b1;
            retry     <= 2'd0;
            idx       <= 10'd0;
            s_start   <= 1'b0; s_rw <= 1'b0; s_addr <= 16'h0; s_wdata <= 8'h0;
            ms_cnt    <= 32'd0;
            ms_left   <= 9'd20;         // PWDN=1, RESET=0 保持 20 ms
            st        <= S_DLY;
            st_next   <= S_PWR1;
        end else begin
            s_start <= 1'b0;
            case (st)
                S_DLY: begin
                    if (ms_cnt == MS - 1) begin
                        ms_cnt <= 32'd0;
                        if (ms_left <= 9'd1) st <= st_next;
                        else ms_left <= ms_left - 9'd1;
                    end else ms_cnt <= ms_cnt + 32'd1;
                end
                S_PWR1: begin            // 退出 power-down
                    cam_pwdn <= 1'b0;
                    ms_left <= 9'd5; ms_cnt <= 32'd0; st <= S_DLY; st_next <= S_PWR2;
                end
                S_PWR2: begin            // 放開 reset，等待 30 ms 再做 SCCB
                    cam_rst_n <= 1'b1;
                    ms_left <= 9'd30; ms_cnt <= 32'd0; st <= S_DLY; st_next <= S_ID_H;
                end
                S_ID_H: begin
                    s_start <= 1'b1; s_rw <= 1'b1; s_addr <= 16'h300A; st <= S_ID_HW;
                end
                S_ID_HW: if (s_done) begin
                    chip_id[15:8] <= s_rdata;
                    if (s_nack && err_cnt != 8'hFF) err_cnt <= err_cnt + 8'd1;
                    st <= S_ID_L;
                end
                S_ID_L: begin
                    s_start <= 1'b1; s_rw <= 1'b1; s_addr <= 16'h300B; st <= S_ID_LW;
                end
                S_ID_LW: if (s_done) begin
                    chip_id[7:0] <= s_rdata;
                    if (tries != 8'hFF) tries <= tries + 8'd1;
                    if ({chip_id[15:8], s_rdata} == 16'h5640) begin
                        err_cnt <= 8'd0;
                        map_ok <= 1'b1;
                        st <= S_TBL;
                    end else begin
                        // 讀不到 ID: 換另一種接法，等 20 ms 讓相機吃到 XCLK 後再試
                        if (s_nack && err_cnt != 8'hFF) err_cnt <= err_cnt + 8'd1;
                        if (!keep) begin map_sel <= ~map_sel; map_ok <= 1'b0; end
                        ms_cnt <= 32'd0; st <= S_DLY;
                        if (!keep && tries >= 8'd8) begin
                            xclk_en <= 1'b0; ms_left <= 9'd480; st_next <= S_WAKE;
                        end else begin
                            ms_left <= 9'd20; st_next <= S_ID_H;
                        end
                    end
                end
                S_WAKE: begin
                    xclk_en <= 1'b1;
                    ms_left <= 9'd20; ms_cnt <= 32'd0; st <= S_DLY; st_next <= S_ID_H;
                end
                S_TBL: begin
                    if (idx >= REG_COUNT) begin
                        st <= S_DONE;
                    end else if (ent[23:8] == 16'hFFFF) begin
                        idx <= idx + 10'd1;
                        ms_left <= (ent[7:0] == 8'd0) ? 9'd1 : {1'b0, ent[7:0]};
                        ms_cnt <= 32'd0; st <= S_DLY; st_next <= S_TBL;
                    end else begin
                        s_start <= 1'b1; s_rw <= 1'b0;
                        s_addr <= ent[23:8]; s_wdata <= ent[7:0];
                        st <= S_TBL_W;
                    end
                end
                S_TBL_W: if (s_done) begin
                    st <= S_TBL;
                    if (s_nack && retry != 2'd3) retry <= retry + 2'd1;     // 同一個再寫一次
                    else begin
                        if (s_nack && err_cnt != 8'hFF) err_cnt <= err_cnt + 8'd1;
                        retry <= 2'd0;
                        idx   <= idx + 10'd1;
                    end
                end
                S_DONE: init_done <= 1'b1;
                default: st <= S_DONE;
            endcase
        end
    end
endmodule
