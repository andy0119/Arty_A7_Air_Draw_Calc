`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_recog : 筆刷引擎 + 畫布 + 數字辨識，和 Python 整數模型逐位元比對
//   需要 vec.hex (python tools/gen_vectors.py <資料夾>) 與 rtl/*.mem 放在執行目錄
// ---------------------------------------------------------------------------
module tb_recog;
    reg clk = 0; always #5 clk = ~clk;
    `include "nn_params.vh"
    reg rst = 1, start = 0, clr = 0, go = 0, strict = 0;
    reg [8:0] x0, x1; reg [7:0] y0, y1;
    reg com = 0; wire cwe, cd, cq; wire [16:0] ca;
    wire busy, we, we_clr, ink, q, rbusy, done, ok, tiny, flat;
    wire [16:0] ea, ra; wire [8:0] bx0, bx1; wire [7:0] by0, by1; wire [3:0] digit;
    reg  [8:0] ia = 0; wire [4:0] iq;
    pen_draw u_pen (.clk(clk), .rst(rst), .start(start), .x0(x0), .x1(x1), .y0(y0), .y1(y1), .r(4'd5),
        .commit(com), .cancel(1'b0), .clr_req(clr), .track(1'b1), .busy(busy),
        .cur_we(cwe), .cur_d(cd), .cur_a(ca), .cur_q(cq), .cv_we(we), .cv_clr(we_clr), .cv_a(ea),
        .ink(ink), .bx0(bx0), .bx1(bx1), .by0(by0), .by1(by1));
    ink_mem #(.W(1)) u_cur (.clka(clk), .wea(cwe), .addra(ca), .dina(cd), .douta(cq), .clkb(clk), .addrb(17'd0), .doutb());
    ink_mem #(.W(1)) u_ink (.clka(clk), .wea(we), .addra(busy ? ea : ra), .dina(~we_clr), .douta(q),
        .clkb(clk), .addrb(17'd0), .doutb());
    digit_recog u_rec (.clk(clk), .rst(rst), .start(go), .strict(strict), .bx0(bx0), .bx1(bx1), .by0(by0), .by1(by1),
        .busy(rbusy), .done(done), .ok(ok), .tiny(tiny), .flat(flat), .digit(digit), .ink_addr(ra), .ink_q(q), .img_ra(ia), .img_q(iq));

    reg [31:0] v [0:199999];
    integer p = 0;
`ifdef NETLIST                                  // 測試合成後的電路時沒有這個內部訊號
    wire [31:0] gap = v[p+404];
`else
    wire [31:0] gap = u_rec.gap;
`endif

    integer k, n = 0, errors = 0, bad, t0, unsure = 0;
    initial begin
        $readmemh("vec.hex", v);
        repeat (20) @(posedge clk); rst <= 0; @(posedge clk);
        while (busy) @(posedge clk);
        while (v[p] != 0) begin
            if (v[p] == 1) begin
                x0 <= v[p+1]; y0 <= v[p+2]; x1 <= v[p+3]; y1 <= v[p+4]; start <= 1; @(posedge clk); start <= 0;
                repeat (3) @(posedge clk); while (busy) @(posedge clk);
                p = p + 5;
            end else begin
                com <= 1; @(posedge clk); com <= 0; @(posedge clk); while (busy) @(posedge clk);
                go <= 1; @(posedge clk); go <= 0; t0 = $time;
                @(posedge clk); while (!done) @(posedge clk);
                bad = 0;
                if (digit !== v[p+401][3:0] || ok !== v[p+402][0] || tiny !== v[p+403][0] || gap !== v[p+404] || flat !== v[p+405][0]) begin
                    bad = 1; $display("FAIL #%0d: digit %0d ok %0d tiny %0d gap %0d flat %0d, expected %0d %0d %0d %0d %0d", n, digit, ok, tiny, gap, flat, v[p+401], v[p+402], v[p+403], v[p+404], v[p+405]);
                end
                repeat (3) @(posedge clk);
                for (k = 0; k < 400; k = k + 1) begin
                    ia <= k; repeat (3) @(posedge clk);
                    if (iq !== v[p+1+k][4:0]) begin
                        if (bad < 3) $display("FAIL #%0d: cell %0d = %0d, expected %0d", n, k, iq, v[p+1+k]);
                        bad = bad + 1;
                    end
                end
                if (bad != 0) errors = errors + 1;
                else $display("ok   #%0d: digit %0d ok %0d tiny %0d (%0d clocks)", n, digit, ok, tiny, ($time - t0) / 10 - 1203);
                // 同一個筆跡用嚴格的標準再辨識一次
                strict <= 1; go <= 1; @(posedge clk); go <= 0; @(posedge clk); while (!done) @(posedge clk);
                strict <= 0;
                if (ok !== (!v[p+403][0] && $signed(v[p+404]) >= 3 * NN_THR) || digit !== v[p+401][3:0]) begin
                    errors = errors + 1; $display("FAIL #%0d: strict: digit %0d ok %0d, gap %0d", n, digit, ok, $signed(v[p+404]));
                end
                if (v[p+402][0] && !ok) unsure = unsure + 1;
                n = n + 1; p = p + 406;
                clr <= 1; @(posedge clk); clr <= 0; @(posedge clk); while (busy) @(posedge clk);
                if (ink) begin errors = errors + 1; $display("FAIL: ink flag still set after clear"); end
            end
        end
        if (errors == 0 && n > 0) $display("PASS (%0d digits, %0d of them only without strict)", n, unsure); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
