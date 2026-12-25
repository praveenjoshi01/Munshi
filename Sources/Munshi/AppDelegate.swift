import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var lastError: String?
    private var askedForAccessibility = false
    private let setup = SetupWindowController()
    private let about = AboutWindowController()
    private let accessibility = AccessibilityWindowController()
    private let watcher = SelectionWatcher()
    private let bar = FloatingBar()
    private var watcherPoll: Timer?
    private var shownAccessibilityOnboarding = false
    private var busy = false { didSet { updateStatusLook() } }

    private func updateStatusLook() {
        let label = busy ? "Munshi (working…)" : "Munshi"
        guard let button = statusItem.button else { return }
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.alphaValue = busy ? 0.4 : 1.0
    }

    private static func menuBarImage() -> NSImage? {
        let dir = Store.bundleResources
        guard let rep1 = NSBitmapImageRep(data: (try? Data(contentsOf: dir.appendingPathComponent("MenuBarIcon.png"))) ?? Data())
        else { return nil }
        let image = NSImage(size: NSSize(width: 18, height: 18))
        image.addRepresentation(rep1)
        if let d2 = try? Data(contentsOf: dir.appendingPathComponent("MenuBarIcon@2x.png")),
           let rep2 = NSBitmapImageRep(data: d2) {
            rep2.size = NSSize(width: 18, height: 18)
            image.addRepresentation(rep2)
        }
        rep1.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = ""
        statusItem.button?.image = Self.menuBarImage()
        statusItem.button?.imagePosition = .imageOnly
        updateStatusLook()
        setup.onChange = { [weak self] in self?.about.refresh(); self?.refreshWatcher() }
        setup.onClose = { [weak self] in self?.maybeShowAccessibilityOnboarding() }
        watcher.onShow = { [weak self] ctx, rect, app in self?.barSelectionText = ctx.text; self?.bar.show(near: rect, owner: app) }
        watcher.onHide = { [weak self] in self?.bar.hide() }
        bar.onChoose = { [weak self] mode in self?.runFromBar(mode) }
        about.onDownload = { [weak self] in self?.setup.show() }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Right-click → Services → "Munshi: Fix" / "Munshi: Polish" in any app's text selection.
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        HotKeys.onPress = { [weak self] mode in self?.runOnSelection(mode) }
        HotKeys.register()

        // First run, one thing at a time: sign-in first, then (if no model is installed) the setup window.
        refreshWatcher()
        watcherPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshWatcher() }
        if GoogleAuth.shared.isConfigured, !GoogleAuth.shared.isSignedIn {
            GoogleAuth.shared.signIn { [weak self] error in
                self?.lastError = error?.localizedDescription
                self?.showSetupIfNoModel()
            }
        } else {
            showSetupIfNoModel()
        }
    }

    /// Nothing is fetched until the user clicks Download in the window.
    private func showSetupIfNoModel() {
        if let catalog = try? Store.loadCatalog(), !catalog.contains(where: Store.isInstalled) {
            setup.show()   // the accessibility step follows when this window closes with a model installed
        } else {
            maybeShowAccessibilityOnboarding()
        }
    }

    private var modelInstalled: Bool {
        (try? Store.loadCatalog())?.contains(where: Store.isInstalled) ?? false
    }

    /// Third first-run step: once per launch, only with a model installed and Accessibility missing.
    private func maybeShowAccessibilityOnboarding() {
        guard !shownAccessibilityOnboarding, modelInstalled, !AXIsProcessTrusted() else { return }
        shownAccessibilityOnboarding = true
        accessibility.show()
    }

    // MARK: Floating bar

    /// Runs the watcher only when the setting is on, a model is installed and Accessibility is granted.
    /// The poll never prompts (AXIsProcessTrusted without options).
    private func refreshWatcher() {
        let want = Store.selectionBarEnabled && modelInstalled && AXIsProcessTrusted()
        if want, !watcher.isRunning { watcher.start() }
        else if !want, watcher.isRunning { watcher.stop() }
    }

    private func runFromBar(_ mode: Mode) {
        guard !busy, !bar.isWorking else { return }
        guard allowed() else { bar.hide(); return }
        let owner = bar.ownerBundleID
        let ownerPID = bar.ownerPID
        // The panel is non-activating, so the other app should still be in front. Verify.
        func ownerStillFront() -> Bool {
            let front = NSWorkspace.shared.frontmostApplication
            return front?.processIdentifier == ownerPID && front?.bundleIdentifier == owner
        }
        guard ownerStillFront(), let text = barSelectionText else {
            failBar("Selection changed")
            return
        }
        bar.showWorking(mode)
        busy = true
        Task { @MainActor in
            defer { busy = false }
            let previous = NSPasteboard.general.string(forType: .string)
            do {
                let result = try await Refiner.refine(text, mode: mode)
                guard ownerStillFront() else { throw MunshiError("The app in front changed.") }
                await Selection.replace(with: result, restoring: previous)
                lastError = nil
                bar.finishSuccess()
            } catch {
                lastError = error.localizedDescription
                failBar(Self.shortReason(error))
            }
        }
    }

    /// The selection's text as read when the bar appeared (any change hides the bar first).
    private var barSelectionText: String?

    private func failBar(_ reason: String) {
        NSSound.beep()
        if reason == "Selection changed" { lastError = "The selection changed before Munshi could refine it." }
        bar.finishFailure(reason)
    }

    private static func shortReason(_ e: Error) -> String {
        let m = e.localizedDescription
        if m.hasPrefix("No model") { return "No model installed" }
        return m.count > 40 ? "Couldn't refine this text" : m
    }

    /// Munshi opened again while running (Applications, `open`): show the "Munshi" window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        about.show()
        return false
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
    @objc private func toggleBar() {
        do { try Store.setSelectionBar(!Store.selectionBarEnabled); lastError = nil } catch { lastError = error.localizedDescription }
        refreshWatcher()
    }
    @objc private func showSetup() { setup.show() }
    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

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
        let barItem = action("Show Fix/Polish bar on selected text", #selector(toggleBar))
        barItem.state = Store.selectionBarEnabled ? .on : .off
        menu.addItem(barItem)
        if Selection.isTrusted(prompt: false) {
            menu.addItem(info("Shortcuts: allowed"))
        } else {
            menu.addItem(info("Shortcuts: not allowed by macOS (Accessibility)"))
            menu.addItem(action("Open Accessibility Settings…", #selector(openAccessibilitySettings)))
        }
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

/// The window shown when Munshi is opened again while it is running.
final class AboutWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let modelLine = NSTextField(labelWithString: "")
    private let shortcutLine = NSTextField(labelWithString: "")
    private let barLine = NSTextField(labelWithString: "")
    var onDownload: (() -> Void)?

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func refresh() {
        guard window != nil else { return }
        let name = (try? Store.loadCatalog()).flatMap { Store.modelInUse(in: $0, ram: Store.ramGB)?.name }
        modelLine.stringValue = "Model in use: \(name ?? "none installed")"
        shortcutLine.stringValue = Selection.isTrusted(prompt: false)
            ? "Shortcuts: allowed"
            : "Shortcuts: not allowed by macOS (Accessibility)"
        barLine.stringValue = "Fix/Polish bar on selected text: \(Store.selectionBarEnabled ? "on" : "off")"
            + (Selection.isTrusted(prompt: false) ? "" : " (needs Accessibility)")
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 220),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Munshi"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        let hint = NSTextField(wrappingLabelWithString:
            "Munshi lives in the menu bar. If the menu bar is full, its mark may be hidden by the notch.")
        hint.preferredMaxLayoutWidth = 400
        let download = NSButton(title: "Download models…", target: self, action: #selector(download))
        let quit = NSButton(title: "Quit Munshi", target: self, action: #selector(quit))
        let row = NSStackView(views: [download, quit])
        row.spacing = 8
        for v in [modelLine, shortcutLine, barLine, hint, row] as [NSView] { stack.addArrangedSubview(v) }
        w.contentView = stack
        w.setContentSize(stack.fittingSize)
        window = w
    }

    @objc private func download() { onDownload?() }
    @objc private func quit() { NSApp.terminate(nil) }
    func windowWillClose(_ notification: Notification) { window = nil }
}
