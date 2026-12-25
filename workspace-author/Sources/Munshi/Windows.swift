import Foundation
import AppKit
import ApplicationServices
import MunshiCore

private func label(_ s: String, size: CGFloat = 13, bold: Bool = false, color: NSColor = .labelColor) -> NSTextField {
    let t = NSTextField(wrappingLabelWithString: s)
    t.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    t.textColor = color
    t.isSelectable = false
    return t
}

private func stack(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .vertical
    s.alignment = .leading
    s.spacing = spacing
    s.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    return s
}

private func makeWindow(title: String, content: NSView, width: CGFloat) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 300),
                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
    w.title = title
    w.isReleasedWhenClosed = false
    content.translatesAutoresizingMaskIntoConstraints = false
    w.contentView = NSView()
    w.contentView!.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: w.contentView!.leadingAnchor),
        content.trailingAnchor.constraint(equalTo: w.contentView!.trailingAnchor),
        content.topAnchor.constraint(equalTo: w.contentView!.topAnchor),
        content.bottomAnchor.constraint(equalTo: w.contentView!.bottomAnchor),
        content.widthAnchor.constraint(equalToConstant: width),
    ])
    w.center()
    return w
}

func present(_ w: NSWindow) {
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    w.orderFrontRegardless()
}

// MARK: - Setup window

final class SetupWindowController: NSObject {
    private var window: NSWindow!
    private var rowsStack = NSStackView()
    private let note = label("", size: 12, color: .secondaryLabelColor)
    private let progress = NSProgressIndicator()
    private let progressLabel = label("", size: 12, color: .secondaryLabelColor)
    private let status = label("")
    private let downloadButton = NSButton(title: "Download", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)

    private var catalog: Catalog?
    private var buttons: [String: NSButton] = [:]
    private var selectedID: String?
    private var download: ModelDownload?
    private var downloading = false
    private var installedMessage = false
    var onModelsChanged: () -> Void = {}
    private(set) var isOpen = false
    /// Called once each time the window closes.
    var onClose: () -> Void = {}

    override init() {
        super.init()
        let title = label("Choose a model for Munshi", size: 15, bold: true)
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 8
        progress.isIndeterminate = false
        progress.minValue = 0; progress.maxValue = 100
        progress.isHidden = true
        progress.widthAnchor.constraint(equalToConstant: 460).isActive = true
        progressLabel.isHidden = true
        downloadButton.target = self; downloadButton.action = #selector(startDownload)
        downloadButton.keyEquivalent = "\r"
        cancelButton.target = self; cancelButton.action = #selector(cancelDownload)
        cancelButton.isHidden = true
        doneButton.target = self; doneButton.action = #selector(done)
        doneButton.isHidden = true
        let bar = NSStackView(views: [downloadButton, cancelButton, doneButton])
        bar.orientation = .horizontal; bar.spacing = 8
        note.preferredMaxLayoutWidth = 460
        status.preferredMaxLayoutWidth = 460
        let content = stack([title, rowsStack, note, progress, progressLabel, status, bar])
        window = makeWindow(title: "Munshi Setup", content: content, width: 500)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            self?.isOpen = false
            self?.onClose()
        }
    }

    func show() {
        if !downloading {
            installedMessage = false; status.stringValue = ""; doneButton.isHidden = true
            selectedID = nil   // the recommended model is selected whenever the window opens
        }
        reload()
        isOpen = true
        present(window)
    }

    private func reload() {
        let store = Env.store, ram = Env.ramGB
        do { catalog = try Env.loadCatalog() } catch {
            catalog = nil
            status.stringValue = error.localizedDescription
        }
        rowsStack.views.forEach { rowsStack.removeView($0); $0.removeFromSuperview() }
        buttons = [:]
        guard let c = catalog else { updateState(); return }
        let rec = c.recommended(ramGB: ram)?.id
        if selectedID == nil || c.model(id: selectedID!) == nil {
            selectedID = rec ?? c.models.first(where: { Catalog.fits($0, ramGB: ram) })?.id
        }
        for m in c.models {
            let size = ByteCountFormatter.string(fromByteCount: m.sizeBytes, countStyle: .file)
            var parts = ["\(m.name) — \(size)"]
            let fits = Catalog.fits(m, ramGB: ram)
            if !fits { parts.append("needs \(m.minRamGB) GB of memory") }
            if m.id == rec { parts.append("Recommended") }
            if store.isInstalled(m) { parts.append("Installed") }
            let b = NSButton(radioButtonWithTitle: parts.joined(separator: "  ·  "), target: self, action: #selector(pick(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(m.id)
            b.isEnabled = fits && !downloading
            b.state = m.id == selectedID ? .on : .off
            buttons[m.id] = b
            rowsStack.addArrangedSubview(b)
        }
        let host = selectedModel.flatMap { URL(string: $0.url)?.host } ?? "the model host"
        note.stringValue = "The model file is downloaded once from \(host). Nothing is downloaded until you click Download. Your text never leaves this Mac."
        updateState()
    }

    private var selectedModel: CatalogModel? { selectedID.flatMap { catalog?.model(id: $0) } }

    private func updateState() {
        let store = Env.store
        var can = false
        if let m = selectedModel { can = Catalog.fits(m, ramGB: Env.ramGB) && !store.isInstalled(m) }
        downloadButton.isEnabled = can && !downloading && !installedMessage
        downloadButton.isHidden = installedMessage
        cancelButton.isHidden = !downloading
        progress.isHidden = !downloading
        progressLabel.isHidden = !downloading
        doneButton.isHidden = !installedMessage
        if installedMessage { doneButton.keyEquivalent = "\r" }
    }

    @objc private func pick(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        selectedID = id
        for (k, b) in buttons { b.state = k == id ? .on : .off }
        let host = selectedModel.flatMap { URL(string: $0.url)?.host } ?? "the model host"
        note.stringValue = "The model file is downloaded once from \(host). Nothing is downloaded until you click Download. Your text never leaves this Mac."
        updateState()
    }

    @objc private func startDownload() {
        guard let m = selectedModel, Catalog.fits(m, ramGB: Env.ramGB), !Env.store.isInstalled(m) else { return }
        downloading = true
        status.stringValue = ""
        progress.doubleValue = 0
        progressLabel.stringValue = "Starting…"
        buttons.values.forEach { $0.isEnabled = false }
        updateState()
        let store = Env.store
        let d = ModelDownload(model: m, store: store, onProgress: { [weak self] got, total in
            DispatchQueue.main.async {
                guard let self = self, self.downloading else { return }
                let pct = total > 0 ? Double(got) / Double(total) * 100 : 0
                self.progress.doubleValue = pct
                let mb = { (b: Int64) in Int((Double(b) / 1_000_000).rounded()) }
                self.progressLabel.stringValue = "\(Int(pct))% — \(mb(got)) of \(mb(total)) MB"
            }
        }, onDone: { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.downloading = false
                self.download = nil
                switch result {
                case .success:
                    try? store.setPickedModel(m.id)
                    self.installedMessage = true
                    self.status.stringValue = "\(m.name) is installed and ready."
                    self.onModelsChanged()
                case .failure(let e):
                    self.status.stringValue = "Download failed: \(e.localizedDescription)"
                }
                self.reload()
            }
        })
        download = d
        d.start()
    }

    @objc private func cancelDownload() { download?.cancel() }
    @objc private func done() { window.close() }
}

