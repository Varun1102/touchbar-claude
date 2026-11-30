import Cocoa
import QuartzCore

// The mascot is built only from rectangles (same idea as the Codrops article), in a
// 1-unit grid where the body spans x 6...100 and the feet touch the ground at y = 84.
// Everything is drawn procedurally every frame from the current mood + elapsed time.

enum Mood: String { case idle, working, waiting, done }

struct ArmPose { var dx: CGFloat = 0; var dy: CGFloat = 0; var rot: CGFloat = 0 }
enum EyeStyle { case normal, focused, happy, closed, wink, dizzy, sleepy }

struct Pose {
    var gx: CGFloat = 0, gy: CGFloat = 0
    var bodyDX: CGFloat = 0, bodyDY: CGFloat = 0, bodyRot: CGFloat = 0, bodySY: CGFloat = 1
    var eyeDX: CGFloat = 0, eyeDY: CGFloat = 0, blink: CGFloat = 1, eyes: EyeStyle = .normal
    var lArm = ArmPose(), rArm = ArmPose()
    var legRot: [CGFloat] = [0, 0, 0, 0]
    var legSY: [CGFloat] = [1, 1, 1, 1]
    var legLift: [CGFloat] = [0, 0, 0, 0]
    var rArmHidden = false
    var lArmHidden = false
    var pack: CGFloat = 0         // backpack size (context used), 0 = none
    var spin: CGFloat = 0         // whole-mascot rotation in degrees (big jump)
    var mouth: CGFloat = 0        // 0 closed ... 1 wide open (yawn)
    var rArmReach: CGFloat = 0    // extra arm length out to the right (the arm stays rooted in the body)
    var legUpperDX: CGFloat = 0
    var legHipPivot = false       // walking: legs swing from the hip (and get clipped by the ground)   // two-part legs: feet stay planted, the upper part sways with the body
}

struct Scene {
    var mood: Mood
    var t: Double          // seconds since this mood started
    var title: String
    var subtitle: String
    var activity: Activity = .none   // which animation to play within the mood (per tool, meditation)
    var at: Double = 0               // seconds since this activity started
    var personality: Personality = .unknown
    var look = Look()
    var reaction: Reaction = .none
    var reactionAge: Double = 99
    var longRun = false              // a command has been running a while
    var taskLength: Double = 60      // done: how long the task took
    var workFor: Double = 0          // working: seconds into the current task
    var context: Double = 0          // share of the context window used, 0...1
    var night = false
    var gesture: Gesture = .none
    var gestureAge: Double = 99
    var gestureDir: CGFloat = 1
    var others: [Mood] = []          // other sessions, shown as mini mascots
    var blendFrom: Pose?             // pose to ease out of after a change of mood or activity
    var blendK: Double = 1
    var idleVariant: IdleVariant?    // preview: force an idle trick
}

// MARK: - Geometry & palette

private enum G {
    // Same proportions as the reference (Codrops article): one ~11-unit "pixel" grid.
    // Outer legs line up with the body's edges; arms are leg-width blocks on each side.
    static let body = CGRect(x: 11, y: 0, width: 85, height: 60)
    // Hands are 22x22 squares centred on the body edge: at rest half is tucked inside the
    // body (11 wide showing); when an arm moves, the whole square swings out.
    static let lArm = CGRect(x: 0, y: 22, width: 22, height: 22)
    static let rArm = CGRect(x: 85, y: 22, width: 22, height: 22)
    static let lPivot = CGPoint(x: 11, y: 33)
    static let rPivot = CGPoint(x: 96, y: 33)
    static let eyeX: [CGFloat] = [20, 76]
    static let eyeY: CGFloat = 12, eyeSize: CGFloat = 11
    static let legX: [CGFloat] = [11, 32, 64, 85]
    static let legW: CGFloat = 11, hip: CGFloat = 60, ground: CGFloat = 86
    static let bodyPivot = CGPoint(x: 53.5, y: 60)
    // vertical units visible in the bar: -21 ... 89
    static let viewTop: CGFloat = -21, viewUnits: CGFloat = 110
}

private func rgb(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: 1)
}

private enum C {
    static var clay = rgb(0xD97757)      // var: the Look menu recolours the mascot
    static var clayDark = rgb(0xB8603F)
    static let eye = rgb(0x2A1B16)
    static let wood = rgb(0x8A5A3B)
    static let steel = rgb(0xA7AFB8)
    static let steelDark = rgb(0x7D858F)
    static let brick = rgb(0xC9B8A6)
    static let brickNew = rgb(0xF0DCC4)
    static let pole = rgb(0xD9D4CB)
    static let gold = rgb(0xF2C14E)
    static let ink = rgb(0x1E1E1E)
    static let flagDark = rgb(0x4A4A4A)   // visible on the black Touch Bar
    static let paper = rgb(0xF4F1EA)
    static let confetti: [CGColor] = [0xD97757, 0xF2C14E, 0x6FB7E8, 0x8BD17C, 0xE86FA8, 0xF4F1EA].map(rgb)
}

// MARK: - Easing / helpers (GSAP-style)

private func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
private func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp01((t - a) / (b - a)) }
private func power2Out(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
private func power2InOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
private func power3In(_ x: Double) -> Double { x * x * x }
private func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
private func rad(_ deg: CGFloat) -> CGFloat { deg * .pi / 180 }
private func fmod(_ a: Double, _ b: Double) -> Double { let r = a.truncatingRemainder(dividingBy: b); return r < 0 ? r + b : r }

/// Tiny deterministic RNG so particles look random but stay stable frame to frame.
private struct LCG {
    var s: UInt64
    init(_ seed: Int) { s = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 1013904223) | 1 }
    mutating func next() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
    }
}

// MARK: - Poses per mood

private func breathe(_ p: inout Pose, _ t: Double) {
    let b = sin(t * 2 * .pi / 2.8)
    p.bodySY = 1 + 0.02 * CGFloat(b)
    p.lArm.dy -= 0.7 * CGFloat(b)
    p.rArm.dy -= 0.7 * CGFloat(b)
}

private func blink(_ p: inout Pose, _ t: Double) {
    let bt = fmod(t, 3.7)
    if bt > 3.56 || (Int(t / 3.7) % 3 == 2 && bt > 3.30 && bt < 3.42) { p.blink = 0.15 }
}

/// Lean left (k < 0) or right (k > 0): eyes, body and legs move in one beat.
private func lean(_ p: inout Pose, _ k: Double) {
    let a = CGFloat(abs(k)), s: CGFloat = k < 0 ? -1 : 1
    p.eyeDX += 3 * s * a
    p.bodyRot += 3 * s * a
    p.bodyDX += 3 * s * a
    p.bodyDY -= 5 * a
    let rot: [CGFloat] = k < 0 ? [-7, -8, -8, -9] : [9, 8, 8, 7]
    let sy: [CGFloat] = k < 0 ? [0.35, 0.3, 0.2, 0.15] : [0.15, 0.2, 0.3, 0.35]
    for i in 0..<4 { p.legRot[i] += rot[i] * a; p.legSY[i] += sy[i] * a }
}

// Idle, based on the "Walking Claude" clip: look around (lean left, lean right), look down,
// a small hop, then a crouched scuttle to the right where the lowered body pushes the legs
// into the ground clip so only stubs show. Then the same on the other side, walking back.
private let walkDistance: CGFloat = 70
private let lookDuration = 3.4     // lean L, lean R, settle, look down, hop
private let walkDuration = 1.5
private let restDuration = 0.6      // short pause before looking around (walk starts at 4 s)
private let restAfterWalk = 1.8    // breathe and blink after arriving
private let idleHalf = restDuration + lookDuration + walkDuration + restAfterWalk
let idleLoop = idleHalf * 2   // internal: the model starts meditating on a loop boundary

private func power3InOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
private func sineOut(_ x: Double) -> Double { sin(x * .pi / 2) }
private func power1InOut(_ x: Double) -> Double { power2InOut(x) * 0.5 + x * 0.5 }

private func idlePose(_ t: Double) -> Pose {
    var p = Pose()
    let lt = fmod(t, idleLoop)
    let goingBack = lt >= idleHalf
    let u = goingBack ? lt - idleHalf : lt        // time within this half
    let dir: CGFloat = goingBack ? -1 : 1         // walking direction for this half
    let startX: CGFloat = goingBack ? walkDistance : 0
    p.gx = startX

    if u < restDuration {
        // Quiet moment: breathe and blink.
        breathe(&p, u)
        blink(&p, t)
        return p
    }
    let v = u - restDuration
    if v < lookDuration {
        // Lean left, hold; lean right, hold; settle with eyes down; hop.
        var k = 0.0
        if v < 1.0 { k = -power2Out(seg(v, 0, 0.35)) }
        else if v < 2.0 { k = lerp(-1, 1, power2InOut(seg(v, 1.0, 1.35))) }
        else { k = 1 - power2Out(seg(v, 2.0, 2.3)) }
        lean(&p, k)
        if v < 2.3 { blink(&p, t) }
        if v >= 2.3 { p.eyeDY = CGFloat(4 * power2Out(seg(v, 2.3, 2.45))) }  // look down
        if v >= 2.55 && v < 2.65 {                                           // crouch, gathering
            let c = power3In(seg(v, 2.55, 2.65))
            p.bodyDY = CGFloat(8 * c); p.lArm.dy = CGFloat(4 * c); p.rArm.dy = CGFloat(4 * c)
        } else if v >= 2.65 && v < 3.15 {                                    // the hop
            let h = v < 2.9 ? sineOut(seg(v, 2.65, 2.9)) : 1 - power3In(seg(v, 2.9, 3.15))
            p.gy = CGFloat(-14 * h)
            p.gx += dir * CGFloat(6 * seg(v, 2.65, 3.15))
        } else if v >= 3.15 {                                                // land low into the walk
            let c = power2Out(seg(v, 3.15, 3.4))
            p.gx += dir * 6
            p.bodyDY = CGFloat(9 * c); p.lArm.dy = CGFloat(-2 * c); p.rArm.dy = CGFloat(-2 * c)
            p.legHipPivot = true
            p.eyeDY = CGFloat(4 * (1 - c))
            p.eyeDX = 4 * dir * CGFloat(c)
        }
        return p
    }
    // Crouched scuttle: the body stays low, legs swing from the hip in alternating pairs.
    let w = v - lookDuration
    if w < walkDuration {
        let prog = power1InOut(seg(w, 0, walkDuration - 0.2))
        p.gx += dir * (6 + (walkDistance - 6) * CGFloat(prog))
        p.legHipPivot = true
        let phase = w / 0.26 * 2 * .pi
        let standUp = seg(w, walkDuration - 0.2, walkDuration)
        let low = 9 * (1 - power2Out(standUp))
        p.bodyDY = CGFloat(low + 1.5 * abs(sin(phase)) * (1 - standUp))
        p.eyeDX = 4 * dir
        for i in 0..<4 {
            let s = sin(phase + (i % 2 == 0 ? 0 : .pi)) * (1 - standUp)
            // Alternate pairs: one pair lifts clear of the ground while the other is planted.
            // (The legs reach below the ground while crouched, so lift from the crouch depth.)
            let up: CGFloat = s > 0.15 ? 7 : 0
            p.legLift[i] = CGFloat(low) + up
        }
        p.lArm.dy = CGFloat(-2 * (1 - standUp)); p.rArm.dy = p.lArm.dy
    } else {
        p.gx = startX + dir * walkDistance
        breathe(&p, w - walkDuration)
        blink(&p, t)
    }
    return p
}

private let hammerPeriod = 0.72
private let hammerImpact = 0.58

private func hammerAngle(_ u: Double) -> Double {
    if u < 0.34 { return lerp(95, -35, power2Out(u / 0.34)) }               // wind up
    if u < 0.48 { return -35 - 5 * sin(.pi * (u - 0.34) / 0.14) }           // anticipation
    if u < hammerImpact { return lerp(-35, 95, power3In((u - 0.48) / 0.10)) } // strike
    return 95 - 10 * sin(.pi * (u - hammerImpact) / (hammerPeriod - hammerImpact)) // rebound
}

private func workingPose(_ t: Double) -> Pose {
    var p = Pose()
    let u = fmod(t, hammerPeriod)
    let ang = hammerAngle(u)
    p.rArm.rot = CGFloat(ang)
    p.bodyRot = CGFloat((ang - 30) / 65 * 2.5)
    p.bodyDX = CGFloat((ang - 30) / 65 * 1.5)
    if u >= hammerImpact {
        let k = 1 - (u - hammerImpact) / (hammerPeriod - hammerImpact)
        p.bodySY = 1 - 0.05 * CGFloat(k)
        p.lArm.dy = 2 * CGFloat(k)
    }
    p.eyes = .normal                 // eyes fully open while working
    p.eyeDX = 3
    p.rArmReach = 11                 // hammer arm is longer: reaches a full square out of the body
    for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
    return p
}

