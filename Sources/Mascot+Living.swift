import Cocoa

// MARK: - Living Claude: personalities, looks, per-tool animations, reactions and more
//
// Everything below is additive to the original renderer, so pulling upstream changes stays easy.
// The model (main.swift) fills in the Scene; this part only draws.

enum Activity: String, CaseIterable {
    case none, build, think, read, search, edit, bash, web, agent, meditate
    case skill, mcp, computer, mail, paint, chart, plan
    var isWork: Bool { self != .none && self != .meditate }
}

enum Personality: String, CaseIterable {
    case unknown, haiku, sonnet, opus, fable
    static func from(model id: String) -> Personality {
        let m = id.lowercased()
        for p in [Personality.haiku, .sonnet, .opus, .fable] where m.contains(p.rawValue) { return p }
        return .unknown
    }
    /// Haiku is quick and zippy, Opus calm and deliberate.
    var speed: Double {
        switch self {
        case .haiku: return 1.35
        case .opus: return 0.85
        default: return 1
        }
    }
}

enum Outfit: String, CaseIterable {
    case auto, none, party, glasses, scarf, headphones
    var title: String {
        switch self {
        case .auto: return "Match the model"
        case .none: return "Nothing"
        case .party: return "Party hat"
        case .glasses: return "Glasses"
        case .scarf: return "Scarf"
        case .headphones: return "Headphones"
        }
    }
}

enum BodyColor: String, CaseIterable {
    case clay, ocean, forest, grape, rose, gold, snow
    var hex: UInt32 {
        switch self {
        case .clay: return 0xD97757
        case .ocean: return 0x5B9BD5
        case .forest: return 0x6DBE6A
        case .grape: return 0x9B7BD8
        case .rose: return 0xE87FA8
        case .gold: return 0xE9B949
        case .snow: return 0xE8E4DC
        }
    }
    var title: String { rawValue.capitalized }
}

struct Look: Equatable { var color: BodyColor = .clay; var outfit: Outfit = .auto; var byProject = false }
enum Reaction { case none, fail, success, compact }
enum Gesture { case none, hop, bigJump, dizzy, run }
enum IdleVariant: Int, CaseIterable { case wave, stretch, yawn, juggle, bug }
enum DoneStyle { case quick, normal, marathon }

func doneStyle(_ sc: Scene) -> DoneStyle {
    sc.taskLength < 30 ? .quick : sc.taskLength >= 600 ? .marathon : .normal
}

enum Accessory { case none, sprout, beret, crown, wizard, party, glasses, scarf, headphones, nightcap }

enum AC {
    static let cover = rgb(0x6A9BCC)
    static let line = rgb(0x9A938A)
    static let turn = rgb(0xE4DED3)
    static let glass = CGColor(srgbRed: 0x6A / 255.0, green: 0x9B / 255.0, blue: 0xCC / 255.0, alpha: 0.35)
    static let green = rgb(0x8BD17C)
    static let screen = rgb(0x101010)
    static let purple = rgb(0x8E6BD8)
    static let wizard = rgb(0x5B4BB7)
    static let navy = rgb(0x34446B)
    static let red = rgb(0xE05A47)
    static let pink = rgb(0xE86FA8)
    static let blue = rgb(0x6FB7E8)
    static let cape = rgb(0x8E2F4C)
    static let cap = rgb(0x3B5BA5)
    static let cups = rgb(0x4A4A4A)
    static let cloud = rgb(0x8C939C)
    static let black = rgb(0x000000)
    static let leaf = rgb(0x6DBE6A)
}

func shade(_ v: UInt32, _ k: Double) -> CGColor {
    let f = CGFloat(k)
    return CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255 * f, green: CGFloat((v >> 8) & 0xFF) / 255 * f,
                   blue: CGFloat(v & 0xFF) / 255 * f, alpha: 1)
}

func backOut(_ x: Double) -> Double { 1 + 2.70158 * pow(x - 1, 3) + 1.70158 * pow(x - 1, 2) }