// MARK: - Info window (shown when Munshi is opened again)

final class InfoWindowController: NSObject {
    private var window: NSWindow!
    private let model = label("")
    private let shortcuts = label("")
    var openSetup: () -> Void = {}
    var quit: () -> Void = {}
    var shortcutsAllowed: () -> Bool = { false }
    private let bar = label("")

    override init() {
        super.init()
        let title = label("Munshi", size: 17, bold: true)
        let hint = label("Munshi lives in the menu bar. If the menu bar is full, its icon may be hidden by the notch.",
                         size: 12, color: .secondaryLabelColor)
        hint.preferredMaxLayoutWidth = 380
        let dl = NSButton(title: "Download models…", target: self, action: #selector(setup))
        let q = NSButton(title: "Quit Munshi", target: self, action: #selector(quitApp))
        let buttons = NSStackView(views: [dl, q]); buttons.orientation = .horizontal; buttons.spacing = 8
        window = makeWindow(title: "Munshi", content: stack([title, model, shortcuts, self.bar, buttons, hint]), width: 420)
    }

    func show() {
        if let c = try? Env.loadCatalog(), let m = Env.inUse(c) {
            model.stringValue = "Model in use: \(m.name)"
        } else {
            model.stringValue = "Model in use: none — download a model to start."
        }
        shortcuts.stringValue = shortcutsAllowed() ? "Shortcuts: allowed" : "Shortcuts: not allowed by macOS (Accessibility)"
        bar.stringValue = Env.store.selectionBarEnabled() ? "Selection bar: on" : "Selection bar: off"
        present(window)
    }

    @objc private func setup() { openSetup() }
    @objc private func quitApp() { quit() }
}

// MARK: - Permission window

final class PermissionWindowController: NSObject {
    private var window: NSWindow!
    private let message = label("")
    private let openButton = NSButton(title: "Open Accessibility Settings", target: nil, action: nil)
    private let laterButton = NSButton(title: "Later", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)
    private var timer: Timer?
    private var granted = false

    override init() {
        super.init()
        let title = label("Turn on Munshi in Accessibility", size: 15, bold: true)
        message.stringValue = "macOS must allow Munshi before it can show the Fix/Polish bar next to selected text and run the keyboard shortcuts.\n\nOpen System Settings → Privacy & Security → Accessibility, then switch Munshi on."
        message.preferredMaxLayoutWidth = 400
        openButton.target = self; openButton.action = #selector(openSettings)
        laterButton.target = self; laterButton.action = #selector(close)
        doneButton.target = self; doneButton.action = #selector(close)
        doneButton.isHidden = true
        let bar = NSStackView(views: [openButton, laterButton, doneButton]); bar.orientation = .horizontal; bar.spacing = 8
        window = makeWindow(title: "Turn on Munshi in Accessibility", content: stack([title, message, bar]), width: 440)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            self?.timer?.invalidate(); self?.timer = nil
        }
    }

    func show() {
        granted = false
        doneButton.isHidden = true; openButton.isHidden = false; laterButton.isHidden = false
        check()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
        present(window)
    }

    private func check() {
        guard !granted, AXIsProcessTrusted() else { return }
        granted = true
        message.stringValue = "Munshi is allowed. Select some text to try it."
        openButton.isHidden = true; laterButton.isHidden = true; doneButton.isHidden = false
        doneButton.keyEquivalent = "\r"
    }

    @objc private func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }
    @objc private func close() { window.close() }
}
