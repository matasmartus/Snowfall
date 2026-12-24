import AppKit

/// Draws the scraper. The origin is the bottom-centre of the blade, y pointing up.
func drawScraper(in c: CGContext) {
    func rr(_ r: CGRect, _ rad: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil) }
    let space = CGColorSpaceCreateDeviceRGB()
    func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
    func fill(_ path: CGPath, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
        c.saveGState(); c.addPath(path); c.clip()
        let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    let blade = CGMutablePath()
    blade.move(to: CGPoint(x: -38, y: 0)); blade.addLine(to: CGPoint(x: 38, y: 0))
    blade.addLine(to: CGPoint(x: 31, y: 24)); blade.addLine(to: CGPoint(x: -31, y: 24)); blade.closeSubpath()
    let shaft = rr(CGRect(x: -5, y: 30, width: 10, height: 50), 3)
    let grip = rr(CGRect(x: -9, y: 72, width: 18, height: 60), 9)
    let collar = rr(CGRect(x: -33, y: 20, width: 66, height: 14), 5)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: CGColor(gray: 0, alpha: 0.4))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    fill(shaft, [col(0.55, 0.60, 0.67), col(0.88, 0.91, 0.94), col(0.55, 0.60, 0.67)], CGPoint(x: -5, y: 0), CGPoint(x: 5, y: 0))
    fill(blade, [col(0.99, 0.73, 0.22), col(0.93, 0.50, 0.10)], CGPoint(x: 0, y: 24), .zero)
    fill(collar, [col(0.24, 0.29, 0.38), col(0.13, 0.16, 0.22)], CGPoint(x: 0, y: 34), CGPoint(x: 0, y: 20))
    fill(grip, [col(0.72, 0.13, 0.16), col(0.92, 0.27, 0.28), col(0.66, 0.10, 0.14)], CGPoint(x: -9, y: 0), CGPoint(x: 9, y: 0))
    c.setStrokeColor(CGColor(red: 0.45, green: 0.05, blue: 0.08, alpha: 0.55)); c.setLineWidth(2)
    for i in 0..<5 { let y = 86 + CGFloat(i) * 8; c.move(to: CGPoint(x: -6, y: y)); c.addLine(to: CGPoint(x: 6, y: y)) }
    c.strokePath()
    c.setStrokeColor(CGColor(red: 1, green: 0.93, blue: 0.7, alpha: 0.9)); c.setLineWidth(1.5)
    c.move(to: CGPoint(x: -36, y: 1)); c.addLine(to: CGPoint(x: 36, y: 1)); c.strokePath()
    c.endTransparencyLayer()
    c.restoreGState()
}

final class ScraperView: NSView {
    static let size = CGSize(width: 190, height: 180)
    static let bladePoint = CGPoint(x: 95, y: 26)       // bottom-centre of the blade in the view
    static let halfWidth: CGFloat = 38
    static let bladeHeight: CGFloat = 28
    var onDrag: ((CGPoint, CGPoint) -> Void)?           // blade positions in AppKit screen points
    private var tilt: CGFloat = 0
    private var target: CGFloat = 0
    private(set) var held = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.translateBy(x: Self.bladePoint.x, y: Self.bladePoint.y)
        c.rotate(by: tilt)
        drawScraper(in: c)
    }

    var blade: CGPoint {
        let o = window?.frame.origin ?? .zero
        return CGPoint(x: o.x + Self.bladePoint.x, y: o.y + Self.bladePoint.y)
    }
    func moveBlade(to p: CGPoint) {
        window?.setFrameOrigin(CGPoint(x: p.x - Self.bladePoint.x, y: p.y - Self.bladePoint.y))
    }

    // The blade snaps to the pointer when grabbed, so it can reach every screen edge.
    var testPointer: CGPoint?                            // stands in for the mouse in --livetest
    private var pointer: CGPoint {
        let m = testPointer ?? NSEvent.mouseLocation
        return CGPoint(x: m.x, y: m.y - 10)
    }
    override func mouseDown(with event: NSEvent) { held = true; NSCursor.closedHand.set(); moveBlade(to: pointer) }
    override func mouseDragged(with event: NSEvent) {
        let a = blade, b = pointer
        moveBlade(to: b)
        target = max(-0.4, min(0.4, (a.x - b.x) * 0.03))
        onDrag?(a, b)
    }
    override func mouseUp(with event: NSEvent) { held = false; target = 0; NSCursor.openHand.set() }

    func tick(_ dt: CGFloat) {
        let next = tilt + (target - tilt) * min(1, dt * 12)
        target *= 1 - min(1, dt * 4)
        if abs(next - tilt) > 0.0008 { tilt = next; needsDisplay = true }
    }
}
