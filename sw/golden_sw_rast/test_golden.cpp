#include "rasterizer.hpp"

#include <cassert>
#include <iostream>
#include <vector>

using namespace openraster;

static const uint16_t kRed   = pack_rgb565(255, 0, 0);
static const uint16_t kBlue  = pack_rgb565(0, 0, 255);
static const uint16_t kGreen = pack_rgb565(0, 255, 0);
static const uint16_t kBg    = pack_rgb565(0, 0, 0);

// Test 1: Main diagonal (0,0)<->(16,16) red/blue split.
// Verifies Top-Left rule: every pixel in [0,16)x[0,16) has coverage == 1,
// zero cracks, zero double-draws, and identical framebuffer when draw order is swapped.
static void test_main_diagonal_shared_edge() {
    Vertex r0{to_q12_4(0),  to_q12_4(0),  1000, kRed};
    Vertex r1{to_q12_4(16), to_q12_4(0),  1000, kRed};
    Vertex r2{to_q12_4(16), to_q12_4(16), 1000, kRed};

    Vertex b0{to_q12_4(0),  to_q12_4(0),  1000, kBlue};
    Vertex b1{to_q12_4(16), to_q12_4(16), 1000, kBlue};
    Vertex b2{to_q12_4(0),  to_q12_4(16), 1000, kBlue};

    Config cfg;
    cfg.width = 16;
    cfg.height = 16;

    // Order A: Red then Blue
    std::vector<uint32_t> cmd_ab;
    emit_clear_fb(cmd_ab, kBg);
    emit_clear_zb(cmd_ab);
    emit_draw_tri(cmd_ab, r0, r1, r2);
    emit_draw_tri(cmd_ab, b0, b1, b2);

    // Order B: Blue then Red
    std::vector<uint32_t> cmd_ba;
    emit_clear_fb(cmd_ba, kBg);
    emit_clear_zb(cmd_ba);
    emit_draw_tri(cmd_ba, b0, b1, b2);
    emit_draw_tri(cmd_ba, r0, r1, r2);

    GoldenRasterizer ra(cfg), rb(cfg);
    assert(ra.execute_stream(cmd_ab));
    assert(rb.execute_stream(cmd_ba));

    for (int i = 0; i < 16 * 16; ++i) {
        assert(ra.cov()[i] == 1);
        assert(rb.cov()[i] == 1);
        assert(ra.fb()[i] == rb.fb()[i]);
    }
    // Hand-calculated check on diagonal pixel (5,5): center=(5.5,5.5) lies on x==y.
    // Red's diagonal edge (16,16)->(0,0) has dy=-16 < 0 (top-left), so Red owns (5,5).
    assert(ra.fb()[5 * 16 + 5] == kRed);

    // Fault injection: disabling Top-Left MUST cause coverage == 2 on all 16 diagonal pixels
    // and order-dependent colors!
    Config cfg_bug = cfg;
    cfg_bug.bug_no_topleft = true;
    GoldenRasterizer rbug(cfg_bug);
    assert(rbug.execute_stream(cmd_ab));
    int double_cnt = 0;
    for (int d = 0; d < 16; ++d) {
        assert(rbug.cov()[d * 16 + d] == 2);
        ++double_cnt;
    }
    assert(double_cnt == 16);
    std::cout << "[PASS] test_main_diagonal_shared_edge (including fault injection)\n";
}

// Test 2: Anti-diagonal (16,0)<->(0,16) shared-edge test (both draw orders).
static void test_anti_diagonal_shared_edge() {
    Vertex a0{to_q12_4(0),  to_q12_4(0),  1000, kRed};
    Vertex a1{to_q12_4(16), to_q12_4(0),  1000, kRed};
    Vertex a2{to_q12_4(0),  to_q12_4(16), 1000, kRed};

    Vertex b0{to_q12_4(16), to_q12_4(0),  1000, kBlue};
    Vertex b1{to_q12_4(16), to_q12_4(16), 1000, kBlue};
    Vertex b2{to_q12_4(0),  to_q12_4(16), 1000, kBlue};

    Config cfg;
    cfg.width = 16;
    cfg.height = 16;

    GoldenRasterizer r1(cfg), r2(cfg);
    r1.clear_fb(kBg); r1.clear_zb();
    r1.draw_triangle(a0, a1, a2);
    r1.draw_triangle(b0, b1, b2);

    r2.clear_fb(kBg); r2.clear_zb();
    r2.draw_triangle(b0, b1, b2);
    r2.draw_triangle(a0, a1, a2);

    for (int i = 0; i < 16 * 16; ++i) {
        assert(r1.cov()[i] == 1);
        assert(r2.cov()[i] == 1);
        assert(r1.fb()[i] == r2.fb()[i]);
    }
    std::cout << "[PASS] test_anti_diagonal_shared_edge\n";
}

// Test 3: Degenerate (zero-area) and back-facing triangles must draw 0 pixels.
static void test_degenerate_and_backface() {
    Config cfg;
    cfg.width = 16;
    cfg.height = 16;
    GoldenRasterizer r(cfg);
    r.clear_fb(kBg);
    r.clear_zb();

    // Collinear
    r.draw_triangle({to_q12_4(0), to_q12_4(0), 100, kRed},
                    {to_q12_4(8), to_q12_4(8), 100, kRed},
                    {to_q12_4(16), to_q12_4(16), 100, kRed});
    // Back-facing (negative 2*Area)
    r.draw_triangle({to_q12_4(0), to_q12_4(0), 100, kBlue},
                    {to_q12_4(0), to_q12_4(16), 100, kBlue},
                    {to_q12_4(16), to_q12_4(0), 100, kBlue});

    for (uint16_t c : r.cov()) {
        assert(c == 0);
    }
    std::cout << "[PASS] test_degenerate_and_backface\n";
}

