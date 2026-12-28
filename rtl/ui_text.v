`timescale 1ns/1ps
// ---------------------------------------------------------------------------
// ui_text : 組成畫面下方的兩行文字 (各 24 個半形格，第 0 格在最低位)
//   算術:   第 1 行 = 算式，第 2 行 = 答案、錯誤訊息或操作提示
//   塗鴉:   下排放滿按鈕，只剩最右邊一格，所以兩行各 2 個字 (只用第 0..3 格)
//   設定:   第 1 行 = 追蹤的顏色與門檻，第 2 行 = 對焦數值 (越大越清楚) 與晶片溫度
// ---------------------------------------------------------------------------
module ui_text (
    input  wire         clk,
    input  wire         mode, setup, saving, no_sig,
    input  wire         vis, pen, pen_btn, on_key,
    input  wire         fresh,           // 剛下筆，還沒開始移動
    input  wire         armed,           // 0 = 剛提筆，要先移動才能再下筆
    input  wire         stuck,           // 1 = 停在原地太久，提醒要先移開
    input  wire         ink,             // 算術畫布上有還沒辨識的筆跡
    input  wire [1:0]   tcol,            // 追蹤的顏色
    input  wire [11:0]  th_bcd,
    input  wire [15:0]  focus_bcd,
    input  wire [7:0]   temp_bcd,        // 晶片溫度 (攝氏，兩位數)
    input  wire [191:0] expr, ans,       // 算式與答案
    input  wire         empty,           // 還沒有算式
    input  wire         has_ans,
    input  wire [2:0]   msg,             // 算術模式的訊息 (見 calc_ctrl)
    output reg  [383:0] text
);
    `include "glyph_ids.vh"
    localparam [7:0] SP = {BLANK, 1'b0};
    function [15:0] w(input [6:0] g); w = {g, 1'b1, g, 1'b0}; endfunction       // 全形字佔兩格
    function [7:0]  d(input [3:0] v); d = {3'd0, v, 1'b0}; endfunction

    // 大括號裡越右邊的字顯示在越左邊
    reg [191:0] hint, note, l1, l2;
    reg [63:0]  tip;                                                                                           // 塗鴉模式的提示: 4 個全形字
    wire [6:0] tg = (tcol == 2'd0) ? C_RED : (tcol == 2'd1) ? C_GREEN : (tcol == 2'd2) ? C_BLUE : C_YELLOW;
    always @(posedge clk) begin
        if (no_sig)       hint <= {{12{SP}}, w(C_MIAN), w(C_HUA), w(C_JI), w(C_XIANG4), w(C_YOU), w(C_MEI)};   // 沒有相機畫面
        else if (!vis)    hint <= {{14{SP}}, w(C_BI), w(C_SE), w(C_DAO), w(C_BU), w(C_ZHAO)};                  // 找不到色筆
        else if (on_key)  hint <= {{14{SP}}, w(C_QU), w(C_XUAN), w(C_XIA), w(C_YI), w(C_TING)};                // 停一下選取
        else if (ink && !pen) hint <= {{14{SP}}, w(C_SHI2), w(C_BIAN), w(C_XIA), w(C_YI), w(C_DENG)}; // 等一下辨識
        else if (pen_btn) hint <= {{12{SP}}, w(C_BI), w(C_XIA), w(C_NIU), w(C_AN), w(C_ZHU), w(C_AN)};         // 按住按鈕下筆
        else if (fresh)   hint <= {{14{SP}}, w(C_XIE), w(C_HUI), w(C_JIU), w(C_DONG2), w(C_YI2)}; // 移動就會寫
        else if (pen)     hint <= {{14{SP}}, w(C_BI), w(C_TI), w(C_XIA), w(C_YI), w(C_TING)};                  // 停一下提筆
        else if (stuck)   hint <= {{10{SP}}, w(C_XIA), w(C_YI), w(C_TING), w(C_ZAI), w(C_KAI), w(C_YI2), w(C_XIAN)}; // 先移開再停一下
        else if (armed)   hint <= {{14{SP}}, w(C_BI), w(C_XIA), w(C_XIA), w(C_YI), w(C_TING)};                 // 停一下下筆
        else              hint <= {{10{SP}}, w(C_XIA), w(C_YI), w(C_TING), w(C_DIAN), w(C_QI3), w(C_DAO), w(C_YI2)}; // 移到起點停一下

        if (saving)       tip <= {{2{SP}}, w(C_MID), w(C_SONG), w(C_CHUAN)};                                    // 傳送 / 中
        else if (no_sig)  tip <= {w(C_JI), w(C_XIANG4), w(C_YOU), w(C_MEI)};                                   // 沒有 / 相機
        else if (!vis)    tip <= {w(C_BI), w(C_DAO), w(C_BU), w(C_ZHAO)};                                      // 找不 / 到筆
        else if (on_key)  tip <= {w(C_QU), w(C_XUAN), w(C_ZHU), w(C_TING)};                                    // 停住 / 選取
        else if (pen_btn) tip <= {w(C_BI), w(C_XIA), w(C_NIU), w(C_AN)};                                       // 按鈕 / 下筆
        else if (fresh)   tip <= {w(C_HUA), w(C_JIU), w(C_DONG2), w(C_YI2)};                                   // 移動 / 就畫
        else if (pen)     tip <= {w(C_BI), w(C_TI), w(C_ZHU), w(C_TING)};                                      // 停住 / 提筆
        else if (stuck)   tip <= {w(C_TING), w(C_ZAI), w(C_KAI), w(C_YI2)};                                    // 移開 / 再停
        else if (armed)   tip <= {w(C_BI), w(C_XIA), w(C_ZHU), w(C_TING)};                                     // 停住 / 下筆
        else              tip <= {w(C_DIAN), w(C_QI3), w(C_DAO), w(C_YI2)};                                    // 移到 / 起點

        case (msg)
            3'd1:    note <= {{11{SP}}, w(C_XIE), w(C_CHONG), w(C_QING2), SP, w(C_DONG), w(C_BU), w(C_KANX)};  // 看不懂 請重寫
            3'd2:    note <= {{15{SP}}, w(C_SHU4), w(C_WEI), d(4'd8), w(C_DUO), w(C_ZUI)};                     // 最多8位數
            3'd3:    note <= {{13{SP}}, w(C_WEI), d(4'd2), w(C_DUO), w(C_ZUI), w(C_SHU4), w(C_XIAO)};          // 小數最多2位
            3'd4:    note <= {{15{SP}}, d(4'd0), w(C_YI3), w(C_CHU), w(C_NENG), w(C_BU)};                      // 不能除以0
            default: note <= {{16{SP}}, w(C_DA4), w(C_TAI), w(C_AN2), w(C_DA)};                                // 答案太大
        endcase

        l1 <= (!mode) ? {{20{SP}}, tip[31:0]} : !empty ? expr :
              {{16{SP}}, w(C_SHI), w(C_MO), w(C_SHU), w(C_SUAN)};                                              // 算術模式
        l2 <= !mode       ? {{20{SP}}, tip[63:32]} :
              saving      ? {{18{SP}}, w(C_MID), w(C_SONG), w(C_CHUAN)} :                                      // 傳送中
              msg != 3'd0 ? note :
              has_ans     ? ans : hint;
        if (setup) begin
            l1 <= {{10{SP}}, d(th_bcd[3:0]), d(th_bcd[7:4]), d(th_bcd[11:8]), w(C_KAN), w(C_MEN), SP,
                   w(tg), w(C_ZONG), w(C_ZHUI)};                                                               // 追蹤綠 門檻096
            l2 <= {{7{SP}}, w(C_DU), d(temp_bcd[3:0]), d(temp_bcd[7:4]), w(C_DU), w(C_WEN), SP,
                   d(focus_bcd[3:0]), d(focus_bcd[7:4]), d(focus_bcd[11:8]), d(focus_bcd[15:12]), w(C_JIAO), w(C_DUI)};   // 對焦1234 溫度42度
        end
        text <= {l2, l1};
    end
endmodule
