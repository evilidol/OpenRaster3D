# OpenRaster3D - Vivado Batch Build for ZC706 MIG PL-DDR3 + ADV7511 720p60 Scanout
# Usage: make bit_hdmi_ddr

set part "xc7z045ffg900-2"
set out_dir "build/zc706_hdmi_ddr"
set ip_dir  "$out_dir/ip"
file mkdir $out_dir
file mkdir $ip_dir

set_param general.maxThreads 8
create_project -in_memory -part $part

# 1. Generate proven ZC706 MIG DDR3 IP (512-bit AXI4 @ 200 MHz)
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

# 2. Read RTL & XDC
read_verilog -sv {
    boards/zc706/hdmi_ddr_scanout/ddr_pattern_writer.sv
    boards/zc706/hdmi_ddr_scanout/ddr_hdmi_scanout.sv
    boards/zc706/hdmi_ddr_scanout/zc706_hdmi_ddr_top.sv
}
read_xdc boards/zc706/hdmi_ddr_scanout/zc706_hdmi_ddr.xdc

# 3. Synthesize, Place, Route
synth_design -top zc706_hdmi_ddr_top -part $part
opt_design
place_design
route_design

report_utilization -file "$out_dir/util.rpt"
report_timing_summary -file "$out_dir/timing.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "==== ZC706 MIG+HDMI Scanout Post-Route WNS = ${wns} ns, WHS = ${whs} ns ===="
if {$wns < 0.0 || $whs < 0.0} {
    puts "ERROR: Timing failed!"
    exit 1
}

write_bitstream -force "$out_dir/zc706_hdmi_ddr.bit"
puts "==== Bitstream written: $out_dir/zc706_hdmi_ddr.bit ===="
