# OpenRaster3D Roadmap (Completed Milestones & Future Directions)

---

## Completed Milestones (`v0.1` – `v0.2`, All Verified)

- [x] **Phase 1 — Boardless Differential Rasterizer Lab**:
  - `Q12.4` overflow-free edge equations, Top-Left fill rule, `Z16` depth semantics, 32-bit binary command protocol.
  - Zero-dependency C++17 Golden Model (`7/7` hand-calculated tests passing) + single-pixel tracer + fault injection (`--bug-no-topleft`).
  - Board-agnostic SystemVerilog RTL (`1,589 LUT / 1,874 FF / 21 DSP / ~121.6 MHz`, `0` warnings) verified with `0` diffs across color, Z16, and coverage buffers under Vivado `xsim` (including random backpressure & fault-injection tests).
- [x] **Phase 2 — Xilinx ZC706 Live 720p60 HDMI Deployment**:
  - Step 2.1: ADV7511 720p60 color-bar bring-up (`WNS +6.055 ns`, live verified).
  - Step 2.2 & 2.3: MIG PL-DDR3 1 GB native 720p60 scanout + tear-free VSYNC double-buffer swap (`WNS +0.096 ns`, live verified).
  - Step 2.4: Full `gpu_top (1280×720)` + `gpu_ddr_bridge` + MIG + ADV7511 live rotating 3D cube (`WNS +0.089 ns`, live verified).
- [x] **Phase 3.1 — Zero-Overhead Hardware Gouraud Shading**:
  - 4-way parallel restoring dividers (`Z16 + R5/G6/B5`) inside the existing 16-cycle window (`WNS +0.129 ns`, live verified on ZC706 HDMI with demo videos captured in `docs/assets/`).

---

## Upcoming Development Directions (Phase 3.2 – Phase 4)

1. **Step 3.2 — Dynamic PS AXI-Lite Command Queue & `.obj` Mesh Loader (Next Priority)**:
   - Replace the 32-frame BRAM ROM on ZC706 with a PS-to-PL AXI-Lite command FIFO so ARM C/Linux apps can stream arbitrary `.obj` models (e.g., Utah Teapot) and interactive camera controls in real time.
2. **Step 3.3 — Interactive Desktop SDL2 Click-to-Trace Viewer**:
   - Add an optional SDL2 live window to `sim/verilator/` where users without FPGA hardware can click any pixel to inspect side-by-side Golden vs RTL cycle traces and coverage heatmaps.
3. **Step 3.4 — Hardware Profiling & Memory Bandwidth Optimization**:
   - Add hardware counters (bounding-box waste, Z-wait stalls, real FPS, scanout FIFO watermark); use measured bottlenecks to guide on-chip Z-Cache, burst write coalescing, or 8×8 tile scanning toward full 720p60 render rates.
4. **Step 3.5 — Perspective-Correct Textures & Hardware Geometry**:
   - Implement `1/W` perspective-correct UV interpolation + BRAM texture cache, and offload vertex MVP transform & clipping into `rtl/geometry/vertex_xform.sv`.
5. **Step 4.1 — Budget FPGA Ports & Educational Lab Pack**:
   - Port the board-agnostic core to budget boards (Tang Nano 20K / Artix-7 35T) and package self-grading hardware debugging exercises for courses and self-learners.
