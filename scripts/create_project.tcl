# ---------------------------------------------------------------------------
# 建立 Vivado GUI 專案 (之後可在 GUI 裡按 Generate Bitstream)
#   在 Vivado Tcl Console:  source <路徑>/scripts/create_project.tcl
#   模擬需要先產生測試資料，請用 python tools/run_tests.py，不要在 GUI 裡跑
# ---------------------------------------------------------------------------
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7a100tcsg324-1

create_project air_draw_calc [file join $root vivado] -part $part -force

add_files -norecurse [glob [file join $root rtl *.v]]
add_files -norecurse [glob [file join $root rtl *.vh]]
add_files -norecurse [glob [file join $root rtl *.mem]]
set_property file_type {Verilog Header} [get_files *.vh]
add_files -fileset constrs_1 -norecurse [list [file join $root constraints arty_a7_100t.xdc]]

set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
set_property top top [get_filesets sources_1]
update_compile_order -fileset sources_1

puts "專案已建立: [file join $root vivado air_draw_calc.xpr]"
