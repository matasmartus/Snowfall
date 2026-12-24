import CoreGraphics
import Metal
import simd

struct Vertex {
    var pos: SIMD2<Float>
    var uv: SIMD2<Float>
    var a: SIMD4<Float>     // meaning depends on a.w: 0 drift, 1 flake, 2 clump, 3 snowball, 4 sprite
}

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;
struct V { float2 pos; float2 uv; float4 a; };
struct O { float4 p [[position]]; float2 uv; float4 a; };
struct U { float2 origin; float2 size; };

vertex O vs(uint i [[vertex_id]], const device V* v [[buffer(0)]], constant U& u [[buffer(1)]]) {
    O o; float2 q = (v[i].pos - u.origin) / u.size;
    o.p = float4(q.x * 2 - 1, 1 - q.y * 2, 0, 1); o.uv = v[i].uv; o.a = v[i].a; return o;
}
static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1,0)), f.x), mix(hash(i + float2(0,1)), hash(i + float2(1,1)), f.x), f.y);
}
fragment float4 fs(O in [[stage_in]], texture2d<float> art [[texture(0)]]) {
    if (in.a.w > 3.5) {
        constexpr sampler smp(filter::linear, mip_filter::linear);
        return art.sample(smp, in.uv) * in.a.x;
    }
    if (in.a.w > 2.5) {                                   // snowball: uv in radii, a = (alpha, angle, radius)
        float d = length(in.uv), px = 1.2 / in.a.z;
        float cs = cos(in.a.y), sn = sin(in.a.y);
        float2 q = float2(cs * in.uv.x + sn * in.uv.y, -sn * in.uv.x + cs * in.uv.y);
        float lump = noise(q * 3.2 + 20) * 0.6 + noise(q * 8.0 + 50) * 0.4;
        float al = (1 - smoothstep(1 - px * 1.6, 1.0, d + (lump - 0.5) * 0.05)) * in.a.x;
        float lit = saturate(length(in.uv - float2(-0.35, -0.45)) / 1.45);
        float3 c = mix(float3(1), float3(0.62, 0.73, 0.90), smoothstep(0.25, 1.0, lit + (lump - 0.5) * 0.22));
        c = mix(c, float3(0.55, 0.66, 0.85), smoothstep(0.86, 1.0, d) * 0.6);
        return float4(c * al, al);
    }
    if (in.a.w > 0.5) {                                   // flakes and clumps
        float d = length(in.uv);
        bool clump = in.a.w > 1.5;
        float body = clump ? 1 - smoothstep(0.72, 1.0, d) : 1 - smoothstep(0.35, 1.0, d);
        float3 c = mix(float3(1), float3(0.70, 0.79, 0.92), smoothstep(0.3, 1.0, d + (clump ? in.uv.y * 0.35 : 0)));
        if (!clump) c = mix(float3(1), float3(0.50, 0.63, 0.84), smoothstep(0.15, 0.8, d));
        float al = body * in.a.x;
        return float4(c * al, al);
    }
    float t = in.a.x, y = in.uv.y;                        // drift
    float bump = (noise(in.uv * float2(0.22, 0.0) + 7) - 0.5) * min(3.0, t * 0.2);
    y += bump;
    float cover = smoothstep(0.0, 1.6, y) * (1 - smoothstep(t - 1.6, t, y)) * saturate(t / 2.0);
    float k = saturate(y / max(t, 1.0));
    float grain = noise(in.uv * 0.55) * 0.6 + noise(in.uv * 0.13) * 0.4;
    float3 c = mix(float3(1.0), float3(0.77, 0.85, 0.96), smoothstep(0.15, 1.0, k * (0.75 + 0.45 * grain)));
    c = mix(c, float3(0.62, 0.73, 0.90), smoothstep(t - 7.0, t, y) * 0.55 * in.a.y);
    c += step(0.993, hash(floor(in.uv * 0.8))) * 0.2;      // glints
    float shadow = in.a.y * (1 - cover) * smoothstep(t * 0.5, t, y) * (1 - smoothstep(t - 1.0, t + 6.0, y)) * 0.22 * saturate(t / 5.0);
    return float4(saturate(c) * cover + float3(0.05, 0.10, 0.25) * shadow, cover + shadow);
}
fragment float4 erase(O in [[stage_in]]) {                // rounded rectangle mask
    float2 h = in.a.xy * 0.5, q = abs(in.uv - h) - h + in.a.z;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - in.a.z;
    return float4(0, 0, 0, 1 - smoothstep(-0.5, 0.5, d));
}
"""

final class Renderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let snow: MTLRenderPipelineState
    private let mask: MTLRenderPipelineState
    private let art: MTLTexture
    private var verts: [Vertex] = []
    private var runs: [(erase: Bool, start: Int, count: Int)] = []

    init() throws {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else {
            throw NSError(domain: "Snowfall", code: 1)
        }
        device = d; queue = q
        guard let t = Sprite.texture(d, q) else { throw NSError(domain: "Snowfall", code: 2) }
        art = t
        let lib = try d.makeLibrary(source: shaderSource, options: nil)
        func pipeline(_ frag: String, erase: Bool) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "vs")
            desc.fragmentFunction = lib.makeFunction(name: frag)
            let c = desc.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = erase ? .zero : .one
            c.sourceAlphaBlendFactor = erase ? .zero : .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try d.makeRenderPipelineState(descriptor: desc)
        }
        snow = try pipeline("fs", erase: false)
        mask = try pipeline("erase", erase: true)
    }

    private func quad(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, uv: (Float, Float, Float, Float), _ a: SIMD4<Float>) {
        let p = [Vertex(pos: [x0, y0], uv: [uv.0, uv.1], a: a), Vertex(pos: [x1, y0], uv: [uv.2, uv.1], a: a),
                 Vertex(pos: [x0, y1], uv: [uv.0, uv.3], a: a), Vertex(pos: [x1, y1], uv: [uv.2, uv.3], a: a)]
        verts.append(p[0]); verts.append(p[1]); verts.append(p[2])
        verts.append(p[1]); verts.append(p[3]); verts.append(p[2])
    }

    private func close(_ erase: Bool, from start: Int) {
        guard verts.count > start else { return }
        if let l = runs.last, l.erase == erase { runs[runs.count - 1].count += verts.count - start }
        else { runs.append((erase, start, verts.count - start)) }
    }

    private func drift(_ p: Pile) {
        let start = verts.count
        let edge: Float = p.isGround ? 0 : 1
        var prev: (Vertex, Vertex)?
        for i in p.h.indices {
            let s = p.span(i)
            let t = s.bottom - s.top + (p.isGround ? 4 : 0)
            let x = Float(p.x(i)), lx = Float(i) * Float(Pile.col)
            let a = SIMD4<Float>(p.h[i] < 0.05 ? 0 : t, edge, 0, 0)
            let cur = (Vertex(pos: [x, s.top - 2], uv: [lx, -2], a: a), Vertex(pos: [x, s.top + t + 7], uv: [lx, t + 7], a: a))
            if let q = prev, q.0.a.x > 0 || a.x > 0 {
                verts.append(q.0); verts.append(cur.0); verts.append(q.1)
                verts.append(cur.0); verts.append(cur.1); verts.append(q.1)
            }
            prev = cur
        }
        close(false, from: start)
    }

    private func sprite(_ s: Sprite, x: Float, y: Float, w: Float, h: Float, angle: Float = 0, flip: Bool = false, alpha: Float = 1) {
        let c = s.cell, cs = cos(angle), sn = sin(angle)
        func v(_ i: Float, _ j: Float) -> Vertex {
            let dx = i * w / 2, dy = j * h / 2
            let u = Float(c.midX) + (flip ? -i : i) * Float(c.width) / 2, t = Float(c.midY) + j * Float(c.height) / 2
            return Vertex(pos: [x + dx * cs - dy * sn, y + dx * sn + dy * cs], uv: [u / Float(Sprite.atlas.width), t / Float(Sprite.atlas.height)], a: [alpha, 0, 0, 4])
        }
        let q = [v(-1, -1), v(1, -1), v(-1, 1), v(1, 1)]
        verts.append(q[0]); verts.append(q[1]); verts.append(q[2]); verts.append(q[1]); verts.append(q[3]); verts.append(q[2])
    }

    private func stack(_ s: Stack, _ sim: Sim) {
        let start = verts.count
        let cy = s.centers
        let lean = s.wobble * sin(sim.time * 13)
        var xs: [Float] = []
        for (i, r) in s.radii.enumerated() {
            let x = s.x + lean * Float(i) * r * 0.8
            xs.append(x)
            quad(x - r, cy[i] - r, x + r, cy[i] + r, uv: (-1, -1, 1, 1), [1, s.radii.count == 1 ? s.angle : Float(i) * 2, r, 3])
        }
        if s.isSnowman {
            let mid = s.radii[1], R = s.radii[2]
            let m = s.foe ?? sim.cursor ?? [s.x + 200, s.y]
            let dx = m.x - xs[2], dy = m.y - cy[2], d = max(1, (dx * dx + dy * dy).squareRoot())
            let left = dx < 0
            // It waves when the pointer comes close, and always looks towards it.
            let wave: Float = s.foe == nil && d < 170 ? 0.35 + sin(sim.time * 9) * 0.35 : 0
            let aw = mid * 1.45, ah = aw * 160 / 260
            func arm(_ side: Float, _ up: Float) {
                let a = -side * up, sx = xs[1] + side * mid * 0.8, sy = cy[1] - mid * 0.1
                sprite(.arm, x: sx + side * cos(a) * aw / 2, y: sy + side * sin(a) * aw / 2, w: aw, h: ah, angle: a, flip: side < 0)
            }
            // In a snowball fight: raise a ball, then swing the arm down as it flies.
            let windUp = s.foe != nil && s.cool < 0.5
            let throwArm: Float = windUp ? 0.95 * (1 - s.cool / 0.5) : (s.throwing > 0 ? 0.95 - 1.4 * (1 - s.throwing / 0.35) : 0)
            let front = s.foe == nil ? wave : throwArm
            arm(1, left ? 0 : front); arm(-1, left ? front : 0)
            if windUp {
                let up = throwArm + 0.2, reach = mid * 1.4, side: Float = left ? -1 : 1
                let hx = xs[1] + side * (mid * 0.8 + cos(up) * reach), hy = cy[1] - mid * 0.1 - sin(up) * reach, r: Float = 6.5
                quad(hx - r, hy - r, hx + r, hy + r, uv: (-1, -1, 1, 1), [1, 0, r, 3])
            }
            sprite(.buttons, x: xs[1], y: cy[1] + mid * 0.18, w: mid * 0.4, h: mid)
            sprite(.scarf, x: xs[2], y: cy[2] + R * 0.95, w: R * 2.2, h: R * 1.5)
            sprite(.face, x: xs[2] + dx / d * R * 0.2, y: cy[2] + dy / d * R * 0.14, w: R * 2.8, h: R * 2.2, flip: left)
            sprite(.hat, x: xs[2] + lean * R * 0.3, y: cy[2] - R * 1.38, w: R * 1.95, h: R * 1.65, angle: -0.08 + lean * 0.5)
        }
        close(false, from: start)
    }

    private func plow(_ c: Plow, _ sim: Sim) {
        let start = verts.count
        let onRoad = c.surface != nil
        let bob = onRoad ? sin(sim.time * 21) * 0.5 : 0, spin = c.travelled / 14 * c.dir
        let tip = onRoad ? sin(sim.time * 9) * 0.006 : (c.travelled > 0 ? min(0.35, c.vy * 0.0008) * c.dir : 0)
        // Exhaust drifting back from the stack.
        for k in 0..<5 {
            let t = (sim.time * 1.1 + Float(k) * 0.2).truncatingRemainder(dividingBy: 1), r = 3 + t * 9
            let px = c.x + c.dir * (-15 - t * 34), py = c.y - 92 - t * 22
            quad(px - r, py - r, px + r, py + r, uv: (-1, -1, 1, 1), [(1 - t) * 0.45, 0, 0, 1])
        }
        sprite(.beam, x: c.x + c.dir * 142, y: c.y - 33 + bob, w: 160, h: 64, flip: c.dir < 0, alpha: 0.9)
        // The picture is 200×120 with the wheel line 6 points above its bottom edge.
        sprite(.plow, x: c.x, y: c.y - 54 + bob, w: 200, h: 120, angle: tip, flip: c.dir < 0)
        for wx in [-64, -35, 42] as [Float] { sprite(.wheel, x: c.x + wx * c.dir, y: c.y - 14, w: 29.5, h: 29.5, angle: spin) }
        let blink = pow(max(0, sin(sim.time * 7)), 2)
        sprite(.glow, x: c.x + 6 * c.dir, y: c.y - 87 + bob, w: 76, h: 76, alpha: 0.12 + blink * 0.88)
        close(false, from: start)
    }

    /// Whatever stands on this surface, so that windows in front still hide it.
    private func occupants(of id: UInt32, _ sim: Sim) {
        if let c = sim.plow, c.surface == id { plow(c, sim) }
        for s in sim.stacks where s.surface == id { stack(s, sim) }
    }

    /// Builds the geometry once per frame; it is then drawn for each display.
    func build(_ sim: Sim) {
        verts.removeAll(keepingCapacity: true); runs.removeAll(keepingCapacity: true)
        // Back to front: each window first wipes away any snow lying behind it.
        for w in sim.windows.reversed() {
            if !runs.isEmpty {
                let s = verts.count, f = w.frame, W = Float(f.width), H = Float(f.height)
                quad(Float(f.minX), Float(f.minY), Float(f.maxX), Float(f.maxY), uv: (0, 0, W, H),
                     [W, H, Float(Pile.cornerRadius), 0])
                close(true, from: s)
            }
            if let p = sim.piles[w.id], p.maxHeight > 0.15 { drift(p) }
            occupants(of: w.id, sim)
        }
        for g in sim.grounds {
            if g.maxHeight > 0.15 { drift(g) }
            occupants(of: g.id, sim)
        }
        if let c = sim.plow, c.surface == nil { plow(c, sim) }
        for s in sim.stacks where s.surface == nil { stack(s, sim) }
        let ms = verts.count
        for m in sim.missiles { quad(m.x - m.r, m.y - m.r, m.x + m.r, m.y + m.r, uv: (-1, -1, 1, 1), [1, m.age * 9, m.r, 3]) }
        close(false, from: ms)
        let s = verts.count
        for f in sim.flakes {
            let r = f.size + 0.8
            quad(f.x - r, f.y - r, f.x + r, f.y + r, uv: (-1, -1, 1, 1), [0.55 + f.size * 0.14, 0, 0, 1])
        }
        for c in sim.clumps {
            let r = c.radius
            quad(c.x - r, c.y - r, c.x + r, c.y + r, uv: (-1, -1, 1, 1), [min(1, c.life * 2.5), 0, 0, 2])
        }
        close(false, from: s)
    }

    func draw(to texture: MTLTexture, area: CGRect, present: MTLDrawable? = nil, wait: Bool = false) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        if !verts.isEmpty, let buf = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<Vertex>.stride, options: .storageModeShared) {
            var u = SIMD4<Float>(Float(area.minX), Float(area.minY), Float(area.width), Float(area.height))
            enc.setVertexBuffer(buf, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: 16, index: 1)
            enc.setFragmentTexture(art, index: 0)
            for r in runs {
                enc.setRenderPipelineState(r.erase ? mask : snow)
                enc.drawPrimitives(type: .triangle, vertexStart: r.start, vertexCount: r.count)
            }
        }
        enc.endEncoding()
        if let d = present { cb.present(d) }
        cb.commit()
        if wait { cb.waitUntilCompleted() }
    }
}
