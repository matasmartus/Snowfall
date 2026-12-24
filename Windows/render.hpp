// Direct3D 11 drawing, matching Sources/Renderer.swift.
#pragma once
#include "sim.hpp"
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dcomp.h>
#include <dxgi1_3.h>
#include <string>
#include <cstring>
#include "soft.hpp"

template <class T> struct Com {
    T* p = nullptr;
    Com() = default; Com(const Com&) = delete; Com& operator=(const Com&) = delete;
    Com(Com&& o) noexcept : p(o.p) { o.p = nullptr; }
    Com& operator=(Com&& o) noexcept { reset(); p = o.p; o.p = nullptr; return *this; }
    ~Com() { reset(); }
    void reset() { if (p) { p->Release(); p = nullptr; } }
    T** put() { reset(); return &p; }
    T* operator->() const { return p; }
    explicit operator bool() const { return p; }
};

static const char* kShader = R"(
cbuffer U : register(b0) { float2 origin; float2 size; };
Texture2D art : register(t0); SamplerState smp : register(s0);
struct O { float4 p : SV_POSITION; float2 uv : TEXCOORD0; float4 a : TEXCOORD1; };
O vs(float2 pos : POSITION, float2 uv : TEXCOORD0, float4 a : TEXCOORD1) {
    O o; float2 q = (pos - origin) / size;
    o.p = float4(q.x * 2 - 1, 1 - q.y * 2, 0, 1); o.uv = uv; o.a = a; return o;
}
float hash(float2 p) { p = frac(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return frac(p.x * p.y); }
float noise(float2 p) {
    float2 i = floor(p), f = frac(p); f = f * f * (3 - 2 * f);
    return lerp(lerp(hash(i), hash(i + float2(1,0)), f.x), lerp(hash(i + float2(0,1)), hash(i + float2(1,1)), f.x), f.y);
}
float4 drift(O i) {
    float t = i.a.x, y = i.uv.y + (noise(i.uv * float2(0.22, 0) + 7) - 0.5) * min(3.0, t * 0.2);
    float cover = smoothstep(0.0, 1.6, y) * (1 - smoothstep(t - 1.6, t, y)) * saturate(t / 2);
    float k = saturate(y / max(t, 1.0));
    float grain = noise(i.uv * 0.55) * 0.6 + noise(i.uv * 0.13) * 0.4;
    float3 c = lerp(float3(1,1,1), float3(0.77, 0.85, 0.96), smoothstep(0.15, 1.0, k * (0.75 + 0.45 * grain)));
    c = lerp(c, float3(0.62, 0.73, 0.90), smoothstep(t - 7.0, t, y) * 0.55 * i.a.y);
    c += step(0.993, hash(floor(i.uv * 0.8))) * 0.2;
    float lo = min(t * 0.5, t - 0.01);
    float shadow = i.a.y * (1 - cover) * smoothstep(lo, t, y) * (1 - smoothstep(t - 1.0, t + 6.0, y)) * 0.22 * saturate(t / 5);
    return float4(saturate(c) * cover + float3(0.05, 0.10, 0.25) * shadow, cover + shadow);
}
float4 dots(O i) {
    float d = length(i.uv); bool clump = i.a.w > 1.5;
    float body = clump ? 1 - smoothstep(0.72, 1.0, d) : 1 - smoothstep(0.35, 1.0, d);
    float3 c = clump ? lerp(float3(1,1,1), float3(0.70, 0.79, 0.92), smoothstep(0.3, 1.0, d + i.uv.y * 0.35))
                     : lerp(float3(1,1,1), float3(0.50, 0.63, 0.84), smoothstep(0.15, 0.8, d));
    float al = body * i.a.x; return float4(c * al, al);
}
float4 ball(O i) {
    float d = length(i.uv), px = 1.2 / i.a.z, cs = cos(i.a.y), sn = sin(i.a.y);
    float2 q = float2(cs * i.uv.x + sn * i.uv.y, -sn * i.uv.x + cs * i.uv.y);
    float lump = noise(q * 3.2 + 20) * 0.6 + noise(q * 8.0 + 50) * 0.4;
    float al = (1 - smoothstep(1 - px * 1.6, 1.0, d + (lump - 0.5) * 0.05)) * i.a.x;
    float lit = saturate(length(i.uv - float2(-0.35, -0.45)) / 1.45);
    float3 c = lerp(float3(1,1,1), float3(0.62, 0.73, 0.90), smoothstep(0.25, 1.0, lit + (lump - 0.5) * 0.22));
    c = lerp(c, float3(0.55, 0.66, 0.85), smoothstep(0.86, 1.0, d) * 0.6);
    return float4(c * al, al);
}
float4 fs(O i) : SV_TARGET {
    float4 pic = art.Sample(smp, i.uv) * i.a.x;
    if (i.a.w > 3.5) return pic;
    if (i.a.w > 2.5) return ball(i);
    if (i.a.w > 0.5) return dots(i);
    return drift(i);
}
float4 er(O i) : SV_TARGET {
    float2 h = i.a.xy * 0.5, q = abs(i.uv - h) - h + i.a.z;
    float d = length(max(q, 0)) + min(max(q.x, q.y), 0) - i.a.z;
    return float4(0, 0, 0, 1 - smoothstep(-0.5, 0.5, d));
}
)";


