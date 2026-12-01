import Cocoa

// Renders every animation at a few moments into one contact sheet, so changes can be checked
// as an image without waiting for Claude to reach each state. Run tools/snapshots.sh.
let scale: CGFloat = 4
let W: CGFloat = 230, H: CGFloat = 30
typealias Case = (String, [Double], (inout Scene) -> Void)
func mk(_ m: Mood, _ a: Activity = .none, _ f: @escaping (inout Scene) -> Void = { _ in }) -> (inout Scene) -> Void {
    { s in s.mood = m; s.activity = a; f(&s) }
}
let T = [0.25, 0.9, 1.6, 2.6]
let allCases: [Case] = [
    ("haiku", T, mk(.idle) { $0.personality = .haiku }),
    ("sonnet", T, mk(.idle) { $0.personality = .sonnet }),
    ("opus", T, mk(.idle) { $0.personality = .opus }),
    ("fable", T, mk(.idle) { $0.personality = .fable }),
    ("skill", T, mk(.working, .skill)), ("mcp", [0.2, 0.5, 0.9, 1.3], mk(.working, .mcp)),
    ("computer", T, mk(.working, .computer)), ("mail", [0.3, 0.65, 0.9, 1.3], mk(.working, .mail)),
    ("paint", T, mk(.working, .paint)), ("chart", T, mk(.working, .chart)), ("plan", T, mk(.working, .plan)),
    ("fail", [0.1, 0.5, 1.0, 1.9], mk(.working, .bash) { $0.reaction = .fail; $0.reactionAge = $0.t }),
    ("success", [0.1, 0.3, 0.6, 1.0], mk(.working, .bash) { $0.reaction = .success; $0.reactionAge = $0.t }),
    ("wait20", T, mk(.waiting) { $0.t += 20 }), ("wait60", T, mk(.waiting) { $0.t += 60 }),
    ("quick", [0.2, 0.5, 1.5, 3], mk(.done) { $0.taskLength = 10 }),
    ("marathon", [0.4, 1.0, 1.7, 3.5], mk(.done) { $0.taskLength = 2000 }),
    ("wave", [0.2, 1, 1.5, 2], mk(.idle) { $0.idleVariant = .wave }),
    ("stretch", [0.5, 1.2, 2, 3], mk(.idle) { $0.idleVariant = .stretch }),
    ("yawn", [0.5, 1.2, 2, 2.7], mk(.idle) { $0.idleVariant = .yawn }),
    ("juggle", [0.3, 0.8, 1.4, 2], mk(.idle) { $0.idleVariant = .juggle }),
    ("bug", [1.5, 2.9, 3.4, 4.0], mk(.idle) { $0.idleVariant = .bug }),
    ("sleep", T, mk(.idle, .meditate) { $0.night = true }),
    ("pack", T, mk(.working, .search) { $0.context = 0.93 }),
    ("coffee", [2.3, 3, 3.5, 4.5], mk(.working, .read) { $0.workFor = 1000 + $0.t }),
    ("outfits", [0, 1, 2, 3], mk(.idle) { s in s.look.outfit = [Outfit.glasses, .scarf, .headphones, .party][Int(s.t)] }),
    ("colors", [0, 1, 2, 3], mk(.idle) { s in s.look.color = [BodyColor.ocean, .forest, .grape, .snow][Int(s.t)] }),
    ("wide: plan 2/5", T, mk(.working, .edit) { $0.stageUnits = 720; $0.planDone = 2; $0.planTotal = 5 }),
    ("wide: subagents", T, mk(.working, .agent) { $0.stageUnits = 720; $0.agents = 3 }),
    ("wide: 11 subagents", T, mk(.working, .read) { $0.stageUnits = 662; $0.agents = 11 }),
    ("wide: idle walk", [2, 5, 6, 9], mk(.idle) { $0.stageUnits = 720 }),
    ("compaction", [0.2, 0.6, 1.0, 1.4], mk(.working, .read) { $0.reaction = .compact; $0.reactionAge = $0.t; $0.context = 0.6 }),
    ("fail streak", [0.3, 0.8, 1.2, 1.7], mk(.working, .bash) { $0.reaction = .fail; $0.reactionAge = $0.t; $0.failStreak = 3 }),
    ("test streak", [0.2, 0.5, 0.9, 1.3], mk(.working, .bash) { $0.reaction = .success; $0.reactionAge = $0.t; $0.testStreak = 4 }),
    ("meditate", [0.2, 1.0, 2.0, 3.0], mk(.idle, .meditate)),
    ("gestures", [0.2, 0.4, 0.6, 1.0], mk(.idle) { s in s.gesture = s.t < 0.7 ? .bigJump : .dizzy; s.gestureAge = s.t < 0.7 ? s.t : 0.6 }),
]
// Optional second argument: only scenes whose name contains it (e.g. "wide").
let filter = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
let cases = allCases.filter { filter.isEmpty || $0.0.contains(filter) }
let rowsN = cases.count, cols = 4
let img = CGContext(data: nil, width: Int(W * scale) * cols, height: Int(H * scale) * rowsN, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
img.setFillColor(CGColor(gray: 0, alpha: 1)); img.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
img.translateBy(x: 0, y: CGFloat(img.height)); img.scaleBy(x: scale, y: -scale)
NSGraphicsContext.current = NSGraphicsContext(cgContext: img, flipped: true)
Renderer.crisp = false
for (r, (name, times, f)) in cases.enumerated() {
    for (ci, t) in times.enumerated() {
        var sc = Scene(mood: .idle, t: t, title: "", subtitle: "")
        sc.at = t
        f(&sc)
        img.saveGState()
        img.translateBy(x: CGFloat(ci) * W, y: CGFloat(r) * H)
        Renderer.draw(img, bounds: CGRect(x: 0, y: 0, width: W, height: H), scene: sc, compact: false)
        img.setStrokeColor(CGColor(gray: 0.3, alpha: 1)); img.setLineWidth(0.2); img.stroke(CGRect(x: 0, y: 0, width: W, height: H))
        if ci == 0 { NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 4), .foregroundColor: NSColor.gray]).draw(at: NSPoint(x: W - 40, y: 0.3)) }
        img.restoreGState()
    }
}
try! NSBitmapImageRep(cgImage: img.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
