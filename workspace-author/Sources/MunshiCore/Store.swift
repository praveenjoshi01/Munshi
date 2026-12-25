import Foundation

/// The data directory, model files and settings. Foundation only.
public struct Store {
    public let home: URL

    public init(home: URL) { self.home = home }

    /// `MUNSHI_HOME` or `~/Library/Application Support/Munshi`.
    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> Store {
        if let h = environment["MUNSHI_HOME"], !h.isEmpty {
            return Store(home: URL(fileURLWithPath: (h as NSString).expandingTildeInPath))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        return Store(home: base.appendingPathComponent("Munshi"))
    }

    public var modelsDirectory: URL { home.appendingPathComponent("models", isDirectory: true) }
    public var settingsURL: URL { home.appendingPathComponent("settings.json") }
    public var accountURL: URL { home.appendingPathComponent("account.json") }

    public func modelURL(_ m: CatalogModel) -> URL { modelsDirectory.appendingPathComponent(m.file) }
    public func partURL(_ m: CatalogModel) -> URL { modelsDirectory.appendingPathComponent(m.file + ".part") }

    public func ensureModelsDirectory() throws {
        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
    }

    public func isInstalled(_ m: CatalogModel) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: modelURL(m).resolvingSymlinksInPath().path)
        guard let size = (attrs?[.size] as? NSNumber)?.int64Value else { return false }
        return size == m.sizeBytes
    }

    // MARK: settings

    private func readSettings() -> [String: Any] {
        guard let data = try? Data(contentsOf: settingsURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    public func pickedModelID() -> String? { readSettings()["model"] as? String }

    public func setPickedModel(_ id: String) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var s = readSettings()
        s["model"] = id
        let data = try JSONSerialization.data(withJSONObject: s, options: [.sortedKeys])
        try data.write(to: settingsURL, options: .atomic)
    }

    /// `selection_bar` in settings; absent or not a boolean means on.
    public func selectionBarEnabled() -> Bool {
        // A JSON number (0 or 1) also bridges to Bool, so require a real boolean.
        guard let n = readSettings()["selection_bar"] as? NSNumber,
              CFGetTypeID(n) == CFBooleanGetTypeID() else { return true }
        return n.boolValue
    }

    public func setSelectionBar(_ on: Bool) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var s = readSettings()
        s["selection_bar"] = on
        let data = try JSONSerialization.data(withJSONObject: s, options: [.sortedKeys])
        try data.write(to: settingsURL, options: .atomic)
    }

    // MARK: memory

    /// Physical memory in whole GB, or `MUNSHI_RAM_GB` when set to a positive integer.
    public static func ramGB(environment: [String: String] = ProcessInfo.processInfo.environment) -> Int {
        if let s = environment["MUNSHI_RAM_GB"], let n = Int(s.trimmingCharacters(in: .whitespaces)), n > 0 { return n }
        return Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0).rounded())
    }
}
