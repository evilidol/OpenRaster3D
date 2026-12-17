#include "mini3d.hpp"

#include <cmath>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

using namespace openraster;

struct TriIdx {
    int a, b, c;
    uint8_t r, g, b_col;
};

int main() {
    const int W = 64, H = 64;

    // Unit cube vertices with distinct RGB corner colors (tests hardware Gouraud interpolation!)
    const Vec3 verts[8] = {
        {-1, -1, -1}, { 1, -1, -1}, { 1,  1, -1}, {-1,  1, -1},
        {-1, -1,  1}, { 1, -1,  1}, { 1,  1,  1}, {-1,  1,  1},
    };
    const uint16_t vcols[8] = {
        pack_rgb565(255,  40,  40), // Red
        pack_rgb565(255, 220,  40), // Yellow
        pack_rgb565( 40, 240,  80), // Green
        pack_rgb565( 40, 230, 240), // Cyan
        pack_rgb565(240,  60, 230), // Magenta
        pack_rgb565(255, 130,  40), // Orange
        pack_rgb565( 60, 120, 255), // Blue
        pack_rgb565(245, 245, 255), // White
    };

    // 12 triangles (6 faces, outward-facing winding for Y-down 2*Area > 0)
    const TriIdx tris[12] = {
        {0, 3, 2, 230,  70,  70}, {0, 2, 1, 230,  70,  70},  // Front (-Z) Red
        {5, 6, 7,  70, 210,  90}, {5, 7, 4,  70, 210,  90},  // Back  (+Z) Green
        {4, 7, 3,  70, 130, 240}, {4, 3, 0,  70, 130, 240},  // Left  (-X) Blue
        {1, 2, 6, 240, 200,  60}, {1, 6, 5, 240, 200,  60},  // Right (+X) Yellow
        {3, 7, 6, 210,  90, 220}, {3, 6, 2, 210,  90, 220},  // Top   (+Y) Purple
        {4, 0, 1,  70, 220, 220}, {4, 1, 5,  70, 220, 220},  // Bot   (-Y) Cyan
    };

    std::vector<uint32_t> cmd;
    emit_clear_fb(cmd, pack_rgb565(18, 22, 32));
    emit_clear_zb(cmd, kDepthEmpty);

    const float rx = 0.55f, ry = 0.75f;
    for (const auto& t : tris) {
        Vec3 p0 = rotate_xyz(verts[t.a], rx, ry);
        Vec3 p1 = rotate_xyz(verts[t.b], rx, ry);
        Vec3 p2 = rotate_xyz(verts[t.c], rx, ry);

        Vertex v0, v1, v2;
        if (project_vertex(p0, W, H, vcols[t.a], v0) &&
            project_vertex(p1, W, H, vcols[t.b], v1) &&
            project_vertex(p2, W, H, vcols[t.c], v2)) {
            emit_draw_tri(cmd, v0, v1, v2);
        }
    }
    emit_swap_fb(cmd);

    // Save binary command stream for RTL differential verification (xsim / Verilator)
    {
        std::ofstream f("build/cube.cmd.bin", std::ios::binary);
        f.write(reinterpret_cast<const char*>(cmd.data()),
                static_cast<std::streamsize>(cmd.size() * sizeof(uint32_t)));
    }

    // Run Golden Rasterizer
    Config cfg;
    cfg.width = W;
    cfg.height = H;
    GoldenRasterizer rast(cfg);
    if (!rast.execute_stream(cmd)) {
        std::cerr << "Cube demo command execution failed!\n";
        return 1;
    }
    rast.write_color_ppm("build/cube_color.ppm");
    rast.write_coverage_ppm("build/cube_cov.ppm");
    rast.write_raw_buffers("build/cube");

    int overdraw = 0;
    for (uint16_t c : rast.cov()) {
        if (c >= 2) ++overdraw;
    }

    std::cout << "[OpenRaster3D Cube Demo] words=" << cmd.size()
              << " candidates=" << rast.candidate_pixels()
              << " passed=" << rast.passed_fragments()
              << " overdraw_px=" << overdraw
              << " cmd=build/cube.cmd.bin\n";
    return 0;
}
