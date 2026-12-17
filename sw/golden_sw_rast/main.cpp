#include "rasterizer.hpp"

#include <cstdlib>
#include <iostream>
#include <string>
#include <vector>

using namespace openraster;

static void build_split_demo(std::vector<uint32_t>& cmd) {
    emit_clear_fb(cmd, pack_rgb565(20, 20, 28));
    emit_clear_zb(cmd, kDepthEmpty);

    const uint16_t kRed   = pack_rgb565(230, 50, 50);
    const uint16_t kBlue  = pack_rgb565(50, 110, 240);
    const uint16_t kGreen = pack_rgb565(50, 220, 90);

    // Rectangle [8, 56) x [8, 56) split along diagonal (8,8) <-> (56,56)
    // Upper-right (Red)
    Vertex r0{to_q12_4(8),  to_q12_4(8),  20000, kRed};
    Vertex r1{to_q12_4(56), to_q12_4(8),  20000, kRed};
    Vertex r2{to_q12_4(56), to_q12_4(56), 20000, kRed};

    // Lower-left (Blue)
    Vertex b0{to_q12_4(8),  to_q12_4(8),  20000, kBlue};
    Vertex b1{to_q12_4(56), to_q12_4(56), 20000, kBlue};
    Vertex b2{to_q12_4(8),  to_q12_4(56), 20000, kBlue};

    // 3rd piercing triangle (Green): goes from behind (Z=30000) to in-front (Z=10000)
    Vertex g0{to_q12_4(16), to_q12_4(20), 30000, kGreen};
    Vertex g1{to_q12_4(52), to_q12_4(32), 10000, kGreen};
    Vertex g2{to_q12_4(24), to_q12_4(50), 10000, kGreen};

    emit_draw_tri(cmd, r0, r1, r2);
    emit_draw_tri(cmd, b0, b1, b2);
    emit_draw_tri(cmd, g0, g1, g2);
    emit_swap_fb(cmd);
}

int main(int argc, char** argv) {
    Config cfg;
    cfg.width = 64;
    cfg.height = 64;
    std::string out_prefix = "build/out";
    std::string demo = "split";

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--bug-no-topleft") {
            cfg.bug_no_topleft = true;
        } else if (arg == "--trace" && i + 2 < argc) {
            cfg.trace_enable = true;
            cfg.trace_x = std::atoi(argv[++i]);
            cfg.trace_y = std::atoi(argv[++i]);
        } else if (arg == "--out" && i + 1 < argc) {
            out_prefix = argv[++i];
        } else if (arg == "--demo" && i + 1 < argc) {
            demo = argv[++i];
        } else {
            std::cerr << "Usage: golden_rast [--demo split] [--out PREFIX] "
                         "[--trace X Y] [--bug-no-topleft]\n";
            return 1;
        }
    }

    std::vector<uint32_t> cmd;
    if (demo == "split") {
        build_split_demo(cmd);
    } else {
        std::cerr << "Unknown demo: " << demo << "\n";
        return 1;
    }

    // Save binary command stream for RTL simulators (xsim / Verilator)
    {
        std::ofstream cf(out_prefix + ".cmd.bin", std::ios::binary);
        cf.write(reinterpret_cast<const char*>(cmd.data()),
                 static_cast<std::streamsize>(cmd.size() * sizeof(uint32_t)));
    }

    GoldenRasterizer rast(cfg);
    if (!rast.execute_stream(cmd)) {
        std::cerr << "Command stream execution error!\n";
        return 1;
    }

    rast.write_color_ppm(out_prefix + "_color.ppm");
    rast.write_coverage_ppm(out_prefix + "_cov.ppm");
    rast.write_raw_buffers(out_prefix);

    int double_drawn = 0;
    for (uint16_t c : rast.cov()) {
        if (c >= 2) ++double_drawn;
    }

    std::cout << "[OpenRaster3D Golden] demo=" << demo
              << " out=" << out_prefix
              << " candidates=" << rast.candidate_pixels()
              << " passed=" << rast.passed_fragments()
              << " cov>=2_pixels=" << double_drawn << "\n";
    if (cfg.trace_enable) {
        rast.print_traces();
    }
    return 0;
}
