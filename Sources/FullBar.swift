import Cocoa

// MARK: - Using the whole Touch Bar
//
// With "Use the whole Touch Bar" on, the bar is presented without the Control Strip (the same
// placement MTMR uses) and sized to the real Touch Bar width. It is laid out in zones, following
// Apple's Touch Bar guidance (16 pt between groups, controls the full bar height, dark bezels,
// blue only for the default action):
//
//   [ mascot | status text | live gauges | session chips | Open  Details  Hide ]
//
// When Claude asks for permission (and the menu toggle is on), the gauges and chips make room
// for Deny (tap) and Allow (hold, so a stray touch can't approve anything).

struct Approval: Equatable {
    let id: String, sid: String, tool: String, summary: String

    var toolTitle: String {
        guard tool.hasPrefix("mcp__") else { return tool.isEmpty ? "this" : tool }
        return (tool.components(separatedBy: "__").last ?? tool).replacingOccurrences(of: "_", with: " ")
    }
}

// MARK: Private Touch Bar calls (guarded: any of them may be missing on a future macOS)

extension PrivateTouchBar {
    private static let dfrFoundation = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    /// placement 1 hides the Control Strip and gives the app the whole bar.
    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier, fullWidth: Bool) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return present(bar, trayId: trayId) }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, fullWidth ? 1 : 0, trayId.rawValue as NSString)
    }

    static var canPresentFullWidth: Bool {
        class_getClassMethod(NSTouchBar.self, NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")) != nil
    }

    /// The real Touch Bar width in points (1004 on the 2019 16" MacBook Pro). The older
    /// DFRGetScreenSize reports the first-generation 1085 on some Macs, so it isn't used.
    static func screenWidth() -> CGFloat? {
        guard let h = dfrFoundation, let getMain = dlsym(h, "DFRTouchBarGetMain"),
              let getSize = dlsym(h, "DFRTouchBarGetScreenSize") else { return nil }
        typealias Main = @convention(c) () -> UnsafeMutableRawPointer?
        typealias Size = @convention(c) (UnsafeMutableRawPointer?) -> CGSize
        guard let display = unsafeBitCast(getMain, to: Main.self)() else { return nil }
        let size = unsafeBitCast(getSize, to: Size.self)(display)
        return size.width > 300 ? size.width : nil
    }
}

// MARK: Layout and drawing

struct BarLayout {
    var full = false
    var textEnd: CGFloat = 0
    var gauges: CGRect?
    var chips: [(rect: CGRect, id: String, mood: Mood, project: String)] = []
    var open: CGRect?, details: CGRect?, hide: CGRect?
    var deny: CGRect?, allow: CGRect?
}

extension MascotView {
    var isFullBar: Bool { !compact && barWidth > 700 }