/// Blends two poses; on/off parts (eye style, hidden arms) switch halfway.
func blendPose(_ a: Pose, _ b: Pose, _ k: Double) -> Pose {
    let f = CGFloat(min(1, max(0, k)))
    func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * f }
    func arm(_ x: ArmPose, _ y: ArmPose) -> ArmPose { ArmPose(dx: m(x.dx, y.dx), dy: m(x.dy, y.dy), rot: m(x.rot, y.rot)) }
    var p = f < 0.5 ? a : b
    p.gx = m(a.gx, b.gx); p.gy = m(a.gy, b.gy)
    p.bodyDX = m(a.bodyDX, b.bodyDX); p.bodyDY = m(a.bodyDY, b.bodyDY)
    p.bodyRot = m(a.bodyRot, b.bodyRot); p.bodySY = m(a.bodySY, b.bodySY)
    p.eyeDX = m(a.eyeDX, b.eyeDX); p.eyeDY = m(a.eyeDY, b.eyeDY); p.blink = m(a.blink, b.blink)
    p.lArm = arm(a.lArm, b.lArm); p.rArm = arm(a.rArm, b.rArm)
    for i in 0..<4 {
        p.legRot[i] = m(a.legRot[i], b.legRot[i]); p.legSY[i] = m(a.legSY[i], b.legSY[i])
        p.legLift[i] = m(a.legLift[i], b.legLift[i])
    }
    p.rArmReach = m(a.rArmReach, b.rArmReach); p.legUpperDX = m(a.legUpperDX, b.legUpperDX)
    p.pack = m(a.pack, b.pack); p.spin = m(a.spin, b.spin); p.mouth = m(a.mouth, b.mouth)
    return p
}

/// Pose `a` until `boundary`, then eases into pose `b` (from `a` frozen at the boundary).
func phased(_ t: Double, at boundary: Double, _ a: (Double) -> Pose, _ b: (Double) -> Pose, dur: Double = 0.3) -> Pose {
    if t < boundary { return a(t) }
    if t < boundary + dur { return blendPose(a(boundary), b(t), power2InOut((t - boundary) / dur)) }
    return b(t)
}

// MARK: Working poses (one per kind of tool)

let readPeriod = 2.4
let readTurnAt = 1.9

/// Read (and skills, and planning): holds something open in front, eyes run along the lines.
func readPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    let u = fmod(t, readPeriod)
    p.eyeDY = 3
    p.eyeDX = u < readTurnAt ? CGFloat(lerp(-4, 4, u / readTurnAt))
                             : CGFloat(lerp(4, -4, power2InOut(seg(u, readTurnAt, readPeriod))))
    p.lArm.dx = -6; p.lArm.dy = 14
    p.rArm.dx = 6; p.rArm.dy = 14
    return p
}

func searchPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    let s = sin(t * 2 * .pi / 1.6)
    p.rArm.rot = CGFloat(-25 + 18 * s)
    p.rArmReach = 11
    p.eyeDX = 3
    p.eyeDY = CGFloat(-1 + 2 * s)
    p.bodyRot = CGFloat(1.5 * s)
    for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
    return p
}

// Edit and paint: the pencil (or brush) tip follows each line on the sheet.
let lineYs: [CGFloat] = [30, 40, 50, 60]
let lineStartX: CGFloat = 130, lineLength: CGFloat = 22
let lineTime = 0.8, linePause = 0.6
let editPeriod = Double(lineYs.count) * lineTime + linePause
let pencilFromPivot: CGFloat = 41

func penState(_ t: Double) -> (tip: CGPoint, line: Int, prog: Double) {
    let u = fmod(t, editPeriod)
    let writing = Double(lineYs.count) * lineTime
    if u >= writing {
        let k = power2InOut(seg(u, writing, editPeriod))
        let x = lerp(Double(lineStartX + lineLength), Double(lineStartX), k)
        let y = lerp(Double(lineYs.last!), Double(lineYs[0]), k) - 6 * sin(k * .pi)
        return (CGPoint(x: x, y: y), lineYs.count, 1)
    }
    let i = Int(u / lineTime)
    let prog = clamp01((u - Double(i) * lineTime) / lineTime)
    let wobble = 1.5 * sin(t * 45)
    return (CGPoint(x: Double(lineStartX) + Double(lineLength) * prog, y: Double(lineYs[i]) + wobble), i, prog)
}

func editPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    let tip = penState(t).tip
    let dx = tip.x - G.rPivot.x, dy = tip.y - G.rPivot.y
    p.rArm.rot = atan2(dy, dx) * 180 / .pi
    p.rArmReach = max(0, hypot(dx, dy) - pencilFromPivot)
    p.eyeDX = 4
    p.eyeDY = (tip.y - 45) / 10
    return p
}

let keyBeat = 0.11

func bashPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    p.lArmHidden = true; p.rArmHidden = true
    p.eyeDX = 4; p.eyeDY = 1
    p.bodyDY = CGFloat(0.6 * abs(sin(t * 2 * .pi * 4)))
    return p
}

func webPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.rArm.rot = CGFloat(-55 + 4 * sin(t * 2 * .pi / 1.2))
    p.rArmReach = 11
    p.eyeDX = 3; p.eyeDY = -3
    return p
}

func agentPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.eyeDX = 4
    p.rArm.rot = CGFloat(-40 + 20 * sin(t * 2 * .pi / 0.8))
    p.rArmReach = 11
    return p
}

/// MCP connector: pushes a plug into a socket; data pulses along the cable while connected.
func mcpPush(_ t: Double) -> Double {
    let u = fmod(t, 1.6)
    return power2Out(seg(u, 0.25, 0.45)) * (1 - power2InOut(seg(u, 1.1, 1.4)))
}

func mcpPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    let push = mcpPush(t)
    p.rArmReach = 11 + CGFloat(7 * push)
    p.eyeDX = 4
    p.bodyDX = CGFloat(1.5 * push)
    return p
}

/// Computer use: a big cursor glides between buttons and clicks them.
let cursorTargets: [CGPoint] = [CGPoint(x: 140, y: 8), CGPoint(x: 186, y: 32), CGPoint(x: 156, y: 52), CGPoint(x: 194, y: -2)]
let cursorHop = 1.1

func cursorState(_ t: Double) -> (pos: CGPoint, target: Int, clicking: Bool) {
    let k = Int(t / cursorHop), u = fmod(t, cursorHop)
    let a = cursorTargets[k % cursorTargets.count], b = cursorTargets[(k + 1) % cursorTargets.count]
    let m = CGFloat(power2InOut(min(1, u / 0.7)))
    return (CGPoint(x: a.x + (b.x - a.x) * m, y: a.y + (b.y - a.y) * m), (k + 1) % cursorTargets.count, u > 0.75 && u < 0.95)
}

func computerPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    let st = cursorState(t)
    p.rArm.rot = 25; p.rArmReach = 6
    p.rArm.dy = st.clicking ? 11 : 10
    p.eyeDX = 4
    p.eyeDY = min(4, max(-3, (st.pos.y - 25) / 10))
    return p
}

/// Mail and messages: winds up and flings an envelope that flies off with little wings.
let mailPeriod = 1.8

func mailPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    let u = fmod(t, mailPeriod)
    var rot: Double
    if u < 0.6 { rot = -60 * power2InOut(seg(u, 0, 0.6)) }
    else if u < 0.75 { rot = lerp(-60, 15, power3In(seg(u, 0.6, 0.75))) }
    else { rot = lerp(15, 0, power2Out(seg(u, 0.75, 1.2))) }
    p.rArm.rot = CGFloat(rot)
    p.rArmReach = 11
    p.eyeDX = 4; p.eyeDY = -2
    return p
}

/// Data and charts: points at a board where bars grow.
func chartPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.rArmReach = 11
    p.rArm.rot = CGFloat(-12 + 6 * sin(t * 2 * .pi / 1.2))
    p.eyeDX = 4; p.eyeDY = -1
    return p
}

// MARK: Meditation and sleep

func meditateK(_ t: Double) -> Double { power2Out(seg(t, 0, 0.6)) }

func meditatePose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyes = .closed
    let k = meditateK(t)
    let float = (1 - cos(t * 2 * .pi / 4)) / 2 * k
    p.gy = CGFloat(-5 * float)
    p.bodyDY = CGFloat(18 * k)
    for i in 0..<4 { p.legSY[i] = CGFloat(1 - k) }
    p.bodySY = 1 + 0.025 * CGFloat(sin(t * 2 * .pi / 4))
    p.lArm.dx = CGFloat(-8 * k); p.lArm.dy = CGFloat(15 * k)
    p.rArm.dx = CGFloat(8 * k); p.rArm.dy = CGFloat(15 * k)
    return p
}

func sleepPose(_ t: Double) -> Pose {
    var p = meditatePose(t)
    p.eyes = .sleepy
    p.gy = 0
    p.bodyRot += CGFloat(3 * meditateK(t))
    p.bodySY = 1 + 0.03 * CGFloat(sin(t * 2 * .pi / 5))
    return p
}

// MARK: Waiting: shrug, then wave for help, then hold up a sign

func waveForHelpPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    p.eyeDY = -3
    let ph = t * 2 * .pi / 0.6
    p.lArm.dx = -11; p.rArm.dx = 11
    p.lArm.dy = CGFloat(-18 * max(0, sin(ph)))
    p.rArm.dy = CGFloat(-18 * max(0, -sin(ph)))
    p.gy = CGFloat(-4 * abs(sin(ph)))
    return p
}

