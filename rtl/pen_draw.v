`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// pen_draw : 筆刷引擎
//   start : 從 (x0,y0) 到 (x1,y1) 用 Bresenham 走線，每一點蓋一個半徑 r 的圓，先畫在「目前這一筆」的暫存層
//   commit: 一筆畫完，把暫存層併入畫布；cancel: 放棄這一筆。兩者都會清空暫存層
//           lead = 1 時這一段可能只是移到起筆點的路徑，寫入畫布時每一點都做記號 (cv_lead)
//   clr_req: 把畫布與暫存層填 0。以上三種在引擎忙碌時會先記著
//   只畫在畫布範圍 y = 40..199 內；ink / b* 為算術畫布上是否有筆跡與其外框，mark = 有做過記號的，body / m* = 沒有記號的部分
// ---------------------------------------------------------------------------
module pen_draw (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire [8:0]  x0, x1,
    input  wire [7:0]  y0, y1,
    input  wire [3:0]  r,
    input  wire        commit,
    input  wire        lead,
    input  wire        cancel,
    input  wire        clr_req,
    input  wire        track,        // 1 = 畫的是算術畫布，要更新 ink 與外框
    output wire        busy,
    // 暫存層 (位址後 2 個時脈讀到 cur_q)
    output reg         cur_we, cur_d,
    output reg  [16:0] cur_a,
    input  wire        cur_q,
    // 畫布
    output reg         cv_we, cv_clr,     // cv_clr = 1: 這次寫入的是 0
    output reg         cv_lead,
    output reg  [16:0] cv_a,
    output reg         ink,
    output reg  [8:0]  bx0, bx1,
    output reg  [7:0]  by0, by1,
    output reg         mark, body,
    output reg  [8:0]  mx0, mx1,
    output reg  [7:0]  my0, my1
);
    localparam S_IDLE = 3'd0, S_STAMP = 3'd1, S_STEP = 3'd2, S_CLR = 3'd3, S_MERGE = 3'd4, S_WAIT = 3'd5, S_WIPE = 3'd6;
    reg [2:0] st;
    reg       clr_p, com_p, can_p, lead_p;       // 等待執行的要求
    reg signed [10:0] x, y, ex, ey, dx, dy, err;
    reg               sx, sy;            // 1 = 遞增
    reg signed [5:0]  ox, oy;
    reg signed [5:0]  rs;
    reg [8:0]         r2;
    // 管線
    reg               p1, p2;
    reg signed [10:0] px, py, px2, py2;
    reg [11:0]        d2;
    // 這一筆的外框
    reg               has;
    reg [8:0]         sx0, sx1;
    reg [7:0]         sy0, sy1;
    reg [16:0]        a_end, a1, a2;
    reg [1:0]         mv;
    reg [2:0]         wt;

    wire pipe = p1 || p2 || cur_we || cv_we || (mv != 2'd0);
    assign busy = (st != S_IDLE) || clr_p || clr_req || com_p || commit || can_p || cancel || pipe;

    wire signed [11:0] e2 = {err, 1'b0};
    wire step_x = (e2 >= dy);
    wire step_y = (e2 <= dx);
    function [16:0] row(input [7:0] v); row = {1'b0, v, 8'd0} + {3'd0, v, 6'd0}; endfunction      // v * 320
    wire in_rng = (px2 >= 0) && (px2 < 320) && (py2 >= 40) && (py2 < 200);

    always @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE; clr_p <= 1'b1; com_p <= 1'b0; can_p <= 1'b0; p1 <= 1'b0; p2 <= 1'b0; mv <= 2'd0; wt <= 3'd0;
            cur_we <= 1'b0; cur_d <= 1'b0; cur_a <= 17'd0; cv_we <= 1'b0; cv_clr <= 1'b0; cv_a <= 17'd0; a_end <= 17'd0;
            ink <= 1'b0; bx0 <= 9'd511; bx1 <= 9'd0; by0 <= 8'd255; by1 <= 8'd0; lead_p <= 1'b0; cv_lead <= 1'b0;
            mark <= 1'b0; body <= 1'b0; mx0 <= 9'd511; mx1 <= 9'd0; my0 <= 8'd255; my1 <= 8'd0;
            has <= 1'b0; sx0 <= 9'd511; sx1 <= 9'd0; sy0 <= 8'd255; sy1 <= 8'd0;
        end else begin
            p1 <= 1'b0; cur_we <= 1'b0; cv_we <= 1'b0; cv_clr <= 1'b0;
            if (clr_req) clr_p <= 1'b1;
            if (commit)  begin com_p <= 1'b1; lead_p <= lead; end
            if (cancel)  can_p <= 1'b1;

            // 圓形判斷 -> 位址
            p2  <= p1 && (d2 <= {3'd0, r2});
            px2 <= px; py2 <= py;
            if (p2 && in_rng) begin
                cur_we <= 1'b1; cur_d <= 1'b1; cur_a <= row(py2[7:0]) + {8'd0, px2[8:0]}; has <= 1'b1;
                if (px2[8:0] < sx0) sx0 <= px2[8:0];
                if (px2[8:0] > sx1) sx1 <= px2[8:0];
                if (py2[7:0] < sy0) sy0 <= py2[7:0];
                if (py2[7:0] > sy1) sy1 <= py2[7:0];
            end

            // 併入畫布: 讀暫存層，2 個時脈後寫入畫布
            mv <= {mv[0], st == S_MERGE}; a1 <= cur_a; a2 <= a1;
            if (mv[1] && cur_q) begin cv_we <= 1'b1; cv_a <= a2; end

            case (st)
                S_IDLE: if (!pipe) begin
                    if (clr_p) begin
                        st <= S_CLR; clr_p <= 1'b0;
                        cur_we <= 1'b1; cur_d <= 1'b0; cur_a <= 17'd0; cv_we <= 1'b1; cv_clr <= 1'b1; cv_a <= 17'd0;
                    end else if (com_p || can_p) begin
                        com_p <= 1'b0; can_p <= 1'b0; cv_lead <= lead_p;
                        cur_a <= row(sy0); a_end <= row(sy1) + 17'd319;
                        if (has) begin
                            st <= can_p ? S_WIPE : S_MERGE;
                            if (can_p) begin cur_we <= 1'b1; cur_d <= 1'b0; end
                            else if (track) begin
                                ink <= 1'b1;
                                if (sx0 < bx0) bx0 <= sx0;
                                if (sx1 > bx1) bx1 <= sx1;
                                if (sy0 < by0) by0 <= sy0;
                                if (sy1 > by1) by1 <= sy1;
                                if (lead_p) mark <= 1'b1;
                                else begin
                                    body <= 1'b1;
                                    if (sx0 < mx0) mx0 <= sx0;
                                    if (sx1 > mx1) mx1 <= sx1;
                                    if (sy0 < my0) my0 <= sy0;
                                    if (sy1 > my1) my1 <= sy1;
                                end
                            end
                        end
                    end else if (start) begin
                        x <= {2'b0, x0}; y <= {3'b0, y0}; ex <= {2'b0, x1}; ey <= {3'b0, y1};
                        sx <= (x1 >= x0); sy <= (y1 >= y0);
                        dx <= (x1 >= x0) ? {2'b0, x1} - {2'b0, x0} : {2'b0, x0} - {2'b0, x1};
                        dy <= (y1 >= y0) ? {3'b0, y0} - {3'b0, y1} : {3'b0, y1} - {3'b0, y0};   // 負值
                        err <= ((x1 >= x0) ? {2'b0, x1} - {2'b0, x0} : {2'b0, x0} - {2'b0, x1}) +
                               ((y1 >= y0) ? {3'b0, y0} - {3'b0, y1} : {3'b0, y1} - {3'b0, y0});
                        rs <= {2'b0, r}; r2 <= r * r + r / 2;
                        ox <= -$signed({2'b0, r}); oy <= -$signed({2'b0, r});
                        st <= S_STAMP;
                    end
                end
                S_STAMP: begin
                    p1 <= 1'b1; px <= x + ox; py <= y + oy; d2 <= ox * ox + oy * oy;
                    if (ox == rs) begin
                        ox <= -rs;
                        if (oy == rs) begin oy <= -rs; st <= S_STEP; end
                        else oy <= oy + 6'sd1;
                    end else ox <= ox + 6'sd1;
                end
                S_STEP: if (x == ex && y == ey) st <= S_IDLE;
                else begin
                    err <= err + (step_x ? dy : 11'sd0) + (step_y ? dx : 11'sd0);
                    if (step_x) x <= sx ? x + 11'sd1 : x - 11'sd1;
                    if (step_y) y <= sy ? y + 11'sd1 : y - 11'sd1;
                    st <= S_STAMP;
                end
                S_CLR:
                    if (cur_a == 17'd76799) begin
                        st <= S_IDLE; has <= 1'b0; sx0 <= 9'd511; sx1 <= 9'd0; sy0 <= 8'd255; sy1 <= 8'd0;
                        if (track) begin
                            ink <= 1'b0; bx0 <= 9'd511; bx1 <= 9'd0; by0 <= 8'd255; by1 <= 8'd0;
                            mark <= 1'b0; body <= 1'b0; mx0 <= 9'd511; mx1 <= 9'd0; my0 <= 8'd255; my1 <= 8'd0;
                        end
                    end else begin
                        cur_we <= 1'b1; cur_d <= 1'b0; cur_a <= cur_a + 17'd1;
                        cv_we <= 1'b1; cv_clr <= 1'b1; cv_a <= cur_a + 17'd1;
                    end
                S_MERGE: if (cur_a == a_end) begin st <= S_WAIT; wt <= 3'd0; end else cur_a <= cur_a + 17'd1;
                S_WAIT: begin                            // 等最後幾點寫完，再清暫存層
                    wt <= wt + 3'd1;
                    if (wt == 3'd5) begin st <= S_WIPE; cur_a <= row(sy0); cur_we <= 1'b1; cur_d <= 1'b0; end
                end
                default:                                 // S_WIPE
                    if (cur_a == a_end) begin
                        st <= S_IDLE; has <= 1'b0; sx0 <= 9'd511; sx1 <= 9'd0; sy0 <= 8'd255; sy1 <= 8'd0;
                    end else begin cur_we <= 1'b1; cur_d <= 1'b0; cur_a <= cur_a + 17'd1; end
            endcase
        end
    end
endmodule
