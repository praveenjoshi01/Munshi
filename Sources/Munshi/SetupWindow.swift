import AppKit

/// First-run setup / "Download models…": pick a model and download it, with consent.
final class SetupWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var radios: [(NSButton, ModelStatus)] = []
    private let progress = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private let downloadButton = NSButton(title: "Download", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)
    private var downloader: Downloader?
    var onChange: (() -> Void)?
    var onClose: (() -> Void)?

    func show() {
        if window == nil { build() }
        updateDownloadEnabled()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private static func gb(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Munshi Setup"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        let title = NSTextField(labelWithString: "Choose a model for Munshi")
        title.font = .boldSystemFont(ofSize: 15)
        stack.addArrangedSubview(title)

        var statuses: [ModelStatus] = []
        var hostText = "the catalogue's download address"
        do {
            let catalog = try Store.loadCatalog()
            statuses = Store.statuses(catalog)
            let hosts = Array(Set(catalog.compactMap { $0.url.host })).sorted()
            if !hosts.isEmpty { hostText = hosts.joined(separator: ", ") }
        } catch {
            stack.addArrangedSubview(NSTextField(labelWithString: "⚠︎ \(error.localizedDescription)"))
        }

        let target = statuses.first(where: { $0.recommended }) ?? statuses.first(where: { $0.fits })
        radios = []
        for s in statuses {
            var label = "\(s.model.name) — \(Self.gb(s.model.sizeBytes))"
            if !s.fits { label += " — needs \(s.model.minRamGB) GB" }
            else { label += " — fits this Mac" }
            if s.recommended { label += " — Recommended" }
            if s.installed { label += " — Installed" }
            let b = NSButton(radioButtonWithTitle: label, target: self, action: #selector(selectRadio(_:)))
            b.isEnabled = s.fits
            b.state = (s.model.id == target?.model.id) ? .on : .off
            stack.addArrangedSubview(b)
            radios.append((b, s))
        }

        let info = NSTextField(wrappingLabelWithString:
            "The model file is downloaded once from \(hostText). Nothing is downloaded until you click Download. "
            + "Your text never leaves this Mac.")
        info.preferredMaxLayoutWidth = 470
        stack.addArrangedSubview(info)

        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 100
        progress.controlSize = .small
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.widthAnchor.constraint(equalToConstant: 470).isActive = true
        progress.isHidden = true
        stack.addArrangedSubview(progress)
        stack.addArrangedSubview(status)

        downloadButton.target = self
        downloadButton.action = #selector(startDownload)
        downloadButton.keyEquivalent = "\r"
        cancelButton.target = self
        cancelButton.action = #selector(cancelDownload)
        cancelButton.isEnabled = false
        doneButton.target = self
        doneButton.action = #selector(done)
        doneButton.isHidden = true
        let row = NSStackView(views: [downloadButton, cancelButton, doneButton])
        row.spacing = 8
        stack.addArrangedSubview(row)

        w.contentView = stack
        w.setContentSize(stack.fittingSize)
        window = w
        updateDownloadEnabled()
    }

    private var selected: ModelStatus? { radios.first(where: { $0.0.state == .on })?.1 }

    private func updateDownloadEnabled() {
        if let s = selected {
            // Installed state may have changed since the window was built.
            downloadButton.isEnabled = downloader == nil && s.fits && !Store.isInstalled(s.model)
        } else {
            downloadButton.isEnabled = false
        }
    }

    @objc private func done() { window?.close() }

    @objc private func selectRadio(_ sender: NSButton) {
        for (b, _) in radios { b.state = (b === sender) ? .on : .off }
        updateDownloadEnabled()
    }

    @objc private func startDownload() {
        guard downloader == nil, let chosen = selected, chosen.fits, !Store.isInstalled(chosen.model) else { return }
        doneButton.isHidden = true
        let d = Downloader(model: chosen.model)
        downloader = d
        progress.isHidden = false
        progress.doubleValue = 0
        downloadButton.isEnabled = false
        cancelButton.isEnabled = true
        for (b, _) in radios { b.isEnabled = false }
        status.stringValue = "Downloading \(chosen.model.name)…"
        d.onProgress = { [weak self] got, total in
            let pct = total > 0 ? Double(got) * 100 / Double(total) : 0
            DispatchQueue.main.async {
                self?.progress.doubleValue = pct
                self?.status.stringValue = String(format: "Downloading %@… %.0f%% (%.0f of %.0f MB)", chosen.model.name,
                                                  pct, Double(got) / 1_000_000, Double(total) / 1_000_000)
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try d.run() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.downloader = nil
                self.cancelButton.isEnabled = false
                for (b, s) in self.radios { b.isEnabled = s.fits }
                switch result {
                case .success:
                    try? Store.setPick(chosen.model.id)
                    self.progress.doubleValue = 100
                    self.status.stringValue = "\(chosen.model.name) is installed and ready."
                    self.doneButton.isHidden = false
                    self.window?.defaultButtonCell = self.doneButton.cell as? NSButtonCell
                case .failure(let e):
                    self.progress.isHidden = true
                    self.status.stringValue = "⚠︎ \(e.localizedDescription)"
                }
                self.updateDownloadEnabled()
                self.onChange?()
            }
        }
    }

    @objc private func cancelDownload() { downloader?.cancel() }

    func windowWillClose(_ notification: Notification) {
        downloader?.cancel()
        window = nil
        radios = []
        onChange?()
        onClose?()
    }
}