// Test 4: Negative / out-of-bounds vertices clip cleanly without overflow or crash.
static void test_out_of_bounds_clipping() {
    Config cfg;
    cfg.width = 16;
    cfg.height = 16;
    GoldenRasterizer r(cfg);
    r.clear_fb(kBg);
    r.clear_zb();

    // Large triangle covering entire 16x16 screen with negative and >16 coordinates
    r.draw_triangle({to_q12_4(-500), to_q12_4(-500), 5000, kGreen},
                    {to_q12_4(1500), to_q12_4(-500), 5000, kGreen},
                    {to_q12_4(-500), to_q12_4(1500), 5000, kGreen});

    for (int i = 0; i < 16 * 16; ++i) {
        assert(r.cov()[i] == 1);
        assert(r.fb()[i] == kGreen);
        assert(r.zb()[i] == 5000);
    }
    std::cout << "[PASS] test_out_of_bounds_clipping\n";
}

// Test 5: Z16 boundary semantics:
// - Max valid depth 65534 writes over empty 0xFFFF.
// - Equal-Z tie keeps the earlier fragment (strict `<`).
// - Closer Z overwrites farther Z.
static void test_zbuffer_boundaries_and_ties() {
    Config cfg;
    cfg.width = 8;
    cfg.height = 8;
    cfg.trace_enable = true;
    cfg.trace_x = 4;
    cfg.trace_y = 2;

    GoldenRasterizer r(cfg);
    r.clear_fb(kBg);
    r.clear_zb(kDepthEmpty);

    Vertex t0{to_q12_4(0), to_q12_4(0), kDepthMaxValid, kRed};
    Vertex t1{to_q12_4(8), to_q12_4(0), kDepthMaxValid, kRed};
    Vertex t2{to_q12_4(8), to_q12_4(8), kDepthMaxValid, kRed};
    r.draw_triangle(t0, t1, t2);
    assert(r.fb()[2 * 8 + 4] == kRed);
    assert(r.zb()[2 * 8 + 4] == kDepthMaxValid);

    // Same depth (65534) -> must NOT overwrite Red
    t0.rgb565 = t1.rgb565 = t2.rgb565 = kBlue;
    r.draw_triangle(t0, t1, t2);
    assert(r.fb()[2 * 8 + 4] == kRed);

    // Closer depth (10000) -> MUST overwrite with Green
    t0.z16 = t1.z16 = t2.z16 = 10000;
    t0.rgb565 = t1.rgb565 = t2.rgb565 = kGreen;
    r.draw_triangle(t0, t1, t2);
    assert(r.fb()[2 * 8 + 4] == kGreen);
    assert(r.zb()[2 * 8 + 4] == 10000);

    // Trace should record all 3 triangles at (4, 2)
    assert(r.traces().size() == 3);
    assert(r.traces()[0].z_pass == true);
    assert(r.traces()[1].z_pass == false);
    assert(r.traces()[2].z_pass == true);
    std::cout << "[PASS] test_zbuffer_boundaries_and_ties\n";
}

// Test 6: Invalid opcode cleanly halts and sets error flag.
static void test_invalid_opcode() {
    Config cfg;
    GoldenRasterizer r(cfg);
    std::vector<uint32_t> bad_cmd = {0x99000000u};
    assert(!r.execute_stream(bad_cmd));
    assert(r.has_error());
    std::cout << "[PASS] test_invalid_opcode\n";
}

// Test 7: Gouraud per-vertex RGB565 interpolation at known centroid & corners.
static void test_gouraud_interpolation() {
    Config cfg;
    cfg.width = 16;
    cfg.height = 16;
    GoldenRasterizer r(cfg);
    r.clear_fb(kBg);
    r.clear_zb();

    // Red at (0,0), Green at (16,0), Blue at (0,16)
    r.draw_triangle({to_q12_4(0),  to_q12_4(0),  1000, kRed},
                    {to_q12_4(16), to_q12_4(0),  1000, kGreen},
                    {to_q12_4(0),  to_q12_4(16), 1000, kBlue});

    // Near top-left corner (0,0): R should dominate over G and B
    uint16_t c_tl = r.fb()[0 * 16 + 0];
    assert(((c_tl >> 11) & 0x1F) > 25);
    assert(((c_tl >> 5)  & 0x3F) < 5);
    assert(( c_tl        & 0x1F) < 5);

    // Near centroid (5,5): all three channels should be non-zero
    uint16_t c_mid = r.fb()[5 * 16 + 5];
    assert(((c_mid >> 11) & 0x1F) > 5);
    assert(((c_mid >> 5)  & 0x3F) > 10);
    assert(( c_mid        & 0x1F) > 5);
    std::cout << "[PASS] test_gouraud_interpolation\n";
}

int main() {
    test_main_diagonal_shared_edge();
    test_anti_diagonal_shared_edge();
    test_degenerate_and_backface();
    test_out_of_bounds_clipping();
    test_zbuffer_boundaries_and_ties();
    test_invalid_opcode();
    test_gouraud_interpolation();
    std::cout << "All 7 OpenRaster3D Golden verification tests PASSED.\n";
    return 0;
}
