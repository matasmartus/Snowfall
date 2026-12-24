import AppKit
import Metal

/// Runs the simulation against pretend windows, checks the behaviour and writes pictures.
func selfTest(_ dir: String) -> Bool {
    var ok = true
    func check(_ name: String, _ pass: Bool, _ info: String = "") { print(pass ? "PASS" : "FAIL", name, info); if !pass { ok = false } }
    guard let r = try? Renderer() else { print("FAIL renderer"); return false }
    let area = CGRect(x: 0, y: 0, width: 1280, height: 832)
    let sim = Sim()
    sim.plowVisits = false      // tested separately below
    sim.setScreens([ScreenInfo(id: 9999, frame: area, menuBottom: 33)])
    let front = WindowInfo(id: 1, frame: CGRect(x: 120, y: 300, width: 520, height: 330))
    let back = WindowInfo(id: 2, frame: CGRect(x: 430, y: 190, width: 620, height: 400))
    let maxed = WindowInfo(id: 3, frame: CGRect(x: 0, y: 33, width: 1280, height: 799))
    func run(_ sec: Double) { for _ in 0..<Int(sec * 60) { sim.step(1 / 60) } }

    func snap(_ name: String, _ wins: [WindowInfo], scraper: CGPoint? = nil) {
        let W = 2560, H = 1664
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false)
        td.usage = [.renderTarget]; td.storageMode = .shared
        let tex = r.device.makeTexture(descriptor: td)!
        r.build(sim); r.draw(to: tex, area: area, wait: true)
        var px = [UInt8](repeating: 0, count: W * H * 4)
        tex.getBytes(&px, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let cs = CGColorSpaceCreateDeviceRGB()
        let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: info)!
        c.scaleBy(x: 2, y: 2)
        c.setFillColor(CGColor(red: 0.16, green: 0.27, blue: 0.42, alpha: 1)); c.fill(area)
        for w in wins.reversed() {
            let f = CGRect(x: w.frame.minX, y: 832 - w.frame.maxY, width: w.frame.width, height: w.frame.height)
            c.addPath(CGPath(roundedRect: f, cornerWidth: 16, cornerHeight: 16, transform: nil))
            c.setFillColor(w.id == 1 ? CGColor(gray: 0.97, alpha: 1) : CGColor(gray: 0.2, alpha: 1)); c.fillPath()
            for (k, col) in [(0, CGColor(red: 1, green: 0.37, blue: 0.34, alpha: 1)), (1, CGColor(red: 1, green: 0.74, blue: 0.18, alpha: 1)), (2, CGColor(red: 0.16, green: 0.78, blue: 0.25, alpha: 1))] {
                c.setFillColor(col); c.fillEllipse(in: CGRect(x: f.minX + 14 + CGFloat(k) * 20, y: f.maxY - 26, width: 12, height: 12))
            }
        }
        let snowCtx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: info)!
        c.draw(snowCtx.makeImage()!, in: area)
        if let s = scraper { c.translateBy(x: s.x, y: 832 - s.y); drawScraper(in: c) }
        let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/" + name))
    }

    sim.sync([front, back], dt: 0) { _ in true }
    run(60)
    let early = sim.piles[1]!.maxHeight
    run(240)
    let p1 = sim.piles[1]!, p2 = sim.piles[2]!
    check("snow builds up gradually", early > 0.5 && p1.maxHeight > early * 2, "1 min \(early), 5 min \(p1.maxHeight)")
    check("snow reaches the ground", sim.grounds[0].maxHeight > 2, "\(sim.grounds[0].maxHeight)")
    snap("1-after-5min.png", [front, back])
    run(600)
    print("INFO 15 min: front \(p1.maxHeight) back \(p2.maxHeight) ground \(sim.grounds[0].maxHeight)")
    snap("2-after-15min.png", [front, back])

    let hidden = p2.total
    let before = p1.total
    var x: CGFloat = 60
    while x < 400 { sim.scrape(from: CGPoint(x: x, y: 300), to: CGPoint(x: x + 9, y: 300), halfWidth: 38, height: 28); x += 9; sim.step(1 / 60) }
    snap("3-scraping.png", [front, back], scraper: CGPoint(x: x, y: 300))
    let cleared = (p1.index(200)!...p1.index(320)!).map { p1.h[$0] }.max()!
    check("scraper clears where it went", cleared < 4, "\(cleared)")
    check("snow is pushed ahead", p1.h[p1.index(450)!] > 20, "\(p1.h[p1.index(450)!])")
    while x < 760 { sim.scrape(from: CGPoint(x: x, y: 300), to: CGPoint(x: x + 9, y: 300), halfWidth: 38, height: 28); x += 9; sim.step(1 / 60) }
    check("one full pass clears the window", p1.total < before * 0.1, "\(before) -> \(p1.total)")
    check("window behind is untouched", abs(p2.total - hidden) < hidden * 0.05, "\(hidden) -> \(p2.total)")

    let moved = WindowInfo(id: 2, frame: back.frame.offsetBy(dx: 5, dy: 5)), t = p2.total
    sim.sync([front, moved], dt: 1 / 60) { _ in true }
    check("snow rides along with a moved window", p2.frame == moved.frame && p2.total == t)
    sim.sync([front], dt: 1 / 60) { _ in true }
    check("minimised window keeps its snow", sim.piles[2] != nil)
    sim.sync([front, moved], dt: 1 / 60) { _ in true }
    let g = sim.grounds[0].total
    sim.sync([front], dt: 1 / 60) { _ in false }
    check("closed window drops its snow", sim.piles[2] == nil && sim.clumps.count > 50, "\(sim.clumps.count) clumps")
    snap("4-window-closed.png", [front])
    run(2)
    check("dropped snow lands below", sim.grounds[0].total > g)

    sim.sync([maxed], dt: 1 / 60) { _ in true }
    run(600)
    let s = sim.piles[3]!.span(160)
    check("full-size window is buried from the top", s.bottom > 60, "covers y \(s.top) to \(s.bottom)")
    snap("5-maximised-10min.png", [maxed])
    for y in [60.0, 832.0] {
        var x: CGFloat = -40
        while x < 1330 { sim.scrape(from: CGPoint(x: x, y: y), to: CGPoint(x: x + 12, y: y), halfWidth: 38, height: 28); x += 12 }
    }
    check("top and ground can both be cleared", sim.piles[3]!.maxHeight < 4 && sim.grounds[0].maxHeight < 4, "\(sim.piles[3]!.maxHeight) \(sim.grounds[0].maxHeight)")

    // Snowballs, snowmen, cursor and plow, on a fresh desktop.
    sim.clearAll(); sim.sync([], dt: 0) { _ in false }
    sim.plowVisits = false
    let a = WindowInfo(id: 11, frame: CGRect(x: 90, y: 330, width: 620, height: 330))
    let b = WindowInfo(id: 12, frame: CGRect(x: 560, y: 230, width: 600, height: 400))
    sim.sync([a, b], dt: 0) { _ in true }
    run(600)
    func drag(_ pts: [CGPoint]) {
        sim.moveCursor(to: pts[0], dt: 1 / 60); sim.grab(pts[0])
        var at = pts[0]
        for q in pts.dropFirst() {
            let n = max(1, Int(hypot(q.x - at.x, q.y - at.y) / 6))
            for k in 1...n { sim.moveCursor(to: CGPoint(x: at.x + (q.x - at.x) * CGFloat(k) / CGFloat(n), y: at.y + (q.y - at.y) * CGFloat(k) / CGFloat(n)), dt: 1 / 60); sim.step(1 / 60) }
            at = q
        }
        for _ in 0..<20 { sim.moveCursor(to: at, dt: 1 / 60); sim.step(1 / 60) }
        sim.release()
    }
    let ya = a.frame.minY - 14
    check("piled-up snow can be grabbed", sim.canGrab(CGPoint(x: 300, y: ya), force: false))
    check("empty desktop is click-through", !sim.canGrab(CGPoint(x: 300, y: 120), force: true))
    let hang = CGPoint(x: 300, y: a.frame.minY + 4)
    check("snow over window contents needs Option", !sim.canGrab(hang, force: false) && sim.canGrab(hang, force: true))
    let snowBefore = sim.piles[11]!.total
    drag([CGPoint(x: 180, y: ya), CGPoint(x: 420, y: ya), CGPoint(x: 300, y: ya)])
    check("dragging rolls a snowball", sim.stacks.count == 1 && sim.stacks[0].radii[0] > 14, "\(sim.stacks.map(\.radii))")
    check("rolling uses up snow", sim.piles[11]!.total < snowBefore)
    run(1)
    check("snowball rests on the window", sim.stacks.first?.surface == 11)
    for n in 2...3 {
        let s = sim.stacks[0]
        drag([CGPoint(x: 460, y: ya), CGPoint(x: 660, y: ya), CGPoint(x: 460, y: ya), CGPoint(x: 460, y: CGFloat(s.topY) - 70), CGPoint(x: CGFloat(s.x), y: CGFloat(s.topY) - 50)])
        run(1.5)
        check("snowball \(n) stacks", sim.stacks.count == 1 && sim.stacks[0].radii.count == n, "\(sim.stacks.map(\.radii))")
        for i in sim.piles[11]!.h.indices { sim.piles[11]!.h[i] = max(sim.piles[11]!.h[i], min(30, sim.piles[11]!.limit(i))) }
    }
    sim.moveCursor(to: CGPoint(x: 420, y: 160), dt: 1 / 60); run(0.5)
    check("three make a snowman", sim.stacks.first?.isSnowman == true)
    snap("6-snowman.png", [a, b])

    for _ in 0..<300 { sim.moveCursor(to: CGPoint(x: 420, y: 160), dt: 1 / 60); sim.step(1 / 60) }
    let quiet = sim.flakes.map { abs($0.vx) }.max() ?? 0
    for k in 0..<40 { sim.moveCursor(to: CGPoint(x: 200 + k * 20, y: 120), dt: 1 / 60); sim.step(1 / 60) }
    let stirred = sim.flakes.map { abs($0.vx) }.max() ?? 0
    check("cursor stirs the flakes", stirred > quiet + 20, "\(quiet) -> \(stirred)")

    // Sweep upwards through the flakes, then brush along piled snow: nothing may rise.
    var rose = 0, followed = 0, powder = 0, lifted = 0
    for k in 0..<240 {
        let before = Dictionary(sim.flakes.map { ($0.phase, $0.y) }, uniquingKeysWith: { a, _ in a })
        sim.moveCursor(to: CGPoint(x: 150 + k * 3, y: 700 - (k % 40) * 16), dt: 1 / 60); sim.step(1 / 60)
        for f in sim.flakes { if let y = before[f.phase] { followed += 1; if f.y <= y { rose += 1 } } }
    }
    check("flakes keep falling around the cursor", followed > 1000 && rose == 0, "\(rose) of \(followed) rose")
    sim.clumps.removeAll()
    let brushed = sim.piles[12]!
    sim.cursor = nil
    for k in 0..<30 {
        let x = brushed.frame.minX + 60 + CGFloat(k) * 8
        guard let c = brushed.index(x) else { continue }
        sim.moveCursor(to: CGPoint(x: x, y: CGFloat(brushed.span(c).top) + 1), dt: 1 / 60)
        powder += sim.clumps.count; lifted += sim.clumps.filter { $0.vy < 0 }.count
        sim.clumps.removeAll()
    }
    check("brushed snow falls instead of jumping up", powder > 0 && lifted == 0, "\(lifted) of \(powder) rose")

    let full = sim.piles[12]!.total
    check("plow sets off", sim.sendPlow())
    var seen = Set<UInt32>(), pictured = false, t0 = 0
    while let c = sim.plow, t0 < 6000 {
        if let id = c.surface { seen.insert(id) }
        if !pictured, c.surface != nil, c.travelled > 190 { snap("7-plow.png", [a, b]); pictured = true }
        sim.step(1 / 60); t0 += 1
    }
    check("plow drives off by itself", sim.plow == nil && t0 < 5400, "\(t0 / 60)s, surfaces \(seen)")
    check("plow clears the window", seen.contains(12) ? sim.piles[12]!.total < full * 0.15 : sim.piles[11]!.maxHeight < 12, "\(full) -> \(sim.piles[12]!.total)")
    check("plow spares the snowman", sim.stacks.contains(where: \.isSnowman))
    run(200)
    sim.plowVisits = true; sim.plowIn = 1; run(3)
    check("plow visits on its own", sim.plow != nil)
    sim.plow = nil; sim.sync([maxed], dt: 0) { _ in true }
    for i in sim.piles[3]!.h.indices { sim.piles[3]!.h[i] = sim.piles[3]!.limit(i) * 0.8 }
    for g in sim.grounds { for i in g.h.indices { g.h[i] = 0 } }
    sim.sendPlow(); run(6)
    snap("8-plow-maximised.png", [maxed])
    // A second snowman starts a snowball fight.
    sim.plow = nil; sim.plowVisits = false
    sim.sync([a, b], dt: 0) { _ in true }
    sim.clumps.removeAll(); run(3)
    check("one snowman alone doesn't fight", sim.missiles.isEmpty && sim.stacks[0].foe == nil)
    var rival = Stack(x: 900, y: Float(b.frame.minY), radii: [32, 25, 18]); rival.surface = 12
    sim.stacks.append(rival)
    var thrown = 0, hits = [0, 0], had = 0, snapped = false
    for f in 0..<1800 {
        let w = sim.stacks.map { abs($0.wobble) }
        sim.step(1 / 60)
        if sim.missiles.count > had { thrown += sim.missiles.count - had }
        had = sim.missiles.count
        for i in 0..<2 where abs(sim.stacks[i].wobble) > w[i] { hits[i] += 1 }
        if !snapped, f > 300, had >= 2 || (had == 1 && sim.stacks.contains { $0.cool < 0.15 }) { snap("9-fight.png", [a, b]); snapped = true }
    }
    check("two snowmen fight", thrown > 12 && hits[0] > 2 && hits[1] > 2, "30s: \(thrown) thrown, hits \(hits)")
    check("both snowmen survive the fight", sim.stacks.filter(\.isSnowman).count == 2)
    sim.stacks.removeLast()
    let sm = sim.stacks.first!
    sim.sync([a, b], dt: 0) { _ in true }
    sim.scrape(from: CGPoint(x: CGFloat(sm.x) - 60, y: CGFloat(sm.y)), to: CGPoint(x: CGFloat(sm.x), y: CGFloat(sm.y)), halfWidth: 38, height: 28)
    check("scraper knocks a snowman down", sim.stacks.isEmpty)
    return ok
}
