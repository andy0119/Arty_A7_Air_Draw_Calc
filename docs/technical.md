# 技術說明

操作方式請看[使用手冊](../README.md)。這份文件說明電路怎麼運作、怎麼測試，以及怎麼修改。

- [運作原理](#運作原理)
- [辨識準確率](#辨識準確率)
- [資源用量](#資源用量)
- [模擬測試](#模擬測試)
- [目前狀態](#目前狀態)
- [自己修改](#自己修改)
- [檔案](#檔案)
- [資料來源](#資料來源)

## 運作原理

```mermaid
flowchart LR
  subgraph S1 [1. 找筆尖]
    direction TB
    CAP[cam_capture<br>擷取 640x480] --> DET[marker_detect<br>判斷顏色] --> BG[bg_mask<br>忽略不動的背景] --> TRK[blob_tracker<br>找出筆尖]
  end
  subgraph S2 [2. 畫圖與計算]
    direction TB
    UI[ui_ctrl<br>游標、下筆、選取] --> PEN[pen_draw、ink_mem<br>筆刷與畫布] --> REC[digit_recog<br>神經網路辨識] --> CALC[calc_ctrl、calc_core<br>計算機]
  end
  subgraph S3 [3. 顯示]
    direction TB
    FB[cam_fb<br>影格緩衝] --> SCR[screen<br>合成畫面] --> PHY[hdmi_phy<br>HDMI 輸出]
  end
  CAM[OV5640 相機] --> S1 --> S2 --> S3 --> MON[螢幕]
```

- **找筆尖**：每個像素用色相和飽和度判斷，不看亮度，所以燈光變化的影響比較小。符合的像素一邊輸入一邊連成色塊，不必先存整張圖；太大的（衣服、牆壁）和不會動的（背景物品）都會排除。
- **游標**：移動慢時多平滑一點，消除手抖；移動快時直接跟上，轉角才不會被磨圓。
- **數字辨識**：把筆跡縮放成 20x20，再送進小型卷積神經網路（兩層 5x5 卷積、兩層全連接，約 3.3 萬個 8 bit 權重）。8 個乘法器同時運算，一個數字約 1 毫秒。
- **多餘的線**：不小心下筆再移到起筆點，會多出一條直線，看起來和「1」或「5」的橫線一樣，不能直接刪掉。電路會先做記號，再把「有這條線」和「沒有這條線」各辨識一次，採用比較有把握的結果。
- **塗鴉畫布**：320x240，每點 3 bit（空白加 7 種顏色）。正在畫的一筆先放在另一層，所以可以復原。存圖時從序列埠送出 `55 AA "IMC"` 和 38400 bytes，每點 4 bit，921600 baud 約 0.4 秒。
- **計算**：全部用整數運算，單位是 0.01，不會有二進位小數的誤差。

## 辨識準確率

用沒有參與訓練的資料測試，計算方式和 FPGA 完全相同。

| 測試資料 | 答對 | 認錯 |
|---|---|---|
| 14 人用筆寫的數字，3498 個字 | 96.2% | 1.3% |
| 另外 20 人用筆寫的數字，400 個字各測 5 次 | 96.1% | 0.9% |
| 用手在空中寫的數字，2000 個字 | 99.8% | 0.1% |
| MNIST 圖片，10000 張 | 98.2% | 0.4% |
| 在空中完整寫一次（下筆、寫字、提筆、等待），一般手抖，2000 個字 | 96.3% | 1.1% |
| 同上，手抖得厲害 | 92.3% | 2.6% |
| 照[使用手冊的寫法](../README.md#8-算術模式)在空中完整寫一次，一般手抖，2000 個字 | 99.8% | 0.1% |
| 同上，手抖得厲害 | 98.3% | 0.3% |

剩下的會顯示「看不懂 請重寫」。這些都是模擬的結果，不是實機測試：

- 除了 MNIST 和最後兩項，用的都是真人書寫的軌跡，再加上模擬的手抖和相機取樣。
- 最後兩項的筆跡是由手冊圖上的字形隨機改變大小、角度、傾斜和寬窄產生的。
- 「在空中完整寫一次」的前兩項，用的是表格最前面兩組人寫的字。可以執行 `python tools/ui_model.py 2000` 重新統計，最後兩項是 `python tools/ui_model.py --manual 2000`。
- 空中手寫的測試資料和訓練資料來自同一份資料集，可能有同一個人寫的字。另外用大小相近的網路試過，完全不用這份資料訓練時，答對約 99%。

## 資源用量

| 資源 | 使用 | 全部 | 比例 |
|---|---|---|---|
| LUT | 10,103 | 63,400 | 16% |
| 暫存器 | 6,579 | 126,800 | 5% |
| Block RAM | 103.5 | 135 | 77% |
| DSP 乘法器 | 16 | 240 | 7% |

- 系統時脈 100 MHz（每個週期 10 ns），最慢的路徑還有 1.3 ns 餘裕（以最高溫、最低電壓估算）。
- Vivado 估計功耗約 0.48 W，晶片溫度約 27 °C（室溫 25 °C），不用散熱片。
- Block RAM 用得最多，主要是存一張 640x480 的彩色畫面。

## 模擬測試

不接板子就能測試，需要 Vivado 和 Python（numpy）。

```powershell
python tools/run_tests.py
```

加上名稱可以只跑一部分，例如 `python tools/run_tests.py ui_calc`；`-l` 列出全部測試。

| 測試 | 內容 |
|---|---|
| `top` | 整條路徑：模擬相機腳位的訊號，解碼 HDMI 腳位的輸出，檢查時序、畫質和游標 |
| `cam_*` | 把相機模型接上整顆設計：上電、重新初始化、斷電、沒有回應、開機後才插上，都要能恢復正常 |
| `temp` | 晶片溫度的換算 |
| `marker` | 找筆尖：形狀、大小、忽略不動的背景 |
| `recog*` | 筆刷和數字辨識，和 Python 模型逐位元比對 |
| `calc` | 計算機的按鍵操作與四則運算 |
| `ui_*` | 模擬一支會手抖的筆，在空中完成整個操作，再檢查畫布、算式和答案 |

另外可以執行 `python tools/gate_test.py`，把合成後的邏輯閘電路拿來模擬：在空中寫「7」並辨識，再和原始碼的 HDMI 畫面逐像素比對。這項測試比較久，約半小時。

## 目前狀態

- [x] 模擬測試全部通過
- [x] 編譯完成，時序通過
- [x] 前一版：合成後的邏輯閘電路和原始碼的模擬結果相同（HDMI 畫面逐像素比對）
- [x] 前一版（3 種顏色）在板子上執行，序列埠收得到辨識結果
- [ ] 這一版（7 種顏色）的實際上板測試

相機設定、HDMI 輸出和共用的腳位，都沿用之前在同一套硬體上實際用過的專題，沒有改動。不過模擬沒辦法完全代表實機，上板時請特別確認：

- 實際燈光下筆尖抓不抓得穩（不穩時用設定模式調整）
- 不同的人寫的數字認不認得出來
- 存圖時序列埠的連線

## 自己修改

| 想做的事 | 做法 |
|---|---|
| 重新編譯 | `vivado -mode batch -source scripts/build.tcl` |
| 建立 Vivado 專案 | 在 Vivado 的 Tcl Console 執行 `source <路徑>/scripts/create_project.tcl` |
| 改開機時追蹤的顏色和門檻 | 修改 `rtl/top.v` 的 `COLOR_INIT`、`TH_INIT`，再重新編譯 |
| 調整下筆、提筆的規則 | 先在 `tools/ui_model.py` 試效果，再改 `rtl/ui_ctrl.v` |
| 下載訓練資料（約 45 MB，只要一次） | `python tools/datasets.py` |
| 重新訓練數字辨識（約 30 分鐘） | `python tools/train_digits.py` |
| 收集自己的字來訓練 | `python tools/receive.py COM4 --label 7`，在算術模式一直寫 7，再重新訓練 |
| 重新產生字型 | `powershell -ExecutionPolicy Bypass -File tools/gen_glyphs.ps1` |
| 重新產生手冊的圖 | 依序執行 `tools/gen_pictures.py`、`tools/gen_demo.py`、`tools/gen_manual.py` |

重新訓練之後要再編譯一次才會生效。專案要放在短一點的路徑，太長時 Vivado 會編譯失敗。

## 檔案

| 資料夾 | 內容 |
|---|---|
| `rtl/` | 電路 |
| `constraints/` | 腳位與時序限制 |
| `sim/` | 測試程式 |
| `tools/` | 訓練、測試、存圖、產生圖片用的 Python 程式 |
| `scripts/` | 編譯與燒錄 |
| `bitstream/` | 編譯好的檔案，可以直接燒錄 |
| `docs/` | 這份文件和圖片 |

## 資料來源

訓練和測試數字辨識用的公開資料，由 `tools/datasets.py` 下載，沒有放進這個專案：

- [MNIST](https://yann.lecun.com/exdb/mnist/)：Yann LeCun、Corinna Cortes、Christopher J.C. Burges，下載自 PyTorch 使用的鏡像
- [Pen-Based Recognition of Handwritten Digits](https://archive.ics.uci.edu/dataset/81/pen+based+recognition+of+handwritten+digits)：E. Alpaydin、F. Alimoglu，UCI Machine Learning Repository，CC BY 4.0
- [UJI Pen Characters (Version 2)](https://archive.ics.uci.edu/dataset/182/uji+pen+characters+version+2)：D. Llorens 等，UCI Machine Learning Repository，CC BY 4.0
- [In-Air Hand-Drawn Number and Shape Dataset](https://doi.org/10.15131/shef.data.7381472.v2)：B. Alwaely、C. Abhayaratne，The University of Sheffield，CC BY 4.0
