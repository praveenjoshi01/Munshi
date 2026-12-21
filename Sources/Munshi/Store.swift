import Foundation

struct MunshiError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// One entry of the model catalogue.
struct CatalogModel {
    let id: String
    let name: String
    let file: String
    let url: URL
    let sha256: String
    let sizeBytes: Int64
    let minRamGB: Int
    let recommendedRamGB: Int
}

struct ModelStatus {
    let model: CatalogModel
    let fits: Bool
    let recommended: Bool
    let installed: Bool
    let inUse: Bool
}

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
        let bad = MunshiError("The model catalogue is missing or invalid.")
        guard let data = try? Data(contentsOf: catalogURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["models"] as? [Any] else { throw bad }
        var out: [CatalogModel] = []
        for item in list {
            guard let d = item as? [String: Any],
                  let id = d["id"] as? String, !id.isEmpty,
                  let name = d["name"] as? String,
                  let file = d["file"] as? String, !file.isEmpty,
                  !file.contains("/"), !file.contains(".."),
                  let urlString = d["url"] as? String,
                  let sha = d["sha256"] as? String,
                  let size = (d["size_bytes"] as? NSNumber)?.int64Value, size >= 0,
                  let minRam = (d["min_ram_gb"] as? NSNumber)?.intValue,
                  let recRam = (d["recommended_ram_gb"] as? NSNumber)?.intValue,
                  let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
                  let host = url.host?.lowercased() else { throw bad }
            let loopback = ["127.0.0.1", "localhost", "::1"].contains(host)
            guard scheme == "https" || (scheme == "http" && loopback) else { throw bad }
            out.append(CatalogModel(id: id, name: name, file: file, url: url, sha256: sha,
                                    sizeBytes: size, minRamGB: minRam, recommendedRamGB: recRam))
        }
        return out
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
        let fitting = models.filter { $0.minRamGB <= ram }
        var best: CatalogModel?
        for m in fitting where m.recommendedRamGB <= ram {
            if best == nil || m.recommendedRamGB > best!.recommendedRamGB { best = m }
        }
        if let best { return best }
        var low: CatalogModel?
        for m in fitting where low == nil || m.minRamGB < low!.minRamGB { low = m }
        return low
    }

    static func modelInUse(in models: [CatalogModel], ram: Int) -> CatalogModel? {
        if let pick = pickedModelID, let m = models.first(where: { $0.id == pick }), isInstalled(m) { return m }
        if let r = recommended(in: models, ram: ram), isInstalled(r) { return r }
        return models.first(where: isInstalled)
    }

    static func statuses(_ models: [CatalogModel]) -> [ModelStatus] {
        let ram = ramGB
        let rec = recommended(in: models, ram: ram)?.id
        let use = modelInUse(in: models, ram: ram)?.id
        return models.map {
            ModelStatus(model: $0, fits: $0.minRamGB <= ram, recommended: $0.id == rec,
                        installed: isInstalled($0), inUse: $0.id == use)
        }
    }
}
