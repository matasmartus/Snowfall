import AppKit
import Carbon.HIToolbox
import QuartzCore
import ServiceManagement

final class Overlay {
    let window: NSWindow
    let layer = CAMetalLayer()
    let area: CGRect        // top-left based global rect

    init(screen: NSScreen, area: CGRect, device: MTLDevice) {
        self.area = area
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true        // every click goes to the app underneath
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.animationBehavior = .none
        let scale = screen.backingScaleFactor
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: area.width * scale, height: area.height * scale)
        layer.allowsNextDrawableTimeout = true
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.layer = layer
        view.wantsLayer = true
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        window.orderFrontRegardless()
    }
}

/// An invisible patch kept under the pointer while it is over snow you can pick up.
final class HandView: NSView {
    var onPress: (() -> Void)?, onRelease: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?() }
    override func mouseUp(with event: NSEvent) { onRelease?() }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let sim = Sim()
    private var renderer: Renderer!
    private var overlays: [Overlay] = []
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var lastPoll: CFTimeInterval = 0
    private var lastChange: CFTimeInterval = 0
    private var lastPrune: CFTimeInterval = 0
    private var primaryHeight: CGFloat = 0
    private var status: NSStatusItem!
    private var scraper: NSPanel!
    private var scraperView: ScraperView!
    private var hand: NSPanel!
    private var handHeld = false
    private var testCursor: CGPoint?
    private var testOption = false
    private var hotKey: EventHotKeyRef?
    private let defaults = UserDefaults.standard
    private let myPID = Int(ProcessInfo.processInfo.processIdentifier)

    func applicationDidFinishLaunching(_ n: Notification) {
        // Only one copy at a time, or the snow would be drawn twice.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1,
           !CommandLine.arguments.contains("--livetest") { NSApp.terminate(nil); return }
        do { renderer = try Renderer() } catch {
            let a = NSAlert(); a.messageText = "Snowfall couldn't start"; a.informativeText = error.localizedDescription
            a.runModal(); NSApp.terminate(nil); return
        }
        defaults.register(defaults: ["intensity": Intensity.steady.rawValue, "scraper": true, "plow": true, "rate": 1.0])
        sim.intensity = Intensity(rawValue: defaults.integer(forKey: "intensity")) ?? .steady
        sim.rate = Float(defaults.double(forKey: "rate"))
        sim.plowVisits = defaults.bool(forKey: "plow")
        makeHand()
        makeScraper()
        makeStatusItem()
        registerHotKey()
        rebuild()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if CommandLine.arguments.contains("--livetest") { liveTest(); return }
        if !defaults.bool(forKey: "welcomed2") {
            defaults.set(true, forKey: "welcomed2")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.welcome() }
        }
    }

    private func welcome() {
        let a = NSAlert()
        a.messageText = "It's snowing!"
        a.informativeText = """
        Snow lands on your windows and builds up over the next several minutes. Snow lying over a window's contents never blocks your clicks.

        Snowballs: press on piled-up snow and drag to roll one. To use snow that covers a window's contents, hold Option while you drag. Stack three snowballs to make a snowman.

        Clearing: drag the scraper through the snow (Control-Option-S brings it to your pointer), or wait for the snowplow.

        Everything else, including Quit, is in the snowflake menu at the top of the screen.
        """
        a.addButton(withTitle: "Let It Snow")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: displays

    @objc private func rebuild() {
        link?.invalidate(); link = nil
        overlays.forEach { $0.window.close() }
        overlays.removeAll()
        let screens = NSScreen.screens
        guard let main = screens.first else { return }
        primaryHeight = main.frame.maxY
        var infos: [ScreenInfo] = []
        for s in screens {
            let f = CGRect(x: s.frame.minX, y: primaryHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            infos.append(ScreenInfo(id: id, frame: f, menuBottom: primaryHeight - s.visibleFrame.maxY))
            overlays.append(Overlay(screen: s, area: f, device: renderer.device))
        }
        sim.setScreens(infos)
        if !screens.contains(where: { $0.frame.insetBy(dx: -5, dy: -5).contains(scraperView.blade) }) { parkScraper() }
        last = 0
        let l = overlays[0].window.contentView!.displayLink(target: self, selector: #selector(frame(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    // MARK: frame loop

    @objc private func frame(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = last == 0 ? 1.0 / 60 : min(0.05, now - last)
        last = now
        // Follow windows every frame while something moves, otherwise check less often.
        let busy = NSEvent.pressedMouseButtons != 0 || now - lastChange < 1
        if now - lastPoll > (busy ? 0 : 0.1) { poll(now) }
        if now - lastPrune > 20 { lastPrune = now; let ids = allWindowIDs(); sim.prune { ids.contains($0) } }
        followCursor(dt)
        sim.step(Float(dt))
        scraperView.tick(dt)
        renderer.build(sim)
        for o in overlays {
            guard let d = o.layer.nextDrawable() else { continue }
            renderer.draw(to: d.texture, area: o.area, present: d)
        }
    }

    private func allWindowIDs() -> Set<UInt32> {
        let l = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(l.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
    }

    private func poll(_ now: CFTimeInterval) {
        let dt = lastPoll == 0 ? 0 : Float(now - lastPoll)
        lastPoll = now
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        let top = Int(CGWindowLevelForKey(.dockWindow)) - 1
        var list: [WindowInfo] = []
        for w in raw {
            guard let layer = w[kCGWindowLayer as String] as? Int, layer >= 0, layer < top,
                  let pid = w[kCGWindowOwnerPID as String] as? Int, pid != myPID,
                  // Invisible helper windows that macOS uses for tiling and Stage Manager.
                  !["WindowManager", "Dock", "Window Server"].contains(w[kCGWindowOwnerName as String] as? String ?? ""),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width >= 120, r.height >= 60 else { continue }
            list.append(WindowInfo(id: id, frame: r))
        }
        let changed = list.count != sim.windows.count || zip(list, sim.windows).contains { $0.id != $1.id || $0.frame != $1.frame }
        if changed { lastChange = now }
        var all: Set<UInt32>?
        sim.sync(list, dt: dt) { id in
            if all == nil { all = allWindowIDs() }
            return all!.contains(id)
        }
    }

    // MARK: cursor

    private func makeHand() {
        let v = HandView(frame: CGRect(x: 0, y: 0, width: 48, height: 48))
        hand = NSPanel(contentRect: v.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hand.isReleasedWhenClosed = false
        hand.isOpaque = false
        hand.backgroundColor = .clear
        hand.hasShadow = false
        hand.hidesOnDeactivate = false
        hand.ignoresMouseEvents = true
        hand.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        hand.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hand.contentView = v
        v.onPress = { [unowned self] in handHeld = true; sim.grab(flipped(testCursor ?? NSEvent.mouseLocation)) }
        v.onRelease = { [unowned self] in handHeld = false; sim.release() }
    }

    private func flipped(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }

    private func followCursor(_ dt: Double) {
        let m = testCursor ?? NSEvent.mouseLocation, p = flipped(m)
        sim.moveCursor(to: p, dt: Float(dt))
        let pressed = NSEvent.pressedMouseButtons != 0
        if handHeld {
            // Safety net in case the release was never delivered.
            if !pressed && testCursor == nil { handHeld = false; sim.release() }
            return
        }
        if pressed { return }           // a drag that began elsewhere belongs to that app
        if !scraperView.held && sim.canGrab(p, force: testOption || NSEvent.modifierFlags.contains(.option)) {
            hand.setFrameOrigin(CGPoint(x: m.x - 24, y: m.y - 24))
            if hand.ignoresMouseEvents { hand.ignoresMouseEvents = false; hand.orderFrontRegardless() }
        } else if !hand.ignoresMouseEvents {
            hand.ignoresMouseEvents = true
            hand.orderOut(nil)
        }
    }

    // MARK: scraper

    private func makeScraper() {
        scraperView = ScraperView(frame: CGRect(origin: .zero, size: ScraperView.size))
        scraper = NSPanel(contentRect: scraperView.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        scraper.isReleasedWhenClosed = false
        scraper.isOpaque = false
        scraper.backgroundColor = .clear
        scraper.hasShadow = false
        scraper.hidesOnDeactivate = false
        scraper.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        scraper.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        scraper.contentView = scraperView
        scraperView.onDrag = { [unowned self] a, b in
            func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: self.primaryHeight - p.y) }
            self.sim.scrape(from: flip(a), to: flip(b), halfWidth: ScraperView.halfWidth, height: ScraperView.bladeHeight)
        }
        parkScraper()
        if defaults.bool(forKey: "scraper") { scraper.orderFrontRegardless() }
    }

    private func parkScraper() {
        guard let v = NSScreen.screens.first?.visibleFrame else { return }
        scraperView.moveBlade(to: CGPoint(x: v.maxX - 80, y: v.minY + 60))
    }

    @objc func summonScraper() {
        guard !scraperView.held else { return }
        let m = NSEvent.mouseLocation
        defaults.set(true, forKey: "scraper")
        scraperView.moveBlade(to: CGPoint(x: m.x, y: m.y - 10))
        scraper.orderFrontRegardless()
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().summonScraper()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey),
                            EventHotKeyID(signature: 0x534E4F57, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }

    // MARK: menu

    private func makeStatusItem() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snowfall")
        let m = NSMenu(); m.delegate = self
        status.menu = m
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ title: String, _ sel: Selector, on: Bool? = nil, to menu: NSMenu) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            if let on { i.state = on ? .on : .off }
            menu.addItem(i)
            return i
        }
        _ = add("Snowing", #selector(toggleSnow), on: sim.snowing, to: m)
        let sub = NSMenu()
        for v in Intensity.allCases { add(v.title, #selector(setIntensity(_:)), on: v == sim.intensity, to: sub).tag = v.rawValue }
        let si = NSMenuItem(title: "Snowfall", action: nil, keyEquivalent: ""); si.submenu = sub
        m.addItem(si)
        m.addItem(.separator())
        let s = add("Bring Scraper to Pointer", #selector(summonScraper), to: m)
        s.keyEquivalent = "s"; s.keyEquivalentModifierMask = [.control, .option]
        _ = add("Show Scraper", #selector(toggleScraper), on: scraper.isVisible, to: m)
        m.addItem(.separator())
        _ = add("Send Snowplow Now", #selector(sendPlow), to: m)
        _ = add("Snowplow Visits", #selector(togglePlow), on: sim.plowVisits, to: m)
        _ = add("Clear All Snow", #selector(clear), to: m)
        m.addItem(.separator())
        _ = add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled, to: m)
        let q = NSMenuItem(title: "Quit Snowfall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(q)
    }

    @objc private func toggleSnow() { sim.snowing.toggle() }
    @objc private func setIntensity(_ i: NSMenuItem) {
        sim.intensity = Intensity(rawValue: i.tag) ?? .steady
        defaults.set(i.tag, forKey: "intensity")
    }
    @objc private func toggleScraper() {
        let show = !scraper.isVisible
        defaults.set(show, forKey: "scraper")
        if show { parkScraper(); scraper.orderFrontRegardless() } else { scraper.orderOut(nil) }
    }
    @objc private func sendPlow() { sim.sendPlow() }
    @objc private func togglePlow() { sim.plowVisits.toggle(); defaults.set(sim.plowVisits, forKey: "plow") }
    @objc private func clear() { sim.clearAll() }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Couldn't change the login setting"
            a.informativeText = "Move Snowfall to your Applications folder and try again.\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true); a.runModal()
        }
    }

    // MARK: live test

    /// Runs on the real desktop with fast snow, then drives the scraper with synthetic drags.
    private func liveTest() {
        setbuf(stdout, nil)
        sim.rate = 25
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [self] in
            let f = NSScreen.screens[0].frame
            let tops = sim.windows.compactMap { sim.piles[$0.id]?.maxHeight }
            print("windows tracked:", sim.windows.count, "deepest:", tops.max() ?? 0, "ground:", sim.grounds[0].maxHeight)
            let own = Set(overlays.map { $0.window.windowNumber })
            var blocked = 0
            for x in stride(from: f.minX + 5, to: f.maxX, by: 40) { for y in stride(from: f.minY + 5, to: f.maxY, by: 40) {
                if own.contains(NSWindow.windowNumber(at: CGPoint(x: x, y: y), belowWindowWithWindowNumber: 0)) { blocked += 1 }
            } }
            print("points where the snow layer blocks clicks:", blocked)
            let grab = CGPoint(x: scraperView.blade.x, y: scraperView.blade.y + 12)
            print("scraper can be grabbed:", NSWindow.windowNumber(at: grab, belowWindowWithWindowNumber: 0) == scraper.windowNumber)
            func send(_ t: NSEvent.EventType, _ p: CGPoint) {
                scraperView.testPointer = p
                let local = scraper.convertPoint(fromScreen: grab)
                scraper.sendEvent(NSEvent.mouseEvent(with: t, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: scraper.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            func press(_ t: NSEvent.EventType) {
                hand.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: 24, y: 24), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: hand.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            let free = stride(from: f.minX + 100, to: f.maxX - 100, by: 10).lazy.map { CGPoint(x: $0, y: f.minY + 12) }
                .first { self.sim.canGrab(self.flipped($0), force: false) }
            print("open snow to grab:", free as Any)
            let spot = free ?? CGPoint(x: f.midX, y: f.minY + 12)
            testOption = free == nil
            print("needs Option here:", testOption)
            testCursor = spot               // the frame loop now keeps the hand here by itself
            RunLoop.main.run(until: Date() + 0.5)
            print("hand catches the press:", NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: 0) == hand.windowNumber)
            press(.leftMouseDown)
            for k in 0..<40 { sim.moveCursor(to: flipped(CGPoint(x: spot.x + CGFloat(k) * 6, y: spot.y)), dt: 1 / 60) }
            print("rolled snowball radius:", sim.stacks.last?.radii ?? [])
            press(.leftMouseUp); testCursor = nil; testOption = false
            print("released:", !sim.stacks.contains { $0.held }, "plow sent:", sim.sendPlow())
            sim.snowing = false; sim.rate = 0
            let before = sim.grounds[0].total
            send(.leftMouseDown, CGPoint(x: f.minX, y: f.minY + 10))
            var x = f.minX
            Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { t in
                x += 14
                send(.leftMouseDragged, CGPoint(x: x, y: f.minY + 10))
                if x > f.maxX { t.invalidate(); send(.leftMouseUp, CGPoint(x: x, y: f.minY + 10))
                    print("ground snow before/after dragging:", before, self.sim.grounds[0].total); NSApp.terminate(nil) }
            }
        }
    }

    // Opening the app again shows its menu, in case the menu bar icon is hidden by the notch.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        status.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return false
    }
}

if CommandLine.arguments.contains("--selftest") {
    exit(selfTest(CommandLine.arguments.last!) ? 0 : 1)
}
if CommandLine.arguments.contains("--export-art"), let c = Sprite.bitmap(), let d = c.data {
    // Artwork shared with the Windows version: raw premultiplied RGBA, top row first.
    try! Data(bytes: d, count: c.bytesPerRow * c.height).write(to: URL(fileURLWithPath: CommandLine.arguments.last!))
    exit(0)
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
