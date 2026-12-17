# OpenRaster3D Architecture Specification (Rev 0.2)

Designed to eliminate fixed-point overflow, shared-edge double-draw, Z-Buffer boundary bugs, and unspecified command layouts from day one.

## 1. Coordinate System & Rasterization Conventions

- **Screen Space**: Origin `(0, 0)` at top-left; `+X` points right, `+Y` points down.
- **Pixel Centers**: Located at integer-plus-half coordinates `(x + 0.5, y + 0.5)`.
- **Vertex Format (`Q12.4` Signed 16-bit Fixed-Point)**:
  - Range: `[-2048.0, +2047.9375]` (raw `int16_t` scaled by `16`, i.e., `1 << 4`).
  - Pixel center `(x, y)` in `Q12.4` is `(x << 4) + 8`, `(y << 4) + 8`.
  - **Host Responsibility**: Host must clip near-plane and out-of-range vertices before quantizing to `Q12.4`. Bounding-box clamping alone does not prevent `Q12.4` overflow.
- **Front-Face Winding**: Visually Clockwise (CW) in Y-down screen space, defined by positive signed double-area $2A = (x_1 - x_0)(y_2 - y_0) - (y_1 - y_0)(x_2 - x_0) > 0$. Triangles with $2A \le 0$ are culled (degenerate or back-facing).

## 2. Edge Equations & Top-Left Fill Rule

For a front-facing triangle ($2A > 0$) with vertices $V_0, V_1, V_2$ in `Q12.4`:
- Edge $e_0$: $V_1 \to V_2$, $\Delta x_0 = x_2 - x_1$, $\Delta y_0 = y_2 - y_1$
- Edge $e_1$: $V_2 \to V_0$, $\Delta x_1 = x_0 - x_2$, $\Delta y_1 = y_0 - y_2$
- Edge $e_2$: $V_0 \to V_1$, $\Delta x_2 = x_1 - x_0$, $\Delta y_2 = y_1 - y_0$

At sample point $P = (p_x, p_y)$ in `Q12.4`, interior points satisfy $E_i(P) \ge 0$ with:
$$E_i(P) = (p_y - y_a) \cdot \Delta x_i - (p_x - x_a) \cdot \Delta y_i$$
which satisfies the exact barycentric identity $E_0(P) + E_1(P) + E_2(P) = 2A$.

### Intermediate Bit-Widths (Overflow-Free)
- Coordinate differences ($\Delta x, \Delta y$, $p_x - x_a$, $p_y - y_a$): **17-bit signed** (`int32_t` in software).
- Products: **34-bit signed**; edge functions $E_i$ and $2A$: **35-bit signed** (`int64_t` in C++ Golden Model, `logic signed [34:0]` in RTL).

### Top-Left Fill Rule (Prevents Shared-Edge Double-Draw & Cracks)
For a front-facing triangle ($2A > 0$ in Y-down screen space):
- **Top edge**: horizontal edge going left-to-right ($\Delta y = 0 \land \Delta x > 0$).
- **Left edge**: non-horizontal edge going upward ($\Delta y < 0$).
- **Exact Predicate Locked for OpenRaster3D**:
  - `is_top_left = (dy < 0) || (dy == 0 && dx > 0)`
  - `bias = is_top_left ? 0 : -1`
  - Pixel is covered iff `(E0 + bias0 >= 0) && (E1 + bias1 >= 0) && (E2 + bias2 >= 0)`.

*(Every sign above is verified by hand-calculated tests in `sw/golden_sw_rast/`.)*

## 3. Z-Buffer & Gouraud Color Precision

- **Color Format**: `RGB565` (16-bit: `R[15:11]`, `G[10:5]`, `B[4:0]`).
- **Depth Format (`Z16`)**:
  - `0xFFFF` (`65535`) is reserved as **empty / cleared depth**.
  - Valid fragment depths are clamped to `[0, 65534]`.
  - Depth test passes iff **`z_new < z_old`** (strict less-than; equal-depth ties keep the earlier fragment).
- **Exact Barycentric Interpolation (`Z16` + Hardware Gouraud `RGB565`, `v0.2`)**:
  - Depth and per-vertex RGB channels are interpolated with exact integer division:
    $$v = \left\lfloor \frac{E_0 \cdot v_0 + E_1 \cdot v_1 + E_2 \cdot v_2}{2A} \right\rfloor, \quad v \in \{Z16, R5, G6, B5\}$$
  - Implemented with 64-bit integer arithmetic in the C++ Golden Model and **4-way parallel 16-cycle restoring dividers** (`Z16`, `R5`, `G6`, `B5`) in `zbuffer_unit.sv` (zero extra cycle overhead vs. flat shading, zero approximation drift).
- **RAW Hazard Control**:
  - Depth read-modify-write runs serialized per fragment in `zbuffer_unit.sv`, preventing same-address depth hazards across consecutive fragments.

## 4. Binary Command Stream Specification (32-bit Little-Endian Words)

| Opcode (Word 0 `[31:24]`) | Name | Total Words | Payload Layout |
| :--- | :--- | :---: | :--- |
| `0x01` | `CLEAR_FB` | 1 | `[15:0]` RGB565 clear color |
| `0x02` | `CLEAR_ZB` | 1 | `[15:0]` Z16 clear value (default `0xFFFF`) |
| `0x03` | `DRAW_TRI` | 10 | 3 vertices × 3 words each: Word A `{y_q12_4[15:0], x_q12_4[15:0]}`, Word B `{16'b0, z16[15:0]}`, Word C `{16'b0, rgb565[15:0]}` |
| `0x04` | `SWAP_FB` | 1 | Wait for all pending writes, swap Front/Back buffer on VSYNC |

- Invalid opcodes set an error flag and halt command parsing cleanly.

## 5. Pixel-Level Trace & Differential Verification Protocol

Both `sw/golden_sw_rast` and Verilator RTL support tracing a target coordinate `(trace_x, trace_y)`:
- Logs every triangle whose bounding box covers `(trace_x, trace_y)`:
  - `tri_id`, `area2`
  - `E0, E1, E2`, `top_left_mask`, `covered` (before Z-test)
  - `z_old`, `z_new`, `z_pass`, `rgb565_written`
  - `rtl_cycle` (in RTL simulation)
- Headless verification diffs **raw `uint16_t` color buffer**, **raw `uint16_t` Z-Buffer**, and **raw `uint16_t` coverage-count buffer** (PNG/PPM is for human inspection only).
