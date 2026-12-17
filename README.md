# OpenRaster3D

[![OpenRaster3D CI](https://github.com/evilidol/OpenRaster3D/actions/workflows/ci.yml/badge.svg)](https://github.com/evilidol/OpenRaster3D/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

**Status**: `v0.2` — Phase 1 (Differential Verification Lab), Phase 2 (Xilinx ZC706 MIG PL-DDR3 + 720p60 HDMI), and Phase 3.1 (Zero-Overhead Hardware Gouraud Shading) **all live-verified on real silicon**.

An open-source, readable, fixed-point 3D rasterizing GPU in SystemVerilog—built as an **explainable pixel-level hardware/software verification lab** with zero-hardware simulation and a real-time **Xilinx ZC706 (`1280×720@60Hz`)** HDMI deployment.

## Real-Silicon ZC706 720p60 HDMI Demos

Live monitor captures from **Xilinx ZC706 (XC7Z045)** running our SystemVerilog RTL (`gpu_top` @ 92.8 MHz + MIG PL-DDR3 1 GB @ 200 MHz + ADV7511 HDMI @ 74.250 MHz, `0` scanout FIFO underruns):

- [Live ZC706 720p60 Demo Video 1 (`docs/assets/zc706_720p60_demo1.mp4`)](docs/assets/zc706_720p60_demo1.mp4)
- [Live ZC706 720p60 Demo Video 2 (`docs/assets/zc706_720p60_demo2.mp4`)](docs/assets/zc706_720p60_demo2.mp4)

## Bit-Exact Verification Showcase (Golden == RTL)

| Shared-Edge + Piercing Z | Top-Left Coverage (`cov==1`) | Fault-Injected (`--bug-no-topleft`, red = `cov>=2`) | Gouraud 3D Cube (`overdraw=0`) |
| :---: | :---: | :---: | :---: |
| ![Split Color](docs/assets/split_ok_color.png) | ![Split Coverage OK](docs/assets/split_ok_cov.png) | ![Split Coverage Bug](docs/assets/split_bug_cov.png) | ![Gouraud 3D Cube](docs/assets/cube_color.png) |

Pick any pixel `(x, y)` to inspect the exact triangle ID, 35-bit edge equations (`E0/E1/E2`), Top-Left tie-breaking, depth test (`old_z -> new_z`), shaded `RGB565`, and RTL cycle:

```text
[RTL TRACE] cyc=17003 tri=0 area2=589824 E=(288768,0,301056) tl=3'b110 cov=1 Z=(65535->20000) zpass=1 rgb=0xe186
[RTL TRACE] cyc=30187 tri=1 area2=589824 E=(288768,301056,0) tl=3'b010 cov=0 Z=(20000->65535) zpass=0 rgb=0xe186
[RTL TRACE] cyc=50443 tri=2 area2=251904 E=(86272,101120,64512) tl=3'b010 cov=1 Z=(20000->16849) zpass=1 rgb=0x36eb
```

## Verified Hardware Results (Vivado 2026.1, `xc7z045ffg900-2`)

| Build Target | Scope | Timing / Footprint | Status |
| :--- | :--- | :--- | :---: |
| `synth_core` (OOC, 720p) | Board-agnostic `gpu_top` core | `1,589 LUT` (0.73%), `1,874 FF` (0.43%), `21 DSP` (2.33%), `0 BRAM`, **~121.6 MHz** | **0 Warnings** |
| `bit_hdmi` (Step 2.1) | ADV7511 720p60 8-color bar | Post-Route **WNS `+6.055 ns`**, WHS `+0.057 ns`, 0 DRC Errors | **Live Verified** |
| `bit_hdmi_ddr` (Step 2.2/2.3) | MIG PL-DDR3 1 GB + VSYNC double-buffer scanout | Post-Route **WNS `+0.096 ns`**, WHS `+0.056 ns`, 0 DRC Errors | **Live Verified** |
| `bit_gpu_720p` (Step 2.4 + 3.1) | Full 720p60 Gouraud 3D GPU + MIG PL-DDR3 + HDMI | Post-Route **WNS `+0.129 ns`**, WHS `+0.047 ns`, `PLL=0x12`, `VIC=0x10` | **Live Verified** |

## System Overview

```mermaid
flowchart LR
    subgraph HOST["Host / ZC706 Command Source"]
        ROM["32-Frame 720p ROM (Verified) / PS AXI-Lite FIFO (Step 3.2)"]
        CMD["32-bit Binary Command Stream (CLEAR / DRAW_TRI / SWAP)"]
    end

    subgraph PL_GPU["OpenRaster3D Core (Standard SystemVerilog, 92.8 MHz)"]
        PARSER["cmd_parser"]
        SETUP["edge_setup (35-bit 2A / Top-Left)"]
        WALKER["pixel_walker (Zero-Mul Incremental)"]
        ZUNIT["zbuffer_unit (Parallel Z16 + R5/G6/B5 Gouraud Dividers)"]
    end

    subgraph MEM_DISP["Memory & Display Backends"]
        SIM["Phase 1: xsim / Verilator Raw Diff + Pixel Trace"]
        ZC706["Phase 2-3: ZC706 MIG PL-DDR3 (200 MHz) + ADV7511 720p60 HDMI"]
    end

    ROM --> CMD
    CMD --> PARSER
    PARSER --> SETUP
    SETUP --> WALKER
    WALKER --> ZUNIT
    ZUNIT <--> SIM
    ZUNIT <--> ZC706
```

## Quick Start

**Prerequisites**:
- **Boardless Golden Model**: `g++` (C++17) and `make` only.
- **RTL Differential Simulation**: `verilator` (used in CI) or Xilinx Vivado (`xsim`).
- **Real-Silicon Deployment**: Vivado + Xilinx ZC706 (`XC7Z045`) + HDMI monitor.

```bash
git clone https://github.com/evilidol/OpenRaster3D.git
cd OpenRaster3D

# Local lightweight verification (only requires g++ and make)
make test_golden     # 7 hand-calculated tests (shared-edge, Z16, Gouraud, fault injection)
make demo_split      # Red/blue diagonal split + pixel trace at (32, 32)
make cube_demo       # Generate Gouraud 3D cube binary command stream & Golden buffers

# Full RTL vs Golden differential tests & ZC706 bitstreams (build server / CI)
make test_xsim       # Vivado xsim (split, cube, +BACKPRESSURE=1)
make test_xsim_fault # Confirm RTL fault injection is caught
make test_rtl        # Verilator differential suite (GitHub Actions CI)
make bit_gpu_720p    # Build full ZC706 720p60 Gouraud 3D GPU bitstream
```

## Repository Layout

```text
OpenRaster3D/
├── rtl/                 # 100% board-agnostic SystemVerilog GPU core (zero vendor primitives)
│   ├── frontend/        # cmd_parser.sv (32-bit binary command stream decoder)
│   ├── rasterizer/      # edge_setup.sv (35-bit 2A / Top-Left), pixel_walker.sv (zero-mul stepper)
│   ├── pixel/           # zbuffer_unit.sv (16-cycle parallel Z16 + RGB565 Gouraud dividers)
│   └── gpu_top.sv       # Top-level core integration
├── sw/                  # C++17 bit-exact Golden Rasterizer, unit tests, and 3D cube demos
├── sim/                 # Differential testbenches (Verilator for CI & Vivado xsim)
├── boards/zc706/        # Xilinx ZC706 MIG PL-DDR3 + ADV7511 720p60 HDMI bring-up & bitstreams
├── docs/                # Bilingual architecture specs, roadmap, and verified visual/video assets
└── .github/workflows/   # Automated GitHub Actions CI (Golden + Verilator RTL diff + fault injection)
```

## Documentation

- [中文工程文档总索引 (`docs/README.md`)](docs/README.md)
- [00. 工程目标与总体设计](docs/00_工程目标与总体设计.md)
- [01. 核心模块详细设计](docs/01_核心模块详细设计.md)
- [02. 分阶段实现步骤与验收标准（含后续开发方向）](docs/02_分阶段实现步骤与验收标准.md)
- [Architecture Spec (EN)](docs/architecture.md) | [Roadmap (EN)](docs/roadmap_mvp.md)
- [Xilinx ZC706 Bring-up Guide](boards/zc706/README.md)

## License

[Apache-2.0](LICENSE)
