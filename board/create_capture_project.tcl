# Vivado -tclargs NEW_DIR asap|naive|il_asap|il_naive ?N? ?CLOCK_MHZ?
if {$argc < 2 || $argc > 4} {error "Usage: NEW_DIR asap|naive|il_asap|il_naive ?N? ?CLOCK_MHZ?"}
lassign $argv project_dir mode capture_n clock_mhz
if {$mode ni {asap naive il_asap il_naive}} {error "Select asap, naive, il_asap or il_naive"}
set interleaved [expr {$mode in {il_asap il_naive}}]
set use_asap [expr {$mode in {asap il_asap}}]
if {$capture_n eq ""} {set capture_n 16}
if {$capture_n ni {16 32 64 128 256 512 1024}} {error "N must be a supported power of two from 16 to 1024"}
if {$clock_mhz eq ""} {set clock_mhz 25}
if {![string is double -strict $clock_mhz] || !($clock_mhz > 0 && $clock_mhz < Inf)} {
    error "CLOCK_MHZ must be a positive frequency"
}
if {[file exists $project_dir]} {error "Choose a new directory: $project_dir"}
set project_dir [file normalize $project_dir]
set here [file dirname [file normalize [info script]]]
set repo [file dirname $here]
# One ack bit, one stream bit, two component bits, and the row address.
set capture_rows [expr {$interleaved ? $capture_n : $capture_n / 2}]
for {set pairs $capture_rows; set gpio_width 4} {$pairs > 1} {set pairs [expr {$pairs / 2}]} {
    incr gpio_width
}
set boards [get_board_parts -quiet digilentinc.com:zedboard:part0:*]
if {![llength $boards]} {error "Install the Digilent ZedBoard board files in Vivado"}
create_project capture $project_dir -part xc7z020clg484-1
set_property board_part [lindex [lsort -dictionary $boards] end] [current_project]
add_files -norecurse [glob -directory [file join $repo rtl] *.v]
update_compile_order -fileset sources_1
create_bd_design capture_system
create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:* ps7
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} [get_bd_cells ps7]
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 1 CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ $clock_mhz] [get_bd_cells ps7]

create_bd_cell -type module -reference zedboard_capture_top frame
set_property -dict [list CONFIG.N $capture_n CONFIG.USE_ASAP $use_asap CONFIG.INTERLEAVED $interleaved] [get_bd_cells frame]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:* gpio
set_property -dict [list CONFIG.C_IS_DUAL 1 CONFIG.C_GPIO_WIDTH $gpio_width CONFIG.C_ALL_OUTPUTS 1 \
    CONFIG.C_GPIO2_WIDTH 32 CONFIG.C_ALL_INPUTS_2 1] [get_bd_cells gpio]
create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:* capture_axi
set_property CONFIG.NUM_SI 1 [get_bd_cells capture_axi]
connect_bd_intf_net [get_bd_intf_pins ps7/M_AXI_GP0] [get_bd_intf_pins capture_axi/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins capture_axi/M00_AXI] [get_bd_intf_pins gpio/S_AXI]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:* reset
set_property CONFIG.C_EXT_RESET_HIGH 0 [get_bd_cells reset]
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:* locked
set_property CONFIG.CONST_VAL 1 [get_bd_cells locked]
connect_bd_net [get_bd_pins locked/dout] [get_bd_pins reset/dcm_locked]
connect_bd_net [get_bd_pins ps7/FCLK_CLK0] [get_bd_pins ps7/M_AXI_GP0_ACLK] \
    [get_bd_pins reset/slowest_sync_clk] [get_bd_pins capture_axi/aclk] [get_bd_pins gpio/s_axi_aclk] [get_bd_pins frame/clk]
connect_bd_net [get_bd_pins ps7/FCLK_RESET0_N] [get_bd_pins reset/ext_reset_in]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins capture_axi/aresetn] [get_bd_pins gpio/s_axi_aresetn]
connect_bd_net [get_bd_pins gpio/gpio_io_o] [get_bd_pins frame/read_control]
connect_bd_net [get_bd_pins gpio/gpio2_io_i] [get_bd_pins frame/read_data]
foreach {port direction} {start_btn I pass_led O fail_led O} {
    connect_bd_net [create_bd_port -dir $direction $port] [get_bd_pins frame/$port]
}
assign_bd_address -offset 0x41200000 -range 64K -target_address_space [get_bd_addr_spaces ps7/Data] [get_bd_addr_segs gpio/S_AXI/Reg]
validate_bd_design
save_bd_design
set bd [get_files capture_system.bd]
set_property synth_checkpoint_mode None $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top capture_system_wrapper [get_filesets sources_1]
add_files -fileset constrs_1 [file join $here capture.xdc]
# Synthesis runs in a separate Tcl process, so write the selected size into its hook.
set stage_hook [file join $project_dir stage_capture_roms_for_project.tcl]
set hook_file [open $stage_hook w]
puts $hook_file [list set capture_n $capture_n]
puts $hook_file [list set capture_mode $mode]
puts $hook_file [list source [file join $here stage_capture_roms.tcl]]
close $hook_file
set_property STEPS.SYNTH_DESIGN.TCL.PRE $stage_hook [get_runs synth_1]
update_compile_order -fileset sources_1
