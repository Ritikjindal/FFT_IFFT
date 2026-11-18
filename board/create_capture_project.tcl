# vivado -mode batch -source board/create_capture_project.tcl -tclargs NEW_DIR asap|naive
if {$argc != 2} {error "Expected a new project directory and asap or naive"}
lassign $argv project_dir mode
if {$mode ni {asap naive}} {error "Select asap or naive"}
if {[file exists $project_dir]} {error "Choose a new directory: $project_dir"}
set here [file dirname [file normalize [info script]]]
set repo [file dirname $here]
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
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 1 CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ 25] [get_bd_cells ps7]

create_bd_cell -type module -reference zedboard_capture_top frame
set_property CONFIG.USE_ASAP [expr {$mode eq "asap"}] [get_bd_cells frame]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:* gpio
set_property -dict [list CONFIG.C_IS_DUAL 1 CONFIG.C_GPIO_WIDTH 7 CONFIG.C_ALL_OUTPUTS 1 \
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
set_property STEPS.SYNTH_DESIGN.TCL.PRE [file join $here stage_capture_roms.tcl] [get_runs synth_1]
update_compile_order -fileset sources_1
