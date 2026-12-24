import CoreGraphics
import Foundation

/// One to three snowballs on top of each other. Three make a snowman.
struct Stack {
    var x: Float
    var y: Float                    // where the bottom ball touches the ground
    var radii: [Float]              // bottom to top
    var vx: Float = 0, vy: Float = 0
    var angle: Float = 0
    var surface: UInt32?            // nil while held or falling
    var held = false
    var wobble: Float = 0
    var target: [Float] = []        // snowman proportions to ease into
    var id = Stack.nextID()
    var cool: Float = 1.5           // seconds until the next throw in a snowball fight
    var throwing: Float = 0         // counts down while the arm swings
    var hop: Float = 0, hopV: Float = 0
    var foe: SIMD2<Float>?

    private static var counter = 0
    private static func nextID() -> Int { counter += 1; return counter }

    /// Where a throwing hand is when raised.
    func hand(towards tx: Float) -> SIMD2<Float> {
        SIMD2(x + (tx < x ? -1 : 1) * radii[1] * 1.55, centers[1] - radii[1] * 1.25)
    }

    var isSnowman: Bool { radii.count == 3 }
    /// Centre y of every ball.
    var centers: [Float] {
        var out: [Float] = [], cy = y - hop - radii[0]
        for (i, r) in radii.enumerated() {
            if i > 0 { cy -= (radii[i - 1] + r) * 0.84 }
            out.append(cy)
        }
        return out
    }
    var topY: Float { centers.last! - radii.last! }
}

struct Plow {
    var x, y: Float                 // centre, bottom of the wheels
    var dir: Float
    var vy: Float = 0
    var surface: UInt32?
    var screen: CGRect
    var age: Float = 0
    var travelled: Float = 0
    static let speed: Float = 125
    static let half: Float = 84
    static let height: Float = 84
}

extension Sim {
    static let maxBall: Float = 36

    func pile(_ id: UInt32) -> Pile? { grounds.first { $0.id == id } ?? piles[id] }
    private func isShown(_ id: UInt32) -> Bool { pile(id)?.visible ?? false }

    private func ballHit(_ p: CGPoint) -> (stack: Int, ball: Int)? {
        for (i, s) in stacks.enumerated().reversed() {
            if let id = s.surface {
                guard let pl = pile(id), pl.visible, !covered(p.x, p.y, pl) else { continue }
            }
            for (b, cy) in s.centers.enumerated().reversed()
            where hypot(Float(p.x) - s.x, Float(p.y) - cy) <= s.radii[b] + 2 { return (i, b) }
        }
        return nil
    }

    /// Whether a press here should take hold of snow rather than reach the app underneath.
    /// Snow lying over a window's contents needs `force` (the Option key).
    func canGrab(_ p: CGPoint, force: Bool) -> Bool {
        if ballHit(p) != nil { return true }
        for pl in surfaces() {
            guard let i = pl.index(p.x), pl.h[i] > 6 else { continue }
            let s = pl.span(i)
            guard Float(p.y) >= s.top - 2, Float(p.y) <= s.bottom + 2, !covered(p.x, p.y, pl) else { continue }
            if force { return true }
            if pl.isGround ? !windows.contains(where: { $0.frame.contains(p) }) : p.y < pl.frame.minY { return true }
        }
        return false
    }

    func grab(_ p: CGPoint) {
        release()
        if let hit = ballHit(p) {
            var s = stacks[hit.stack]
            if !s.isSnowman && s.radii.count > 1 && hit.ball == s.radii.count - 1 {
                // Lift just the top ball off an unfinished snowman.
                let r = s.radii.removeLast()
                stacks[hit.stack] = s
                stacks.append(Stack(x: Float(p.x), y: Float(p.y) + r, radii: [r], held: true))
                grip = 0
            } else {
                stacks.remove(at: hit.stack)
                grip = s.y - Float(p.y) - s.radii[0]
                s.held = true; s.surface = nil; s.vx = 0; s.vy = 0
                stacks.append(s)
            }
        } else {
            grip = 0
            stacks.append(Stack(x: Float(p.x), y: Float(p.y) + 6, radii: [6], held: true))
        }
    }

