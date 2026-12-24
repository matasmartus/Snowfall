// Draws the same triangles as the graphics card would, on the processor. Used when Direct3D is
// unavailable. Output is premultiplied BGRA. Each function mirrors one in the shader.
#pragma once
#include "sim.hpp"

struct Vertex { float x, y, u, v, a, b, c, d; };
struct Run { bool erase; size_t start, count; };
struct Mip { int w, h; std::vector<uint32_t> px; };

namespace soft {
struct C4 { float r, g, b, a; };
inline float frac(float x) { return x - std::floor(x); }
inline float sat(float x) { return clampf(x, 0, 1); }
inline float step(float a, float b, float x) { float t = sat((x - a) / (b - a)); return t * t * (3 - 2 * t); }
inline float mix(float a, float b, float t) { return a + (b - a) * t; }
inline C4 mix(C4 a, C4 b, float t) { return {mix(a.r, b.r, t), mix(a.g, b.g, t), mix(a.b, b.b, t), 1}; }
inline float hash(float x, float y) { x = frac(x * 123.34f); y = frac(y * 456.21f); float d = x * (x + 45.32f) + y * (y + 45.32f); return frac((x + d) * (y + d)); }
inline float noise(float x, float y) {
    float i = std::floor(x), j = std::floor(y), f = x - i, g = y - j; f = f * f * (3 - 2 * f); g = g * g * (3 - 2 * g);
    return mix(mix(hash(i, j), hash(i + 1, j), f), mix(hash(i, j + 1), hash(i + 1, j + 1), f), g);
}
inline C4 drift(const Vertex& i) {
    float t = i.a, y = i.v + (noise(i.u * 0.22f + 7, 7) - 0.5f) * std::min(3.f, t * 0.2f);
    float cover = step(0, 1.6f, y) * (1 - step(t - 1.6f, t, y)) * sat(t / 2), lo = std::min(t * 0.5f, t - 0.01f);
    float shadow = i.b * (1 - cover) * step(lo, t, y) * (1 - step(t - 1, t + 6, y)) * 0.22f * sat(t / 5);
    if (cover + shadow <= 0.002f) return {0, 0, 0, 0};
    float k = sat(y / std::max(t, 1.f)), grain = noise(i.u * 0.55f, i.v * 0.55f) * 0.6f + noise(i.u * 0.13f, i.v * 0.13f) * 0.4f;
    C4 c = mix(C4{1, 1, 1, 1}, C4{0.77f, 0.85f, 0.96f, 1}, step(0.15f, 1, k * (0.75f + 0.45f * grain)));
    c = mix(c, C4{0.62f, 0.73f, 0.90f, 1}, step(t - 7, t, y) * 0.55f * i.b);
    float gl = hash(std::floor(i.u * 0.8f), std::floor(i.v * 0.8f)) >= 0.993f ? 0.2f : 0;
    return {sat(c.r + gl) * cover + 0.05f * shadow, sat(c.g + gl) * cover + 0.10f * shadow, sat(c.b + gl) * cover + 0.25f * shadow, cover + shadow};
}
inline C4 dots(const Vertex& i) {
    float d = std::hypot(i.u, i.v); if (d >= 1) return {0, 0, 0, 0};
    bool clump = i.d > 1.5f; float al = (clump ? 1 - step(0.72f, 1, d) : 1 - step(0.35f, 1, d)) * i.a;
    C4 c = clump ? mix(C4{1, 1, 1, 1}, C4{0.70f, 0.79f, 0.92f, 1}, step(0.3f, 1, d + i.v * 0.35f)) : mix(C4{1, 1, 1, 1}, C4{0.50f, 0.63f, 0.84f, 1}, step(0.15f, 0.8f, d));
    return {c.r * al, c.g * al, c.b * al, al};
}
inline C4 ball(const Vertex& i) {
    float d = std::hypot(i.u, i.v); if (d >= 1.04f) return {0, 0, 0, 0};
    float px = 1.2f / i.c, cs = std::cos(i.b), sn = std::sin(i.b), qx = cs * i.u + sn * i.v, qy = -sn * i.u + cs * i.v;
    float lump = noise(qx * 3.2f + 20, qy * 3.2f + 20) * 0.6f + noise(qx * 8 + 50, qy * 8 + 50) * 0.4f;
    float al = (1 - step(1 - px * 1.6f, 1, d + (lump - 0.5f) * 0.05f)) * i.a, lit = sat(std::hypot(i.u + 0.35f, i.v + 0.45f) / 1.45f);
    C4 c = mix(C4{1, 1, 1, 1}, C4{0.62f, 0.73f, 0.90f, 1}, step(0.25f, 1, lit + (lump - 0.5f) * 0.22f));
    c = mix(c, C4{0.55f, 0.66f, 0.85f, 1}, step(0.86f, 1, d) * 0.6f);
    return {c.r * al, c.g * al, c.b * al, al};
}
inline C4 sample(const Mip& m, const Vertex& i) {
    float x = i.u * m.w - 0.5f, y = i.v * m.h - 0.5f; int x0 = (int)std::floor(x), y0 = (int)std::floor(y); float fx = x - x0, fy = y - y0, o[4] = {};
    for (int k = 0; k < 4; k++) {
        int px = std::clamp(x0 + (k & 1), 0, m.w - 1), py = std::clamp(y0 + (k >> 1), 0, m.h - 1); uint32_t v = m.px[py * m.w + px];
        float w = (k & 1 ? fx : 1 - fx) * (k >> 1 ? fy : 1 - fy) / 255 * i.a;
        for (int c = 0; c < 4; c++) o[c] += (v >> (c * 8) & 255) * w;
    }
    return {o[0], o[1], o[2], o[3]};
}
inline void blend(uint32_t& dst, const C4& s) {
    float k = 1 - s.a; auto ch = [&](int sh, float v) { return (uint32_t)std::min(255.f, v * 255 + (dst >> sh & 255) * k + 0.5f) << sh; };
    dst = ch(0, s.b) | ch(8, s.g) | ch(16, s.r) | ch(24, s.a);
}

inline void triangle(const Vertex* t, const std::vector<Mip>& mips, uint32_t* out, int W, int H, const Rect& area) {
    float S = W / area.w(), X[3], Y[3];
    for (int k = 0; k < 3; k++) { X[k] = (t[k].x - area.x0) * S; Y[k] = (t[k].y - area.y0) * S; }
    float det = (X[1] - X[0]) * (Y[2] - Y[0]) - (X[2] - X[0]) * (Y[1] - Y[0]); if (std::fabs(det) < 1e-6f) return;
    int x0 = std::max(0, (int)std::floor(std::min({X[0], X[1], X[2]}))), x1 = std::min(W - 1, (int)std::ceil(std::max({X[0], X[1], X[2]})));
    int y0 = std::max(0, (int)std::floor(std::min({Y[0], Y[1], Y[2]}))), y1 = std::min(H - 1, (int)std::ceil(std::max({Y[0], Y[1], Y[2]})));
    if (x0 > x1 || y0 > y1) return;
    float sg = det > 0 ? 1.f : -1.f; float A[3], B[3], C[3]; bool incl[3];
    for (int k = 0; k < 3; k++) {            // edge opposite corner k; shared edges belong to one side only
        int i = (k + 1) % 3, j = (k + 2) % 3;
        A[k] = (Y[i] - Y[j]) * sg; B[k] = (X[j] - X[i]) * sg; C[k] = -(A[k] * X[i] + B[k] * Y[i]); incl[k] = A[k] > 0 || (A[k] == 0 && B[k] > 0);
    }
    float inv = 1 / std::fabs(det); int kind = int(t[0].d + 0.5f); const Mip* mip = &mips[0];
    if (kind == 4) {
        float uvArea = std::fabs((t[1].u - t[0].u) * (t[2].v - t[0].v) - (t[2].u - t[0].u) * (t[1].v - t[0].v)) * mips[0].w * mips[0].h;
        mip = &mips[std::clamp((int)std::lround(0.5f * std::log2(std::max(1.f, uvArea * inv))), 0, (int)mips.size() - 1)];
    }
    for (int y = y0; y <= y1; y++) for (int x = x0; x <= x1; x++) {
        float w[3]; bool in = true;
        for (int k = 0; k < 3 && in; k++) { w[k] = A[k] * (x + 0.5f) + B[k] * (y + 0.5f) + C[k]; in = w[k] > 0 || (w[k] == 0 && incl[k]); }
        if (!in) continue;
        float p = w[0] * inv, q = w[1] * inv, r = 1 - p - q; Vertex i = t[0];
        i.u = t[0].u * p + t[1].u * q + t[2].u * r; i.v = t[0].v * p + t[1].v * q + t[2].v * r;
        if (kind == 0) i.a = t[0].a * p + t[1].a * q + t[2].a * r;
        C4 c = kind == 4 ? sample(*mip, i) : kind == 3 ? ball(i) : kind ? dots(i) : drift(i);
        if (c.a > 0.002f) blend(out[y * W + x], c);
    }
}
inline void wipe(const Vertex* q, uint32_t* out, int W, int H, const Rect& area) {
    float S = W / area.w(), l = (q[0].x - area.x0) * S, t = (q[0].y - area.y0) * S, r = (q[4].x - area.x0) * S, b = (q[4].y - area.y0) * S, R = q[0].c * S;
    int x0 = std::clamp((int)std::lround(l), 0, W), x1 = std::clamp((int)std::lround(r), 0, W);
    for (int y = std::max(0, (int)std::lround(t)); y < std::min(H, (int)std::lround(b)); y++) {
        float dy = std::max({t + R - (y + 0.5f), (y + 0.5f) - (b - R), 0.f});
        int in = dy > 0 ? (int)std::lround(R - std::sqrt(std::max(0.f, R * R - dy * dy))) : 0, a = x0 + (x0 ? in : 0), z = x1 - (x1 < W ? in : 0);
        if (z > a) memset(out + y * W + a, 0, (z - a) * 4);
    }
}
inline void draw(const std::vector<Vertex>& v, const std::vector<Run>& runs, const std::vector<Mip>& mips, uint32_t* out, int W, int H, const Rect& area) {
    memset(out, 0, size_t(W) * H * 4);
    for (auto& r : runs) {
        if (r.erase) for (size_t i = 0; i < r.count; i += 6) wipe(&v[r.start + i], out, W, H, area);
        else for (size_t i = 0; i < r.count; i += 3) triangle(&v[r.start + i], mips, out, W, H, area);
    }
}
}  // namespace soft
