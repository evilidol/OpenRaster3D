# ZC706 ADV7511 720p60 Bring-up Register Sequence

## 1. Prerequisites (Before Writing ADV7511)
1. **Release PCA9548 Reset (`PS MIO46`)**:
   - On ZC706, U65 (`PCA9548`, 7-bit addr `0x74`) `RESET_B` is driven by PS `MIO46`.
   - Drive `MIO46` high via PS7 init / XSDB (handled automatically in `bringup_hdmi.tcl`) before accessing I²C.
2. **Select HDMI I²C Channel on PCA9548 (`0x74`)**:
   - Write `0x02` (Channel 1 = HDMI ADV7511) to I²C slave `0x74`.

## 2. Minimal ADV7511 (`0x39`) 24-bit RGB 4:4:4 720p60 Register Table

Write the following `(reg, val)` pairs to 7-bit I²C address `0x39` (verified per ADI ADV7511 Programming Guide for 24-bit RGB Input ID 0, Separate Syncs):

| Reg | Value | Meaning |
| :--- | :---: | :--- |
| `0x41` | `0x10` | Power up ADV7511 |
| `0x98` | `0x03` | ADI mandatory fixed register |
| `0x9A` | `0xE0` | ADI mandatory fixed register |
| `0x9C` | `0x30` | ADI mandatory fixed register |
| `0x9D` | `0x61` | ADI mandatory fixed register |
| `0xA2` | `0xA4` | ADI mandatory fixed register |
| `0xA3` | `0xA4` | ADI mandatory fixed register |
| `0xE0` | `0xD0` | ADI mandatory fixed register |
| `0xF9` | `0x00` | ADI mandatory fixed register |
| `0x15` | `0x00` | Input ID = `0` (24-bit RGB 4:4:4, separate syncs) |
| `0x16` | `0x30` | Output format 4:4:4, 8-bit color depth, Style 1 |
| `0x17` | `0x02` | Aspect ratio 16:9, DE generator disabled (use external DE) |
| `0x18` | `0x46` | CSC disabled (RGB in -> RGB out) |
| `0xAF` | `0x06` | HDMI mode enabled (use `0x04` for DVI mode if debugging monitor) |
| `0x4C` | `0x04` | 8-bit deep color disabled / standard 24-bit |

## 3. Pin Constraints Note
- All 28 HDMI pins (`hdmi_clk`, `hdmi_hsync`, `hdmi_vsync`, `hdmi_de`, `hdmi_d[23:0]`) are located on HR Banks 11/12/13 (`VADJ = 2.5V`, `IOSTANDARD LVCMOS25`) and verified against UG954 v1.8 Table 1-23 in `zc706_hdmi_colorbar.xdc`.