    func release() {
        guard let i = stacks.lastIndex(where: \.held) else { return }
        var s = stacks[i]
        s.held = false
        s.vx = max(-900, min(900, cursorV.x)); s.vy = max(-900, min(900, cursorV.y))
        if s.radii.count == 1 && s.radii[0] < 8 { stacks.remove(at: i); burst(s); return }
        // Let go while still touching a drift: settle there instead of dropping through it.
        let r = s.radii[0], cy = s.y - r
        for p in surfaces() {
            guard let k = p.index(CGFloat(s.x)), fits(s, p), !covered(CGFloat(s.x), p.frame.minY + 1, p) else { continue }
            let top = p.span(k).top
            if s.y >= top - 1, cy < Float(p.baseY) + r, s.vy > -250 {
                if stackTarget(s, skip: i) == nil { s.surface = p.id; s.vy = 0; s.vx *= 0.5 }
                break
            }
        }
        stacks[i] = s
    }

    private func fits(_ s: Stack, _ p: Pile) -> Bool { p.isGround || p.headroom >= s.radii[0] * 2 }

    private func burst(_ s: Stack) {
        for (cy, r) in zip(s.centers, s.radii) {
            let n = max(3, Int(r * r / 28))
            for _ in 0..<n {
                let a = Float.random(in: 0...6.28), d = r * Float.random(in: 0...0.9)
                emit(area: .random(in: 14...50), x: s.x + cos(a) * d, y: cy + sin(a) * d,
                     vx: cos(a) * 120 + s.vx * 0.3, vy: sin(a) * 120 - 60, source: 0, melts: true)
            }
        }
    }

    func burstAll() { stacks.forEach(burst); stacks.removeAll() }

    /// Smashes snowballs and snowmen hit by the scraper.
    func smash(x: Float, y: Float, hw: Float, bh: Float) -> Bool {
        var hit = false
        for i in stacks.indices.reversed() where !stacks[i].held {
            let s = stacks[i]
            if let id = s.surface { guard let p = pile(id), p.visible, !covered(CGFloat(s.x), CGFloat(s.y - s.radii[0]), p) else { continue } }
            if zip(s.centers, s.radii).contains(where: { abs(s.x - x) < hw + $1 * 0.7 && $0 + $1 > y - bh && $0 - $1 < y }) {
                stacks.remove(at: i); burst(s); hit = true
            }
        }
        return hit
    }

    // MARK: cursor

    func moveCursor(to p: CGPoint, dt: Float) {
        let n = SIMD2<Float>(Float(p.x), Float(p.y))
        guard let old = cursor, dt > 0 else { cursor = n; return }
        let d = n - old, dist = (d.x * d.x + d.y * d.y).squareRoot()
        cursorV += (d / dt - cursorV) * min(1, dt * 18)
        cursor = n
        if let i = stacks.lastIndex(where: \.held) {
            let steps = max(1, Int(dist / 5))
            for k in 1...steps { roll(i, to: old + d * (Float(k) / Float(steps))) }
            return
        }
        guard dist > 0.5, dist < 600 else { return }
        // Brushing past knocks a little powder off sideways, and it falls.
        let steps = max(1, Int(dist / 8))
        for k in 1...steps {
            let q = old + d * (Float(k) / Float(steps))
            for pl in surfaces() {
                guard let c = pl.index(CGFloat(q.x)), pl.h[c] > 1 else { continue }
                let s = pl.span(c)
                guard q.y > s.top - 6, q.y < s.bottom + 4, !covered(CGFloat(q.x), CGFloat(q.y), pl) else { continue }
                var taken: Float = 0
                for j in max(0, c - 2)...min(pl.h.count - 1, c + 2) {
                    let t = min(pl.h[j], 0.35); pl.h[j] -= t; taken += t * Float(Pile.col)
                }
                if Float.random(in: 0...1) < 0.6 {
                    emit(area: max(5, taken), x: q.x + .random(in: -6...6), y: max(s.top, q.y - 6),
                         vx: cursorV.x * 0.15 + .random(in: -40...40), vy: .random(in: 0...40),
                         source: pl.id, melts: true)
                }
                break
            }
        }
    }

