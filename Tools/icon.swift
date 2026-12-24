import AppKit
let out = CommandLine.arguments[1]
func render(_ px: Int) -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
    func grad(_ a: CGColor, _ b: CGColor, _ y0: CGFloat, _ y1: CGFloat) {
        c.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [a, b] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)); c.clip()
    grad(col(0.20, 0.42, 0.75), col(0.07, 0.15, 0.35), 924, 100)
    // window
    c.setFillColor(col(0.93, 0.95, 0.98))
    c.addPath(CGPath(roundedRect: CGRect(x: 230, y: 40, width: 564, height: 480), cornerWidth: 50, cornerHeight: 50, transform: nil)); c.fillPath()
    for (i, k) in [col(1, 0.37, 0.34), col(1, 0.74, 0.18), col(0.16, 0.78, 0.25)].enumerated() {
        c.setFillColor(k); c.fillEllipse(in: CGRect(x: 285 + i * 78, y: 372, width: 50, height: 50))
    }
    // drift
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 196, y: 505))
    p.addCurve(to: CGPoint(x: 470, y: 665), control1: CGPoint(x: 230, y: 600), control2: CGPoint(x: 340, y: 670))
    p.addCurve(to: CGPoint(x: 828, y: 505), control1: CGPoint(x: 640, y: 660), control2: CGPoint(x: 790, y: 640))
    p.addCurve(to: CGPoint(x: 640, y: 470), control1: CGPoint(x: 800, y: 430), control2: CGPoint(x: 700, y: 440))
    p.addCurve(to: CGPoint(x: 400, y: 475), control1: CGPoint(x: 560, y: 515), control2: CGPoint(x: 480, y: 440))
    p.addCurve(to: CGPoint(x: 196, y: 505), control1: CGPoint(x: 320, y: 510), control2: CGPoint(x: 215, y: 430))
    c.saveGState(); c.addPath(p); c.clip(); grad(col(1, 1, 1), col(0.76, 0.86, 0.98), 640, 460); c.restoreGState()
    c.setFillColor(col(1, 1, 1))
    for (x, y, r) in [(230, 790, 22), (370, 850, 14), (420, 740, 26), (570, 830, 24), (690, 740, 16), (790, 820, 26), (850, 660, 18), (165, 640, 16), (300, 690, 12)] as [(CGFloat, CGFloat, CGFloat)] {
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! render(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try! render(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
