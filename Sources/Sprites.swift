import CoreGraphics
import Metal

/// Pictures for the plow and the snowman's outfit, drawn once into a single texture.
enum Sprite: CaseIterable {
    case plow, wheel, glow, hat, face, scarf, buttons, arm, beam, scraper
    static let atlas = CGSize(width: 1024, height: 1280)

    /// Position in the 1024×1280 atlas, in pixels from the top-left.
    var cell: CGRect {
        switch self {
        case .plow: return CGRect(x: 0, y: 0, width: 800, height: 480)
        case .wheel: return CGRect(x: 820, y: 0, width: 160, height: 160)
        case .glow: return CGRect(x: 820, y: 170, width: 200, height: 200)
        case .hat: return CGRect(x: 0, y: 500, width: 260, height: 220)
        case .face: return CGRect(x: 270, y: 500, width: 280, height: 220)
        case .scarf: return CGRect(x: 560, y: 500, width: 280, height: 190)
        case .buttons: return CGRect(x: 850, y: 500, width: 80, height: 200)
        case .arm: return CGRect(x: 0, y: 740, width: 260, height: 160)
        case .beam: return CGRect(x: 280, y: 740, width: 400, height: 160)
        case .scraper: return CGRect(x: 740, y: 740, width: 270, height: 440)
        }
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }

