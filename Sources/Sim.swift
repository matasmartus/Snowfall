import CoreGraphics
import Foundation

// All coordinates are global points with the origin at the top-left of the main
// display and y pointing down (the same space CGWindowList uses).

struct ScreenInfo {
    var id: UInt32
    var frame: CGRect
    var menuBottom: CGFloat   // y of the bottom of the menu bar
}

struct WindowInfo {
    var id: UInt32
    var frame: CGRect
}

func hash01(_ n: Int) -> Float {
    var x = UInt64(bitPattern: Int64(n)) &+ 0x9E3779B97F4A7C15
    x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
    x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
    return Float((x ^ (x >> 31)) & 0xFFFFFF) / Float(0xFFFFFF)
}

func smoothNoise(_ x: Float) -> Float {
    let i = floor(x), f = x - i, u = f * f * (3 - 2 * f)
    return hash01(Int(i)) * (1 - u) + hash01(Int(i) + 1) * u
}

/// A drift of snow resting on one window (or on the bottom of one screen).
final class Pile {
    static let col: CGFloat = 4
    static let cornerRadius: CGFloat = 16
    let id: UInt32
    let isGround: Bool
    var frame: CGRect
    var headroom: Float = 1000      // free space above the window, below the menu bar
    var h: [Float]
    var visible = true

    init(id: UInt32, frame: CGRect, ground: Bool) {
        self.id = id; self.frame = frame; isGround = ground
        h = Array(repeating: 0, count: max(2, Int(frame.width / Pile.col) + 1))
    }

    var cap: Float { isGround ? 170 : 95 }
    var baseY: CGFloat { isGround ? frame.maxY : frame.minY }
    var maxHeight: Float { h.max() ?? 0 }
    var total: Float { h.reduce(0, +) * Float(Pile.col) }

    func limit(_ i: Int) -> Float {
        // Full drifts still roll gently instead of ending in a flat line.
        let cap = cap * (0.72 + 0.28 * smoothNoise(Float(i) * 0.035 + Float(id % 89) * 1.7))
        if isGround { return cap }
        let d = Float(min(i, h.count - 1 - i)) * Float(Pile.col)
        return min(cap, 3 + d * 1.3)
    }
    func x(_ i: Int) -> CGFloat { min(frame.minX + CGFloat(i) * Pile.col, frame.maxX) }
    func index(_ x: CGFloat) -> Int? {
        guard x >= frame.minX, x <= frame.maxX else { return nil }
        return min(h.count - 1, max(0, Int(((x - frame.minX) / Pile.col).rounded())))
    }

    /// Top and bottom y of the snow in a column. Snow grows upwards while there is room,
    /// and otherwise hangs down over the window (so maximised windows get buried too).
    func span(_ i: Int) -> (top: Float, bottom: Float) {
        let v = h[i]
        if isGround { return (Float(baseY) - v, Float(baseY)) }
        let n = smoothNoise(Float(i) * 0.11 + Float(id % 97) * 3.1)
        let hang = v * (0.10 + 0.16 * n)
        let up = min(v - hang, max(0, headroom))
        let down = (v - up) * (up < v - hang ? 0.82 + 0.36 * n : 1)
        // Follow the window's rounded corners.
        let r = Float(Pile.cornerRadius)
        let d = Float(min(i, h.count - 1 - i)) * Float(Pile.col)
        let drop = d < r ? r - (r * r - (r - d) * (r - d)).squareRoot() : 0
        return (Float(baseY) + drop - up, Float(baseY) + drop + down)
    }

    func update(frame f: CGRect) {
        if abs(f.width - frame.width) > 0.5 {
            let n = max(2, Int(f.width / Pile.col) + 1)
            // Keep snow in place on screen when a window is resized from either side.
            let leftMoved = abs(f.minX - frame.minX) > 0.5 && abs(f.maxX - frame.maxX) < 1.5
            let shift = leftMoved ? n - h.count : 0
            var out = [Float](repeating: 0, count: n)
            for i in 0..<n where i - shift >= 0 && i - shift < h.count { out[i] = h[i - shift] }
            h = out
        }
        frame = f
        for i in h.indices { h[i] = min(h[i], limit(i)) }
    }

    func settle(_ dt: Float) {
        let maxStep = Float(Pile.col) * 1.1
        let k = min(0.2, dt * 0.5)
        for i in 0..<(h.count - 1) {
            let d = h[i] - h[i + 1]
            var m = d * k
            if abs(d) > maxStep { m += (d - (d > 0 ? maxStep : -maxStep)) * 0.25 }
            h[i] -= m; h[i + 1] += m
        }
        for i in h.indices { h[i] = max(0, min(h[i], limit(i))) }
    }