enum Sprite { S_PLOW, S_WHEEL, S_GLOW, S_HAT, S_FACE, S_SCARF, S_BUTTONS, S_ARM, S_BEAM, S_SCRAPER };
static const float kCell[][4] = {{0, 0, 800, 480}, {820, 0, 160, 160}, {820, 170, 200, 200}, {0, 500, 260, 220}, {270, 500, 280, 220},
                                 {560, 500, 280, 190}, {850, 500, 80, 200}, {0, 740, 260, 160}, {280, 740, 400, 160}, {740, 740, 270, 440}};
constexpr int kAtlasW = 1024, kAtlasH = 1280;

struct ScraperPose { bool visible = true; float x = 0, y = 0, tilt = 0; };

class Renderer {
public:
    Com<ID3D11Device> dev; Com<ID3D11DeviceContext> ctx;
    std::string error;
    std::vector<Mip> mips;
    bool soft = false;                       // no usable Direct3D: draw on the processor

    void init(const std::vector<uint32_t>& art, bool forceSoft) {
        // Artwork with smaller copies, so it stays smooth when drawn small.
        mips.push_back({kAtlasW, kAtlasH, art});
        for (int l = 1; l < 5; l++) {
            const Mip& s = mips.back(); Mip d{s.w / 2, s.h / 2, {}}; d.px.resize(d.w * d.h);
            for (int y = 0; y < d.h; y++) for (int x = 0; x < d.w; x++) {
                uint32_t out = 0;
                for (int c = 0; c < 32; c += 8) {
                    uint32_t sum = 0; for (int k = 0; k < 4; k++) sum += s.px[(y * 2 + k / 2) * s.w + x * 2 + k % 2] >> c & 255;
                    out |= (sum + 2) / 4 << c;
                }
                d.px[y * d.w + x] = out;
            }
            mips.push_back(std::move(d));
        }
        soft = forceSoft || !initCard();
    }
    void drawSoft(void* bgra, int pw, int ph, const Rect& area) { soft::draw(verts, runs, mips, (uint32_t*)bgra, pw, ph, area); }

