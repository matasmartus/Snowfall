import CoreGraphics

extension Sprite {
    /// The snowplow truck, facing right. 4 px per point, wheels touching y = 0.
    static func drawPlow(_ c: CGContext) {
        let space = CGColorSpaceCreateDeviceRGB()
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
        func path(_ pts: [(CGFloat, CGFloat)], round r: CGFloat = 0) -> CGPath {
            let p = CGMutablePath(), v = pts.map { CGPoint(x: $0.0, y: $0.1) }, n = v.count
            if r == 0 { p.addLines(between: v); p.closeSubpath(); return p }
            p.move(to: CGPoint(x: (v[n - 1].x + v[0].x) / 2, y: (v[n - 1].y + v[0].y) / 2))
            for i in 0..<n { p.addArc(tangent1End: v[i], tangent2End: v[(i + 1) % n], radius: r) }
            p.closeSubpath(); return p
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> CGPath {
            CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2, h / 2), cornerHeight: min(r, w / 2, h / 2), transform: nil)
        }
        func fill(_ p: CGPath, _ col: CGColor) { c.setFillColor(col); c.addPath(p); c.fillPath() }
        func grad(_ p: CGPath, _ cols: [CGColor], _ at: [CGFloat]? = nil, across: Bool = false) {
            let b = p.boundingBox
            c.saveGState(); c.addPath(p); c.clip()
            c.drawLinearGradient(CGGradient(colorsSpace: space, colors: cols as CFArray, locations: at)!,
                                 start: across ? CGPoint(x: b.minX, y: 0) : CGPoint(x: 0, y: b.maxY),
                                 end: across ? CGPoint(x: b.maxX, y: 0) : CGPoint(x: 0, y: b.minY), options: [])
            c.restoreGState()
        }
        func line(_ p: CGPath, _ col: CGColor, _ w: CGFloat) { c.setStrokeColor(col); c.setLineWidth(w); c.addPath(p); c.strokePath() }
        func seg(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ col: CGColor, _ w: CGFloat, cap: CGLineCap = .round) {
            c.setLineCap(cap); c.setStrokeColor(col); c.setLineWidth(w); c.move(to: CGPoint(x: a.0, y: a.1)); c.addLine(to: CGPoint(x: b.0, y: b.1)); c.strokePath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ col: CGColor) { c.setFillColor(col); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        func hazard(_ p: CGPath, _ step: CGFloat) {
            let b = p.boundingBox
            c.saveGState(); c.addPath(p); c.clip()
            c.setFillColor(rgb(1, 0.82, 0.12)); c.fill(b)
            var x = b.minX - b.height
            while x < b.maxX { fill(path([(x, b.minY), (x + step / 2, b.minY), (x + step / 2 + b.height, b.maxY), (x + b.height, b.maxY)]), rgb(0.12, 0.12, 0.14)); x += step }
            c.restoreGState()
        }
        let chrome = [rgb(0.96, 0.97, 0.99), rgb(0.62, 0.66, 0.72), rgb(0.88, 0.90, 0.93), rgb(0.45, 0.48, 0.54)]
        let outline = rgb(0.35, 0.15, 0.02, 0.55)

        c.scaleBy(x: 4, y: 4); c.translateBy(x: 0, y: -54)

        // Frame, tank, mudflap
        grad(rect(-84, 15, 142, 8, 2), [rgb(0.30, 0.32, 0.37), rgb(0.13, 0.14, 0.17)])
        grad(rect(-15, 9, 34, 12, 5), chrome)
        for x in [-8, 11] as [CGFloat] { fill(rect(x, 9, 2, 12), rgb(0.25, 0.27, 0.32)) }
        fill(rect(-86, 5, 3, 14, 1), rgb(0.12, 0.13, 0.15))

        // Dump body with a load of salt
        let load = CGMutablePath()
        load.move(to: CGPoint(x: -86, y: 58)); load.addCurve(to: CGPoint(x: -16, y: 58), control1: CGPoint(x: -72, y: 78), control2: CGPoint(x: -34, y: 76)); load.closeSubpath()
        grad(load, [rgb(1, 1, 1), rgb(0.80, 0.87, 0.96)])
        let bed = path([(-84, 25), (-16, 25), (-14, 62), (-90, 62)], round: 2.5)
        grad(bed, [rgb(1.0, 0.64, 0.16), rgb(0.95, 0.47, 0.06), rgb(0.74, 0.31, 0.03)])
        for x in [-74, -60, -46, -32] as [CGFloat] {
            grad(rect(x, 27, 4.5, 30, 1), [rgb(1, 0.74, 0.30), rgb(0.82, 0.38, 0.04)])
            fill(rect(x + 4.5, 27, 1.2, 30), rgb(0.45, 0.18, 0.02, 0.45))
        }
        grad(rect(-91, 57, 79, 5.5, 2), [rgb(1, 0.80, 0.42), rgb(0.86, 0.42, 0.05)])
        hazard(rect(-83, 23, 66, 5, 1), 9)
        line(bed, outline, 0.8)
        fill(rect(-88, 30, 3, 6, 1), rgb(0.95, 0.12, 0.12)); fill(rect(-88, 37, 3, 4, 1), rgb(1, 0.72, 0.2))

        // Exhaust stack
        grad(rect(-13.5, 24, 5, 62, 1.5), chrome, across: true)
        fill(rect(-14.5, 44, 7, 22, 2), rgb(0.32, 0.34, 0.39))
        for y in stride(from: CGFloat(47), to: 65, by: 4) { fill(rect(-13.3, y, 4.6, 1.6, 0.6), rgb(0.14, 0.15, 0.18)) }

        // Cab and bonnet
        let cab = CGMutablePath()
        cab.move(to: CGPoint(x: -7, y: 20)); cab.addLine(to: CGPoint(x: -7, y: 76))
        cab.addQuadCurve(to: CGPoint(x: -2, y: 81), control: CGPoint(x: -7, y: 81)); cab.addLine(to: CGPoint(x: 20, y: 81))
        cab.addQuadCurve(to: CGPoint(x: 27, y: 77), control: CGPoint(x: 25, y: 81)); cab.addLine(to: CGPoint(x: 36, y: 53))
        cab.addQuadCurve(to: CGPoint(x: 60, y: 47), control: CGPoint(x: 54, y: 52)); cab.addQuadCurve(to: CGPoint(x: 64, y: 41), control: CGPoint(x: 64, y: 46))
        cab.addLine(to: CGPoint(x: 64, y: 20)); cab.closeSubpath()
        grad(cab, [rgb(1, 0.86, 0.36), rgb(1, 0.71, 0.13), rgb(0.93, 0.52, 0.05)], [0, 0.45, 1])
        c.saveGState(); c.addPath(cab); c.clip()
        fill(rect(-10, 35, 80, 4.5), rgb(1, 1, 1, 0.92)); fill(rect(-10, 31.5, 80, 2.2), rgb(0.80, 0.16, 0.13))
        fill(path([(-7, 79), (24, 79), (22, 81), (-7, 81)]), rgb(1, 1, 1, 0.55))
        // Wheel arch
        dot(42, 14, 19.5, rgb(0.10, 0.11, 0.13))
        c.restoreGState()
        line(cab, outline, 0.9)
        c.setStrokeColor(rgb(0.98, 0.62, 0.10)); c.setLineWidth(3); c.setLineCap(.butt)
        c.addArc(center: CGPoint(x: 42, y: 14), radius: 20.5, startAngle: 0.32, endAngle: .pi - 0.32, clockwise: false); c.strokePath()

        // Driver behind the glass
        let glass = path([(-2, 53), (-2, 76), (20, 76), (29, 53)], round: 2.5)
        grad(glass, [rgb(0.55, 0.80, 0.96), rgb(0.80, 0.93, 1.0)])
        c.saveGState(); c.addPath(glass); c.clip()
        fill(rect(3, 48, 15, 11, 5), rgb(0.16, 0.36, 0.62))
        dot(11, 63.5, 5, rgb(0.93, 0.74, 0.60))
        fill(rect(5.6, 65, 10.8, 5.5, 2.7), rgb(0.80, 0.17, 0.18)); fill(rect(5.2, 64, 11.6, 2.4, 1.2), rgb(1, 0.95, 0.90)); dot(11, 71, 1.9, rgb(1, 0.95, 0.90))
        dot(13.6, 63, 0.75, rgb(0.12, 0.12, 0.15))
        seg((21, 53), (23.5, 60), rgb(0.12, 0.13, 0.16), 1.6)
        fill(path([(0, 53), (6, 53), (14, 76), (8, 76)]), rgb(1, 1, 1, 0.30)); fill(path([(9, 53), (11, 53), (19, 76), (17, 76)]), rgb(1, 1, 1, 0.22))
        c.restoreGState()
        line(glass, rgb(0.17, 0.19, 0.23), 1.6)
        // Door, handle, steps, mirror, bonnet vents
        line(path([(-3, 24), (-3, 51), (22, 51), (22, 24)], round: 2), rgb(0.55, 0.28, 0.02, 0.6), 0.8)
        grad(rect(0, 45, 6, 2, 1), chrome)
        fill(rect(0, 17, 20, 3, 1), rgb(0.20, 0.22, 0.26)); fill(rect(1, 11, 18, 2.4, 1), rgb(0.55, 0.58, 0.63))
        seg((27, 60), (33, 62), rgb(0.15, 0.16, 0.19), 1.2); grad(rect(31.5, 56, 3.6, 10, 1.4), [rgb(0.30, 0.32, 0.37), rgb(0.12, 0.13, 0.15)])
        for i in 0..<3 { seg((40 + CGFloat(i) * 4.5, 46), (43 + CGFloat(i) * 4.5, 42), rgb(0.50, 0.26, 0.02, 0.8), 1.1) }
        // Grille, headlight, bumper
        grad(rect(60.5, 24, 4.5, 17, 1.4), chrome)
        for y in stride(from: CGFloat(26), to: 40, by: 3) { fill(rect(61.5, y, 3, 1.2), rgb(0.18, 0.19, 0.23)) }
        dot(58, 33.5, 5, rgb(0.55, 0.58, 0.64)); dot(58, 33.5, 3.9, rgb(1, 0.97, 0.74)); dot(57, 34.8, 1.4, rgb(1, 1, 1))
        fill(rect(55, 25, 5, 2.6, 1), rgb(1, 0.60, 0.12))
        grad(rect(57, 15, 11, 6.5, 2), chrome)

        // Beacon and marker lights
        fill(rect(-1, 81, 14, 2.6, 1), rgb(0.20, 0.22, 0.26))
        grad(rect(2, 83, 8, 7.5, 3.4), [rgb(1, 0.82, 0.40), rgb(1, 0.50, 0.04), rgb(0.85, 0.30, 0)])
        fill(rect(3.6, 85, 1.5, 3.6, 0.7), rgb(1, 0.96, 0.8, 0.9))
        for x in [16, 21] as [CGFloat] { fill(rect(x, 80.6, 3, 1.8, 0.8), rgb(1, 0.6, 0.15)) }

        // Push frame, hydraulic ram and the curved blade
        seg((58, 13), (76, 9), rgb(0.18, 0.20, 0.24), 5); seg((58, 13), (76, 9), rgb(0.42, 0.45, 0.50), 2)
        seg((64, 28), (71, 25), rgb(0.20, 0.22, 0.26), 5); seg((69, 25.6), (78, 22), rgb(0.86, 0.88, 0.92), 2.4)
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: 91, y: 1.5)); blade.addQuadCurve(to: CGPoint(x: 92, y: 45), control: CGPoint(x: 73, y: 21))
        blade.addLine(to: CGPoint(x: 86, y: 46)); blade.addQuadCurve(to: CGPoint(x: 84, y: 1.5), control: CGPoint(x: 65, y: 21)); blade.closeSubpath()
        grad(blade, [rgb(0.98, 0.38, 0.26), rgb(0.86, 0.17, 0.13), rgb(0.55, 0.06, 0.07)])
        c.saveGState(); c.addPath(blade); c.clip()
        let shine = CGMutablePath(); shine.move(to: CGPoint(x: 91, y: 3)); shine.addQuadCurve(to: CGPoint(x: 92, y: 45), control: CGPoint(x: 73, y: 21))
        line(shine, rgb(1, 0.75, 0.66, 0.9), 2.2)
        for y in [11, 21, 31] as [CGFloat] { fill(rect(70, y, 9, 1.6), rgb(0.38, 0.03, 0.05, 0.6)) }
        c.restoreGState()
        line(blade, rgb(0.35, 0.03, 0.05, 0.7), 0.8)
        grad(rect(82, 0, 13, 3.4, 1), chrome)
        seg((89, 45), (89, 57), rgb(0.25, 0.27, 0.31), 1); dot(89, 58, 2, rgb(1, 0.55, 0.08))
    }
}
