`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// tb_marker : 找色筆 (marker_detect = 顏色判斷 + bg_mask + blob_tracker)
//   1. 形狀: 好幾塊取最大、U 形與斜條要合成一塊、貼著角落、太大 / 太小 / 太細的不算
//   2. 顏色: 淡色、實機照片裡的深綠色；更暗的筆尖要把門檻調低才抓得到
//   3. 背景裡不動的同色物品約 12 秒後被忽略，移動的筆照樣抓得到；物品拿走後那個位置恢復正常
//   為了縮短時間，畫面只送 256 x 192 點
// ---------------------------------------------------------------------------
module tb_marker;
    localparam integer W = 256, H = 192;
    localparam [15:0] GRAY = 16'h8410, VIVID = 16'h0640, PALE = 16'h6D8D,       // 灰、鮮綠 (0,200,0)、淡綠 (107,178,107)
                      DARK = 16'h19A4, DIM = 16'h1963;                                // 深綠 (24,52,33)、更暗的綠 (24,44,24)
    reg clk = 0; always #5 clk = ~clk;
    reg [7:0] th = 8'd96;
    reg rst = 1, v = 0, fs = 0; reg [10:0] x = 0, y = 0; reg [15:0] p = GRAY;
    wire rv, tgl, sm, si, sv; wire [11:0] cx2, cy2;
    marker_detect dut (.clk(clk), .rst(rst), .pix_valid(v), .pix(p), .x(x), .y(y), .frame_sync(fs), .color(2'd1), .th(th),
        .s1_valid(sv), .s1_pix(), .s1_x(), .s1_y(), .s1_match(sm), .s1_ign(si), .res_valid(rv), .res_cx2(cx2), .res_cy2(cy2), .res_tgl(tgl));

    integer errors = 0, i, j, k, n, ni = 0, mx = 0; reg t0;
    always @(posedge clk) if (sv && si) ni = ni + 1;
    function [15:0] pix(input integer s, input integer a, input integer b);
        begin
            pix = GRAY;
            case (s)
                1: if ((b >= 20 && b < 34 && (a % 40) >= 10 && (a % 40) < 24) || (a >= 150 && a < 180 && b >= 100 && b < 130)) pix = VIVID;       // 6 小 1 大
                2: if (a >= 40 && a < 100 && b >= 40 && b < 90 && (a < 52 || a >= 88 || b >= 78)) pix = VIVID;                                    // U 形
                3: if (b >= 30 && b < 110 && a >= 40 + b && a < 60 + b) pix = VIVID;                                                                // 斜條
                4: if (a >= W - 20 && b >= H - 24) pix = VIVID;                                                                                      // 右下角
                5: if ((a >= 10 && a < 200 && b >= 20 && b < 120) || (a >= 220 && a < 240 && b >= 150 && b < 170)) pix = VIVID;                    // 太寬的不算，選小的
                6: if ((a >= 10 && a < 50 && b >= 10 && b < 185) || (a >= 100 && a < 106 && b >= 20 && b < 100)) pix = VIVID;                      // 太高、太細: 都不算
                8: if (a >= 20 && a < 100 && b >= 20 && b < 100) pix = PALE;                                                                       // 只有淡的
                10: if (a >= 40 && a < 60 && b >= 40 && b < 60) pix = DARK;
                11: if (a >= 40 && a < 60 && b >= 40 && b < 60) pix = DIM;
                9: if (((a - 60) * (a - 60) + (b - 60) * (b - 60) < 900 && !((a * 7 + b * 13) % 11 < 3))) pix = VIVID;                            // 破洞的圓
                20: if ((a >= 30 && a < 80 && b >= 40 && b < 90) || (a >= 120 + mx && a < 144 + mx && b >= 100 && b < 124)) pix = VIVID;          // 不動的大塊 + 會動的筆
                21: if (a >= 120 + mx && a < 144 + mx && b >= 100 && b < 124) pix = VIVID;                                                         // 只剩筆
                22: if (a >= 40 && a < 64 && b >= 50 && b < 74) pix = VIVID;                                                                       // 筆移到剛才被忽略的位置
            endcase
        end
    endfunction
    task frame(input integer s);
        begin
            ni = 0;
            for (j = 0; j < H; j = j + 1) begin
                for (i = 0; i < W; i = i + 1) begin @(negedge clk) v = 1; x = i; y = j; p = pix(s, i, j); end
                @(negedge clk) v = 0; repeat (8) @(negedge clk);
            end
            t0 = tgl; fs = 1; @(negedge clk) fs = 0; repeat (60) @(negedge clk);
            if (tgl === t0) begin errors = errors + 1; $display("FAIL no result"); end
        end
    endtask
    task chk(input [8*44-1:0] name, input integer ok, input integer ex, input integer ey);      // ex, ey = 2 倍中心座標
        if (rv !== ok[0] || (ok && (cx2 !== ex || cy2 !== ey))) begin errors = errors + 1; $display("FAIL %0s: %0d (%0d, %0d), expected %0d (%0d, %0d)", name, rv, cx2, cy2, ok, ex, ey); end
        else $display("ok   %0s: %0d (%0d, %0d)", name, rv, cx2, cy2);
    endtask
    initial begin
        #100 rst = 0; repeat (4) @(negedge clk);
        frame(1); chk("largest of 7 blobs", 1, 150 + 179, 100 + 129);
        frame(2); chk("U shape merged", 1, 40 + 99, 40 + 89);
        frame(3); chk("diagonal bar", 1, 70 + 168, 30 + 109);
        frame(4); chk("bottom right corner", 1, W - 20 + W - 1, H - 24 + H - 1);
        frame(5); chk("too wide, take the small one", 1, 220 + 239, 150 + 169);
        frame(6); chk("too tall / too thin", 0, 0, 0);
        frame(8); chk("pale colour", 1, 20 + 99, 20 + 99);
        frame(9);                                                  // 邊緣也有破洞，中心容許差 3 點
        if (rv && cx2 >= 114 && cx2 <= 126 && cy2 >= 114 && cy2 <= 126) $display("ok   disc with holes: (%0d, %0d)", cx2, cy2);
        else begin errors = errors + 1; $display("FAIL disc with holes: %0d (%0d, %0d)", rv, cx2, cy2); end
        frame(10); chk("dark green", 1, 40 + 59, 40 + 59);
        frame(11); chk("dim green, default threshold", 0, 0, 0);
        th = 8'd64; frame(11); chk("dim green, lower threshold", 1, 40 + 59, 40 + 59); th = 8'd96;
        frame(0); chk("nothing", 0, 0, 0);
        // 不動的大塊一開始會被選到，忽略之後改成跟著筆
        frame(20); chk("static object wins at first", 1, 30 + 79, 40 + 89);
        n = 0; k = 0;
        while (n == 0 && k < 300) begin mx = (k * 9) % 90; frame(20); k = k + 1; if (cx2 !== 30 + 79) n = k; end
        $display("     static object ignored after %0d frames (%0d s at 15 fps), %0d pixels", n, n / 15, ni);
        if (n < 150 || n > 240) begin errors = errors + 1; $display("FAIL ignored after %0d frames", n); end
        for (k = 0; k < 6; k = k + 1) begin mx = k * 17; frame(20); if (!rv || cx2 !== 120 + 143 + 2 * mx) begin errors = errors + 1; $display("FAIL pen at %0d: %0d %0d", mx, rv, cx2); end end
        chk("follows the moving pen", 1, 120 + 143 + 2 * 85, 100 + 123);
        frame(22); chk("pen on the ignored spot", 0, 0, 0);
        for (k = 0; k < 34; k = k + 1) begin mx = k; frame(21); end
        frame(22); chk("object removed, spot works again", 1, 40 + 63, 50 + 73);
        if (errors == 0) $display("PASS"); else $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
