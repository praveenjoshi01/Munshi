import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Watches (globally, read-only) for text selections in editable fields of other apps and reports them.
final class SelectionWatcher {
    /// Called with a "show" decision: the selection's text, its rectangle in Cocoa coordinates, and the owning app.
    var onShow: ((SelectionContext, NSRect, NSRunningApplication?) -> Void)?
    /// Called when the bar should go away (mouse-down elsewhere, key, app change, scroll, or no usable selection).
    var onHide: (() -> Void)?

    private var monitors: [Any] = []
    private var activationObserver: NSObjectProtocol?
    private var downLocation: NSPoint?
    private var pending: DispatchWorkItem?
    private var manualAXPIDs = Set<pid_t>()

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard !isRunning else { return }
        func add(_ mask: NSEvent.EventTypeMask, _ h: @escaping (NSEvent) -> Void) {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: h) { monitors.append(m) }
        }
        add(.leftMouseDown) { [weak self] e in
            self?.downLocation = NSEvent.mouseLocation
            self?.cancelPending(); self?.onHide?()
        }
        add(.leftMouseUp) { [weak self] e in self?.mouseUp(clickCount: e.clickCount) }
        add(.keyDown) { [weak self] _ in self?.cancelPending(); self?.onHide?() }
        add(.keyUp) { [weak self] e in self?.keyUp(e) }
        add(.scrollWheel) { [weak self] _ in self?.cancelPending(); self?.onHide?() }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancelPending(); self?.onHide?()
        }
    }

    func stop() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        if let o = activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        activationObserver = nil
        cancelPending()
        onHide?()
    }

    private func cancelPending() { pending?.cancel(); pending = nil }

    private func mouseUp(clickCount: Int) {
        let up = NSEvent.mouseLocation
        var dragged = false
        if let d = downLocation { dragged = hypot(up.x - d.x, up.y - d.y) >= 4 }
        downLocation = nil
        guard dragged || clickCount >= 2 else { return }
        schedule(mouse: up)
    }

    private func keyUp(_ e: NSEvent) {
        let selectKeys: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
                                    kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown]
        let flags = e.modifierFlags
        let shiftSelect = flags.contains(.shift) && selectKeys.contains(Int(e.keyCode))
        let selectAll = flags.contains(.command) && Int(e.keyCode) == kVK_ANSI_A
        guard shiftSelect || selectAll else { return }
        schedule(mouse: NSEvent.mouseLocation)
    }

    private func schedule(mouse: NSPoint) {
        cancelPending()
        let item = DispatchWorkItem { [weak self] in self?.evaluate(mouse: mouse) }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    // MARK: Accessibility reads

    private func evaluate(mouse: NSPoint) {
        guard AXIsProcessTrusted() else { onHide?(); return }
        let app = NSWorkspace.shared.frontmostApplication
        if let app { enableManualAccessibilityIfNeeded(app) }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        guard let focused = Self.element(system, kAXFocusedUIElementAttribute) else { onHide?(); return }
        let text = Self.string(focused, kAXSelectedTextAttribute) ?? ""
        let role = Self.string(focused, kAXRoleAttribute)
        let subrole = Self.string(focused, kAXSubroleAttribute)
        let secure = role == "AXSecureTextField" || subrole == "AXSecureTextField"
        var settable = DarwinBoolean(false)
        var editable = AXUIElementIsAttributeSettable(focused, kAXSelectedTextAttribute as CFString, &settable) == .success && settable.boolValue
        if !editable {
            var s2 = DarwinBoolean(false)
            editable = AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &s2) == .success && s2.boolValue
        }
        let ctx = SelectionContext(text: text, secure: secure, editable: editable, appBundleID: app?.bundleIdentifier)
        guard SelectionBar.decide(ctx, enabled: Store.selectionBarEnabled) == .show else { onHide?(); return }
        let rect = Self.selectionRect(focused) ?? NSRect(x: mouse.x, y: mouse.y - 1, width: 1, height: 1)
        onShow?(ctx, rect, app)
    }

    private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }

    /// Selection bounds converted from AX (top-left origin, primary screen) to Cocoa coordinates; nil if unavailable.
    private static func selectionRect(_ el: AXUIElement) -> NSRect? {
        var r: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &r) == .success,
              let r, CFGetTypeID(r) == AXValueGetTypeID() else { return nil }
        var b: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, r, &b) == .success,
              let b, CFGetTypeID(b) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(b as! AXValue, .cgRect, &rect), rect.width > 0, rect.height > 0,
              let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: rect.minX, y: primary.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Electron apps expose text only after AXManualAccessibility is set; once per app. Never AXEnhancedUserInterface.
    private func enableManualAccessibilityIfNeeded(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard !manualAXPIDs.contains(pid), let url = app.bundleURL else { return }
        manualAXPIDs.insert(pid)
        let fw = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path
        guard FileManager.default.fileExists(atPath: fw) else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}