    bool compileShaders(Com<ID3DBlob>& v, Com<ID3DBlob>& f, Com<ID3DBlob>& e) {
        HMODULE lib = LoadLibraryExW(L"d3dcompiler_47.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        auto compile = lib ? (pD3DCompile)(void*)GetProcAddress(lib, "D3DCompile") : nullptr;
        if (!compile) return fail("d3dcompiler_47.dll is missing", 0);
        Com<ID3DBlob> msg;
        auto build = [&](const char* entry, const char* model, Com<ID3DBlob>& out) {
            HRESULT r = compile(kShader, strlen(kShader), nullptr, nullptr, nullptr, entry, model, D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, out.put(), msg.put());
            if (FAILED(r)) fail(msg ? (const char*)msg->GetBufferPointer() : "shader", r);
            return SUCCEEDED(r);
        };
        return build("vs", "vs_4_0", v) && build("fs", "ps_4_0", f) && build("er", "ps_4_0", e);
    }

    bool initCard() {
        D3D_FEATURE_LEVEL want[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0}, got;
        HRESULT hr = E_FAIL;
        for (auto type : {D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP}) {
            hr = D3D11CreateDevice(nullptr, type, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, want, 3, D3D11_SDK_VERSION, dev.put(), &got, ctx.put());
            if (SUCCEEDED(hr)) break;
        }
        if (FAILED(hr)) return fail("Direct3D 11 isn't available", hr);
        Com<ID3DBlob> v, f, e;
        if (!compileShaders(v, f, e)) return false;
        dev->CreateVertexShader(v->GetBufferPointer(), v->GetBufferSize(), nullptr, vs.put());
        dev->CreatePixelShader(f->GetBufferPointer(), f->GetBufferSize(), nullptr, snow.put());
        dev->CreatePixelShader(e->GetBufferPointer(), e->GetBufferSize(), nullptr, mask.put());
        D3D11_INPUT_ELEMENT_DESC il[] = {{"POSITION", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
                                         {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 8, D3D11_INPUT_PER_VERTEX_DATA, 0},
                                         {"TEXCOORD", 1, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 16, D3D11_INPUT_PER_VERTEX_DATA, 0}};
        hr = dev->CreateInputLayout(il, 3, v->GetBufferPointer(), v->GetBufferSize(), layout.put());
        if (FAILED(hr)) return fail("input layout", hr);
        for (int i = 0; i < 2; i++) {
            D3D11_BLEND_DESC b{}; auto& t = b.RenderTarget[0];
            t.BlendEnable = TRUE; t.SrcBlend = t.SrcBlendAlpha = i ? D3D11_BLEND_ZERO : D3D11_BLEND_ONE;
            t.DestBlend = t.DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA; t.BlendOp = t.BlendOpAlpha = D3D11_BLEND_OP_ADD;
            t.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
            dev->CreateBlendState(&b, blend[i].put());
        }
        D3D11_RASTERIZER_DESC rd{}; rd.FillMode = D3D11_FILL_SOLID; rd.CullMode = D3D11_CULL_NONE; rd.DepthClipEnable = TRUE;
        dev->CreateRasterizerState(&rd, raster.put());
        D3D11_BUFFER_DESC cd{16, D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER, 0, 0, 0};
        dev->CreateBuffer(&cd, nullptr, cb.put());
        D3D11_SAMPLER_DESC sd{}; sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR; sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP; sd.MaxLOD = D3D11_FLOAT32_MAX;
        dev->CreateSamplerState(&sd, sampler.put());
        std::vector<D3D11_SUBRESOURCE_DATA> data;
        for (size_t l = 0; l < mips.size(); l++) data.push_back({mips[l].px.data(), (UINT)mips[l].w * 4, 0});
        D3D11_TEXTURE2D_DESC td{}; td.Width = kAtlasW; td.Height = kAtlasH; td.MipLevels = (UINT)mips.size(); td.ArraySize = 1;
        td.Format = DXGI_FORMAT_R8G8B8A8_UNORM; td.SampleDesc.Count = 1; td.Usage = D3D11_USAGE_IMMUTABLE; td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        Com<ID3D11Texture2D> tex; hr = dev->CreateTexture2D(&td, data.data(), tex.put());
        if (SUCCEEDED(hr)) hr = dev->CreateShaderResourceView(tex.p, nullptr, artView.put());
        return SUCCEEDED(hr) || fail("artwork", hr);
    }

    void build(const Sim& sim, const ScraperPose& sc) {
        verts.clear(); runs.clear();
        for (auto w = sim.windows.rbegin(); w != sim.windows.rend(); ++w) {
            const Rect& f = w->frame;
            if (!runs.empty()) { size_t s = verts.size(); quad(f.x0, f.y0, f.x1, f.y1, 0, 0, f.w(), f.h(), f.w(), f.h(), Pile::corner, 0); close(true, s); }
            auto it = sim.piles.find(w->id);
            if (it != sim.piles.end() && it->second->maxHeight() > 0.15f) drift(*it->second);
            occupants(w->id, sim);
        }
        for (auto& g : sim.grounds) { if (g->maxHeight() > 0.15f) drift(*g); occupants(g->id, sim); }
        size_t s = verts.size();
        if (sim.plow && !sim.plow->surface) plow(*sim.plow, sim);
        for (auto& k : sim.stacks) if (!k.surface) stack(k, sim);
        for (auto& m : sim.missiles) round(m.x, m.y, m.r, 1, m.age * 9, m.r, 3);
        for (auto& f : sim.flakes) round(f.x, f.y, f.size + 0.8f, 0.55f + f.size * 0.14f, 0, 0, 1);
        for (auto& c : sim.clumps) round(c.x, c.y, c.radius(), std::min(1.f, c.life * 2.5f), 0, 0, 2);
        if (sc.visible) sprite(S_SCRAPER, sc.x + std::sin(sc.tilt) * 66, sc.y - std::cos(sc.tilt) * 66, 90, 146.67f, sc.tilt);
        close(false, s);
    }

    void draw(ID3D11RenderTargetView* rt, int pw, int ph, const Rect& area) {
        float clear[4] = {0, 0, 0, 0};
        ctx->OMSetRenderTargets(1, &rt, nullptr);
        ctx->ClearRenderTargetView(rt, clear);
        if (verts.empty()) return;
        UINT need = UINT(verts.size() * sizeof(Vertex));
        if (!vb || vbSize < need) {
            vbSize = need * 3 / 2;
            D3D11_BUFFER_DESC bd{vbSize, D3D11_USAGE_DYNAMIC, D3D11_BIND_VERTEX_BUFFER, D3D11_CPU_ACCESS_WRITE, 0, 0};
            if (FAILED(dev->CreateBuffer(&bd, nullptr, vb.put()))) return;
        }
        D3D11_MAPPED_SUBRESOURCE m;
        if (FAILED(ctx->Map(vb.p, 0, D3D11_MAP_WRITE_DISCARD, 0, &m))) return;
        memcpy(m.pData, verts.data(), need); ctx->Unmap(vb.p, 0);
        float u[4] = {area.x0, area.y0, area.w(), area.h()};
        ctx->UpdateSubresource(cb.p, 0, nullptr, u, 0, 0);
        D3D11_VIEWPORT vp{0, 0, (float)pw, (float)ph, 0, 1}; UINT stride = sizeof(Vertex), off = 0;
        ctx->RSSetViewports(1, &vp); ctx->RSSetState(raster.p);
        ctx->IASetInputLayout(layout.p); ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->IASetVertexBuffers(0, 1, &vb.p, &stride, &off);
        ctx->VSSetShader(vs.p, nullptr, 0); ctx->VSSetConstantBuffers(0, 1, &cb.p);
        ctx->PSSetShaderResources(0, 1, &artView.p); ctx->PSSetSamplers(0, 1, &sampler.p);
        for (auto& r : runs) {
            ctx->OMSetBlendState(blend[r.erase].p, nullptr, 0xffffffff);
            ctx->PSSetShader(r.erase ? mask.p : snow.p, nullptr, 0);
            ctx->Draw((UINT)r.count, (UINT)r.start);
        }
    }

private:
    Com<ID3D11VertexShader> vs; Com<ID3D11PixelShader> snow, mask; Com<ID3D11InputLayout> layout; Com<ID3D11BlendState> blend[2];
    Com<ID3D11RasterizerState> raster; Com<ID3D11Buffer> cb, vb; Com<ID3D11SamplerState> sampler; Com<ID3D11ShaderResourceView> artView;
    UINT vbSize = 0;
    std::vector<Vertex> verts; std::vector<Run> runs;

    bool fail(const char* what, HRESULT hr) { char b[32]; snprintf(b, 32, " (0x%08lx)", (unsigned long)hr); error = std::string(what) + b; return false; }
    void close(bool erase, size_t start) {
        size_t n = verts.size() - start; if (!n) return;
        if (!runs.empty() && runs.back().erase == erase) runs.back().count += n; else runs.push_back({erase, start, n});
    }
    void push(const Vertex (&p)[4]) { for (int i : {0, 1, 2, 1, 3, 2}) verts.push_back(p[i]); }
    void quad(float x0, float y0, float x1, float y1, float u0, float v0, float u1, float v1, float a, float b, float c, float d) {
        push({{x0, y0, u0, v0, a, b, c, d}, {x1, y0, u1, v0, a, b, c, d}, {x0, y1, u0, v1, a, b, c, d}, {x1, y1, u1, v1, a, b, c, d}});
    }
    void round(float x, float y, float r, float a, float b, float c, float d) { quad(x - r, y - r, x + r, y + r, -1, -1, 1, 1, a, b, c, d); }
    void sprite(Sprite s, float x, float y, float w, float h, float angle = 0, bool flip = false, float alpha = 1) {
        const float* c = kCell[s]; float cs = std::cos(angle), sn = std::sin(angle); Vertex q[4];
        for (int k = 0; k < 4; k++) {
            float i = k & 1 ? 1.f : -1.f, j = k & 2 ? 1.f : -1.f, dx = i * w / 2, dy = j * h / 2;
            q[k] = {x + dx * cs - dy * sn, y + dx * sn + dy * cs, (c[0] + c[2] / 2 * (1 + (flip ? -i : i))) / kAtlasW, (c[1] + c[3] / 2 * (1 + j)) / kAtlasH, alpha, 0, 0, 4};
        }
        push(q);
    }
    void drift(const Pile& p) {
        size_t start = verts.size(); float edge = p.ground ? 0.f : 1.f; Vertex pt{}, pb{};
        for (int i = 0; i < p.n(); i++) {
            auto s = p.span(i); float t = s.bottom - s.top + (p.ground ? 4 : 0), x = p.x(i), lx = i * Pile::col, a = p.h[i] < 0.05f ? 0 : t;
            Vertex ct{x, s.top - 2, lx, -2, a, edge, 0, 0}, cb_{x, s.top + t + 7, lx, t + 7, a, edge, 0, 0};
            if (i && (pt.a > 0 || a > 0)) push({pt, ct, pb, cb_});
            pt = ct; pb = cb_;
        }
        close(false, start);
    }
    void occupants(uint32_t id, const Sim& sim) {
        size_t s = verts.size();
        if (sim.plow && sim.plow->surface == id) plow(*sim.plow, sim);
        for (auto& k : sim.stacks) if (k.surface == id) stack(k, sim);
        close(false, s);
    }
    void stack(const Stack& s, const Sim& sim) {
        auto cy = s.centers(); float lean = s.wobble * std::sin(sim.time * 13), xs[3] = {};
        for (size_t i = 0; i < s.radii.size(); i++) {
            float r = s.radii[i]; xs[i] = s.x + lean * i * r * 0.8f;
            round(xs[i], cy[i], r, 1, s.radii.size() == 1 ? s.angle : i * 2.f, r, 3);
        }
        if (!s.snowman()) return;
        float mid = s.radii[1], R = s.radii[2];
        V2 m = s.foe ? *s.foe : (sim.cursor ? *sim.cursor : V2{s.x + 200, s.y});
        float dx = m.x - xs[2], dy = m.y - cy[2], d = std::max(1.f, std::hypot(dx, dy)); bool left = dx < 0;
        float wave = !s.foe && d < 170 ? 0.35f + std::sin(sim.time * 9) * 0.35f : 0, aw = mid * 1.45f, ah = aw * 160 / 260;
        bool windUp = s.foe && s.cool < 0.5f;
        float swing = windUp ? 0.95f * (1 - s.cool / 0.5f) : (s.throwing > 0 ? 0.95f - 1.4f * (1 - s.throwing / 0.35f) : 0), front = s.foe ? swing : wave;
        for (float side : {1.f, -1.f}) {
            float a = -side * ((side < 0) == left ? front : 0);
            sprite(S_ARM, xs[1] + side * mid * 0.8f + side * std::cos(a) * aw / 2, cy[1] - mid * 0.1f + side * std::sin(a) * aw / 2, aw, ah, a, side < 0);
        }
        if (windUp) {
            float up = swing + 0.2f, side = left ? -1.f : 1.f;
            round(xs[1] + side * (mid * 0.8f + std::cos(up) * mid * 1.4f), cy[1] - mid * 0.1f - std::sin(up) * mid * 1.4f, 6.5f, 1, 0, 6.5f, 3);
        }
        sprite(S_BUTTONS, xs[1], cy[1] + mid * 0.18f, mid * 0.4f, mid);
        sprite(S_SCARF, xs[2], cy[2] + R * 0.95f, R * 2.2f, R * 1.5f);
        sprite(S_FACE, xs[2] + dx / d * R * 0.2f, cy[2] + dy / d * R * 0.14f, R * 2.8f, R * 2.2f, 0, left);
        sprite(S_HAT, xs[2] + lean * R * 0.3f, cy[2] - R * 1.38f, R * 1.95f, R * 1.65f, -0.08f + lean * 0.5f);
    }
    void plow(const Plow& c, const Sim& sim) {
        bool road = c.surface != 0; float bob = road ? std::sin(sim.time * 21) * 0.5f : 0, spin = c.travelled / 14 * c.dir;
        float tip = road ? std::sin(sim.time * 9) * 0.006f : (c.travelled > 0 ? std::min(0.35f, c.vy * 0.0008f) * c.dir : 0);
        for (int k = 0; k < 5; k++) {
            float t = std::fmod(sim.time * 1.1f + k * 0.2f, 1.f);
            round(c.x + c.dir * (-15 - t * 34), c.y - 92 - t * 22, 3 + t * 9, (1 - t) * 0.45f, 0, 0, 1);
        }
        sprite(S_BEAM, c.x + c.dir * 142, c.y - 33 + bob, 160, 64, 0, c.dir < 0, 0.9f);
        sprite(S_PLOW, c.x, c.y - 54 + bob, 200, 120, tip, c.dir < 0);
        for (float wx : {-64.f, -35.f, 42.f}) sprite(S_WHEEL, c.x + wx * c.dir, c.y - 14, 29.5f, 29.5f, spin);
        float blink = std::pow(std::max(0.f, std::sin(sim.time * 7)), 2.f);
        sprite(S_GLOW, c.x + 6 * c.dir, c.y - 87 + bob, 76, 76, 0, false, 0.12f + blink * 0.88f);
    }
};