    /// Returns the area that did not fit.
    func add(area: Float, at i: Int, spread: Int) -> Float {
        var weight: Float = 0
        for o in -spread...spread { weight += Float(spread + 1 - abs(o)) }
        var lost: Float = 0
        for o in -spread...spread {
            let part = area * Float(spread + 1 - abs(o)) / weight
            let j = i + o
            guard h.indices.contains(j) else { lost += part; continue }
            let room = max(0, limit(j) - h[j]) * Float(Pile.col)
            h[j] += min(room, part) / Float(Pile.col)
            lost += max(0, part - room)
        }
        return lost
    }
}

struct Flake {
    var x, y, speed, size, phase, sway: Float
    var vx: Float = 0                     // sideways push from the cursor
    var screen: Int
}

struct Clump {
    var x, y, vx, vy, area, life: Float
    var source: UInt32
    var melts: Bool
    var radius: Float { min(6.5, max(1.3, (area / .pi).squareRoot())) }
}

enum Intensity: Int, CaseIterable {
    case gentle, steady, blizzard
    var title: String { ["Gentle", "Steady", "Blizzard"][rawValue] }
    var density: Float { [0.6, 1.2, 3.2][rawValue] }    // flakes per 100×100pt
    var deposit: Float { [18, 26, 34][rawValue] }       // area added per landing
    var fall: Float { [48, 65, 130][rawValue] }
    var wind: Float { [6, 12, 60][rawValue] }
}

final class Sim {
    var screens: [ScreenInfo] = []
    var windows: [WindowInfo] = []            // front to back
    private(set) var piles: [UInt32: Pile] = [:]
    private(set) var grounds: [Pile] = []
    private(set) var flakes: [Flake] = []
    var clumps: [Clump] = []
    var stacks: [Stack] = []
    var missiles: [Missile] = []
    var plow: Plow?
    var plowVisits = true
    var plowIn: Float = 200                   // seconds until the next visit
    var cursor: SIMD2<Float>?
    var cursorV = SIMD2<Float>(0, 0)
    var grip: Float = 0
    var intensity: Intensity = .steady
    var snowing = true
    var rate: Float = 1
    private(set) var time: Float = 0
    private var spill: Float = 0
    private let maxClumps = 900

    func setScreens(_ s: [ScreenInfo]) {
        screens = s
        let old = grounds
        grounds = s.map { info in
            if let g = old.first(where: { $0.id == info.id | 0x8000_0000 }) { g.update(frame: info.frame); return g }
            return Pile(id: info.id | 0x8000_0000, frame: info.frame, ground: true)
        }
        flakes.removeAll()
    }

    // MARK: windows

    /// `stillExists` is asked only about windows that vanished: closed windows drop their
    /// snow, while minimised windows and ones on another Space keep it.
    func sync(_ list: [WindowInfo], dt: Float, stillExists: (UInt32) -> Bool) {
        windows = list
        let ids = Set(list.map(\.id))
        for w in list {
            let headroom = Float(w.frame.minY - menuBottom(for: w.frame))
            if let p = piles[w.id] {
                let moved = Float(hypot(w.frame.minX - p.frame.minX, w.frame.minY - p.frame.minY))
                let resized = abs(w.frame.width - p.frame.width) > 0.5
                if p.visible, !resized, dt > 0, moved / dt > 1600, moved < 700 { shed(p, 0.05) }
                p.visible = true
                if p.frame != w.frame { p.update(frame: w.frame) }
                p.headroom = headroom
            } else {
                let p = Pile(id: w.id, frame: w.frame, ground: false)
                p.headroom = headroom
                piles[w.id] = p
            }
        }
        for (id, p) in piles where !ids.contains(id) {
            if p.visible {
                p.visible = false
                if !stillExists(id) { shed(p, 1); piles[id] = nil }
            }
        }
    }

    /// Forget hidden windows that have since been closed.
    func prune(_ exists: (UInt32) -> Bool) {
        for (id, p) in piles where !p.visible && !exists(id) {
            piles[id] = nil
            stacks.removeAll { $0.surface == id }
        }
    }

    private func menuBottom(for f: CGRect) -> CGFloat {
        let c = CGPoint(x: f.midX, y: f.minY + 1)
        return (screens.first { $0.frame.contains(c) } ?? screens.first)?.menuBottom ?? 0
    }

