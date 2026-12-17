# OpenRaster3D - Vivado Batch Build for ZC706 Step 2.4 Full 720p60 Real-Time 3D GPU
# Usage: make bit_gpu_720p

set part "xc7z045ffg900-2"
set out_dir "build/zc706_gpu_720p"
set ip_dir  "$out_dir/ip"
file mkdir $out_dir
file mkdir $ip_dir

set_param general.maxThreads 8
create_project -in_memory -part $part

# 1. Reuse cached MIG DDR3 IP if already synthesized (saves ~4 min on rebuilds)
set mig_xci "$ip_dir/mig_ddr3/mig_ddr3.xci"
if {[file exists $mig_xci]} {
    puts "==== Reusing cached MIG IP: $mig_xci ===="
    read_ip $mig_xci
} else {
    create_ip -name mig_7series -vendor xilinx.com -library ip -module_name mig_ddr3 -dir $ip_dir
    file copy -force boards/zc706/hdmi_ddr_scanout/mig_ddr3.prj [file join [get_property IP_DIR [get_ips mig_ddr3]] mig_ddr3.prj]
    set_property -dict [list \
        CONFIG.XML_INPUT_FILE {mig_ddr3.prj} \
        CONFIG.RESET_BOARD_INTERFACE {Custom} \
        CONFIG.MIG_DONT_TOUCH_PARAM {Custom} \
        CONFIG.BOARD_MIG_PARAM {Custom} \
    ] [get_ips mig_ddr3]
    generate_target all [get_ips mig_ddr3]
    synth_ip [get_ips mig_ddr3]
}

# 2. Read board-agnostic OpenRaster3D core RTL + ZC706 integration + ROM file
add_files -norecurse boards/zc706/gpu_hdmi_720p/cube_720p_rom.mem
read_verilog -sv {
    rtl/frontend/cmd_parser.sv
    rtl/rasterizer/edge_setup.sv
    rtl/rasterizer/pixel_walker.sv
    rtl/pixel/zbuffer_unit.sv
    rtl/gpu_top.sv
    boards/zc706/hdmi_ddr_scanout/ddr_hdmi_scanout.sv
    boards/zc706/gpu_hdmi_720p/gpu_ddr_bridge.sv
    boards/zc706/gpu_hdmi_720p/gpu_demo_feeder.sv
    boards/zc706/gpu_hdmi_720p/zc706_gpu_720p_top.sv
}
read_xdc boards/zc706/gpu_hdmi_720p/zc706_gpu_720p.xdc

# 3. Synthesize, Place, Route
synth_design -top zc706_gpu_720p_top -part $part
opt_design
place_design
route_design

report_utilization -file "$out_dir/util.rpt"
report_timing_summary -file "$out_dir/timing.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "==== ZC706 Full 720p60 GPU Post-Route WNS = ${wns} ns, WHS = ${whs} ns ===="
if {$wns < 0.0 || $whs < 0.0} {
    puts "ERROR: Timing failed!"
    exit 1
}

write_bitstream -force "$out_dir/zc706_gpu_720p.bit"
puts "==== Bitstream written: $out_dir/zc706_gpu_720p.bit ===="
