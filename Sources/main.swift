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
    struct Preview { var mood: Mood; var activity: Activity?; var until: Double; var start: Double; var tweak: ((inout Scene, Double) -> Void)? }
    private var preview: Preview?
    /// Which animation plays within the mood: per tool while working, meditation when idle a while.
    private(set) var activity: Activity = .none
    private var activityStart = CACurrentMediaTime()
    private var activityMood: Mood?                  // the mood `activity` was picked for
    static let minActivityHold: Double = 2           // tools change fast: keep each animation this long
    static let meditateAfter: Double = 60            // idle this long, then sit down and meditate
    var onMoodChange: ((Mood) -> Void)?

    // What the mascot knows beyond the mood: who it is, how the task is going, what you did to it.
    var look = Look()
    private(set) var personality: Personality = .unknown
    private var reaction: Reaction = .none
    private var reactionStart = -100.0
    private var seenResults: [String: Int] = [:]
    private var lastSkill = ""
    private var longRun = false
    private var workFor = 0.0
    private var taskLength = 60.0
    private var contextShare = 0.0
    private var night = false
    private var others: [Mood] = []
    private var gesture: Gesture = .none
    private var gestureStart = -100.0
    private var gestureDir: CGFloat = 1
    private var tapTimes: [Double] = []
    private var blendFrom: Pose?
    private var blendStart = -100.0
    private var pendingBefore: Scene?
    static let blendTime = 0.3
    /// Other sessions, for the full bar's session chips.
    private(set) var otherSessions: [(id: String, mood: Mood, project: String, agents: Int)] = []
    /// Running subagents per session, from each session's transcript.
    private(set) var agentCounts: [String: Int] = [:]
    /// A permission prompt waiting for an answer on the Touch Bar (see hooks/claudebar-permission.sh).
    private(set) var approval: Approval?
    var approvalsOn = false
    /// The latest transcript details for the session the bar is about.
    private(set) var focusDetails: SessionDetails?
    private var seenCompactions: [String: Int] = [:]
    /// Swipe the status text to follow one session; nil follows whichever needs attention.
    private(set) var pinnedSid: String?
    var stageUnits: CGFloat = 206          // the mascot's stage width (wider on the full bar)
    /// What each running subagent of the focus session is doing, and the ones just finished.
    private(set) var agentActs: [Activity] = []
    private(set) var agentTasks: [String] = []
    private var leaving: [Double] = []                    // when each finished buddy started waving
    private var prevAgents: (sid: String?, ids: [String]) = (nil, [])
    private var agentFiles: [String: URL] = [:]           // subagent tool_use id -> its transcript
    private var agentFilesChecked = 0.0
    private var agentActCache: [String: (Date, Activity)] = [:]
    /// A short message in place of the subtitle (tapping a buddy or a trail icon).
    private var toastText = "", toastUntil = 0.0
    /// All permission prompts waiting on the Touch Bar, and which one is shown.
    private(set) var approvals: [Approval] = []
    private var approvalIndex = 0

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        let before = pendingBefore ?? scene()
        pendingBefore = nil
        sessions = Self.readSessions()
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
        updateActivity(now)
        refreshLife(now)
        refreshApprovals()
        if before.mood != mood || before.activity != activity {     // ease out of the old pose
            blendFrom = Renderer.pose(for: before)
            blendStart = now
        }
    }

    func startPreview(_ m: Mood, activity a: Activity? = nil, tweak: ((inout Scene, Double) -> Void)? = nil) {
        pendingBefore = scene()
        let now = CACurrentMediaTime()
        preview = Preview(mood: m, activity: a, until: now + (m == .done ? 20 : 12), start: now, tweak: tweak)
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        activityMood = nil
        lastPoll = 0
        tick()
    }

    /// Tap the mascot: a hop; two quick taps: a flip; keep poking: it gets dizzy.
    func poke() {
        let now = CACurrentMediaTime()
        tapTimes = tapTimes.filter { now - $0 < 1.2 } + [now]
        if tapTimes.count >= 4 { setGesture(.dizzy); tapTimes = [] }
        else if tapTimes.count >= 2 && now - tapTimes[tapTimes.count - 2] < 0.45 { setGesture(.bigJump) }
        else { setGesture(.hop) }
    }

    static let approvalsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/approvals")
    static let approvalWait = 20          // seconds the hook waits for a Touch Bar answer
    private var answered: Set<String> = []

    /// Keeps the hook's "enabled" heartbeat fresh while the toggle is on, and picks up prompts.
    private func refreshApprovals() {
        let fm = FileManager.default, dir = Self.approvalsDir
        guard approvalsOn else {
            approval = nil
            try? fm.removeItem(at: dir.appendingPathComponent("enabled"))   // the hook then exits at once
            return
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "\(Date().timeIntervalSince1970)".write(to: dir.appendingPathComponent("enabled"), atomically: true, encoding: .utf8)
        try? "\(Self.approvalWait)".write(to: dir.appendingPathComponent("wait"), atomically: true, encoding: .utf8)
        var found: [(Date, Approval)] = []
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasPrefix("request-") && !f.hasSuffix(".tmp") {
            let id = String(f.dropFirst(8))
            let url = dir.appendingPathComponent(f)
            guard !answered.contains(id),
                  !sessions.contains(where: { id.hasPrefix($0.id + "-") && $0.state != "waiting" }),   // answered in Claude Code
                  let d = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  Date().timeIntervalSince(d) < Double(Self.approvalWait) + 2,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let l = text.components(separatedBy: "\n")
            let sugg = (try? Data(contentsOf: dir.appendingPathComponent("suggest-\(id)"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
            // Only "allow" rules and "allow this folder" pass through; never permission-mode changes.
            let rules = sugg.filter {
                ($0["type"] as? String == "addRules" && $0["behavior"] as? String == "allow") || $0["type"] as? String == "addDirectories"
            }
            let rulesJSON = rules.isEmpty ? nil : (try? JSONSerialization.data(withJSONObject: rules)).flatMap { String(data: $0, encoding: .utf8) }
            let a = Approval(id: id, sid: l[0], tool: l.count > 1 ? l[1] : "", summary: l.count > 2 ? l[2] : "", alwaysRules: rulesJSON)
            found.append((d, a))
        }
        approvals = found.sorted { $0.0 < $1.0 }.map { $0.1 }
        approvalIndex = min(approvalIndex, max(0, approvals.count - 1))
        approval = approvals.isEmpty ? nil : approvals[approvalIndex]
        if answered.count > 50 { answered.removeAll() }
    }

    /// Answers the prompt on screen; the waiting hook picks it up within a fifth of a second.
    /// Allow, and add Claude Code's suggested allow rule so it doesn't ask again for this.
    /// Swipe the status text while several prompts wait: show the next one.
    func nextApproval(_ dir: Int) {
        guard approvals.count > 1 else { return }
        approvalIndex = (approvalIndex + dir + approvals.count) % approvals.count
        approval = approvals[approvalIndex]
    }

    func toast(_ text: String) { toastText = text; toastUntil = CACurrentMediaTime() + 4 }

    func answerAlways() {
        guard let a = approval, let rules = a.alwaysRules else { return }
        try? "always\n\(rules)".write(to: Self.approvalsDir.appendingPathComponent("answer-\(a.id)"), atomically: true, encoding: .utf8)
        answered.insert(a.id)
        approval = nil
    }

    func answer(allow: Bool) {
        guard let a = approval else { return }
        try? (allow ? "allow" : "deny").write(to: Self.approvalsDir.appendingPathComponent("answer-\(a.id)"), atomically: true, encoding: .utf8)
        answered.insert(a.id)
        approval = nil
    }

    /// How often the bar needs redrawing: smooth for motion, slower when calm, to save battery.
    func frameInterval(smooth: Bool) -> Double {
        let now = CACurrentMediaTime()
        let fast = smooth ? 1.0 / 60 : 1.0 / 30
        if preview != nil || approval != nil || now - gestureStart < 3 { return fast }
        // Nobody at the keyboard or trackpad for a minute: macOS has dimmed the Touch Bar, so
        // there's little point animating smoothly. 4 fps until you're back.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle > 60 { return 0.25 }
        if now - blendStart < 0.5 || now - reactionStart < 2.5 { return fast }
        switch mood {
        case .working, .done: return fast
        case .waiting: return 1.0 / 30
        case .idle: return activity == .meditate ? 1.0 / 12 : 1.0 / 24
        }
    }

    /// Reads what each running subagent is doing from its own transcript, and notices the ones
    /// that just finished so their buddies can wave goodbye.
    private func refreshAgents(_ now: Double, details d: SessionDetails?) {
        let sid = focusSession?.id
        let agents = d?.agents ?? []
        if prevAgents.sid == sid {
            let gone = prevAgents.ids.filter { id in !agents.contains { $0.id == id } }
            leaving += gone.map { _ in now }
        }
        leaving.removeAll { now - $0 > 2 }
        prevAgents = (sid, agents.map(\.id))
        agentTasks = agents.map(\.task)
        guard !agents.isEmpty, let sid else { agentActs = []; return }
        let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        guard let path = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n").first,
              path.hasSuffix(".jsonl") else { agentActs = agents.map { _ in .build }; return }
        let dir = URL(fileURLWithPath: String(path.dropLast(6))).appendingPathComponent("subagents")
        if agents.contains(where: { agentFiles[$0.id] == nil }) && now - agentFilesChecked > 2 {
            agentFilesChecked = now
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".meta.json") {
                guard let data = try? Data(contentsOf: dir.appendingPathComponent(f)),
                      let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tid = o["toolUseId"] as? String else { continue }
                agentFiles[tid] = dir.appendingPathComponent(String(f.dropLast(10)) + ".jsonl")
            }
        }
        agentActs = agents.map { a in
            guard let url = agentFiles[a.id],
                  let m = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return .think }
            if let c = agentActCache[a.id], c.0 == m { return c.1 }
            let act = Self.lastActivity(in: url)
            agentActCache[a.id] = (m, act)
            return act
        }
        if agentActCache.count > 100 { agentActCache.removeAll() }
    }

    /// The kind of the latest tool call in a subagent's transcript (the last 64 KB is enough).
    static func lastActivity(in url: URL) -> Activity {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return .think }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 65536 ? size - 65536 : 0)
        let data = fh.readDataToEndOfFile()
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard line.count > 20, let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  o["type"] as? String == "assistant",
                  let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            if let use = content.last(where: { $0["type"] as? String == "tool_use" }), let name = use["name"] as? String {
                return activity(for: name) ?? .think
            }
            return .think                                  // its latest reply was text: thinking
        }
        return .think
    }

    static func projectName(sid: String) -> String {
        let meta = dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        let l = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n") ?? []
        if l.count > 4, !l[4].isEmpty { return l[4] }
        if l.count > 1, !l[1].isEmpty { return (l[1] as NSString).lastPathComponent }
        return "Session"
    }

    /// Swipe the status text: follow the next (or previous) session, wrapping back to "any".
    func follow(_ dir: Int) {
        let wall = Date().timeIntervalSince1970
        let ids = sessions.filter { wall - $0.updated < 1800 || $0.state == "waiting" || $0.state == "working" }
            .sorted { $0.id < $1.id }.map { $0.id }
        guard !ids.isEmpty else { pinnedSid = nil; return }
        let options: [String?] = [nil] + ids.map { Optional($0) }
        let i = options.firstIndex(where: { $0 == pinnedSid }) ?? 0
        pinnedSid = options[(i + dir + options.count) % options.count]
        lastPoll = 0
        tick()
    }

    /// Swipe along the bar: the mascot runs that way and back.
    func swipe(_ dir: CGFloat) { gestureDir = dir; setGesture(.run) }

    private func setGesture(_ g: Gesture) { gesture = g; gestureStart = CACurrentMediaTime() }

    private func refreshLife(_ now: Double) {
        let wall = Date().timeIntervalSince1970
        var counts: [String: Int] = [:]
        for s in sessions where s.state != "idle" && wall - s.updated < Self.staleWorking {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(s.id)")
            if let path = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n").first, !path.isEmpty,
               let d = reader.details(transcript: path), d.runningAgents > 0 {
                counts[s.id] = d.runningAgents
            }
        }
        agentCounts = counts
        let (d, l) = detailInfo()
        if let d, !d.model.isEmpty { personality = Personality.from(model: d.model) }
        if let d, d.contextTokens > 0 {
            let limit = l?.contextLimit ?? d.estimatedContextLimit
            contextShare = Double(d.contextTokens) / Double(limit)
        } else {
            contextShare = 0
        }
        // React to new tool results: a failed tool gets a facepalm, passing tests a fist pump.
        if let sid = focusSession?.id, let d {
            if let seen = seenResults[sid], d.resultCount > seen, mood == .working {
                if d.lastResultError { reaction = .fail; reactionStart = now }
                else if d.lastResultTest { reaction = .success; reactionStart = now }
            }
            seenResults[sid] = d.resultCount
            lastSkill = d.lastSkill
            if let seen = seenCompactions[sid], d.compactions > seen { reaction = .compact; reactionStart = now }
            seenCompactions[sid] = d.compactions
        }
        if now - reactionStart > 2.5 { reaction = .none }
        focusDetails = d
        refreshAgents(now, details: d)
        let w = working.max(by: { $0.updated < $1.updated })
        if let w, mood == .working {
            workFor = wall - w.workStart
            longRun = activity == .bash && Self.activity(for: w.tool) == .bash && wall - w.updated > 8
        } else {
            workFor = 0; longRun = false
        }
        if let s = done.max(by: { $0.since < $1.since }), s.workStart > 0, s.since > s.workStart {
            taskLength = s.since - s.workStart
        } else {
            taskLength = 60
        }
        let hour = Calendar.current.component(.hour, from: Date())
        night = hour >= 23 || hour < 6
        let focusId = focusSession?.id
        let rest = sessions.filter { $0.id != focusId }.compactMap { s -> (Double, Mood, String)? in
            switch s.state {
            case "working": return wall - s.updated < Self.staleWorking ? (s.updated, .working, s.id) : nil
            case "waiting": return (s.updated, .waiting, s.id)
            case "done": return wall - s.since < Self.doneHold ? (s.updated, .done, s.id) : (wall - s.updated < 1800 ? (s.updated, .idle, s.id) : nil)
            default: return wall - s.updated < 1800 ? (s.updated, .idle, s.id) : nil
            }
        }.sorted { $0.0 > $1.0 }.prefix(3)
        others = rest.map { $0.1 }
        otherSessions = rest.map { (id: $0.2, mood: $0.1, project: Self.projectName(sid: $0.2), agents: agentCounts[$0.2] ?? 0) }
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
                want = (now - animStart) * personality.speed >= start ? .meditate : Activity.none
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
        case "Grep", "Glob", "LS", "ToolSearch": return .search
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return .edit
        case "Bash", "BashOutput", "KillShell", "Monitor": return .bash
        case "WebFetch", "WebSearch": return .web
        case "Task", "Agent": return .agent
        case "Skill": return .skill
        case "TodoWrite": return .plan
        case "SendMessage": return .mail
        case "AskUserQuestion", "ExitPlanMode", "EnterPlanMode": return nil
        default:
            guard tool.hasPrefix("mcp__") else { return .build }
            if tool.hasPrefix("mcp__ccd_") {          // the desktop app's own bookkeeping tools
                if tool.contains("update_plan") { return .plan }
                if tool.contains("start_session") || tool.contains("hand_off") { return .agent }
                return nil
            }
            if tool.hasPrefix("mcp__Claude_Browser__") || tool.hasPrefix("mcp__claude-in-chrome__") { return .web }
            if tool.hasPrefix("mcp__computer-use__") { return .computer }
            let t = tool.lowercased()
            let has = { (words: [String]) in words.contains { t.contains($0) } }
            if has(["mail", "message", "draft", "slack", "forward", "reply"]) { return .mail }
            if has(["figma", "design", "image", "video", "shader", "diagram", "illustration", "canva", "paint", "3d"]) { return .paint }
            if has(["sheet", "bigquery", "query", "chart", "analytics", "sql", "dashboard", "metric"]) { return .chart }
            if has(["calendar", "event", "todo", "task", "issue", "jira", "linear"]) { return .plan }
            if has(["notion", "doc", "drive", "file", "page", "confluence", "read", "fetch"]) { return .read }
            if has(["search", "find", "list"]) { return .search }
            return .mcp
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
        if let pid = pinnedSid {
            guard let s = sessions.first(where: { $0.id == pid }) else { pinnedSid = nil; return computeMood() }
            let wall = Date().timeIntervalSince1970
            switch s.state {
            case "waiting": return .waiting
            case "working": return wall - s.updated < Self.staleWorking ? .working : .idle
            case "done": return wall - s.since < Self.doneHold ? .done : .idle
            default: return .idle
            }
        }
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
        if let pid = pinnedSid, let s = sessions.first(where: { $0.id == pid }) { return s }
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working:
            // Several sessions working: follow the one running subagents (the big job), else the
            // task you started most recently. Both stay put, so the bar doesn't flick between them.
            return working.max { a, b in
                let (x, y) = ((agentCounts[a.id] ?? 0) > 0, (agentCounts[b.id] ?? 0) > 0)
                return x != y ? !x : a.workStart < b.workStart
            }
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
    func activateFocusApp() { activate(sid: focusSession?.id) }

    /// Brings the app running a session to the front.
    func activate(sid: String?) {
        var target: NSRunningApplication?
        if let sid {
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
        let now = CACurrentMediaTime()
        var sc = baseScene()
        sc.activity = activity
        sc.at = now - activityStart
        sc.personality = personality
        sc.look = look
        sc.reaction = reaction
        sc.reactionAge = now - reactionStart
        sc.longRun = longRun
        sc.taskLength = taskLength
        sc.workFor = workFor
        sc.context = contextShare
        sc.night = night
        sc.gesture = gesture
        sc.gestureAge = now - gestureStart
        sc.gestureDir = gestureDir
        sc.others = others
        sc.stageUnits = stageUnits
        sc.leaving = leaving.map { now - $0 }
        sc.hour = Calendar.current.component(.hour, from: Date())
        if let d = focusDetails {
            sc.planDone = d.planDone; sc.planTotal = d.planTotal
            sc.agents = d.runningAgents
            sc.agentActs = agentActs
            sc.failStreak = d.failStreak; sc.testStreak = d.testStreak
            sc.trail = d.trail.compactMap { item in
                Self.activity(for: item.tool).map { kind in
                    let what = Self.describe(tool: item.tool, detail: item.detail) ?? Self.label(for: item.tool)
                    return (kind, item.failed, what + (item.failed ? " · failed" : ""))
                }
            }
        }
        if look.byProject, let p = focusSession.map({ Self.projectName(sid: $0.id) }) { sc.look.color = Self.color(forProject: p) }
        if let f = blendFrom, now - blendStart < Self.blendTime {
            sc.blendFrom = f
            sc.blendK = (now - blendStart) / Self.blendTime
        }
        if let p = preview { p.tweak?(&sc, now - p.start) }
        if sc.activity == .meditate { sc.subtitle = sc.night ? "Sleeping · waiting for your prompt" : "Meditating · waiting for your prompt" }
        if sc.mood == .waiting && sc.t >= 60 { sc.title = "Still need you" }
        if now < toastUntil && approval == nil { sc.subtitle = toastText }
        if let pid = pinnedSid { sc.subtitle = "Following \(Self.projectName(sid: pid)) · " + sc.subtitle }
        if let a = approval {
            sc.title = "Allow \(a.toolTitle)?" + (approvals.count > 1 ? " (\(approvalIndex + 1) of \(approvals.count))" : "")
            sc.subtitle = a.summary.isEmpty ? "Claude is asking for permission" : a.summary
        }
        sc.t *= sc.personality.speed            // Haiku zips, Opus takes its time
        sc.at *= sc.personality.speed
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
                var what = s.tool == "Skill" && !lastSkill.isEmpty ? "Skill: \(lastSkill)" : Self.label(for: s.tool)
                if let d = focusDetails, d.lastToolName == s.tool, !d.lastToolDetail.isEmpty {
                    what = Self.describe(tool: s.tool, detail: d.lastToolDetail) ?? what
                }
                sub = "\(Self.duration(now - s.workStart)) · \(what)"
                if let d = focusDetails, d.planTotal > 1 { sub += " · step \(min(d.planDone + 1, d.planTotal))/\(d.planTotal)" }
                // (the time comes first, so a long subtitle never cuts it off)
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
                if let d = focusDetails {                      // what got done, then how long it took
                    var parts: [String] = []
                    if d.filesEdited > 0 { parts.append("edited \(d.filesEdited) file\(d.filesEdited == 1 ? "" : "s")") }
                    if d.commandsRun > 0 { parts.append("ran \(d.commandsRun) command\(d.commandsRun == 1 ? "" : "s")") }
                    if parts.isEmpty && d.filesRead > 0 { parts.append("read \(d.filesRead) file\(d.filesRead == 1 ? "" : "s")") }
                    if !parts.isEmpty {
                        let text = parts.joined(separator: " · ")
                        sub = text.prefix(1).uppercased() + text.dropFirst() + " · \(Self.duration(s.since - s.workStart))"
                    }
                }
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    /// "Editing FullBar.swift", "Running `npm test`"... from the tool call's own details.
    static func describe(tool: String, detail: String) -> String? {
        switch tool {
        case "Edit", "MultiEdit", "NotebookEdit": return "Editing \(detail)"
        case "Write": return "Writing \(detail)"
        case "Read": return "Reading \(detail)"
        case "Bash": return "Running `\(detail.count > 20 ? detail.prefix(19) + "…" : Substring(detail))`"
        case "Grep", "Glob": return "Searching for “\(detail.prefix(18))”"
        case "WebFetch": return "Reading \(detail)"
        case "WebSearch": return "Searching “\(detail.prefix(20))”"
        case "Task", "Agent": return "Subagent: \(detail.prefix(22))"
        case "Skill": return "Skill: \(detail)"
        default: return nil
        }
    }

    /// A stable colour for each project (Look and sound → Colour by project).
    static func color(forProject p: String) -> BodyColor {
        let h = p.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let all = BodyColor.allCases
        return all[Int(h % UInt32(all.count))]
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
        case .skill: return "Using a skill"
        case .mcp: return "Using a connector"
        case .computer: return "Using your computer"
        case .mail: return "Sending a message"
        case .paint: return "Designing"
        case .chart: return "Crunching data"
        case .plan: return "Planning"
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
        case "Skill": return "Using a skill"
        case "ToolSearch": return "Finding tools"
        case "SendMessage": return "Sending a message"
        default:
            guard tool.hasPrefix("mcp__") else { return tool }
            if tool.hasPrefix("mcp__Claude_Browser__") || tool.hasPrefix("mcp__claude-in-chrome__") { return "Browsing the web" }
            if tool.hasPrefix("mcp__computer-use__") { return "Using your computer" }
            if tool.contains("update_plan") { return "Planning" }
            let server = tool.dropFirst(5).components(separatedBy: "__").first ?? ""
            if server.hasPrefix("ccd_") { return "Thinking" }
            if server.count >= 30 && server.contains("-") { return "Using a connector" }   // unnamed connector id
            let pretty = server.replacingOccurrences(of: "plugin_", with: "")
                .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").capitalized
            return "Using \(pretty)"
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
    var onPoke: (() -> Void)?
    var onSwipe: ((CGFloat) -> Void)?
    var onHide: (() -> Void)?
    /// Width of the full bar view: 660 pt beside the Control Strip, or the whole Touch Bar.
    var barWidth: CGFloat = MascotView.fullWidth { didSet { invalidateIntrinsicContentSize() } }
    var allowFlashUntil = 0.0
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
        let pan = NSPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.allowedTouchTypes = .direct
        addGestureRecognizer(pan)
    }

    @objc private func panned(_ g: NSPanGestureRecognizer) {
        guard g.state == .ended else { return }
        let dx = g.translation(in: self).x
        guard abs(dx) > 12 else { return }
        if !compact && !showingDetails && handleSwipe(startX: g.location(in: self).x - dx, dir: dx > 0 ? 1 : -1) { return }
        onSwipe?(dx > 0 ? 1 : -1)
    }
    required init?(coder: NSCoder) { fatalError() }

    static let fullWidth: CGFloat = 660
    override var isFlipped: Bool { true }

    // VoiceOver: read out what the bar shows.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? {
        let sc = model.scene()
        let title = sc.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        var parts = ["Claude: \(title)", sc.subtitle]
        if model.approval != nil { parts.append("Tap Deny, or touch and hold Allow") }
        if !model.otherSessions.isEmpty { parts.append("\(model.otherSessions.count) other session\(model.otherSessions.count == 1 ? "" : "s")") }
        return parts.joined(separator: ". ")
    }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : barWidth, height: 30) }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        if !compact && !showingDetails && handleTap(x: g.location(in: self).x) { return }
        onPoke?()
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        if !compact && !showingDetails && handleHold(x: g.location(in: self).x) { return }
        onLongPress?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else if !compact {
            drawBar(c, dirty: dirtyRect)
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
    var widthConstraint: NSLayoutConstraint!
    lazy var settingsWindow = SettingsWindow(app: self)
    var trayItem: NSCustomTouchBarItem!
    private var lastDraw = 0.0
    private var lastFullDraw = 0.0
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
        // Only one copy may own the Touch Bar (the login item and `open` could both start one).
        // A copy that is just shutting down (a restart) gets two seconds to finish first.
        let me = NSRunningApplication.current.processIdentifier
        func another() -> Bool {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.touchbarclaude.app")
                .contains { $0.processIdentifier != me && !$0.isTerminated }
        }
        var waited = 0.0
        while another() && waited < 2 { Thread.sleep(forTimeInterval: 0.1); waited += 0.1 }
        if another() {
            NSApp.terminate(nil)
            return
        }
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        widthConstraint = fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth)
        widthConstraint.isActive = true
        fullView.onHide = { [weak self] in self?.hideBar() }
        applyBarWidth()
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
        fullView.onPoke = { [weak self] in self?.model.poke() }
        fullView.onSwipe = { [weak self] d in self?.model.swipe(d) }
        model.look = Look(color: BodyColor(rawValue: UserDefaults.standard.string(forKey: "bodyColor") ?? "") ?? .clay,
                          outfit: Outfit(rawValue: UserDefaults.standard.string(forKey: "outfit") ?? "") ?? .auto,
                          byProject: UserDefaults.standard.bool(forKey: "colorByProject"))
        Renderer.crisp = UserDefaults.standard.object(forKey: "crisp") as? Bool ?? true
        // Lets scripts (and tests) open Settings: post com.touchbarclaude.openSettings.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.touchbarclaude.openSettings"), object: nil, queue: .main) { [weak self] _ in
            self?.openSettings()
        }
        // For checking the Settings window without screen recording: draws it into a PNG at the
        // path given as the notification's object.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.touchbarclaude.saveSettingsImage"), object: nil, queue: .main) { [weak self] n in
            guard let path = n.object as? String, path.hasSuffix(".png") else { return }
            self?.settingsWindow.saveImage(to: URL(fileURLWithPath: path))
        }

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        trayItem = tray
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if self.soundsOn, m == .done || m == .waiting { NSSound(named: m == .done ? "Glass" : "Funk")?.play() }
        }
        model.tick()
        showBar()

        startTimer()
    }

    func startTimer() {
        timer?.invalidate()
        timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func frame() {
        model.tick()
        checkScreenshot()
        model.approvalsOn = approvalsOn
        // Redraw only as often as the scene needs: fast for motion, slower when calm (saves CPU).
        let now = CACurrentMediaTime()
        guard now - lastDraw >= model.frameInterval(smooth: smoothMotion) - 0.004 else { return }
        lastDraw = now
        if now - lastFullDraw >= 0.25 || fullView.showingDetails {
            lastFullDraw = now
            fullView.needsDisplay = true
        } else {
            fullView.setNeedsDisplay(fullView.animatedRect())
        }
        trayView.needsDisplay = true
    }

    @objc func showBar() { PrivateTouchBar.present(bar, trayId: trayId, fullWidth: fullBar) }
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
        statusItem.button?.image = Self.menuIcon(model.look)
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
        for (title, specs) in Self.previewGroups {
            let sub = NSMenu()
            for spec in specs {
                let it = sub.addItem(withTitle: spec.title, action: #selector(preview(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = spec
            }
            previewMenu.setSubmenu(sub, for: previewMenu.addItem(withTitle: title, action: nil, keyEquivalent: ""))
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        setupSettingsMenu(menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        keepItem.state = keepShowing ? .on : .off      // may have changed in Settings
        menu.item(withTitle: "Pop up when status changes")?.state = autoShow ? .on : .off
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let spec = sender.representedObject as? PreviewSpec else { return }
        showBar()
        model.startPreview(spec.mood, activity: spec.activity, tweak: spec.tweak)
    }

    static func menuIconFor(_ look: Look) -> NSImage { menuIcon(look) }

    private static func menuIcon(_ look: Look = Look()) -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            var sc = Scene(mood: .idle, t: 0, title: "", subtitle: "")
            sc.look = look
            sc.look.outfit = .none
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: sc, compact: true)
            return true
        }
        return img
    }
}

