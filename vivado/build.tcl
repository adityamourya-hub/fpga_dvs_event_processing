# build.tcl - non-project (scripted) Vivado flow: RTL -> bitstream + reports.
#   vivado -mode batch -source vivado/build.tcl          (from the project folder)
# Outputs land in ./build: post-synth/post-route checkpoints, timing + utilization reports,
# and dvs_filter.bit. Scripted builds are reproducible and run the same on CI as on a laptop.

set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize "$script_dir/.."]
set part       xc7a35tcpg236-1
set top        top
set out        "$root/build"
file mkdir $out

read_verilog [glob $root/rtl/*.v]
read_xdc     $root/constraints/basys3.xdc

# ---- synthesis
synth_design -top $top -part $part -flatten_hierarchy rebuilt
write_checkpoint -force $out/post_synth.dcp
report_utilization -file $out/post_synth_utilization.rpt
report_timing_summary -file $out/post_synth_timing.rpt

# ---- implementation
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/post_route.dcp

# ---- sign-off reports: read these before trusting the bitstream
report_timing_summary -max_paths 10 -report_unconstrained -file $out/post_route_timing.rpt
report_utilization -hierarchical -file $out/post_route_utilization.rpt
report_clock_interaction -file $out/clock_interaction.rpt
report_cdc -file $out/cdc.rpt
report_drc -file $out/drc.rpt
report_power -file $out/power.rpt

# Fail the build if timing is not met (WNS < 0): never ship a bitstream with violations.
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "INFO: worst negative slack (setup) = $wns ns"
if {$wns < 0} {
    puts "ERROR: timing not met (WNS = $wns ns). See $out/post_route_timing.rpt"
    exit 1
}

write_bitstream -force $out/dvs_filter.bit
puts "INFO: bitstream written to $out/dvs_filter.bit"
