# ---------------------------------------------------------------------------
# 透過 USB-JTAG 把 bitstream 燒進 Arty A7 (揮發性，斷電後消失)
#   vivado -mode batch -source scripts/program.tcl
#   vivado -mode batch -source scripts/program.tcl -tclargs <其他 .bit 檔>
# 預設: 自己編過 (build/ 裡有 .bit) 就用自己編的，否則用專案附的 bitstream/
# ---------------------------------------------------------------------------
set root [file normalize [file join [file dirname [info script]] ..]]
set name air_draw_calc.bit
if {[info exists argv] && [llength $argv] > 0} {
    set bit [file normalize [lindex $argv 0]]
} elseif {[file exists [file join $root build $name]]} {
    set bit [file join $root build $name]
} else {
    set bit [file join $root bitstream $name]
}
if {![file exists $bit]} { error "NO_BIT: 找不到 $bit" }
puts "BITSTREAM: $bit ([clock format [file mtime $bit] -format {%Y-%m-%d %H:%M}])"

open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} { error "NO_BOARD: no JTAG target found (check USB cable / power)" }
puts "Targets: $targets"
open_hw_target [lindex $targets 0]

set dev [lindex [get_hw_devices xc7a100t*] 0]
if {$dev eq ""} { error "NO_DEVICE: devices = [get_hw_devices]" }
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "PROGRAM_OK"
close_hw_target
disconnect_hw_server
