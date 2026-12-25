import AppKit

/// Explains why Munshi needs Accessibility and waits for the user to grant it.
final class AccessibilityWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var timer: Timer?
    private let message = NSTextField(wrappingLabelWithString: "")
    private let steps = NSTextField(wrappingLabelWithString: "")
    private let open = NSButton(title: "Open Accessibility Settings", target: nil, action: nil)
    private let later = NSButton(title: "Later", target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    var onClose: (() -> Void)?

    func show() {
        if window == nil { build() }
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func refresh() {
        let ok = AXIsProcessTrusted()
        message.stringValue = ok
            ? "Munshi is allowed. Select some text to try it."
            : "Munshi needs the Accessibility permission to show the Fix/Polish bar next to selected text and to run the ⌃⌥F and ⌃⌥P shortcuts. Your text never leaves this Mac."
        steps.isHidden = ok
        open.isHidden = ok
        later.isHidden = ok
        done.isHidden = !ok
        if let w = window, let v = w.contentView { w.setContentSize(v.fittingSize) }
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 240),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Turn on Munshi in Accessibility"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        steps.stringValue = "1. Click Open Accessibility Settings.\n2. Switch on Munshi in the list (use + to add it if it is missing).\nThis window updates by itself once it is on."
        open.target = self; open.action = #selector(openSettings)
        later.target = self; later.action = #selector(close)
        done.target = self; done.action = #selector(close)
        done.keyEquivalent = "\r"
        let row = NSStackView(views: [open, later, done])
        row.spacing = 8
        let stack = NSStackView(views: [message, steps, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        message.preferredMaxLayoutWidth = 420
        steps.preferredMaxLayoutWidth = 420
        w.contentView = stack
        w.setContentSize(stack.fittingSize)
        window = w
    }

    @objc private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate(); timer = nil
        window = nil
        onClose?()
    }
}
