import AppKit

/// Non-activating panel: clicking it never takes focus from the app the user is typing in.
private final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The small floating Fix/Polish bar next to a selection.
final class FloatingBar {
    var onChoose: ((Mode) -> Void)?
    /// Bundle id and pid of the app that owned the selection when the bar appeared.
    private(set) var ownerBundleID: String?
    private(set) var ownerPID: pid_t = 0
    private(set) var isWorking = false

    private var panel: BarPanel?
    private var content = NSStackView()
    private var idleTimer: Timer?
    private var idleDeadline = Date()
    private var failureTimer: Timer?
    private let size = NSSize(width: 190, height: 34)

    var isVisible: Bool { panel?.isVisible ?? false }
    var frame: NSRect? { panel?.frame }

    func show(near selection: NSRect, owner: NSRunningApplication?) {
        guard !isWorking else { return }
        ownerBundleID = owner?.bundleIdentifier
        ownerPID = owner?.processIdentifier ?? 0
        failureTimer?.invalidate()
        let p = panel ?? build()
        showButtons()
        p.setFrame(Self.place(size: size, selection: selection), display: true)
        p.orderFrontRegardless()
        idleDeadline = Date().addingTimeInterval(10)
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkIdle() }
    }

    func hide() {
        guard !isWorking else { return }
        forceHide()
    }

    private func forceHide() {
        idleTimer?.invalidate(); idleTimer = nil
        failureTimer?.invalidate(); failureTimer = nil
        isWorking = false
        panel?.orderOut(nil)
    }

    private func checkIdle() {
        guard let panel, panel.isVisible, !isWorking else { return }
        if panel.frame.contains(NSEvent.mouseLocation) { idleDeadline = Date().addingTimeInterval(10) }
        else if Date() > idleDeadline { forceHide() }
    }

    func showWorking(_ mode: Mode) {
        isWorking = true
        idleTimer?.invalidate(); idleTimer = nil
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: mode == .fix ? "Fixing…" : "Polishing…")
        label.font = .systemFont(ofSize: 13)
        fill([spinner, label])
    }

    func finishSuccess() { forceHide() }

    func finishFailure(_ reason: String) {
        isWorking = true   // stays put while the message shows
        let label = NSTextField(labelWithString: reason)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .systemRed
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityLabel("Munshi failed: \(reason)")
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        fill([label])
        resizeToFit()
        failureTimer?.invalidate()
        failureTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.forceHide() }
    }

    // MARK: Building

    private func build() -> BarPanel {
        let p = BarPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        fx.material = .menu
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 9
        fx.layer?.masksToBounds = true
        content.orientation = .horizontal
        content.alignment = .centerY
        content.spacing = 6
        content.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        content.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            content.topAnchor.constraint(equalTo: fx.topAnchor),
            content.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        p.contentView = fx
        panel = p
        return p
    }

    private func fill(_ views: [NSView]) {
        for v in content.arrangedSubviews { content.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in views { content.addArrangedSubview(v) }
    }

    private func showButtons() {
        var views: [NSView] = []
        if let img = Self.mark() {
            let iv = NSImageView(image: img)
            iv.setAccessibilityElement(false)
            iv.widthAnchor.constraint(equalToConstant: 16).isActive = true
            iv.heightAnchor.constraint(equalToConstant: 16).isActive = true
            views.append(iv)
        }
        for (mode, label) in [(Mode.fix, "Fix with Munshi"), (Mode.polish, "Polish with Munshi")] {
            let b = NSButton(title: mode.title, target: self, action: #selector(clicked(_:)))
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.tag = mode == .fix ? 0 : 1
            b.setAccessibilityLabel(label)
            views.append(b)
        }
        fill(views)
        panel?.setContentSize(size)
    }

    private func resizeToFit() {
        guard let panel else { return }
        content.layoutSubtreeIfNeeded()
        let w = max(120, content.fittingSize.width)
        var f = panel.frame
        f.size = NSSize(width: w, height: size.height)
        panel.setFrame(f, display: true)
    }

    @objc private func clicked(_ b: NSButton) {
        onChoose?(b.tag == 0 ? .fix : .polish)
    }

    private static func mark() -> NSImage? {
        guard let d = try? Data(contentsOf: Store.bundleResources.appendingPathComponent("MenuBarIcon.png")),
              let img = NSImage(data: d) else { return nil }
        img.isTemplate = true
        return img
    }

    // MARK: Placement

    /// 8 pt below the selection, left-aligned; above if it does not fit; always inside the screen's visible area.
    static func place(size: NSSize, selection: NSRect) -> NSRect {
        let center = NSPoint(x: selection.midX, y: selection.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.first { $0.frame.intersects(selection) }
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: selection.minX, y: selection.minY - 8 - size.height)
        if origin.y < visible.minY { origin.y = selection.maxY + 8 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        return NSRect(origin: origin, size: size)
    }
}
