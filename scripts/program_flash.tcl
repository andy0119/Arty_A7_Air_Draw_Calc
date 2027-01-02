# ---------------------------------------------------------------------------
# 把 bitstream 寫進板上的 QSPI Flash，之後上電會自動載入，不用每次燒錄
#   在 Vivado 選 Tools -> Run Tcl Script...，再選這個檔案，看到 FLASH_OK 就是成功
# 注意: 會覆蓋 Flash 原本的內容。JP1 (MODE) 要插著才會從 Flash 開機
# Arty A7 各版本用的 Flash 不同，請看板上 Flash 晶片的字樣:
#   S25FL128S -> s25fl128sxxxxxx0-spi-x1_x2_x4 (預設)
#   MT25QL128 -> mt25ql128-spi-x1_x2_x4
# 要換型號時，先在 Tcl Console 輸入 set argv mt25ql128-spi-x1_x2_x4，再選一次這個檔案
# ---------------------------------------------------------------------------
set root [file normalize [file join [file dirname [info script]] ..]]
set name air_draw_calc
set part s25fl128sxxxxxx0-spi-x1_x2_x4
if {[info exists argv] && [llength $argv] > 0} { set part [lindex $argv 0] }
if {[llength [get_cfgmem_parts -quiet $part]] == 0} { error "BAD_PART: unknown flash part '$part'" }

set bit [file join $root build $name.bit]
if {![file exists $bit]} { set bit [file join $root bitstream $name.bit] }
file mkdir [file join $root build]
set mcs [file join $root build $name.mcs]
puts "BITSTREAM: $bit"
cd [file dirname $bit]                    ;# write_cfgmem 不接受含空格的路徑，所以先切過去，只給檔名
write_cfgmem -force -format mcs -interface spix4 -size 16 -loadbit "up 0x0 [file tail $bit]" -file $mcs

open_hw_manager
disconnect_hw_server -quiet               ;# 在同一個 Vivado 視窗重跑時，先放掉上一次的連線
connect_hw_server -allow_non_jtag
set targets [get_hw_targets -quiet]       ;# 沒接板子時它自己會先報錯，加 -quiet 才會印出下一行的說明
if {[llength $targets] == 0} { error "NO_BOARD: no JTAG target found (check USB cable / power)" }
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices xc7a100t*] 0]
if {$dev eq ""} { error "NO_DEVICE: devices = [get_hw_devices]" }
current_hw_device $dev

set mem [create_hw_cfgmem -hw_device $dev [lindex [get_cfgmem_parts $part] 0]]
set_property PROGRAM.FILES [list $mcs] $mem
set_property PROGRAM.ADDRESS_RANGE {use_file} $mem
set_property PROGRAM.UNUSED_PIN_TERMINATION {pull-none} $mem
foreach {k v} {BLANK_CHECK 0 ERASE 1 CFG_PROGRAM 1 VERIFY 1} { set_property PROGRAM.$k $v $mem }
create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
program_hw_devices $dev
refresh_hw_device $dev
program_hw_cfgmem -hw_cfgmem $mem
boot_hw_device $dev
puts "FLASH_OK"
close_hw_target
disconnect_hw_server
