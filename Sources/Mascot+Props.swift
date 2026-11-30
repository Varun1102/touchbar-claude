import Cocoa

// The Living Claude renderer: props, effects and extras drawn around the mascot.

extension Renderer {
    // MARK: Props

    static func drawBook(_ c: CGContext, _ t: Double, cover: CGColor, ink: CGColor) {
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
    static func drawMagic(_ c: CGContext, _ t: Double) {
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

    static func drawClipboard(_ c: CGContext, _ t: Double) {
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

    static func drawMagnifier(_ c: CGContext) {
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

    static let paintColors: [CGColor] = [AC.red, AC.blue, C.gold, AC.green]

    /// Edit: a sheet of paper. Paint: a canvas on an easel with thick coloured strokes.
    static func drawSheet(_ c: CGContext, _ t: Double, paint: Bool) {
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

    static func drawPencil(_ c: CGContext, reach: CGFloat) {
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

    static func drawBrush(_ c: CGContext, _ t: Double, reach: CGFloat) {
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

    static func drawKeyboard(_ c: CGContext, _ t: Double) {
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

    static func drawTerminal(_ c: CGContext, _ t: Double) {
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

    static func drawHourglass(_ c: CGContext, _ t: Double) {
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

    static let landMap = [
        "..##....#.......", ".####..###...#..", "..###..####.###.", "...##...##..####",
        "....#...#....##.", "...##..##.....#.", "....#..#......#.", "..............#.",
    ].map { Array($0) }

    static func drawGlobe(_ c: CGContext, _ t: Double, armRot: CGFloat) {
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

    static func drawBuddy(_ c: CGContext, _ t: Double) {
        let s = CGFloat(0.5 * backOut(seg(t, 0, 0.4)))
        guard s > 0.01 else { return }
        c.saveGState()
        c.translateBy(x: 140, y: G.ground * (1 - s))
        c.scaleBy(x: s, y: s)
        drawMascot(c, workingPose(t + 0.3), prop: drawHammer)
        c.restoreGState()
    }

    static func drawPlug(_ c: CGContext, reach: CGFloat) {
        let hx = G.rArm.maxX + reach
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: hx - 2, y: 26, width: 10, height: 14))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: hx + 8, y: 28.5, width: 5, height: 2.5))
        c.fill(CGRect(x: hx + 8, y: 35, width: 5, height: 2.5))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach, height: G.rArm.height))
    }

    static func drawSocket(_ c: CGContext, _ t: Double) {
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

    static func drawMouse(_ c: CGContext, reach: CGFloat) {
        let hx = G.rArm.maxX + reach
        c.setFillColor(C.steel)
        c.fill(CGRect(x: hx - 2, y: 25, width: 11, height: 15))
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: hx - 2, y: 30, width: 11, height: 1.5))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach - 4, height: G.rArm.height))
    }

    static func drawScreenButtons(_ c: CGContext, _ t: Double) {
        let st = cursorState(t)
        for (i, b) in cursorTargets.enumerated() {
            c.setFillColor(st.clicking && i == st.target ? C.gold : C.flagDark)
            c.fill(CGRect(x: b.x - 4, y: b.y - 2, width: 16, height: 9))
        }
    }

    static let arrowGlyph = ["#....", "##...", "###..", "####.", "#####", "##...", "#.#..", "..#.."]

    static func drawCursor(_ c: CGContext, _ t: Double) {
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

    static func drawEnvelope(_ c: CGContext, at o: CGPoint, flap: CGFloat) {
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

    static func drawFlyingMail(_ c: CGContext, _ u: Double) {
        let f = (u - 0.7) / (mailPeriod - 0.7)
        let x = 118 + CGFloat(f) * 95
        let y = 16 - CGFloat(28 * sin(.pi * f * 0.9))
        drawEnvelope(c, at: CGPoint(x: x, y: y), flap: CGFloat(2 * sin(u * 40)))
    }

    static func drawPointer(_ c: CGContext) {
        let hx = G.rArm.maxX + 11
        c.setFillColor(C.wood)
        c.fill(CGRect(x: hx - 4, y: 31.5, width: 26, height: 3))
        c.setFillColor(AC.red)
        c.fill(CGRect(x: hx + 22, y: 31, width: 4, height: 4))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    static func drawChart(_ c: CGContext, _ t: Double) {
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

    static func drawThumb(_ c: CGContext) {
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 118, y: 23, width: 7, height: 10))
    }

    // MARK: Reaction effects

    /// The rain cloud gets darker and wetter as failures pile up, with lightning from the third.
    static func drawStormCloud(_ c: CGContext, _ a: Double, _ m: Pose, streak: Int = 1) {
        let k = CGFloat(power2Out(seg(a, 0.1, 0.4)))
        guard k > 0.01 else { return }
        let x = m.gx + 26, y = m.gy - 18 + (1 - k) * 6
        c.saveGState()
        c.setAlpha(k)
        if streak >= 3 && fmod(a, 0.9) < 0.12 {               // lightning
            c.setFillColor(C.gold)
            for (dx, dy) in [(30, 10), (27, 14), (31, 17), (28, 21)] as [(CGFloat, CGFloat)] {
                c.fill(CGRect(x: x + dx, y: y + dy, width: 3, height: 4))
            }
        }
        if streak >= 2 {
            c.setFillColor(AC.blue)
            for i in 0..<5 {
                let ph = fmod(a * 3.1 + Double(i) * 0.53, 1)
                c.fill(CGRect(x: x + 11 + CGFloat(i) * 10, y: y + 12 + CGFloat(ph) * 12, width: 2, height: 3))
            }
        }
        c.setFillColor(streak >= 2 ? rgb(0x6A7078) : AC.cloud)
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

    static func drawTrophy(_ c: CGContext, _ a: Double, _ m: Pose) {
        let k = CGFloat(backOut(seg(a, 0.2, 0.55)))
        guard k > 0.01 else { return }
        let ox = m.gx + 82, oy = m.gy - 18
        c.setFillColor(C.gold)
        c.fill(CGRect(x: ox, y: oy, width: 12 * k, height: 7 * k))
        c.fill(CGRect(x: ox + 4 * k, y: oy + 7 * k, width: 4 * k, height: 4 * k))
        c.fill(CGRect(x: ox + 2 * k, y: oy + 11 * k, width: 8 * k, height: 2.5 * k))
        c.fill(CGRect(x: ox - 3 * k, y: oy + 1 * k, width: 3 * k, height: 3 * k))
        c.fill(CGRect(x: ox + 12 * k, y: oy + 1 * k, width: 3 * k, height: 3 * k))
    }

    static let checkCells: [(CGFloat, CGFloat)] = [(0, 3), (1, 4), (2, 5), (3, 4), (4, 3), (5, 2), (6, 1), (7, 0)]

    static func drawCheck(_ c: CGContext, _ a: Double, _ m: Pose) {
        let k = CGFloat(backOut(seg(a, 0, 0.35)))
        let px: CGFloat = 3.5 * k
        let ox = m.gx + 40, oy = m.gy - 18
        c.setFillColor(AC.green)
        for (x, y) in checkCells {
            c.fill(CGRect(x: ox + x * px, y: oy + y * px, width: px * 1.2, height: px * 1.2))
        }
    }

    // MARK: Waiting sign

    static func drawSign(_ c: CGContext, _ t: Double) {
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

    static func drawJuggle(_ c: CGContext, _ u: Double, _ m: Pose) {
        let cols = [AC.blue, C.gold, AC.pink]
        for i in 0..<3 {
            let b = ballPos(i, u)
            c.setFillColor(cols[i])
            c.fill(CGRect(x: m.gx + b.x - 3, y: m.gy + b.y - 3, width: 6, height: 6))
        }
    }

    static func drawBug(_ c: CGContext, _ u: Double) {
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

    static func drawMeditation(_ c: CGContext, _ sc: Scene, t: Double) {
        let k = meditateK(t)
        drawZen(c, t, k: k)
        let p = finish(meditatePose(t), sc)
        drawMascot(c, p, bodyProp: { c in drawLap(c, k: k, pose: p) })
    }

    static func drawSleeping(_ c: CGContext, _ sc: Scene) {
        let t = sc.at, k = meditateK(t)
        let p = finish(sleepPose(t), sc)
        drawMascot(c, p, bodyProp: { c in drawLap(c, k: k, pose: p) })
        if k > 0.9 { drawZzz(c, t, p) }
    }

    static func drawZen(_ c: CGContext, _ t: Double, k: Double) {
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

    static func drawLap(_ c: CGContext, k: Double, pose p: Pose) {
        let kk = CGFloat(k)
        let bottom: CGFloat = 68
        let thighs = 6 * kk, shins = 8 * kk
        c.setFillColor(AC.black)                              // a fold where the body meets the legs
        c.fill(CGRect(x: 11, y: bottom - shins - thighs - 1.5, width: 85, height: 1.5 * kk))
        c.setFillColor(C.clayDark)
        c.fill(CGRect(x: 2, y: bottom - shins - thighs, width: 103, height: thighs))
        c.fill(CGRect(x: -6, y: bottom - shins, width: 119, height: shins))
        c.fill(CGRect(x: -10, y: bottom - shins - 3 * kk, width: 14, height: 3 * kk))      // knees
        c.fill(CGRect(x: 103, y: bottom - shins - 3 * kk, width: 14, height: 3 * kk))
        c.setFillColor(AC.black)                              // the crossed shins meet in the middle
        c.fill(CGRect(x: 52.5, y: bottom - shins, width: 1.5, height: shins))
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

    static let zGlyph = ["####", "..#.", ".#..", "####"]

    static func drawZzz(_ c: CGContext, _ t: Double, _ m: Pose) {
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

    static func drawNightSky(_ c: CGContext, _ t: Double, compact: Bool) {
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

    static func drawFireworks(_ c: CGContext, _ t: Double, top: CGFloat) {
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

    static func drawTwinkle(_ c: CGContext, _ o: CGPoint, _ s: CGFloat, _ col: CGColor) {
        guard s > 0.2 else { return }
        c.setFillColor(col)
        c.fill(CGRect(x: o.x - s / 2, y: o.y - s * 1.5, width: s, height: s * 3))
        c.fill(CGRect(x: o.x - s * 1.5, y: o.y - s / 2, width: s * 3, height: s))
    }

    // MARK: Other sessions (mini mascots at the right end of the bar)

    static let miniSlot: CGFloat = 30

    static func othersWidth(_ sc: Scene) -> CGFloat { sc.others.isEmpty ? 0 : CGFloat(sc.others.count) * miniSlot + 8 }

    static func drawOthers(_ c: CGContext, bounds: CGRect, scene sc: Scene) {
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
