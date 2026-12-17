# =============================================================================
# OpenRaster3D - ZC706 Step 2.2/2.3 MIG PL-DDR3 720p60 Scanout Bring-up (XSDB)
# Usage:
#   PS7_INIT_TCL=/path/to/zc706/ps7_init.tcl xsdb boards/zc706/hdmi_ddr_scanout/bringup_hdmi_ddr.tcl
# =============================================================================

set BIT_FILE "build/zc706_hdmi_ddr/zc706_hdmi_ddr.bit"
if {![info exists ::env(PS7_INIT_TCL)] || ![file exists $::env(PS7_INIT_TCL)]} {
    error "Please set environment variable PS7_INIT_TCL to your ZC706 ps7_init.tcl path."
}
set PS7_INIT [file normalize $::env(PS7_INIT_TCL)]

set I2C_CR    0xE0004000
set I2C_ADDR  0xE0004008
set I2C_DATA  0xE000400C
set I2C_ISR   0xE0004010
set I2C_TSIZE 0xE0004014
set I2C_TO    0xE000401C

proc i2c_wait_done {} {
    global I2C_ISR
    for {set i 0} {$i < 200} {incr i} {
        set isr [mrd -value $I2C_ISR]
        if {$isr & 0x04} { mwr $I2C_ISR 0x2FF; error [format "I2C NACK (ISR=0x%08x)" $isr] }
        if {$isr & 0x01} { mwr $I2C_ISR 0x2FF; return }
        after 1
    }
    error [format "I2C TIMEOUT (ISR=0x%08x)" [mrd -value $I2C_ISR]]
}

proc i2c_write_bytes {addr bytes} {
    global I2C_CR I2C_ADDR I2C_DATA I2C_ISR
    mwr $I2C_ISR 0x2FF
    mwr $I2C_CR  0x0000CD4E
    mwr $I2C_CR  0x0000CD0E
    foreach b $bytes { mwr $I2C_DATA $b }
    mwr $I2C_ADDR $addr
    i2c_wait_done
}

proc i2c_read_reg {addr reg} {
    global I2C_CR I2C_ADDR I2C_DATA I2C_ISR I2C_TSIZE
    mwr $I2C_ISR 0x2FF
    mwr $I2C_CR  0x0000CD5E
    mwr $I2C_CR  0x0000CD1E
    mwr $I2C_DATA $reg
    mwr $I2C_ADDR $addr
    i2c_wait_done
    mwr $I2C_ISR 0x2FF
    mwr $I2C_CR  0x0000CD5F
    mwr $I2C_CR  0x0000CD1F
    mwr $I2C_TSIZE 1
    mwr $I2C_ADDR  $addr
    after 2
    mwr $I2C_CR  0x0000CD0F
    i2c_wait_done
    return [expr {[mrd -force -value $I2C_DATA] & 0xFF}]
}

puts "==== 1. Programming $BIT_FILE ===="
connect
fpga -file $BIT_FILE

puts "==== 2. Initializing PS7 & MIO46 (PCA9548 reset release) ===="
targets -set -filter {name =~ "ARM*#0"}
rst -processor
source $PS7_INIT
ps7_init
ps7_post_config

set m [expr {1 << 14}]
mwr 0xE000A244 [expr {[mrd -value 0xE000A244] | $m}]
mwr 0xE000A248 [expr {[mrd -value 0xE000A248] | $m}]
mwr 0xE000A044 [expr {[mrd -value 0xE000A044] | $m}]
after 10
mwr $I2C_TO 0xFF

puts "==== 3. Configuring ADV7511 (0x74 CH1 -> 0x39) for 24-bit RGB 720p60 ===="
i2c_write_bytes 0x74 {0x02}
after 5

foreach pair {
    {0xD6 0xC0} {0x41 0x10} {0x98 0x03} {0x9A 0xE0}
    {0x9C 0x30} {0x9D 0x61} {0xA2 0xA4} {0xA3 0xA4}
    {0xE0 0xD0} {0xF9 0x00} {0x15 0x00} {0x16 0x30}
    {0x17 0x02} {0x18 0x46} {0x3C 0x04} {0x4C 0x04} {0xAF 0x06}
} {
    i2c_write_bytes 0x39 [list [lindex $pair 0] [lindex $pair 1]]
}
after 100

puts [format "ADV7511: Rev=0x%02x Status(0x42)=0x%02x PLL(0x9E)=0x%02x VIC(0x3E)=0x%02x" \
    [i2c_read_reg 0x39 0x00] [i2c_read_reg 0x39 0x42] [i2c_read_reg 0x39 0x9E] [i2c_read_reg 0x39 0x3E]]
disconnect
puts "==== Check HDMI monitor (alternating Frame0/Frame1 every ~2.1s) and LEDs (LED3=calib, LED2=underrun=OFF, LED1=init_done, LED0=hb) ===="
