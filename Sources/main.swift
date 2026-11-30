import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, activity: Activity?, until: Double)?
    /// Which animation plays within the mood: per tool while working, meditation when idle a while.
    private(set) var activity: Activity = .none
    private var activityStart = CACurrentMediaTime()
    private var activityMood: Mood?                  // the mood `activity` was picked for
    static let minActivityHold: Double = 2           // tools change fast: keep each animation this long
    static let meditateAfter: Double = 180           // idle this long, then sit down and meditate
    var onMoodChange: ((Mood) -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
        updateActivity(now)
    }

    func startPreview(_ m: Mood, activity a: Activity? = nil) {
        preview = (m, a, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        activityMood = nil
        lastPoll = 0
        tick()
    }

    private func updateActivity(_ now: Double) {
        let fresh = activityMood != mood
        var want: Activity?
        if let p = preview, let a = p.activity {
            want = a
        } else {
            switch mood {
            case .working:
                if let s = working.max(by: { $0.updated < $1.updated }) {
                    want = Self.activity(for: s.tool)
                } else {
                    want = .build
                }
            case .idle:
                // Start on an idle-loop boundary, when the mascot is standing still at home.
                let start = (Self.meditateAfter / idleLoop).rounded(.up) * idleLoop
                want = now - animStart >= start ? .meditate : Activity.none
            default:
                want = Activity.none
            }
        }
        if want == nil {                          // a bookkeeping tool: keep showing the last real one
            if !fresh && activity.isWork { return }
            want = .think
        }
        guard let w = want, w != activity || fresh else { return }
        if !fresh && preview == nil && mood == .working && now - activityStart < Self.minActivityHold { return }
        activity = w
        activityStart = now
        activityMood = mood
    }

    /// The animation for a tool, or nil for tools that are only bookkeeping (keep the current one).
    static func activity(for tool: String) -> Activity? {
        switch tool {
        case "": return .think
        case "Read", "NotebookRead": return .read
        case "Grep", "Glob", "LS": return .search
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return .edit
        case "Bash", "BashOutput", "KillShell", "Monitor": return .bash
        case "WebFetch", "WebSearch": return .web
        case "Task", "Agent": return .agent
        case "TodoWrite", "ToolSearch", "Skill", "AskUserQuestion", "ExitPlanMode", "EnterPlanMode": return nil
        default:
            if tool.hasPrefix("mcp__ccd_") { return nil }
            if tool.hasPrefix("mcp__Claude_Browser__") || tool.hasPrefix("mcp__claude-in-chrome__") { return .web }
            return .build
        }
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        var target: NSRunningApplication?
        if let sid = focusSession?.id {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            let lines = (try? String(contentsOf: meta, encoding: .utf8))?
                .components(separatedBy: "\n") ?? []
            // Walk up from the first ancestor still alive to the GUI app that owns it.
            let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
            if let live = pids.first(where: { kill($0, 0) == 0 }) { target = Self.guiApp(above: live) }
            if target == nil, lines.count > 2, !lines[2].isEmpty {
                target = NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
            }
        }
        if target == nil {   // no session info: fall back to the Claude desktop app if it's open
            target = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        }
        target?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> Scene {
        var sc = baseScene()
        sc.activity = activity
        sc.at = CACurrentMediaTime() - activityStart
        if sc.activity == .meditate { sc.subtitle = "Meditating · waiting for your prompt" }
        return sc
    }

    private func baseScene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            return Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt")
        case .waiting:
            let n = waiting.count
            return Scene(mood: .waiting, t: t, title: "Needs you",
                         subtitle: n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission")
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            if let s = w.first, !isPreview {
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(now - s.workStart))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
            } else {
                sub = "\(Self.previewLabel(activity)) · \(Self.duration(t))"
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
        case .done:
            var sub = "All finished"
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    static func previewLabel(_ a: Activity) -> String {
        switch a {
        case .think: return "Thinking"
        case .read: return "Reading files"
        case .search: return "Searching the code"
        case .edit: return "Editing files"
        case .bash: return "Running a command"
        case .web: return "Browsing the web"
        case .agent: return "Running a subagent"
        default: return "Building"
        }
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    static let fullWidth: CGFloat = 660
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped() {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: compact)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
        }
        model.tick()
        showBar()

        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func frame() {
        model.tick()
        checkScreenshot()
        fullView.needsDisplay = true
        trayView.needsDisplay = true
    }

    @objc func showBar() { PrivateTouchBar.present(bar, trayId: trayId) }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == mainId else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = fullView
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        menu.addItem(.separator())
        let previewMenu = NSMenu()
        let previews: [(String, Mood, Activity?)] = [
            ("Idle", .idle, nil), ("Meditating (idle a while)", .idle, .meditate), ("-", .idle, nil),
            ("Thinking (meditating)", .working, .think), ("Reading files", .working, .read),
            ("Searching the code", .working, .search), ("Editing files", .working, .edit),
            ("Running a command", .working, .bash), ("Browsing the web", .working, .web),
            ("Running a subagent", .working, .agent), ("Building (other tools)", .working, .build), ("-", .idle, nil),
            ("Needs you", .waiting, nil), ("Done + flag", .done, nil),
        ]
        for (title, m, a) in previews {
            if title == "-" { previewMenu.addItem(.separator()); continue }
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue + ":" + (a?.rawValue ?? "")
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let m = Mood(rawValue: parts[0]) else { return }
        showBar()
        model.startPreview(m, activity: parts.count > 1 ? Activity(rawValue: parts[1]) : nil)
    }

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