    private func shed(_ p: Pile, _ fraction: Float) {
        var i = 0
        while i < p.h.count {
            let end = min(i + 3, p.h.count)
            var a: Float = 0
            let y = p.span(i).top
            for j in i..<end { a += p.h[j] * fraction * Float(Pile.col); p.h[j] *= 1 - fraction }
            if a > 1 {
                emit(area: a, x: Float(p.x(i)), y: y, vx: .random(in: -25...25), vy: .random(in: -20...40),
                     source: p.id, melts: false)
            }
            i = end
        }
    }

    func clearAll() {
        burstAll(); missiles.removeAll()
        for p in piles.values { if p.visible { shed(p, 1) }; for i in p.h.indices { p.h[i] = 0 } }
        for g in grounds { for i in g.h.indices { g.h[i] = 0 } }
        for i in clumps.indices { clumps[i].melts = true; clumps[i].life = min(clumps[i].life, 1) }
    }

    /// True when a window in front of `pile` hides this point.
    func covered(_ x: CGFloat, _ y: CGFloat, _ pile: Pile) -> Bool {
        if pile.isGround { return false }
        for w in windows {
            if w.id == pile.id { return false }
            if w.frame.contains(CGPoint(x: x, y: y)) { return true }
        }
        return false
    }

    func surfaces() -> [Pile] { windows.compactMap { piles[$0.id] } + grounds }

    // MARK: simulation

    func step(_ dt: Float) {
        time += dt
        let surfaces = surfaces()
        stepFlakes(dt, surfaces)
        stepClumps(dt, surfaces)
        stepStacks(dt)
        stepFight(dt)
        stepPlow(dt)
        for p in surfaces where p.maxHeight > 0 { p.settle(dt) }
    }

    private func stepFlakes(_ dt: Float, _ surfaces: [Pile]) {
        for (si, s) in screens.enumerated() {
            let want = snowing ? Int(Float(s.frame.width * s.frame.height) / 10_000 * intensity.density) : 0
            let have = flakes.reduce(0) { $0 + ($1.screen == si ? 1 : 0) }
            if have < want {
                // Trickle in from above so snowfall starts naturally.
                let n = max(1, Int(Float(want) * dt / 8))
                for _ in 0..<min(n, want - have) { flakes.append(spawn(si)) }
            }
        }
        let gust = intensity.wind * (0.6 + 0.7 * sin(time * 0.23) + 0.3 * sin(time * 0.71))
        var i = 0
        while i < flakes.count {
            var f = flakes[i]
            let s = screens[f.screen].frame
            let py = f.y
            // A moving cursor pushes nearby flakes aside. Only sideways: they never stop falling.
            if let m = cursor {
                let dx = f.x - m.x, dy = f.y - m.y, d2 = dx * dx + dy * dy
                let v = min(1200, (cursorV.x * cursorV.x + cursorV.y * cursorV.y).squareRoot())
                if d2 < 8100, v > 30 {
                    let d = max(6, d2.squareRoot()), k = (1 - d / 90) * v * 5 * dt
                    f.vx += (dx / d * 0.7 + cursorV.x / v * 0.5) * k
                    f.vx = max(-160, min(160, f.vx))
                }
            }
            let calm = 1 - min(1, 1.8 * dt)
            f.vx *= calm
            f.y += f.speed * dt
            f.x += (f.vx + gust * f.size / 2 + sin(time * f.sway + f.phase) * 14) * dt
            if f.x < Float(s.minX) - 10 { f.x += Float(s.width) + 20 }
            if f.x > Float(s.maxX) + 10 { f.x -= Float(s.width) + 20 }
            var landed = f.y > Float(s.maxY) + 5
            for p in surfaces {
                guard let c = p.index(CGFloat(f.x)) else { continue }
                let top = p.span(c).top
                guard py < top, f.y >= top else { continue }
                // Some flakes drift past in front of the window and land further down.
                if !p.isGround && Float.random(in: 0...1) > 0.45 { continue }
                if covered(CGFloat(f.x), p.frame.minY + 1, p) { continue }
                let room = max(0, 1 - p.h[c] / p.limit(c))
                _ = p.add(area: intensity.deposit * (p.isGround ? 0.5 : 0.8) * rate * f.size / 2 * min(1, 0.25 + room), at: c, spread: 4)
                landed = true
                break
            }
            if landed {
                let count = flakes.lazy.filter { $0.screen == f.screen }.count
                let want = Int(Float(s.width * s.height) / 10_000 * intensity.density)
                if snowing && count <= want { flakes[i] = spawn(f.screen); i += 1 } else { flakes.swapAt(i, flakes.count - 1); flakes.removeLast() }
            } else { flakes[i] = f; i += 1 }
        }
    }

