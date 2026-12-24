## ===========================================================================
## Arty A7-100T (xc7a100tcsg324-1) + OV5640 Pmod 相機
## ===========================================================================

## ---- 板上資源 (依 Digilent Arty A7 Master XDC) ------------------------------
set_property -dict { PACKAGE_PIN E3  IOSTANDARD LVCMOS33 } [get_ports clk100]
create_clock -name sys_clk -period 10.000 [get_ports clk100]

set_property -dict { PACKAGE_PIN C2  IOSTANDARD LVCMOS33 } [get_ports ck_rst_n]

set_property -dict { PACKAGE_PIN D9  IOSTANDARD LVCMOS33 } [get_ports {btn[0]}]
set_property -dict { PACKAGE_PIN C9  IOSTANDARD LVCMOS33 } [get_ports {btn[1]}]
set_property -dict { PACKAGE_PIN B9  IOSTANDARD LVCMOS33 } [get_ports {btn[2]}]
set_property -dict { PACKAGE_PIN B8  IOSTANDARD LVCMOS33 } [get_ports {btn[3]}]

set_property -dict { PACKAGE_PIN A8  IOSTANDARD LVCMOS33 } [get_ports {sw[0]}]
set_property -dict { PACKAGE_PIN C11 IOSTANDARD LVCMOS33 } [get_ports {sw[1]}]
set_property -dict { PACKAGE_PIN C10 IOSTANDARD LVCMOS33 } [get_ports {sw[2]}]
set_property -dict { PACKAGE_PIN A10 IOSTANDARD LVCMOS33 } [get_ports {sw[3]}]

set_property -dict { PACKAGE_PIN H5  IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN J5  IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN T9  IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN T10 IOSTANDARD LVCMOS33 } [get_ports {led[3]}]

set_property -dict { PACKAGE_PIN G6  IOSTANDARD LVCMOS33 } [get_ports led0_r]
set_property -dict { PACKAGE_PIN F6  IOSTANDARD LVCMOS33 } [get_ports led0_g]
set_property -dict { PACKAGE_PIN E1  IOSTANDARD LVCMOS33 } [get_ports led0_b]
set_property -dict { PACKAGE_PIN G3  IOSTANDARD LVCMOS33 } [get_ports led1_r]
set_property -dict { PACKAGE_PIN J4  IOSTANDARD LVCMOS33 } [get_ports led1_g]
set_property -dict { PACKAGE_PIN G4  IOSTANDARD LVCMOS33 } [get_ports led1_b]
set_property -dict { PACKAGE_PIN J3  IOSTANDARD LVCMOS33 } [get_ports led2_r]
set_property -dict { PACKAGE_PIN J2  IOSTANDARD LVCMOS33 } [get_ports led2_g]
set_property -dict { PACKAGE_PIN H4  IOSTANDARD LVCMOS33 } [get_ports led2_b]
set_property -dict { PACKAGE_PIN K1  IOSTANDARD LVCMOS33 } [get_ports led3_r]
set_property -dict { PACKAGE_PIN H6  IOSTANDARD LVCMOS33 } [get_ports led3_g]
set_property -dict { PACKAGE_PIN K2  IOSTANDARD LVCMOS33 } [get_ports led3_b]

## USB-UART (FT2232): FPGA 送出，只有存圖功能會用到
set_property -dict { PACKAGE_PIN D10 IOSTANDARD LVCMOS33 } [get_ports uart_txd]

## ---- 相機 PMOD-CAMERA v1.0 (MUSE LAB) 插在 JC + JD -------------------------
## 相機板絲印 (每支腳兩排文字):
##   JC: NC/NC  PK/XK  HR/US  SCL/SDA  GND  3V3      (PK=PCLK XK=XCLK HR=HREF US=VSYNC)
##   JD: D7/D6  D5/D4  D3/D2  D1/D0    GND  3V3
## 哪一排是 Pmod 1-4 腳無法從外觀確定，所以由 FPGA 開機時自動判斷 (rtl/top.v 的 map_sel)，
## 這裡只把 JC/JD 的實體腳位接出來。
##
## Arty Pmod 腳位表 (Pmod 腳號 -> FPGA 腳)
##   JA: 1 G13  2 B11  3 A11  4 D12  7 D13  8 B18  9 A18  10 K16
##   JB: 1 E15  2 E16  3 D15  4 C15  7 J17  8 J18  9 K15  10 J15   (PMOD-HDMI)
##   JC: 1 U12  2 V12  3 V10  4 V11  7 U14  8 V14  9 T13  10 U13
##   JD: 1 D4   2 D3   3 F4   4 F3   7 E2   8 D2   9 H2   10 G2

# jc[0..3] = JC1..JC4, jc[4..7] = JC7..JC10
set_property -dict { PACKAGE_PIN U12 IOSTANDARD LVCMOS33 PULLDOWN TRUE } [get_ports {jc[0]}]
set_property -dict { PACKAGE_PIN V12 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 8 } [get_ports {jc[1]}]
set_property -dict { PACKAGE_PIN V10 IOSTANDARD LVCMOS33 } [get_ports {jc[2]}]
set_property -dict { PACKAGE_PIN V11 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports {jc[3]}]
set_property -dict { PACKAGE_PIN U14 IOSTANDARD LVCMOS33 PULLDOWN TRUE } [get_ports {jc[4]}]
set_property -dict { PACKAGE_PIN V14 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 8 } [get_ports {jc[5]}]
set_property -dict { PACKAGE_PIN T13 IOSTANDARD LVCMOS33 } [get_ports {jc[6]}]
set_property -dict { PACKAGE_PIN U13 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports {jc[7]}]

