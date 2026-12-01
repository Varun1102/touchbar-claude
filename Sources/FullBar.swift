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
    /// Claude Code's suggested "always allow" rule (addRules entries only), as JSON.
    var alwaysRules: String? = nil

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
    var stageUnits: CGFloat = 206     // the mascot's stage, in mascot units (about 220 pt on the full bar)
    var stagePts: CGFloat = 80
    var textEnd: CGFloat = 0
    var trail: CGRect?
    var always: CGRect?
    var gauges: CGRect?
    var chips: [(rect: CGRect, id: String, mood: Mood, project: String, agents: Int)] = []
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
            let s0 = h / 110
            l.stagePts = 200
            l.stageUnits = (l.stagePts - 24) / s0
            var right = w - 6
            let bw: CGFloat = 40
            l.hide = box(right - bw, bw); right -= bw + 4
            l.details = box(right - bw, bw); right -= bw + 4
            l.open = box(right - bw, bw); right -= bw + 16
            if asking {
                l.allow = box(right - 132, 132); right -= 132 + 8
                if model.approval?.alwaysRules != nil { l.always = box(right - 112, 112); right -= 112 + 8 }
                l.deny = box(right - 84, 84); right -= 84 + 16
            } else {
                let chipW: CGFloat = 104
                for s in model.otherSessions.prefix(3).reversed() {
                    l.chips.insert((box(right - chipW, chipW), s.id, s.mood, s.project, s.agents), at: 0)
                    right -= chipW + 6
                }
                if !l.chips.isEmpty { right -= 10 }
                let gw = min(230, right - (l.stagePts + 320 + 90))   // keep room for the status text
                if gw > 120 { l.gauges = CGRect(x: right - gw, y: 0, width: gw, height: h); right -= gw + 16 }
                let tw = min(208, right - (l.stagePts + 320))
                if tw >= 60 { l.trail = CGRect(x: right - tw, y: 0, width: tw, height: h); right -= tw + 12 }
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
        var r = NSRect(x: 0, y: 0, width: barLayout().stagePts + 32, height: bounds.height)
        for chip in barLayout().chips { r = r.union(NSRect(x: chip.rect.minX, y: 0, width: 36, height: bounds.height)) }
        return r
    }

    func drawBar(_ c: CGContext, dirty: NSRect) {
        let l = barLayout()
        model.stageUnits = l.stageUnits
        var sc = model.scene()
        sc.stageUnits = l.stageUnits
        if l.full || model.approval != nil { sc.others = [] }        // chips (or buttons) take their place
        Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: l.textEnd, height: bounds.height), scene: sc, compact: false)
        guard dirty.maxX > l.stagePts + 32 else { return }             // a stage-only frame

        if let g = l.gauges, dirty.intersects(g) {
            let (d, lim) = model.detailInfo()
            if var d {
                d.project = ""                                        // the chips and status already say it
                var lim = lim ?? Limits()
                if lim.contextLimit == nil { lim.contextLimit = d.estimatedContextLimit }   // gauge against the model's window
                c.saveGState()
                c.clip(to: g)
                DetailsRenderer.draw(c, bounds: CGRect(x: g.minX - 54, y: g.minY, width: g.width + 54, height: g.height), details: d, limits: lim)
                c.restoreGState()
            }
        }
        if let tr = l.trail, dirty.intersects(tr) { drawTrail(c, tr, sc.trail) }
        for chip in l.chips where dirty.intersects(chip.rect) { drawChip(c, chip.rect, mood: chip.mood, project: chip.project, agents: chip.agents, t: sc.t) }
        if let r = l.open { drawButton(c, r, symbol: "arrow.up.forward.app") }
        if let r = l.details { drawButton(c, r, symbol: showingDetails ? "info.circle.fill" : "info.circle") }
        if let r = l.hide { drawButton(c, r, symbol: "chevron.right.2") }
        if let r = l.deny { drawButton(c, r, title: "Deny") }
        if let r = l.always { drawButton(c, r, title: "Hold: Always") }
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
        // A buddy: say which subagent it is.
        if l.full, model.approval == nil, model.mood == .working {
            let s0 = bounds.height / 110, x0 = 8 + 22 * s0
            let tasks = model.agentTasks
            for i in 0..<min(8, tasks.count) {
                let bx = x0 + Renderer.buddyX(i, of: tasks.count, stageUnits: l.stageUnits) * s0
                if x >= bx - 4 && x <= bx + 110 * Renderer.buddyScale * s0 + 4 {
                    model.toast("Subagent \(i + 1) of \(tasks.count): \(tasks[i])")
                    return true
                }
            }
        }
        // A trail icon: say what that tool call was.
        if let tr = l.trail, hit(tr) {
            let items = model.scene().trail
            let shown = Array(items.suffix(Int(tr.width / Self.trailSlot)))
            let i = Int((x - (tr.maxX - Self.trailSlot * CGFloat(shown.count))) / Self.trailSlot)
            if i >= 0 && i < shown.count { model.toast(shown[i].2) }
            return true
        }
        if hit(l.deny) { model.answer(allow: false); return true }
        if hit(l.allow) || hit(l.always) { allowFlashUntil = CACurrentMediaTime() + 1.5; return true }
        if let chip = l.chips.first(where: { hit($0.rect) }) { model.activate(sid: chip.id); return true }
        if hit(l.open) { model.activateFocusApp(); return true }
        if hit(l.details) || hit(l.gauges) { toggleDetails(); return true }
        if hit(l.hide) { onHide?(); return true }
        return x > l.textEnd                                   // gaps between controls do nothing
    }

    /// Touch and hold. Only Allow uses it; elsewhere it shows the session details as before.
    func handleHold(x: CGFloat) -> Bool {
        let l = barLayout()
        if let a = l.always, x >= a.minX, x <= a.maxX { model.answerAlways(); return true }
        guard let a = l.allow, x >= a.minX, x <= a.maxX else { return false }
        model.answer(allow: true)
        return true
    }

    /// A swipe that starts on the status text or the trail switches which session the bar follows.
    func handleSwipe(startX: CGFloat, dir: Int) -> Bool {
        let l = barLayout()
        let end = l.trail?.maxX ?? l.textEnd
        guard startX > l.stagePts, startX < end else { return false }
        if model.approvals.count > 1 { model.nextApproval(dir); return true }    // flip between prompts
        model.follow(dir)
        return true
    }

    // MARK: Activity trail

    /// 5x5 pixel icons for the trail, one per kind of tool.
    private static let trailGlyphs: [Activity: ([String], UInt32)] = [
        .read: (["##.##", "#.#.#", "#.#.#", "#.#.#", "##.##"], 0x6A9BCC),
        .search: ([".##..", "#..#.", "#..#.", ".###.", "...##"], 0xC9B8A6),
        .edit: (["...##", "..###", ".###.", "###..", "##..."], 0xF2C14E),
        .bash: (["#....", ".#...", "..#..", ".#...", "#.###"], 0x8BD17C),
        .web: ([".###.", "#.#.#", "#####", "#.#.#", ".###."], 0x6FB7E8),
        .agent: ([".###.", "#####", "#.#.#", "#####", "#.#.#"], 0xD97757),
        .skill: (["..#..", ".###.", "#####", ".###.", "..#.."], 0x8E6BD8),
        .mcp: ([".#.#.", ".#.#.", "#####", ".###.", "..#.."], 0xA7AFB8),
        .computer: (["#....", "##...", "###..", "####.", "##..."], 0xF4F1EA),
        .mail: (["#####", "##.##", "#.#.#", "#...#", "#####"], 0xF4F1EA),
        .paint: (["...##", "..##.", ".##..", "##...", "#...."], 0xE86FA8),
        .chart: (["....#", "...##", ".#.##", "##.##", "#####"], 0x8BD17C),
        .plan: (["....#", "...#.", "#.#..", ".#...", "....."], 0x8BD17C),
        .build: (["####.", "####.", ".#...", ".#...", ".#..."], 0xA7AFB8),
        .think: ([".....", ".###.", ".###.", ".###.", "....."], 0x9A938A),
    ]

    private static let trailSlot: CGFloat = 13

    private func drawTrail(_ c: CGContext, _ r: CGRect, _ items: [(Activity, Bool, String)]) {
        let slot = Self.trailSlot, px: CGFloat = 1.8
        let shown = items.suffix(Int(r.width / slot))
        var x = r.maxX - slot * CGFloat(shown.count)
        for (i, (kind, failed, _)) in shown.enumerated() {
            let (rows, hex) = Self.trailGlyphs[kind] ?? Self.trailGlyphs[.think]!
            let newest = i == shown.count - 1
            let alpha: CGFloat = newest ? 1 : 0.35 + 0.65 * CGFloat(i) / CGFloat(max(1, shown.count - 1))
            let col = failed ? NSColor(srgbRed: 0.88, green: 0.35, blue: 0.28, alpha: alpha)
                             : NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                                       blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
            c.setFillColor(col.cgColor)
            let oy = r.midY - 2.5 * px - 2
            for (ry, row) in rows.enumerated() {
                for (rx, ch) in row.enumerated() where ch == "#" {
                    c.fill(CGRect(x: x + 2 + CGFloat(rx) * px, y: oy + CGFloat(ry) * px, width: px, height: px))
                }
            }
            if failed { c.fill(CGRect(x: x + 2, y: oy + 5 * px + 2, width: 5 * px, height: 1.5)) }
            x += slot
        }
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

    private func drawChip(_ c: CGContext, _ r: CGRect, mood: Mood, project: String, agents: Int, t: Double) {
        NSColor(white: 1, alpha: 0.10).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        Renderer.drawMini(c, mood: mood, t: t, in: CGRect(x: r.minX + 4, y: r.minY + 2, width: 28, height: r.height - 3))
        let state: (String, NSColor) = {
            switch mood {
            case .working: return (agents > 0 ? "\(agents) subagent\(agents == 1 ? "" : "s")" : "Working", NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1))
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
