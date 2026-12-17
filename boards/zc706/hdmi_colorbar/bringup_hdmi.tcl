# =============================================================================
# OpenRaster3D - ZC706 ADV7511 720p60 Color-Bar Live Bring-up (XSDB)
# Usage:
#   PS7_INIT_TCL=/path/to/zc706/ps7_init.tcl xsdb boards/zc706/hdmi_colorbar/bringup_hdmi.tcl
# =============================================================================

set BIT_FILE "build/zc706_hdmi/zc706_hdmi_colorbar.bit"
if {![info exists ::env(PS7_INIT_TCL)] || ![file exists $::env(PS7_INIT_TCL)]} {
    error "Please set environment variable PS7_INIT_TCL to your ZC706 ps7_init.tcl path."
}
set PS7_INIT [file normalize $::env(PS7_INIT_TCL)]

# Zynq PS7 Cadence I2C0 base address (MIO50=SCL, MIO51=SDA)
set I2C_CR    0xE0004000
set I2C_SR    0xE0004004
set I2C_ADDR  0xE0004008
set I2C_DATA  0xE000400C
set I2C_ISR   0xE0004010
set I2C_TSIZE 0xE0004014
set I2C_TO    0xE000401C

# DIV_A=3, DIV_B=13 (~100 kHz from 111 MHz I2C ref), ACKEN|NEA|MS
set CR_WR     0x0000CD0E
set CR_WR_CLR 0x0000CD4E
set CR_RD     0x0000CD0F
set CR_RD_CLR 0x0000CD4F

proc i2c_wait_done {} {
    global I2C_ISR
    for {set i 0} {$i < 200} {incr i} {
        set isr [mrd -value $I2C_ISR]
        if {$isr & 0x04} {
            mwr $I2C_ISR 0x2FF
            error [format "I2C NACK (ISR=0x%08x)" $isr]
        }
        if {$isr & 0x01} {
            mwr $I2C_ISR 0x2FF
            return
        }
        after 1
    }
    error [format "I2C TIMEOUT (ISR=0x%08x)" [mrd -value $I2C_ISR]]
}

proc i2c_write_bytes {addr bytes} {
    global I2C_CR I2C_ADDR I2C_DATA I2C_ISR CR_WR CR_WR_CLR
    mwr $I2C_ISR 0x2FF
    mwr $I2C_CR  $CR_WR_CLR
    mwr $I2C_CR  $CR_WR
    foreach b $bytes {
        mwr $I2C_DATA $b
    }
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
    mwr $I2C_CR  0x0000CD5F
    mwr $I2C_CR  0x0000CD1F
    mwr $I2C_TSIZE 1
    mwr $I2C_ADDR  $addr
    mwr $I2C_CR  0x0000CD0F
    i2c_wait_done
    return [expr {[mrd -force -value $I2C_DATA] & 0xFF}]
}

puts "==== 1. Connecting to JTAG & programming $BIT_FILE ===="
connect
fpga -file $BIT_FILE
puts "Bitstream programmed successfully."

puts "==== 2. Initializing PS7 & releasing PCA9548 reset (MIO46 = 1) ===="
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
puts [format "MIO46 HIGH (DATA_1 = 0x%08x)" [mrd -value 0xE000A044]]

# Extend Cadence I2C0 timeout so 100 kHz transfers never hit TO
mwr $I2C_TO 0xFF

puts "==== 3. Selecting PCA9548 (0x74) Channel 1 (HDMI ADV7511) ===="
i2c_write_bytes 0x74 {0x02}
after 5

set chip_rev [i2c_read_reg 0x39 0x00]
set hpd_reg  [i2c_read_reg 0x39 0x42]
puts [format "ADV7511 detected! Chip Rev (0x00) = 0x%02x, Status (0x42) = 0x%02x (HPD=%d, MonSense=%d)" \
    $chip_rev $hpd_reg [expr {($hpd_reg >> 6) & 1}] [expr {($hpd_reg >> 5) & 1}]]

puts "==== 4. Configuring ADV7511 for 24-bit RGB 4:4:4 720p60 ===="
set adv_regs {
    {0xD6 0xC0}
    {0x41 0x10}
    {0x98 0x03}
    {0x9A 0xE0}
    {0x9C 0x30}
    {0x9D 0x61}
    {0xA2 0xA4}
    {0xA3 0xA4}
    {0xE0 0xD0}
    {0xF9 0x00}
    {0x15 0x00}
    {0x16 0x30}
    {0x17 0x02}
    {0x18 0x46}
    {0x3C 0x04}
    {0x4C 0x04}
    {0xAF 0x06}
}

foreach pair $adv_regs {
    set r [lindex $pair 0]
    set v [lindex $pair 1]
    i2c_write_bytes 0x39 [list $r $v]
}
after 100

set r16     [i2c_read_reg 0x39 0x16]
set raf     [i2c_read_reg 0x39 0xAF]
set pll_reg [i2c_read_reg 0x39 0x9E]
set st_reg  [i2c_read_reg 0x39 0x42]
set vic_reg [i2c_read_reg 0x39 0x3E]
puts [format "ADV7511 Verify: 0x16=0x%02x (exp 0x30), 0xAF=0x%02x (exp 0x06)" $r16 $raf]
puts [format "ADV7511 Live:   PLL_Lock(0x9E)=0x%02x (Locked=%d), Status(0x42)=0x%02x (HPD=%d, MonSense=%d), DetectedVIC(0x3E)=0x%02x" \
    $pll_reg [expr {($pll_reg >> 4) & 1}] $st_reg [expr {($st_reg >> 6) & 1}] [expr {($st_reg >> 5) & 1}] $vic_reg]

disconnect
puts "==== DONE! Check HDMI monitor for 720p60 8-color bars! ===="