private func waitingPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.eyeDY = -2
    // Shrug: both hands fully out (whole 22x22 squares, touching the body). They pop up with
    // the shoulders, hang there a beat, then drop with a little overshoot bounce and rest.
    let u = fmod(t, 1.6)
    var lift = 0.0                                   // + = up
    if u < 0.14 { lift = power2Out(u / 0.14) }                                    // quick pop up
    else if u < 0.55 { lift = 1 }                                                 // hold the shrug
    else if u < 0.68 { lift = lerp(1, -0.45, power3In(seg(u, 0.55, 0.68))) }      // drop
    else if u < 0.84 { lift = lerp(-0.45, 0.15, power2Out(seg(u, 0.68, 0.84))) }  // bounce back up
    else if u < 0.96 { lift = lerp(0.15, 0, power2InOut(seg(u, 0.84, 0.96))) }    // settle
    p.lArm.dx = -11
    p.rArm.dx = 11
    let handsLower: CGFloat = 9                      // whole shrug sits lower on the body
    p.lArm.dy += handsLower - CGFloat(8 * lift)
    p.rArm.dy += handsLower - CGFloat(8 * lift)
    p.bodyDY -= CGFloat(3 * max(0, lift))            // shoulders come up with the hands
    p.eyeDY -= CGFloat(1 * max(0, lift))
    return p
}

private let celebrateDuration = 3.0   // three full stomp cycles (24 frames x 125 ms)
private let stompFrame = 0.125

private func stompPose(_ f: Int) -> Pose {
    var p = Pose()
    p.eyes = .happy
    let m: CGFloat = f >= 4 ? -1 : 1     // frames 4...7 mirror 0...3
    switch f % 4 {
    case 0:
        p.bodyRot = -6 * m; p.bodyDX = -3 * m
        if m > 0 { p.lArm.rot = 70; p.rArm.rot = 10; p.legLift = [0, 0, 6, 6] }
        else { p.rArm.rot = -70; p.lArm.rot = -10; p.legLift = [6, 6, 0, 0] }
    case 1:
        p.gy = -11; p.bodySY = 1.04; p.lArm.rot = 78; p.rArm.rot = -78
    case 2:
        p.gy = -4; p.lArm.rot = 50; p.rArm.rot = -50
    default:
        p.bodySY = 0.92; p.lArm.rot = 20; p.rArm.rot = -20
    }
    return p
}

// Flag waver, matched to the reference clip: the pole always stays vertical and the flag is
// a sequence of drawn poses (edge-on, streaming right, streaming left, up-left), one per
// 80 ms. The hand pulls against the flag, the body sways opposite to it (feet planted), and
// the low left hand drops when the body shifts left. The first three poses (the flag rising)
// play once, then the loop repeats.
private let flagFrame = 0.08
private enum FlagShape { case limp, half, edge, right, left, leftHigh }
private struct FlagKey { let shape: FlagShape; let sway: CGFloat; let hand: CGFloat; let lhand: CGFloat }
private let flagRise: [FlagKey] = [
    FlagKey(shape: .limp, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .half, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .edge, sway: -2, hand: -1, lhand: 0),
]
private let flagLoop: [FlagKey] = [
    FlagKey(shape: .right, sway: -5, hand: -3, lhand: 4),
    FlagKey(shape: .right, sway: -5, hand: -4, lhand: 4),
    FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .left, sway: 4, hand: 3, lhand: 0),
    FlagKey(shape: .left, sway: 4, hand: 4, lhand: 0),
    FlagKey(shape: .leftHigh, sway: 4, hand: 5, lhand: 0),
    FlagKey(shape: .leftHigh, sway: 0, hand: 5, lhand: 0),
    FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
]

private func flagKey(_ tf: Double) -> FlagKey {
    let step = Int(tf / flagFrame)
    return step < flagRise.count ? flagRise[step] : flagLoop[(step - flagRise.count) % flagLoop.count]
}

private func flagPose(_ tf: Double) -> Pose {
    var p = Pose()
    let k = flagKey(tf)
    p.eyes = .happy
    p.rArmHidden = true
    p.bodyDX = k.sway
    p.legUpperDX = k.sway
    p.lArm.dx = -11                            // left hand fully out: the whole 22x22 square
    p.lArm.dy = 10 + k.lhand
    return p
}

/// Flag cells for a pose as (column, row): column 0 is the pole, negative is left;
/// row 0 is level with the top of the pole and rows grow downwards. Outlines traced from
/// the reference clip (cells are ~0.4 of a leg wide, the flag ~11 cells across).
private func flagCells(_ shape: FlagShape) -> [(Int, Int)] {
    var cells: [(Int, Int)] = []
    func column(_ c: Int, _ top: Int, _ bottom: Int, ragged: Bool = false) {
        guard bottom >= top else { return }
        for r in top...bottom where !(ragged && (r - top) % 2 == 1) { cells.append((c, r)) }
    }
    switch shape {
    case .limp:                                    // hanging down the pole
        column(1, 0, 4)
        column(2, 1, 5, ragged: true)
    case .half:                                    // lifting out to the right, still drooping
        for c in 1...5 { column(c, c / 2, c / 2 + 3, ragged: c == 5) }
    case .edge:                                    // turning through: a stub left, bulk right
        column(-1, 0, 3)
        for c in 1...4 { column(c, c / 3, 5 - c / 2, ragged: c == 4) }
    case .right:                                   // streaming right, sloping down to the tip
        for c in 1...7 { let top = max(0, (c - 2) / 2); column(c, top, top + 3, ragged: c == 7) }
    case .left:                                    // streaming left, the far end curling down
        for c in 1...6 {
            let top = c <= 4 ? 0 : c - 4
            let bottom = c <= 3 ? 3 : c
            column(-c, top, bottom, ragged: c == 6)
        }
    case .leftHigh:                                // whipped up-left, far end flicked up a row
        for c in 1...7 {
            let top = c >= 4 ? -1 : 0
            let bottom = c <= 3 ? 4 : 3
            column(-c, top, bottom, ragged: c == 7)
        }
    }
    return cells
}

/// How far up the view reaches: zooms out for the flag so the pole fits in the 30 pt bar.
private func viewTop(_ sc: Scene) -> CGFloat {
    guard sc.mood == .done, doneStyle(sc) != .quick else { return G.viewTop }
    let celebrateTop: CGFloat = -80     // room for the reaching hand and the confetti
    if sc.t <= celebrateDuration { return celebrateTop }
    return CGFloat(lerp(Double(celebrateTop), -38, power2InOut(seg(sc.t - celebrateDuration, 0, 0.35))))
}

// MARK: - Renderer

enum Renderer {
    /// Draws the scene into `bounds` of a flipped view.
    static func draw(_ c: CGContext, bounds: CGRect, scene: Scene, compact: Bool) {
        prepare(scene)
        let s0 = bounds.height / G.viewUnits
        let top = viewTop(scene)
        let s = bounds.height / (G.ground + 3 - top)
        let keepCentre = G.body.midX * (s0 - s)     // zooming keeps the mascot centred where it was
        let x0: CGFloat = (compact ? bounds.minX + 2 + 10 * s0 : bounds.minX + 8 + 22 * s0) + keepCentre

        if !compact {
            drawText(scene, x: bounds.minX + 8 + 22 * s0 + 206 * s0 + 10, maxX: bounds.maxX - 6 - othersWidth(scene), bounds: bounds)
        }

        c.saveGState()
        c.setShouldAntialias(!crisp)
        if !compact { drawOthers(c, bounds: bounds, scene: scene) }
        c.clip(to: bounds)
        c.translateBy(x: x0, y: bounds.minY - top * s)
        c.scaleBy(x: s, y: s)
        drawStage(c, scene, compact: compact)
        c.restoreGState()
    }

    private static func drawStage(_ c: CGContext, _ sc: Scene, compact: Bool) {
        drawLivingStage(c, sc, compact: compact)
    }

    // MARK: Mascot

    private static func applyArm(_ c: CGContext, _ a: ArmPose, pivot: CGPoint) {
        c.translateBy(x: a.dx, y: a.dy)
        c.translateBy(x: pivot.x, y: pivot.y)
        c.rotate(by: rad(a.rot))
        c.translateBy(x: -pivot.x, y: -pivot.y)
    }

    private static func applyBody(_ c: CGContext, _ p: Pose) {
        c.translateBy(x: p.bodyDX, y: p.bodyDY)
        c.translateBy(x: G.bodyPivot.x, y: G.bodyPivot.y)
        c.rotate(by: rad(p.bodyRot))
        c.scaleBy(x: 1, y: p.bodySY)
        c.translateBy(x: -G.bodyPivot.x, y: -G.bodyPivot.y)
    }

    static func drawMascot(_ c: CGContext, _ p: Pose, prop: ((CGContext) -> Void)? = nil,
                           bodyProp: ((CGContext) -> Void)? = nil) {
        c.saveGState()
        c.translateBy(x: p.gx, y: p.gy)
        if p.spin != 0 {
            c.translateBy(x: G.body.midX, y: 43); c.rotate(by: rad(p.spin)); c.translateBy(x: -G.body.midX, y: -43)
        }

        // Legs pivot at the feet and are clipped at the ground so stretching never pokes through.
        c.saveGState()
        c.clip(to: CGRect(x: -60, y: -80, width: 300, height: 80 + G.ground))
        c.setFillColor(C.clay)
        for i in 0..<4 {
            c.saveGState()
            if p.legHipPivot {
                c.translateBy(x: G.legX[i] + G.legW / 2, y: G.hip + p.bodyDY)
                c.rotate(by: rad(p.legRot[i]))
                let len = G.ground - G.hip - p.legLift[i]
                c.fill(CGRect(x: -G.legW / 2, y: -6, width: G.legW, height: len + 6))
                c.restoreGState()
                continue
            }
            c.translateBy(x: G.legX[i] + G.legW / 2, y: G.ground)
            c.rotate(by: rad(p.legRot[i]))
            c.scaleBy(x: 1, y: p.legSY[i])
            let full = G.ground - G.hip + 6
            if p.legUpperDX != 0 {
                let foot: CGFloat = 9
                c.fill(CGRect(x: -G.legW / 2, y: -foot, width: G.legW, height: foot))
                c.fill(CGRect(x: -G.legW / 2 + p.legUpperDX, y: -full, width: G.legW, height: full - foot + 0.5))
            } else {
                c.fill(CGRect(x: -G.legW / 2, y: -full, width: G.legW, height: full - p.legLift[i]))
            }
            c.restoreGState()
        }
        c.restoreGState()

        c.saveGState()
        applyBody(c, p)
        drawBehind(c, p)
        c.setFillColor(C.clay)
        var arms: [(ArmPose, CGRect, CGPoint)] = []
        if !p.lArmHidden { arms.append((p.lArm, G.lArm, G.lPivot)) }
        if !p.rArmHidden {
            var r = G.rArm; r.size.width += p.rArmReach
            arms.append((p.rArm, r, G.rPivot))
        }
        for (arm, rect, pivot) in arms {
            c.saveGState(); applyArm(c, arm, pivot: pivot); c.fill(rect); c.restoreGState()
        }
        c.fill(G.body)
        drawEyes(c, p)
        drawFace(c, p)
        bodyProp?(c)
        if let prop {
            c.saveGState(); applyArm(c, p.rArm, pivot: G.rPivot); prop(c); c.restoreGState()
        }
        c.restoreGState()
        c.restoreGState()
    }

