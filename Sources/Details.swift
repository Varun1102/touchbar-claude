import Cocoa

/// What we know about one Claude Code session, read from its transcript (.jsonl).
/// Anything that isn't known for sure stays empty, and the details view hides it.
struct SessionDetails: Equatable {
    var model = ""            // e.g. "claude-opus-5-5", from the latest reply
    var effort = ""           // e.g. "medium", from the latest reply
    var contextTokens = 0     // tokens in the context window as of the latest reply
    var lastReply: Date?
    var project = ""
    var branch = ""
    // Tool results, for the mascot's reactions (a failed command, passing tests).
    var resultCount = 0
    var lastResultError = false
    var lastResultTest = false
    var lastSkill = ""        // the skill most recently started
    // What Claude is doing right now and how the task is going.
    var lastToolName = ""     // e.g. "Edit"
    var lastToolDetail = ""   // e.g. "FullBar.swift", "npm test", "github.com"
    var planDone = 0, planTotal = 0
    var runningAgents = 0
    var agents: [AgentInfo] = []   // running subagents, oldest first
    var compactions = 0
    var trail: [TrailItem] = []          // the latest tool calls, oldest first
    var failStreak = 0, testStreak = 0
    var filesEdited = 0, commandsRun = 0, filesRead = 0   // since your latest prompt

    var modelName: String { Self.prettyModel(model) }

    /// The context window for this model when Claude Code hasn't told us (only Terminal sessions
    /// with the status line do). Opus and Fable default to 1M tokens; "[1m]" marks it too.
    var estimatedContextLimit: Int {
        let m = model.lowercased()
        return m.contains("[1m]") || m.contains("opus") || m.contains("fable") ? 1_000_000 : 200_000
    }

    /// The model id without its "[1m]" marker or release date ("-20251001", or "@20251001" on Vertex).
    static func baseModel(_ id: String) -> String {
        id.replacingOccurrences(of: "[1m]", with: "")
            .replacingOccurrences(of: "[-@][0-9]{8}$", with: "", options: .regularExpression)
    }

    static func prettyModel(_ id: String) -> String {
        guard id.hasPrefix("claude-") else { return id }
        // The family may come before or after the version: claude-opus-5-5, claude-3-5-sonnet.
        let parts = baseModel(id).dropFirst(7).split(separator: "-").map(String.init)
        let isNumber = { (p: String) in p.allSatisfy { $0.isNumber || $0 == "." } }
        guard let family = parts.first(where: { !isNumber($0) }) else { return id }
        let version = parts.filter { isNumber($0) && $0.count <= 3 }.joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
    }
}

struct AgentInfo: Equatable { let id: String; let task: String }

struct TrailItem: Equatable {
    let id: String
    let tool: String
    var detail = ""
    var failed = false
}

