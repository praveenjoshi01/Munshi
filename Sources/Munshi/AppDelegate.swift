import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var lastError: String?
    private var askedForAccessibility = false
    private let setup = SetupWindowController()
    private var busy = false { didSet { statusItem.button?.title = busy ? "म…" : "म" } }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "म"
        statusItem.button?.toolTip = "Munshi"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Right-click → Services → "Munshi: Fix" / "Munshi: Polish" in any app's text selection.
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        HotKeys.onPress = { [weak self] mode in self?.runOnSelection(mode) }
        HotKeys.register()

        if GoogleAuth.shared.isConfigured, !GoogleAuth.shared.isSignedIn { signIn() }

        // First run: no model yet, so offer to download one (nothing is fetched until the user clicks Download).
        if let catalog = try? Store.loadCatalog(), !catalog.contains(where: Store.isInstalled) {
            setup.show()
        }
    }

    func applicationWillTerminate(_ note: Notification) { Engine.shared.stop() }

    // MARK: Services menu (right-click)

    @objc func fixService(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        serve(pboard, mode: .fix, error: error)
    }

    @objc func polishService(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        serve(pboard, mode: .polish, error: error)
    }

    private func serve(_ pboard: NSPasteboard, mode: Mode, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard allowed() else { error.pointee = "Sign in to Munshi first."; return }
        guard let text = pboard.string(forType: .string) else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try Refiner.refineSync(text, mode: mode)
            pboard.clearContents()
            pboard.setString(result, forType: .string)
            lastError = nil
        } catch let e {
            lastError = e.localizedDescription
            error.pointee = e.localizedDescription as NSString
        }
    }

    // MARK: Keyboard shortcuts and menu items

    private func runOnSelection(_ mode: Mode) {
        guard allowed(), !busy else { return }
        // Ask macOS once per launch; after that, only explain in the menu (no repeated pop-ups).
        guard Selection.isTrusted(prompt: !askedForAccessibility) else {
            askedForAccessibility = true
            lastError = "Shortcuts need Accessibility: System Settings → Privacy & Security → Accessibility. Remove every Munshi entry with −, then add Munshi again."
            NSSound.beep()
            return
        }
        Task { @MainActor in
            let previous = NSPasteboard.general.string(forType: .string)
            guard let text = await Selection.copy(), !text.isEmpty else {
                lastError = "No text was selected."
                NSSound.beep()
                return
            }
            busy = true
            defer { busy = false }
            do {
                let result = try await Refiner.refine(text, mode: mode)
                await Selection.replace(with: result, restoring: previous)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
                NSPasteboard.general.clearContents()
                if let previous { NSPasteboard.general.setString(previous, forType: .string) }
                NSSound.beep()
            }
        }
    }

    /// Sign-in is required whenever this build has a Google client ID.
    private func allowed() -> Bool {
        if !GoogleAuth.shared.isConfigured || GoogleAuth.shared.isSignedIn { return true }
        signIn()
        return false
    }

    @objc private func signIn() {
        GoogleAuth.shared.signIn { [weak self] error in self?.lastError = error?.localizedDescription }
    }

    @objc private func signOut() { GoogleAuth.shared.signOut() }
    @objc private func fixSelection() { runAfterMenuCloses(.fix) }
    @objc private func polishSelection() { runAfterMenuCloses(.polish) }
    @objc private func pickModel(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        do { try Store.setPick(id); lastError = nil } catch { lastError = error.localizedDescription }
    }
    @objc private func showSetup() { setup.show() }

    private func runAfterMenuCloses(_ mode: Mode) {
        // Give focus time to return to the app the user was typing in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.runOnSelection(mode) }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let auth = GoogleAuth.shared
        if auth.isSignedIn {
            menu.addItem(info("Signed in as \(auth.email ?? "")"))
        } else if auth.isConfigured {
            menu.addItem(action("Sign in with Google…", #selector(signIn)))
        } else {
            menu.addItem(info("Development build (sign-in not configured)"))
        }
        menu.addItem(.separator())

        let mods: NSEvent.ModifierFlags = [.control, .option]
        menu.addItem(action("Fix selected text", #selector(fixSelection), key: "f", mods: mods))
        menu.addItem(action("Polish selected text", #selector(polishSelection), key: "p", mods: mods))
        menu.addItem(info("Or right-click a selection → Services"))
        menu.addItem(info(Selection.isTrusted(prompt: false)
            ? "Shortcuts: allowed"
            : "Shortcuts: not allowed by macOS (Accessibility)"))
        menu.addItem(.separator())

        do {
            let statuses = Store.statuses(try Store.loadCatalog())
            let installed = statuses.filter { $0.installed }
            let current = statuses.first(where: { $0.inUse })
            let item = NSMenuItem(title: "Model: \(current?.model.name ?? "none installed")", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for s in installed {
                let mi = action(s.model.name, #selector(pickModel(_:)))
                mi.representedObject = s.model.id
                mi.state = s.inUse ? .on : .off
                sub.addItem(mi)
            }
            if installed.isEmpty { sub.addItem(info("No models installed")) }
            item.submenu = sub
            menu.addItem(item)
        } catch {
            menu.addItem(info("Model: unavailable"))
            menu.addItem(info("⚠︎ \(error.localizedDescription)"))
        }
        menu.addItem(action("Download models…", #selector(showSetup)))
        menu.addItem(info("Runs on this Mac. Your text never leaves it."))
        if let lastError { menu.addItem(info("⚠︎ \(lastError)")) }
        menu.addItem(.separator())

        if auth.isSignedIn { menu.addItem(action("Sign out", #selector(signOut))) }
        menu.addItem(NSMenuItem(title: "Quit Munshi", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String = "",
                        mods: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = self
        return item
    }
}
