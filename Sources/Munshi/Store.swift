import Foundation
// Every file of the Mac app sees the shared core.
@_exported import MunshiCore

/// Data directory, settings, catalogue, fit rules.
enum Store {
    static var env: [String: String] { ProcessInfo.processInfo.environment }

    // MARK: Data directory

    static var home: URL {
        if let h = env["MUNSHI_HOME"], !h.isEmpty { return URL(fileURLWithPath: h, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Munshi", isDirectory: true)
    }

    static var modelsDir: URL { home.appendingPathComponent("models", isDirectory: true) }
    static var settingsFile: URL { home.appendingPathComponent("settings.json") }

    static func ensureDir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    // MARK: Settings

    static func readSettings() -> [String: Any] {
        guard let data = try? Data(contentsOf: settingsFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    static var pickedModelID: String? { readSettings()["model"] as? String }

    static func setPick(_ id: String) throws {
        try ensureDir(home)
        var s = readSettings()
        s["model"] = id
        let data = try JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settingsFile, options: .atomic)
    }

    /// The floating Fix/Polish bar setting; on when the key is absent.
    static var selectionBarEnabled: Bool {
        // Only a real JSON boolean counts; numbers, strings, null and lists mean on.
        guard let v = readSettings()["selection_bar"], CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID(),
              let b = v as? Bool else { return true }
        return b
    }

    static func setSelectionBar(_ on: Bool) throws {
        try ensureDir(home)
        var s = readSettings()
        s["selection_bar"] = on
        let data = try JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settingsFile, options: .atomic)
    }

    // MARK: Catalogue

    /// Contents/Resources of the bundle that holds the running binary.
    static var bundleResources: URL {
        let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath()
        return exe.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
    }

    static var catalogURL: URL {
        if let c = env["MUNSHI_CATALOG"], !c.isEmpty { return URL(fileURLWithPath: c) }
        return bundleResources.appendingPathComponent("catalog.json")
    }

    static func loadCatalog() throws -> [CatalogModel] {
        guard let data = try? Data(contentsOf: catalogURL) else {
            throw MunshiError("The model catalogue is missing or invalid.")
        }
        return try Catalog.parse(data)
    }

    // MARK: Fit, installed, in use

    static var ramGB: Int {
        if let s = env["MUNSHI_RAM_GB"], let n = Int(s.trimmingCharacters(in: .whitespaces)), n > 0 { return n }
        return Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0).rounded())
    }

    static func path(of m: CatalogModel) -> URL { modelsDir.appendingPathComponent(m.file) }

    static func isInstalled(_ m: CatalogModel) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path(of: m).path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else { return false }
        return attrs[.type] as? FileAttributeType != .typeDirectory && size == m.sizeBytes
    }

    static func recommended(in models: [CatalogModel], ram: Int) -> CatalogModel? {
        Catalog.recommended(in: models, ram: ram)
    }

    static func modelInUse(in models: [CatalogModel], ram: Int) -> CatalogModel? {
        Catalog.inUse(in: models, ram: ram, pick: pickedModelID, isInstalled: isInstalled)
    }

    static func statuses(_ models: [CatalogModel]) -> [ModelStatus] {
        Catalog.statuses(models, ram: ramGB, pick: pickedModelID, isInstalled: isInstalled)
    }
}