    private func roll(_ i: Int, to q: SIMD2<Float>) {
        var s = stacks[i]
        let r = s.radii[0]
        s.angle += (q.x - s.x) / max(8, r)
        s.x = q.x
        s.y = q.y + r + grip
        if s.radii.count == 1 && r < Sim.maxBall {
            let cy = s.y - r
            var gained: Float = 0
            for p in surfaces() {
                guard CGFloat(s.x + r) >= p.frame.minX, CGFloat(s.x - r) <= p.frame.maxX else { continue }
                let lo = max(0, Int((CGFloat(s.x - r) - p.frame.minX) / Pile.col))
                let hi = min(p.h.count - 1, Int((CGFloat(s.x + r) - p.frame.minX) / Pile.col))
                guard lo <= hi else { continue }
                for c in lo...hi where p.h[c] > 0.5 {
                    let dx = Float(p.x(c)) - s.x
                    let half = max(0, r * r - dx * dx).squareRoot() + 3
                    let sp = p.span(c)
                    let overlap = min(sp.bottom, cy + half) - max(sp.top, cy - half)
                    guard overlap > 0, !covered(p.x(c), p.frame.minY + 1, p) else { continue }
                    let t = min(p.h[c], overlap * 0.35)
                    p.h[c] -= t
                    gained += t * Float(Pile.col)
                }
            }
            s.radii[0] = min(Sim.maxBall, ((r * r) + gained * 0.3 / .pi).squareRoot())
            s.y = q.y + s.radii[0]
        }
        stacks[i] = s
    }

    // MARK: snowball physics

    private func stackTarget(_ s: Stack, skip: Int) -> Int? {
        guard s.radii.count == 1 else { return nil }
        let r = s.radii[0], cy = s.y - r
        return stacks.indices.first { j in
            let t = stacks[j]
            guard j != skip, let id = t.surface, isShown(id), t.radii.count < 3 else { return false }
            return abs(t.x - s.x) < max(r, t.radii.last!) * 0.85 + 6 && cy < t.centers.last! && s.y >= t.topY - 1
        }
    }