// MARK: - Previews, looks and sounds

final class PreviewSpec: NSObject {
    let title: String, mood: Mood, activity: Activity?, tweak: ((inout Scene, Double) -> Void)?
    init(_ title: String, _ mood: Mood, _ activity: Activity? = nil, _ tweak: ((inout Scene, Double) -> Void)? = nil) {
        self.title = title; self.mood = mood; self.activity = activity; self.tweak = tweak
    }
}

extension AppDelegate {
    var soundsOn: Bool {
        get { UserDefaults.standard.bool(forKey: "sounds") }
        set { UserDefaults.standard.set(newValue, forKey: "sounds") }
    }

    static let previewGroups: [(String, [PreviewSpec])] = [
        ("Moods", [
            PreviewSpec("Idle", .idle),
            PreviewSpec("Meditating (idle 1 min)", .idle, .meditate),
            PreviewSpec("Sleeping (at night)", .idle, .meditate) { s, _ in s.night = true },
            PreviewSpec("Needs you", .waiting),
            PreviewSpec("Needs you, 20 s later", .waiting) { s, _ in s.t += 20 },
            PreviewSpec("Needs you, 1 min later", .waiting) { s, _ in s.t += 60; s.title = "Still need you" },
            PreviewSpec("Done: quick task", .done) { s, _ in s.taskLength = 10 },
            PreviewSpec("Done: normal task", .done) { s, _ in s.taskLength = 120 },
            PreviewSpec("Done: marathon (10 min+)", .done) { s, _ in s.taskLength = 1200 },
        ]),
        ("Tools", [
            PreviewSpec("Thinking", .working, .think),
            PreviewSpec("Reading files", .working, .read),
            PreviewSpec("Searching", .working, .search),
            PreviewSpec("Editing files", .working, .edit),
            PreviewSpec("Running a command", .working, .bash),
            PreviewSpec("Long command", .working, .bash) { s, _ in s.longRun = true },
            PreviewSpec("Browsing the web", .working, .web),
            PreviewSpec("Subagent", .working, .agent),
            PreviewSpec("Skill", .working, .skill),
            PreviewSpec("Connector (MCP)", .working, .mcp),
            PreviewSpec("Computer use", .working, .computer),
            PreviewSpec("Mail and messages", .working, .mail),
            PreviewSpec("Design and images", .working, .paint),
            PreviewSpec("Data and charts", .working, .chart),
            PreviewSpec("Planning", .working, .plan),
            PreviewSpec("Building (other tools)", .working, .build),
        ]),
        ("Moments", [
            PreviewSpec("Command failed", .working, .bash) { s, a in s.reaction = .fail; s.reactionAge = fmod(a, 3.2) },
            PreviewSpec("Tests passed", .working, .bash) { s, a in s.reaction = .success; s.reactionAge = fmod(a, 3.2) },
            PreviewSpec("Tired (5 min+ job)", .working, .edit) { s, a in s.workFor = 400 + a },
            PreviewSpec("Coffee break (15 min+ job)", .working, .read) { s, a in s.workFor = 1000 + a },
            PreviewSpec("Heavy backpack (context nearly full)", .working, .search) { s, _ in s.context = 0.93 },
            PreviewSpec("Several sessions", .working, .build) { s, _ in s.others = [.working, .waiting, .done] },
        ]),
        ("Idle tricks", IdleVariant.allCases.map { v in
            PreviewSpec(["Wave", "Stretch", "Yawn", "Juggle", "Chase a bug"][v.rawValue], .idle) { s, a in s.idleVariant = v; s.t = a }
        }),
        ("Model personalities", [Personality.haiku, .sonnet, .opus, .fable].map { p in
            PreviewSpec(p.rawValue.capitalized, .idle) { s, _ in s.personality = p }
        }),
    ]

    var smoothMotion: Bool {
        get { UserDefaults.standard.object(forKey: "smoothMotion") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "smoothMotion") }
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
