#pragma once

#include "rasterizer.hpp"

#include <cmath>
#include <cstdint>
#include <vector>

namespace openraster {

struct Vec3 {
    float x, y, z;
};

inline Vec3 operator-(const Vec3& a, const Vec3& b) {
    return {a.x - b.x, a.y - b.y, a.z - b.z};
}

inline Vec3 cross(const Vec3& a, const Vec3& b) {
    return {a.y * b.z - a.z * b.y,
            a.z * b.x - a.x * b.z,
            a.x * b.y - a.y * b.x};
}

inline float dot(const Vec3& a, const Vec3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3 normalize(const Vec3& v) {
    float len = std::sqrt(dot(v, v));
    if (len < 1e-6f) return {0.0f, 0.0f, 1.0f};
    return {v.x / len, v.y / len, v.z / len};
}

inline Vec3 rotate_xyz(const Vec3& p, float rx, float ry) {
    // Rotate around Y then X
    float cy = std::cos(ry), sy = std::sin(ry);
    float x1 = p.x * cy + p.z * sy;
    float z1 = -p.x * sy + p.z * cy;
    float cx = std::cos(rx), sx = std::sin(rx);
    float y2 = p.y * cx - z1 * sx;
    float z2 = p.y * sx + z1 * cx;
    return {x1, y2, z2};
}

// Host-side projection with near-plane guard and Q12.4 quantization
inline bool project_vertex(const Vec3& world, int width, int height,
                           uint16_t color, Vertex& out) {
    const float cam_z = world.z + 3.2f;  // Camera at z = -3.2 looking toward +Z
    if (cam_z < 0.5f || cam_z > 10.0f) {
        return false;  // Near/far clip
    }
    const float fov_scale = 1.6f;
    const float ndc_x = (world.x * fov_scale) / cam_z;
    const float ndc_y = (world.y * fov_scale) / cam_z;

    const float sx = (ndc_x * 0.5f + 0.5f) * static_cast<float>(width);
    const float sy = (-ndc_y * 0.5f + 0.5f) * static_cast<float>(height);

    // Guard Q12.4 range [-2048, 2047]
    if (sx < -1024.0f || sx > 1024.0f || sy < -1024.0f || sy > 1024.0f) {
        return false;
    }

    const float z_norm = (cam_z - 0.5f) / 9.5f;  // [0, 1]
    const int z_int = static_cast<int>(z_norm * static_cast<float>(kDepthMaxValid));

    out.x_q12_4 = static_cast<int16_t>(std::lround(sx * kSubpixelScale));
    out.y_q12_4 = static_cast<int16_t>(std::lround(sy * kSubpixelScale));
    out.z16     = static_cast<uint16_t>(std::clamp(z_int, 0, static_cast<int>(kDepthMaxValid)));
    out.rgb565  = color;
    return true;
}

}  // namespace openraster
