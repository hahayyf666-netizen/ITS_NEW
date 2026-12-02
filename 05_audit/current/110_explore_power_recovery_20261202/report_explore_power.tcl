set checkpoint [lindex $argv 0]
open_checkpoint $checkpoint
set clk [get_clocks -quiet clk]
if {[llength $clk] != 1 || abs([get_property PERIOD $clk] - 2.000) > 0.000001} {
    error "Expected the archived Explore design's 2.000 ns clock"
}
report_route_status -file route_status.rpt
report_power -file explore_power.rpt
report_timing_summary -delay_type min_max -file timing_summary.rpt
puts "ITS_EXPLORE_POWER_DONE"
