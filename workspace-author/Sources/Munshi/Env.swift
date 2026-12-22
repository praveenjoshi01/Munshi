import Foundation
import MunshiCore

enum Env {
    static var env: [String: String] { ProcessInfo.processInfo.environment }
    static var store: Store { Store.standard() }
    static var ramGB: Int { Store.ramGB() }

    /// `Contents/Resources` of the bundle that contains the running binary.
    static var resourcesDirectory: URL {
        let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
        return exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    }

    static func loadCatalog() throws -> Catalog {
        if let p = env["MUNSHI_CATALOG"], !p.isEmpty {
            return try Catalog.load(from: URL(fileURLWithPath: (p as NSString).expandingTildeInPath))
        }
        return try Catalog.load(from: resourcesDirectory.appendingPathComponent("catalog.json"))
    }

    static var engineBinary: URL {
        if let p = env["MUNSHI_ENGINE_BIN"], !p.isEmpty { return URL(fileURLWithPath: p) }
        return resourcesDirectory.appendingPathComponent("engine/llama-server")
    }

    static func inUse(_ catalog: Catalog) -> CatalogModel? {
        let s = store
        return catalog.inUse(ramGB: ramGB, pick: s.pickedModelID(), isInstalled: s.isInstalled)
    }

    static var googleClientID: String {
        (Bundle.main.object(forInfoDictionaryKey: "MunshiGoogleClientID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