    func barLayout() -> BarLayout {
        let w = bounds.width
        var l = BarLayout(full: isFullBar, textEnd: w)
        let asking = model.approval != nil
        let h = bounds.height
        func box(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 1, width: width, height: h - 2) }
        if l.full {
            var right = w - 6
            let bw: CGFloat = 40
            l.hide = box(right - bw, bw); right -= bw + 4
            l.details = box(right - bw, bw); right -= bw + 4
            l.open = box(right - bw, bw); right -= bw + 16
            if asking {
                l.allow = box(right - 132, 132); right -= 132 + 8
                l.deny = box(right - 84, 84); right -= 84 + 16
            } else {
                let chipW: CGFloat = 104
                for s in model.otherSessions.prefix(3).reversed() {
                    l.chips.insert((box(right - chipW, chipW), s.id, s.mood, s.project), at: 0)
                    right -= chipW + 6
                }
                if !l.chips.isEmpty { right -= 10 }
                let gw = min(300, right - 380)            // keep room for the status text
                if gw > 120 { l.gauges = CGRect(x: right - gw, y: 0, width: gw, height: h); right -= gw + 16 }
            }
            l.textEnd = right
        } else if asking {
            l.allow = box(w - 6 - 112, 112)
            l.deny = box(w - 6 - 112 - 8 - 70, 70)
            l.textEnd = l.deny!.minX - 8
        }
        return l
    }

    /// The parts that move every frame: the mascot's stage and the chips' mini mascots. The rest
    /// (text, gauges, buttons) only changes a few times a second, so frames redraw just these.
    func animatedRect() -> NSRect {
        var r = NSRect(x: 0, y: 0, width: 112, height: bounds.height)
        for chip in barLayout().chips { r = r.union(NSRect(x: chip.rect.minX, y: 0, width: 36, height: bounds.height)) }
        return r
    }

    func drawBar(_ c: CGContext, dirty: NSRect) {
        let l = barLayout()
        var sc = model.scene()
        if l.full || model.approval != nil { sc.others = [] }        // chips (or buttons) take their place
        Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: l.textEnd, height: bounds.height), scene: sc, compact: false)
        guard dirty.maxX > 112 else { return }                        // a stage-only frame

        if let g = l.gauges, dirty.intersects(g) {
            let (d, lim) = model.detailInfo()
            if d != nil {
                c.saveGState()
                c.clip(to: g)
                DetailsRenderer.draw(c, bounds: CGRect(x: g.minX - 54, y: g.minY, width: g.width + 54, height: g.height), details: d, limits: lim)
                c.restoreGState()
            }
        }
        for chip in l.chips where dirty.intersects(chip.rect) { drawChip(c, chip.rect, mood: chip.mood, project: chip.project, t: sc.t) }
        if let r = l.open { drawButton(c, r, symbol: "arrow.up.forward.app") }
        if let r = l.details { drawButton(c, r, symbol: showingDetails ? "info.circle.fill" : "info.circle") }
        if let r = l.hide { drawButton(c, r, symbol: "chevron.right.2") }
        if let r = l.deny { drawButton(c, r, title: "Deny") }
        if let r = l.allow {
            let flash = CACurrentMediaTime() < allowFlashUntil
            drawButton(c, r, title: flash ? "Hold to allow…" : "Hold to Allow",
                       fill: NSColor.systemBlue.withAlphaComponent(flash ? 1 : 0.85))
        }
    }

    /// A tap on a control. Returns false when the tap is for the mascot instead.
    func handleTap(x: CGFloat) -> Bool {
        let l = barLayout()
        func hit(_ r: CGRect?) -> Bool { r.map { x >= $0.minX && x <= $0.maxX } ?? false }
        if hit(l.deny) { model.answer(allow: false); return true }
        if hit(l.allow) { allowFlashUntil = CACurrentMediaTime() + 1.5; return true }
        if let chip = l.chips.first(where: { hit($0.rect) }) { model.activate(sid: chip.id); return true }
        if hit(l.open) { model.activateFocusApp(); return true }
        if hit(l.details) || hit(l.gauges) { toggleDetails(); return true }
        if hit(l.hide) { onHide?(); return true }
        return x > l.textEnd                                   // gaps between controls do nothing
    }

    /// Touch and hold. Only Allow uses it; elsewhere it shows the session details as before.
    func handleHold(x: CGFloat) -> Bool {
        guard let a = barLayout().allow, x >= a.minX, x <= a.maxX else { return false }
        model.answer(allow: true)
        return true
    }

    // MARK: Pieces

    private static var symbolCache: [String: NSImage] = [:]

    private func drawButton(_ c: CGContext, _ r: CGRect, symbol: String? = nil, title: String? = nil,
                            fill: NSColor = NSColor(white: 1, alpha: 0.16)) {
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        fill.setFill()
        path.fill()
        if let symbol, let img = Self.tintedSymbol(symbol) {
            img.draw(in: NSRect(x: r.midX - img.size.width / 2, y: r.midY - img.size.height / 2,
                                width: img.size.width, height: img.size.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if let title {
            let s = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white,
            ])
            let sz = s.size()
            s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
        }
    }

    private static func tintedSymbol(_ name: String) -> NSImage? {
        if let img = symbolCache[name] { return img }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) else { return nil }
        let img = NSImage(size: base.size, flipped: false) { r in
            base.draw(in: r)
            NSColor.white.set()
            r.fill(using: .sourceAtop)
            return true
        }
        symbolCache[name] = img
        return img
    }

    private func drawChip(_ c: CGContext, _ r: CGRect, mood: Mood, project: String, t: Double) {
        NSColor(white: 1, alpha: 0.10).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        Renderer.drawMini(c, mood: mood, t: t, in: CGRect(x: r.minX + 4, y: r.minY + 2, width: 28, height: r.height - 3))
        let state: (String, NSColor) = {
            switch mood {
            case .working: return ("Working", NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1))
            case .waiting: return ("Needs you", NSColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1))
            case .done: return ("Done", NSColor(srgbRed: 0.55, green: 0.82, blue: 0.49, alpha: 1))
            case .idle: return ("Idle", NSColor(white: 1, alpha: 0.5))
            }
        }()
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let x = r.minX + 36, maxW = r.maxX - x - 4
        NSAttributedString(string: project, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white, .paragraphStyle: para,
        ]).draw(with: NSRect(x: x, y: r.minY + 1, width: maxW, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSAttributedString(string: state.0, attributes: [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .medium), .foregroundColor: state.1, .paragraphStyle: para,
        ]).draw(with: NSRect(x: x, y: r.minY + 14, width: maxW, height: 13), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

// MARK: App: settings and menu

extension AppDelegate {
    var fullBar: Bool {
        get { (UserDefaults.standard.object(forKey: "fullBar") as? Bool ?? true) && PrivateTouchBar.canPresentFullWidth }
        set { UserDefaults.standard.set(newValue, forKey: "fullBar") }
    }

    var approvalsOn: Bool {
        get { UserDefaults.standard.bool(forKey: "approvals") }
        set { UserDefaults.standard.set(newValue, forKey: "approvals") }
    }

    func applyBarWidth() {
        // A few points of margin: an item wider than the bar would be hidden by the system.
        let w = fullBar ? (PrivateTouchBar.screenWidth() ?? 1004) - 16 : MascotView.fullWidth
        fullView.barWidth = w
        widthConstraint.constant = w
    }

    func setupBarMenu(_ menu: NSMenu) {
        let idx = menu.indexOfItem(withTitle: "Look and sound") + 1
        let full = NSMenuItem(title: "Use the whole Touch Bar", action: #selector(toggleFullBar(_:)), keyEquivalent: "")
        full.target = self; full.state = fullBar ? .on : .off
        full.isEnabled = PrivateTouchBar.canPresentFullWidth
        let ask = NSMenuItem(title: "Answer permission prompts on the Touch Bar", action: #selector(toggleApprovals(_:)), keyEquivalent: "")
        ask.target = self; ask.state = approvalsOn ? .on : .off
        let reset = NSMenuItem(title: "Reset Touch Bar", action: #selector(resetTouchBar), keyEquivalent: "")
        reset.target = self
        for (i, item) in [NSMenuItem.separator(), full, ask, reset].enumerated() { menu.insertItem(item, at: idx + i) }
    }

    @objc func toggleFullBar(_ sender: NSMenuItem) {
        fullBar.toggle()
        sender.state = fullBar ? .on : .off
        applyBarWidth()
        PrivateTouchBar.minimize(bar)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showBar() }
    }

    @objc func toggleApprovals(_ sender: NSMenuItem) {
        approvalsOn.toggle()
        sender.state = approvalsOn ? .on : .off
        if !approvalsOn {   // the hook stops waiting for the Touch Bar straight away
            try? FileManager.default.removeItem(at: StatusModel.approvalsDir.appendingPathComponent("enabled"))
        }
    }

    /// macOS 26 sometimes leaves the Touch Bar blank or stuck. Restarting the Control Strip
    /// process (it relaunches on its own) and presenting again usually brings it back.
    @objc func resetTouchBar() {
        PrivateTouchBar.minimize(bar)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["ControlStrip"]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            PrivateTouchBar.addSystemTrayItem(self.trayItem)
            PrivateTouchBar.setControlStripPresence(self.trayId, true)
            PrivateTouchBar.showCloseBox(false)
            self.applyBarWidth()
            self.showBar()
        }
    }
}
