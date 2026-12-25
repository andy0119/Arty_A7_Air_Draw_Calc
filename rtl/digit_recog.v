`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// digit_recog : 手寫數字辨識 (前處理 + 小型卷積神經網路)
//   前處理  依筆跡外框取正方形範圍，置中縮放到 20x20
//           每格取 4x4 個點，值 = 落在筆跡內的點數 0..16
//   第 0 層 5x5 卷積，20x20    -> NN_C1 張圖，ReLU，2x2 取最大 -> 10x10
//   第 1 層 5x5 卷積，10x10    -> NN_C2 張圖，ReLU，2x2 取最大 -> 5x5
//   第 2 層 全連接，25*NN_C2   -> NN_FC，ReLU
//   第 3 層 全連接，NN_FC      -> 10 個分數
//   輸出分數最高的數字；與第二名差距小於 NN_THR (strict = 1 時 3 倍)，或筆跡太小時 ok = 0
//   part = 1: 有一段可能只是移到起筆點的路徑 (畫布上有記號)。先不看那一段辨識一次，再看全部，
//             不看時差距大 1/4 以上才採用；但剩下的部分像「1」時不採用，因為直線本來就是很多數字的一部分
//
//   四層共用 8 個乘加器：同一個輸入同時乘上 8 組權重，一次算出 8 個輸出。
//   每個輸出 = 限制在 0..255 ((權重 * 輸入的總和 + 偏權) >> NN_SHn)
//   權重由 tools/train_digits.py 產生 (nn_w.mem 每行 8 個權重、nn_b.mem 每行一個偏權)
// ---------------------------------------------------------------------------
module digit_recog (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire        strict,      // 1 = 可能還沒寫完，要很有把握才算 ok
    input  wire [8:0]  bx0, bx1,    // 筆跡外框
    input  wire [7:0]  by0, by1,
    input  wire        part,
    input  wire [8:0]  mx0, mx1,    // 沒有記號的部分的外框
    input  wire [7:0]  my0, my1,
    output reg         skip,        // 1 = 這一次不看有記號的點
    output wire        busy,
    output reg         done,
    output reg         ok,
    output reg         tiny,        // 筆跡太小，當成不小心點到
    output reg         flat,        // 扁平的筆跡 (寬 >= 高的 1.5 倍)，幾乎不會是完整的數字
    output reg  [3:0]  digit,
    // 畫布讀取 (位址後 2 個時脈有資料)
    output reg  [16:0] ink_addr,
    input  wire        ink_q,
    // 閒置時可讀出 20x20 影像 (位址後 1 個時脈有資料)
    input  wire [8:0]  img_ra,
    output reg  [4:0]  img_q
);
    `include "nn_params.vh"         // NN_C1, NN_C2, NN_FC (都是 8 的倍數), NN_SH1..3, NN_THR

    localparam S_IDLE = 3'd0, S_SETUP = 3'd1, S_SAMP = 3'd2, S_SWAIT = 3'd3,
               S_MAC = 3'd4, S_MWAIT = 3'd5, S_FIN = 3'd6, S_PICK = 3'd7;
    reg [2:0] st;
    reg [4:0] wt;
    assign busy = (st != S_IDLE);

    // ------------------------------------------------------------ 前處理
    wire        usem = (st == S_IDLE) && part;   // 有記號時先看沒有記號的部分
    wire [8:0]  x0 = usem ? mx0 : bx0, x1 = usem ? mx1 : bx1;
    wire [7:0]  y0 = usem ? my0 : by0, y1 = usem ? my1 : by1;
    wire [9:0]  w = {1'b0, x1} - {1'b0, x0} + 10'd1;
    wire [9:0]  h = {2'b0, y1} - {2'b0, y0} + 10'd1;
    reg  [8:0]  s;
    reg  [16:0] k;                               // s * 205  (205/32768 ~ 1/160)
    reg  [24:0] ccx, ccy;                        // 中心 (Q15)
    reg  [4:0]  gi, gj;                          // 輸出格
    reg  [1:0]  si, sj;                          // 格內取樣點
    wire signed [8:0]  ux = $signed({1'b0, gi, si, 1'b0}) - 9'sd79;
    wire signed [8:0]  uy = $signed({1'b0, gj, sj, 1'b0}) - 9'sd79;
    reg  signed [26:0] mx, my, qx, qy;
    reg  [4:0]  v, fst, lst;                     // 各級有效、每格第一點 / 最後一點
    reg  [2:0]  rng;
    wire signed [11:0] ix = qx[26:15], iy = qy[26:15];
    reg  [4:0]  acc;
    reg  [8:0]  wi;
    wire        bitv = ink_q && rng[2];
    wire [4:0]  acc_n = (fst[4] ? 5'd0 : acc) + {4'd0, bitv};

    (* ram_style = "block" *) reg [4:0] img [0:399];
    reg  [8:0]  ia;                              // 第 0 層的讀取位址
    always @(posedge clk) begin
        if (v[4] && lst[4]) img[wi] <= acc_n;
        img_q <= img[busy ? ia : img_ra];
    end

    // ------------------------------------------------------------ 迴圈計數器
    //   由內到外: 輸入張數 ci -> 卷積核 kx, ky -> 2x2 內的位置 sp -> 輸出位置 px, py -> 8 個輸出一組 g
    reg  [1:0]  lay;
    reg  [9:0]  ci;
    reg  [2:0]  kx, ky;
    reg  [1:0]  sp;
    reg  [3:0]  px, py, g;
    wire        fc = lay[1];                     // 第 2, 3 層是全連接
    reg  [9:0]  n_ci;
    reg  [3:0]  n_p, n_g;
    always @* case (lay)
        2'd0:    begin n_ci = 10'd0;           n_p = 4'd9; n_g = NN_C1 / 8 - 1; end
        2'd1:    begin n_ci = NN_C1 - 1;       n_p = 4'd4; n_g = NN_C2 / 8 - 1; end
        2'd2:    begin n_ci = 25 * NN_C2 - 1;  n_p = 4'd0; n_g = NN_FC / 8 - 1; end
        default: begin n_ci = NN_FC - 1;       n_p = 4'd0; n_g = 4'd1; end
    endcase
    wire e_ci = (ci == n_ci);
    wire e_kx = e_ci && (fc || kx == 3'd4);
    wire e_ky = e_kx && (fc || ky == 3'd4);      // 一個輸出點算完
    wire e_sp = e_ky && (fc || sp == 2'd3);
    wire e_px = e_sp && (px == n_p);
    wire e_py = e_px && (py == n_p);             // 這 8 張圖算完
    wire e_g  = e_py && (g == n_g);              // 這一層算完
    wire run  = (st == S_MAC);

    // ------------------------------------------------------------ 權重
    localparam integer WORDS = 25 * NN_C1 / 8 + 25 * NN_C1 * NN_C2 / 8 + 25 * NN_C2 * NN_FC / 8 + 2 * NN_FC;
    localparam integer WAW = $clog2(WORDS);
    (* rom_style = "block" *) reg [63:0] wrom [0:WORDS-1];
    (* rom_style = "distributed" *) reg [31:0] brom [0:NN_C1+NN_C2+NN_FC+15];
    initial begin $readmemh("nn_w.mem", wrom); $readmemh("nn_b.mem", brom); end
    reg  [WAW-1:0] wa, wbase, wa1, wa2;          // 同一組權重每個輸出點都從 wbase 重新讀
    reg  [63:0] w3, w4;

    // ------------------------------------------------------------ 特徵圖
    //   第 0 層輸出 10x10xNN_C1、第 1 層輸出 5x5xNN_C2、第 2 層輸出 NN_FC，依序存放
    localparam integer F1 = 100 * NN_C1, F2 = F1 + 25 * NN_C2, FEND = F2 + NN_FC;
    localparam integer FAW = $clog2(FEND);
    (* ram_style = "block" *) reg [7:0] fm [0:FEND-1];
    reg  [FAW-1:0] fa, fwa;
    reg  [7:0]  fm_q, fwd;
    reg         fwe;
    always @(posedge clk) begin
        if (fwe) fm[fwa] <= fwd;
        fm_q <= fm[fa];
    end

    // ------------------------------------------------------------ 乘加管線
    //   1 座標 -> 2 位址 -> 3 讀出 -> 4 選擇 -> 5 相乘 -> 6 累加 -> 依序輸出 8 個結果
    reg  signed [6:0] xx, yy;
    reg  [9:0]  c1;
    reg         in2, in3;
    wire signed [6:0] lim = lay[0] ? 7'sd9 : 7'sd19;
    reg  signed [8:0] x4;
    reg  [5:1]  rv, rf;                          // 有效、每個輸出點的第一個
    reg  [6:1]  rl;                              // 最後一個；rl[6] = sum 已經算完
    wire [255:0] sum;                            // 8 個乘加器的結果
    integer n;
    always @(posedge clk) begin
        xx  <= $signed({2'b00, px, sp[0]}) + $signed({4'd0, kx}) - 7'sd2;
        yy  <= $signed({2'b00, py, sp[1]}) + $signed({4'd0, ky}) - 7'sd2;
        c1  <= ci;
        in2 <= fc || (xx >= 0 && xx <= lim && yy >= 0 && yy <= lim);     // 圖外當作 0
        ia  <= yy[4:0] * 5'd20 + xx[4:0];
        fa  <= fc ? (lay[0] ? F2 : F1) + c1 : (yy[3:0] * 4'd10 + xx[3:0]) * NN_C1 + c1;
        in3 <= in2;
        x4  <= !in3 ? 9'sd0 : (lay == 2'd0) ? {4'd0, img_q} : {1'b0, fm_q};
        wa1 <= wa; wa2 <= wa1; w3 <= wrom[wa2]; w4 <= w3;
    end
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g_mac
        mac8 u_mac (.clk(clk), .x(x4), .w(w4[8*i +: 8]), .en(rv[5]), .first(rf[5]), .sum(sum[32*i +: 32]));
    end endgenerate

    // ------------------------------------------------------------ 輸出: 加偏權 -> 移位限制 -> 取最大 -> 寫回
    //   每個輸出點至少要算 25 個時脈，8 個結果依序處理完還有餘裕
    reg  [255:0] sh;                             // 8 個總和的移位暫存器
    reg  [7:0]  pool [0:7];                      // 2x2 目前的最大值，跟著輪轉
    reg  [2:0]  on;                              // 8 個輸出中的第幾個
    reg         ov;
    reg  [2:1]  tv;
    reg  signed [31:0] t1, bias, tot;
    reg  [1:0]  o_sp;
    reg  [3:0]  o_g;
    reg  [FAW-1:0] o_a;                          // 寫回位址
    reg  [7:0]  bi;
    reg  [2:0]  on1, on2;
    reg  signed [31:0] rs;
    always @* case (lay)
        2'd0:    rs = tot >>> NN_SH1;
        2'd1:    rs = tot >>> NN_SH2;
        default: rs = tot >>> NN_SH3;
    endcase
    wire [7:0]  act  = tot[31] ? 8'd0 : (|rs[30:8]) ? 8'd255 : rs[7:0];
    wire [7:0]  amax = (!fc && o_sp != 2'd0 && pool[0] > act) ? pool[0] : act;
    reg  signed [31:0] best, second, gap;
    reg  [3:0]  dig;                             // 目前分數最高的數字
    wire [3:0]  o_n  = {o_g[0], on2};            // 第 3 層: 這是哪個數字的分數

    always @(posedge clk) begin
        // 一個輸出點送進管線時，記下它要寫回哪裡 (到寫完為止都不會變)
        if (run && e_ky) begin
            o_sp <= sp; o_g <= g;
            o_a  <= ((lay == 2'd0) ? (py * 4'd10 + px) * NN_C1 : (lay == 2'd1) ? F1 + (py * 3'd5 + px) * NN_C2 : F2) + {g, 3'd0};
            bi   <= ((lay == 2'd0) ? 0 : (lay == 2'd1) ? NN_C1 : (lay == 2'd2) ? NN_C1 + NN_C2 : NN_C1 + NN_C2 + NN_FC) + {g, 3'd0};
        end
        if (rl[6]) begin
            sh <= sum; ov <= 1'b1; on <= 3'd0;
        end else begin
            sh <= {32'd0, sh[255:32]};
            on <= on + 3'd1;
            if (on == 3'd7) ov <= 1'b0;
        end
        tv   <= {tv[1], ov};
        t1   <= sh[31:0]; bias <= brom[bi + on]; on1 <= on;
        tot  <= t1 + bias; on2 <= on1;
        fwe  <= 1'b0;
        if (tv[2]) begin
            for (n = 0; n < 7; n = n + 1) pool[n] <= pool[n+1];
            pool[7] <= amax;
            fwd <= amax; fwa <= o_a + on2;
            fwe <= (lay != 2'd3) && (fc || o_sp == 2'd3);
            if (lay == 2'd3 && o_n < 4'd10) begin
                if (tot > best) begin best <= tot; second <= best; dig <= o_n; end
                else if (tot > second) second <= tot;
            end
        end
        gap <= best - second;
        if (st == S_SWAIT) begin best <= -32'sd1073741824; second <= -32'sd1073741824; end
        if (rst) begin ov <= 1'b0; tv <= 2'd0; fwe <= 1'b0; dig <= 4'd0; end
    end

    // ------------------------------------------------------------ 控制
    reg                two, usem_r;              // two = 已經有不看記號的結果；usem_r = 採用它
    reg  [3:0]         dm;                       // 不看記號時的數字與差距
    reg  signed [31:0] gm;
    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            st <= S_IDLE; v <= 5'd0; fst <= 5'd0; lst <= 5'd0; rv <= 5'd0; rf <= 5'd0; rl <= 6'd0; wt <= 5'd0;
            ok <= 1'b0; tiny <= 1'b0; flat <= 1'b0; digit <= 4'd0; skip <= 1'b0; two <= 1'b0; usem_r <= 1'b0; dm <= 4'd0; gm <= 32'sd0;
            lay <= 2'd0; ci <= 10'd0; kx <= 3'd0; ky <= 3'd0; sp <= 2'd0; px <= 4'd0; py <= 4'd0; g <= 4'd0;
            wa <= 0; wbase <= 0;
        end else begin
            // ---- 取樣管線: 0 乘法 1 加中心 2 位址 3,4 畫布讀出
            v   <= {v[3:0],   st == S_SAMP};
            fst <= {fst[3:0], {si, sj} == 4'd0};
            lst <= {lst[3:0], {si, sj} == 4'd15};
            mx  <= ux * $signed({1'b0, k});
            my  <= uy * $signed({1'b0, k});
            qx  <= mx + $signed({2'b0, ccx});
            qy  <= my + $signed({2'b0, ccy});
            ink_addr <= {1'b0, iy[7:0], 8'd0} + {3'd0, iy[7:0], 6'd0} + {8'd0, ix[8:0]};
            rng <= {rng[1:0], (ix >= 0) && (ix < 320) && (iy >= 40) && (iy < 200)};
            if (v[4]) begin acc <= acc_n; if (lst[4]) wi <= wi + 9'd1; end

            rv <= {rv[4:1], run};
            rf <= {rf[4:1], ci == 10'd0 && kx == 3'd0 && ky == 3'd0};
            rl <= {rl[5:1], run && e_ky};

            if (st == S_IDLE && start || st == S_FIN) begin      // 載入外框
                s  <= (w > h) ? w[8:0] : h[8:0]; flat <= ({w[8:0], 1'b0} >= h + {h[8:0], 1'b0});
                ccx <= ({1'b0, x0} + {1'b0, x1} + 10'd1) << 14;
                ccy <= ({2'b0, y0} + {2'b0, y1} + 10'd1) << 14;
            end
            case (st)
                S_IDLE: if (start) begin skip <= part; two <= 1'b0; st <= S_SETUP; end
                S_SETUP: begin
                    k <= s * 8'd205; gi <= 5'd0; gj <= 5'd0; si <= 2'd0; sj <= 2'd0; wi <= 9'd0;
                    wt <= wt + 5'd1; if (wt == 5'd3) begin wt <= 5'd0; st <= S_SAMP; end
                end
                S_SAMP: begin
                    si <= si + 2'd1;
                    if (si == 2'd3) begin
                        sj <= sj + 2'd1;
                        if (sj == 2'd3) begin
                            if (gi == 5'd19) begin
                                gi <= 5'd0;
                                if (gj == 5'd19) st <= S_SWAIT; else gj <= gj + 5'd1;
                            end else gi <= gi + 5'd1;
                        end
                    end
                end
                S_SWAIT: begin                       // 等取樣管線清空
                    wt <= wt + 5'd1;
                    lay <= 2'd0; wa <= 0; wbase <= 0;
                    if (wt == 5'd15) begin wt <= 5'd0; st <= S_MAC; end
                end
                S_MAC: begin
                    ci <= e_ci ? 10'd0 : ci + 10'd1;
                    if (e_ci && !fc) kx <= e_kx ? 3'd0 : kx + 3'd1;
                    if (e_kx && !fc) ky <= e_ky ? 3'd0 : ky + 3'd1;
                    if (e_ky && !fc) sp <= sp + 2'd1;
                    if (e_sp) px <= e_px ? 4'd0 : px + 4'd1;
                    if (e_px) py <= e_py ? 4'd0 : py + 4'd1;
                    if (e_py) g  <= e_g  ? 4'd0 : g  + 4'd1;
                    wa <= (e_ky && !e_py) ? wbase : wa + 1'b1;
                    if (e_py) wbase <= wa + 1'b1;
                    if (e_g) st <= S_MWAIT;
                end
                S_MWAIT: begin                       // 等乘加管線清空，再算下一層
                    wt <= wt + 5'd1;
                    if (wt == 5'd31) begin
                        lay <= lay + 2'd1;
                        st  <= (lay == 2'd3) ? S_FIN : S_MAC;
                    end
                end
                S_FIN: if (skip) begin               // 剛才沒有看記號: 記下結果，再看全部
                    skip <= 1'b0; two <= 1'b1; dm <= dig; gm <= (s < 9'd24) ? 32'sd0 : gap; st <= S_SETUP;
                end else begin
                    usem_r <= two && (gm > gap + (gap >>> 2)) && !(dm == 4'd1 && gap >= NN_THR); st <= S_PICK;
                end
                default: begin                       // S_PICK
                    digit <= usem_r ? dm : dig;
                    ok <= ((usem_r ? gm : gap) >= (strict ? 3 * NN_THR : NN_THR)) && (s >= 9'd24); tiny <= (s < 9'd24);
                    done <= 1'b1; st <= S_IDLE;
                end
            endcase
        end
    end
endmodule

// ---------------------------------------------------------------------------
// mac8 : 乘加器，整個放在一個 DSP48 裡 (乘法 -> 暫存 -> 累加)
//   en 比 x, w 晚一個時脈；first = 1 時從 0 開始累加
// ---------------------------------------------------------------------------
(* use_dsp = "yes" *)
module mac8 (
    input  wire               clk,
    input  wire signed [8:0]  x,
    input  wire signed [7:0]  w,
    input  wire               en, first,
    output reg  signed [31:0] sum
);
    reg signed [16:0] p;
    always @(posedge clk) begin
        p <= x * w;
        if (en) sum <= (first ? 32'sd0 : sum) + p;
    end
endmodule
