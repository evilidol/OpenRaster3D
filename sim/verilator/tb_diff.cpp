// OpenRaster3D - Verilator RTL vs C++ Golden Differential Verification Harness
// Intended to be compiled & executed with Verilator (local workstation or GitHub Actions CI).
//
// Usage:
//   ./Vgpu_top --cmd build/cube.cmd.bin [--trace X Y] [--backpressure] [--rtl-bug-no-topleft]
//   ./Vgpu_top --demo split [--trace X Y] [--backpressure] [--rtl-bug-no-topleft]

#include "Vgpu_top.h"
#include "verilated.h"
#include "rasterizer.hpp"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

using namespace openraster;

static constexpr int kScreenW = 64;
static constexpr int kScreenH = 64;

static int64_t sext35(uint64_t raw) {
    if (raw & (1ULL << 34)) {
        return static_cast<int64_t>(raw | (~((1ULL << 35) - 1)));
    }
    return static_cast<int64_t>(raw & ((1ULL << 35) - 1));
}

struct RtlResult {
    std::vector<uint16_t> fb;
    std::vector<uint16_t> zb;
    std::vector<uint16_t> cov;
    std::vector<std::pair<uint64_t, TraceRecord>> traces;
    uint64_t total_cycles = 0;
    bool err_invalid_op = false;
};

static RtlResult run_rtl(const std::vector<uint32_t>& cmd,
                         bool rtl_bug_no_topleft,
                         bool backpressure,
                         bool trace_en,
                         int trace_x,
                         int trace_y) {
    RtlResult res;
    res.fb.assign(kScreenW * kScreenH, 0);
    res.zb.assign(kScreenW * kScreenH, kDepthEmpty);
    res.cov.assign(kScreenW * kScreenH, 0);

    auto* dut = new Vgpu_top;
    dut->clk = 0;
    dut->rst_n = 0;
    dut->cfg_bug_no_topleft = rtl_bug_no_topleft ? 1 : 0;
    dut->cfg_trace_en = trace_en ? 1 : 0;
    dut->cfg_trace_x = static_cast<uint16_t>(trace_x);
    dut->cfg_trace_y = static_cast<uint16_t>(trace_y);
    dut->cmd_valid = 0;
    dut->cmd_data = 0;
    dut->clear_fb_ready = 1;
    dut->clear_zb_ready = 1;
    dut->swap_ready = 1;
    dut->mem_ready = 1;
    dut->zb_rdata = kDepthEmpty;
    dut->fb_rdata = 0;

    auto tick = [&]() -> bool {
        dut->clk = 0;
        dut->eval();
        // Combinational memory read before posedge
        uint32_t addr = dut->mem_addr;
        if (addr < static_cast<uint32_t>(kScreenW * kScreenH)) {
            dut->zb_rdata = res.zb[addr];
            dut->fb_rdata = res.fb[addr];
        } else {
            dut->zb_rdata = kDepthEmpty;
            dut->fb_rdata = 0;
        }
        dut->eval();

        // Capture handshakes & writes right before posedge
        bool cmd_accepted = dut->cmd_valid && dut->cmd_ready;
        bool do_clear_fb = dut->clear_fb_valid && dut->clear_fb_ready;
        bool do_clear_zb = dut->clear_zb_valid && dut->clear_zb_ready;
        uint16_t clear_fb_c = dut->clear_fb_color;
        uint16_t clear_zb_v = dut->clear_zb_val;
        bool do_cov = dut->cov_inc_en;
        bool do_zb  = dut->zb_we;
        bool do_fb  = dut->fb_we;
        uint16_t zb_w = dut->zb_wdata;
        uint16_t fb_w = dut->fb_wdata;

        dut->clk = 1;
        dut->eval();

        if (do_clear_fb) {
            std::fill(res.fb.begin(), res.fb.end(), clear_fb_c);
            std::fill(res.cov.begin(), res.cov.end(), 0);
        }
        if (do_clear_zb) {
            std::fill(res.zb.begin(), res.zb.end(), clear_zb_v);
        }
        if (addr < static_cast<uint32_t>(kScreenW * kScreenH)) {
            if (do_cov) ++res.cov[addr];
            if (do_zb)  res.zb[addr] = zb_w;
            if (do_fb)  res.fb[addr] = fb_w;
        }

        if (dut->trace_valid) {
            TraceRecord tr{};
            tr.tri_id         = dut->trace_tri_id;
            tr.area2          = sext35(dut->trace_area2);
            tr.e0             = sext35(dut->trace_e0);
            tr.e1             = sext35(dut->trace_e1);
            tr.e2             = sext35(dut->trace_e2);
            tr.top_left_mask  = static_cast<uint8_t>(dut->trace_tl_mask);
            tr.covered        = dut->trace_covered != 0;
            tr.z_old          = dut->trace_z_old;
            tr.z_new          = dut->trace_z_new;
            tr.z_pass         = dut->trace_z_pass != 0;
            tr.rgb565_written = dut->trace_rgb565;
            res.traces.push_back({dut->trace_cycle, tr});
        }
        return cmd_accepted;
    };

    // Reset 4 cycles
    for (int i = 0; i < 4; ++i) tick();
    dut->rst_n = 1;

    size_t pc = 0;
    uint32_t lfsr = 0xACE1u;
    const uint64_t kMaxCycles = 5000000ULL;
    uint64_t cyc = 0;
    int drain_cycles = 0;

    while (cyc < kMaxCycles) {
        if (backpressure) {
            lfsr = (lfsr >> 1) ^ (-(lfsr & 1u) & 0xB400u);
            dut->mem_ready = ((lfsr & 3u) != 0) ? 1 : 0;  // 75% ready
        } else {
            dut->mem_ready = 1;
        }

        if (pc < cmd.size()) {
            dut->cmd_valid = 1;
            dut->cmd_data  = cmd[pc];
        } else {
            dut->cmd_valid = 0;
            dut->cmd_data  = 0;
        }

        bool accepted = tick() && (pc < cmd.size());
        ++cyc;
        if (accepted) ++pc;

        if (dut->err_invalid_op) {
            res.err_invalid_op = true;
            break;
        }

        if (pc >= cmd.size() && dut->pipe_idle) {
            if (++drain_cycles >= 4) break;
        } else {
            drain_cycles = 0;
        }
    }

    res.total_cycles = cyc;
    delete dut;
    return res;
}

