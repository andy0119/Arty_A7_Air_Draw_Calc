`timescale 1ns/1ps
// ===========================================================================
// Arty A7-100T 空中塗鴉與計算機
//
//  相機 (OV5640, JC+JD) -> 追蹤色筆 -> 空中畫圖 / 手寫數字辨識 / 計算 -> HDMI (JB)
//  全部是硬體電路，沒有處理器也沒有軟體；電腦只用來燒錄，存圖功能才需要接序列埠
//
//  SW0   下筆方式: 0 = 空中 (停一下下筆，再停一下提筆)，1 = 按住 BTN0 才畫
//  SW1   0 = 畫面像鏡子 (人面對鏡頭)，1 = 不左右翻轉
//  SW2   1 = 畫面轉 180 度 (相機倒著裝)
//  SW3   1 = 設定模式 (洋紅色 = 被當成色筆的地方，深灰色 = 不會動所以忽略的背景，並顯示對焦數值)
//
//          一般                               設定模式 (SW3 = 1)
//  BTN0  下筆 / 提筆 (SW0 = 1 時按住才畫)     換追蹤的顏色 (紅 綠 藍 黃)
//  BTN1  塗鴉: 換筆的粗細；算術: 退格         門檻降低 (比較容易抓到)
//  BTN2  清除                                 門檻提高 (比較不會誤抓)
//  BTN3  切換塗鴉 / 算術                      重新初始化相機
//
//  LD4~LD7  塗鴉: 目前筆色 (紅 綠 藍 橡皮擦)；算術: 剛辨識到的數字 (二進位)；設定: 追蹤的顏色
//  RGB LD0  相機: 藍 = 初始化中，綠 = 正常，紅 = 異常
//  RGB LD1  目前筆色       RGB LD2  暗 = 看不到色筆，藍 = 看到了，綠 = 正在畫
//  RGB LD3  紫 = 塗鴉，青 = 算術，黃 = 設定，白 = 傳圖中
// ===========================================================================
module top #(
    parameter integer SYS_HZ     = 100_000_000,
    parameter integer BAUD       = 921_600,
    parameter integer MS_CYC     = SYS_HZ / 1000,     // 模擬時可縮短
    parameter         HDMI_SWAP  = 1'b1,              // 已實測: JB1-4 為正端。換了模組沒畫面時改成 0
    parameter [1:0]   COLOR_INIT = 2'd1,              // 開機時追蹤的顏色: 0 紅 1 綠 2 藍 3 黃
    parameter [7:0]   TH_INIT    = 8'd96,             // 顏色門檻 (最低飽和度 /256)
    parameter [3:0]   R_CALC     = 4'd5               // 算術模式筆刷半徑 (和 tools/train_digits.py 的 R 一致)
)(
    input  wire       clk100,
    input  wire       ck_rst_n,
    input  wire [3:0] btn,
    input  wire [3:0] sw,
    output reg  [3:0] led,
    output wire       led0_r, led0_g, led0_b,
    output wire       led1_r, led1_g, led1_b,
    output wire       led2_r, led2_g, led2_b,
    output wire       led3_r, led3_g, led3_b,
    output wire       uart_txd,
    // PMOD-CAMERA (MUSE LAB) 插在 JC + JD；哪一排是 1-4 腳由 map_sel 開機時自動判斷
    inout  wire [7:0] jc,
    input  wire [7:0] jd,
    // PMOD-HDMI (MUSE LAB) 插在 JB
    output wire [7:0] jb
);
    // ------------------------------------------------------------------ 時脈
    wire clk, clk_xclk, locked, clk_pix, clk_ser, locked_hdmi;
    clk_gen u_clk (.clk100(clk100), .clk_sys(clk), .clk_xclk(clk_xclk), .locked(locked),
                   .clk_pix(clk_pix), .clk_ser(clk_ser), .locked_hdmi(locked_hdmi));

    // ------------------------------------------------------------------ 相機腳位對應
    //  map_sel = 0: 「PK HR SCL / D7 D5 D3 D1」那排 = Pmod 1-4 腳；1: 上下排對調
    wire map_sel;
    wire [2:0] m4 = {map_sel, 2'b00};
    localparam [2:0] I_PCLK = 3'd1, I_HREF = 3'd2, I_VSYNC = 3'd6, I_SDA = 3'd7;
    wire xq_a, xq_b, scl_drv, sda_oe, xclk_en;
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) u_xclk_a (
        .Q(xq_a), .C(clk_xclk), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) u_xclk_b (
        .Q(xq_b), .C(clk_xclk), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
    assign jc[5] = (!map_sel && xclk_en) ? xq_a : 1'bz; // map0: JC8 = XCLK
    assign jc[1] = ( map_sel && xclk_en) ? xq_b : 1'bz; // map1: JC2 = XCLK
    assign jc[3] = ((!map_sel && !scl_drv) || ( map_sel && sda_oe)) ? 1'b0 : 1'bz;   // SCL / SDA 開汲極
    assign jc[7] = (( map_sel && !scl_drv) || (!map_sel && sda_oe)) ? 1'b0 : 1'bz;
    assign jc[0] = 1'bz;  assign jc[2] = 1'bz;
    assign jc[4] = 1'bz;  assign jc[6] = 1'bz;

    wire cam_pclk_raw = jc[I_PCLK  ^ m4];
    wire cam_href     = jc[I_HREF  ^ m4];
    wire cam_vsync    = jc[I_VSYNC ^ m4];
    wire sda_in       = jc[I_SDA   ^ m4];
    wire [7:0] cam_d  = map_sel ? {jd[4], jd[0], jd[5], jd[1], jd[6], jd[2], jd[7], jd[3]}
                                : {jd[0], jd[4], jd[1], jd[5], jd[2], jd[6], jd[3], jd[7]};
    wire pclk;
    BUFG u_pclk_bufg (.I(cam_pclk_raw), .O(pclk));

    // ------------------------------------------------------------------ 重置 (RESET 要按住 0.2 秒)
    (* ASYNC_REG = "TRUE" *) reg [1:0] rstn_s = 2'b11;
    reg [24:0] rbtn_cnt = 25'd0;
    reg        rbtn = 1'b0;
    always @(posedge clk) begin
        rstn_s <= {rstn_s[0], ck_rst_n};
        if (rstn_s[1]) begin rbtn_cnt <= 25'd0; rbtn <= 1'b0; end
        else if (rbtn_cnt == SYS_HZ / 5) rbtn <= 1'b1;
        else rbtn_cnt <= rbtn_cnt + 25'd1;
    end
    reg [7:0] rst_sh = 8'hFF;
    always @(posedge clk) rst_sh <= (!locked || rbtn) ? 8'hFF : {rst_sh[6:0], 1'b0};
    wire rst = rst_sh[7];

    // PCLK 域用同步重置: 非同步重置可能在寫入的瞬間改變位址，弄壞記憶體的內容
    (* ASYNC_REG = "TRUE" *) reg [2:0] prst_sh = 3'b111;
    always @(posedge pclk) prst_sh <= {prst_sh[1:0], rst};
    wire prst = prst_sh[2];

    // ------------------------------------------------------------------ 按鍵、開關
    wire [3:0] press, held;
    debounce #(.N(4), .CNT(MS_CYC * 10)) u_db (.clk(clk), .in(btn), .press(press), .level(held));
    (* ASYNC_REG = "TRUE" *) reg [3:0] sw_a = 4'd0, sw_s = 4'd0;
    always @(posedge clk) begin sw_a <= sw; sw_s <= sw_a; end
    wire setup  = sw_s[3];
    reg  flip_x = 1'b1, flip_y = 1'b0;                          // 先存成暫存器，才能安全送到其他時脈
    always @(posedge clk) begin flip_x <= ~sw_s[1] ^ sw_s[2]; flip_y <= sw_s[2]; end

    reg [1:0] tcol;                        // 追蹤的顏色
    reg [7:0] th;
    always @(posedge clk)
        if (rst) begin tcol <= COLOR_INIT; th <= TH_INIT; end
        else if (setup) begin
            if (press[0]) tcol <= tcol + 2'd1;
            if (press[1] && th > 8'd8)   th <= th - 8'd8;
            if (press[2] && th < 8'd240) th <= th + 8'd8;
        end

    // ------------------------------------------------------------------ 相機控制
    //   設定完成後若 3 秒內都沒有影像，自動重新初始化
    wire        init_done, no_sig;
    wire [15:0] chip_id;
    wire [7:0]  sccb_err, id_tries;
    reg  [28:0] retry_cnt;
    reg         retry;
    reg         live;                              // 影像正在送 (收到過影格，而且 1 秒內還有)
    always @(posedge clk) begin
        retry <= 1'b0;
        if (rst || !init_done || !no_sig) retry_cnt <= 29'd0;
        else if (retry_cnt == 3 * SYS_HZ - 1) begin retry_cnt <= 29'd0; retry <= 1'b1; end
        else retry_cnt <= retry_cnt + 29'd1;
    end
    ov5640_ctrl #(.SYS_HZ(SYS_HZ), .SCCB_HZ(50_000)) u_ctrl (
        .clk(clk), .rst(rst), .restart(retry || (setup && press[3])), .live(live), .xclk_en(xclk_en),
        .cam_rst_n(), .cam_pwdn(),
        .scl(scl_drv), .sda_oe(sda_oe), .sda_in(sda_in),
        .init_done(init_done), .chip_id(chip_id), .err_cnt(sccb_err),
        .map_sel(map_sel), .tries(id_tries));

    // ------------------------------------------------------------------ PCLK 域: 擷取 + 找色筆
    wire        pv, fsync, s1_v, s1_m, s1_i, r_valid, r_tgl;
    wire [15:0] pd, s1_p;
    wire [10:0] px, py, s1_x, s1_y;
    wire [11:0] r_cx2, r_cy2;
    cam_capture u_cap (
        .pclk(pclk), .rst(prst), .vsync_in(cam_vsync), .href_in(cam_href), .d_in(cam_d),
        .pix_valid(pv), .pix_data(pd), .x(px), .y(py), .frame_sync(fsync), .frame_w(), .frame_h());
    marker_detect u_det (
        .clk(pclk), .rst(prst), .pix_valid(pv), .pix(pd), .x(px), .y(py), .frame_sync(fsync),
        .color(tcol), .th(th),
        .s1_valid(s1_v), .s1_pix(s1_p), .s1_x(s1_x), .s1_y(s1_y), .s1_match(s1_m), .s1_ign(s1_i),
        .res_valid(r_valid), .res_cx2(r_cx2), .res_cy2(r_cy2), .res_tgl(r_tgl));

    wire [9:0]  cam_x, cam_y;
    wire [23:0] cam_rgb;
    cam_fb u_fb (
        .pclk(pclk), .s1_valid(s1_v), .s1_pix(s1_p), .s1_x(s1_x), .s1_y(s1_y), .s1_match(s1_m), .s1_ign(s1_i),
        .overlay(setup), .flip_x(flip_x), .flip_y(flip_y),
        .clk_pix(clk_pix), .rx(cam_x), .ry(cam_y), .rgb(cam_rgb));

    wire [13:0] focus_p;
    focus_meter u_focus (.clk(pclk), .rst(prst), .valid(s1_v), .pix(s1_p), .x(s1_x), .y(s1_y), .val(focus_p));

    // ------------------------------------------------------------------ 色筆位置 -> 系統域
    (* ASYNC_REG = "TRUE" *) reg [2:0] res_s;
    always @(posedge clk) res_s <= {res_s[1:0], r_tgl};
    wire res_new = res_s[2] ^ res_s[1];            // 結果在整個影格期間都穩定
    reg  [3:0]  fr_d;
    reg         dv;
    reg  [10:0] tx, ty;
    reg  [9:0]  det_x;
    reg  [8:0]  det_y;
    reg  [13:0] focus;
    always @(posedge clk) begin
        if (rst) focus <= 14'd0; else if (res_new) focus <= focus_p;
        fr_d <= rst ? 4'd0 : {fr_d[2:0], res_new};
        if (res_new) begin dv <= r_valid; tx <= r_cx2[11:1]; ty <= r_cy2[11:1]; end
        if (tx > 11'd639) tx <= 11'd639;
        if (ty > 11'd479) ty <= 11'd479;
        det_x <= flip_x ? 10'd639 - tx[9:0] : tx[9:0];
        det_y <= flip_y ? 9'd479  - ty[8:0] : ty[8:0];
    end

    reg [27:0] sig_cnt;                            // 超過 1 秒沒有新影格
    reg        sig_lost;
    always @(posedge clk)
        if (rst || res_new) begin sig_cnt <= 28'd0; sig_lost <= 1'b0; end
        else if (sig_cnt == SYS_HZ - 1) sig_lost <= 1'b1;
        else sig_cnt <= sig_cnt + 28'd1;
    assign no_sig = sig_lost;
    always @(posedge clk) if (rst || no_sig) live <= 1'b0; else if (res_new) live <= 1'b1;

    // ------------------------------------------------------------------ 操作介面
    wire        mode, vis, pen, draw, st_end, st_drop, key_v, key_back, key_clr, save_req, recog_req, recog_last;
    wire        ink, body, eng_busy, calc_busy, saving, pend, fresh, armed, stuck, st_lead;
    wire [2:0]  color;
    wire [1:0]  size;
    wire [2:0]  key;
    wire [3:0]  hold_r, cell_id;
    wire [6:0]  prog;
    wire [9:0]  cur_x;
    wire [8:0]  cur_y, dx0, dx1;
    wire [7:0]  dy0, dy1;
    ui_ctrl #(.MS_CYC(MS_CYC)) u_ui (
        .clk(clk), .rst(rst), .fr(fr_d[3]), .det_v(dv), .det_x(det_x), .det_y(det_y), .no_sig(no_sig),
        .press(press), .btn0(held[0]), .pen_btn(sw_s[0]), .setup(setup),
        .lock(calc_busy || saving || eng_busy), .saving(saving), .ink(ink), .body(body),
        .mode(mode), .color(color), .size(size), .vis(vis), .cur_x(cur_x), .cur_y(cur_y), .pen(pen),
        .fresh(fresh), .armed(armed), .stuck(stuck), .hold_r(hold_r), .cell_id(cell_id), .prog(prog),
        .draw(draw), .dx0(dx0), .dx1(dx1), .dy0(dy0), .dy1(dy1), .st_end(st_end), .st_lead(st_lead), .st_drop(st_drop), .pend(pend),
        .key_v(key_v), .key(key), .key_back(key_back), .key_clr(key_clr),
        .save_req(save_req), .recog_req(recog_req), .recog_last(recog_last));

    // ------------------------------------------------------------------ 筆刷引擎、兩張畫布、目前這一筆的暫存層
    wire        calc_clr, eng_we, eng_we_clr, eng_lead, cur_we, cur_d, cur_qa, cur_qb, mark, rec_skip;
    wire        doodle_clr = key_clr && !mode;
    wire [16:0] eng_addr, cur_addr, rec_addr, dump_addr, ink_addr;
    wire [8:0]  bx0, bx1, mx0, mx1;
    wire [7:0]  by0, by1, my0, my1;
    reg  [1:0]  tgt;                               // 寫入目標: bit0 塗鴉、bit1 算術 (重置時兩張都清)
    reg  [2:0]  dval = 3'd0;                       // 這一筆的顏色: 1 紅 2 橙 3 黃 4 綠 5 藍 6 紫 7 黑，橡皮擦 = 0
    always @(posedge clk) begin
        if (rst)                    tgt <= 2'b11;
        else if (calc_clr)          tgt <= 2'b10;
        else if (doodle_clr)        tgt <= 2'b01;
        else if (draw && !eng_busy) tgt <= mode ? 2'b10 : 2'b01;
        if (draw && !eng_busy) dval <= color + 3'd1;
    end

    reg [3:0] rad;
    always @(*)
        if (mode)               rad = R_CALC;
        else if (color == 3'd7) rad = (size == 2'd0) ? 4'd5 : (size == 2'd1) ? 4'd8 : 4'd12;   // 橡皮擦
        else                    rad = (size == 2'd0) ? 4'd1 : (size == 2'd1) ? 4'd2 : 4'd4;

    pen_draw u_pen (
        .clk(clk), .rst(rst), .start(draw), .x0(dx0), .x1(dx1), .y0(dy0), .y1(dy1), .r(rad),
        .commit(st_end), .lead(st_lead), .cancel(st_drop),
        .clr_req(calc_clr || doodle_clr), .track(tgt[1]), .busy(eng_busy),
        .cur_we(cur_we), .cur_d(cur_d), .cur_a(cur_addr), .cur_q(cur_qa),
        .cv_we(eng_we), .cv_clr(eng_we_clr), .cv_lead(eng_lead), .cv_a(eng_addr),
        .ink(ink), .bx0(bx0), .bx1(bx1), .by0(by0), .by1(by1),
        .mark(mark), .body(body), .mx0(mx0), .mx1(mx1), .my0(my0), .my1(my1));

    ink_mem #(.W(1)) u_cur (
        .clka(clk), .wea(cur_we), .addra(cur_addr), .dina(cur_d), .douta(cur_qa),
        .clkb(clk_pix), .addrb(ink_addr), .doutb(cur_qb));
    wire [2:0] dd_qa, dd_qb;
    wire [1:0] ca_qa, ca_qb;         // 算術畫布: bit0 有筆跡，bit1 可能只是移到起筆點的路徑
    ink_mem #(.W(3)) u_doodle (
        .clka(clk), .wea(eng_we && tgt[0]), .addra(eng_busy ? eng_addr : dump_addr),
        .dina(eng_we_clr ? 3'd0 : dval), .douta(dd_qa),
        .clkb(clk_pix), .addrb(ink_addr), .doutb(dd_qb));
    ink_mem #(.W(2)) u_calc_ink (
        .clka(clk), .wea(eng_we && tgt[1]), .addra(eng_busy ? eng_addr : rec_addr),
        .dina(eng_we_clr ? 2'd0 : {eng_lead, 1'b1}), .douta(ca_qa),
        .clkb(clk_pix), .addrb(ink_addr), .doutb(ca_qb));

    // ------------------------------------------------------------------ 數字辨識與計算
    wire         rec_start, rec_try, rec_done, rec_ok, rec_small, rec_flat, empty, has_ans;
    wire [3:0]   rec_digit, last_digit;
    wire [2:0]   msg;
    wire [8:0]   img_addr;
    wire [4:0]   img_q;
    wire [191:0] expr, ans;
    digit_recog u_rec (
        .clk(clk), .rst(rst), .start(rec_start), .strict(rec_try), .bx0(bx0), .bx1(bx1), .by0(by0), .by1(by1),
        .part(mark && body), .mx0(mx0), .mx1(mx1), .my0(my0), .my1(my1), .skip(rec_skip),
        .busy(), .done(rec_done), .ok(rec_ok), .tiny(rec_small), .flat(rec_flat), .digit(rec_digit),
        .ink_addr(rec_addr), .ink_q(ca_qa[0] && !(rec_skip && ca_qa[1])), .img_ra(img_addr), .img_q(img_q));
    calc_ctrl u_calc (
        .clk(clk), .rst(rst), .recog_req(recog_req), .recog_last(recog_last), .key_v(key_v), .key(key),
        .key_back(key_back), .key_clr(key_clr && mode), .ink(ink), .eng_busy(eng_busy),
        .rec_start(rec_start), .rec_try(rec_try), .rec_done(rec_done), .rec_ok(rec_ok), .rec_small(rec_small), .rec_flat(rec_flat),
        .rec_digit(rec_digit), .ink_clr(calc_clr), .busy(calc_busy),
        .last_digit(last_digit), .empty(empty), .has_ans(has_ans), .msg(msg), .expr(expr), .ans(ans));

    // ------------------------------------------------------------------ 選用: 傳圖到電腦
    wire       tx_v, tx_busy;
    wire [7:0] tx_d;
    uart_dump u_dump (
        .clk(clk), .rst(rst), .save(save_req), .dig(rec_done && !rec_small && (rec_ok || !rec_try)),
        .dig_res({~rec_ok, 3'd0, rec_digit}), .saving(saving),
        .ink_addr(dump_addr), .ink_q(dd_qa), .img_addr(img_addr), .img_q(img_q),
        .tx_v(tx_v), .tx_d(tx_d), .tx_busy(tx_busy));
    uart_tx #(.DIV(SYS_HZ / BAUD)) u_tx (
        .clk(clk), .rst(rst), .valid(tx_v), .data(tx_d), .busy(tx_busy), .txd(uart_txd));

    // ------------------------------------------------------------------ 畫面下方的文字
    wire [15:0]  th_bcd, focus_bcd, temp_bcd;
    wire [7:0]   temp;
    chip_temp #(.PERIOD(MS_CYC * 100)) u_temp (.clk(clk), .rst(rst), .temp(temp));
    wire [383:0] text;
    bin2bcd u_b0 (.clk(clk), .rst(rst), .bin({6'd0, th}), .bcd(th_bcd));
    bin2bcd u_b1 (.clk(clk), .rst(rst), .bin(focus), .bcd(focus_bcd));
    bin2bcd u_b2 (.clk(clk), .rst(rst), .bin((temp > 8'd99) ? 14'd99 : {6'd0, temp}), .bcd(temp_bcd));      // 畫面只有兩位數
    ui_text u_txt (
        .clk(clk), .mode(mode), .setup(setup), .saving(saving), .no_sig(no_sig), .vis(vis), .pen(pen), .fresh(fresh), .armed(armed), .stuck(stuck), .ink(ink),
        .pen_btn(sw_s[0]), .on_key(cell_id != 4'd15), .tcol(tcol), .th_bcd(th_bcd[11:0]), .focus_bcd(focus_bcd), .temp_bcd(temp_bcd[7:0]),
        .expr(expr), .ans(ans), .empty(empty), .has_ans(has_ans), .msg(msg), .text(text));

    // ------------------------------------------------------------------ HDMI
    localparam integer UW = 431;
    reg  [UW-1:0] ui_bus;
    wire          ui_req;
    (* ASYNC_REG = "TRUE" *) reg [2:0] req_s;
    always @(posedge clk) begin                    // 顯示端每張畫面來要一次，其餘時間資料保持不變
        req_s <= {req_s[1:0], ui_req};
        if (rst) ui_bus <= {UW{1'b0}};
        else if (req_s[2] ^ req_s[1])
            ui_bus <= {pend, dval, mode, setup, color, size, vis, pen, hold_r, cell_id, prog, cur_x, cur_y, text};
    end

    reg hrst_r = 1'b1;
    always @(posedge clk) hrst_r <= rst | ~locked_hdmi;
    (* ASYNC_REG = "TRUE" *) reg [1:0] hrst_s = 2'b11;
    reg [3:0] hrst_sh = 4'hF;
    always @(posedge clk_pix) begin
        hrst_s  <= {hrst_s[0], hrst_r};
        hrst_sh <= hrst_s[1] ? 4'hF : {hrst_sh[2:0], 1'b0};
    end
    wire [23:0] rgb;
    wire        de, hs, vs;
    screen #(.UW(UW)) u_scr (
        .clk(clk_pix), .rst(hrst_sh[3]), .ui_in(ui_bus), .ui_req(ui_req), .no_sig(no_sig),
        .cam_x(cam_x), .cam_y(cam_y), .cam_rgb(cam_rgb), .ink_addr(ink_addr), .draw_q(dd_qb), .calc_q(ca_qb[0]), .cur_q(cur_qb),
        .rgb(rgb), .de(de), .hs(hs), .vs(vs));
    hdmi_phy u_phy (.clk_pix(clk_pix), .clk_ser(clk_ser), .rgb(rgb), .de(de), .hs(hs), .vs(vs),
                    .swap(HDMI_SWAP), .jb(jb));

    // ------------------------------------------------------------------ LED
    reg [5:0] pwm = 6'd0;
    always @(posedge clk) pwm <= pwm + 6'd1;
    wire dim    = (pwm[3:0] == 4'd0);              // RGB LED 很亮，只開 1/16
    wire faint  = (pwm[5:4] == 2'd0);              // 再暗 4 倍，混出橙色用
    wire cam_ok = init_done && (sccb_err == 8'd0) && (chip_id == 16'h5640);
    wire cam_no = !init_done && (id_tries >= 8'd4);
    reg [2:0] l0, l1, l2, l3;                      // {R, G, B}
    always @(posedge clk) begin
        led <= setup ? (4'd1 << tcol) : mode ? last_digit : {1'b0, color} + 4'd1;
        l0  <= (cam_no || (init_done && (!cam_ok || no_sig))) ? 3'b100 : init_done ? 3'b010 : 3'b001;
        case (mode ? 3'd7 : color)
            3'd0:    l1 <= 3'b100;
            3'd1:    l1 <= {1'b1, faint, 1'b0};
            3'd2:    l1 <= 3'b110;
            3'd3:    l1 <= 3'b010;
            3'd4:    l1 <= 3'b001;
            3'd5:    l1 <= 3'b101;
            3'd6:    l1 <= 3'b000;                 // 黑色 = 不亮
            default: l1 <= 3'b111;
        endcase
        l2  <= pen ? 3'b010 : vis ? 3'b001 : 3'b000;
        l3  <= saving ? 3'b111 : setup ? 3'b110 : mode ? 3'b011 : 3'b101;
    end
    assign {led0_r, led0_g, led0_b} = l0 & {3{dim}};
    assign {led1_r, led1_g, led1_b} = l1 & {3{dim}};
    assign {led2_r, led2_g, led2_b} = l2 & {3{dim}};
    assign {led3_r, led3_g, led3_b} = l3 & {3{dim}};
endmodule
