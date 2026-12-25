import Foundation
import AppKit
import ApplicationServices
import MunshiCore

/// A button that reacts to the very first click even though the panel never becomes key.
private final class BarButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What Accessibility says about the focused selection.
struct SelectionInfo {
    var text: String
    var secure: Bool
    var editable: Bool
    var app: String?
    var pid: pid_t
    var rect: NSRect?   // Cocoa coordinates
}

enum AX {
    static func readSelection() -> SelectionInfo? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef = focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return nil }
        let el = focusedRef as! AXUIElement
        var textRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &textRef) == .success,
              let text = textRef as? String else { return nil }

        func string(_ attr: String) -> String? {
            var r: CFTypeRef?
            return AXUIElementCopyAttributeValue(el, attr as CFString, &r) == .success ? r as? String : nil
        }
        let secure = string(kAXRoleAttribute) == "AXSecureTextField" || string(kAXSubroleAttribute) == "AXSecureTextField"
        var settable = DarwinBoolean(false)
        var editable = false
        for attr in [kAXSelectedTextAttribute, kAXValueAttribute] {
            if AXUIElementIsAttributeSettable(el, attr as CFString, &settable) == .success, settable.boolValue { editable = true; break }
        }
        return SelectionInfo(text: text, secure: secure, editable: editable, app: front.bundleIdentifier,
                             pid: front.processIdentifier, rect: bounds(of: el))
    }

    private static func bounds(of el: AXUIElement) -> NSRect? {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef = rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         rangeRef, &boundsRef) == .success,
              let boundsRef = boundsRef, CFGetTypeID(boundsRef) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(boundsRef as! AXValue, .cgRect, &r), r.width > 0 || r.height > 0 else { return nil }
        // AX uses a top-left origin on the primary screen; Cocoa uses bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.origin.x, y: primaryHeight - r.origin.y - r.height, width: r.width, height: r.height)
    }
}

/// Watches for selections in the front app and shows the floating Fix/Polish bar.
final class SelectionBarController: NSObject {
    // Hooks into the app.
    var isReady: () -> Bool = { false }                         // model installed
    var gate: () -> String? = { nil }                           // sign-in problem
    var refine: (String, Mode, @escaping (Result<String, Error>) -> Void) -> Void = { _, _, _ in }
    var paste: (String) -> Void = { _ in }
    var reportError: (String) -> Void = { _ in }

    private var panel: BarPanel!
    private let fixButton = BarButton(title: "Fix", target: nil, action: nil)
    private let polishButton = BarButton(title: "Polish", target: nil, action: nil)
    private let message = NSTextField(labelWithString: "")
    private var monitors: [Any] = []
    private var watchTimer: Timer?
    private var hideTimer: Timer?
    private var pendingCheck: DispatchWorkItem?
    private var current: SelectionInfo?
    private var shownAt = Date()
    private var lastInside = Date()
    private var busy = false
    private var mouseDownPoint = NSPoint.zero