    private func spawn(_ si: Int) -> Flake {
        let s = screens[si].frame
        let size = Float.random(in: 1.1...3.1)
        return Flake(x: .random(in: Float(s.minX)...Float(s.maxX)), y: Float(s.minY) - .random(in: 5...60),
                     speed: intensity.fall * (0.55 + size * 0.28) * .random(in: 0.85...1.15),
                     size: size, phase: .random(in: 0...6.28), sway: .random(in: 0.6...1.8), screen: si)
    }

    private func stepClumps(_ dt: Float, _ surfaces: [Pile]) {
        var i = 0
        while i < clumps.count {
            var c = clumps[i]
            let py = c.y
            c.vy += 950 * dt
            c.vx *= 1 - min(1, 1.2 * dt)
            c.x += c.vx * dt; c.y += c.vy * dt
            c.life -= dt
            var dead = c.life <= 0
            if !dead && !c.melts && c.vy > 0 {
                for p in surfaces where p.id != c.source {
                    guard let k = p.index(CGFloat(c.x)) else { continue }
                    let top = p.span(k).top
                    guard py < top, c.y >= top, !covered(CGFloat(c.x), p.frame.minY + 1, p) else { continue }
                    _ = p.add(area: c.area * 0.4, at: k, spread: 3)
                    dead = true
                    break
                }
            }
            if dead { clumps.swapAt(i, clumps.count - 1); clumps.removeLast() } else { clumps[i] = c; i += 1 }
        }
    }

    func emit(area: Float, x: Float, y: Float, vx: Float, vy: Float, source: UInt32, melts: Bool) {
        guard clumps.count < maxClumps else { return }
        clumps.append(Clump(x: x, y: y, vx: vx, vy: vy, area: area, life: melts ? .random(in: 0.4...0.9) : 4,
                            source: source, melts: melts))
    }

    // MARK: scraping

    /// Drags a blade (bottom-centre point `a` to `b`) through the snow.
    /// Returns true if it touched any.
    @discardableResult
    func scrape(from a: CGPoint, to b: CGPoint, halfWidth hw: CGFloat, height bh: CGFloat) -> Bool {
        let dist = hypot(b.x - a.x, b.y - a.y)
        let steps = max(1, Int(dist / Pile.col))
        let dir: Float = b.x > a.x + 0.2 ? 1 : (b.x < a.x - 0.2 ? -1 : 0)
        let push = Float(min(420, dist * 14))
        var hit = false
        for s in 1...steps {
            let t = CGFloat(s) / CGFloat(steps)
            let x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t
            for p in surfaces() {
                guard x + hw >= p.frame.minX, x - hw <= p.frame.maxX else { continue }
                let lo = max(0, Int((x - hw - p.frame.minX) / Pile.col))
                let hi = min(p.h.count - 1, Int((x + hw - p.frame.minX) / Pile.col))
                guard lo <= hi else { continue }
                var taken: Float = 0
                var top = Float.greatestFiniteMagnitude
                for i in lo...hi where p.h[i] > 0 {
                    let sp = p.span(i)
                    // A few points of forgiveness so thin snow is easy to catch.
                    guard sp.top - 8 <= Float(y), sp.bottom + 8 >= Float(y - bh) else { continue }
                    if covered(p.x(i), p.frame.minY + 1, p) { continue }
                    top = min(top, sp.top)
                    taken += p.h[i] * Float(Pile.col)
                    p.h[i] = 0
                }
                guard taken > 0 else { continue }
                hit = true
                bulldoze(p, taken: taken, lo: lo, hi: hi, dir: dir, x: Float(x) + dir * Float(hw), top: top, bottom: Float(y), push: push)
            }
            if smash(x: Float(x), y: Float(y), hw: Float(hw), bh: Float(bh)) { hit = true }
        }
        return hit
    }

    /// Most of the snow is pushed ahead of the blade; the rest breaks off.
    func bulldoze(_ p: Pile, taken: Float, lo: Int, hi: Int, dir: Float, x: Float, top: Float, bottom: Float, push: Float) {
        var loose = taken
        if dir != 0 {
            let pushed = taken * 0.93
            loose = taken - pushed + p.add(area: pushed, at: dir > 0 ? hi + 5 : lo - 5, spread: 4)
        }
        spill += loose
        while spill > 22 {
            let part = min(spill, .random(in: 22...75))
            spill -= part
            emit(area: part, x: x + .random(in: -8...8), y: min(top, bottom) + .random(in: 0...12),
                 vx: dir * push * .random(in: 0.3...1) + .random(in: -50...50),
                 vy: .random(in: -230 ... -40), source: p.id, melts: p.isGround)
        }
    }
}
