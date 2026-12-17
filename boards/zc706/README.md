# Xilinx ZC706 Bring-up Guide (XC7Z045 — PL DDR3 + ADV7511 HDMI)

Verified against AMD UG954 v1.8, ADI ADV7511 Programming Guide, and live Xilinx ZC706 hardware bring-up.

## 1. Verified ZC706 Hardware Specs

- **Device**: `XC7Z045-2FFG900C` (Vivado board part `xilinx.com:zc706:part0`), no FMC daughter cards required.
- **PL Dedicated DDR3**:
  - **Micron MT8JTF12864HZ-1G6** (1 GB 64-bit DDR3-1600, HP banks 33/34/35).
  - Configured via `boards/zc706/hdmi_ddr_scanout/mig_ddr3.prj` (512-bit AXI4 @ 200 MHz `ui_clk`, `RD_PRI_REG` arbitration).
  - **Critical XDC Note**: Include `set_property DCI_CASCADE {34} [get_iobanks 33]` so Bank 34 (DQ32–39) uses Bank 33's DCI reference resistor properly.
- **Clocks & I²C**:
  - `SYSCLK 200 MHz`: `H9 / G9` (Bank 34, `DIFF_SSTL15`).
  - `PL/PS I²C`: Common bus via `PCA9548 @ 0x74`; **Channel 1 (`0x02`)** connects to **ADV7511 @ `0x39`**.
  - **Critical Bring-up Note**: `PCA9548` `RESET_B` is wired to **PS MIO46**. The provided XSDB bring-up scripts initialize PS7, drive `MIO46` high, set Cadence I²C0 timeout `0xE000401C = 0xFF`, and configure ADV7511 over I²C0.
- **HDMI Transmitter (ADV7511)**:
  - HR Banks 11/12/13 (`VADJ = 2.5V`, `LVCMOS25`), **24-bit RGB 4:4:4** (`D[35:28]=R[7:0]`, `D[23:16]=G[7:0]`, `D[11:4]=B[7:0]`).
  - Scanout expands `RGB565` -> `RGB888` via top-bit replication into LSBs.

## 2. Live Bring-up Commands (XSDB)

Set `PS7_INIT_TCL` to your ZC706 `ps7_init.tcl` (exported from Vivado/Vitis ZC706 board preset):

```bash
export PS7_INIT_TCL=/path/to/zc706/ps7_init.tcl
xsdb boards/zc706/hdmi_colorbar/bringup_hdmi.tcl        # Step 2.1: 720p60 8-color bars
xsdb boards/zc706/hdmi_ddr_scanout/bringup_hdmi_ddr.tcl # Step 2.2/2.3: MIG PL-DDR3 double-buffer swap
xsdb boards/zc706/gpu_hdmi_720p/bringup_gpu_720p.tcl    # Step 2.4/3.1: Live 720p60 Gouraud 3D GPU
```
