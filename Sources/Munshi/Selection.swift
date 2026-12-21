import AppKit
import Carbon.HIToolbox

/// Reads and replaces the selected text in whatever app is in front, for the keyboard shortcuts.
/// Needs the Accessibility permission (the right-click Services route does not).
enum Selection {
    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Copies the current selection and returns it, or nil when nothing is selected.
    static func copy() async -> String? {
        await waitForModifiersReleased()
        let board = NSPasteboard.general
        let before = board.changeCount
        press(kVK_ANSI_C)
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if board.changeCount != before { return board.string(forType: .string) }
        }
        return nil
    }

    /// Pastes `text` over the selection, then puts the previous clipboard text back.
    static func replace(with text: String, restoring previous: String?) async {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        await waitForModifiersReleased()
        press(kVK_ANSI_V)
        try? await Task.sleep(nanoseconds: 400_000_000)
        board.clearContents()
        if let previous { board.setString(previous, forType: .string) }
    }

    private static func press(_ key: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    /// The shortcut's own ⌃⌥ keys would turn ⌘C into ⌃⌥⌘C, so wait until they are let go.
    private static func waitForModifiersReleased() async {
        let held: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        for _ in 0..<50 {
            if CGEventSource.flagsState(.combinedSessionState).intersection(held).isEmpty { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