    private static func drawEyes(_ c: CGContext, _ p: Pose) {
        c.setFillColor(C.eye)
        c.setStrokeColor(C.eye)
        for ex in G.eyeX {
            let x = ex + p.eyeDX, y = G.eyeY + p.eyeDY
            switch p.eyes {
            case .normal:
                let h = G.eyeSize * p.blink
                c.fill(CGRect(x: x, y: y + (G.eyeSize - h) / 2, width: G.eyeSize, height: h))
            case .focused:
                c.fill(CGRect(x: x, y: y + 3, width: G.eyeSize, height: 6))
            case .happy:
                // Pixel ^ made of 6-unit blocks: a bar with a block under each end.
                // Nudged slightly towards the middle of the face.
                // Centred 22 units either side of the middle of the face.
                let cx = (ex < G.body.midX ? G.body.midX - 24 : G.body.midX + 24) + p.eyeDX
                let topGap: CGFloat = 8.5
                let hy = G.body.minY + topGap + p.eyeDY
                c.fill(CGRect(x: cx - 6, y: hy, width: 12, height: 6))
                c.fill(CGRect(x: cx - 12, y: hy + 6, width: 6, height: 6))
                c.fill(CGRect(x: cx + 6, y: hy + 6, width: 6, height: 6))
            case .closed:
                // Peaceful closed eyes: a small upturned arc.
                c.fill(CGRect(x: x, y: y + 6, width: G.eyeSize, height: 3))
                c.fill(CGRect(x: x - 3, y: y + 3, width: 3, height: 3))
                c.fill(CGRect(x: x + G.eyeSize, y: y + 3, width: 3, height: 3))
            case .wink:
                if ex < G.body.midX {
                    c.fill(CGRect(x: x, y: y, width: G.eyeSize, height: G.eyeSize))
                } else {
                    c.fill(CGRect(x: x, y: y + 6, width: G.eyeSize, height: 3))
                    c.fill(CGRect(x: x - 3, y: y + 3, width: 3, height: 3))
                    c.fill(CGRect(x: x + G.eyeSize, y: y + 3, width: 3, height: 3))
                }
            case .dizzy:
                // Pixel X.
                for (dx, dy) in [(0, 0), (8, 0), (4, 4), (0, 8), (8, 8)] as [(CGFloat, CGFloat)] {
                    c.fill(CGRect(x: x + dx, y: y + dy, width: 3.5, height: 3.5))
                }
            case .sleepy:
                c.fill(CGRect(x: x, y: y + 7, width: G.eyeSize, height: 2.5))
            }
        }
    }

    // MARK: Props (drawn in right-arm space; hand is around x 98...116, y 26...42)

