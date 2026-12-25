`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_temp : 晶片溫度換算 (0 ~ 125 度，誤差 1 度以內；0 度以下顯示 0)
// ---------------------------------------------------------------------------
module tb_temp;
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1; wire [7:0] t; integer c, e, bad = 0, worst = 0;
    chip_temp #(.PERIOD(100)) u (.clk(clk), .rst(rst), .temp(t));
    initial begin
        #50 rst = 0;
        for (c = -40; c <= 125; c = c + 1) begin
            u.u_xadc.temp_c = c + 0.5; #3000;
            e = (c < 0) ? t : (t > c) ? t - c : c - t;
            if (^t === 1'bx || e > 1) begin bad = bad + 1; $display("FAIL %0d.5 C shows %0d", c, t); end
            if (e > worst) worst = e;
        end
        if (bad == 0) begin $display("ok   -39.5 .. 125.5 C, worst error %0d", worst); $display("PASS"); end else $display("FAILED with %0d errors", bad);
        $finish;
    end
endmodule
