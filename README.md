# Arty A7 空中塗鴉計算機

拿一支有顏色的筆，在相機前面的空中畫圖，或寫數字算算式，畫面直接從 FPGA 的 HDMI 輸出。

整個系統都是 Verilog 寫的硬體電路，沒有處理器、沒有軟體。燒錄之後不需要電腦，所有操作都用筆、板子上的按鍵和開關完成。

![示範：畫愛心，再算 10 ÷ 3](docs/images/demo.gif)

> 這裡的動畫和圖片都是電路模擬輸出的 HDMI 畫面，相機影像是程式畫的，不是實機照片。

| 塗鴉模式 | 算術模式 |
|---|---|
| ![塗鴉模式](docs/images/sim_doodle.png) | ![算術模式](docs/images/sim_calc_write.png) |

## 功能

- **空中畫圖**：3 種顏色、3 種粗細、橡皮擦、復原上一筆、清除
- **空中計算機**：手寫 0 ~ 9，加減乘除，小數最多兩位（10 ÷ 3 = 3.33），答案可以接著算
- **空中選按鈕**：把筆移到按鈕上停一下就會選取
- **640x480 即時畫面**，像照鏡子一樣左右對應
- **存圖**（選用）：接上電腦就能把塗鴉存成 PNG

## 硬體

| 項目 | 接在哪裡 |
|---|---|
| Arty A7-100T | |
| PMOD-CAMERA v1.0（OV5640） | JC + JD |
| PMOD-HDMI v1.0 | JB，再用 HDMI 線接螢幕 |
| micro-USB 線 | 供電與燒錄 |
| 筆 | 筆尖包上**顏色鮮豔、不反光**的東西，約 2 ~ 3 公分，例如綠色膠帶或瓶蓋 |

筆尖預設用綠色，背景裡最少見、最不容易抓錯。也可以改用紅、藍、黃（見下面的「第一次使用」），但不要和衣服同色。

## 燒錄

在專案資料夾打開 PowerShell。Vivado 的位置依安裝的版本調整。

**方法一：直接燒進 FPGA**（斷電後消失，適合先試試看）

```powershell
& "C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat" -mode batch -source scripts/program.tcl
```

**方法二：寫進板子上的 Flash**（之後插電就會自動執行，不用電腦；會蓋掉 Flash 原本的內容）

```powershell
& "C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat" -mode batch -source scripts/program_flash.tcl
```

方法二要確認板子上的 JP1（MODE）跳線有插著。

看到 `PROGRAM_OK` 或 `FLASH_OK` 就是成功。相機正常時，RGB 燈 LD0 會從藍色變成綠色。

## 第一次使用

1. 把 **SW3** 往上撥，進入設定模式。
2. 拿著筆站在相機前面約 **60 ~ 100 公分**。被當成筆尖的地方會變成**洋紅色**。
   - 顏色不對：按 **BTN0** 換追蹤的顏色（紅、綠、藍、黃）。
   - 筆尖沒有變色，或時有時無：按 **BTN1** 降低門檻。
   - 背景也變成洋紅色：按 **BTN2** 提高門檻。背景裡不會動的同色物品，約 12 秒後會自動忽略，變成深灰色。筆尖停在同一處太久也會變灰，動一下就恢復。
3. 畫面不清楚時，轉動鏡頭，讓「對焦」的數字越大越好。旁邊的「溫度」是 FPGA 晶片的溫度，上限是 85 度。
4. 把 **SW3** 撥回來，開始使用。

![設定模式](docs/images/sim_setup.png)

## 操作方式

### 空中下筆

| 動作 | 結果 |
|---|---|
| 筆停住 0.4 秒 | 下筆，游標變成實心 |
| 開始移動 | 畫線 |
| 停住 0.7 秒，或遮住筆尖 | 提筆，游標變回空心 |
| 移到按鈕上停 0.5 秒 | 選取（「模式」和「清除」要 1 秒） |

- 下筆後有 1.5 秒可以準備，不用急著動。
- **畫完要先停一下，等游標變回空心再移開**，不然移開的路徑也會畫進去。
- 提筆後停在原地不會再下筆，要先移開一點。畫面提示「先移開再停一下」就是這個意思。
- 停在畫布上不小心下筆時，直接移到按鈕上，那一筆會自動取消。
- 算術模式還沒寫字就不小心下筆時，往上移到起筆點停 0.4 秒，多出來的那條線會自動消失，接著就能寫。所以「1」要由上往下寫。
- 按 **BTN0** 可以立刻下筆，這樣畫的線都會留著，不會自動取消。
- 覺得空中下筆不順手，可以把 **SW0** 往上撥，改成按住 **BTN0** 才畫。

### 塗鴉模式

上排選顏色、橡皮擦、粗細、清除；下排是模式、存圖、復原。「復原」可以收回最後一筆，橡皮擦也算一筆。

### 算術模式

| 選取符號 | 顯示答案 |
|---|---|
| ![選取符號](docs/images/sim_calc_select.png) | ![顯示答案](docs/images/sim_calc_result.png) |