# jd[0..3] = JD1..JD4, jd[4..7] = JD7..JD10 (JD 每支腳有 200 歐姆串聯電阻)
set_property -dict { PACKAGE_PIN D4 IOSTANDARD LVCMOS33 } [get_ports {jd[0]}]
set_property -dict { PACKAGE_PIN D3 IOSTANDARD LVCMOS33 } [get_ports {jd[1]}]
set_property -dict { PACKAGE_PIN F4 IOSTANDARD LVCMOS33 } [get_ports {jd[2]}]
set_property -dict { PACKAGE_PIN F3 IOSTANDARD LVCMOS33 } [get_ports {jd[3]}]
set_property -dict { PACKAGE_PIN E2 IOSTANDARD LVCMOS33 } [get_ports {jd[4]}]
set_property -dict { PACKAGE_PIN D2 IOSTANDARD LVCMOS33 } [get_ports {jd[5]}]
set_property -dict { PACKAGE_PIN H2 IOSTANDARD LVCMOS33 } [get_ports {jd[6]}]
set_property -dict { PACKAGE_PIN G2 IOSTANDARD LVCMOS33 } [get_ports {jd[7]}]

## ---- PMOD-HDMI v1.1 (MUSE LAB) 插在 JB ------------------------------------
## 此板差動對是 JB1/JB7、JB2/JB8、JB3/JB9、JB4/JB10 (上下同一行)，不是 FPGA 的差動對，
## 所以用單端 LVCMOS33 互補輸出 (rtl/hdmi_phy.v)。實測: JB1-4 = D2+ D1+ D0+ CLK+，JB7-10 = 負端 (top 的 HDMI_SWAP = 1)
set_property -dict { PACKAGE_PIN E15 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[0]}]
set_property -dict { PACKAGE_PIN E16 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[1]}]
set_property -dict { PACKAGE_PIN D15 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[2]}]
set_property -dict { PACKAGE_PIN C15 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[3]}]
set_property -dict { PACKAGE_PIN J17 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[4]}]
set_property -dict { PACKAGE_PIN J18 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[5]}]
set_property -dict { PACKAGE_PIN K15 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[6]}]
set_property -dict { PACKAGE_PIN J15 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 16 } [get_ports {jb[7]}]

## PCLK 可能在 JC2 (map 1 時為 JC8)，兩者都不是時脈專用腳，經 LUT 選擇後進 BUFG
set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets -of_objects [get_pins u_pclk_bufg/I]]

## PCLK 上限抓 50 MHz (實際約 28 MHz)；兩個候選腳同一時間只會用一個
create_clock -name cam_pclk_a -period 20.000 [get_ports {jc[1]}]
create_clock -name cam_pclk_b -period 20.000 [get_ports {jc[5]}]
set_clock_groups -logically_exclusive -group [get_clocks cam_pclk_a] -group [get_clocks cam_pclk_b]

## 各時脈域之間都已用 toggle 同步器 / 準靜態訊號處理
set_clock_groups -asynchronous \
    -group [get_clocks {sys_clk}] \
    -group [get_clocks -of_objects [get_pins {u_clk/u_mmcm/CLKOUT0 u_clk/u_mmcm/CLKOUT1}]] \
    -group [get_clocks -of_objects [get_pins {u_clk/u_pll/CLKOUT0 u_clk/u_pll/CLKOUT1}]] \
    -group [get_clocks {cam_pclk_a cam_pclk_b}]

## 相機資料 / HREF / VSYNC: 假設相機在 PCLK 下降緣換資料、上升緣取樣，換資料後 -2 ~ +6 ns 內穩定
## (含排線與 JD 的 200 歐姆電阻)。這是估計值，若換了相機模組或改了 PCLK 極性 (0x4740) 要重新確認
set cam_in [get_ports {jc[2] jc[6] jd[*]}]
set_input_delay -clock cam_pclk_a -clock_fall -max  6.0 -add_delay $cam_in
set_input_delay -clock cam_pclk_a -clock_fall -min -2.0 -add_delay $cam_in
set_input_delay -clock cam_pclk_b -clock_fall -max  6.0 -add_delay $cam_in
set_input_delay -clock cam_pclk_b -clock_fall -min -2.0 -add_delay $cam_in

## 慢速 / 非同步 I/O
set_false_path -from [get_ports {btn[*] sw[*] ck_rst_n}]
set_false_path -to   [get_ports {led[*] led0_* led1_* led2_* led3_* uart_txd jc[*] jb[*]}]
set_false_path -from [get_ports {jc[3] jc[7]}]

## 組態
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property BITSTREAM.CONFIG.CONFIGRATE 33 [current_design]
set_property CONFIG_MODE SPIx4 [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