    private func draw(_ c: CGContext) {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { Sprite.rgb(r, g, b, a) }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ col: CGColor) {
            c.setFillColor(col); c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)); c.fillPath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ col: CGColor) { c.setFillColor(col); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        func poly(_ pts: [(CGFloat, CGFloat)], _ col: CGColor) {
            c.setFillColor(col); c.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) }); c.closePath(); c.fillPath()
        }
        switch self {
        case .plow: Sprite.drawPlow(c)
        case .beam:
            c.move(to: CGPoint(x: -196, y: 8)); c.addLine(to: CGPoint(x: 196, y: 74)); c.addLine(to: CGPoint(x: 196, y: -76)); c.addLine(to: CGPoint(x: -196, y: -8)); c.closePath(); c.clip()
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(1, 0.96, 0.72, 0.55), rgb(1, 0.96, 0.72, 0)] as CFArray, locations: nil)!
            c.drawRadialGradient(g, startCenter: CGPoint(x: -196, y: 0), startRadius: 0, endCenter: CGPoint(x: -196, y: 0), endRadius: 385, options: [])
        case .scraper:      // 3 px per point, blade edge near the bottom
            c.scaleBy(x: 3, y: 3); c.translateBy(x: 0, y: -66); drawScraper(in: c)
        case .wheel:
            dot(0, 0, 76, rgb(0.07, 0.08, 0.09))
            c.setStrokeColor(rgb(0.20, 0.21, 0.24)); c.setLineWidth(7)
            for i in 0..<22 { let a = CGFloat(i) * .pi / 11; c.move(to: CGPoint(x: cos(a) * 66, y: sin(a) * 66)); c.addLine(to: CGPoint(x: cos(a + 0.09) * 76, y: sin(a + 0.09) * 76)) }
            c.strokePath()
            dot(0, 0, 58, rgb(0.15, 0.16, 0.18)); dot(0, 0, 44, rgb(0.50, 0.53, 0.58)); dot(0, 0, 40, rgb(0.84, 0.86, 0.90))
            for i in 0..<6 { let a = CGFloat(i) * .pi / 3; dot(cos(a) * 28, sin(a) * 28, 7, rgb(0.22, 0.24, 0.28)) }
            dot(0, 0, 15, rgb(0.58, 0.61, 0.66)); dot(-3, 3, 8, rgb(0.95, 0.96, 0.98))
        case .glow:
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(1, 0.72, 0.25, 0.95), rgb(1, 0.5, 0.05, 0.35), rgb(1, 0.4, 0, 0)] as CFArray, locations: [0, 0.3, 1])!
            c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 98, options: [])
        case .hat:
            box(-118, -100, 236, 30, 14, rgb(0.11, 0.12, 0.16))
            poly([(-74, -80), (74, -80), (82, 100), (-82, 100)], rgb(0.15, 0.16, 0.21))
            poly([(-74, -72), (74, -72), (76, -34), (-76, -34)], rgb(0.80, 0.16, 0.18))
            poly([(-60, -30), (-46, -30), (-50, 92), (-66, 92)], rgb(0.27, 0.29, 0.36))
        case .face:         // 100 px = one head radius
            for x in [-30, 34] as [CGFloat] { dot(x, 26, 12, rgb(0.10, 0.11, 0.14)); dot(x + 4, 31, 4, rgb(1, 1, 1)) }
            for i in 0..<5 { let a = -2.45 + CGFloat(i) * 0.44; dot(4 + cos(a) * 52, -2 + sin(a) * 52, 6, rgb(0.13, 0.14, 0.17)) }
            poly([(0, 13), (118, -12), (0, -15)], rgb(0.97, 0.50, 0.10)); dot(0, -1, 14, rgb(0.97, 0.50, 0.10))
            poly([(6, -14), (118, -12), (0, -5)], rgb(0.85, 0.38, 0.05))
        case .scarf:
            let red = rgb(0.84, 0.17, 0.20), dark = rgb(0.66, 0.09, 0.13), cream = rgb(1, 0.92, 0.85)
            poly([(-72, 20), (-28, 20), (-38, -88), (-82, -84)], dark)
            box(-80, -60, 42, 9, 0, cream); box(-78, -30, 42, 9, 0, cream)
            c.setStrokeColor(red); c.setLineWidth(44); c.setLineCap(.round)
            c.move(to: CGPoint(x: -108, y: 40)); c.addQuadCurve(to: CGPoint(x: 108, y: 40), control: CGPoint(x: 0, y: -14)); c.strokePath()
            c.setStrokeColor(cream); c.setLineWidth(9); c.setLineCap(.butt)
            for x in [-70, 0, 70] as [CGFloat] { c.move(to: CGPoint(x: x - 4, y: x == 0 ? 34 : 45)); c.addLine(to: CGPoint(x: x + 4, y: x == 0 ? -8 : 4)) }
            c.strokePath()
        case .buttons:
            for y in [58, 0, -58] as [CGFloat] { dot(0, y, 15, rgb(0.12, 0.13, 0.17)); dot(-4, y + 5, 4, rgb(0.5, 0.53, 0.6)) }
        case .arm:          // shoulder at the left edge, hand at the right
            c.setStrokeColor(rgb(0.38, 0.24, 0.13)); c.setLineCap(.round); c.setLineJoin(.round); c.setLineWidth(12)
            c.move(to: CGPoint(x: -120, y: -30)); c.addLine(to: CGPoint(x: -20, y: -6)); c.addLine(to: CGPoint(x: 70, y: 30)); c.strokePath()
            c.setLineWidth(8)
            for e in [(112, 62), (118, 26), (88, 68)] as [(CGFloat, CGFloat)] { c.move(to: CGPoint(x: 64, y: 28)); c.addLine(to: CGPoint(x: e.0, y: e.1)) }
            c.strokePath()
        }
    }

    /// Premultiplied RGBA pixels of the whole atlas.
    static func bitmap() -> CGContext? {
        let W = Int(atlas.width), H = Int(atlas.height)
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for s in allCases {
            c.saveGState()
            let r = s.cell
            c.translateBy(x: r.midX, y: CGFloat(H) - r.midY)
            c.clip(to: CGRect(x: -r.width / 2, y: -r.height / 2, width: r.width, height: r.height))
            s.draw(c)
            c.restoreGState()
        }
        return c
    }

    static func texture(_ device: MTLDevice, _ queue: MTLCommandQueue) -> MTLTexture? {
        guard let c = bitmap(), let data = c.data else { return nil }
        let W = c.width, H = c.height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: W, height: H, mipmapped: true)
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: data, bytesPerRow: W * 4)
        if let cb = queue.makeCommandBuffer(), let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding(); cb.commit() }
        return t
    }
}
