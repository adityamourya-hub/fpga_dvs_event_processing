# build_soc.tcl - RISC-V + SNN SoC for the Basys 3 (scripted flow, same sign-off rule as build.tcl).
#   make create_application app=motion && make build_soc
set root [file normalize "[file dirname [file normalize [info script]]]/.."]
set out  "$root/build/soc"
file mkdir $out

read_verilog [glob $root/rtl/*.v $root/rtl/snn/*.v $root/third_party/serv/*.v]
read_verilog [list $root/rtl/soc/bram_fifo.v $root/rtl/soc/dvs_soc.v $root/rtl/soc/top_soc_basys3.v]
read_xdc $root/constraints/basys3.xdc

synth_design -top top_soc_basys3 -part xc7a35tcpg236-1 -include_dirs $root/work/app \
    -generic "FIRMWARE=$root/work/app/firmware.hex" -generic "WEIGHTS=$root/work/app/weights.hex"
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -max_paths 10 -file $out/timing.rpt
report_utilization -hierarchical -file $out/utilization.rpt
report_power -file $out/power.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "INFO: worst negative slack (setup) = $wns ns"
if {$wns < 0} { puts "ERROR: timing not met"; exit 1 }
write_bitstream -force $out/dvs_snn_soc.bit
