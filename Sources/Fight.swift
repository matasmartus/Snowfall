import Foundation

struct Missile {
    var x, y, vx, vy, r: Float
    var owner: Int
    var age: Float = 0
}

/// Two or more snowmen in view throw snowballs at each other.
extension Sim {
    static let missileGravity: Float = 700

    func stepFight(_ dt: Float) {
        let ready = stacks.indices.filter { i in
            let s = stacks[i]
            guard s.isSnowman, !s.held, let id = s.surface, let p = pile(id), p.visible else { return false }
            return !covered(CGFloat(s.x), CGFloat(s.centers[1]), p)
        }
        for i in stacks.indices {
            stacks[i].throwing = max(0, stacks[i].throwing - dt)
            stacks[i].foe = nil
            if stacks[i].hop > 0 || stacks[i].hopV > 0 {
                stacks[i].hopV -= 900 * dt
                stacks[i].hop = max(0, stacks[i].hop + stacks[i].hopV * dt)
                if stacks[i].hop == 0 { stacks[i].hopV = 0 }
            }
        }
        if ready.count >= 2 {
            for i in ready {
                let me = stacks[i]
                let j = ready.filter { $0 != i }.min { a, b in
                    hypot(stacks[a].x - me.x, stacks[a].y - me.y) < hypot(stacks[b].x - me.x, stacks[b].y - me.y)
                }!
                let foe = stacks[j]
                stacks[i].foe = SIMD2(foe.x, foe.centers[2])
                stacks[i].cool -= dt
                if stacks[i].cool <= 0 {
                    stacks[i].cool = .random(in: 1.3...3.2)
                    stacks[i].throwing = 0.35
                    let hand = me.hand(towards: foe.x)
                    let dx = foe.x - hand.x, dy = foe.centers[Int.random(in: 1...2)] - hand.y
                    let t = max(0.5, min(1.5, hypot(dx, dy) / 430))
                    let off: Float = Float.random(in: 0...1) < 0.3 ? .random(in: -75...75) : .random(in: -10...10)
                    missiles.append(Missile(x: hand.x, y: hand.y, vx: (dx + off) / t, vy: dy / t - Sim.missileGravity * t / 2,
                                            r: .random(in: 5...7.5), owner: me.id))
                }
            }
        } else {
            for i in stacks.indices { stacks[i].cool = .random(in: 0.8...2.2) }
        }

        let surfaces = missiles.isEmpty ? [] : surfaces()
        var k = 0
        while k < missiles.count {
            var m = missiles[k]
            let py = m.y
            m.age += dt
            m.vy += Sim.missileGravity * dt
            m.x += m.vx * dt; m.y += m.vy * dt
            var done = m.age > 5
            if let i = ready.first(where: { i in
                let s = stacks[i]
                return s.id != m.owner && zip(s.centers, s.radii).contains { hypot(m.x - s.x, m.y - $0) < $1 * 0.85 + m.r }
            }) {
                stacks[i].wobble = m.vx >= 0 ? 0.3 : -0.3
                splat(m)
                if let o = stacks.firstIndex(where: { $0.id == m.owner }), stacks[o].hop == 0, Float.random(in: 0...1) < 0.5 { stacks[o].hopV = 210 }
                done = true
            } else if m.vy > 0 {
                for p in surfaces {
                    guard let c = p.index(CGFloat(m.x)) else { continue }
                    let top = p.span(c).top
                    guard py < top, m.y >= top, !covered(CGFloat(m.x), p.frame.minY + 1, p) else { continue }
                    _ = p.add(area: m.r * m.r * 2, at: c, spread: 3)
                    splat(m); done = true
                    break
                }
            }
            if done { missiles.remove(at: k) } else { missiles[k] = m; k += 1 }
        }
    }

    private func splat(_ m: Missile) {
        for _ in 0..<12 {
            emit(area: .random(in: 5...16), x: m.x, y: m.y, vx: -m.vx * 0.15 + .random(in: -130...130),
                 vy: .random(in: -170...40), source: 0, melts: true)
        }
    }
}