/// Reads transcripts incrementally (only the bytes appended since the last read).
final class TranscriptReader {
    private struct Cache {
        var offset: UInt64 = 0
        var details = SessionDetails()
        var tail = Data()
        var uses: [String: Bool] = [:]   // tool_use id -> is it a test run
        var agents: Set<String> = []      // subagent tool_use ids still running
        var agentOrder: [AgentInfo] = []
        var edited: Set<String> = []      // files edited since the latest prompt
        var plan: [String] = []           // plan step statuses
    }
    private static let testCommand = try! NSRegularExpression(pattern:
        "(^|[\\s;&|(])((npm|pnpm|yarn|bun)( run)? test|pytest|jest|vitest|go test|cargo test|swift test|xcodebuild[^\\n]* test|rspec|phpunit|mix test|gradlew? test|mvn test|make test|ctest|tox)\\b")
    private static let finishedTask = try! NSRegularExpression(pattern:
        "<tool-use-id>([^<]+)</tool-use-id>[\\s\\S]*?<status>\\w+</status>")
    static let firstReadLimit: UInt64 = 4 << 20
    private var cache: [String: Cache] = [:]
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// nil until the session's first message, when its transcript is created.
    func details(transcript path: String) -> SessionDetails? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var c = cache[path] ?? Cache()
        let size = (try? fh.seekToEnd()) ?? 0
        if size < c.offset { c = Cache() }   // file was rewritten
        // Transcripts can reach hundreds of MB. The first time, only the latest few MB are read
        // (what the bar needs is recent), starting at the next whole line.
        var skipPartial = false
        if c.offset == 0 && size > Self.firstReadLimit {
            c.offset = size - Self.firstReadLimit
            skipPartial = true
        }
        if size > c.offset {
            try? fh.seek(toOffset: c.offset)
            let new = fh.readData(ofLength: Int(min(size - c.offset, Self.firstReadLimit)))
            c.offset += UInt64(new.count)
            var lines = (c.tail + new).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            if skipPartial && !lines.isEmpty { lines.removeFirst() }
            c.tail = Data(lines.removeLast())   // keep any half-written last line for next time
            for line in lines where !line.isEmpty { apply(Data(line), to: &c) }
        }
        cache[path] = c
        return c.details
    }

    private func publishAgents(_ c: inout Cache) {
        c.agentOrder.removeAll { !c.agents.contains($0.id) }
        c.details.agents = c.agentOrder
        c.details.runningAgents = c.agents.count
    }

    /// Records a tool call: what it touches, task counters, plan progress, subagents and the trail.
    private func noteTool(_ name: String, _ input: [String: Any], id: String, in c: inout Cache) {
        var d = c.details
        let file = (input["file_path"] as? String ?? input["notebook_path"] as? String).map { ($0 as NSString).lastPathComponent }
        var detail = file ?? ""
        switch name {
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            if let f = input["file_path"] as? String ?? input["notebook_path"] as? String { c.edited.insert(f) }
            d.filesEdited = c.edited.count
        case "Read": d.filesRead += 1
        case "Bash":
            d.commandsRun += 1
            detail = (input["command"] as? String ?? "").components(separatedBy: "\n").first ?? ""
        case "Grep", "Glob": detail = input["pattern"] as? String ?? ""
        case "WebFetch": detail = URL(string: input["url"] as? String ?? "")?.host ?? ""
        case "WebSearch": detail = input["query"] as? String ?? ""
        case "Skill": detail = input["skill"] as? String ?? ""
        case "Task", "Agent":
            detail = input["description"] as? String ?? ""
            c.agents.insert(id)
            c.agentOrder.append(AgentInfo(id: id, task: input["description"] as? String ?? "Subagent"))
            d.runningAgents = c.agents.count
            d.agents = c.agentOrder
        case "TodoWrite":
            let todos = input["todos"] as? [[String: Any]] ?? []
            c.plan = todos.map { $0["status"] as? String ?? "" }
        default:
            if name.hasSuffix("update_plan") {                 // the desktop app's task list
                if let items = input["items"] as? [[String: Any]] {
                    c.plan = items.map { $0["status"] as? String ?? "" }
                } else if input["advance"] as? Bool == true, let i = c.plan.firstIndex(of: "in_progress") {
                    c.plan[i] = "completed"
                    if i + 1 < c.plan.count { c.plan[i + 1] = "in_progress" }
                } else if let done = input["done"] as? [Int] {
                    for n in done where n >= 1 && n <= c.plan.count { c.plan[n - 1] = "completed" }
                }
            } else if name.hasSuffix("wrap_up") {
                c.plan = c.plan.map { _ in "completed" }
            }
        }
        d.planTotal = c.plan.count
        d.planDone = c.plan.filter { $0 == "completed" }.count
        d.lastToolName = name
        d.lastToolDetail = String(detail.prefix(60))
        d.trail.append(TrailItem(id: id, tool: name, detail: String(detail.prefix(60))))
        if d.trail.count > 16 { d.trail.removeFirst(d.trail.count - 16) }
        c.details = d
    }

    private func apply(_ line: Data, to c: inout Cache) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        // A background subagent finished. Claude Code reports it with a task notification, which can
        // appear in several kinds of transcript records, so look for it in the raw line.
        if !c.agents.isEmpty, var raw = String(data: line, encoding: .utf8), raw.contains("tool-use-id") {
            raw = raw.replacingOccurrences(of: "\\u003c", with: "<").replacingOccurrences(of: "\\u003e", with: ">")
                .replacingOccurrences(of: "\\/", with: "/")      // some JSON writers escape slashes
            for m in Self.finishedTask.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                if let r = Range(m.range(at: 1), in: raw) { c.agents.remove(String(raw[r])) }
            }
            publishAgents(&c)
        }
        if (obj["isSidechain"] as? Bool) == true { return }   // subagent traffic: not the main context
        if obj["subtype"] as? String == "compact_boundary" {   // context unknown until the next reply
            c.details.contextTokens = 0
            c.details.compactions += 1
        }
        if obj["type"] as? String == "user", let msg = obj["message"] as? [String: Any] {
            let content = msg["content"] as? [[String: Any]] ?? []
            let text = msg["content"] as? String ?? content.compactMap { $0["text"] as? String }.joined(separator: "\n")
            let isPrompt = !text.contains("<task-notification>") && (msg["content"] is String
                || (!content.isEmpty && !content.contains { $0["type"] as? String == "tool_result" }))
            if isPrompt && obj["isMeta"] as? Bool != true {     // you typed something: a new task starts
                c.details.filesEdited = 0; c.details.commandsRun = 0; c.details.filesRead = 0
                c.edited.removeAll()
            }
            for b in content where b["type"] as? String == "tool_result" {
                let id = b["tool_use_id"] as? String ?? ""
                let failed = b["is_error"] as? Bool ?? false
                let test = c.uses[id] ?? false
                c.details.resultCount += 1
                c.details.lastResultError = failed
                c.details.lastResultTest = test
                // A background subagent answers at once ("Async agent launched") and keeps running
                // until its task notification; any other subagent is done when its result arrives.
                let resultText = (b["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
                    ?? b["content"] as? String ?? ""
                if !resultText.hasPrefix("Async agent launched") { c.agents.remove(id) }
                publishAgents(&c)
                if let i = c.details.trail.lastIndex(where: { $0.id == id }) { c.details.trail[i].failed = failed }
                c.details.failStreak = failed ? c.details.failStreak + 1 : 0
                if test { c.details.testStreak = failed ? 0 : c.details.testStreak + 1 }
            }
            return
        }
        if obj["type"] as? String == "assistant", let msg = obj["message"] as? [String: Any],
           let content = msg["content"] as? [[String: Any]] {
            if c.uses.count > 500 { c.uses.removeAll() }
            for b in content where b["type"] as? String == "tool_use" {
                let name = b["name"] as? String ?? "", input = b["input"] as? [String: Any] ?? [:]
                var isTest = false
                if name == "Bash", let cmd = input["command"] as? String {
                    isTest = Self.testCommand.firstMatch(in: cmd, range: NSRange(cmd.startIndex..., in: cmd)) != nil
                }
                if name == "Skill" { c.details.lastSkill = input["skill"] as? String ?? "" }
                let id = b["id"] as? String ?? ""
                c.uses[id] = isTest
                noteTool(name, input, id: id, in: &c)
            }
        }
        guard obj["type"] as? String == "assistant", let msg = obj["message"] as? [String: Any],
              let model = msg["model"] as? String, model != "<synthetic>" else { return }   // synthetic: error notices, not replies
        let u = msg["usage"] as? [String: Any] ?? [:]
        let n = { (k: String) in (u[k] as? Int) ?? 0 }
        c.details.model = model
        c.details.effort = obj["effort"] as? String ?? ""
        c.details.lastReply = (obj["timestamp"] as? String).flatMap(iso.date)
        let ctx = n("input_tokens") + n("cache_read_input_tokens") + n("cache_creation_input_tokens")
        if ctx > 0 { c.details.contextTokens = ctx }
    }
}

func compactTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: n % 1_000_000 == 0 ? "%.0fM" : "%.1fM", Double(n) / 1_000_000) }
    if n >= 1000 { return "\(Int((Double(n) / 1000).rounded()))k" }
    return "\(n)"
}

/// Plan usage and context limit for one session, captured by the Touchbar Claude status line.
/// Only Claude Code in Terminal runs a status line, so other sessions have none of this.
struct Limits {
    static let freshFor: Double = 5 * 60   // plan usage is account-wide, so it goes out of date while you work elsewhere

    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var contextLimit: Int?

    static func read(sessionId: String, details d: SessionDetails, now: Date = Date(),
                     dir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/status")) -> Limits? {
        let url = dir.appendingPathComponent("\(sessionId).json")
        guard let reply = d.lastReply,
              let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              saved > reply.addingTimeInterval(-10),   // else left over from before the session moved elsewhere
              let data = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var l = Limits()
        if let w = o["context_window"] as? [String: Any], !(w["current_usage"] is NSNull),
           let id = (o["model"] as? [String: Any])?["id"] as? String,
           SessionDetails.baseModel(id) == SessionDetails.baseModel(d.model) {
            l.contextLimit = (w["context_window_size"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        }
        // Replies bring new numbers, so they must be saved after the latest one. The file is also rewritten
        // without new numbers, so their age counts from that reply.
        if saved >= reply, now.timeIntervalSince(reply) <= freshFor, let rl = o["rate_limits"] as? [String: Any] {
            func window(_ key: String) -> (Double, Double)? {
                guard let w = rl[key] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                      let reset = (w["resets_at"] as? NSNumber)?.doubleValue, reset > now.timeIntervalSince1970 else { return nil }
                return (used, reset)
            }
            if let (used, reset) = window("five_hour") { l.fiveHour = used; l.fiveReset = reset }
            if let (used, reset) = window("seven_day") { l.week = used; l.weekReset = reset }
        }
        return l
    }
}

enum DetailsRenderer {
    private static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    static func draw(_ c: CGContext, bounds: CGRect, details d: SessionDetails?, limits l: Limits?) {
        var x = bounds.minX + 54
        guard let d, d != SessionDetails() else {
            text("No details for this session yet", NSFont.systemFont(ofSize: 12), .init(white: 1, alpha: 0.6),
                 at: NSPoint(x: x, y: bounds.midY - 8))
            return
        }
        var first = true
        func chip(_ label: String, _ value: String, gauge pct: Double? = nil, gaugeWidth: CGFloat = 32,
                  joined: Bool = false, maxWidth: CGFloat = .greatestFiniteMagnitude) {
            let room = min(maxWidth, bounds.maxX - 4 - x - (first ? 0 : joined ? 14 : 17))
            guard room > (pct == nil ? 24 : gaugeWidth + 6 + width(value, valueFont)) else { return }
            if joined && !first {   // same group as the previous one: no divider
                x += 14
            } else if !first {
                c.setFillColor(CGColor(gray: 1, alpha: 0.15))
                c.fill(CGRect(x: x + 8, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
                x += 17
            }
            first = false
            let vx = x + (pct == nil ? 0 : gaugeWidth + 6)
            text(label, labelFont, NSColor(white: 1, alpha: 0.45), at: NSPoint(x: x, y: bounds.minY + 1), maxWidth: room)
            if let pct { gauge(c, x: x, y: bounds.minY + 18, pct: pct, width: gaugeWidth) }
            text(value, valueFont, .white, at: NSPoint(x: vx, y: bounds.minY + 13), maxWidth: room - (vx - x))
            x += min(room, ceil(max(width(label, labelFont), vx - x + width(value, valueFont))))
        }

        if !d.model.isEmpty { chip(d.effort.isEmpty ? "MODEL" : "MODEL · \(d.effort.uppercased())", d.modelName, maxWidth: 110) }
        if d.contextTokens > 0 {
            if let limit = l?.contextLimit {
                chip("CONTEXT", "\(compactTokens(d.contextTokens))/\(compactTokens(limit))",
                     gauge: Double(d.contextTokens) / Double(limit))
            } else {
                chip("CONTEXT", compactTokens(d.contextTokens))
            }
        }
        // Plan limits: one group, each a progress bar with its label and reset time on top.
        func limit(_ name: String, _ used: Double, _ reset: Double, joined: Bool) {
            let label = "\(name) ↻\(resetIn(reset))", value = "\(Int(used.rounded()))%"
            let bar = max(44, ceil(width(label, labelFont) - width(value, valueFont)) - 6)
            chip(label, value, gauge: used / 100, gaugeWidth: bar, joined: joined)
        }
        if let used = l?.fiveHour, let reset = l?.fiveReset { limit("5 HOURS", used, reset, joined: false) }
        if let used = l?.week, let reset = l?.weekReset { limit("WEEK", used, reset, joined: l?.fiveHour != nil) }
        if !d.project.isEmpty { chip("PROJECT", d.project + (d.branch.isEmpty ? "" : " (\(d.branch))")) }
    }

    private static func width(_ s: String, _ f: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: f]).size().width
    }

    private static func resetIn(_ epoch: Double) -> String {
        let m = Int(max(0, epoch - Date().timeIntervalSince1970) / 60)
        if m >= 24 * 60 { return "\(m / 1440)d\(m % 1440 / 60)h" }
        return m >= 60 ? "\(m / 60)h\(m % 60)m" : "\(m)m"
    }

    static func gauge(_ c: CGContext, x: CGFloat, y: CGFloat, pct: Double, width w: CGFloat = 32) {
        let h: CGFloat = 6
        c.setFillColor(CGColor(gray: 1, alpha: 0.18))
        c.fill(CGRect(x: x, y: y, width: w, height: h))
        let p = min(1, max(0, pct))
        let color: CGColor = p < 0.6 ? CGColor(srgbRed: 0.55, green: 0.82, blue: 0.49, alpha: 1)
            : p < 0.85 ? CGColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1)
            : CGColor(srgbRed: 0.91, green: 0.40, blue: 0.36, alpha: 1)
        c.setFillColor(color)
        c.fill(CGRect(x: x, y: y, width: max(1, w * CGFloat(p)), height: h))
    }

    private static func text(_ s: String, _ f: NSFont, _ col: NSColor, at p: NSPoint, maxWidth: CGFloat = .greatestFiniteMagnitude) {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: col, .paragraphStyle: para])
        if maxWidth < .greatestFiniteMagnitude {
            a.draw(with: NSRect(x: p.x, y: p.y, width: maxWidth, height: f.pointSize + 5), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            a.draw(at: p)
        }
    }
}
