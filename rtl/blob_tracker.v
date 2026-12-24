`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// blob_tracker : 單一顏色的串流式連通區域偵測 (不需影格緩衝)，輸出像素最多的 NS 個物體
//
//   1. 水平連續段 (run): 同一列連續 >= MIN_RUN 個符合的像素才算，濾掉雜點
//   2. 每段結束時，和每個追蹤槽「上一次出現的那一列」比較 (不是和整個外框比):
//        列距 <= GAP_Y 且左右範圍 (放寬 GAP_X) 重疊，或在同一列相距 <= GAP_X
//      -> 沒有重疊: 開一個新槽 (同時最多 NA 個；槽滿了就丟掉這段)
//      -> 有重疊:   併入第一個重疊的槽；若同時碰到好幾個槽 (例如 U 形)，全部合併成一個
//   3. 物體結束 (下方超過 GAP_Y 列沒有新段) 就結算並讓出追蹤槽:
//      像素數 >= MIN_PIX 且外框寬、高在 MIN_SIDE ~ MAX_SIDE 之間才算有效，只保留像素最多的 NS 個，
//      所以雜物再多也不會擠掉大的方塊
//   4. frame_sync 後把還沒結束的物體也結算完，再一起鎖存結果，res_upd 給一個脈波
//
//   像素數 N 只計入符合的像素；res_hull = 每一列「最左到最右」的寬度總和 (輪廓面積)，
//     不受物體內部破洞、反光影響，給形狀判斷用
//   res_dp / res_dm = x+y 與 x-y 的範圍 (最大 - 最小)，即兩條對角線方向的寬度
//   結果匯流排: 物體 s 的 xmin = res_xmin[s*11 +: 11]，依此類推
// ---------------------------------------------------------------------------
module blob_tracker #(
    parameter integer NS      = 3,      // 輸出幾個物體
    parameter integer NA      = 5,      // 同時追蹤幾個 (同一列上最多幾塊)
    parameter integer MIN_RUN = 4,
    parameter integer MIN_PIX = 150,
    parameter integer GAP_X   = 2,
    parameter integer GAP_Y   = 2,
    parameter integer MIN_SIDE = 12,
    parameter integer MAX_SIDE = 2047
)(
    input  wire           clk,
    input  wire           rst,
    input  wire           valid,
    input  wire [10:0]    x,
    input  wire [10:0]    y,
    input  wire           match,
    input  wire           frame_sync,
    output reg  [NS-1:0]  res_valid,
    output reg  [NS*11-1:0] res_xmin,
    output reg  [NS*11-1:0] res_xmax,
    output reg  [NS*11-1:0] res_ymin,
    output reg  [NS*11-1:0] res_ymax,
    output reg  [NS*20-1:0] res_cnt,
    output reg  [NS*12-1:0] res_dp,
    output reg  [NS*12-1:0] res_dm,
    output reg  [NS*20-1:0] res_hull,
    output reg  [NS*20-1:0] res_oct,     // 八角形外框面積 (外框切掉 4 個 45 度角)
    output reg  [NS*12-1:0] res_asym,    // 切角不對稱度 |左上-右下| + |右上-左下| (三角形大，方/圓/長方 = 0)
    output reg              res_upd      // 結果更新 (單一週期脈波)
);
    // ------------------------------------------------------------ 第 1 段: 找水平連續段
    reg  [7:0]  run;
    reg         in_run;
    reg  [10:0] rs, re, ry;
    reg  [19:0] rlen;

    wire [8:0]  run_base = (x == 11'd0) ? 9'd0 : {1'b0, run};
    wire [8:0]  run_n    = match ? run_base + 9'd1 : 9'd0;
    wire        good     = (run_n >= MIN_RUN);
    wire        first    = (run_n == MIN_RUN);
    // 畫面最後一列碰到右緣的段沒有下一個像素，由 frame_sync 收尾
    wire        run_end  = in_run && ((valid && !(good && !first)) || frame_sync);


    // 段結束事件: ev 時判斷和哪些槽重疊，ev2 時合併。兩段之間至少隔 5 個像素，不會互相影響
    reg         ev, ev2;
    reg  [10:0] ev_s, ev_e, ev_y;
    reg  [19:0] ev_n;
    reg  [11:0] ev_p0, ev_p1, ev_m0, ev_m1;      // x+y 與 x-y+512 的範圍

    // ------------------------------------------------------------ 追蹤槽
    reg  [NA-1:0] act;
    reg  [10:0]   sx0 [0:NA-1];
    reg  [10:0]   sx1 [0:NA-1];
    reg  [10:0]   sy0 [0:NA-1];
    reg  [19:0]   sn  [0:NA-1];
    reg  [11:0]   sp0 [0:NA-1];
    reg  [11:0]   sp1 [0:NA-1];
    reg  [11:0]   sm0 [0:NA-1];
    reg  [11:0]   sm1 [0:NA-1];
    reg  [19:0]   sh  [0:NA-1];     // 已結束各列的寬度總和
    reg  [10:0]   sry [0:NA-1];     // 最近一列的 y (也就是 ymax) 與左右界
    reg  [10:0]   srl [0:NA-1];
    reg  [10:0]   srr [0:NA-1];
    reg  [10:0]   pry [0:NA-1];     // 再前一列 (沒有時 prl > prr，不會重疊)
    reg  [10:0]   prl [0:NA-1];
    reg  [10:0]   prr [0:NA-1];

    // 與每個槽的重疊判斷
    wire [NA-1:0] hit, cur;
    reg  [NA-1:0] hit_r, cur_r;
    genvar g;
    generate
        for (g = 0; g < NA; g = g + 1) begin : g_hit
            wire [11:0] e_gx = {1'b0, ev_e} + GAP_X;
            wire ov_c = ({1'b0, ev_s} <= {1'b0, srr[g]} + GAP_X) && (e_gx >= {1'b0, srl[g]});
            wire ov_p = ({1'b0, ev_s} <= {1'b0, prr[g]} + GAP_X) && (e_gx >= {1'b0, prl[g]}) &&
                        ({1'b0, ev_y} <= {1'b0, pry[g]} + GAP_Y);
            assign cur[g] = (sry[g] == ev_y);
            assign hit[g] = act[g] && (cur[g] ? (ov_c || ov_p)
                                              : (ov_c && ({1'b0, ev_y} <= {1'b0, sry[g]} + GAP_Y)));
        end
    endgenerate

    // 合併: 第一個命中的槽為目標，外框取聯集，像素數相加
    integer k;
    reg  [NA-1:0] tgt_oh, free_oh;
    reg           any_hit, found;
    reg  [10:0]   m_x0, m_x1, m_y0;
    reg  [11:0]   m_p0, m_p1, m_m0, m_m1;
    reg  [20:0]   m_n;
    reg  [20:0]   m_h;              // 合併後的 hull (不含目前列)
    reg  [10:0]   m_rl, m_rr;       // 合併後目前列 (ev_y) 的左右界
    reg  [10:0]   m_py, m_pl, m_pr; // 合併後前一列
    reg  [10:0]   c_py, c_pl, c_pr;
    always @(*) begin
        tgt_oh = {NA{1'b0}}; free_oh = {NA{1'b0}};
        any_hit = 1'b0; found = 1'b0;
        m_x0 = ev_s; m_x1 = ev_e; m_y0 = ev_y; m_n = {1'b0, ev_n};
        m_p0 = ev_p0; m_p1 = ev_p1; m_m0 = ev_m0; m_m1 = ev_m1;
        m_h = 21'd0; m_rl = ev_s; m_rr = ev_e;
        m_py = 11'd0; m_pl = 11'h7FF; m_pr = 11'd0;
        c_py = 11'd0; c_pl = 11'd0; c_pr = 11'd0;
        for (k = 0; k < NA; k = k + 1) begin
            if (hit_r[k]) begin
                if (!any_hit) tgt_oh[k] = 1'b1;
                any_hit = 1'b1;
                if (sx0[k] < m_x0) m_x0 = sx0[k];
                if (sx1[k] > m_x1) m_x1 = sx1[k];
                if (sy0[k] < m_y0) m_y0 = sy0[k];
                if (sp0[k] < m_p0) m_p0 = sp0[k];
                if (sp1[k] > m_p1) m_p1 = sp1[k];
                if (sm0[k] < m_m0) m_m0 = sm0[k];
                if (sm1[k] > m_m1) m_m1 = sm1[k];
                m_n = m_n + {1'b0, sn[k]};
                m_h = m_h + {1'b0, sh[k]};
                if (cur_r[k]) begin                             // 同一列: 併入目前列
                    if (srl[k] < m_rl) m_rl = srl[k];
                    if (srr[k] > m_rr) m_rr = srr[k];
                    c_py = pry[k]; c_pl = prl[k]; c_pr = prr[k];
                end else begin                                  // 該槽上一列結束
                    m_h = m_h + {10'd0, srr[k] - srl[k]} + 21'd1;
                    c_py = sry[k]; c_pl = srl[k]; c_pr = srr[k];
                end
                if (c_py > m_py) m_py = c_py;
                if (c_pl < m_pl) m_pl = c_pl;
                if (c_pr > m_pr) m_pr = c_pr;
            end
            if (!act[k] && !found) begin free_oh[k] = 1'b1; found = 1'b1; end
        end
    end
    wire [19:0] m_n_sat = m_n[20] ? 20'hFFFFF : m_n[19:0];
    wire [19:0] m_h_sat = m_h[20] ? 20'hFFFFF : m_h[19:0];

    // ------------------------------------------------------------ 結算 (一次一個物體)
    reg         flush;                      // frame_sync 之後: 全部結算
    reg  [2:0]  fs;                         // 0 = 閒置
    reg  [10:0] fx0, fx1, fy0, fy1;
    reg  [19:0] fn, fh, foct;
    reg  [11:0] fp0, fp1, fm0, fm1, fasym;
    reg         fok;
    // 選一個已結束的槽。多等一列，確保上一列還沒處理的段不會漏掉
    reg  [NA-1:0] fin_oh;
    reg           fin_any;
    always @(*) begin
        fin_oh = {NA{1'b0}}; fin_any = 1'b0;
        for (k = 0; k < NA; k = k + 1)
            if (!fin_any && act[k] && (flush || ({1'b0, y} > {1'b0, sry[k]} + GAP_Y + 1))) begin
                fin_oh[k] = 1'b1; fin_any = 1'b1;
            end
    end

    // 八角形外框面積: 外框 W*H 減去四個角被 x+y / x-y 範圍切掉的三角形
    wire [12:0] a_tl = {1'b0, fp0} - ({2'b0, fx0} + {2'b0, fy0});
    wire [12:0] a_br = ({2'b0, fx1} + {2'b0, fy1}) - {1'b0, fp1};
    wire [12:0] a_tr = ({2'b0, fx1} + 13'd512 - {2'b0, fy0}) - {1'b0, fm1};
    wire [12:0] a_bl = {1'b0, fm0} - ({2'b0, fx0} + 13'd512 - {2'b0, fy1});
    reg  [10:0] c0, c1, c2, c3, fw, fht;
    reg  [21:0] wh, t0, t1, t2, t3;
    wire [23:0] tsum = ({2'b0, t0} + {2'b0, t1} + {2'b0, t2} + {2'b0, t3}) >> 1;

    // 目前最大的 NS 個
    reg  [NS-1:0] bv;
    reg  [10:0]   bx0 [0:NS-1];
    reg  [10:0]   bx1 [0:NS-1];
    reg  [10:0]   by0 [0:NS-1];
    reg  [10:0]   by1 [0:NS-1];
    reg  [19:0]   bn  [0:NS-1];         // 無效時 = 0
    reg  [11:0]   bdp [0:NS-1];
    reg  [11:0]   bdm [0:NS-1];
    reg  [19:0]   bh  [0:NS-1];
    reg  [19:0]   bo  [0:NS-1];
    reg  [11:0]   ba  [0:NS-1];
    reg  [NS-1:0] min_oh;
    reg  [19:0]   min_n;
    always @(*) begin                   // 像素最少的 (空位 = 0)，相同時取編號小的
        min_oh = {{(NS-1){1'b0}}, 1'b1}; min_n = bn[0];
        for (k = 1; k < NS; k = k + 1)
            if (bn[k] < min_n) begin min_n = bn[k]; min_oh = {{(NS-1){1'b0}}, 1'b1} << k; end
    end

    always @(posedge clk) begin
        if (rst) begin
            run <= 8'd0; in_run <= 1'b0; rs <= 11'd0; re <= 11'd0; ry <= 11'd0; rlen <= 20'd0;
            ev <= 1'b0; ev2 <= 1'b0; hit_r <= {NA{1'b0}}; cur_r <= {NA{1'b0}}; ev_s <= 11'd0; ev_e <= 11'd0; ev_y <= 11'd0; ev_n <= 20'd0;
            ev_p0 <= 12'd0; ev_p1 <= 12'd0; ev_m0 <= 12'd0; ev_m1 <= 12'd0;
            act <= {NA{1'b0}};
            for (k = 0; k < NA; k = k + 1) begin
                sx0[k] <= 11'd0; sx1[k] <= 11'd0; sy0[k] <= 11'd0; sn[k] <= 20'd0;
                sp0[k] <= 12'd0; sp1[k] <= 12'd0; sm0[k] <= 12'd0; sm1[k] <= 12'd0;
                sh[k] <= 20'd0; sry[k] <= 11'd0; srl[k] <= 11'd0; srr[k] <= 11'd0;
                pry[k] <= 11'd0; prl[k] <= 11'h7FF; prr[k] <= 11'd0;
            end
            flush <= 1'b0; fs <= 3'd0; fok <= 1'b0;
            fx0 <= 11'd0; fx1 <= 11'd0; fy0 <= 11'd0; fy1 <= 11'd0; fn <= 20'd0; fh <= 20'd0; foct <= 20'd0;
            fp0 <= 12'd0; fp1 <= 12'd0; fm0 <= 12'd0; fm1 <= 12'd0; fasym <= 12'd0;
            c0 <= 11'd0; c1 <= 11'd0; c2 <= 11'd0; c3 <= 11'd0; fw <= 11'd0; fht <= 11'd0;
            wh <= 22'd0; t0 <= 22'd0; t1 <= 22'd0; t2 <= 22'd0; t3 <= 22'd0;
            bv <= {NS{1'b0}};
            for (k = 0; k < NS; k = k + 1) begin
                bx0[k] <= 11'd0; bx1[k] <= 11'd0; by0[k] <= 11'd0; by1[k] <= 11'd0; bn[k] <= 20'd0;
                bdp[k] <= 12'd0; bdm[k] <= 12'd0; bh[k] <= 20'd0; bo[k] <= 20'd0; ba[k] <= 12'd0;
            end
            res_valid <= {NS{1'b0}}; res_xmin <= 0; res_xmax <= 0; res_ymin <= 0; res_ymax <= 0; res_cnt <= 0;
            res_dp <= 0; res_dm <= 0; res_hull <= 0; res_oct <= 0; res_asym <= 0; res_upd <= 1'b0;
        end else begin
            // ---- 連續段
            ev      <= 1'b0;
            ev2     <= ev;
            hit_r   <= hit;
            cur_r   <= cur;
            res_upd <= 1'b0;
            if (run_end) begin
                ev <= 1'b1; ev_s <= rs; ev_e <= re; ev_y <= ry; ev_n <= rlen;
                ev_p0 <= {1'b0, rs} + {1'b0, ry};
                ev_p1 <= {1'b0, re} + {1'b0, ry};
                ev_m0 <= {1'b0, rs} + 12'd512 - {1'b0, ry};
                ev_m1 <= {1'b0, re} + 12'd512 - {1'b0, ry};
            end
            if (frame_sync) begin
                run <= 8'd0; in_run <= 1'b0; flush <= 1'b1;
            end else if (valid) begin
                run <= (run_n > 9'd255) ? 8'd255 : run_n[7:0];
                if (good && first) begin
                    in_run <= 1'b1; rs <= x - (MIN_RUN - 1); re <= x; ry <= y; rlen <= MIN_RUN;
                end else if (good) begin
                    re <= x; rlen <= rlen + 20'd1;
                end else begin
                    in_run <= 1'b0;
                end
            end

            // ---- 段事件 -> 追蹤槽
            if (ev2) begin
                if (any_hit) begin
                    for (k = 0; k < NA; k = k + 1) begin
                        if (tgt_oh[k]) begin
                            sx0[k] <= m_x0; sx1[k] <= m_x1; sy0[k] <= m_y0; sn[k] <= m_n_sat;
                            sp0[k] <= m_p0; sp1[k] <= m_p1; sm0[k] <= m_m0; sm1[k] <= m_m1;
                            sh[k] <= m_h_sat; sry[k] <= ev_y; srl[k] <= m_rl; srr[k] <= m_rr;
                            pry[k] <= m_py; prl[k] <= m_pl; prr[k] <= m_pr;
                        end else if (hit_r[k]) begin
                            act[k] <= 1'b0;                 // 被合併掉
                        end
                    end
                end else if (found) begin
                    for (k = 0; k < NA; k = k + 1)
                        if (free_oh[k]) begin
                            act[k] <= 1'b1;
                            sx0[k] <= ev_s; sx1[k] <= ev_e; sy0[k] <= ev_y; sn[k] <= ev_n;
                            sp0[k] <= ev_p0; sp1[k] <= ev_p1; sm0[k] <= ev_m0; sm1[k] <= ev_m1;
                            sh[k] <= 20'd0; sry[k] <= ev_y; srl[k] <= ev_s; srr[k] <= ev_e;
                            pry[k] <= 11'd0; prl[k] <= 11'h7FF; prr[k] <= 11'd0;
                        end
                end
            end

            // ---- 結算
            case (fs)
                3'd0: if (!ev && !ev2 && fin_any) begin
                    for (k = 0; k < NA; k = k + 1)
                        if (fin_oh[k]) begin
                            act[k] <= 1'b0;
                            fx0 <= sx0[k]; fx1 <= sx1[k]; fy0 <= sy0[k]; fy1 <= sry[k]; fn <= sn[k];
                            fp0 <= sp0[k]; fp1 <= sp1[k]; fm0 <= sm0[k]; fm1 <= sm1[k];
                            fh  <= sh[k] + {9'd0, srr[k] - srl[k]} + 20'd1;
                        end
                    fs <= 3'd1;
                end else if (!ev && !ev2 && flush && !frame_sync) begin       // 全部結算完
                    flush <= 1'b0; res_upd <= 1'b1; res_valid <= bv; bv <= {NS{1'b0}};
                    for (k = 0; k < NS; k = k + 1) begin
                        res_xmin[k*11 +: 11] <= bx0[k]; res_xmax[k*11 +: 11] <= bx1[k];
                        res_ymin[k*11 +: 11] <= by0[k]; res_ymax[k*11 +: 11] <= by1[k];
                        res_cnt [k*20 +: 20] <= bn[k];
                        res_dp  [k*12 +: 12] <= bdp[k]; res_dm  [k*12 +: 12] <= bdm[k];
                        res_hull[k*20 +: 20] <= bh[k];  res_oct [k*20 +: 20] <= bo[k];
                        res_asym[k*12 +: 12] <= ba[k];
                        bn[k] <= 20'd0;
                    end
                end
                3'd1: begin
                    c0  <= a_tl[12] ? 11'd0 : a_tl[10:0];
                    c1  <= a_br[12] ? 11'd0 : a_br[10:0];
                    c2  <= a_tr[12] ? 11'd0 : a_tr[10:0];
                    c3  <= a_bl[12] ? 11'd0 : a_bl[10:0];
                    fw  <= fx1 - fx0 + 11'd1; fht <= fy1 - fy0 + 11'd1;
                    fs  <= 3'd2;
                end
                3'd2: begin                                 // 每個角切掉 c*(c+1)/2 個像素
                    wh <= fw * fht;
                    t0 <= c0 * (c0 + 11'd1); t1 <= c1 * (c1 + 11'd1);
                    t2 <= c2 * (c2 + 11'd1); t3 <= c3 * (c3 + 11'd1);
                    fok <= (fn >= MIN_PIX) && (fw >= MIN_SIDE) && (fht >= MIN_SIDE) && (fw <= MAX_SIDE) && (fht <= MAX_SIDE);
                    fs <= 3'd3;
                end
                3'd3: begin
                    foct  <= ({2'b0, wh} > tsum) ? wh - tsum[21:0] : 20'd1;
                    fasym <= ((c0 > c1) ? {1'b0, c0 - c1} : {1'b0, c1 - c0}) +
                             ((c2 > c3) ? {1'b0, c2 - c3} : {1'b0, c3 - c2});
                    fs <= 3'd4;
                end
                default: begin                              // 比目前第 NS 大的還大就取代它
                    if (fok && fn > min_n)
                        for (k = 0; k < NS; k = k + 1)
                            if (min_oh[k]) begin
                                bv[k] <= 1'b1;
                                bx0[k] <= fx0; bx1[k] <= fx1; by0[k] <= fy0; by1[k] <= fy1; bn[k] <= fn;
                                bdp[k] <= fp1 - fp0; bdm[k] <= fm1 - fm0;
                                bh[k] <= fh; bo[k] <= foct; ba[k] <= fasym;
                            end
                    fs <= 3'd0;
                end
            endcase
        end
    end
endmodule
