# Creates a Vivado project in build/.
# Usage (from the repo root): vivado -mode batch -source scripts/create_project.tcl

set root [file normalize [file join [file dirname [info script]] ..]]

create_project rmii_eth_mac [file join $root build] -part xc7a100tcsg324-1

add_files [glob [file join $root rtl *.v]]
add_files -fileset constrs_1 [file join $root constraints nexys4ddr.xdc]
add_files -fileset sim_1 [glob [file join $root tb *.sv]]

set_property top eth_mac_top [get_filesets sources_1]
set_property top tb_rmii_tx [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
