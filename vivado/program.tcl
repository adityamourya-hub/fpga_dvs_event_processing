# program.tcl - load the bitstream into the Basys 3 over USB-JTAG (volatile: lost on power-off).
#   vivado -mode batch -source vivado/program.tcl
set script_dir [file dirname [file normalize [info script]]]
set bit [file normalize "$script_dir/../build/dvs_filter.bit"]

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "INFO: programmed $dev with $bit"
close_hw_manager