    private static func drawHammer(_ c: CGContext) {
        // Drawn for the long (reaching) arm: the hand end is at x 107...118.
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 110, y: 4, width: 5, height: 30))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: 101, y: -4, width: 23, height: 11))
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: 119, y: -4, width: 5, height: 11))
        // The whole arm is drawn again on top, from inside the body to the hand, so it stays
        // joined to the body however far it swings (no gap at the shoulder).
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    /// Drawn in body space: raised hand on the body's top-right corner, a vertical pole, and
    /// the flag as 5-unit checker cells (white and grey, since the Touch Bar is black).
    private static func drawFlag(_ c: CGContext, _ tf: Double) {
        let k = flagKey(tf)
        let g: CGFloat = 6.5                     // big flag cells, fewer of them
        // Hand sticks out of the body's right side at arm height, gripping the pole.
        let handTop: CGFloat = G.rArm.minY
        let hx = G.rArm.minX + k.hand
        c.setFillColor(C.clay)
        c.fill(CGRect(x: hx, y: handTop, width: G.rArm.width, height: G.rArm.height))

        // When the flag whips up-left, the top of the pole kicks one cell out to the right of
        // the part in the hand, leaving a step in the pole (as in the reference).
        let poleX = hx + 15
        let topShift: CGFloat = k.shape == .leftHigh ? g : 0
        let poleTopY: CGFloat = handTop - 7 * g
        for (col, row) in flagCells(k.shape) {
            c.setFillColor((row + col) % 2 == 0 ? C.paper : C.flagDark)
            c.fill(CGRect(x: poleX + topShift + CGFloat(col) * g, y: poleTopY + CGFloat(row) * g,
                          width: g, height: g))
        }
        c.setFillColor(rgb(0xFFFFFF))   // white pole
        var y = poleTopY
        while y < handTop {
            let lower = y >= handTop - 3 * g
            c.fill(CGRect(x: lower ? poleX : poleX + topShift, y: y, width: g, height: g + 0.3))
            y += g
        }
    }

    // MARK: World effects

    private static func drawWall(_ c: CGContext, _ t: Double) {
        // A brick lands every second hammer strike; the wall resets after 16 bricks.
        let strikes = t < hammerImpact ? 0 : Int((t - hammerImpact) / hammerPeriod) + 1
        let n = (strikes / 2) % 17
        for i in 0..<n {
            let row = i / 4, col = i % 4
            var y = G.ground - CGFloat(row + 1) * 8 + 1
            let x = 135 + CGFloat(col) * 13 + (row % 2 == 1 ? 6 : 0)
            var color = C.brick
            if i == n - 1 {
                let landed = hammerImpact + Double(2 * n - 1) * hammerPeriod
                let k = clamp01((t - landed) / 0.16)
                y -= CGFloat(14 * (1 - k) * (1 - k))
                if t - landed < 0.5 { color = C.brickNew }
            }
            c.setFillColor(color)
            c.fill(CGRect(x: x, y: y, width: 12, height: 7))
        }
    }

    private static func drawSparks(_ c: CGContext, _ t: Double) {
        guard t >= hammerImpact else { return }
        let k = Int((t - hammerImpact) / hammerPeriod)
        let age = t - (hammerImpact + Double(k) * hammerPeriod)
        guard age < 0.26 else { return }
        var rng = LCG(k)
        for i in 0..<6 {
            let ang = -Double.pi * (0.15 + 0.7 * rng.next())
            let v = 90 + 80 * rng.next()
            let x = 133 + cos(ang) * v * age
            let y = 52 + sin(ang) * v * age + 260 * age * age
            c.setFillColor(i % 2 == 0 ? C.gold : C.paper)
            let sz: CGFloat = age < 0.15 ? 4 : 3
            c.fill(CGRect(x: (x / 2).rounded() * 2, y: (y / 2).rounded() * 2, width: sz, height: sz))
        }
    }

    // MARK: Celebration (sprite frames measured from the reference clip)

    /// One stomp frame. Drawn on the reference's pixel grid: P = one leg width, x in pixels
    /// from the body's left edge, y in pixels up from the ground. Frames: 0 squat, 1-3 reach
    /// up-right (the tilt is drawn as half-pixel steps, not a rotation), 4 squat, 5-7 mirrored.
    private static func drawStompSprite(_ c: CGContext, _ frame: Int) {
        let P: CGFloat = G.legW
        let mirrored = frame >= 5
        let f = frame >= 4 ? frame - 4 : frame
        func px(_ x: CGFloat) -> CGFloat { mirrored ? 8 - x : x }
        // Pieces are collected and filled as one shape, so touching columns have no seams.
        var rects: [CGRect] = []
        func cell(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            let a = px(x0), b = px(x1)
            rects.append(CGRect(x: G.body.minX + min(a, b) * P, y: G.ground - y1 * P,
                                width: abs(b - a) * P, height: (y1 - y0) * P))
        }
        var eyes: [(CGFloat, CGFloat)] = []
        if f == 0 {
            // Squat: low body, both hands straight out as full squares, stubby legs.
            for lx in [0, 2, 5, 7] as [CGFloat] { cell(lx, 0, lx + 1, 1.5) }
            cell(0, 1, 8, 6.75)
            cell(-2, 1.75, 0, 3.75)
            cell(8, 1.75, 10, 3.75)
            eyes = [(0.9, 3.75), (5.9, 3.75)]
        } else {
            let reachHigh = f == 2
            let lift: CGFloat = f == 3 ? 0.3 : (f == 2 ? 0.3 : 0)   // stomp: far legs leave the ground
            let drop: CGFloat = reachHigh ? -0.25 : 0
            // Legs: near pair planted, far pair (under the raised hand) a little shorter.
            cell(0, 0, 1, 2.6); cell(2, 0, 3, 2.6)
            cell(5, lift, 6, 3.1); cell(7, lift, 8, 3.1)
            // Body columns step up towards the raised hand.
            cell(0, 2.33 + drop, 2, 8.5 + drop)
            cell(2, 2.33 + drop, 4, 9.0 + drop)
            cell(4, 2.8 + drop, 8, 9.5 + drop)
            // Raised hand: a tall block on the top corner; angled further out when reaching high.
            if reachHigh {
                cell(7.5, 8.2, 8, 9.6)
                cell(7.9, 8.25, 9.5, 10.45)
                cell(8, 7.9, 9.0, 8.3)
                cell(8, 7.6, 8.5, 7.95)
            } else {
                cell(7.75, 7.5, 9.75, 10.4)
            }
            // Other hand sticks straight out (lower on the high reach).
            if reachHigh { cell(-2, 2.9, 0, 4.9) } else { cell(-2, 4.25, 0, 6.3) }
            eyes = [(0.9, 6.45 + drop), (6.0, 7.5 + drop)]
        }
        c.setFillColor(C.clay)
        c.beginPath(); c.addRects(rects); c.fillPath()
        rects.removeAll()
        for (ex, ey) in eyes { cell(ex, ey, ex + 1, ey + 1) }
        c.setFillColor(C.eye)
        c.beginPath(); c.addRects(rects); c.fillPath()
    }

    /// Confetti burst sprite, transcribed from the reference's 8 frames. Each frame is a fixed
    /// scatter of 12 px squares (pairs make the bars and diagonals) in a 235 px cell: a tight
    /// cluster that spreads, drifts down and thins out to one dot. The whole cell moves through
    /// the air with the article's particleYOffsets. 0 = orange, 1 = pink, 2 = blue.
    private static let burstY: [CGFloat] = [-65, -72, -76, -70, -58, -42, -22, 0]
    private static let burstFrames: [[(CGFloat, CGFloat, Int)]] = [
        [(43, 39, 0), (55, 39, 0), (103, 44, 1), (91, 56, 1), (18, 72, 2), (18, 84, 2),
         (56, 72, 1), (56, 84, 1), (103, 86, 0), (91, 98, 0), (30, 109, 2), (42, 121, 2),
         (113, 119, 2), (101, 131, 2)],
        [(67, 20, 0), (79, 20, 0), (135, 20, 1), (147, 20, 1), (67, 46, 1), (79, 58, 1),
         (19, 51, 2), (31, 63, 2), (114, 85, 0), (126, 85, 0), (54, 109, 2), (66, 109, 2),
         (149, 121, 2), (161, 133, 2)],
        [(81, 21, 0), (69, 33, 0), (149, 32, 1), (161, 44, 1), (69, 65, 1), (81, 65, 1),
         (12, 78, 2), (24, 78, 2), (116, 86, 0), (128, 98, 0), (55, 109, 2), (43, 121, 2),
         (163, 127, 2), (163, 139, 2)],
        [(73, 26, 0), (73, 38, 0), (204, 34, 1), (204, 46, 1), (67, 66, 1), (55, 78, 1),
         (17, 92, 2), (140, 92, 0), (152, 92, 0), (37, 119, 2), (37, 131, 2),
         (198, 136, 2), (186, 148, 2)],
        [(70, 56, 0), (82, 68, 0), (204, 88, 1), (70, 109, 1), (17, 120, 2), (157, 127, 0),
         (32, 154, 2), (198, 172, 2), (186, 184, 2)],
        [(59, 99, 0), (189, 127, 1), (17, 193, 2), (177, 222, 2)],
        [(17, 149, 0), (147, 176, 1)],
        [(17, 203, 1)],
    ]
    private static let confettiColors: [CGColor] = [rgb(0xD97757), rgb(0xC46686), rgb(0x6A9BCC)]

    private static func drawConfetti(_ c: CGContext, _ t: Double) {
        // Burst 1 fires one frame in, when the right hand is up; burst 2 (mirrored, from the
        // left) fires six frames in, at the opposite stomp. Each repeats every 8 frames.
        let cycle = 8 * stompFrame
        let k: CGFloat = 0.42                      // reference px -> mascot units (square ~ half a leg)
        let cellW = 235 * k
        let sq = 12 * k
        for (delay, mirrored) in [(stompFrame, false), (6 * stompFrame, true)] {
            guard t >= delay else { continue }
            let n = floor((t - delay) / cycle)
            let start = delay + n * cycle
            guard start < celebrateDuration else { continue }
            let frame = Int((t - start) / stompFrame)
            guard frame < 8 else { continue }
            let cellX = mirrored ? G.body.midX + 15 - cellW : G.body.midX - 15
            let cellY: CGFloat = -40 + burstY[frame] * 0.6
            for (x, y, col) in burstFrames[frame] {
                let lx = mirrored ? cellW - x * k - sq : x * k      // scale(-1, 1) for burst 2
                c.setFillColor(confettiColors[col])
                c.fill(CGRect(x: cellX + lx, y: cellY + y * k, width: sq, height: sq))
            }
        }
    }

    /// Pixel "?" in the mascot's orange, synced to the shrug: it pops up and tips over as the
    /// hands go up, wobbles while the shrug is held, and lands with a little bounce.
    private static let questionGlyph = [
        ".###.",
        "#...#",
        "....#",
        "..##.",
        "..#..",
        ".....",
        "..#..",
    ]
    private static func drawBubble(_ c: CGContext, _ t: Double) {
        let u = fmod(t, 1.6)
        var hop = 0.0, tilt = 0.0
        if u < 0.16 { hop = sin(u / 0.16 * .pi / 2) }                                  // pop up
        else if u < 0.55 { hop = 1; tilt = 12 * sin((u - 0.16) / 0.39 * 2 * .pi) }    // wobble
        else if u < 0.7 { hop = 1 - power3In(seg(u, 0.55, 0.7)) * 1.25 }               // drop
        else if u < 0.86 { hop = lerp(-0.25, 0, power2Out(seg(u, 0.7, 0.86))) }       // bounce
        let px: CGFloat = 4
        let w = px * 5, h = px * 7
        let origin = CGPoint(x: 114, y: -12 - CGFloat(hop) * 5)
        c.saveGState()
        c.translateBy(x: origin.x + w / 2, y: origin.y + h)          // tip from the bottom dot
        c.rotate(by: rad(CGFloat(tilt)))
        c.translateBy(x: -w / 2, y: -h)
        c.setFillColor(C.clay)
        var rects: [CGRect] = []
        for (r, row) in questionGlyph.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                rects.append(CGRect(x: CGFloat(col) * px, y: CGFloat(r) * px, width: px, height: px))
            }
        }
        c.beginPath(); c.addRects(rects); c.fillPath()
        c.restoreGState()
    }

    // MARK: Text

    static var workingTitleWidth: CGFloat = 82

    /// The status text only changes a few times a second, so it is typeset once into an image and reused.
    private static var textCache: (key: String, image: NSImage)?

    private static func drawText(_ sc: Scene, x: CGFloat, maxX: CGFloat, bounds: CGRect) {
        let key = "\(sc.title)|\(sc.subtitle)|\(sc.mood == .working)|\(maxX - x)|\(bounds.height)"
        if textCache?.key != key {
            let w = max(1, maxX - x), h = bounds.height
            let img = NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
                drawTextNow(sc, x: 0, maxX: w, bounds: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            textCache = (key, img)
        }
        textCache?.image.draw(in: NSRect(x: x, y: bounds.minY, width: max(1, maxX - x), height: bounds.height),
                              from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func drawTextNow(_ sc: Scene, x: CGFloat, maxX: CGFloat, bounds: CGRect) {
        let title = NSAttributedString(string: sc.title, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let sub = NSAttributedString(string: sc.subtitle, attributes: [
            .paragraphStyle: para,
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(white: 1, alpha: 0.6),
        ])
        let th = title.size().height
        let y = bounds.midY - th / 2
        title.draw(at: NSPoint(x: x, y: y))
        // While working, the subtitle sits after a fixed column (wide enough for the longest
        // spinner verb plus "..."), so it doesn't jump as the words and dots change.
        let titleCol = sc.mood == .working ? workingTitleWidth : title.size().width
        let subX = x + titleCol + 10
        sub.draw(with: NSRect(x: subX, y: y + (th - sub.size().height) / 2 + 0.5, width: max(0, maxX - subX), height: sub.size().height),
                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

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

struct Look: Equatable { var color: BodyColor = .clay; var outfit: Outfit = .auto }
enum Reaction { case none, fail, success }
enum Gesture { case none, hop, bigJump, dizzy, run }
enum IdleVariant: Int, CaseIterable { case wave, stretch, yawn, juggle, bug }
enum DoneStyle { case quick, normal, marathon }

func doneStyle(_ sc: Scene) -> DoneStyle {
    sc.taskLength < 30 ? .quick : sc.taskLength >= 600 ? .marathon : .normal
}

private enum Accessory { case none, sprout, beret, crown, wizard, party, glasses, scarf, headphones, nightcap }

private enum AC {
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

private func shade(_ v: UInt32, _ k: Double) -> CGColor {
    let f = CGFloat(k)
    return CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255 * f, green: CGFloat((v >> 8) & 0xFF) / 255 * f,
                   blue: CGFloat(v & 0xFF) / 255 * f, alpha: 1)
}

private func backOut(_ x: Double) -> Double { 1 + 2.70158 * pow(x - 1, 3) + 1.70158 * pow(x - 1, 2) }

/// Blends two poses; on/off parts (eye style, hidden arms) switch halfway.
private func blendPose(_ a: Pose, _ b: Pose, _ k: Double) -> Pose {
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
private func phased(_ t: Double, at boundary: Double, _ a: (Double) -> Pose, _ b: (Double) -> Pose, dur: Double = 0.3) -> Pose {
    if t < boundary { return a(t) }
    if t < boundary + dur { return blendPose(a(boundary), b(t), power2InOut((t - boundary) / dur)) }
    return b(t)
}

// MARK: Working poses (one per kind of tool)

private let readPeriod = 2.4
private let readTurnAt = 1.9

/// Read (and skills, and planning): holds something open in front, eyes run along the lines.
private func readPose(_ t: Double) -> Pose {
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

private func searchPose(_ t: Double) -> Pose {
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
private let lineYs: [CGFloat] = [30, 40, 50, 60]
private let lineStartX: CGFloat = 130, lineLength: CGFloat = 22
private let lineTime = 0.8, linePause = 0.6
private let editPeriod = Double(lineYs.count) * lineTime + linePause
private let pencilFromPivot: CGFloat = 41

private func penState(_ t: Double) -> (tip: CGPoint, line: Int, prog: Double) {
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

private func editPose(_ t: Double) -> Pose {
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

private let keyBeat = 0.11

private func bashPose(_ t: Double) -> Pose {
    var p = Pose()
    blink(&p, t)
    p.lArmHidden = true; p.rArmHidden = true
    p.eyeDX = 4; p.eyeDY = 1
    p.bodyDY = CGFloat(0.6 * abs(sin(t * 2 * .pi * 4)))
    return p
}

private func webPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.rArm.rot = CGFloat(-55 + 4 * sin(t * 2 * .pi / 1.2))
    p.rArmReach = 11
    p.eyeDX = 3; p.eyeDY = -3
    return p
}

private func agentPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.eyeDX = 4
    p.rArm.rot = CGFloat(-40 + 20 * sin(t * 2 * .pi / 0.8))
    p.rArmReach = 11
    return p
}

/// MCP connector: pushes a plug into a socket; data pulses along the cable while connected.
private func mcpPush(_ t: Double) -> Double {
    let u = fmod(t, 1.6)
    return power2Out(seg(u, 0.25, 0.45)) * (1 - power2InOut(seg(u, 1.1, 1.4)))
}

private func mcpPose(_ t: Double) -> Pose {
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
private let cursorTargets: [CGPoint] = [CGPoint(x: 140, y: 8), CGPoint(x: 186, y: 32), CGPoint(x: 156, y: 52), CGPoint(x: 194, y: -2)]
private let cursorHop = 1.1

private func cursorState(_ t: Double) -> (pos: CGPoint, target: Int, clicking: Bool) {
    let k = Int(t / cursorHop), u = fmod(t, cursorHop)
    let a = cursorTargets[k % cursorTargets.count], b = cursorTargets[(k + 1) % cursorTargets.count]
    let m = CGFloat(power2InOut(min(1, u / 0.7)))
    return (CGPoint(x: a.x + (b.x - a.x) * m, y: a.y + (b.y - a.y) * m), (k + 1) % cursorTargets.count, u > 0.75 && u < 0.95)
}

private func computerPose(_ t: Double) -> Pose {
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
private let mailPeriod = 1.8

private func mailPose(_ t: Double) -> Pose {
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
private func chartPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.rArmReach = 11
    p.rArm.rot = CGFloat(-12 + 6 * sin(t * 2 * .pi / 1.2))
    p.eyeDX = 4; p.eyeDY = -1
    return p
}

// MARK: Meditation and sleep

private func meditateK(_ t: Double) -> Double { power2Out(seg(t, 0, 0.6)) }

private func meditatePose(_ t: Double) -> Pose {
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

private func sleepPose(_ t: Double) -> Pose {
    var p = meditatePose(t)
    p.eyes = .sleepy
    p.gy = 0
    p.bodyRot += CGFloat(3 * meditateK(t))
    p.bodySY = 1 + 0.03 * CGFloat(sin(t * 2 * .pi / 5))
    return p
}

// MARK: Waiting: shrug, then wave for help, then hold up a sign

private func waveForHelpPose(_ t: Double) -> Pose {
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

private func signPose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyeDY = -2
    p.rArmHidden = true
    let hop = sin(.pi * seg(fmod(t, 0.55), 0, 0.3))
    p.gy = CGFloat(-7 * hop)
    p.lArm.dx = -11; p.lArm.dy = CGFloat(-10 * hop)
    return p
}

private func waitPose(_ t: Double) -> Pose {
    phased(t, at: 60, { phased($0, at: 20, waitingPose, waveForHelpPose) }, signPose)
}

// MARK: Done

private func thumbsPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    p.eyes = .wink
    let k = backOut(seg(t, 0, 0.35))
    p.rArm.rot = CGFloat(-70 * k)
    p.rArmReach = 11
    p.gy = CGFloat(-6 * sin(.pi * seg(t, 0, 0.35)))
    return p
}

private func contentPose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyes = .happy
    breathe(&p, t)
    return p
}

private func quickDonePose(_ t: Double) -> Pose { phased(t, at: 2.4, thumbsPose, contentPose) }

// MARK: Reactions to tool results

private let reactionDur = 1.8

private func reactionPose(_ r: Reaction, _ a: Double) -> Pose {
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
    case .none:
        break
    }
    return p
}

// MARK: Idle tricks (every other idle loop, at home)

private func wavePose(_ u: Double) -> Pose {
    var p = Pose()
    breathe(&p, u)
    blink(&p, u)
    let k = power2InOut(seg(u, 0.3, 0.6) * (1 - seg(u, 3.2, 3.6)))
    p.rArmReach = CGFloat(11 * k)
    p.rArm.rot = CGFloat(-70 * k + 15 * sin(u * 2 * .pi / 0.45) * k)
    if k > 0.5 { p.eyes = .happy }
    return p
}

private func stretchPose(_ u: Double) -> Pose {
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

private func yawnPose(_ u: Double) -> Pose {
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

private let juggleTime = 7.0

private func jugglePose(_ u: Double) -> Pose {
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

private func ballPos(_ i: Int, _ u: Double) -> CGPoint {
    let ph = fmod(u / 1.8 + Double(i) / 3, 1)
    if ph < 0.65 {
        let s = ph / 0.65
        return CGPoint(x: CGFloat(lerp(0, 107, s)), y: CGFloat(30 - 48 * sin(.pi * s)))
    }
    let s = (ph - 0.65) / 0.35
    return CGPoint(x: CGFloat(lerp(107, 0, s)), y: CGFloat(32 + 2 * sin(.pi * s)))
}

private func bugX(_ u: Double) -> CGFloat {
    if u < 2.6 { return CGFloat(lerp(215, 122, u / 2.6)) }
    if u < 3.2 { return 122 }
    return CGFloat(122 + (u - 3.2) * 90)
}

private func bugPose(_ u: Double) -> Pose {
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

private func variantPose(_ v: IdleVariant, _ u: Double) -> Pose {
    switch v {
    case .wave: return wavePose(u)
    case .stretch: return stretchPose(u)
    case .yawn: return yawnPose(u)
    case .juggle: return jugglePose(u)
    case .bug: return bugPose(u)
    }
}

/// Idle: walk loops alternate with a trick at home, cycling through all of them.
private func idleBase(_ sc: Scene) -> (Pose, IdleVariant?, Double) {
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
private func sipProgress(_ sc: Scene) -> Double? {
    guard sc.mood == .working, sc.workFor > 900, sc.reaction == .none || sc.reactionAge > reactionDur + 0.3 else { return nil }
    let u = fmod(sc.workFor, 20)
    guard u > 2, u < 5 else { return nil }
    return (u - 2) / 3
}

extension Renderer {
    static var crisp = true                 // pixel-sharp edges (menu: Crisp pixels)
    private static var accessory: Accessory = .none
    private static var capeOn = false
    private static var stageT = 0.0
    private static var stagePersonality: Personality = .unknown
    private static var lastMain = Pose()    // the main mascot's pose this frame, for effects drawn around it

    fileprivate static func prepare(_ sc: Scene) {
        C.clay = rgb(sc.look.color.hex)
        C.clayDark = shade(sc.look.color.hex, 0.8)
        accessory = resolveAccessory(sc)
        capeOn = sc.personality == .opus && sc.look.outfit == .auto
        stageT = sc.t
        stagePersonality = sc.personality
        lastMain = Pose()
    }

    private static func resolveAccessory(_ sc: Scene) -> Accessory {
        if sc.night && sc.mood == .idle && sc.activity == .meditate { return .nightcap }
        switch sc.look.outfit {
        case .auto:
            switch sc.personality {
            case .haiku: return .sprout
            case .sonnet: return .beret
            case .opus: return .crown
            case .fable: return .wizard
            case .unknown: return .none
            }
        case .none: return .none
        case .party: return .party
        case .glasses: return .glasses
        case .scarf: return .scarf
        case .headphones: return .headphones
        }
    }

    /// The main mascot's pose for a scene (used by the model to ease between scenes).
    static func pose(for sc: Scene) -> Pose { finish(basePose(sc), sc, store: false) }

    private static func basePose(_ sc: Scene) -> Pose {
        switch sc.mood {
        case .idle:
            if sc.activity == .meditate { return sc.night ? sleepPose(sc.at) : meditatePose(sc.at) }
            return idleBase(sc).0
        case .waiting:
            return waitPose(sc.t)
        case .working:
            if sc.reaction != .none && sc.reactionAge < reactionDur { return reactionPose(sc.reaction, sc.reactionAge) }
            return activityPose(sc)
        case .done:
            switch doneStyle(sc) {
            case .quick: return quickDonePose(sc.t)
            default: return sc.t < celebrateDuration ? contentPose(sc.t) : flagPose(sc.t - celebrateDuration)
            }
        }
    }

    private static func activityPose(_ sc: Scene) -> Pose {
        let t = sc.at
        switch sc.activity {
        case .think: return meditatePose(t)
        case .read, .skill, .plan: return readPose(t)
        case .search: return searchPose(t)
        case .edit, .paint: return editPose(t)
        case .bash: return bashPose(t)
        case .web: return webPose(t)
        case .agent: return agentPose(t)
        case .mcp: return mcpPose(t)
        case .computer: return computerPose(t)
        case .mail: return mailPose(t)
        case .chart: return chartPose(t)
        default: return workingPose(t)
        }
    }

    /// Layers shared by every scene on top of the base pose: personality quirks, the context
    /// backpack, coffee sips, touch gestures and the ease from the previous scene.
    private static func finish(_ base: Pose, _ sc: Scene, store: Bool = true) -> Pose {
        var p = base
        if p.eyes == .normal {
            switch sc.personality {
            case .haiku:                                      // quick double blinks
                let u = fmod(sc.t, 2.3)
                if u > 2.1 && (u < 2.15 || u > 2.2) { p.blink = 0.15 }
            case .opus:                                       // calm, half-lidded
                if p.blink > 0.5 { p.blink = 0.78 }
            default: break
            }
        }
        if sc.context > 0.15 { p.pack = CGFloat(min(1, (sc.context - 0.15) / 0.75)) }
        if sc.context > 0.85 && sc.mood != .done {            // heavy pack: a little stagger
            let w = sin(sc.t * 2.4)
            p.bodyRot += CGFloat(2.5 * w); p.bodyDX += CGFloat(1.5 * w)
        }
        if let s = sipProgress(sc), !p.lArmHidden {
            let up = CGFloat(power2InOut(min(1, s * 4)) * (1 - power2InOut(seg(s, 0.75, 1))))
            p.lArm.dx = -11 * up; p.lArm.dy = -6 * up
            if s > 0.3 && s < 0.7 { p.eyes = .closed }
        }
        applyGesture(&p, sc)
        if let from = sc.blendFrom, sc.blendK < 1 { p = blendPose(from, p, power2InOut(max(0, sc.blendK))) }
        if store { lastMain = p }
        return p
    }

    private static func applyGesture(_ p: inout Pose, _ sc: Scene) {
        let a = sc.gestureAge
        switch sc.gesture {
        case .hop where a < 0.35:
            p.gy -= CGFloat(9 * sin(a / 0.35 * .pi))
        case .bigJump where a < 0.8:
            let k = a / 0.8
            p.gy -= CGFloat(26 * sin(k * .pi))
            p.spin += CGFloat(360 * power2InOut(k))
            p.eyes = .happy
        case .dizzy where a < 2.6:
            p.eyes = .dizzy
            let w = sin(a * 7) * (1 - a / 2.6)
            p.bodyRot += CGFloat(5 * w); p.bodyDX += CGFloat(2 * w)
        case .run where a < 1.8:
            let k = a / 1.8
            let out = k < 0.5 ? power2InOut(k * 2) : power2InOut((1 - k) * 2)
            p.gx += sc.gestureDir * CGFloat(55 * out)
            p.eyeDX = (k < 0.5 ? 4 : -4) * sc.gestureDir
            p.legHipPivot = true
            let low = 6.0, ph = a / 0.2 * 2 * .pi
            p.bodyDY = CGFloat(low)
            for i in 0..<4 {
                let s = sin(ph + (i % 2 == 0 ? 0 : .pi))
                p.legLift[i] = CGFloat(low) + (s > 0.15 ? 6 : 0)
            }
        default:
            break
        }
    }

    // MARK: Stage

    fileprivate static func drawLivingStage(_ c: CGContext, _ sc: Scene, compact: Bool) {
        switch sc.mood {
        case .idle: drawIdle(c, sc, compact: compact)
        case .waiting: drawWaiting(c, sc)
        case .working: drawWorking(c, sc, compact: compact)
        case .done: drawDone(c, sc, compact: compact)
        }
        drawAfterFX(c, sc)
    }

    private static func drawIdle(_ c: CGContext, _ sc: Scene, compact: Bool) {
        if sc.night { drawNightSky(c, sc.t, compact: compact) }
        if sc.activity == .meditate {
            if sc.night { drawSleeping(c, sc) } else { drawMeditation(c, sc, t: sc.at) }
            return
        }
        var (base, variant, u) = idleBase(sc)
        if compact && variant == nil { base.gx = 0 }
        let p = finish(base, sc)
        drawMascot(c, p)
        if variant == .juggle && u < juggleTime { drawJuggle(c, u, p) }
        if variant == .bug { drawBug(c, u) }
    }

    private static func drawWaiting(_ c: CGContext, _ sc: Scene) {
        let t = sc.t
        let p = finish(waitPose(t), sc)
        if t < 60 {
            drawMascot(c, p)
            drawBubble(c, t)
        } else {
            drawMascot(c, p, bodyProp: { c in drawSign(c, t) })
        }
    }

    private static func drawDone(_ c: CGContext, _ sc: Scene, compact: Bool) {
        let t = sc.t
        let style = doneStyle(sc)
        if style == .quick {
            let p = finish(quickDonePose(t), sc)
            drawMascot(c, p, prop: t < 2.5 ? { c in drawThumb(c) } : nil)
            if t < 2.4 { drawTwinkle(c, CGPoint(x: p.gx + 128, y: p.gy + 2), CGFloat(3 * sin(.pi * seg(t, 0.2, 1.4))), C.gold) }
            return
        }
        if style == .marathon { drawFireworks(c, t, top: viewTop(sc)) }
        drawConfetti(c, t)
        if t < celebrateDuration {
            drawStompSprite(c, Int(t / stompFrame) % 8)
        } else {
            let tf = t - celebrateDuration
            drawMascot(c, finish(flagPose(tf), sc), bodyProp: { c in drawFlag(c, tf) })
        }
    }

    private static func drawWorking(_ c: CGContext, _ sc: Scene, compact: Bool) {
        let a = sc.reactionAge
        if sc.reaction != .none && a < reactionDur {
            drawReaction(c, sc)
            return
        }
        var base = activityPose(sc)
        if sc.reaction != .none && a < reactionDur + 0.3 {
            base = blendPose(reactionPose(sc.reaction, reactionDur), base, power2InOut((a - reactionDur) / 0.3))
        }
        if sc.longRun && sc.activity == .bash {               // impatient foot tapping
            base.legLift[3] = CGFloat(4 * abs(sin(sc.t * 2 * .pi * 2.5)))
            base.eyeDX = 0; base.eyeDY = -1
        }
        drawActivity(c, sc, finish(base, sc), compact: compact)
        if sc.longRun && sc.activity == .bash { drawHourglass(c, sc.t) }
    }

    /// Props slide up and fade in when an activity starts.
    private static func entering(_ c: CGContext, _ k: Double, dy: CGFloat = 12, _ draw: () -> Void) {
        guard k > 0.01 else { return }
        c.saveGState()
        c.setAlpha(CGFloat(k))
        c.translateBy(x: 0, y: (1 - CGFloat(k)) * dy)
        draw()
        c.restoreGState()
    }

    private static func drawActivity(_ c: CGContext, _ sc: Scene, _ p: Pose, compact: Bool) {
        let t = sc.at
        let k = power2Out(seg(t, 0, 0.35))
        switch sc.activity {
        case .think:
            drawZen(c, t, k: meditateK(t))
            drawMascot(c, p, bodyProp: { c in drawLap(c, k: meditateK(t), pose: p) })
        case .read:
            drawMascot(c, p, bodyProp: { c in entering(c, k, dy: 0) { drawBook(c, t, cover: AC.cover, ink: AC.line) } })
        case .skill:
            drawMascot(c, p, bodyProp: { c in entering(c, k, dy: 0) { drawBook(c, t, cover: AC.purple, ink: AC.purple); drawMagic(c, t) } })
        case .plan:
            drawMascot(c, p, bodyProp: { c in entering(c, k, dy: 0) { drawClipboard(c, t) } })
        case .search:
            drawMascot(c, p, prop: { c in entering(c, k, dy: 0) { drawMagnifier(c) } })
        case .edit, .paint:
            let paint = sc.activity == .paint
            if !compact { entering(c, k) { drawSheet(c, t, paint: paint) } }
            drawMascot(c, p, prop: { c in entering(c, k, dy: 0) { paint ? drawBrush(c, t, reach: p.rArmReach) : drawPencil(c, reach: p.rArmReach) } })
        case .bash:
            if !compact { entering(c, k) { drawTerminal(c, t) } }
            drawMascot(c, p, bodyProp: { c in entering(c, k, dy: 0) { drawKeyboard(c, t) } })
        case .web:
            drawMascot(c, p, bodyProp: { c in entering(c, k, dy: 0) { drawGlobe(c, t, armRot: p.rArm.rot) } })
        case .agent:
            drawMascot(c, p)
            if !compact { drawBuddy(c, t) }
        case .mcp:
            if !compact { entering(c, k) { drawSocket(c, t) } }
            drawMascot(c, p, prop: { c in entering(c, k, dy: 0) { drawPlug(c, reach: p.rArmReach) } })
        case .computer:
            if !compact { entering(c, k) { drawScreenButtons(c, t) } }
            drawMascot(c, p, prop: { c in entering(c, k, dy: 0) { drawMouse(c, reach: p.rArmReach) } })
            if !compact { entering(c, k) { drawCursor(c, t) } }
        case .mail:
            let u = fmod(t, mailPeriod)
            drawMascot(c, p, prop: u < 0.7 ? { c in entering(c, k, dy: 0) { drawEnvelope(c, at: CGPoint(x: G.rArm.maxX + 9, y: 22), flap: 0) } } : nil)
            if !compact && u >= 0.7 { drawFlyingMail(c, u) }
        case .chart:
            if !compact { entering(c, k) { drawChart(c, t) } }
            drawMascot(c, p, prop: { c in entering(c, k, dy: 0) { drawPointer(c) } })
        default:
            if !compact { drawWall(c, t) }
            drawMascot(c, p, prop: drawHammer)
            drawSparks(c, t)
        }
    }

    private static func drawReaction(_ c: CGContext, _ sc: Scene) {
        let a = sc.reactionAge
        var base = reactionPose(sc.reaction, a)
        if a < 0.25 { base = blendPose(activityPose(sc), base, power2InOut(a / 0.25)) }
        let p = finish(base, sc)
        switch sc.reaction {
        case .fail:
            drawMascot(c, p, bodyProp: { c in
                let k = CGFloat(power2Out(seg(a, 0, 0.25)))     // palm over the left eye
                c.setFillColor(C.clayDark)
                c.fill(CGRect(x: 12, y: 30 - 22 * k, width: 24, height: 22 * k))
            })
            drawStormCloud(c, a, p)
        case .success:
            drawMascot(c, p)
            drawCheck(c, a, p)
        case .none:
            drawMascot(c, p)
        }
    }

    private static func drawAfterFX(_ c: CGContext, _ sc: Scene) {
        let m = lastMain
        // Coffee mug in the left hand on long jobs.
        if let s = sipProgress(sc), !m.lArmHidden {
            let hand = G.lArm.offsetBy(dx: m.lArm.dx + m.gx + m.bodyDX, dy: m.lArm.dy + m.gy + m.bodyDY)
            let tilt = CGFloat(sin(.pi * s)) * 4
            c.setFillColor(C.paper)
            c.fill(CGRect(x: hand.minX + 4 + tilt, y: hand.minY - 10, width: 11, height: 12))
            c.setFillColor(C.steel)
            c.fill(CGRect(x: hand.minX + tilt, y: hand.minY - 7, width: 4, height: 6))
            c.setFillColor(C.wood)
            c.fill(CGRect(x: hand.minX + 5 + tilt, y: hand.minY - 9, width: 9, height: 2.5))
            c.setFillColor(AC.line)
            for i in 0..<3 {
                let ph = fmod(sc.workFor * 1.2 + Double(i) / 3, 1)
                c.fill(CGRect(x: hand.minX + 6 + CGFloat(i) * 3 + tilt + CGFloat(sin(ph * 6)) * 1.5,
                              y: hand.minY - 13 - CGFloat(ph) * 10, width: 2, height: 2))
            }
        }
        // Sweat drops: long jobs, or a nearly full context window.
        if (sc.mood == .working && sc.workFor > 300) || sc.context > 0.85 {
            let age = fmod(sc.mood == .working ? sc.workFor : sc.t, 2.4)
            if age < 0.9 {
                let x = m.gx + m.bodyDX + 94, y = m.gy + m.bodyDY + 2 + CGFloat(age) * 20
                c.setFillColor(AC.blue)
                c.fill(CGRect(x: x, y: y + 2, width: 4, height: 4))
                c.fill(CGRect(x: x + 1, y: y, width: 2, height: 2))
            }
        }
        if sc.gesture == .dizzy && sc.gestureAge < 2.6 {      // stars circling the head
            for i in 0..<3 {
                let ang = sc.gestureAge * 5 + Double(i) * 2 * .pi / 3
                drawTwinkle(c, CGPoint(x: m.gx + 53.5 + CGFloat(30 * cos(ang)), y: m.gy - 10 + CGFloat(6 * sin(ang))), 2.5, C.gold)
            }
        }
        if sc.personality == .fable {                         // a storyteller's sparkles
            let spots: [(CGFloat, CGFloat)] = [(-8, 6), (114, -6), (30, -16), (100, 50)]
            let cols = [C.gold, AC.purple, AC.blue, AC.pink]
            for (i, s) in spots.enumerated() {
                let v = sin(sc.t * 3 + Double(i) * 1.7)
                if v > 0.3 { drawTwinkle(c, CGPoint(x: m.gx + s.0, y: m.gy + s.1), CGFloat(1 + 2 * v), cols[i]) }
            }
        }
    }

    // MARK: Body extras (drawn inside drawMascot, in body space)

    fileprivate static func drawBehind(_ c: CGContext, _ p: Pose) {
        if capeOn {
            c.setFillColor(AC.cape)
            c.fill(CGRect(x: 4, y: 4, width: 99, height: 56))
            for col in 0..<9 {
                let h = 6 + 4 * CGFloat(sin(stageT * 3 + Double(col) * 0.8))
                c.fill(CGRect(x: 4 + CGFloat(col) * 11, y: 60, width: 11, height: h))
            }
        }
        if p.pack > 0.01 {
            let w = 10 + 14 * p.pack, h = 22 + 22 * p.pack
            let x = G.body.minX - w + 4, y = 50 - h
            c.setFillColor(C.wood)
            c.fill(CGRect(x: x, y: y, width: w, height: h))
            c.setFillColor(shade(0x8A5A3B, 0.72))
            c.fill(CGRect(x: x, y: y, width: w, height: 6))
            c.setFillColor(C.gold)
            c.fill(CGRect(x: x + w / 2 - 2, y: y + 6, width: 4, height: 4))
        }
    }

    fileprivate static func drawFace(_ c: CGContext, _ p: Pose) {
        if p.mouth > 0.05 {
            c.setFillColor(C.eye)
            let h = 10 * p.mouth
            c.fill(CGRect(x: 48, y: 34 - h / 2, width: 11, height: h))
        }
        if p.pack > 0.01 {                                    // backpack straps
            c.setFillColor(C.wood)
            c.fill(CGRect(x: 13, y: 0, width: 4, height: 38))
            c.fill(CGRect(x: 90, y: 0, width: 4, height: 38))
        }
        drawAccessory(c)
    }

    private static func drawAccessory(_ c: CGContext) {
        func box(_ col: CGColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            c.setFillColor(col); c.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        switch accessory {
        case .none:
            break
        case .sprout:                                         // Haiku: a little leaf sprout
            let sway = CGFloat(sin(stageT * 3)) * 1.5
            box(AC.leaf, 52, -9, 3, 9)
            box(AC.leaf, 43 + sway, -13, 9, 5)
            box(AC.leaf, 55 + sway, -16, 9, 5)
        case .beret:                                          // Sonnet: a poet's beret
            box(AC.navy, 20, -6, 58, 7)
            box(AC.navy, 28, -10, 44, 4)
            box(AC.navy, 50, -13, 6, 3)
        case .crown:                                          // Opus: a crown (and a cape)
            box(C.gold, 30, -8, 47, 8)
            box(C.gold, 30, -15, 7, 7); box(C.gold, 50, -15, 7, 7); box(C.gold, 70, -15, 7, 7)
            box(AC.red, 51, -6, 5, 4)
        case .wizard:                                         // Fable: a storyteller's wizard hat
            box(AC.wizard, 18, -4, 71, 5)
            box(AC.wizard, 30, -10, 47, 6)
            box(AC.wizard, 38, -16, 31, 6)
            box(AC.wizard, 46, -21, 15, 5)
            box(C.gold, 51, -12, 5, 5)
        case .party:
            box(AC.pink, 38, -6, 31, 6)
            box(C.gold, 43, -12, 21, 6)
            box(AC.blue, 48, -18, 11, 6)
            box(C.paper, 50, -21, 7, 3)
        case .glasses:
            for ex in G.eyeX {
                box(C.flagDark, ex - 3, 9, 17, 2); box(C.flagDark, ex - 3, 24, 17, 2)
                box(C.flagDark, ex - 3, 9, 2, 17); box(C.flagDark, ex + 12, 9, 2, 17)
            }
            box(C.flagDark, 34, 15, 39, 2)
        case .scarf:
            box(AC.red, 9, 30, 89, 7)
            box(AC.red, 70, 37, 8, 15)
            box(C.paper, 70, 44, 8, 2)
        case .headphones:
            box(C.steel, 14, -6, 79, 4)
            box(C.steel, 8, -6, 6, 16); box(C.steel, 93, -6, 6, 16)
            box(AC.cups, 3, 10, 11, 16); box(AC.cups, 93, 10, 11, 16)
        case .nightcap:
            box(AC.cap, 22, -6, 63, 6)
            box(AC.cap, 40, -12, 45, 6)
            box(AC.cap, 62, -17, 30, 5)
            box(C.paper, 92, -19, 7, 6)
        }
    }

    // MARK: Props

    private static func drawBook(_ c: CGContext, _ t: Double, cover: CGColor, ink: CGColor) {
        let u = fmod(t, readPeriod)
        c.setFillColor(cover)
        c.fill(CGRect(x: 15, y: 31, width: 77, height: 28))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 18, y: 33, width: 34, height: 23))
        c.fill(CGRect(x: 55, y: 33, width: 34, height: 23))
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 52, y: 31, width: 3, height: 28))
        c.setFillColor(ink)
        let widths: [CGFloat] = [26, 22, 28, 18]
        for (i, y) in ([37, 42, 47, 52] as [CGFloat]).enumerated() {
            c.fill(CGRect(x: 21, y: y, width: widths[i], height: 2))
            c.fill(CGRect(x: 58, y: y, width: widths[(i + 2) % 4], height: 2))
        }
        if u >= readTurnAt {
            let k = power2InOut(seg(u, readTurnAt, readPeriod))
            let w = 34 * CGFloat(abs(1 - 2 * k))
            let x: CGFloat = k < 0.5 ? 55 : 52 - w
            c.setFillColor(AC.turn)
            c.fill(CGRect(x: x, y: 32 - 3 * CGFloat(sin(k * .pi)), width: w, height: 25))
        }
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 12, y: 41, width: 8, height: 8))
        c.fill(CGRect(x: 87, y: 41, width: 8, height: 8))
    }

    /// Skill: glowing motes rising out of the spellbook.
    private static func drawMagic(_ c: CGContext, _ t: Double) {
        let cols = [C.gold, AC.purple, AC.blue, C.paper, AC.pink]
        for i in 0..<5 {
            let ph = fmod(t / 1.4 + Double(i) / 5, 1)
            let x = 26 + CGFloat(i) * 13 + CGFloat(sin(t * 2 + Double(i))) * 3
            let y = 30 - CGFloat(ph) * 46
            let sz = CGFloat(3 * (1 - ph)) + 1
            c.setFillColor(cols[i])
            c.fill(CGRect(x: x, y: y, width: sz, height: sz))
        }
    }

    private static func drawClipboard(_ c: CGContext, _ t: Double) {
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 22, y: 26, width: 63, height: 34))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 25, y: 30, width: 57, height: 28))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: 45, y: 23, width: 17, height: 6))
        let u = fmod(t, 3.6)
        let widths: [CGFloat] = [30, 24, 34]
        for i in 0..<3 {
            let y = 33 + CGFloat(i) * 8
            c.setFillColor(C.flagDark)
            c.fill(CGRect(x: 29, y: y, width: 6, height: 1.5)); c.fill(CGRect(x: 29, y: y + 4.5, width: 6, height: 1.5))
            c.fill(CGRect(x: 29, y: y, width: 1.5, height: 6)); c.fill(CGRect(x: 33.5, y: y, width: 1.5, height: 6))
            c.setFillColor(AC.line)
            c.fill(CGRect(x: 39, y: y + 2, width: widths[i], height: 2))
            if u > 0.8 + Double(i) * 0.9 {
                c.setFillColor(rgb(0x3E9E4A))
                c.fill(CGRect(x: 29.5, y: y + 2, width: 2, height: 2)); c.fill(CGRect(x: 31, y: y + 3.5, width: 2, height: 2))
                c.fill(CGRect(x: 33, y: y + 1, width: 2, height: 2)); c.fill(CGRect(x: 34.5, y: y - 1, width: 2, height: 2))
            }
        }
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 18, y: 41, width: 8, height: 8))
        c.fill(CGRect(x: 81, y: 41, width: 8, height: 8))
    }

    private static func drawMagnifier(_ c: CGContext) {
        let hx = G.rArm.maxX + 11
        let cx = hx + 16, cy: CGFloat = 33
        c.setFillColor(C.wood)
        c.fill(CGRect(x: hx - 4, y: cy - 4, width: 10, height: 8))
        c.setFillColor(AC.glass)
        c.fill(CGRect(x: cx - 8, y: cy - 8, width: 16, height: 16))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: cx - 8, y: cy - 12, width: 16, height: 4))
        c.fill(CGRect(x: cx - 8, y: cy + 8, width: 16, height: 4))
        c.fill(CGRect(x: cx - 12, y: cy - 8, width: 4, height: 16))
        c.fill(CGRect(x: cx + 8, y: cy - 8, width: 4, height: 16))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: cx - 6, y: cy - 6, width: 3, height: 3))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    private static let paintColors: [CGColor] = [AC.red, AC.blue, C.gold, AC.green]

    /// Edit: a sheet of paper. Paint: a canvas on an easel with thick coloured strokes.
    private static func drawSheet(_ c: CGContext, _ t: Double, paint: Bool) {
        let st = penState(t)
        let sheet = CGRect(x: lineStartX - 4, y: 22, width: lineLength + 8, height: 46)
        if paint {
            c.setFillColor(C.wood)
            c.fill(CGRect(x: sheet.minX + 2, y: sheet.maxY, width: 3, height: G.ground - sheet.maxY))
            c.fill(CGRect(x: sheet.maxX - 5, y: sheet.maxY, width: 3, height: G.ground - sheet.maxY))
            c.fill(sheet.insetBy(dx: -2, dy: -2))
        }
        c.setFillColor(C.paper)
        c.fill(sheet)
        for (i, y) in lineYs.enumerated() where i <= st.line {
            let len = i < st.line ? lineLength : lineLength * CGFloat(st.prog)
            if paint {
                c.setFillColor(paintColors[i % paintColors.count])
                c.fill(CGRect(x: lineStartX, y: y - 3, width: len, height: 6))
                continue
            }
            c.setFillColor(C.flagDark)
            var x: CGFloat = 0
            while x < len {
                let wave = CGFloat(Int(x) * 7 % 3) - 1
                c.fill(CGRect(x: lineStartX + x, y: y - 1 + wave * 0.7, width: 2, height: 2))
                x += 2
            }
        }
    }

    private static func drawPencil(_ c: CGContext, reach: CGFloat) {
        let hx = G.rArm.maxX + reach
        c.setFillColor(C.gold)
        c.fill(CGRect(x: hx - 4, y: 30, width: 24, height: 6))
        c.setFillColor(C.brickNew)
        c.fill(CGRect(x: hx + 20, y: 30, width: 6, height: 6))
        c.setFillColor(C.flagDark)
        c.fill(CGRect(x: hx + 26, y: 31.5, width: 4, height: 3))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach, height: G.rArm.height))
    }

    private static func drawBrush(_ c: CGContext, _ t: Double, reach: CGFloat) {
        let hx = G.rArm.maxX + reach
        let line = penState(t).line
        c.setFillColor(C.wood)
        c.fill(CGRect(x: hx - 4, y: 31, width: 22, height: 4))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: hx + 18, y: 30, width: 4, height: 6))
        c.setFillColor(paintColors[min(line, lineYs.count - 1) % paintColors.count])
        c.fill(CGRect(x: hx + 22, y: 29.5, width: 8, height: 7))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach, height: G.rArm.height))
    }

    private static func drawKeyboard(_ c: CGContext, _ t: Double) {
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: 14, y: 46, width: 79, height: 13))
        let beat = Int(t / keyBeat)
        var rng = LCG(beat)
        let hitCol = Int(rng.next() * 10), hitRow = Int(rng.next() * 2)
        for row in 0..<2 {
            for col in 0..<10 {
                c.setFillColor(row == hitRow && col == hitCol ? C.paper : C.steel)
                c.fill(CGRect(x: 17 + CGFloat(col) * 7.5, y: 48 + CGFloat(row) * 5, width: 6, height: 3.5))
            }
        }
        let leftDown = beat % 2 == 0
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 20, y: leftDown ? 40 : 35, width: 20, height: 10))
        c.fill(CGRect(x: 67, y: leftDown ? 35 : 40, width: 20, height: 10))
    }

    private static func drawTerminal(_ c: CGContext, _ t: Double) {
        let frame = CGRect(x: 124, y: 8, width: 60, height: 52)
        c.setFillColor(C.flagDark)
        c.fill(frame)
        c.fill(CGRect(x: 150, y: 60, width: 8, height: 20))
        c.fill(CGRect(x: 140, y: 80, width: 28, height: 6))
        c.setFillColor(AC.screen)
        c.fill(frame.insetBy(dx: 3, dy: 3))
        let rowT = 0.7, rows = 5
        let u = fmod(t, rowT * Double(rows) + 0.8)
        let n = Int(u / rowT)
        let widths: [CGFloat] = [30, 40, 24, 36, 18]
        var cursor = CGPoint(x: 137, y: 14)
        for r in 0..<min(rows, n + 1) {
            let y = 14 + CGFloat(r) * 9
            if r % 2 == 0 {
                let prog = r < n ? 1 : CGFloat(clamp01((u - Double(r) * rowT) / (rowT * 0.8)))
                c.setFillColor(AC.green)
                c.fill(CGRect(x: 130, y: y, width: 4, height: 4))
                c.fill(CGRect(x: 137, y: y, width: widths[r] * prog, height: 4))
                cursor = CGPoint(x: 138 + widths[r] * prog, y: y)
            } else {
                c.setFillColor(C.steelDark)
                c.fill(CGRect(x: 130, y: y, width: widths[r], height: 4))
                cursor = CGPoint(x: 130, y: y + 9)
            }
        }
        if fmod(t, 0.5) < 0.25 && cursor.y < frame.maxY - 6 {
            c.setFillColor(AC.green)
            c.fill(CGRect(x: cursor.x, y: cursor.y, width: 3, height: 4))
        }
    }

    private static func drawHourglass(_ c: CGContext, _ t: Double) {
        let flip = fmod(t, 3) > 2.7
        let x: CGFloat = 104, y: CGFloat = -18
        c.setFillColor(C.paper)
        c.fill(CGRect(x: x, y: y, width: 12, height: 2)); c.fill(CGRect(x: x, y: y + 14, width: 12, height: 2))
        c.setFillColor(AC.glass)
        c.fill(CGRect(x: x + 2, y: y + 2, width: 8, height: 12))
        let k = CGFloat(fmod(t, 3) / 3)
        c.setFillColor(C.gold)
        if !flip {
            c.fill(CGRect(x: x + 3, y: y + 3 + 4 * k, width: 6, height: 4 * (1 - k)))
            c.fill(CGRect(x: x + 3, y: y + 13 - 4 * k, width: 6, height: 4 * k))
            c.fill(CGRect(x: x + 5.5, y: y + 7, width: 1, height: 6))
        }
    }

    private static let landMap = [
        "..##....#.......", ".####..###...#..", "..###..####.###.", "...##...##..####",
        "....#...#....##.", "...##..##.....#.", "....#..#......#.", "..............#.",
    ].map { Array($0) }

    private static func drawGlobe(_ c: CGContext, _ t: Double, armRot: CGFloat) {
        let a = rad(armRot)
        let hand = CGPoint(x: G.rPivot.x + 22 * cos(a), y: G.rPivot.y + 22 * sin(a))
        let cx = hand.x + 2, cy = hand.y - 18
        let cell: CGFloat = 3, r: CGFloat = 12
        let off = Int(t * 6)
        for row in 0..<8 {
            for col in 0..<8 {
                let x = CGFloat(col) * cell - r + cell / 2, y = CGFloat(row) * cell - r + cell / 2
                guard x * x + y * y <= r * r else { continue }
                let land = landMap[row][(col + off) % landMap[row].count] == "#"
                c.setFillColor(land ? AC.green : AC.cover)
                c.fill(CGRect(x: cx + x - cell / 2, y: cy + y - cell / 2, width: cell, height: cell))
            }
        }
        let o = t * 3
        c.setFillColor(C.paper)
        c.fill(CGRect(x: cx + 17 * CGFloat(cos(o)) - 1.5, y: cy + 6 * CGFloat(sin(o)) - 1.5, width: 3, height: 3))
    }

    private static func drawBuddy(_ c: CGContext, _ t: Double) {
        let s = CGFloat(0.5 * backOut(seg(t, 0, 0.4)))
        guard s > 0.01 else { return }
        c.saveGState()
        c.translateBy(x: 140, y: G.ground * (1 - s))
        c.scaleBy(x: s, y: s)
        drawMascot(c, workingPose(t + 0.3), prop: drawHammer)
        c.restoreGState()
    }

    private static func drawPlug(_ c: CGContext, reach: CGFloat) {
        let hx = G.rArm.maxX + reach
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: hx - 2, y: 26, width: 10, height: 14))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: hx + 8, y: 28.5, width: 5, height: 2.5))
        c.fill(CGRect(x: hx + 8, y: 35, width: 5, height: 2.5))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach, height: G.rArm.height))
    }

    private static func drawSocket(_ c: CGContext, _ t: Double) {
        let plugged = mcpPush(t) > 0.9
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: 152, y: 32, width: 54, height: 2.5))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 140, y: 22, width: 12, height: 22))
        c.setFillColor(C.flagDark)
        c.fill(CGRect(x: 140, y: 28.5, width: 4, height: 2.5))
        c.fill(CGRect(x: 140, y: 35, width: 4, height: 2.5))
        guard plugged else { return }
        c.setFillColor(C.gold)
        for i in 0..<3 {
            let x = 154 + CGFloat(fmod(t * 60 + Double(i) * 18, 52))
            c.fill(CGRect(x: x, y: 31, width: 4, height: 4.5))
        }
        let u = fmod(t, 1.6)
        if u < 0.6 {                                          // spark on contact
            var rng = LCG(Int(t / 1.6))
            c.setFillColor(C.paper)
            for _ in 0..<4 {
                c.fill(CGRect(x: 136 + CGFloat(rng.next() * 6), y: 26 + CGFloat(rng.next() * 14), width: 2, height: 2))
            }
        }
    }

    private static func drawMouse(_ c: CGContext, reach: CGFloat) {
        let hx = G.rArm.maxX + reach
        c.setFillColor(C.steel)
        c.fill(CGRect(x: hx - 2, y: 25, width: 11, height: 15))
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: hx - 2, y: 30, width: 11, height: 1.5))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach - 4, height: G.rArm.height))
    }

    private static func drawScreenButtons(_ c: CGContext, _ t: Double) {
        let st = cursorState(t)
        for (i, b) in cursorTargets.enumerated() {
            c.setFillColor(st.clicking && i == st.target ? C.gold : C.flagDark)
            c.fill(CGRect(x: b.x - 4, y: b.y - 2, width: 16, height: 9))
        }
    }

    private static let arrowGlyph = ["#....", "##...", "###..", "####.", "#####", "##...", "#.#..", "..#.."]

    private static func drawCursor(_ c: CGContext, _ t: Double) {
        let st = cursorState(t)
        if st.clicking {
            let k = CGFloat(seg(fmod(t, cursorHop), 0.75, 0.95))
            let r = 4 + 8 * k
            c.setFillColor(C.gold)
            c.fill(CGRect(x: st.pos.x - r, y: st.pos.y - r, width: 2 * r, height: 1.5))
            c.fill(CGRect(x: st.pos.x - r, y: st.pos.y + r, width: 2 * r, height: 1.5))
            c.fill(CGRect(x: st.pos.x - r, y: st.pos.y - r, width: 1.5, height: 2 * r))
            c.fill(CGRect(x: st.pos.x + r, y: st.pos.y - r, width: 1.5, height: 2 * r))
        }
        c.setFillColor(rgb(0xFFFFFF))
        let px: CGFloat = 2.5
        for (r, row) in arrowGlyph.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                c.fill(CGRect(x: st.pos.x + CGFloat(col) * px, y: st.pos.y + CGFloat(r) * px, width: px, height: px))
            }
        }
    }

    private static func drawEnvelope(_ c: CGContext, at o: CGPoint, flap: CGFloat) {
        c.setFillColor(C.paper)
        c.fill(CGRect(x: o.x, y: o.y, width: 16, height: 11))
        c.setFillColor(AC.red)
        for (dx, dy) in [(1, 1), (4, 3), (7, 5), (10, 3), (13, 1)] as [(CGFloat, CGFloat)] {
            c.fill(CGRect(x: o.x + dx, y: o.y + dy, width: 2.5, height: 2))
        }
        if flap != 0 {                                        // little wings
            c.setFillColor(C.paper)
            c.fill(CGRect(x: o.x + 2, y: o.y - 3 - flap, width: 5, height: 3))
            c.fill(CGRect(x: o.x + 9, y: o.y - 3 - flap, width: 5, height: 3))
        }
    }

    private static func drawFlyingMail(_ c: CGContext, _ u: Double) {
        let f = (u - 0.7) / (mailPeriod - 0.7)
        let x = 118 + CGFloat(f) * 95
        let y = 16 - CGFloat(28 * sin(.pi * f * 0.9))
        drawEnvelope(c, at: CGPoint(x: x, y: y), flap: CGFloat(2 * sin(u * 40)))
    }

    private static func drawPointer(_ c: CGContext) {
        let hx = G.rArm.maxX + 11
        c.setFillColor(C.wood)
        c.fill(CGRect(x: hx - 4, y: 31.5, width: 26, height: 3))
        c.setFillColor(AC.red)
        c.fill(CGRect(x: hx + 22, y: 31, width: 4, height: 4))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    private static func drawChart(_ c: CGContext, _ t: Double) {
        let frame = CGRect(x: 138, y: 6, width: 64, height: 56)
        c.setFillColor(C.flagDark)
        c.fill(frame)
        c.setFillColor(AC.screen)
        c.fill(frame.insetBy(dx: 3, dy: 3))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: frame.minX + 5, y: frame.maxY - 8, width: frame.width - 10, height: 1.5))
        let cycle = 3.0
        var rng = LCG(Int(t / cycle) + 7)
        let u = fmod(t, cycle)
        let cols = [AC.blue, AC.green, C.gold, AC.pink, AC.red]
        for i in 0..<5 {
            let v = 8 + 34 * rng.next()
            let grow = power2Out(seg(u, 0.15 * Double(i), 0.15 * Double(i) + 0.5))
            let h = CGFloat(v * grow)
            c.setFillColor(cols[i])
            c.fill(CGRect(x: frame.minX + 8 + CGFloat(i) * 11, y: frame.maxY - 8 - h, width: 7, height: h))
        }
        c.setFillColor(C.wood)                                // easel legs
        c.fill(CGRect(x: frame.minX + 8, y: frame.maxY, width: 3, height: G.ground - frame.maxY))
        c.fill(CGRect(x: frame.maxX - 11, y: frame.maxY, width: 3, height: G.ground - frame.maxY))
    }

    private static func drawThumb(_ c: CGContext) {
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 118, y: 23, width: 7, height: 10))
    }

    // MARK: Reaction effects

    private static func drawStormCloud(_ c: CGContext, _ a: Double, _ m: Pose) {
        let k = CGFloat(power2Out(seg(a, 0.1, 0.4)))
        guard k > 0.01 else { return }
        let x = m.gx + 26, y = m.gy - 18 + (1 - k) * 6
        c.saveGState()
        c.setAlpha(k)
        c.setFillColor(AC.cloud)
        c.fill(CGRect(x: x, y: y + 3, width: 54, height: 8))
        c.fill(CGRect(x: x + 8, y: y, width: 22, height: 4))
        c.fill(CGRect(x: x + 28, y: y - 2, width: 18, height: 6))
        c.setFillColor(AC.blue)
        for i in 0..<5 {
            let ph = fmod(a * 2.5 + Double(i) * 0.37, 1)
            c.fill(CGRect(x: x + 6 + CGFloat(i) * 10, y: y + 12 + CGFloat(ph) * 10, width: 2, height: 3))
        }
        c.restoreGState()
    }

    private static let checkCells: [(CGFloat, CGFloat)] = [(0, 3), (1, 4), (2, 5), (3, 4), (4, 3), (5, 2), (6, 1), (7, 0)]

    private static func drawCheck(_ c: CGContext, _ a: Double, _ m: Pose) {
        let k = CGFloat(backOut(seg(a, 0, 0.35)))
        let px: CGFloat = 3.5 * k
        let ox = m.gx + 40, oy = m.gy - 18
        c.setFillColor(AC.green)
        for (x, y) in checkCells {
            c.fill(CGRect(x: ox + x * px, y: oy + y * px, width: px * 1.2, height: px * 1.2))
        }
    }

    // MARK: Waiting sign

    private static func drawSign(_ c: CGContext, _ t: Double) {
        let shake = CGFloat(2 * sin(t * 18))
        let hx = G.rArm.minX + 4, hy = G.rArm.minY - 4
        c.setFillColor(rgb(0xFFFFFF))
        c.fill(CGRect(x: hx + 9, y: -2, width: 4, height: hy + 8))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: hx - 2 + shake, y: -20, width: 26, height: 19))
        c.setFillColor(AC.red)
        c.fill(CGRect(x: hx + 9 + shake, y: -17, width: 4, height: 9))
        c.fill(CGRect(x: hx + 9 + shake, y: -6, width: 4, height: 3))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: hx, y: hy, width: 22, height: 22))
    }

    // MARK: Idle trick effects

    private static func drawJuggle(_ c: CGContext, _ u: Double, _ m: Pose) {
        let cols = [AC.blue, C.gold, AC.pink]
        for i in 0..<3 {
            let b = ballPos(i, u)
            c.setFillColor(cols[i])
            c.fill(CGRect(x: m.gx + b.x - 3, y: m.gy + b.y - 3, width: 6, height: 6))
        }
    }

    private static func drawBug(_ c: CGContext, _ u: Double) {
        let x = bugX(u)
        guard u < 4.8, x < 230 else { return }
        let y = G.ground - 6
        let step = Int(u * 16) % 2 == 0
        c.setFillColor(AC.cups)
        c.fill(CGRect(x: x - 2, y: y + 1, width: 3, height: 3))
        for i in 0..<3 {
            c.fill(CGRect(x: x + 1 + CGFloat(i) * 3, y: y + 5 + (step == (i % 2 == 0) ? 0 : 0.8), width: 1.2, height: 1.5))
        }
        c.setFillColor(AC.red)
        c.fill(CGRect(x: x, y: y, width: 9, height: 5.5))
        c.setFillColor(C.eye)
        c.fill(CGRect(x: x + 2, y: y + 1.5, width: 1.5, height: 1.5))
        c.fill(CGRect(x: x + 6, y: y + 2.5, width: 1.5, height: 1.5))
    }

    // MARK: Meditation, sleep and night

    fileprivate static func drawMeditation(_ c: CGContext, _ sc: Scene, t: Double) {
        let k = meditateK(t)
        drawZen(c, t, k: k)
        let p = finish(meditatePose(t), sc)
        drawMascot(c, p, bodyProp: { c in drawLap(c, k: k, pose: p) })
    }

    private static func drawSleeping(_ c: CGContext, _ sc: Scene) {
        let t = sc.at, k = meditateK(t)
        let p = finish(sleepPose(t), sc)
        drawMascot(c, p, bodyProp: { c in drawLap(c, k: k, pose: p) })
        if k > 0.9 { drawZzz(c, t, p) }
    }

    private static func drawZen(_ c: CGContext, _ t: Double, k: Double) {
        let colors = [C.gold, C.paper, AC.cover]
        for i in 0..<6 {
            let ph = fmod(t / 3.2 + Double(i) / 6, 1)
            let side: CGFloat = i % 2 == 0 ? -1 : 1
            let x = G.body.midX + side * (62 + CGFloat(i / 2) * 9) + CGFloat(sin(t * 1.3 + Double(i)) * 3)
            let y = 70 - CGFloat(ph) * 85
            let sz = (CGFloat(4 * (1 - ph)) + 1) * CGFloat(k)
            c.setFillColor(colors[i % 3])
            c.fill(CGRect(x: x, y: y, width: sz, height: sz))
        }
    }

    private static func drawLap(_ c: CGContext, k: Double, pose p: Pose) {
        let kk = CGFloat(k)
        let bottom: CGFloat = 68
        let thighs = 6 * kk, shins = 8 * kk
        c.setFillColor(C.clayDark)
        c.fill(CGRect(x: 2, y: bottom - shins - thighs, width: 103, height: thighs))
        c.fill(CGRect(x: -6, y: bottom - shins, width: 119, height: shins))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 36, y: bottom - shins + 1, width: 14, height: max(0, shins - 2)))
        c.fill(CGRect(x: 57, y: bottom - shins + 1, width: 14, height: max(0, shins - 2)))
        let l = G.lArm.offsetBy(dx: p.lArm.dx, dy: p.lArm.dy)
        let r = G.rArm.offsetBy(dx: p.rArm.dx, dy: p.rArm.dy)
        c.fill(l); c.fill(r)
        guard k > 0.9, p.eyes == .closed else { return }
        c.setFillColor(C.gold)
        c.fill(CGRect(x: l.midX - 1.5, y: l.midY - 1.5, width: 3, height: 3))
        c.fill(CGRect(x: r.midX - 1.5, y: r.midY - 1.5, width: 3, height: 3))
    }

    private static let zGlyph = ["####", "..#.", ".#..", "####"]

    private static func drawZzz(_ c: CGContext, _ t: Double, _ m: Pose) {
        for i in 0..<3 {
            let ph = fmod(t / 3 + Double(i) / 3, 1)
            let px = CGFloat(1.2 + 1.3 * ph)
            let ox = m.gx + 100 + CGFloat(ph) * 16 + CGFloat(sin(t * 2 + Double(i))) * 2
            let oy = m.gy + 14 - CGFloat(ph) * 32
            c.setFillColor(i == 1 ? AC.blue : C.paper)
            for (r, row) in zGlyph.enumerated() {
                for (col, ch) in row.enumerated() where ch == "#" {
                    c.fill(CGRect(x: ox + CGFloat(col) * px, y: oy + CGFloat(r) * px, width: px, height: px))
                }
            }
        }
    }

    private static func drawNightSky(_ c: CGContext, _ t: Double, compact: Bool) {
        var rng = LCG(99)
        for i in 0..<9 {
            let x = CGFloat(-40 + 250 * rng.next()), y = CGFloat(-20 + 32 * rng.next())
            let v = sin(t * 1.7 + Double(i) * 2.1)
            guard v > -0.2 else { continue }
            c.setFillColor(C.paper)
            let sz = CGFloat(1.2 + 1.3 * max(0, v))
            c.fill(CGRect(x: x, y: y, width: sz, height: sz))
        }
        guard !compact else { return }
        let mx: CGFloat = 192, my: CGFloat = -13, r: CGFloat = 7
        for row in -3...3 {                                   // crescent moon
            for col in -3...3 {
                let x = CGFloat(col) * 2, y = CGFloat(row) * 2
                guard x * x + y * y <= r * r else { continue }
                let bite = (x - 4) * (x - 4) + (y + 2) * (y + 2) < r * r * 0.8
                if bite { continue }
                c.setFillColor(C.gold)
                c.fill(CGRect(x: mx + x, y: my + y, width: 2, height: 2))
            }
        }
    }

    // MARK: Celebrations

    private static func drawFireworks(_ c: CGContext, _ t: Double, top: CGFloat) {
        guard t < 9 else { return }
        let period = 0.8
        for b in 0..<2 {
            let tt = t - Double(b) * period / 2
            guard tt >= 0 else { continue }
            let k = Int(tt / period), age = fmod(tt, period)
            var rng = LCG(k * 2 + b + 17)
            let cx = CGFloat(-20 + 230 * rng.next())
            let cy = top + 12 + CGFloat(rng.next()) * 22
            let col = C.confetti[Int(rng.next() * 6) % 6]
            let r = CGFloat(power2Out(age / period)) * 20
            let sz: CGFloat = age < period * 0.6 ? 3.5 : 2.5
            let drop = CGFloat(age * age * 30)
            c.setFillColor(col)
            for i in 0..<10 {
                let a = Double(i) / 10 * 2 * .pi
                c.fill(CGRect(x: cx + r * CGFloat(cos(a)) - sz / 2, y: cy + r * CGFloat(sin(a)) + drop - sz / 2, width: sz, height: sz))
            }
        }
    }

    private static func drawTwinkle(_ c: CGContext, _ o: CGPoint, _ s: CGFloat, _ col: CGColor) {
        guard s > 0.2 else { return }
        c.setFillColor(col)
        c.fill(CGRect(x: o.x - s / 2, y: o.y - s * 1.5, width: s, height: s * 3))
        c.fill(CGRect(x: o.x - s * 1.5, y: o.y - s / 2, width: s * 3, height: s))
    }

    // MARK: Other sessions (mini mascots at the right end of the bar)

    static let miniSlot: CGFloat = 30

    static func othersWidth(_ sc: Scene) -> CGFloat { sc.others.isEmpty ? 0 : CGFloat(sc.others.count) * miniSlot + 8 }

    private static func drawOthers(_ c: CGContext, bounds: CGRect, scene sc: Scene) {
        guard !sc.others.isEmpty else { return }
        let start = bounds.maxX - othersWidth(sc)
        c.setFillColor(CGColor(gray: 1, alpha: 0.15))
        c.fill(CGRect(x: start, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
        for (i, m) in sc.others.enumerated() {
            let x = start + 6 + CGFloat(i) * miniSlot
            drawMini(c, mood: m, t: sc.t + Double(i) * 0.37, in: CGRect(x: x, y: bounds.minY + 2, width: miniSlot, height: bounds.height - 3))
        }
    }

    /// A small mascot acting out a mood, fitted to the height of `r` (session chips, other sessions).
    static func drawMini(_ c: CGContext, mood m: Mood, t: Double, in r: CGRect) {
        let ss = r.height / (G.ground + 18)
        c.saveGState()
        c.translateBy(x: r.minX, y: r.maxY - G.ground * ss)
        c.scaleBy(x: ss, y: ss)
        switch m {
        case .working:
            drawMascot(c, workingPose(t), prop: drawHammer)
        case .waiting:
            drawMascot(c, waitingPose(t)); drawBubble(c, t)
        case .done:
            var p = contentPose(t); p.gy = CGFloat(-6 * abs(sin(t * 4)))
            drawMascot(c, p)
        case .idle:
            var p = Pose(); breathe(&p, t); blink(&p, t)
            drawMascot(c, p)
        }
        c.restoreGState()
    }
}