func signPose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyeDY = -2
    p.rArmHidden = true
    let hop = sin(.pi * seg(fmod(t, 0.55), 0, 0.3))
    p.gy = CGFloat(-7 * hop)
    p.lArm.dx = -11; p.lArm.dy = CGFloat(-10 * hop)
    return p
}

func waitPose(_ t: Double) -> Pose {
    phased(t, at: 60, { phased($0, at: 20, waitingPose, waveForHelpPose) }, signPose)
}

// MARK: Done

func thumbsPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    p.eyes = .wink
    let k = backOut(seg(t, 0, 0.35))
    p.rArm.rot = CGFloat(-70 * k)
    p.rArmReach = 11
    p.gy = CGFloat(-6 * sin(.pi * seg(t, 0, 0.35)))
    return p
}

func contentPose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyes = .happy
    breathe(&p, t)
    return p
}

func quickDonePose(_ t: Double) -> Pose { phased(t, at: 2.4, thumbsPose, contentPose) }

// MARK: Reactions to tool results

let reactionDur = 1.8

func reactionPose(_ r: Reaction, _ a: Double) -> Pose {
    var p = Pose()
    switch r {
    case .fail:                                           // facepalm and slump
        let k = CGFloat(power2Out(seg(a, 0, 0.25)))
        p.eyes = .focused
        p.bodyDY = 3 * k
        p.bodyRot = -3 * k
        p.eyeDY = 2 * k
        p.lArm.dx = -4 * k; p.lArm.dy = 6 * k
        p.rArm.dy = 6 * k
    case .success:                                        // fist pump with little hops
        let pump = abs(sin(a * 2 * .pi / 0.5)) * (1 - seg(a, 1.2, 1.6))
        p.eyes = .happy
        p.rArmReach = 11
        p.rArm.rot = CGFloat(-60 - 25 * pump)
        p.gy = CGFloat(-6 * pump)
    case .compact:                                        // squash the backpack down
        let k = sin(.pi * seg(a, 0.1, 1.2))
        p.eyes = .focused
        p.bodySY = 1 - 0.12 * CGFloat(k)
        p.lArm.dx = 6 * CGFloat(k); p.lArm.dy = -6 * CGFloat(k)
        p.rArm.dx = -6 * CGFloat(k); p.rArm.dy = -6 * CGFloat(k)
    case .none:
        break
    }
    return p
}

// MARK: Idle tricks (every other idle loop, at home)

func wavePose(_ u: Double) -> Pose {
    var p = Pose()
    breathe(&p, u)
    blink(&p, u)
    let k = power2InOut(seg(u, 0.3, 0.6) * (1 - seg(u, 3.2, 3.6)))
    p.rArmReach = CGFloat(11 * k)
    p.rArm.rot = CGFloat(-70 * k + 15 * sin(u * 2 * .pi / 0.45) * k)
    if k > 0.5 { p.eyes = .happy }
    return p
}

func stretchPose(_ u: Double) -> Pose {
    var p = Pose()
    blink(&p, u)
    let up = power2InOut(seg(u, 0.2, 1.0)) * (1 - power2InOut(seg(u, 2.6, 3.2)))
    let f = CGFloat(up)
    p.lArm.dx = -11 * f; p.rArm.dx = 11 * f
    p.lArm.dy = -26 * f; p.rArm.dy = -26 * f
    p.bodySY = 1 + 0.12 * f
    p.bodyDY = -4 * f
    for i in 0..<4 { p.legSY[i] = 1 + 0.15 * f }
    if up > 0.8 { p.eyes = .closed; p.bodyRot = CGFloat(3 * sin(u * 4)) }
    if u > 3.2 { breathe(&p, u) }
    return p
}

func yawnPose(_ u: Double) -> Pose {
    var p = Pose()
    let open = power2Out(seg(u, 0.3, 0.9)) * (1 - power2InOut(seg(u, 2.0, 2.5)))
    let f = CGFloat(open)
    p.mouth = f
    if open > 0.2 { p.eyes = .closed }
    p.bodySY = 1 + 0.06 * f; p.bodyDY = -2 * f
    p.lArm.dx = -8 * f; p.rArm.dx = 8 * f
    p.lArm.dy = -10 * f; p.rArm.dy = -10 * f
    if u > 2.5 && u < 2.9 { p.bodyDX = CGFloat(1.5 * sin(u * 60)) }      // shake it off
    if u > 2.9 { breathe(&p, u); blink(&p, u) }
    return p
}

