# OpenRaster3D - Vivado Batch Build for ZC706 ADV7511 720p60 Color-Bar Bitstream
# Usage: make bit_hdmi

set part "xc7z045ffg900-2"
set out_dir "build/zc706_hdmi"
file mkdir $out_dir

set_param general.maxThreads 8

read_verilog -sv {
    boards/zc706/hdmi_colorbar/video_timing_720p.sv
    boards/zc706/hdmi_colorbar/zc706_hdmi_colorbar_top.sv
}
read_xdc boards/zc706/hdmi_colorbar/zc706_hdmi_colorbar.xdc

synth_design -top zc706_hdmi_colorbar_top -part $part
opt_design
place_design
route_design

report_utilization -file "$out_dir/util.rpt"
report_timing_summary -file "$out_dir/timing.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "==== ZC706 HDMI Color-Bar Post-Route WNS = ${wns} ns ===="
if {$wns < 0.0} {
    puts "ERROR: Timing failed (WNS < 0)!"
    exit 1
}

write_bitstream -force "$out_dir/zc706_hdmi_colorbar.bit"
puts "==== Bitstream written: $out_dir/zc706_hdmi_colorbar.bit ===="