    override init() {
        super.init()
        buildPanel()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Monitors can only see other apps' events once Accessibility is allowed: look again every 2 s.
        watchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.syncMonitors() }
        syncMonitors()
    }

    // MARK: panel

    private func buildPanel() {
        let p = BarPanel(contentRect: NSRect(x: 0, y: 0, width: 140, height: 30),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.hasShadow = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let fx = NSVisualEffectView(frame: p.contentRect(forFrameRect: p.frame))
        fx.material = .hudWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 8
        fx.layer?.masksToBounds = true
        for b in [fixButton, polishButton] {
            b.bezelStyle = .recessed
            b.isBordered = true
            b.controlSize = .small
            b.target = self
        }
        fixButton.action = #selector(fixClicked)
        polishButton.action = #selector(polishClicked)
        message.font = .systemFont(ofSize: 12)
        message.alignment = .center
        message.isHidden = true
        let stack = NSStackView(views: [fixButton, polishButton, message])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor), stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            stack.topAnchor.constraint(equalTo: fx.topAnchor), stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        p.contentView = fx
        panel = p
    }

    private func resize() {
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? NSSize(width: 140, height: 30)
        panel.setContentSize(NSSize(width: max(size.width, 60), height: max(size.height, 30)))
    }

    private func setMode(buttons: Bool, text: String?) {
        fixButton.isHidden = !buttons
        polishButton.isHidden = !buttons
        message.isHidden = text == nil
        message.stringValue = text ?? ""
        resize()
    }

    // MARK: monitoring

    var isOn: Bool { Env.store.selectionBarEnabled() }

    func settingChanged() { if !isOn { hide() } }

    private func syncMonitors() {
        if AXIsProcessTrusted() && monitors.isEmpty {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .keyDown, .scrollWheel]
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e) }) {
                monitors.append(m)
            }
        } else if !AXIsProcessTrusted(), !monitors.isEmpty {
            monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        }
    }

    private func handle(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            mouseDownPoint = NSEvent.mouseLocation
            hide()
        case .leftMouseUp:
            let up = NSEvent.mouseLocation
            let dragged = hypot(up.x - mouseDownPoint.x, up.y - mouseDownPoint.y) > 3
            if e.clickCount >= 2 || dragged { scheduleCheck(after: 0.2) }
        case .keyDown:
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let shiftSel = f.contains(.shift) && AppDelegateKeys.selection.contains(e.keyCode)
            let selectAll = f.contains(.command) && e.keyCode == 0
            if shiftSel || selectAll { scheduleCheck(after: 0.2) } else { hide() }
        case .scrollWheel:
            hide()
        default: break
        }
    }

    @objc private func appChanged() { hide() }

    private func scheduleCheck(after delay: TimeInterval) {
        pendingCheck?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.evaluate() }
        pendingCheck = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func evaluate() {
        guard !busy else { return }
        guard AXIsProcessTrusted(), isReady(), let info = AX.readSelection() else { hide(); return }
        let d = BarDecision.decide(text: info.text, secure: info.secure, editable: info.editable,
                                   app: info.app, enabled: isOn)
        if d == .show { show(info) } else { hide() }
    }

    // MARK: show / hide

    private func show(_ info: SelectionInfo) {
        current = info
        setMode(buttons: true, text: nil)
        place(near: info.rect)
        shownAt = Date(); lastInside = Date()
        panel.orderFrontRegardless()
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, !self.busy else { return }
            if self.panel.frame.contains(NSEvent.mouseLocation) { self.lastInside = Date() }
            if Date().timeIntervalSince(self.lastInside) > 10 { self.hide() }
        }
    }

    func hide() {
        pendingCheck?.cancel()
        hideTimer?.invalidate(); hideTimer = nil
        busy = false
        current = nil
        panel.orderOut(nil)
    }

    private func place(near rect: NSRect?) {
        let size = panel.frame.size
        let mouse = NSEvent.mouseLocation
        var origin: NSPoint
        let anchor: NSRect
        if let r = rect, r.width > 0 || r.height > 0 {
            anchor = r
            origin = NSPoint(x: r.minX, y: r.minY - size.height - 4)       // just below, left-aligned
        } else {
            anchor = NSRect(origin: mouse, size: .zero)
            origin = NSPoint(x: mouse.x + 8, y: mouse.y - size.height - 12)
        }
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
            ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            if origin.y < vf.minY { origin.y = anchor.maxY + 4 }              // no room below: above
            origin.x = min(max(origin.x, vf.minX), vf.maxX - size.width)
            origin.y = min(max(origin.y, vf.minY), vf.maxY - size.height)
        }
        panel.setFrameOrigin(origin)
    }

    // MARK: using it

    @objc private func fixClicked() { run(.fix) }
    @objc private func polishClicked() { run(.polish) }

    private func run(_ mode: Mode) {
        guard !busy, let info = current else { return }
        if let g = gate() { fail(g); return }
        busy = true
        setMode(buttons: false, text: mode == .fix ? "Fixing…" : "Polishing…")
        place(near: info.rect)
        refine(info.text, mode) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let out):
                let sameApp = NSWorkspace.shared.frontmostApplication?.processIdentifier == info.pid
                self.hide()
                if sameApp { self.paste(out) }
            case .failure(let e):
                self.fail(e.localizedDescription)
            }
        }
    }

    private func fail(_ reason: String) {
        busy = false
        NSSound.beep()
        reportError(reason)
        let short = reason.count > 60 ? String(reason.prefix(60)) + "…" : reason
        setMode(buttons: false, text: short)
        if let r = current?.rect { place(near: r) }
        busy = true   // ignore clicks while the reason shows
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, self.busy else { return }
            self.hide()
        }
    }
}

enum AppDelegateKeys {
    static let selection: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121]
}