let juggleTime = 7.0

func jugglePose(_ u: Double) -> Pose {
    var p = Pose()
    blink(&p, u)
    guard u < juggleTime else { breathe(&p, u); return p }
    let ph = u * 2 * .pi / 0.6
    p.lArm.dx = -11; p.rArm.dx = 11
    p.lArm.dy = CGFloat(-6 * max(0, sin(ph)))
    p.rArm.dy = CGFloat(-6 * max(0, -sin(ph)))
    p.eyeDY = -3
    p.eyeDX = CGFloat(4 * sin(u * 2 * .pi / 1.8))
    return p
}

func ballPos(_ i: Int, _ u: Double) -> CGPoint {
    let ph = fmod(u / 1.8 + Double(i) / 3, 1)
    if ph < 0.65 {
        let s = ph / 0.65
        return CGPoint(x: CGFloat(lerp(0, 107, s)), y: CGFloat(30 - 48 * sin(.pi * s)))
    }
    let s = (ph - 0.65) / 0.35
    return CGPoint(x: CGFloat(lerp(107, 0, s)), y: CGFloat(32 + 2 * sin(.pi * s)))
}

func bugX(_ u: Double) -> CGFloat {
    if u < 2.6 { return CGFloat(lerp(215, 122, u / 2.6)) }
    if u < 3.2 { return 122 }
    return CGFloat(122 + (u - 3.2) * 90)
}

func bugPose(_ u: Double) -> Pose {
    var p = Pose()
    if u < 2.6 {                                           // spot the bug, watch it come closer
        blink(&p, u)
        p.eyeDX = 4; p.eyeDY = CGFloat(lerp(0, 4, seg(u, 0.5, 2.6)))
    } else if u < 3.1 {                                    // crouch...
        let c = CGFloat(power3In(seg(u, 2.6, 3.1)))
        p.bodyDY = 8 * c; p.lArm.dy = 4 * c; p.rArm.dy = 4 * c
        p.eyeDX = 4; p.eyeDY = 4
    } else if u < 3.6 {                                    // ...pounce!
        let k = seg(u, 3.1, 3.6)
        p.gx = CGFloat(30 * power2Out(k)); p.gy = CGFloat(-14 * sin(.pi * k))
        p.lArm.dy = -6; p.rArm.dy = -6; p.eyeDX = 4
    } else if u < 4.4 {                                    // missed: shrug at the fleeing bug
        p.gx = 30; p.eyeDX = 4
        p.lArm.dx = -11; p.rArm.dx = 11; p.lArm.dy = 6; p.rArm.dy = 6
    } else if u < 5.6 {                                    // walk back home
        let k = seg(u, 4.4, 5.6)
        p.gx = CGFloat(30 * (1 - power1InOut(k)))
        p.bodyDY = CGFloat(1.5 * abs(sin(u * 24)))
        p.eyeDX = -4
        for i in 0..<4 { p.legLift[i] = (Int(u * 8) + i) % 2 == 0 ? 3 : 0 }
    } else {
        breathe(&p, u); blink(&p, u)
    }
    return p
}

func variantPose(_ v: IdleVariant, _ u: Double) -> Pose {
    switch v {
    case .wave: return wavePose(u)
    case .stretch: return stretchPose(u)
    case .yawn: return yawnPose(u)
    case .juggle: return jugglePose(u)
    case .bug: return bugPose(u)
    }
}

/// Idle: walk loops alternate with a trick at home, cycling through all of them.
func idleBase(_ sc: Scene) -> (Pose, IdleVariant?, Double) {
    let t = sc.t
    let u = fmod(t, idleLoop)
    if let v = sc.idleVariant { return (variantPose(v, u), v, u) }
    let n = Int(t / idleLoop)
    if n % 2 == 1 {
        let v = IdleVariant.allCases[(n / 2) % IdleVariant.allCases.count]
        return (variantPose(v, u), v, u)
    }
    return (idlePose(t), nil, u)
}

/// Sipping coffee on long jobs: 0...1 through a 3 s sip, every 20 s, after 15 minutes.
func sipProgress(_ sc: Scene) -> Double? {
    guard sc.mood == .working, sc.workFor > 900, sc.reaction == .none || sc.reactionAge > reactionDur + 0.3 else { return nil }
    let u = fmod(sc.workFor, 20)
    guard u > 2, u < 5 else { return nil }
    return (u - 2) / 3
}
