# OpenRaster3D - ZC706 MIG PL-DDR3 + ADV7511 720p60 Constraints
# Combines proven DCI_CASCADE (ddr3.xdc) + UG954 Table 1-23 HDMI pins

# DCI cascade: Bank 34 slave to Bank 33 (prevents byte-lane 4 DQ32-39 termination error!)
set_property DCI_CASCADE {34} [get_iobanks 33]

# 200 MHz System Clock (Bank 34 HP, 1.5V)
set_property -dict {PACKAGE_PIN H9 IOSTANDARD DIFF_SSTL15} [get_ports sysclk_p]
set_property -dict {PACKAGE_PIN G9 IOSTANDARD DIFF_SSTL15} [get_ports sysclk_n]
create_clock -period 5.000 -name sysclk [get_ports sysclk_p]

# PL CPU Reset Pushbutton SW13 (Bank 35 HP, 1.5V)
set_property -dict {PACKAGE_PIN A8 IOSTANDARD LVCMOS15} [get_ports cpu_reset]
set_false_path -from [get_ports cpu_reset]

# Status LEDs (Bank 11 = 2.5V, Bank 33/35 = 1.5V)
set_property -dict {PACKAGE_PIN Y21 IOSTANDARD LVCMOS25} [get_ports {led[3]}]
set_property -dict {PACKAGE_PIN G2  IOSTANDARD LVCMOS15} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN W21 IOSTANDARD LVCMOS25} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN A17 IOSTANDARD LVCMOS15} [get_ports {led[0]}]

# ADV7511 HDMI Video Output (HR Banks 11/12/13, VADJ = 2.5V)
set_property -dict {PACKAGE_PIN P28 IOSTANDARD LVCMOS25} [get_ports hdmi_clk]
set_property -dict {PACKAGE_PIN V24 IOSTANDARD LVCMOS25} [get_ports hdmi_de]
set_property -dict {PACKAGE_PIN R22 IOSTANDARD LVCMOS25} [get_ports hdmi_hsync]
set_property -dict {PACKAGE_PIN U21 IOSTANDARD LVCMOS25} [get_ports hdmi_vsync]

set_property -dict {PACKAGE_PIN U24  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[0]}]
set_property -dict {PACKAGE_PIN T22  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[1]}]
set_property -dict {PACKAGE_PIN R23  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[2]}]
set_property -dict {PACKAGE_PIN AA25 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[3]}]
set_property -dict {PACKAGE_PIN AE28 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[4]}]
set_property -dict {PACKAGE_PIN T23  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[5]}]
set_property -dict {PACKAGE_PIN AB25 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[6]}]
set_property -dict {PACKAGE_PIN T27  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[7]}]

set_property -dict {PACKAGE_PIN AD26 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[8]}]
set_property -dict {PACKAGE_PIN AB26 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[9]}]
set_property -dict {PACKAGE_PIN AA28 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[10]}]
set_property -dict {PACKAGE_PIN AC26 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[11]}]
set_property -dict {PACKAGE_PIN AE30 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[12]}]
set_property -dict {PACKAGE_PIN Y25  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[13]}]
set_property -dict {PACKAGE_PIN AA29 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[14]}]
set_property -dict {PACKAGE_PIN AD30 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[15]}]

set_property -dict {PACKAGE_PIN Y28  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[16]}]
set_property -dict {PACKAGE_PIN AF28 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[17]}]
set_property -dict {PACKAGE_PIN V22  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[18]}]
set_property -dict {PACKAGE_PIN AA27 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[19]}]
set_property -dict {PACKAGE_PIN U22  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[20]}]
set_property -dict {PACKAGE_PIN N28  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[21]}]
set_property -dict {PACKAGE_PIN V21  IOSTANDARD LVCMOS25} [get_ports {hdmi_d[22]}]
set_property -dict {PACKAGE_PIN AC22 IOSTANDARD LVCMOS25} [get_ports {hdmi_d[23]}]

set_property IOB TRUE  [get_ports {hdmi_de hdmi_hsync hdmi_vsync hdmi_d[*]}]
set_property SLEW FAST [get_ports {hdmi_clk hdmi_de hdmi_hsync hdmi_vsync hdmi_d[*]}]

# Asynchronous clock groups between MIG ui_clk (200 MHz) and HDMI pix_clk (74.25 MHz)
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks -of_objects [get_pins u_mig/u_mig_ddr3_mig/u_ddr3_infrastructure/gen_mmcm.mmcm_i/CLKFBOUT]] \
    -group [get_clocks -of_objects [get_pins u_mmcm_pix/CLKOUT0]]
