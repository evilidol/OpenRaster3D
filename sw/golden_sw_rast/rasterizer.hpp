#pragma once

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace openraster {

// Q12.4 signed fixed-point helpers: 1.0 == 16
constexpr int kSubpixelBits = 4;
constexpr int kSubpixelScale = 1 << kSubpixelBits;
constexpr int kPixelCenterOffset = kSubpixelScale / 2;  // 0.5 == 8

constexpr uint16_t kDepthEmpty = 0xFFFF;
constexpr uint16_t kDepthMaxValid = 0xFFFE;

// Command opcodes (Word 0 [31:24])
enum class Opcode : uint8_t {
    kClearFb = 0x01,
    kClearZb = 0x02,
    kDrawTri = 0x03,
    kSwapFb  = 0x04,
};

struct Vertex {
    int16_t x_q12_4;
    int16_t y_q12_4;
    uint16_t z16;      // Clamped to [0, 65534]
    uint16_t rgb565;
};

struct TraceRecord {
    uint32_t tri_id;
    int64_t area2;
    int64_t e0, e1, e2;
    uint8_t top_left_mask;  // bit0=e0, bit1=e1, bit2=e2
    bool covered;
    uint16_t z_old;
    uint16_t z_new;
    bool z_pass;
    uint16_t rgb565_written;
};

struct Config {
    int width = 64;
    int height = 64;
    bool bug_no_topleft = false;  // Fault injection: disable Top-Left rule
    bool trace_enable = false;
    int trace_x = 0;
    int trace_y = 0;
};

inline int16_t to_q12_4(int integer_coord) {
    return static_cast<int16_t>(integer_coord << kSubpixelBits);
}

inline uint16_t pack_rgb565(uint8_t r8, uint8_t g8, uint8_t b8) {
    return static_cast<uint16_t>(((r8 >> 3) << 11) | ((g8 >> 2) << 5) | (b8 >> 3));
}

inline void unpack_rgb565(uint16_t c, uint8_t& r8, uint8_t& g8, uint8_t& b8) {
    uint8_t r5 = (c >> 11) & 0x1F;
    uint8_t g6 = (c >> 5) & 0x3F;
    uint8_t b5 = c & 0x1F;
    // Replicate top bits into LSBs (matches ZC706 24-bit ADV7511 expansion spec)
    r8 = static_cast<uint8_t>((r5 << 3) | (r5 >> 2));
    g8 = static_cast<uint8_t>((g6 << 2) | (g6 >> 4));
    b8 = static_cast<uint8_t>((b5 << 3) | (b5 >> 2));
}

// Top-Left edge predicate for Y-down screen space with 2*Area > 0 winding
inline bool is_top_left_edge(int64_t dx, int64_t dy) {
    return (dy < 0) || (dy == 0 && dx > 0);
}

// Binary command stream builders (32-bit little-endian words)
inline void emit_clear_fb(std::vector<uint32_t>& cmd, uint16_t rgb565) {
    cmd.push_back((static_cast<uint32_t>(Opcode::kClearFb) << 24) | rgb565);
}

inline void emit_clear_zb(std::vector<uint32_t>& cmd, uint16_t z_val = kDepthEmpty) {
    cmd.push_back((static_cast<uint32_t>(Opcode::kClearZb) << 24) | z_val);
}

inline void emit_draw_tri(std::vector<uint32_t>& cmd, const Vertex& v0, const Vertex& v1, const Vertex& v2) {
    cmd.push_back(static_cast<uint32_t>(Opcode::kDrawTri) << 24);
    const Vertex verts[3] = {v0, v1, v2};
    for (int i = 0; i < 3; ++i) {
        uint32_t xy = (static_cast<uint32_t>(static_cast<uint16_t>(verts[i].y_q12_4)) << 16) |
                      static_cast<uint32_t>(static_cast<uint16_t>(verts[i].x_q12_4));
        cmd.push_back(xy);
        cmd.push_back(verts[i].z16);
        cmd.push_back(verts[i].rgb565);
    }
}

inline void emit_swap_fb(std::vector<uint32_t>& cmd) {
    cmd.push_back(static_cast<uint32_t>(Opcode::kSwapFb) << 24);
}

class GoldenRasterizer {
public:
    explicit GoldenRasterizer(const Config& cfg)
        : cfg_(cfg),
          fb_(cfg.width * cfg.height, 0),
          zb_(cfg.width * cfg.height, kDepthEmpty),
          cov_(cfg.width * cfg.height, 0) {}

    bool execute_stream(const std::vector<uint32_t>& words) {
        size_t pc = 0;
        while (pc < words.size()) {
            uint32_t hdr = words[pc++];
            uint8_t op = static_cast<uint8_t>((hdr >> 24) & 0xFF);
            switch (static_cast<Opcode>(op)) {
                case Opcode::kClearFb:
                    clear_fb(static_cast<uint16_t>(hdr & 0xFFFF));
                    break;
                case Opcode::kClearZb:
                    clear_zb(static_cast<uint16_t>(hdr & 0xFFFF));
                    break;
                case Opcode::kDrawTri: {
                    if (pc + 9 > words.size()) {
                        error_ = true;
                        return false;
                    }
                    Vertex v[3];
                    for (int i = 0; i < 3; ++i) {
                        uint32_t xy = words[pc++];
                        uint32_t z  = words[pc++];
                        uint32_t c  = words[pc++];
                        v[i].x_q12_4 = static_cast<int16_t>(xy & 0xFFFF);
                        v[i].y_q12_4 = static_cast<int16_t>((xy >> 16) & 0xFFFF);
                        v[i].z16     = static_cast<uint16_t>(z & 0xFFFF);
                        v[i].rgb565  = static_cast<uint16_t>(c & 0xFFFF);
                    }
                    draw_triangle(v[0], v[1], v[2]);
                    break;
                }
                case Opcode::kSwapFb:
                    ++swap_count_;
                    break;
                default:
                    error_ = true;
                    return false;
            }
        }
        return true;
    }

    void clear_fb(uint16_t rgb565) {
        std::fill(fb_.begin(), fb_.end(), rgb565);
        std::fill(cov_.begin(), cov_.end(), 0);
    }

    void clear_zb(uint16_t z_val = kDepthEmpty) {
        std::fill(zb_.begin(), zb_.end(), z_val);
    }

    void draw_triangle(const Vertex& v0, const Vertex& v1, const Vertex& v2) {
        const uint32_t tid = tri_count_++;

        const int64_t x0 = v0.x_q12_4, y0 = v0.y_q12_4;
        const int64_t x1 = v1.x_q12_4, y1 = v1.y_q12_4;
        const int64_t x2 = v2.x_q12_4, y2 = v2.y_q12_4;

        // Signed 2*Area in Q12.4^2 (35-bit signed safe)
        const int64_t area2 = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
        if (area2 <= 0) {
            return;  // Degenerate or back-facing
        }

        // Edge deltas: e0=(v1->v2), e1=(v2->v0), e2=(v0->v1)
        const int64_t dx0 = x2 - x1, dy0 = y2 - y1;
        const int64_t dx1 = x0 - x2, dy1 = y0 - y2;
        const int64_t dx2 = x1 - x0, dy2 = y1 - y0;

        const bool tl0 = is_top_left_edge(dx0, dy0);
        const bool tl1 = is_top_left_edge(dx1, dy1);
        const bool tl2 = is_top_left_edge(dx2, dy2);

        const int64_t bias0 = (cfg_.bug_no_topleft || tl0) ? 0 : -1;
        const int64_t bias1 = (cfg_.bug_no_topleft || tl1) ? 0 : -1;
        const int64_t bias2 = (cfg_.bug_no_topleft || tl2) ? 0 : -1;
        const uint8_t tl_mask = static_cast<uint8_t>((tl0 ? 1 : 0) | (tl1 ? 2 : 0) | (tl2 ? 4 : 0));

        // Bounding box in integer pixel coordinates, clamped to screen
        auto floor_div16 = [](int64_t val) -> int {
            return static_cast<int>(val >= 0 ? (val >> kSubpixelBits)
                                             : -((-val + kSubpixelScale - 1) >> kSubpixelBits));
        };
        auto ceil_div16 = [](int64_t val) -> int {
            return static_cast<int>(val >= 0 ? ((val + kSubpixelScale - 1) >> kSubpixelBits)
                                             : -((-val) >> kSubpixelBits));
        };

        int min_x = std::max(0, floor_div16(std::min({x0, x1, x2})));
        int max_x = std::min(cfg_.width - 1, ceil_div16(std::max({x0, x1, x2})));
        int min_y = std::max(0, floor_div16(std::min({y0, y1, y2})));
        int max_y = std::min(cfg_.height - 1, ceil_div16(std::max({y0, y1, y2})));

        if (min_x > max_x || min_y > max_y) {
            return;
        }

        // Clamp vertex Z into valid range [0, 65534]
        const uint64_t z0 = std::min<uint16_t>(v0.z16, kDepthMaxValid);
        const uint64_t z1 = std::min<uint16_t>(v1.z16, kDepthMaxValid);
        const uint64_t z2 = std::min<uint16_t>(v2.z16, kDepthMaxValid);

        for (int py = min_y; py <= max_y; ++py) {
            const int64_t sy = (static_cast<int64_t>(py) << kSubpixelBits) + kPixelCenterOffset;
            for (int px = min_x; px <= max_x; ++px) {
                ++candidate_pixels_;
                const int64_t sx = (static_cast<int64_t>(px) << kSubpixelBits) + kPixelCenterOffset;

                const int64_t e0 = (sy - y1) * dx0 - (sx - x1) * dy0;
                const int64_t e1 = (sy - y2) * dx1 - (sx - x2) * dy1;
                const int64_t e2 = (sy - y0) * dx2 - (sx - x0) * dy2;

                const bool covered = (e0 + bias0 >= 0) && (e1 + bias1 >= 0) && (e2 + bias2 >= 0);
                const size_t idx = static_cast<size_t>(py * cfg_.width + px);
                const uint16_t z_old = zb_[idx];
                uint16_t z_new = kDepthEmpty;
                bool z_pass = false;
                uint16_t color_written = fb_[idx];

                if (covered) {
                    ++cov_[idx];
                    // Exact integer barycentric depth interpolation (e0,e1,e2 >= 0, sum == area2)
                    const uint64_t num = static_cast<uint64_t>(e0) * z0 +
                                         static_cast<uint64_t>(e1) * z1 +
                                         static_cast<uint64_t>(e2) * z2;
                    z_new = static_cast<uint16_t>(
                        std::min<uint64_t>(num / static_cast<uint64_t>(area2), kDepthMaxValid));

                    if (z_new < z_old) {
                        z_pass = true;
                        zb_[idx] = z_new;
                        // Bit-exact integer barycentric Gouraud RGB565 interpolation
                        const uint64_t r0 = (v0.rgb565 >> 11) & 0x1Fu;
                        const uint64_t g0 = (v0.rgb565 >> 5)  & 0x3Fu;
                        const uint64_t b0 =  v0.rgb565        & 0x1Fu;
                        const uint64_t r1 = (v1.rgb565 >> 11) & 0x1Fu;
                        const uint64_t g1 = (v1.rgb565 >> 5)  & 0x3Fu;
                        const uint64_t b1 =  v1.rgb565        & 0x1Fu;
                        const uint64_t r2 = (v2.rgb565 >> 11) & 0x1Fu;
                        const uint64_t g2 = (v2.rgb565 >> 5)  & 0x3Fu;
                        const uint64_t b2 =  v2.rgb565        & 0x1Fu;

                        const uint64_t u_area2 = static_cast<uint64_t>(area2);
                        const uint16_t r_out = static_cast<uint16_t>(
                            (static_cast<uint64_t>(e0) * r0 +
                             static_cast<uint64_t>(e1) * r1 +
                             static_cast<uint64_t>(e2) * r2) / u_area2);
                        const uint16_t g_out = static_cast<uint16_t>(
                            (static_cast<uint64_t>(e0) * g0 +
                             static_cast<uint64_t>(e1) * g1 +
                             static_cast<uint64_t>(e2) * g2) / u_area2);
                        const uint16_t b_out = static_cast<uint16_t>(
                            (static_cast<uint64_t>(e0) * b0 +
                             static_cast<uint64_t>(e1) * b1 +
                             static_cast<uint64_t>(e2) * b2) / u_area2);
                        const uint16_t shaded_rgb = static_cast<uint16_t>(
                            ((r_out & 0x1Fu) << 11) | ((g_out & 0x3Fu) << 5) | (b_out & 0x1Fu));

                        fb_[idx] = shaded_rgb;
                        color_written = shaded_rgb;
                        ++passed_fragments_;
                    }
                }

                if (cfg_.trace_enable && px == cfg_.trace_x && py == cfg_.trace_y) {
                    traces_.push_back(TraceRecord{
                        tid, area2, e0, e1, e2, tl_mask, covered, z_old, z_new, z_pass, color_written
                    });
                }
            }
        }
    }

    // Output helpers
    bool write_color_ppm(const std::string& path) const {
        std::ofstream f(path, std::ios::binary);
        if (!f) return false;
        f << "P6\n" << cfg_.width << " " << cfg_.height << "\n255\n";
        for (uint16_t c : fb_) {
            uint8_t r, g, b;
            unpack_rgb565(c, r, g, b);
            f.put(static_cast<char>(r));
            f.put(static_cast<char>(g));
            f.put(static_cast<char>(b));
        }
        return true;
    }

    // Coverage heatmap: 0=black, 1=green, >=2=bright red (double-draw alert)
    bool write_coverage_ppm(const std::string& path) const {
        std::ofstream f(path, std::ios::binary);
        if (!f) return false;
        f << "P6\n" << cfg_.width << " " << cfg_.height << "\n255\n";
        for (uint16_t cnt : cov_) {
            uint8_t r = 0, g = 0, b = 0;
            if (cnt == 1) {
                g = 200;
            } else if (cnt >= 2) {
                r = 255;
            }
            f.put(static_cast<char>(r));
            f.put(static_cast<char>(g));
            f.put(static_cast<char>(b));
        }
        return true;
    }

    bool write_raw_buffers(const std::string& prefix) const {
        auto dump = [](const std::string& path, const std::vector<uint16_t>& buf) {
            std::ofstream f(path, std::ios::binary);
            if (!f) return false;
            f.write(reinterpret_cast<const char*>(buf.data()),
                    static_cast<std::streamsize>(buf.size() * sizeof(uint16_t)));
            return true;
        };
        return dump(prefix + ".fb.bin", fb_) &&
               dump(prefix + ".zb.bin", zb_) &&
               dump(prefix + ".cov.bin", cov_);
    }

    void print_traces(std::ostream& os = std::cout) const {
        os << "=== Pixel Trace (" << cfg_.trace_x << ", " << cfg_.trace_y << ")"
           << (cfg_.bug_no_topleft ? " [FAULT: NO TOP-LEFT]" : " [TOP-LEFT OK]")
           << " ===\n";
        if (traces_.empty()) {
            os << "  (no triangle bounding box touched this pixel)\n";
            return;
        }
        for (const auto& t : traces_) {
            os << "  tri=" << t.tri_id
               << " area2=" << t.area2
               << " E=(" << t.e0 << "," << t.e1 << "," << t.e2 << ")"
               << " tl_mask=0b" << ((t.top_left_mask >> 2) & 1)
               << ((t.top_left_mask >> 1) & 1) << (t.top_left_mask & 1)
               << " covered=" << (t.covered ? "YES" : "NO ")
               << " Z=(" << t.z_old << " -> " << t.z_new << ")"
               << " z_pass=" << (t.z_pass ? "YES" : "NO ")
               << " rgb565=0x" << std::hex << t.rgb565_written << std::dec << "\n";
        }
    }

    const std::vector<uint16_t>& fb() const { return fb_; }
    const std::vector<uint16_t>& zb() const { return zb_; }
    const std::vector<uint16_t>& cov() const { return cov_; }
    const std::vector<TraceRecord>& traces() const { return traces_; }
    bool has_error() const { return error_; }
    uint64_t candidate_pixels() const { return candidate_pixels_; }
    uint64_t passed_fragments() const { return passed_fragments_; }
    uint32_t swap_count() const { return swap_count_; }

private:
    Config cfg_;
    std::vector<uint16_t> fb_;
    std::vector<uint16_t> zb_;
    std::vector<uint16_t> cov_;
    std::vector<TraceRecord> traces_;
    uint32_t tri_count_ = 0;
    uint32_t swap_count_ = 0;
    uint64_t candidate_pixels_ = 0;
    uint64_t passed_fragments_ = 0;
    bool error_ = false;
};

}  // namespace openraster