    func stepStacks(_ dt: Float) {
        var merges: [(from: Int, to: Int)] = []
        var gone = Set<Int>(), smashed = Set<Int>()
        for i in stacks.indices {
            var s = stacks[i]
            s.wobble *= 1 - min(1, dt * 2.5)
            for k in s.target.indices { s.radii[k] += (s.target[k] - s.radii[k]) * min(1, dt * 7) }
            defer { stacks[i] = s }
            if s.held { continue }
            if let id = s.surface {
                guard let p = pile(id) else {
                    s.surface = nil                                     // its window closed
                    continue
                }
                guard p.visible else { continue }
                if s.vx != 0 {
                    s.x += s.vx * dt; s.angle += s.vx * dt / s.radii[0]
                    s.vx *= 1 - min(1, 2.2 * dt)
                    if abs(s.vx) < 4 { s.vx = 0 }
                }
                guard let k = p.index(CGFloat(s.x)) else {
                    if p.isGround { gone.insert(i) } else { s.surface = nil; s.vy = 0 }
                    continue
                }
                let rest = p.span(k).top + min(7, p.h[k] * 0.35)
                s.y += (rest - s.y) * min(1, dt * 14)
                continue
            }
            let py = s.y
            s.vy += 1100 * dt
            s.x += s.vx * dt; s.y += s.vy * dt
            s.angle += s.vx * dt / 30
            if let t = stackTarget(s, skip: i), s.vy > 0, !merges.contains(where: { $0.to == t }) { merges.append((i, t)); continue }
            if s.radii.count == 1, hypot(s.vx, s.vy) > 300, let j = stacks.indices.first(where: { j in
                let t = stacks[j]
                guard j != i, t.isSnowman, let id = t.surface, isShown(id) else { return false }
                return zip(t.centers, t.radii).contains { hypot(t.x - s.x, $0 - (s.y - s.radii[0])) < ($1 + s.radii[0]) * 0.8 }
            }) {
                stacks[j].wobble = s.vx >= 0 ? 0.35 : -0.35             // direct hit
                smashed.insert(i); continue
            }
            if s.vy > 0 {
                for p in surfaces() {
                    guard let k = p.index(CGFloat(s.x)), fits(s, p) else { continue }
                    let top = p.span(k).top
                    guard s.y >= top, py < top + 1 || p.isGround, !covered(CGFloat(s.x), p.frame.minY + 1, p) else { continue }
                    s.surface = p.id; s.y = top; s.vx *= 0.6
                    for _ in 0..<5 { emit(area: 10, x: s.x + .random(in: -14...14), y: top, vx: .random(in: -90...90), vy: .random(in: -110 ... -30), source: p.id, melts: true) }
                    s.vy = 0
                    break
                }
            }
            if s.y > (screens.map { Float($0.frame.maxY) }.max() ?? 0) + 300 { gone.insert(i) }
        }
        for m in merges {
            let r = stacks[m.from].radii[0]
            stacks[m.to].radii.append(r)
            gone.insert(m.from)
            var t = stacks[m.to]
            if t.isSnowman {
                // Biggest ball at the bottom, whatever order they were stacked in.
                let o = t.radii.sorted(by: >), b = max(17, o[0])
                t.target = [b, max(b * 0.66, min(b * 0.8, o[1])), max(b * 0.48, min(b * 0.6, o[2]))]
                t.vx = 0; t.angle = 0; t.wobble = 0.2
                for _ in 0..<26 {
                    let a = Float.random(in: 0...6.28)
                    emit(area: .random(in: 8...26), x: t.x, y: t.centers[1], vx: cos(a) * .random(in: 80...230), vy: sin(a) * .random(in: 80...230) - 60, source: 0, melts: true)
                }
                stacks[m.to] = t
            }
        }
        for i in smashed { burst(stacks[i]) }
        for i in gone.union(smashed).sorted(by: >) { stacks.remove(at: i) }
        if stacks.count > 40, let i = stacks.firstIndex(where: { !$0.held }) { stacks.remove(at: i) }
    }

    // MARK: snowplow

    private func driveY(_ p: Pile) -> Float { Float(p.baseY) + (p.isGround ? 0 : max(0, Plow.height - p.headroom)) }

    /// Sends the plow to whichever surface has the most snow in view.
    @discardableResult
    func sendPlow(minDepth: Float = 0) -> Bool {
        guard plow == nil else { return false }
        var best: (score: Float, plow: Plow)?
        for p in surfaces() where p.maxHeight >= minDepth * (p.isGround ? 1.8 : 1) && (p.isGround || p.frame.width > 200) {
            guard let sc = screens.first(where: { $0.frame.contains(CGPoint(x: p.frame.midX, y: p.baseY - (p.isGround ? 1 : 0))) })?.frame else { continue }
            var score: Float = 1
            for i in stride(from: 0, to: p.h.count, by: 4) where !covered(p.x(i), p.frame.minY + 1, p) { score += p.h[i] }
            if p.isGround { score *= 0.4 }               // windows come first
            for dir in Bool.random() ? [Float(1), -1] : [-1, 1] {
                let edge = dir > 0 ? p.frame.minX : p.frame.maxX
                let atSide = dir > 0 ? edge < sc.minX + 70 : edge > sc.maxX - 70
                var c = Plow(x: 0, y: 0, dir: dir, screen: sc)
                if atSide {                               // drive in from the side of the screen
                    c.x = Float(dir > 0 ? sc.minX : sc.maxX) - dir * 100
                    c.y = driveY(p); c.surface = p.id
                } else {                                  // drop in from the sky
                    c.x = Float(edge) + dir * 74
                    c.y = Float(sc.minY) - 20
                    if covered(CGFloat(c.x), p.frame.minY + 1, p) { continue }
                }
                if score > (best?.score ?? 0) { best = (score, c) }
                break
            }
        }
        plow = best?.plow
        return plow != nil
    }

