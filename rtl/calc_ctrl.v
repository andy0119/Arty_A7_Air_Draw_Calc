`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// calc_ctrl : 算式狀態機。寫好的數字經辨識後排進算式，選「=」時計算
//   每個數最多 8 位整數、2 位小數，答案四捨五入到兩位小數，可以接著再算
//   按鍵時若畫布上還有沒辨識的筆跡，會先辨識再套用按鍵
//   expr / ans: 24 個半形格 (每格 8 bit = {字型編號[6:0], 左右半邊})，第 0 格在最低位
// ---------------------------------------------------------------------------
module calc_ctrl (
    input  wire         clk,
    input  wire         rst,
    input  wire         recog_req,
    input  wire         recog_last,    // 0 = 先試試看，沒把握就留著筆跡 (可能還沒寫完)
    input  wire         key_v,
    input  wire [2:0]   key,           // 1 加 2 減 3 乘 4 除 5 等於 6 小數點
    input  wire         key_back,
    input  wire         key_clr,
    input  wire         ink,
    input  wire         eng_busy,
    output reg          rec_start,
    output reg          rec_try,       // 這次辨識只是先試試看，要很有把握才接受
    input  wire         rec_done,
    input  wire         rec_ok,
    input  wire         rec_small,
    input  wire         rec_flat,
    input  wire [3:0]   rec_digit,
    output reg          ink_clr,
    output wire         busy,
    output reg  [3:0]   last_digit,
    output wire         empty,         // 還沒有算式
    output wire         has_ans,
    output reg  [2:0]   msg,           // 0 無, 1 認不出來, 2 整數超過 8 位, 3 小數超過 2 位, 4 除以 0, 5 答案太大
    output reg  [191:0] expr,
    output reg  [191:0] ans
);
    `include "glyph_ids.vh"
    localparam [2:0] K_EQ = 3'd5, K_DOT = 3'd6;

    // 每個數: BCD 數字、位數、小數位數、有沒有小數點
    reg [39:0] a_d, b_d;
    reg [3:0]  a_n, b_n;
    reg [1:0]  a_s, b_s;
    reg        a_dot, b_dot, a_neg;
    reg [2:0]  op;                     // 0 = 還沒選
    reg        has_r;
    reg [2:0]  pend;                   // 辨識或計算完要套用的按鍵
    reg        just;                   // 上一件事是手寫的數字: 接著認不出來的橫線是那個字晚補的筆劃 (例如 7 或 5 的橫線)
    assign empty   = (a_n == 4'd0);
    assign has_ans = has_r;

    reg         go;
    wire        c_done, r_neg;
    wire [1:0]  c_err;
    wire [39:0] r_d;
    wire [1:0]  r_s;
    wire [3:0]  r_n;
    function [39:0] fix(input [39:0] v, input [1:0] n);        // 補滿兩位小數，單位變成 0.01
        fix = (n == 2'd0) ? {v[31:0], 8'd0} : (n == 2'd1) ? {v[35:0], 4'd0} : v;
    endfunction
    calc_core u_core (.clk(clk), .rst(rst), .start(go), .op(op), .a_neg(a_neg), .a_v(fix(a_d, a_s)), .b_v(fix(b_d, b_s)),
        .done(c_done), .err(c_err), .r_neg(r_neg), .r_d(r_d), .r_s(r_s), .r_n(r_n));

    localparam S_IDLE = 3'd0, S_WAIT = 3'd1, S_REC = 3'd2, S_KEY = 3'd3, S_CALC = 3'd4;
    reg [2:0]  st;
    assign busy = (st != S_IDLE);

    // ---- 正在編輯的數 (還沒選符號 = A，選了 = B) 的三種修改結果
    wire        sel   = (op != 3'd0);
    wire [39:0] cd    = sel ? b_d : a_d;
    wire [3:0]  cn    = sel ? b_n : a_n;
    wire [1:0]  cs    = sel ? b_s : a_s;
    wire        cdot  = sel ? b_dot : a_dot;
    wire        first = (cn == 4'd0) || (cn == 4'd1 && cd[3:0] == 4'd0 && !cdot);      // 取代開頭的 0
    wire        full  = cdot ? (cs == 2'd2) : (cn == 4'd8);
    reg         ed;                    // 要修改
    reg  [39:0] nd;
    reg  [3:0]  nn;
    reg  [1:0]  ns;
    reg         ndot;
    reg  [1:0]  em;                    // 1 加一位數字, 2 加小數點, 3 退格
    always @(*) begin
        nd = cd; nn = cn; ns = cs; ndot = cdot;
        case (em)
            2'd1: begin
                nd = first ? {36'd0, rec_digit} : {cd[35:0], rec_digit};
                nn = first ? 4'd1 : cn + 4'd1;
                ns = cdot ? cs + 2'd1 : 2'd0;
            end
            2'd2: begin ndot = 1'b1; if (cn == 4'd0) nn = 4'd1; end
            2'd3:
                if (cs != 2'd0)      begin nd = cd >> 4; nn = cn - 4'd1; ns = cs - 2'd1; end
                else if (cdot)       ndot = 1'b0;
                else if (cn > 4'd1)  begin nd = cd >> 4; nn = cn - 4'd1; end
                else                 begin nd = 40'd0; nn = 4'd0; end
            default: ;
        endcase
    end

    wire ev_back = (st == S_IDLE) && key_back && !key_clr;
    wire ed_back = ev_back && !ink && !has_r && !(sel && b_n == 4'd0);
    wire ed_dig  = (st == S_REC) && rec_done && !rec_small && rec_ok && !has_r && !full;
    wire ed_dot  = (st == S_KEY) && (pend == K_DOT) && !has_r;
    always @(*) begin
        ed = ed_back || ed_dig || ed_dot;
        em = ed_dig ? 2'd1 : ed_dot ? 2'd2 : 2'd3;
    end

    always @(posedge clk) begin
        rec_start <= 1'b0; ink_clr <= 1'b0; go <= 1'b0;
        if (rst) begin
            st <= S_IDLE; last_digit <= 4'd0; pend <= 3'd0; msg <= 3'd0;
            {a_d, a_n, a_s, a_dot, a_neg} <= 48'd0; {b_d, b_n, b_s, b_dot} <= 47'd0;
            op <= 3'd0; has_r <= 1'b0; rec_try <= 1'b0; just <= 1'b0;
        end else begin
            if (ed && sel)  begin b_d <= nd; b_n <= nn; b_s <= ns; b_dot <= ndot; end
            if (ed && !sel) begin a_d <= nd; a_n <= nn; a_s <= ns; a_dot <= ndot; if (nn == 4'd0) a_neg <= 1'b0; end
            case (st)
                S_IDLE: begin
                    if (key_clr || key_back || key_v || (recog_req && ink)) msg <= 3'd0;
                    if (key_clr) begin
                        {a_d, a_n, a_s, a_dot, a_neg} <= 48'd0; {b_d, b_n, b_s, b_dot} <= 47'd0;
                        op <= 3'd0; has_r <= 1'b0; ink_clr <= 1'b1; just <= 1'b0;
                    end else if (key_back) begin
                        just <= 1'b0;
                        if (ink)                     ink_clr <= 1'b1;      // 先擦掉還沒辨識的筆跡
                        else if (has_r)              has_r <= 1'b0;
                        else if (sel && b_n == 4'd0) op <= 3'd0;           // 其餘由 ed_back 處理
                    end else if (key_v) begin
                        pend <= key; st <= ink ? S_WAIT : S_KEY; rec_try <= 1'b0;
                    end else if (recog_req && ink) begin
                        pend <= 3'd0; st <= S_WAIT; rec_try <= !recog_last;
                    end
                end
                S_WAIT: if (!eng_busy) begin rec_start <= 1'b1; st <= S_REC; end
                S_REC: if (rec_done) begin
                    st <= S_KEY; ink_clr <= rec_ok || rec_small || !rec_try;
                    if (rec_small || (rec_try && !rec_ok)) begin end       // 不小心點到: 擦掉就好；先試試看: 留著筆跡，等使用者寫完
                    else if (!rec_ok) begin                                // 晚補的橫線: 擦掉就好
                        if (!(just && rec_flat)) begin msg <= 3'd1; pend <= 3'd0; end
                    end else begin
                        last_digit <= rec_digit; just <= 1'b1;
                        if (has_r) begin                                   // 答案之後寫數字 = 新算式
                            {a_d, a_n, a_s, a_dot, a_neg} <= {36'd0, rec_digit, 4'd1, 2'd0, 1'b0, 1'b0};
                            {b_d, b_n, b_s, b_dot} <= 47'd0; op <= 3'd0; has_r <= 1'b0;
                        end else if (full) begin msg <= cdot ? 3'd3 : 3'd2; pend <= 3'd0; end
                    end
                end
                S_KEY: begin                                               // 套用按鍵
                    st <= S_IDLE; pend <= 3'd0; if (pend != 3'd0) just <= 1'b0;
                    if (pend == K_DOT) begin
                        if (has_r) begin                                   // 新算式，從 0. 開始
                            {a_d, a_n, a_s, a_dot, a_neg} <= {40'd0, 4'd1, 2'd0, 1'b1, 1'b0};
                            {b_d, b_n, b_s, b_dot} <= 47'd0; op <= 3'd0; has_r <= 1'b0;
                        end
                    end else if (pend != 3'd0) begin
                        if (!has_r && b_n != 4'd0) begin                   // 先算出答案，再套用符號
                            go <= 1'b1; st <= S_CALC; pend <= (pend == K_EQ) ? 3'd0 : pend;
                        end else if (pend != K_EQ) begin
                            if (has_r) begin                               // 用答案接著算
                                a_d <= r_d; a_n <= r_n; a_s <= r_s; a_dot <= (r_s != 2'd0); a_neg <= r_neg;
                                {b_d, b_n, b_s, b_dot} <= 47'd0; has_r <= 1'b0; op <= pend;
                            end else if (a_n != 4'd0) op <= pend;
                        end
                    end
                end
                default: if (c_done) begin                                 // S_CALC
                    if (c_err != 2'd0) begin msg <= {1'b0, c_err} + 3'd3; pend <= 3'd0; st <= S_IDLE; end
                    else begin has_r <= 1'b1; st <= S_KEY; end
                end
            endcase
        end
    end

    // ------------------------------------------------------------ 組成顯示文字
    //   狀態有變動就重新開始，組好才一次更新
    localparam T_CLR = 3'd0, T_SGN = 3'd1, T_DIG = 3'd2, T_DOT = 3'd3, T_OP = 3'd4, T_EQ = 3'd5, T_END = 3'd6;
    reg  [2:0]   ts;
    reg  [1:0]   w;                    // 0 = A, 1 = B, 2 = 答案
    reg  [4:0]   wp;
    reg  [3:0]   k;
    reg  [191:0] tb, line1;
    wire [39:0]  td   = (w == 2'd0) ? a_d : (w == 2'd1) ? b_d : r_d;
    wire [3:0]   tn   = (w == 2'd0) ? a_n : (w == 2'd1) ? b_n : r_n;
    wire [1:0]   tsc  = (w == 2'd0) ? a_s : (w == 2'd1) ? b_s : r_s;
    wire         tdot = (w == 2'd0) ? a_dot : (w == 2'd1) ? b_dot : (r_s != 2'd0);
    wire         tneg = (w == 2'd0) ? a_neg : (w == 2'd1) ? 1'b0 : r_neg;
    wire         chg  = busy || key_clr || key_back || key_v || recog_req;
    reg          put;
    reg  [6:0]   pg;
    always @(*) begin
        put = 1'b0; pg = BLANK;
        case (ts)
            T_SGN: begin put = tneg;         pg = H_SUB; end
            T_DIG: begin put = 1'b1;         pg = {3'd0, td[k*4 +: 4]}; end
            T_DOT: begin put = 1'b1;         pg = H_DOT; end
            T_OP:  begin put = (op != 3'd0); pg = (op == 3'd1) ? H_ADD : (op == 3'd2) ? H_SUB : (op == 3'd3) ? H_MUL : H_DIV; end
            T_EQ:  begin put = 1'b1;         pg = H_EQ; end
            default: ;
        endcase
    end
    wire [2:0] t_next = (w == 2'd0) ? T_OP : T_END;                        // 一個數寫完之後
    always @(posedge clk) begin
        if (rst) begin expr <= {24{BLANK, 1'b0}}; ans <= {24{BLANK, 1'b0}}; end
        if (put && wp < 5'd24) begin tb[wp*8 +: 8] <= {pg, 1'b0}; wp <= wp + 5'd1; end
        if (rst || chg) ts <= T_CLR;
        else case (ts)
            T_CLR: begin tb <= {24{BLANK, 1'b0}}; wp <= 5'd0; w <= 2'd0; ts <= T_SGN; end
            T_SGN: begin k <= tn - 4'd1; ts <= (tn == 4'd0) ? t_next : T_DIG; end
            T_DIG: begin
                k  <= k - 4'd1;
                ts <= (tdot && k == {2'd0, tsc}) ? T_DOT : (k == 4'd0) ? t_next : T_DIG;
            end
            T_DOT: ts <= (tsc == 2'd0) ? t_next : T_DIG;
            T_OP:  begin w <= 2'd1; ts <= T_SGN; end
            T_EQ:  ts <= T_SGN;
            default:                                                       // T_END
                if (w == 2'd1) begin
                    line1 <= tb; tb <= {24{BLANK, 1'b0}}; wp <= 5'd0; w <= 2'd2;
                    ts <= has_r ? T_EQ : T_END;
                end else begin expr <= line1; ans <= tb; ts <= T_CLR; end
        endcase
    end
endmodule
