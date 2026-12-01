import Cocoa

// MARK: - Settings window
//
// One place for every option (menu bar icon → Settings…), instead of nested menus.

private final class Check: NSButton {
    var onChange: ((Bool) -> Void)?
    convenience init(_ title: String, on: Bool, _ change: @escaping (Bool) -> Void) {
        self.init(checkboxWithTitle: title, target: nil, action: nil)
        state = on ? .on : .off
        onChange = change
        target = self
        action = #selector(fire)
    }
    @objc private func fire() { onChange?(state == .on) }
}

private final class Choice: NSPopUpButton {
    var onChange: ((Int) -> Void)?
    convenience init(_ items: [String], selected: Int, _ change: @escaping (Int) -> Void) {
        self.init(frame: .zero, pullsDown: false)
        addItems(withTitles: items)
        selectItem(at: selected)
        onChange = change
        target = self
        action = #selector(fire)
    }
    @objc private func fire() { onChange?(indexOfSelectedItem) }
}

final class SettingsWindow: NSObject {
    private var window: NSWindow?
    private unowned let app: AppDelegate

    init(app: AppDelegate) { self.app = app }

    func show() {
        window?.close()
        window = build()                  // rebuilt each time so it always shows the current values
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Draws the window's contents into a PNG (used to check the layout).
    func saveImage(to url: URL) {
        if window == nil { show() }
        // Renders the window's layer tree, which includes the controls and their text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let view = self?.window?.contentView else { return }
            view.wantsLayer = true
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let layer = view.layer else { return }
            let scale: CGFloat = 2, size = view.bounds.size
            guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
            ctx.scaleBy(x: scale, y: scale)
            if view.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            layer.render(in: ctx)
            if let img = ctx.makeImage() { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url) }
        }
    }

    private func build() -> NSWindow {
        let a = app
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 22, right: 24)

        func header(_ s: String) {
            let l = NSTextField(labelWithString: s)
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            if !stack.arrangedSubviews.isEmpty { stack.setCustomSpacing(16, after: stack.arrangedSubviews.last!) }
            stack.addArrangedSubview(l)
        }
        func note(_ s: String) {
            let l = NSTextField(wrappingLabelWithString: s)
            l.font = .systemFont(ofSize: 11)
            l.textColor = .secondaryLabelColor
            l.preferredMaxLayoutWidth = 330
            stack.addArrangedSubview(l)
        }
        func row(_ label: String, _ control: NSView) {
            let l = NSTextField(labelWithString: label)
            let r = NSStackView(views: [l, control])
            r.spacing = 8
            stack.addArrangedSubview(r)
        }

        header("Touch Bar")
        stack.addArrangedSubview(Check("Use the whole Touch Bar", on: a.fullBar) { a.setFullBar($0) })
        stack.addArrangedSubview(Check("Keep on Touch Bar", on: a.keepShowing) { a.keepShowing = $0; if $0 { a.showBar() } })
        stack.addArrangedSubview(Check("Pop up when status changes", on: a.autoShow) { a.autoShow = $0 })
        stack.addArrangedSubview(Check("Answer permission prompts on the Touch Bar", on: a.approvalsOn) { a.setApprovals($0) })
        note("Deny is a tap; Allow and Always need a touch and hold. Claude Code's own prompt still appears too.")

        header("Look")
        row("Colour", Choice(BodyColor.allCases.map(\.title), selected: BodyColor.allCases.firstIndex(of: a.model.look.color) ?? 0) {
            a.setColor(BodyColor.allCases[$0])
        })
        row("Outfit", Choice(Outfit.allCases.map(\.title), selected: Outfit.allCases.firstIndex(of: a.model.look.outfit) ?? 0) {
            a.setOutfit(Outfit.allCases[$0])
        })
        stack.addArrangedSubview(Check("Colour by project", on: a.model.look.byProject) { a.setByProject($0) })
        note("Each project gets its own colour, so you can tell sessions apart.")
        stack.addArrangedSubview(Check("Crisp pixels", on: Renderer.crisp) { a.setCrisp($0) })

        header("Motion and sound")
        stack.addArrangedSubview(Check("Smooth motion (60 fps)", on: a.smoothMotion) { a.smoothMotion = $0 })
        note("The bar only redraws what moves and slows down when calm. Turn this off to cap it at 30 fps.")
        stack.addArrangedSubview(Check("Play sounds when Claude is done or needs you", on: a.soundsOn) { a.soundsOn = $0 })

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 10), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Touchbar Claude Settings"
        w.isReleasedWhenClosed = false
        w.contentView = stack
        w.setContentSize(stack.fittingSize)
        return w
    }
}

extension AppDelegate {
    func setFullBar(_ on: Bool) {
        fullBar = on
        applyBarWidth()
        PrivateTouchBar.minimize(bar)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showBar() }
    }

    func setApprovals(_ on: Bool) {
        approvalsOn = on
        if !on { try? FileManager.default.removeItem(at: StatusModel.approvalsDir.appendingPathComponent("enabled")) }
    }

    func setColor(_ c: BodyColor) {
        model.look.color = c
        UserDefaults.standard.set(c.rawValue, forKey: "bodyColor")
        statusItem.button?.image = Self.menuIconFor(model.look)
    }

    func setOutfit(_ o: Outfit) {
        model.look.outfit = o
        UserDefaults.standard.set(o.rawValue, forKey: "outfit")
    }

    func setByProject(_ on: Bool) {
        model.look.byProject = on
        UserDefaults.standard.set(on, forKey: "colorByProject")
    }

    func setCrisp(_ on: Bool) {
        Renderer.crisp = on
        UserDefaults.standard.set(on, forKey: "crisp")
    }

    /// Settings… and Reset Touch Bar, under the Preview animation menu.
    func setupSettingsMenu(_ menu: NSMenu) {
        let idx = menu.indexOfItem(withTitle: "Preview animation") + 1
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        let reset = NSMenuItem(title: "Reset Touch Bar", action: #selector(resetTouchBar), keyEquivalent: "")
        reset.target = self
        menu.insertItem(settings, at: idx)
        menu.insertItem(reset, at: idx + 1)
    }

    @objc func openSettings() { settingsWindow.show() }
}
