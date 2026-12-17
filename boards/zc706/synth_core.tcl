# OpenRaster3D - Vivado Out-Of-Context Synthesis Check for XC7Z045 (ZC706)
# Usage: vivado -mode batch -nojournal -nolog -source boards/zc706/synth_core.tcl

set part "xc7z045ffg900-2"
set out_dir "build/synth_core"
file mkdir $out_dir

read_verilog -sv {
    rtl/frontend/cmd_parser.sv
    rtl/rasterizer/edge_setup.sv
    rtl/rasterizer/pixel_walker.sv
    rtl/pixel/zbuffer_unit.sv
    rtl/gpu_top.sv
}

# Create OOC clock constraint at 150 MHz (6.667 ns)
set xdc_file "$out_dir/ooc_clk.xdc"
set fp [open $xdc_file w]
puts $fp "create_clock -period 6.667 -name clk \[get_ports clk\]"
close $fp
read_xdc -mode out_of_context $xdc_file

synth_design -top gpu_top -part $part -mode out_of_context \
    -generic SCREEN_W=1280 -generic SCREEN_H=720

report_utilization -file "$out_dir/util.rpt"
report_timing_summary -file "$out_dir/timing.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "==== OpenRaster3D OOC Synth (xc7z045, 720p, 150MHz target) WNS = ${wns} ns ===="
