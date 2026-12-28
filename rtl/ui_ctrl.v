`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// ui_ctrl : 游標、下筆 / 提筆、空中停留選取、模式切換
//
//  畫面 (320x240): 上工具列 y < 40，畫布 40..199，下工具列 y >= 200，每格寬 40
//    上排 0..7   塗鴉: 紅 橙 黃 綠 藍 紫 黑 橡皮      算術: ＋ － × ÷ ． ＝ 退格 清除
//    下排 8..14  塗鴉: 模式 存圖 復原 細 中 粗 清除    算術: 只有 8 = 模式。15 = 不在按鈕上
//  停留 0.5 秒選取 (模式與清除要 1 秒)；觸發後要離開格子才能再選
//
//  下筆方式
//    pen_btn = 0 (空中): 在畫布上停住 0.4 秒 -> 下筆；畫完停住 0.7 秒、遮住筆尖或離開畫布 -> 提筆
//                        剛下筆還沒移動時等 1.5 秒才提筆，讓人看到「已下筆」之後來得及開始畫
//                        也可以按 BTN0 立即下筆 / 提筆，這樣畫的線都會留著，沒有下面這些自動判斷
//                        下筆後開始移動，0.8 秒內就移進工具列 = 只是路過，這一筆會被丟掉
//                        算術模式的第一筆如果是一路往上的直線，就是休息之後移到起筆點的路徑 (數字不會這樣寫)，
//                        停住 0.4 秒就丟掉並重新下筆，和沒有不小心下筆時一樣。其他方向的直線可能是數字的一部分，
//                        所以只做記號 (st_lead) 並繼續寫，由 digit_recog 比較有沒有那一段哪個比較像數字；
//                        這時要停住 1 秒才提筆，讓剛移到起筆點的人來得及開始寫
//                        畫到一半抖出畫布邊緣 12 點以內不算離開，筆劃不會中斷，也不會選到按鈕
//                        (在按鈕上停住 0.4 秒才算離開，還在移動就是還在畫)
//    pen_btn = 1 (按鈕): 按住 BTN0 才畫，放開就提筆
//  算術模式提筆後過 1 ~ 1.4 秒 -> recog_req，先試著辨識；沒把握可能是還沒寫完，再等 1 秒才下結論
//  塗鴉模式畫完的一筆先留在暫存層 (pend = 1)，下一筆開始、存圖或換模式時才併入畫布，所以可以復原最後一筆
// ---------------------------------------------------------------------------
module ui_ctrl #(
    parameter integer MS_CYC = 100_000       // 1 ms 的時脈數
)(
    input  wire        clk,
    input  wire        rst,
    // 色筆位置 (640x480，已依畫面方向翻轉)，每個影格一次
    input  wire        fr,
    input  wire        det_v,
    input  wire [9:0]  det_x,
    input  wire [8:0]  det_y,
    input  wire        no_sig,
    // 板上控制
    input  wire [3:0]  press,
    input  wire        btn0,
    input  wire        pen_btn,
    input  wire        setup,          // 設定模式: 停止所有畫圖與選取
    input  wire        lock,           // 辨識 / 清除 / 傳圖中: 暫停畫圖與選取
    input  wire        saving,         // 傳圖中: 不能清除
    input  wire        ink,            // 算術畫布上有筆跡
    input  wire        body,           // 算術畫布上有沒做記號的筆跡
    // 狀態
    output reg         mode,           // 0 塗鴉, 1 算術
    output reg  [2:0]  color,          // 0 紅 1 橙 2 黃 3 綠 4 藍 5 紫 6 黑 7 橡皮擦
    output reg  [1:0]  size,           // 0 細 1 中 2 粗
    output reg         vis,
    output wire [9:0]  cur_x,
    output wire [8:0]  cur_y,
    output reg         pen,
    output wire        fresh,          // 剛下筆，還沒開始移動
    output reg         armed,          // 0 = 剛提筆，要先移動才能再下筆 (停著不動就會送去辨識)
    output reg         stuck,          // 1 = 提筆後在原地停了 2 秒，提醒要先移開才能再下筆
    output wire [3:0]  hold_r,         // 停留進度: 提筆時 0..12，下筆時 0..10
    output reg  [3:0]  cell_id,
    output wire [6:0]  prog,           // 停留進度 (0..127)
    // 畫圖命令
    output reg         draw,
    output reg  [8:0]  dx0, dx1,
    output reg  [7:0]  dy0, dy1,
    output reg         st_end,         // 把暫存層的這一筆併入畫布
    output reg         st_lead,        // 和 st_end 同時: 做記號，這一段可能只是移到起筆點的路徑
    output reg         st_drop,        // 丟掉暫存層的這一筆
    output reg         pend,           // 1 = 有一筆可以復原
    // 事件 (單一週期脈波)
    output reg         key_v,
    output reg  [2:0]  key,            // 1 加 2 減 3 乘 4 除 5 等於 6 小數點
    output reg         key_back,
    output reg         key_clr,
    output reg         save_req,
    output reg         recog_req,
    output wire        recog_last      // 1 = 等夠久了，認不出來就請使用者重寫；0 = 先試試看
);
    // ---- 1 ms 節拍
    reg [19:0] mc;
    reg        ms;
    always @(posedge clk) begin
        ms <= 1'b0;
        if (rst) mc <= 20'd0;
        else if (mc == MS_CYC - 1) begin mc <= 20'd0; ms <= 1'b1; end
        else mc <= mc + 20'd1;
    end

    // ---- 游標 (單位 1/4 像素): 慢的時候多平滑一點，去掉手抖；快的時候直接跟上，不會拖，筆劃的轉角也不會被磨圓
    //      和量測位置的差距 < 4 點: 移動 1/4；< 12 點: 移動 1/2；其餘直接到量測位置
    reg  [11:0] fx;
    reg  [10:0] fy;
    reg  [1:0]  lost;
    reg         upd;                       // 游標已更新，這個影格有看到色筆
    reg  signed [12:0] ex, ey;             // 差距 (fr 之前就已經穩定)
    wire [11:0] ax_e = ex[12] ? -ex[11:0] : ex[11:0];
    wire [11:0] ay_e = ey[12] ? -ey[11:0] : ey[11:0];
    reg         near, mid, fast;           // fast = 這個影格移動很快 (直接到量測位置)
    wire signed [12:0] mvx = near ? (ex + 13'sd2) >>> 2 : mid ? (ex + 13'sd1) >>> 1 : ex;
    wire signed [12:0] mvy = near ? (ey + 13'sd2) >>> 2 : mid ? (ey + 13'sd1) >>> 1 : ey;
    wire [12:0] nx = {1'b0, fx} + mvx;
    wire [12:0] ny = {2'b0, fy} + mvy;
    always @(posedge clk) begin
        ex   <= {1'b0, det_x, 2'b00} - {1'b0, fx};
        ey   <= {2'b0, det_y, 2'b00} - {2'b0, fy};
        near <= (ax_e < 12'd16) && (ay_e < 12'd16);
        mid  <= (ax_e < 12'd48) && (ay_e < 12'd48);
    end
    always @(posedge clk) begin
        upd <= 1'b0;
        if (rst || no_sig) begin
            vis <= 1'b0; lost <= 2'd0;
            if (rst) begin fx <= 12'd0; fy <= 11'd0; end
        end else if (fr) begin
            if (det_v) begin
                lost <= 2'd0; vis <= 1'b1; upd <= 1'b1; fast <= !near && !mid;
                fx <= vis ? nx[11:0] : {det_x, 2'b00};
                fy <= vis ? ny[10:0] : {det_y, 2'b00};
            end else if (vis) begin
                if (lost == 2'd2) vis <= 1'b0;     // 連續 3 格 (0.2 秒) 看不到才算消失，移動太快偶爾漏抓不會斷筆
                lost <= lost + 2'd1;
            end
        end
    end
    assign cur_x = fx[11:2];
    assign cur_y = fy[10:2];
    wire [8:0] cx = fx[11:3];
    wire [7:0] cy = fy[10:3];
    reg  [10:0] dwell;                     // 在同一個按鈕上停了幾 ms
    wire in_top  = (cy < 8'd40), in_bot = (cy >= 8'd200);
    reg  [8:0] edge_t;                     // 筆劃超出畫布、在按鈕上停住了幾 ms (移動很快或超過 STILL 點就重新算)
    wire in_edge = pen && (cy >= 8'd28) && (cy < 8'd212) && (edge_t < 9'd384);
    wire in_cv   = vis && (!in_top && !in_bot || in_edge);

    // ---- 停留選取
    wire [2:0] col = (cx >= 9'd280) ? 3'd7 : (cx >= 9'd240) ? 3'd6 : (cx >= 9'd200) ? 3'd5 : (cx >= 9'd160) ? 3'd4 :
                     (cx >= 9'd120) ? 3'd3 : (cx >= 9'd80)  ? 3'd2 : (cx >= 9'd40)  ? 3'd1 : 3'd0;
    always @(posedge clk)
        if (rst || !vis || setup)      cell_id <= 4'd15;
        else if (in_top)               cell_id <= {1'b0, col};
        else if (in_bot && (col == 3'd0 || !mode)) cell_id <= {1'b1, col};
        else                           cell_id <= 4'd15;

    reg  [3:0]  last_cell;
    reg         fired, sel;
    wire [3:0]  c_clr = mode ? 4'd7 : 4'd14;              // 「清除」的格號
    wire        slow = (cell_id == 4'd8) || (cell_id == c_clr);
    wire [10:0] need = slow ? 11'd1000 : 11'd500;
    assign prog = (fired || cell_id == 4'd15) ? 7'd0 : slow ? dwell[9:3] : dwell[8:2];
    always @(posedge clk) begin
        sel <= 1'b0;
        if (rst) begin last_cell <= 4'd15; dwell <= 11'd0; fired <= 1'b0; end
        else if (cell_id != last_cell) begin last_cell <= cell_id; dwell <= 11'd0; fired <= 1'b0; end
        else if (ms && cell_id != 4'd15 && !fired && !lock && !in_edge) begin
            if (dwell >= need - 11'd1) begin sel <= 1'b1; fired <= 1'b1; end
            else dwell <= dwell + 11'd1;
        end
    end

    // ---- 模式、顏色與按鍵事件
    wire b_act = !setup;
    reg  save_p, undo;
    always @(posedge clk) begin
        key_v <= 1'b0; key_back <= 1'b0; key_clr <= 1'b0; save_p <= 1'b0; undo <= 1'b0;
        if (rst) begin mode <= 1'b0; color <= 3'd0; size <= 2'd1; key <= 3'd0; end
        else begin
            if (sel && last_cell == 4'd8 || b_act && press[3]) mode <= ~mode;
            if (sel && last_cell == c_clr || b_act && press[2] && !saving) key_clr <= 1'b1;
            if (!mode) begin
                if (sel && last_cell < 4'd8)  color <= last_cell[2:0];
                if (sel && last_cell == 4'd9)  save_p <= 1'b1;
                if (sel && last_cell == 4'd10) undo   <= 1'b1;
                if (sel && last_cell >= 4'd11 && last_cell <= 4'd13) size <= last_cell[1:0] + 2'd1;     // 11, 12, 13 -> 0, 1, 2
                else if (b_act && press[1])   size <= (size == 2'd2) ? 2'd0 : size + 2'd1;
            end else begin
                if (sel && last_cell < 4'd6) begin
                    key_v <= 1'b1;
                    key   <= (last_cell == 4'd4) ? 3'd6 : (last_cell == 4'd5) ? 3'd5 : last_cell[2:0] + 3'd1;
                end
                if (sel && last_cell == 4'd6 || b_act && press[1]) key_back <= 1'b1;
            end
        end
    end

    // ---- 下筆 / 提筆
    //   (ax, ay) = 停留基準點，就是停下來的位置；離開基準點超過 STILL 點就重新計時。ax = 511 表示還沒有基準點
    //   first = 1: 剛下筆，還沒離開下筆的位置；stop = 1: 因為停住而提筆 (不是離開畫布)
    //   提筆後 (armed = 0) 要離開超過 STILL 點才能再下筆。算術畫布上有筆跡時，下一筆的起點常常就在旁邊，超過 NEXT 點就可以；
    //   但這麼短的距離也可能只是手抖 (nudge = 1)，所以辨識的計時照常，認出數字後就當作沒有移動過
    //   手會慢慢飄移，所以提筆後基準點每 4 個影格往現在的位置移動 1 點 (每秒 3.75 點)，只有真的移動才會離開
    //   下筆的 0.4 秒其實是 370 毫秒: 相機 6 個影格是 400 毫秒，剛好相等時會因為影格率的微小誤差多等一個影格
    localparam [9:0] STILL = 10'd12, NEXT = 10'd8;
    localparam [10:0] DOWN = 11'd369;
    reg  [8:0] ax;
    reg  [7:0] ay;
    reg  [10:0] hold;
    reg        mode_d, first, drop, lead, stop, nudge, ink_d;
    reg        manual;                         // 1 = 這一筆是按 BTN0 下筆的
    reg        marked;                         // 1 = 剛做過記號，還停在那裡
    wire       travel, maybe;
    wire [10:0] limit = !pen ? DOWN : first ? 11'd1499 : marked ? 11'd999 : 11'd699;
    wire [9:0] mx = (cx >= ax) ? {1'b0, cx} - {1'b0, ax} : {1'b0, ax} - {1'b0, cx};
    wire [8:0] my = (cy >= ay) ? {1'b0, cy} - {1'b0, ay} : {1'b0, ay} - {1'b0, cy};
    reg        away, away_n, upd2;             // 移動量先比好存起來，下一個時脈再用，時序比較寬鬆
    reg  [1:0] slip;
    always @(posedge clk) begin
        away   <= (mx > STILL) || ({1'b0, my} > STILL);
        away_n <= ((mx > NEXT) || ({1'b0, my} > NEXT)) && mode && ink;
        upd2 <= upd && !press[0];
    end
    always @(posedge clk)
        if (rst || !pen || cell_id == 4'd15 || upd2 && (away || fast)) edge_t <= 9'd0;
        else if (ms && edge_t < 9'd384)                                edge_t <= edge_t + 9'd1;
    assign fresh  = pen && first;
    assign hold_r = pen_btn ? 4'd0 : !pen ? hold[8:5] : first ? hold[10:7] : marked ? hold[10:7] + 4'd3 : hold[9:6];
    always @(posedge clk) begin
        manual <= press[0] || manual && pen;
        marked <= (marked || lead) && pen && !(upd2 && away);
        mode_d <= mode; drop <= 1'b0; lead <= 1'b0; stop <= 1'b0; ink_d <= ink; if (rst || armed) slip <= 2'd0;
        if (rst || setup || !in_cv || mode != mode_d) begin
            pen <= 1'b0; hold <= 11'd0; ax <= 9'd511; ay <= 8'd0; armed <= 1'b1; first <= 1'b0; nudge <= 1'b0;
        end else if (pen_btn) begin
            pen <= btn0; hold <= 11'd0; ax <= 9'd511; armed <= 1'b1; first <= 1'b0; nudge <= 1'b0;
        end else if (press[0]) begin
            pen <= ~pen; hold <= 11'd0; ax <= cx; ay <= cy; armed <= ~pen; first <= ~pen; nudge <= 1'b0; stop <= pen;
        end else if (upd2 && away) begin
            ax <= cx; ay <= cy; hold <= 11'd0; armed <= 1'b1; first <= 1'b0; nudge <= 1'b0;
        end else if (nudge && ink_d && !ink) begin
            pen <= 1'b0; hold <= 11'd0; ax <= cx; ay <= cy; armed <= 1'b0; first <= 1'b0; nudge <= 1'b0;     // 數字已經認出來了
        end else if (upd2 && away_n && !armed) begin
            armed <= 1'b1; nudge <= 1'b1;
        end else if (upd2 && !armed) begin
            slip <= slip + 2'd1;
            if (slip == 2'd3) begin
                if (cx != ax) ax <= (cx > ax) ? ax + 9'd1 : ax - 9'd1;
                if (cy != ay) ay <= (cy > ay) ? ay + 8'd1 : ay - 8'd1;
            end
        end else if (upd2 && fast && armed && !first && !nudge && hold < 11'd100) begin
            ax <= cx; ay <= cy; hold <= 11'd0;                                         // 還沒停下來: 基準點跟著走
        end else if (ms && !upd && armed && ax != 9'd511 && !lock) begin
            if (pen && !first && travel && hold >= DOWN) begin
                drop <= 1'b1; first <= 1'b1; hold <= 11'd0; ax <= cx; ay <= cy;                   // 只是移到起筆點: 丟掉這一筆，從這裡重新下筆
            end else if (hold == limit) begin
                pen <= ~pen; hold <= 11'd0; armed <= ~pen; first <= ~pen; ax <= cx; ay <= cy;     // 從現在的位置重新計算移動量
                stop <= pen; if (pen) nudge <= 1'b0;
            end else begin
                hold <= hold + 11'd1;
                if (pen && !first && maybe && hold == DOWN) lead <= 1'b1;                      // 可能是移動路徑: 做記號，繼續寫
            end
        end
    end

    reg [10:0] rest;                           // 提筆後在原地停了幾 ms
    always @(posedge clk) begin
        if (rst || pen || armed || mode && ink) rest <= 11'd0;
        else if (ms && rest != 11'd2000)        rest <= rest + 11'd1;
        stuck <= (rest == 11'd2000);
    end

    // ---- 畫線命令: 上一點 -> 這一點
    //   算術模式要移動超過 STILL 點才開始畫，單純停留不會留下墨點；塗鴉模式下筆就點一點
    //   一格內跳超過 80 點視為追到別的物體，不連線
    reg        have, moved;
    reg  [2:0] pen_s;                          // 下筆後等上一筆先併入畫布 (lock 會變成 1)，再開始畫
    wire [9:0] lx = (cx >= dx1) ? {1'b0, cx} - {1'b0, dx1} : {1'b0, dx1} - {1'b0, cx};
    wire [8:0] ly = (cy >= dy1) ? {1'b0, cy} - {1'b0, dy1} : {1'b0, dy1} - {1'b0, cy};
    always @(posedge clk) begin
        draw <= 1'b0;
        pen_s <= (rst || !pen || drop) ? 3'd0 : {pen_s[1:0], 1'b1};
        if (rst) begin
            have <= 1'b0; moved <= 1'b0; dx0 <= 9'd0; dx1 <= 9'd0; dy0 <= 8'd0; dy1 <= 8'd0;
        end else if (!pen || drop) begin
            have <= 1'b0; moved <= 1'b0;
        end else if (!lock && !have && pen_s[2]) begin
            have <= 1'b1; draw <= !mode;
            dx0 <= cx; dy0 <= cy; dx1 <= cx; dy1 <= cy;
        end else if (!lock && have && upd) begin
            if (lx > 10'd80 || ly > 9'd80) begin dx1 <= cx; dy1 <= cy; end
            else if (!mode || moved || lx > STILL || {1'b0, ly} > STILL) begin
                draw <= 1'b1; moved <= 1'b1;
                dx0 <= dx1; dy0 <= dy1; dx1 <= cx; dy1 <= cy;
            end
        end
    end

    // ---- 一路往上的直線: 終點比起點高 RISE 點以上、斜率大於 1/4，而且路徑沒有超出起點與終點圍成的範圍 (容許 STILL 點)
    //      RISE 太小會把「5」先寫的斜橫線也當成移動 (真人筆跡中，12 點時多筆的字有 1.9%，24 點時 0.15%)
    localparam [9:0] RISE = 10'd24;
    reg  [9:0] s_x, x_lo, x_hi, s_y, y_lo, y_hi;       // 這一筆的起點與範圍
    reg        up;
    wire [9:0] c_x = {1'b0, cx}, c_y = {2'b0, cy};
    wire [9:0] e_lo = (s_x < c_x) ? s_x : c_x, e_hi = (s_x < c_x) ? c_x : s_x;
    assign     travel = up && mode && !ink && !manual;
    //      任何方向的直線: 長度 RISE 點以上，x、y、x+y、x-y 都沒有超出起點與終點圍成的範圍。做過記號後從那裡重新算
    localparam [9:0] SKEW = 10'd16;                    // x+y、x-y 的容許範圍 (斜的方向大約 11 點)
    reg  [9:0] c_p, c_q, s_p, p_lo, p_hi, s_q, q_lo, q_hi;
    wire [9:0] f_lo = (s_y < c_y) ? s_y : c_y, f_hi = (s_y < c_y) ? c_y : s_y;
    wire [9:0] g_lo = (s_p < c_p) ? s_p : c_p, g_hi = (s_p < c_p) ? c_p : s_p;
    wire [9:0] h_lo = (s_q < c_q) ? s_q : c_q, h_hi = (s_q < c_q) ? c_q : s_q;
    reg        str_a, str_b, far;
    assign     maybe = str_a && str_b && far && mode && !body && !manual;
    always @(posedge clk) begin
        c_p <= c_x + c_y; c_q <= c_x + 10'd256 - c_y;
        if (!have || lead) begin s_p <= c_p; p_lo <= c_p; p_hi <= c_p; s_q <= c_q; q_lo <= c_q; q_hi <= c_q; end
        else begin
            if (c_p < p_lo) p_lo <= c_p;
            if (c_p > p_hi) p_hi <= c_p;
            if (c_q < q_lo) q_lo <= c_q;
            if (c_q > q_hi) q_hi <= c_q;
        end
        str_a <= (x_lo + STILL >= e_lo) && (x_hi <= e_hi + STILL) && (y_lo + STILL >= f_lo) && (y_hi <= f_hi + STILL);
        str_b <= (p_lo + SKEW >= g_lo) && (p_hi <= g_hi + SKEW) && (q_lo + SKEW >= h_lo) && (q_hi <= h_hi + SKEW);
        far  <= (e_hi - e_lo >= RISE) || (f_hi - f_lo >= RISE);
    end
    always @(posedge clk) begin
        if (!have || lead) begin s_x <= c_x; x_lo <= c_x; x_hi <= c_x; s_y <= c_y; y_lo <= c_y; y_hi <= c_y; end
        else begin
            if (c_x < x_lo) x_lo <= c_x;
            if (c_x > x_hi) x_hi <= c_x;
            if (c_y < y_lo) y_lo <= c_y;
            if (c_y > y_hi) y_hi <= c_y;
        end
        up <= (s_y >= c_y + RISE) && ({s_y - c_y, 2'b00} >= {2'b00, e_hi - e_lo}) &&
              (x_lo + STILL >= e_lo) && (x_hi <= e_hi + STILL) && (y_lo + STILL >= c_y) && (y_hi <= s_y + STILL);
    end

    // ---- 一筆結束: 留在暫存層 (塗鴉)、併入畫布 (算術)，或丟掉 (停在畫布上不小心下筆，接著就移去工具列)
    reg       pen_d, mode_p;                   // mode_p = 下筆時的模式
    reg       save_w;                          // 等上一筆併入畫布後再開始傳圖
    reg [3:0] sf, sf_end;                      // 開始移動之後過了幾個影格
    always @(posedge clk) begin
        pen_d <= pen && !rst; st_end <= 1'b0; st_lead <= 1'b0; st_drop <= 1'b0; save_req <= 1'b0;
        if (rst || !pen) sf <= 4'd0;
        else if (upd && sf != 4'd15 && !in_top && !in_bot) sf <= sf + 4'd1;
        if (pen && (!pen_d || first)) sf <= 4'd0;
        sf_end <= sf;
        if (rst) begin pend <= 1'b0; mode_p <= 1'b0; save_w <= 1'b0; end
        else begin
            if (pen && !pen_d) begin                                 // 下筆: 上一筆併入畫布
                mode_p <= mode; st_end <= pend; pend <= 1'b0;
            end else if (pen_d && !pen) begin                        // 提筆
                if (vis && (in_top || in_bot) && !pen_btn && !manual && !stop && sf_end <= 4'd12) st_drop <= 1'b1;
                else if (mode || mode_p) st_end <= 1'b1;
                else                     pend   <= 1'b1;
            end else if (drop)                     st_drop <= 1'b1;
            else if (lead)                         begin st_end <= 1'b1; st_lead <= 1'b1; end
            else if (pend && (mode || save_p))     begin st_end  <= 1'b1; pend <= 1'b0; end
            else if (pend && undo)                 begin st_drop <= 1'b1; pend <= 1'b0; end
            if (key_clr) pend <= 1'b0;
            if (save_p)                          save_w <= 1'b1;
            else if (save_w && !st_end && !lock) begin save_w <= 1'b0; save_req <= 1'b1; end
        end
    end

    // ---- 寫完一個數字: 提筆後 1 秒 (空中下筆且還看得到色筆時 1.4 秒)
    //   第一次沒把握可能是還沒寫完 (例如 4 的第一筆)，筆跡先留著，再等 1 秒 (tried = 1)
    //   準備下筆時暫停計時 (下筆後 0.7 秒還沒開始畫，就當作只是停著，繼續計時)
    //   提筆後開始移動，或畫了新的一筆，都重新計時；只移動一點點 (nudge) 時不暫停，但第二次多等 0.5 秒
    reg  [10:0] idle;
    reg         moving, moving_d, tried;
    wire [10:0] wait_ms = tried ? (nudge ? 11'd1499 : 11'd999) : (pen_btn || !vis) ? 11'd999 : 11'd1399;
    assign recog_last = tried;
    always @(posedge clk)
        if (rst || !mode || !ink || draw) tried <= 1'b0;
        else if (recog_req)               tried <= 1'b1;
    always @(posedge clk) begin
        recog_req <= 1'b0; moving <= armed && !nudge; moving_d <= moving;
        if (rst || !mode || !ink || draw || setup || (moving && !moving_d)) idle <= 11'd0;
        else if (ms && !lock && (nudge ? !pen || first : pen ? first && hold >= 11'd700 : hold == 11'd0)) begin
            if (idle < wait_ms) idle <= idle + 11'd1;
            else if (!pen || nudge) begin recog_req <= 1'b1; idle <= 11'd0; end
        end
    end
endmodule
