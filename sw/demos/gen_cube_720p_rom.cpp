// Generates 32 frames of a smoothly rotating 3D cube at native 1280x720
// in OpenRaster3D's exact 32-bit binary command format (hex .mem for BRAM ROM).
#include "mini3d.hpp"

#include <cmath>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <vector>

using namespace openraster;

struct TriIdx {
    int a, b, c;
    uint8_t r, g, b_col;
};

int main() {
    const int W = 1280, H = 720;
    const int kNumFrames = 32;
    const float kPi = 3.14159265358979323846f;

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

    const TriIdx tris[12] = {
        {0, 3, 2, 235,  65,  65}, {0, 2, 1, 235,  65,  65}, // Red
        {5, 6, 7,  65, 220,  90}, {5, 7, 4,  65, 220,  90}, // Green
        {4, 7, 3,  65, 135, 245}, {4, 3, 0,  65, 135, 245}, // Blue
        {1, 2, 6, 245, 205,  60}, {1, 6, 5, 245, 205,  60}, // Yellow
        {3, 7, 6, 215,  85, 230}, {3, 6, 2, 215,  85, 230}, // Magenta
        {4, 0, 1,  65, 225, 225}, {4, 1, 5,  65, 225, 225}, // Cyan
    };

    std::vector<uint32_t> rom;
    rom.reserve(kNumFrames * 128);

    for (int f = 0; f < kNumFrames; ++f) {
        const float angle = (2.0f * kPi * static_cast<float>(f)) / static_cast<float>(kNumFrames);
        const float rx = 0.45f + 0.35f * std::sin(angle);
        const float ry = angle;

        emit_clear_fb(rom, pack_rgb565(18, 22, 34));
        emit_clear_zb(rom, kDepthEmpty);

        // Aspect-corrected projection for 1280x720 (cube centered ~340px tall)
        for (const auto& t : tris) {
            Vec3 p0 = rotate_xyz(verts[t.a], rx, ry);
            Vec3 p1 = rotate_xyz(verts[t.b], rx, ry);
            Vec3 p2 = rotate_xyz(verts[t.c], rx, ry);

            auto proj720 = [&](const Vec3& w, uint16_t col, Vertex& out) -> bool {
                const float cam_z = w.z + 4.2f;
                const float fov_y = 1.6f;
                const float aspect = static_cast<float>(W) / static_cast<float>(H);
                const float ndc_x = (w.x * fov_y / aspect) / cam_z;
                const float ndc_y = (w.y * fov_y / aspect * aspect) / cam_z;
                const float sx = (ndc_x * 0.5f + 0.5f) * static_cast<float>(W);
                const float sy = (-ndc_y * 0.5f + 0.5f) * static_cast<float>(H);
                const float z_norm = (cam_z - 1.0f) / 8.0f;
                const int z_int = static_cast<int>(z_norm * static_cast<float>(kDepthMaxValid));
                out.x_q12_4 = static_cast<int16_t>(std::lround(sx * kSubpixelScale));
                out.y_q12_4 = static_cast<int16_t>(std::lround(sy * kSubpixelScale));
                out.z16     = static_cast<uint16_t>(std::clamp(z_int, 0, static_cast<int>(kDepthMaxValid)));
                out.rgb565  = col;
                return true;
            };

            Vertex v0, v1, v2;
            proj720(p0, vcols[t.a], v0);
            proj720(p1, vcols[t.b], v1);
            proj720(p2, vcols[t.c], v2);
            emit_draw_tri(rom, v0, v1, v2);
        }
        emit_swap_fb(rom);
    }

    const std::string out_path = "boards/zc706/gpu_hdmi_720p/cube_720p_rom.mem";
    std::ofstream out(out_path);
    for (uint32_t w : rom) {
        out << std::hex << std::setw(8) << std::setfill('0') << w << "\n";
    }
    std::cout << "[Gen720pROM] frames=" << kNumFrames
              << " total_words=" << rom.size()
              << " wrote " << out_path << "\n";
    return 0;
}
