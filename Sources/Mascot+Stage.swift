import Cocoa

// The Living Claude renderer: scenes, layers on top of each pose, and the stage.

extension Renderer {
    static var crisp = true                 // pixel-sharp edges (menu: Crisp pixels)
    static var accessory: Accessory = .none
    static var capeOn = false
    static var stageT = 0.0
    static var stagePersonality: Personality = .unknown
    static var lastMain = Pose()    // the main mascot's pose this frame, for effects drawn around it

    static func prepare(_ sc: Scene) {
        C.clay = rgb(sc.look.color.hex)
        C.clayDark = shade(sc.look.color.hex, 0.8)
        accessory = resolveAccessory(sc)
        capeOn = sc.personality == .opus && sc.look.outfit == .auto
        stageT = sc.t
        stagePersonality = sc.personality
        lastMain = Pose()
        walkDistance = sc.stageUnits > 300 ? 160 : 70
    }

    static func resolveAccessory(_ sc: Scene) -> Accessory {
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

    static func basePose(_ sc: Scene) -> Pose {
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

    static func activityPose(_ sc: Scene) -> Pose {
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
    static func finish(_ base: Pose, _ sc: Scene, store: Bool = true) -> Pose {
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

    static func applyGesture(_ p: inout Pose, _ sc: Scene) {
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

    static func drawLivingStage(_ c: CGContext, _ sc: Scene, compact: Bool) {
        let wide = sc.stageUnits > 300 && !compact
        if wide { drawGroundAndSky(c, sc) }
        // On the wide stage the mascot works its way along the plan: one flag per step.
        var workX: CGFloat = 0
        if wide && sc.mood == .working && sc.planTotal > 1 {
            let span = sc.stageUnits - 250
            drawPlanFlags(c, sc, span: span)
            workX = span * CGFloat(min(sc.planDone, sc.planTotal - 1)) / CGFloat(sc.planTotal - 1)
        }
        if wide && sc.mood == .working { drawBuddies(c, sc) }
        c.saveGState()
        c.translateBy(x: workX, y: 0)
        switch sc.mood {
        case .idle: drawIdle(c, sc, compact: compact)
        case .waiting: drawWaiting(c, sc)
        case .working: drawWorking(c, sc, compact: compact)
        case .done: drawDone(c, sc, compact: compact)
        }
        drawAfterFX(c, sc)
        c.restoreGState()
    }

    static func drawGroundAndSky(_ c: CGContext, _ sc: Scene) {
        c.setFillColor(rgb(0x3A3A3A))
        var x: CGFloat = -40
        while x < sc.stageUnits + 10 {                        // a dotted ground line
            c.fill(CGRect(x: x, y: G.ground + 1, width: 3, height: 1.5))
            x += 7
        }
        guard !(sc.mood == .idle && sc.night) else { return } // night idle draws its own moon and stars
        let sx = sc.stageUnits - 34, sy: CGFloat = -12
        let day = sc.hour >= 7 && sc.hour < 17, dusk = sc.hour >= 17 && sc.hour < 20
        if day || dusk || (sc.hour >= 5 && sc.hour < 7) {     // sun, orange at the ends of the day
            c.setFillColor(day ? C.gold : rgb(0xE8833A))
            for (dx, dy, w, h) in [(-3, -5, 6, 10), (-5, -3, 10, 6), (-4, -4, 8, 8)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                c.fill(CGRect(x: sx + dx, y: sy + dy, width: w, height: h))
            }
        } else {                                              // crescent moon
            c.setFillColor(C.gold)
            c.fill(CGRect(x: sx - 4, y: sy - 5, width: 4, height: 10))
            c.fill(CGRect(x: sx - 2, y: sy - 6, width: 4, height: 2)); c.fill(CGRect(x: sx - 2, y: sy + 4, width: 4, height: 2))
        }
    }

    static func drawPlanFlags(_ c: CGContext, _ sc: Scene, span: CGFloat) {
        let n = sc.planTotal
        for i in 0..<n {
            let x = G.body.midX + span * CGFloat(i) / CGFloat(n - 1) + 62
            let done = i < sc.planDone, current = i == sc.planDone
            c.setFillColor(C.steelDark)
            c.fill(CGRect(x: x, y: G.ground - 26, width: 2, height: 26))
            let wave = current ? CGFloat(sin(sc.t * 6)) * 1.5 : 0
            c.setFillColor(done ? AC.green : current ? C.gold : rgb(0x555555))
            c.fill(CGRect(x: x + 2, y: G.ground - 26 + wave * 0.3, width: 9 + wave, height: 6))
        }
    }

    static let buddyScale: CGFloat = 0.42

    /// Where buddy `i` of `n` stands, in mascot units (its left edge).
    static func buddyX(_ i: Int, of n: Int, stageUnits: CGFloat) -> CGFloat {
        let gap = min(58, (stageUnits - 300) / CGFloat(max(1, min(8, n))))
        return stageUnits - 64 - CGFloat(i) * gap
    }

    /// One mini Claude per running subagent, lined up at the far end of the stage, each acting
    /// out its own subagent's latest tool. Up to 8 fit; beyond that a "+N" shows how many more.
    /// A subagent that finishes waves goodbye and walks off.
    static func drawBuddies(_ c: CGContext, _ sc: Scene) {
        let total = max(sc.agents, sc.activity == .agent ? 1 : 0)
        let n = min(8, total)
        for i in 0..<n {
            let s = CGFloat(Double(buddyScale) * backOut(seg(sc.at - Double(i) * 0.12, 0, 0.4)))
            guard s > 0.01 else { continue }
            var bs = Scene(mood: .working, t: sc.t + Double(i) * 0.23, title: "", subtitle: "")
            bs.activity = i < sc.agentActs.count ? sc.agentActs[i] : .build
            bs.at = sc.t + 10 + Double(i) * 0.31             // past the props' fade-in
            c.saveGState()
            c.translateBy(x: buddyX(i, of: total, stageUnits: sc.stageUnits), y: G.ground * (1 - s))
            c.scaleBy(x: s, y: s)
            drawActivity(c, bs, activityPose(bs), compact: true)
            c.restoreGState()
        }
        for (j, age) in sc.leaving.enumerated() {               // goodbye: wave, then walk off
            let k = CGFloat(seg(age, 0.6, 2))
            var p = wavePose(0.6 + age)
            p.eyes = .happy
            p.gx = 260 * k * k
            c.saveGState()
            c.setAlpha(1 - k)
            c.translateBy(x: buddyX(n + j, of: n + j + 1, stageUnits: sc.stageUnits), y: G.ground * (1 - buddyScale))
            c.scaleBy(x: buddyScale, y: buddyScale)
            drawMascot(c, p)
            c.restoreGState()
        }
        guard total > n else { return }
        let gap = min(58, (sc.stageUnits - 300) / CGFloat(n))
        let label = "+\(total - n)"                            // "+3" in small pixel digits
        var x = sc.stageUnits - 64 - CGFloat(n - 1) * gap - 26
        c.setFillColor(C.paper)
        for ch in label {
            for (r, row) in (digits[ch] ?? []).enumerated() {
                for (col, px) in row.enumerated() where px == "#" {
                    c.fill(CGRect(x: x + CGFloat(col) * 2.5, y: G.ground - 22 + CGFloat(r) * 2.5, width: 2.5, height: 2.5))
                }
            }
            x += 10
        }
    }

    static let digits: [Character: [String]] = [
        "+": ["...", ".#.", "###", ".#.", "..."], "0": ["###", "#.#", "#.#", "#.#", "###"], "1": [".#.", "##.", ".#.", ".#.", "###"],
        "2": ["###", "..#", "###", "#..", "###"], "3": ["###", "..#", ".##", "..#", "###"], "4": ["#.#", "#.#", "###", "..#", "..#"],
        "5": ["###", "#..", "###", "..#", "###"], "6": ["###", "#..", "###", "#.#", "###"], "7": ["###", "..#", ".#.", ".#.", ".#."],
        "8": ["###", "#.#", "###", "#.#", "###"], "9": ["###", "#.#", "###", "..#", "###"],
    ]

    static func drawIdle(_ c: CGContext, _ sc: Scene, compact: Bool) {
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

    static func drawWaiting(_ c: CGContext, _ sc: Scene) {
        let t = sc.t
        let p = finish(waitPose(t), sc)
        if t < 60 {
            drawMascot(c, p)
            drawBubble(c, t)
        } else {
            drawMascot(c, p, bodyProp: { c in drawSign(c, t) })
        }
    }

    static func drawDone(_ c: CGContext, _ sc: Scene, compact: Bool) {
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

    static func drawWorking(_ c: CGContext, _ sc: Scene, compact: Bool) {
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
    static func entering(_ c: CGContext, _ k: Double, dy: CGFloat = 12, _ draw: () -> Void) {
        guard k > 0.01 else { return }
        c.saveGState()
        c.setAlpha(CGFloat(k))
        c.translateBy(x: 0, y: (1 - CGFloat(k)) * dy)
        draw()
        c.restoreGState()
    }

    static func drawActivity(_ c: CGContext, _ sc: Scene, _ p: Pose, compact: Bool) {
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
            if !compact && sc.stageUnits <= 300 { drawBuddy(c, t) }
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

    static func drawReaction(_ c: CGContext, _ sc: Scene) {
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
            drawStormCloud(c, a, p, streak: sc.failStreak)
        case .success:
            drawMascot(c, p)
            drawCheck(c, a, p)
            if sc.testStreak >= 3 { drawTrophy(c, a, p) }
        case .compact:
            var q = p
            q.pack = CGFloat(1 - power2InOut(seg(a, 0.2, 1.2)))
            drawMascot(c, q)
            if a > 0.3 && a < 1.3 {                           // a puff of squeezed-out air
                c.setFillColor(AC.cloud)
                let f = CGFloat(seg(a, 0.3, 1.3))
                for i in 0..<4 { c.fill(CGRect(x: q.gx - 14 - f * 10, y: q.gy + 14 + CGFloat(i) * 9 - f * 4, width: 3 * (1 - f) + 1, height: 3 * (1 - f) + 1)) }
            }
        case .none:
            drawMascot(c, p)
        }
    }

    static func drawAfterFX(_ c: CGContext, _ sc: Scene) {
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

    static func drawBehind(_ c: CGContext, _ p: Pose) {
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

    static func drawFace(_ c: CGContext, _ p: Pose) {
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

    static func drawAccessory(_ c: CGContext) {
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
}