    func stepPlow(_ dt: Float) {
        guard var c = plow else {
            guard plowVisits else { return }
            plowIn -= dt
            if plowIn <= 0 { plowIn = sendPlow(minDepth: 18) ? .random(in: 240...420) : 15 }
            return
        }
        c.age += dt
        if let id = c.surface, let p = pile(id), p.visible {
            c.x += c.dir * Plow.speed * dt
            c.travelled += Plow.speed * dt
            c.y = driveY(p)
            clear(p, c)
            let far = c.dir > 0 ? p.frame.maxX : p.frame.minX
            let farIsScreenEdge = c.dir > 0 ? far > c.screen.maxX - 20 : far < c.screen.minX + 20
            if !farIsScreenEdge && (Float(far) - c.x) * c.dir < -10 { c.surface = nil; c.vy = 0 }
        } else {
            c.surface = nil
            let py = c.y
            c.vy += 800 * dt
            c.y += c.vy * dt
            if c.travelled > 0 { c.x += c.dir * Plow.speed * dt }
            for p in surfaces() {
                let y = driveY(p)
                guard p.index(CGFloat(c.x)) != nil, c.y >= y, py < y || p.isGround, !covered(CGFloat(c.x), p.frame.minY + 1, p) else { continue }
                c.surface = p.id; c.y = y; c.vy = 0
                for _ in 0..<14 { emit(area: 20, x: c.x + .random(in: -75...75), y: y - 4, vx: .random(in: -160...160), vy: .random(in: -200 ... -60), source: p.id, melts: true) }
                break
            }
        }
        let out = c.dir > 0 ? c.x > Float(c.screen.maxX) + 105 : c.x < Float(c.screen.minX) - 105
        plow = out || c.age > 90 || c.y > Float(c.screen.maxY) + 200 ? nil : c
    }

    private func clear(_ p: Pile, _ c: Plow) {
        let a = CGFloat(c.x - Plow.half), b = CGFloat(c.x + Plow.half)
        if b >= p.frame.minX, a <= p.frame.maxX {
            let lo = max(0, Int((a - p.frame.minX) / Pile.col)), hi = min(p.h.count - 1, Int((b - p.frame.minX) / Pile.col))
            if lo <= hi {
                var taken: Float = 0, top = c.y
                for i in lo...hi where p.h[i] > 0 { top = min(top, p.span(i).top); taken += p.h[i] * Float(Pile.col); p.h[i] = 0 }
                if taken > 0 {
                    bulldoze(p, taken: taken, lo: lo, hi: hi, dir: c.dir, x: c.x + c.dir * (Plow.half + 12), top: top, bottom: c.y, push: 260)
                }
            }
        }
        // Loose snowballs get pushed along; it politely drives behind finished snowmen.
        for i in stacks.indices where stacks[i].surface == p.id && !stacks[i].isSnowman {
            if abs(stacks[i].x - (c.x + c.dir * 48)) < 44 + stacks[i].radii[0] { stacks[i].vx = c.dir * Plow.speed * 1.35 }
        }
    }
}
