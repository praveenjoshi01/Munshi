import Foundation

/// One entry of the model catalogue (core/README.md, "Model catalogue").
public struct CatalogModel {
    public let id: String
    public let name: String
    public let file: String
    public let url: URL
    public let sha256: String
    public let sizeBytes: Int64
    public let minRamGB: Int
    public let recommendedRamGB: Int
}

public struct ModelStatus {
    public let model: CatalogModel
    public let fits: Bool
    public let recommended: Bool
    public let installed: Bool
    public let inUse: Bool
}

/// Catalogue parsing and the device-fit rules. Storage (where models live, what is picked) stays
/// with each platform and is passed in.
public enum Catalog {
    public static func parse(_ data: Data) throws -> [CatalogModel] {
        let bad = MunshiError("The model catalogue is missing or invalid.")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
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

    /// The highest `recommended_ram_gb` that fits; otherwise the fitting model with the lowest `min_ram_gb`.
    public static func recommended(in models: [CatalogModel], ram: Int) -> CatalogModel? {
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

    /// The user's pick if installed, else the recommended model if installed, else the first installed one.
    public static func inUse(in models: [CatalogModel], ram: Int, pick: String?,
                             isInstalled: (CatalogModel) -> Bool) -> CatalogModel? {
        if let pick, let m = models.first(where: { $0.id == pick }), isInstalled(m) { return m }
        if let r = recommended(in: models, ram: ram), isInstalled(r) { return r }
        return models.first(where: isInstalled)
    }

    public static func statuses(_ models: [CatalogModel], ram: Int, pick: String?,
                                isInstalled: (CatalogModel) -> Bool) -> [ModelStatus] {
        let rec = recommended(in: models, ram: ram)?.id
        let use = inUse(in: models, ram: ram, pick: pick, isInstalled: isInstalled)?.id
        return models.map {
            ModelStatus(model: $0, fits: $0.minRamGB <= ram, recommended: $0.id == rec,
                        installed: isInstalled($0), inUse: $0.id == use)
        }
    }
}
