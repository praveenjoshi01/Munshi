import Foundation
import AppKit
import Carbon.HIToolbox
import ApplicationServices
import MunshiCore

final class ServiceProvider: NSObject {
    unowned let app: AppDelegate
    init(app: AppDelegate) { self.app = app }

    @objc func fixService(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        app.handleService(.fix, pboard, error)
    }
    @objc func polishService(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        app.handleService(.polish, pboard, error)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let signIn = SignIn(clientID: Env.googleClientID)
    private let setup = SetupWindowController()
    private let info = InfoWindowController()
    private let permission = PermissionWindowController()
    private var bar: SelectionBarController!
    private var permissionShown = false
    private var serviceProvider: ServiceProvider?
    private var lastError: String?
    private var working = 0
    private var promptedForAccessibility = false
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private let refineQueue = DispatchQueue(label: "app.munshi.refine")
    private static let showNotification = Notification.Name("app.munshi.mac.show")

    // MARK: launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy never starts: ask the running one to show its window, then leave.
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: "app.munshi.mac").filter { $0.processIdentifier != me }
        if !others.isEmpty {
            DistributedNotificationCenter.default().postNotificationName(AppDelegate.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
            exit(0)
        }
        DistributedNotificationCenter.default().addObserver(forName: AppDelegate.showNotification, object: nil, queue: .main) { [weak self] _ in
            self?.showInfo()
        }

        setupStatusItem()
        setup.onModelsChanged = { [weak self] in self?.lastError = nil }
        info.openSetup = { [weak self] in self?.setup.show() }
        info.quit = { NSApp.terminate(nil) }
        info.shortcutsAllowed = { AXIsProcessTrusted() }

        serviceProvider = ServiceProvider(app: self)
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()
        registerHotKeys()

        bar = SelectionBarController()
        bar.isReady = { [weak self] in self?.anyModelInstalled() ?? false }
        bar.gate = { [weak self] in self?.gate() }
        bar.refine = { [weak self] text, mode, done in self?.refine(text, mode: mode, completion: done) }
        bar.paste = { [weak self] text in self?.pasteReplacing(text) }
        bar.reportError = { [weak self] msg in self?.lastError = msg }

        // First run, one thing at a time: sign-in, then setup.
        if signIn.isRequired && signIn.account == nil {
            startSignIn { [weak self] in self?.openSetupIfNoModel() }
        } else {
            openSetupIfNoModel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showInfo()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        EngineManager.shared.stop()
    }

    private func showInfo() { info.show() }

    private func anyModelInstalled() -> Bool {
        guard let c = try? Env.loadCatalog() else { return false }
        return c.models.contains(where: Env.store.isInstalled)
    }

    /// First-run steps 2 and 3: setup window, and when it is over, the permission window.
    private func openSetupIfNoModel() {
        do {
            let c = try Env.loadCatalog()
            if !c.models.contains(where: Env.store.isInstalled) {
                setup.onClose = { [weak self] in
                    self?.setup.onClose = {}
                    DispatchQueue.main.async { self?.openPermissionIfNeeded() }
                }
                setup.show()
                return
            }
        } catch {
            lastError = error.localizedDescription
        }
        openPermissionIfNeeded()
    }

    private func openPermissionIfNeeded() {
        guard !permissionShown, anyModelInstalled(), !AXIsProcessTrusted() else { return }
        permissionShown = true
        permission.show()
    }

    // MARK: status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let res = Env.resourcesDirectory
        let image = NSImage(size: NSSize(width: 18, height: 18))
        for (name, _) in [("MenuBarIcon.png", 1), ("MenuBarIcon@2x.png", 2)] {
            if let data = try? Data(contentsOf: res.appendingPathComponent(name)),
               let rep = NSBitmapImageRep(data: data) {
                rep.size = NSSize(width: 18, height: 18)
                image.addRepresentation(rep)
            }
        }
        image.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageOnly
        updateStatusLook()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateStatusLook() {
        let text = working > 0 ? "Munshi (working…)" : "Munshi"
        statusItem.button?.toolTip = text
        statusItem.button?.setAccessibilityLabel(text)
        statusItem.button?.alphaValue = working > 0 ? 0.4 : 1.0
        statusItem.button?.title = ""
    }

    private func beginWork() { working += 1; updateStatusLook() }
    private func endWork() { working = max(0, working - 1); updateStatusLook() }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        menu.removeAllItems()
        menu.autoenablesItems = false

        func plain(_ title: String, enabled: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.isEnabled = enabled; return i
        }

        // sign-in state
        if !signIn.isRequired {
            menu.addItem(plain("Sign-in not needed (development build)"))
        } else if let a = signIn.account {
            menu.addItem(plain("Signed in as \(a.email)"))
        } else {
            let i = NSMenuItem(title: "Not signed in — Sign in with Google…", action: #selector(signInClicked), keyEquivalent: "")
            i.target = self
            menu.addItem(i)
        }
        menu.addItem(.separator())

        // actions
        let fix = NSMenuItem(title: "Fix selected text", action: #selector(fixClicked), keyEquivalent: "f")
        fix.keyEquivalentModifierMask = [.control, .option]; fix.target = self; fix.isEnabled = true
        let pol = NSMenuItem(title: "Polish selected text", action: #selector(polishClicked), keyEquivalent: "p")
        pol.keyEquivalentModifierMask = [.control, .option]; pol.target = self; pol.isEnabled = true
        menu.addItem(fix); menu.addItem(pol)
        menu.addItem(plain("Right-click → Services also works"))
        menu.addItem(.separator())

        let barItem = NSMenuItem(title: "Show Fix/Polish bar on selected text", action: #selector(toggleBar), keyEquivalent: "")
        barItem.target = self; barItem.isEnabled = true
        barItem.state = Env.store.selectionBarEnabled() ? .on : .off
        menu.addItem(barItem)

        // shortcut permission
        let allowed = AXIsProcessTrusted()
        menu.addItem(plain(allowed ? "Shortcuts: allowed" : "Shortcuts: not allowed by macOS (Accessibility)"))
        if !allowed {
            let i = NSMenuItem(title: "Open Accessibility Settings…", action: #selector(openAccessibility), keyEquivalent: "")
            i.target = self; i.isEnabled = true
            menu.addItem(i)
        }
        menu.addItem(.separator())

        // model in use
        let catalog = try? Env.loadCatalog()
        let current = catalog.flatMap { Env.inUse($0) }
        let modelItem = NSMenuItem(title: "Model: \(current?.name ?? "none installed")", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let installed = catalog?.models.filter(Env.store.isInstalled) ?? []
        if installed.isEmpty {
            let i = NSMenuItem(title: "No models installed", action: nil, keyEquivalent: ""); i.isEnabled = false; sub.addItem(i)
        }
        for m in installed {
            let i = NSMenuItem(title: m.name, action: #selector(pickModel(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = m.id; i.isEnabled = true
            i.state = m.id == current?.id ? .on : .off
            sub.addItem(i)
        }
        modelItem.submenu = sub
        modelItem.isEnabled = true
        menu.addItem(modelItem)
        let dl = NSMenuItem(title: "Download models…", action: #selector(openSetup), keyEquivalent: "")
        dl.target = self; dl.isEnabled = true
        menu.addItem(dl)
        menu.addItem(.separator())

        menu.addItem(plain("Runs on this Mac. Your text never leaves it."))
        if let e = lastError {
            menu.addItem(plain("Last error: " + (e.count > 90 ? String(e.prefix(90)) + "…" : e)))
        }
        menu.addItem(.separator())
        if signIn.isRequired && signIn.account != nil {
            let i = NSMenuItem(title: "Sign out", action: #selector(signOutClicked), keyEquivalent: "")
            i.target = self; i.isEnabled = true
            menu.addItem(i)
        }
        let q = NSMenuItem(title: "Quit Munshi", action: #selector(quit), keyEquivalent: "q")
        q.target = self; q.isEnabled = true
        menu.addItem(q)
    }

    @objc private func toggleBar() {
        do { try Env.store.setSelectionBar(!Env.store.selectionBarEnabled()) } catch { lastError = "Could not save the setting." }
        bar.settingChanged()
    }

    @objc private func fixClicked() { runShortcut(.fix) }
    @objc private func polishClicked() { runShortcut(.polish) }
    @objc private func openSetup() { setup.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func signOutClicked() { signIn.signOut() }
    @objc private func signInClicked() { startSignIn {} }

    @objc private func openAccessibility() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    @objc private func pickModel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        do { try Env.store.setPickedModel(id) } catch { lastError = "Could not save the model choice." }
    }

    private func startSignIn(then: @escaping () -> Void) {
        signIn.start { [weak self] result in
            if case .failure(let e) = result { self?.lastError = "Sign-in: " + e.localizedDescription }
            then()
        }
    }

    // MARK: refine (shared)

    func gate() -> String? {
        if !signIn.isSatisfied {
            startSignIn {}
            return "Sign in with Google first."
        }
        return nil
    }

    /// Runs on a background queue; completion on the main queue.
    func refine(_ text: String, mode: Mode, completion: @escaping (Result<String, Error>) -> Void) {
        beginWork()
        refineQueue.async {
            let r = Result { try Refiner.refine(text, mode: mode) }
            DispatchQueue.main.async { self.endWork(); completion(r) }
        }
    }

    // MARK: Services

    func handleService(_ mode: Mode, _ pboard: NSPasteboard, _ error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if let g = gate() { lastError = g; error.pointee = g as NSString; return }
        guard let text = pboard.string(forType: .string) else {
            error.pointee = "No text was selected." as NSString; return
        }
        var outcome: Result<String, Error>?
        refine(text, mode: mode) { outcome = $0 }
        while outcome == nil { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
        switch outcome! {
        case .success(let s):
            lastError = nil
            pboard.clearContents()
            pboard.setString(s, forType: .string)
        case .failure(let e):
            lastError = e.localizedDescription
            error.pointee = e.localizedDescription as NSString
        }
    }

    // MARK: Global shortcuts

    private func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event = event, let userData = userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let app = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { app.runShortcut(id.id == 1 ? .fix : .polish) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let mods = UInt32(controlKey | optionKey)
        for (code, id) in [(kVK_ANSI_F, UInt32(1)), (kVK_ANSI_P, UInt32(2))] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), mods, EventHotKeyID(signature: OSType(0x4D554E53), id: id),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeyRefs.append(ref)
        }
    }

    private var shortcutBusy = false

    func runShortcut(_ mode: Mode) {
        if shortcutBusy { NSSound.beep(); return }
        if let g = gate() { lastError = g; NSSound.beep(); return }

        guard AXIsProcessTrusted() else {
            if !promptedForAccessibility {
                promptedForAccessibility = true
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            } else {
                NSSound.beep()
                lastError = "Shortcuts need the Accessibility permission. Allow Munshi in System Settings → Privacy & Security → Accessibility, or use right-click → Services."
            }
            return
        }

        shortcutBusy = true
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        let startCount = pb.changeCount

        func restore() {
            pb.clearContents()
            if let p = previous { pb.setString(p, forType: .string) }
        }
        func finishBusy() { shortcutBusy = false }

        // Let the user's fingers come off the shortcut, then copy.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            AppDelegate.postKey(CGKeyCode(kVK_ANSI_C))
            var waited = 0.0
            func poll() {
                if pb.changeCount != startCount, let text = pb.string(forType: .string), !text.isEmpty {
                    refine(text, mode: mode) { [self] result in
                        switch result {
                        case .success(let out):
                            lastError = nil
                            pb.clearContents()
                            pb.setString(out, forType: .string)
                            AppDelegate.postKey(CGKeyCode(kVK_ANSI_V))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { restore(); finishBusy() }
                        case .failure(let e):
                            lastError = e.localizedDescription
                            NSSound.beep()
                            restore(); finishBusy()
                        }
                    }
                } else if waited < 1.0 {
                    waited += 0.05
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll() }
                } else {
                    lastError = "Nothing was selected."
                    NSSound.beep()
                    restore(); finishBusy()
                }
            }
            poll()
        }
    }

    /// Replace the selection in the front app by pasting, then restore the previous clipboard text.
    func pasteReplacing(_ text: String) {
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        AppDelegate.postKey(CGKeyCode(kVK_ANSI_V))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            pb.clearContents()
            if let p = previous { pb.setString(p, forType: .string) }
        }
    }

    private static func postKey(_ key: CGKeyCode) {
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }
}
