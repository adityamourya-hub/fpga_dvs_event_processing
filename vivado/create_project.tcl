# create_project.tcl - same sources as build.tcl, but as a Vivado GUI project
# (for schematic viewing, the Timing/Utilization panes and the hardware manager).
#   vivado -mode gui -source vivado/create_project.tcl
set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize "$script_dir/.."]

create_project dvs_filter $root/vivado_project -part xc7a35tcpg236-1 -force
add_files [glob $root/rtl/*.v]
add_files -fileset constrs_1 $root/constraints/basys3.xdc
add_files -fileset sim_1 [glob $root/tb/*.v]
set_property include_dirs [list $root/tb] [get_filesets sim_1]
set_property top top [current_fileset]
set_property top tb_top [get_filesets sim_1]
update_compile_order -fileset sources_1
puts "INFO: project created in $root/vivado_project. Run Synthesis -> Implementation -> Generate Bitstream."
