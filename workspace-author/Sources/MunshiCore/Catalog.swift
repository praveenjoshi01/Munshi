import Foundation

public struct CatalogModel: Equatable, Decodable {
    public let id: String
    public let name: String
    public let file: String
    public let url: String
    public let sha256: String
    public let sizeBytes: Int64
    public let minRamGB: Int
    public let recommendedRamGB: Int

    enum CodingKeys: String, CodingKey {
        case id, name, file, url, sha256
        case sizeBytes = "size_bytes"
        case minRamGB = "min_ram_gb"
        case recommendedRamGB = "recommended_ram_gb"
    }
}

public struct CatalogError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Catalog {
    public let models: [CatalogModel]

    private struct Wire: Decodable { let models: [CatalogModel] }

    public init(models: [CatalogModel]) { self.models = models }

    public static func parse(_ data: Data) throws -> Catalog {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else {
            throw CatalogError("The model catalogue is invalid.")
        }
        for m in wire.models {
            if m.file.isEmpty || m.file.contains("/") || m.file.contains("..") {
                throw CatalogError("The model catalogue is invalid (file name of \(m.id)).")
            }
            if !isAllowedURL(m.url) {
                throw CatalogError("The model catalogue is invalid (download address of \(m.id)).")
            }
        }
        return Catalog(models: wire.models)
    }

    public static func load(from url: URL) throws -> Catalog {
        guard let data = try? Data(contentsOf: url) else {
            throw CatalogError("The model catalogue could not be read.")
        }
        return try parse(data)
    }

    /// https, or http only for a loopback host.
    public static func isAllowedURL(_ string: String) -> Bool {
        guard let u = URL(string: string), let scheme = u.scheme?.lowercased(),
              let host = u.host?.lowercased(), !host.isEmpty else { return false }
        if scheme == "https" { return true }
        return scheme == "http" && isLoopbackHost(host)
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return h == "127.0.0.1" || h == "localhost" || h == "::1"
    }

    public func model(id: String) -> CatalogModel? { models.first { $0.id == id } }

    public static func fits(_ m: CatalogModel, ramGB: Int) -> Bool { m.minRamGB <= ramGB }

    public func recommended(ramGB: Int) -> CatalogModel? {
        let fitting = models.filter { Catalog.fits($0, ramGB: ramGB) }
        var best: CatalogModel?
        for m in fitting where m.recommendedRamGB <= ramGB {
            if best == nil || m.recommendedRamGB > best!.recommendedRamGB { best = m }
        }
        if let best = best { return best }
        for m in fitting {
            if best == nil || m.minRamGB < best!.minRamGB { best = m }
        }
        return best
    }

    /// picked (if installed) → recommended (if installed) → first installed.
    public func inUse(ramGB: Int, pick: String?, isInstalled: (CatalogModel) -> Bool) -> CatalogModel? {
        if let pick = pick, let m = model(id: pick), isInstalled(m) { return m }
        if let r = recommended(ramGB: ramGB), isInstalled(r) { return r }
        return models.first(where: isInstalled)
    }
}