static bool load_cmd_file(const std::string& path, std::vector<uint32_t>& cmd) {
    std::ifstream f(path, std::ios::binary | std::ios::ate);
    if (!f) return false;
    auto sz = f.tellg();
    if (sz <= 0 || (sz % 4) != 0) return false;
    f.seekg(0);
    cmd.resize(static_cast<size_t>(sz / 4));
    f.read(reinterpret_cast<char*>(cmd.data()), sz);
    return true;
}

static void build_split_cmd(std::vector<uint32_t>& cmd) {
    emit_clear_fb(cmd, pack_rgb565(20, 20, 28));
    emit_clear_zb(cmd, kDepthEmpty);
    const uint16_t kRed   = pack_rgb565(230, 50, 50);
    const uint16_t kBlue  = pack_rgb565(50, 110, 240);
    const uint16_t kGreen = pack_rgb565(50, 220, 90);
    emit_draw_tri(cmd, {to_q12_4(8), to_q12_4(8), 20000, kRed},
                       {to_q12_4(56), to_q12_4(8), 20000, kRed},
                       {to_q12_4(56), to_q12_4(56), 20000, kRed});
    emit_draw_tri(cmd, {to_q12_4(8), to_q12_4(8), 20000, kBlue},
                       {to_q12_4(56), to_q12_4(56), 20000, kBlue},
                       {to_q12_4(8), to_q12_4(56), 20000, kBlue});
    emit_draw_tri(cmd, {to_q12_4(16), to_q12_4(20), 30000, kGreen},
                       {to_q12_4(52), to_q12_4(32), 10000, kGreen},
                       {to_q12_4(24), to_q12_4(50), 10000, kGreen});
    emit_swap_fb(cmd);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string cmd_path;
    std::string demo = "split";
    bool rtl_bug = false;
    bool backpressure = false;
    bool trace_en = false;
    int trace_x = 0, trace_y = 0;

    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--cmd" && i + 1 < argc) {
            cmd_path = argv[++i];
        } else if (a == "--demo" && i + 1 < argc) {
            demo = argv[++i];
        } else if (a == "--rtl-bug-no-topleft") {
            rtl_bug = true;
        } else if (a == "--backpressure") {
            backpressure = true;
        } else if (a == "--trace" && i + 2 < argc) {
            trace_en = true;
            trace_x = std::atoi(argv[++i]);
            trace_y = std::atoi(argv[++i]);
        }
    }

    std::vector<uint32_t> cmd;
    if (!cmd_path.empty()) {
        if (!load_cmd_file(cmd_path, cmd)) {
            std::cerr << "Failed to load command stream: " << cmd_path << "\n";
            return 2;
        }
    } else if (demo == "split") {
        build_split_cmd(cmd);
    } else {
        std::cerr << "Unknown demo: " << demo << "\n";
        return 2;
    }

    // 1. Run clean Golden Model
    Config gcfg;
    gcfg.width = kScreenW;
    gcfg.height = kScreenH;
    gcfg.trace_enable = trace_en;
    gcfg.trace_x = trace_x;
    gcfg.trace_y = trace_y;
    GoldenRasterizer golden(gcfg);
    golden.execute_stream(cmd);

    // 2. Run RTL via Verilator
    RtlResult rtl = run_rtl(cmd, rtl_bug, backpressure, trace_en, trace_x, trace_y);

    // 3. Pixel-by-pixel raw buffer differential check (fb, zb, cov)
    int fb_diffs = 0, zb_diffs = 0, cov_diffs = 0;
    int first_x = -1, first_y = -1;
    for (int y = 0; y < kScreenH; ++y) {
        for (int x = 0; x < kScreenW; ++x) {
            size_t idx = static_cast<size_t>(y * kScreenW + x);
            bool d_fb  = (golden.fb()[idx]  != rtl.fb[idx]);
            bool d_zb  = (golden.zb()[idx]  != rtl.zb[idx]);
            bool d_cov = (golden.cov()[idx] != rtl.cov[idx]);
            if (d_fb)  ++fb_diffs;
            if (d_zb)  ++zb_diffs;
            if (d_cov) ++cov_diffs;
            if ((d_fb || d_zb || d_cov) && first_x < 0) {
                first_x = x;
                first_y = y;
            }
        }
    }

    std::cout << "[OpenRaster3D Verilator Diff] cycles=" << rtl.total_cycles
              << " backpressure=" << (backpressure ? "ON" : "OFF")
              << " rtl_bug=" << (rtl_bug ? "NO_TOPLEFT" : "NONE")
              << " diffs=(fb:" << fb_diffs
              << ", zb:" << zb_diffs
              << ", cov:" << cov_diffs << ")\n";

    if (first_x >= 0) {
        std::cout << "FIRST MISMATCH at pixel (" << first_x << ", " << first_y << ")! "
                  << "Re-running targeted single-pixel trace...\n";
        gcfg.trace_enable = true;
        gcfg.trace_x = first_x;
        gcfg.trace_y = first_y;
        GoldenRasterizer g_trace(gcfg);
        g_trace.execute_stream(cmd);
        g_trace.print_traces();

        RtlResult r_trace = run_rtl(cmd, rtl_bug, backpressure, true, first_x, first_y);
        std::cout << "=== RTL Trace (" << first_x << ", " << first_y << ") ===\n";
        for (const auto& [c, t] : r_trace.traces) {
            std::cout << "  cyc=" << c
                      << " tri=" << t.tri_id
                      << " E=(" << t.e0 << "," << t.e1 << "," << t.e2 << ")"
                      << " covered=" << (t.covered ? "YES" : "NO ")
                      << " Z=(" << t.z_old << " -> " << t.z_new << ")"
                      << " z_pass=" << (t.z_pass ? "YES" : "NO ")
                      << " rgb565=0x" << std::hex << t.rgb565_written << std::dec << "\n";
        }
        return 1;
    }

    std::cout << "[PASS] RTL matches Golden Model with 0 diffs across color, Z16, and coverage buffers!\n";
    return 0;
}
