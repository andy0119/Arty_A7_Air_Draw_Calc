`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_calc : 算式狀態機與四則運算
//   1. 模擬「寫數字 / 選符號 / 退格」，比對畫面上的兩行文字
//   2. 隨機的數字 (含小數) 直接送進 calc_core，和 100 bit 整數算出的標準答案比對
// ---------------------------------------------------------------------------
module tb_calc;
    `include "glyph_ids.vh"
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, req = 0, last = 1, kv = 0, kb = 0, kc = 0, ink = 0, rd = 0, rok = 1, rsm = 0, rfl = 0;
    reg [2:0] key = 0; reg [3:0] dg = 0;
    wire rs, ic, busy, empty, has; wire [3:0] ld; wire [2:0] msg; wire [191:0] ex, an;
    calc_ctrl dut (.clk(clk), .rst(rst), .recog_req(req), .recog_last(last), .key_v(kv), .key(key), .key_back(kb), .key_clr(kc),
        .ink(ink), .eng_busy(1'b0), .rec_start(rs), .rec_try(), .rec_done(rd), .rec_ok(rok), .rec_small(rsm), .rec_flat(rfl), .rec_digit(dg),
        .ink_clr(ic), .busy(busy), .last_digit(ld), .empty(empty), .has_ans(has), .msg(msg), .expr(ex), .ans(an));
    always @(posedge clk) if (ic) ink <= 0;
    // 假的辨識器: 收到 rec_start 後過 20 個時脈回報 dg
    always begin @(posedge clk); if (rs) begin repeat (20) @(posedge clk); rd <= 1; @(posedge clk); rd <= 0; end end

    integer errors = 0, checks = 0, i, j;
    function automatic [7:0] ch(input [7:0] c);
        case (c[7:1])
            H_ADD: ch = "+"; H_SUB: ch = "-"; H_MUL: ch = "*"; H_DIV: ch = "/"; H_EQ: ch = "="; H_DOT: ch = "."; BLANK: ch = 0;
            default: ch = (c[7:1] < 10 && !c[0]) ? "0" + c[7:1] : "#";
        endcase
    endfunction
    function automatic [191:0] str(input [191:0] t);
        integer n; begin str = 0; for (n = 0; n < 24; n = n + 1) if (ch(t[n*8 +: 8]) != 0) str = {str[183:0], ch(t[n*8 +: 8])}; end
    endfunction
    task check(input [191:0] e1, input [191:0] e2, input [2:0] em);
        begin
            repeat (140) @(posedge clk);
            checks = checks + 1;
            if (str(ex) !== e1 || str(an) !== e2 || msg !== em) begin
                errors = errors + 1;
                if (errors < 20) $display("FAIL: '%0s' '%0s' msg %0d, expected '%0s' '%0s' msg %0d", str(ex), str(an), msg, e1, e2, em);
            end
        end
    endtask
    task idle; begin @(posedge clk); while (busy) @(posedge clk); end endtask
    task wr(input [3:0] d); begin dg <= d; ink <= 1; @(posedge clk); req <= 1; @(posedge clk); req <= 0; idle; end endtask
    task k(input [2:0] c); begin key <= c; kv <= 1; @(posedge clk); kv <= 0; idle; end endtask
    task back; begin kb <= 1; @(posedge clk); kb <= 0; idle; end endtask
    // 實際電路清除畫布約 0.8 ms，期間不能寫字，所以清除後等幾個時脈再寫
    task clear; begin kc <= 1; @(posedge clk); kc <= 0; repeat (5) @(posedge clk); idle; end endtask
    localparam ADD = 1, SUB = 2, MUL = 3, DIV = 4, EQ = 5, DOT = 6;
    // 依照字串輸入: 數字用「寫」的，其他用按鍵
    task ty(input [191:0] s);
        integer q; reg [7:0] c;
        begin
            for (q = 23; q >= 0; q = q - 1) begin
                c = s[q*8 +: 8];
                case (c) "+": k(ADD); "-": k(SUB); "*": k(MUL); "/": k(DIV); "=": k(EQ); ".": k(DOT); "<": back;
                    default: if (c >= "0" && c <= "9") wr(c - "0"); endcase
            end
        end
    endtask

    // ---- 標準答案 (單位 0.01): 用 100 bit 整數直接算
    reg [99:0] q; reg neg, bad; reg [191:0] ref_s;
    task model(input integer o, input an_, input [39:0] a, input [39:0] b);
        begin
            neg = an_; bad = 0; q = 0;
            case (o)
                ADD, SUB: if (an_ == (o == SUB)) q = a + b; else if (a >= b) q = a - b; else begin q = b - a; neg = !an_; end
                MUL: q = ({60'd0, a} * {60'd0, b} + 50) / 100;
                default: if (b == 0) bad = 1; else q = ({60'd0, a} * 200 + b) / (2 * {60'd0, b});
            endcase
            if (q >= 64'd10000000000) bad = 1;
            if (q == 0) neg = 0;
            fmt(q[39:0], ref_s); if (neg) ref_s = nstr(ref_s); ref_s = estr(ref_s);
        end
    endtask
    function automatic [191:0] pre(input [191:0] s_, input [7:0] c_);     // 在字串前面加一個字
        integer n; reg f;
        begin pre = s_; f = 0; for (n = 0; n < 24; n = n + 1) if (!f && s_[n*8 +: 8] == 0) begin pre[n*8 +: 8] = c_; f = 1; end end
    endfunction
    function [191:0] nstr(input [191:0] s_); nstr = pre(s_, "-"); endfunction
    function [191:0] estr(input [191:0] s_); estr = pre(s_, "="); endfunction
    task fmt(input [39:0] v, output [191:0] s_);
        begin
            s_ = 0;
            if (v % 100 == 0) $sformat(s_, "%0d", v / 100);
            else if (v % 10 == 0) $sformat(s_, "%0d.%0d", v / 100, (v % 100) / 10);
            else $sformat(s_, "%0d.%02d", v / 100, v % 100);
        end
    endtask

    // ---- 直接測 calc_core
    reg go = 0, tan = 0; reg [2:0] top_ = 0; reg [39:0] tav = 0, tbv = 0;
    wire cd, crn; wire [1:0] ce, crs; wire [39:0] crd; wire [3:0] crn_n;
    calc_core u_c (.clk(clk), .rst(rst), .start(go), .op(top_), .a_neg(tan), .a_v(tav), .b_v(tbv),
        .done(cd), .err(ce), .r_neg(crn), .r_d(crd), .r_s(crs), .r_n(crn_n));
    function automatic [39:0] bcd(input [39:0] v); reg [39:0] z; integer n; begin z = v; for (n = 0; n < 10; n = n + 1) begin bcd[n*4 +: 4] = z % 10; z = z / 10; end end endfunction
    function automatic [39:0] unb(input [39:0] v); integer n; begin unb = 0; for (n = 9; n >= 0; n = n - 1) unb = unb * 10 + v[n*4 +: 4]; end endfunction
    reg [39:0] p10 [0:10];
    function automatic [39:0] rnum(input integer kind);                   // 各種長度的數字都要測到
        integer n; reg [63:0] z;
        begin
            n = $urandom_range(10); z = {$urandom, $urandom};
            rnum = (kind == 2) ? p10[n] - (n > 0) : z % p10[n];
        end
    endfunction
    integer cyc, maxcyc = 0, nn, ncore = 0, nerr0 = 0, nerr1 = 0; reg [39:0] back_v;
    task core(input integer o, input an_, input [39:0] a, input [39:0] b);
        begin
            top_ <= o; tan <= an_; tav <= bcd(a); tbv <= bcd(b); go <= 1; @(posedge clk); go <= 0; cyc = 0;
            @(posedge clk); while (!cd && cyc < 1000) begin @(posedge clk); cyc = cyc + 1; end
            if (cyc > maxcyc) maxcyc = cyc;
            model(o, an_, a, b); ncore = ncore + 1;
            // 由輸出還原成數值，並檢查位數與小數位數是最短的寫法
            back_v = unb(crd) * p10[2 - crs]; nn = crs + 1; for (i = crs + 1; i < 10; i = i + 1) if (unb(crd) >= p10[i]) nn = i + 1;
            if (bad) begin
                if (o == DIV && b == 0) nerr0 = nerr0 + 1; else nerr1 = nerr1 + 1;
                if (ce !== ((o == DIV && b == 0) ? 1 : 2)) begin errors = errors + 1; $display("FAIL core err %0d: op %0d %0d %0d", ce, o, a, b); end
            end else if (ce !== 0 || crn !== neg || back_v !== q[39:0] || crn_n !== nn || (crs != 0 && crd[3:0] == 0)) begin
                errors = errors + 1;
                if (errors < 20) $display("FAIL core: op %0d %b %0d, %0d -> %b %h s%0d n%0d err %0d, expected %b %0d n%0d", o, an_, a, b, crn, crd, crs, crn_n, ce, neg, q, nn);
            end
        end
    endtask

    integer a, b, o; reg [191:0] s1, s2;
    initial begin
        p10[0] = 1; for (j = 1; j <= 10; j = j + 1) p10[j] = p10[j-1] * 10;
        repeat (5) @(posedge clk); rst <= 0; repeat (5) @(posedge clk);
        check("", "", 0); if (!empty) begin errors = errors + 1; $display("FAIL: not empty"); end
        // 四則運算與小數
        ty("16"); check("16", "", 0); ty("/"); check("16/", "", 0); ty("5"); check("16/5", "", 0); ty("="); check("16/5", "=3.2", 0);
        if (!has) begin errors = errors + 1; $display("FAIL: has_ans"); end
        ty("*"); check("3.2*", "", 0); ty("5="); check("3.2*5", "=16", 0);                      // 答案接著算
        ty("10/3="); check("10/3", "=3.33", 0); ty("*3="); check("3.33*3", "=9.99", 0);
        ty("7"); check("7", "", 0); ty("/3="); check("7/3", "=2.33", 0);                         // 答案後寫數字 = 新算式
        ty("20/3="); check("20/3", "=6.67", 0); ty("2/3="); check("2/3", "=0.67", 0);
        ty("1/8="); check("1/8", "=0.13", 0); ty("1/3="); check("1/3", "=0.33", 0); ty("1/999="); check("1/999", "=0", 0);
        ty("0.1+0.2="); check("0.1+0.2", "=0.3", 0); ty("1.5*1.5="); check("1.5*1.5", "=2.25", 0); ty("0.05*0.5="); check("0.05*0.5", "=0.03", 0);
        ty("3-"); ty("5.25="); check("3-5.25", "=-2.25", 0); ty("/2="); check("-2.25/2", "=-1.13", 0);
        ty("+1.13="); check("-1.13+1.13", "=0", 0); ty("10/4="); check("10/4", "=2.5", 0);
        ty("999*999="); check("999*999", "=998001", 0);
        // 小數點
        ty("."); check("0.", "", 0); ty("5"); check("0.5", "", 0); ty("."); check("0.5", "", 0); ty("+."); check("0.5+0.", "", 0);
        ty("25="); check("0.5+0.25", "=0.75", 0); clear; ty("12."); check("12.", "", 0); ty("*2="); check("12.*2", "=24", 0);
        // 改符號、連續運算
        clear; ty("8-+"); check("8+", "", 0); ty("9-"); check("17-", "", 0); ty("20="); check("17-20", "=-3", 0);
        ty("*7="); check("-3*7", "=-21", 0); ty("-9="); check("-21-9", "=-30", 0); ty("+40="); check("-30+40", "=10", 0);
        // 退格
        ty("<"); check("-30+40", "", 0); ty("<"); check("-30+4", "", 0); ty("<"); check("-30+", "", 0); ty("<"); check("-30", "", 0);
        ty("<"); check("-3", "", 0); ty("<"); check("", "", 0); ty("<"); check("", "", 0);
        ty("1.25"); ty("<"); check("1.2", "", 0); ty("<"); check("1.", "", 0); ty("<"); check("1", "", 0); ty("<"); check("", "", 0);
        // 沒辨識的筆跡: 按鍵時先辨識；退格先擦掉筆跡
        dg <= 6; ink <= 1; @(posedge clk); k(ADD); check("6+", "", 0);
        dg <= 7; ink <= 1; @(posedge clk); k(EQ); check("6+7", "=13", 0);
        dg <= 4; ink <= 1; @(posedge clk); k(DOT); check("4.", "", 0);
        ink <= 1; @(posedge clk); back; check("4.", "", 0); if (ink) begin errors = errors + 1; $display("FAIL: ink not erased"); end
        clear;
        // 認不出來 / 筆跡太小
        ty("4"); rok <= 0; wr(1); check("4", "", 1); rok <= 1; wr(2); check("42", "", 0);
        rok <= 0; ink <= 1; @(posedge clk); k(ADD); check("42", "", 1); rok <= 1; k(ADD); check("42+", "", 0);
        rsm <= 1; rok <= 0; wr(1); check("42+", "", 0); rsm <= 0; rok <= 1;
        // 先試試看: 認不出來時留著筆跡、不顯示訊息；認得出來就採用；等夠久才請使用者重寫
        last <= 0; rok <= 0; wr(4); check("42+", "", 0); if (!ink) begin errors = errors + 1; $display("FAIL: ink erased by a trial"); end
        rok <= 1; wr(5); check("42+5", "", 0); if (ink) begin errors = errors + 1; $display("FAIL: ink left after a digit"); end
        rok <= 0; wr(4); last <= 1; wr(4); check("42+5", "", 1); if (ink) begin errors = errors + 1; $display("FAIL: ink left after the last try"); end
        last <= 0; ink <= 1; @(posedge clk); k(EQ); check("42+5", "", 1); last <= 1; rok <= 1;      // 按鍵時不再等
        // 晚補的橫線 (剛認出數字之後，認不出來的扁平筆跡): 擦掉，不顯示訊息，也不影響按鍵
        clear; rfl <= 1; ty("7"); check("7", "", 0); rok <= 0; last <= 0; wr(1); check("7", "", 0); if (!ink) begin errors = errors + 1; $display("FAIL: late bar erased too early"); end
        last <= 1; wr(1); check("7", "", 0); if (ink) begin errors = errors + 1; $display("FAIL: late bar not erased"); end
        ink <= 1; @(posedge clk); k(ADD); check("7+", "", 0); wr(1); check("7+", "", 1);              // 按過符號之後就不是補筆劃了
        rok <= 1; ty("5"); rok <= 0; rfl <= 0; wr(1); check("7+5", "", 1);                            // 不是扁平的
        rfl <= 1; ink <= 1; @(posedge clk); k(EQ); check("7+5", "=12", 0); wr(1); check("7+5", "=12", 1); rfl <= 0; rok <= 1;
        clear; check("", "", 0);
        // 沒有數字時按符號、超過 8 位、前導 0、沒有第二個數時按等於
        ty("+="); check("", "", 0); ty("123456789"); check("12345678", "", 2); ty("+"); check("12345678+", "", 0);
        ty("005"); check("12345678+5", "", 0); ty("0.123"); check("12345678+50.12", "", 3);
        clear; ty("5*="); check("5*", "", 0); ty("0="); check("5*0", "=0", 0);
        clear; ty("12345678.12"); check("12345678.12", "", 0); ty("3"); check("12345678.12", "", 3); ty("<<"); check("12345678.", "", 0);
        // 除以 0、答案太大: 保留算式，可以退格修改
        clear; ty("5/0="); check("5/0", "", 4); ty("<"); check("5/", "", 0); ty("2="); check("5/2", "=2.5", 0);
        clear; ty("5/0+"); check("5/0", "", 4); ty(".5="); check("5/0.5", "=10", 0);
        clear; ty("99999999*10="); check("99999999*10", "", 5); ty("<"); check("99999999*1", "", 0); ty("="); check("99999999*1", "=99999999", 0);
        ty("+1="); check("99999999+1", "", 5);
        // 最長的算式剛好 24 格
        clear; ty("0-99999999.99="); check("0-99999999.99", "=-99999999.99", 0); ty("+"); ty("10000000.01="); check("-99999999.99+10000000.01", "=-89999999.98", 0);
        // 隨機算式 (從按鍵輸入)
        for (j = 0; j < 150; j = j + 1) begin
            a = $urandom_range(99999); b = $urandom_range(99999); o = $urandom_range(4, 1);
            if (j % 3 == 0) begin a = (a % 100) * 100; b = (b % 10) * 100; end
            if (j % 3 == 1) begin a = a - a % 10; b = b - b % 10; end
            fmt(a, s1); fmt(b, s2);
            clear; ty(s1); k(o); ty(s2); ty("="); model(o, 0, a, b);
            // 接成 s1 符號 s2
            s1 = {s1[183:0], (o == 1) ? "+" : (o == 2) ? "-" : (o == 3) ? "*" : "/"};
            for (i = 23; i >= 0; i = i - 1) if (s2[i*8 +: 8] != 0) s1 = {s1[183:0], s2[i*8 +: 8]};
            if (bad) check(s1, "", (o == DIV && b == 0) ? 4 : 5); else check(s1, ref_s, 0);
        end
        $display("UI: %0d checks, %0d errors", checks, errors);
        // 運算核心
        for (j = 0; j < 12000; j = j + 1) core(j % 4 + 1, $urandom_range(1), rnum(j % 3), rnum((j / 3) % 3));
        core(DIV, 0, 0, 0); core(DIV, 1, 0, 700); core(MUL, 1, 3, 1); core(DIV, 0, 100, 40'd9999999999); core(DIV, 0, 40'd9999999999, 1);
        core(ADD, 0, 40'd9999999999, 1); core(MUL, 0, 40'd9999999999, 40'd9999999999); core(MUL, 0, 40'd9999999999, 100); core(MUL, 0, 40'd9999999995, 101);
        $display("core: %0d cases (%0d /0, %0d overflow), slowest %0d clocks", ncore, nerr0, nerr1, maxcyc);
        if (errors == 0) $display("PASS"); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