1. 一次寫一個數字。寫完停住，約 2 秒後會自動辨識，排進算式；電路沒把握時會再多等 1 秒。
2. 要分兩筆寫的數字（例如 4、5），提筆後 1.4 秒內開始移到下一筆的位置就好。
3. 移到上排選符號、小數點或「＝」。
4. 認錯了選「退格」；顯示「看不懂 請重寫」時直接再寫一次。

整數最多 8 位，小數最多 2 位，答案四捨五入到小數點後兩位。

### 按鍵

| 按鍵 | 塗鴉模式 | 算術模式 | 設定模式（SW3 = 1） |
|---|---|---|---|
| BTN0 | 立刻下筆 / 提筆 | 立刻下筆 / 提筆 | 換追蹤的顏色 |
| BTN1 | 換粗細 | 退格 | 門檻降低 |
| BTN2 | 清除 | 清除 | 門檻提高 |
| BTN3 | 換到算術模式 | 換到塗鴉模式 | 重新啟動相機 |

### 開關

| 開關 | 往下（0） | 往上（1） |
|---|---|---|
| SW0 | 停一下就下筆 | 按住 BTN0 才畫 |
| SW1 | 畫面像鏡子 | 不左右翻轉 |
| SW2 | 正常 | 轉 180 度（相機倒著裝時用） |
| SW3 | 一般使用 | 設定模式 |

### 燈號

| 燈 | 意思 |
|---|---|
| LD0（彩色） | 相機：藍 = 啟動中，綠 = 正常，紅 = 有問題 |
| LD1（彩色） | 目前的筆色，白色 = 橡皮擦或算術模式 |
| LD2（彩色） | 不亮 = 找不到筆，藍 = 看到筆，綠 = 正在畫 |
| LD3（彩色） | 紫 = 塗鴉，青 = 算術，黃 = 設定，白 = 傳圖中 |
| LD4 ~ LD7 | 塗鴉：筆色；算術：剛辨識到的數字（二進位）；設定：追蹤的顏色 |

## 遇到問題

| 情況 | 處理方式 |
|---|---|
| 螢幕沒有畫面 | 確認 PMOD-HDMI 插在 JB、螢幕切到正確的輸入來源，再按住板子的 RESET 半秒 |
| 顯示「沒有相機畫面」，LD0 亮紅燈 | 先斷電，把 JC、JD 上的相機重新插好再上電 |
| 顯示「找不到色筆」 | 用設定模式確認筆尖會變成洋紅色；光線太暗時也會抓不到 |
| 游標跳到別的東西上 | 在設定模式提高門檻，或換一種筆尖顏色 |
| 移動方向左右相反 | 切換 SW1 |
| 畫面上下顛倒 | 把 SW2 往上撥 |
| 數字常常認錯 | 寫大一點（約畫面高度的四分之一以上），寫完先停一下再移開 |

## 把塗鴉存到電腦（選用）

1. 電腦安裝 Python，再執行 `pip install pyserial numpy`。
2. 到裝置管理員查看板子的序列埠編號，例如 COM4，然後執行：

   ```powershell
   python tools/receive.py COM4
   ```

3. 在塗鴉模式選「存圖」，圖片會存到 `drawings/` 資料夾。

不想裝 pyserial 時，也可以用 PuTTY 接收：序列埠速度設 921600，Logging 選「All session output」，存圖之後執行 `python tools/receive.py --file putty.log`。

## 運作原理

```mermaid
flowchart LR
  CAM[OV5640 相機] --> CAP[cam_capture<br>擷取 640x480]
  CAP --> DET[marker_detect<br>判斷顏色]
  DET --> BG[bg_mask<br>忽略不動的背景]
  BG --> TRK[blob_tracker<br>找出筆尖]
  TRK --> UI[ui_ctrl<br>游標、下筆、選取]
  UI --> PEN[pen_draw<br>筆刷]
  PEN --> INK[(畫布)]
  INK --> REC[digit_recog<br>神經網路辨識]
  REC --> CALC[calc_ctrl + calc_core<br>計算機]
  CAP --> FB[(cam_fb<br>影格緩衝)]
  FB --> SCR[screen<br>合成畫面]
  INK --> SCR
  CALC --> SCR
  UI --> SCR
  SCR --> PHY[hdmi_phy] --> MON[螢幕]
```

- **找筆尖**：每個像素用色相和飽和度判斷，不看亮度，所以燈光變化的影響比較小。符合的像素一邊輸入一邊連成色塊，不必先存整張圖；太大的（衣服、牆壁）和不會動的（背景物品）都會排除。
- **游標**：移動慢時多平滑一點，消除手抖；移動快時直接跟上，轉角才不會被磨圓。
- **數字辨識**：把筆跡縮放成 20x20，再送進小型卷積神經網路（兩層 5x5 卷積、兩層全連接，約 3.3 萬個 8 bit 權重）。8 個乘法器同時運算，一個數字約 1 毫秒。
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
| 同上，手抖得厲害 | 92.1% | 2.5% |

