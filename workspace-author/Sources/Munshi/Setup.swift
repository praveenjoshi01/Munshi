import AppKit

final class SetupWindow: NSObject {
    static let shared = SetupWindow()
    private var window: NSWindow?
    private var models: [ModelEntry] = []
    private var radios: [NSButton] = []
    private var downloadButton: NSButton!
    private var cancelButton: NSButton!
    private var progress: NSProgressIndicator!
    private var status: NSTextField!
    private var downloader: Downloader?
    var onChange: (() -> Void)?

    func show() {
        do { models = try Catalog.load() } catch {
            let a = NSAlert(); a.messageText = "Munshi"; a.informativeText = (error as? MunshiError)?.message ?? "\(error)"; a.runModal(); return
        }
        if let w = window { w.close() }
        let rec = Catalog.recommended(models)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 330), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Munshi — choose a model"
        w.isReleasedWhenClosed = false
        let host = models.first?.url.host ?? "the catalogue host"
        let intro = NSTextField(wrappingLabelWithString:
            "Munshi needs a language model on this Mac. It is a one-time download from \(host). Your text never leaves this Mac.")
        intro.frame = NSRect(x: 20, y: 250, width: 440, height: 56)
        w.contentView?.addSubview(intro)
        radios = []
        var y = 220
        for (i, m) in models.enumerated() {
            let gb = String(format: "%.1f GB", Double(m.sizeBytes) / 1_073_741_824.0)
            var title = "\(m.name) — \(gb) — " + (Catalog.fits(m) ? "fits this Mac" : "does not fit this Mac")
            if m.id == rec?.id { title += " — Recommended" }
            if Catalog.installed(m) { title += " (installed)" }
            let r = NSButton(radioButtonWithTitle: title, target: self, action: #selector(pick(_:)))
            r.frame = NSRect(x: 20, y: y, width: 440, height: 22)
            r.tag = i
            r.isEnabled = Catalog.fits(m) && !Catalog.installed(m)
            r.state = (m.id == rec?.id) ? .on : .off
            w.contentView?.addSubview(r)
            radios.append(r)
            y -= 28
        }
        progress = NSProgressIndicator(frame: NSRect(x: 20, y: 70, width: 440, height: 12))
        progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = 1
        w.contentView?.addSubview(progress)
        status = NSTextField(labelWithString: "")
        status.frame = NSRect(x: 20, y: 44, width: 440, height: 18)
        w.contentView?.addSubview(status)
        downloadButton = NSButton(title: "Download", target: self, action: #selector(download))
        downloadButton.frame = NSRect(x: 370, y: 8, width: 90, height: 30)
        downloadButton.keyEquivalent = "\r"
        w.contentView?.addSubview(downloadButton)
        cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.frame = NSRect(x: 270, y: 8, width: 90, height: 30)
        cancelButton.isEnabled = false
        w.contentView?.addSubview(cancelButton)
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    @objc func pick(_ s: NSButton) {
        for r in radios { r.state = (r === s) ? .on : .off }
    }

    @objc func download() {
        guard let r = radios.first(where: { $0.state == .on && $0.isEnabled }) else {
            status.stringValue = "Choose a model that fits this Mac."; return
        }
        let m = models[r.tag]
        let d = Downloader(m)
        downloader = d
        downloadButton.isEnabled = false; cancelButton.isEnabled = true
        radios.forEach { $0.isEnabled = false }
        status.stringValue = "Downloading \(m.name)…"
        d.onProgress = { [weak self] got, total in
            DispatchQueue.main.async { self?.progress.doubleValue = Double(got) / Double(max(total, 1)) }
        }
        DispatchQueue.global().async {
            var err: String?
            do { try d.run() } catch { err = (error as? MunshiError)?.message ?? "\(error)" }
            DispatchQueue.main.async {
                self.downloader = nil
                self.cancelButton.isEnabled = false
                if let e = err {
                    self.status.stringValue = e
                    self.downloadButton.isEnabled = true
                    for (i, rb) in self.radios.enumerated() { rb.isEnabled = Catalog.fits(self.models[i]) && !Catalog.installed(self.models[i]) }
                } else {
                    self.status.stringValue = "\(m.name) is ready."
                    self.onChange?()
                    self.window?.close()
                }
            }
        }
    }

    @objc func cancel() { downloader?.cancel() }
}
