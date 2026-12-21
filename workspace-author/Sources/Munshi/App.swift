import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    var busy = false
    var lastError: String?
    var hotKeyRefs: [EventHotKeyRef?] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "म"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        registerHotKeys()
        if let ms = try? Catalog.load(), !ms.contains(where: Catalog.installed),
           ProcessInfo.processInfo.environment["MUNSHI_ENGINE"] == nil {
            SetupWindow.shared.show()
        }
    }

    // MARK: menu
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let auth = Auth.shared
        if auth.required {
            if let e = auth.email {
                menu.addItem(withTitle: "Signed in as \(auth.name ?? e) (\(e))", action: nil, keyEquivalent: "")
            } else {
                menu.addItem(withTitle: "Sign in with Google…", action: #selector(signIn), keyEquivalent: "").target = self
            }
        } else {
            menu.addItem(withTitle: "Development build — no sign-in needed", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        let f = menu.addItem(withTitle: "Fix  (⌃⌥F)", action: #selector(fixFromMenu), keyEquivalent: "")
        f.target = self
        let p = menu.addItem(withTitle: "Polish  (⌃⌥P)", action: #selector(polishFromMenu), keyEquivalent: "")
        p.target = self
        menu.addItem(.separator())
        var current = "none installed"
        let models = (try? Catalog.load()) ?? []
        let inUse = Catalog.inUse(models)
        if let u = inUse { current = u.name }
        let mi = NSMenuItem(title: "Model: \(current)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for m in models where Catalog.installed(m) {
            let s = NSMenuItem(title: m.name, action: #selector(pickModel(_:)), keyEquivalent: "")
            s.target = self
            s.representedObject = m.id
            s.state = m.id == inUse?.id ? .on : .off
            sub.addItem(s)
        }
        if sub.items.isEmpty { sub.addItem(withTitle: "No models installed", action: nil, keyEquivalent: "") }
        mi.submenu = sub
        menu.addItem(mi)
        menu.addItem(withTitle: "Download models…", action: #selector(showSetup), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Runs on this Mac. Your text never leaves it.", action: nil, keyEquivalent: "")
        if let e = lastError { menu.addItem(withTitle: "Last error: \(e)", action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        if auth.required && auth.email != nil {
            menu.addItem(withTitle: "Sign out", action: #selector(signOut), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q").target = self
    }

    @objc func pickModel(_ s: NSMenuItem) { if let id = s.representedObject as? String { try? Settings.setPick(id) } }
    @objc func showSetup() { SetupWindow.shared.show() }
    func applicationWillTerminate(_ n: Notification) { Engine.stop() }
    @objc func signOut() { Auth.shared.signOut() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func signIn() {
        Auth.shared.signIn { [weak self] err in if let err = err { self?.lastError = err } else { self?.lastError = nil } }
    }
    @objc func fixFromMenu() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.shortcut(.fix) } }
    @objc func polishFromMenu() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.shortcut(.polish) } }

    func setBusy(_ b: Bool) {
        DispatchQueue.main.async { self.busy = b; self.item.button?.title = b ? "म…" : "म" }
    }

    /// Shared by services and shortcuts. Blocking.
    func run(_ text: String, mode: Mode) -> String? {
        guard Auth.shared.signedIn else { lastError = "Sign in with Google first"; return nil }
        setBusy(true)
        defer { setBusy(false) }
        do {
            let out = try Engine.refine(text, mode: mode)
            DispatchQueue.main.async { self.lastError = nil }
            return out
        } catch let e as MunshiError {
            DispatchQueue.main.async { self.lastError = e.message }
        } catch {
            DispatchQueue.main.async { self.lastError = error.localizedDescription }
        }
        return nil
    }

    // MARK: Services
    @objc func fixService(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        service(pboard, .fix, error)
    }
    @objc func polishService(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        service(pboard, .polish, error)
    }
    func service(_ pboard: NSPasteboard, _ mode: Mode, _ error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pboard.string(forType: .string) else { error.pointee = "No text selected"; return }
        guard let out = run(text, mode: mode) else { error.pointee = (lastError ?? "Munshi failed") as NSString; return }
        pboard.clearContents()
        pboard.setString(out, forType: .string)
    }

    // MARK: Hotkeys
    func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, ud in
            var hk = EventHotKeyID()
            GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let d = Unmanaged<AppDelegate>.fromOpaque(ud!).takeUnretainedValue()
            DispatchQueue.main.async { d.shortcut(hk.id == 1 ? .fix : .polish) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let mods = UInt32(controlKey | optionKey)
        for (id, key) in [(UInt32(1), kVK_ANSI_F), (UInt32(2), kVK_ANSI_P)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x4D554E53), id: id),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeyRefs.append(ref)
        }
    }

    func key(_ code: Int, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    func shortcut(_ mode: Mode) {
        guard !busy else { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opts) else { lastError = "Accessibility permission needed"; return }
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        let marker = pb.changeCount
        key(kVK_ANSI_C, flags: .maskCommand)
        busy = true
        DispatchQueue.global().async {
            var waited = 0
            while pb.changeCount == marker && waited < 30 { usleep(20_000); waited += 1 }
            let copied: String? = pb.changeCount != marker ? pb.string(forType: .string) : nil
            guard let text = copied, !text.isEmpty else {
                DispatchQueue.main.async { self.busy = false; self.lastError = "No text selected" }
                return
            }
            let out = self.run(text, mode: mode)
            DispatchQueue.main.async {
                self.busy = false
                if let out = out {
                    pb.clearContents(); pb.setString(out, forType: .string)
                    self.key(kVK_ANSI_V, flags: .maskCommand)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    pb.clearContents()
                    if let p = previous { pb.setString(p, forType: .string) }
                }
            }
        }
    }
}