剩下的會顯示「看不懂 請重寫」。除了 MNIST，用的都是真人書寫的軌跡，再加上模擬的手抖和相機取樣，不是實機測試的結果。最後兩項用的是前兩項的人寫的字，可以執行 `python tools/ui_model.py 2000` 重新統計。空中手寫的測試資料和訓練資料來自同一份資料集，可能有同一個人寫的字；另外用大小相近的網路試過，完全不用這份資料訓練時，答對約 99%。

## 資源用量

| 資源 | 使用 | 全部 | 比例 |
|---|---|---|---|
| LUT | 9,586 | 63,400 | 15% |
| 暫存器 | 6,328 | 126,800 | 5% |
| Block RAM | 97.5 | 135 | 72% |
| DSP 乘法器 | 16 | 240 | 7% |

- 系統時脈 100 MHz（每個週期 10 ns），最慢的路徑還有 1.1 ns 餘裕。
- Vivado 估計功耗約 0.47 W，晶片溫度約 27 °C（室溫 25 °C），不用散熱片。
- Block RAM 用得最多，主要是存一張 640x480 的彩色畫面。

## 模擬測試

不接板子就能測試，需要 Vivado 和 Python（numpy）。

```powershell
python tools/run_tests.py
```

加上名稱可以只跑一部分，例如 `python tools/run_tests.py ui_calc`；`-l` 列出全部測試。

| 測試 | 內容 |
|---|---|
| `top` | 整條路徑：模擬相機腳位的訊號，解碼 HDMI 腳位的輸出，檢查時序、畫質和游標位置 |
| `cam_*` | 把相機模型接上整顆設計：上電、重新初始化、斷電、沒有回應、開機後才插上，都要能恢復正常 |
| `temp` | 晶片溫度的換算 |
| `marker` | 找筆尖：形狀、大小、忽略不動的背景 |
| `recog` | 數字辨識和 Python 模型逐位元比對 |
| `calc` | 計算機的按鍵操作與四則運算 |
| `ui_*` | 模擬一支會手抖的筆，在空中完成整個操作，再檢查畫布、算式和答案 |

## 目前狀態

- [x] 模擬測試全部通過
- [x] 編譯完成，時序通過
- [ ] 實際上板測試

模擬沒辦法完全代表實機，上板時請特別確認：

- 實際燈光下筆尖抓不抓得穩（不穩時用設定模式調整）
- 不同的人寫的數字認不認得出來
- 存圖時序列埠的連線

## 自己修改

| 想做的事 | 指令 |
|---|---|
| 重新編譯 | `vivado -mode batch -source scripts/build.tcl` |
| 建立 Vivado 專案 | 在 Vivado 的 Tcl Console 執行 `source <路徑>/scripts/create_project.tcl` |
| 下載訓練資料（約 45 MB，只要一次） | `python tools/datasets.py` |
| 重新訓練數字辨識（約 30 分鐘） | `python tools/train_digits.py` |
| 調整下筆、提筆的規則 | 先在 `tools/ui_model.py` 試效果，再改 `rtl/ui_ctrl.v` |
| 收集自己的字來訓練 | `python tools/receive.py COM4 --label 7`，在算術模式一直寫 7，再重新訓練 |
| 重新產生字型 | `powershell -ExecutionPolicy Bypass -File tools/gen_glyphs.ps1` |
| 重新產生說明圖片 | `python tools/gen_pictures.py` |

重新訓練之後要再編譯一次才會生效。專案要放在短一點的路徑，太長時 Vivado 會編譯失敗。

## 檔案

| 資料夾 | 內容 |
|---|---|
| `rtl/` | 電路 |
| `constraints/` | 腳位與時序限制 |
| `sim/` | 測試程式 |
| `tools/` | 訓練、測試、存圖用的 Python 程式 |
| `scripts/` | 編譯與燒錄 |
| `bitstream/` | 編譯好的檔案，可以直接燒錄 |

## 資料來源

訓練和測試數字辨識用的公開資料，由 `tools/datasets.py` 下載，沒有放進這個專案：

- [MNIST](https://yann.lecun.com/exdb/mnist/)：Yann LeCun、Corinna Cortes、Christopher J.C. Burges，下載自 PyTorch 使用的鏡像
- [Pen-Based Recognition of Handwritten Digits](https://archive.ics.uci.edu/dataset/81/pen+based+recognition+of+handwritten+digits)：E. Alpaydin、F. Alimoglu，UCI Machine Learning Repository，CC BY 4.0
- [UJI Pen Characters (Version 2)](https://archive.ics.uci.edu/dataset/182/uji+pen+characters+version+2)：D. Llorens 等，UCI Machine Learning Repository，CC BY 4.0
- [In-Air Hand-Drawn Number and Shape Dataset](https://doi.org/10.15131/shef.data.7381472.v2)：B. Alwaely、C. Abhayaratne，The University of Sheffield，CC BY 4.0
