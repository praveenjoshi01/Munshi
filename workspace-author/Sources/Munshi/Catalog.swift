import Foundation
import CryptoKit

struct ModelEntry {
    let id: String, name: String, file: String, url: URL, sha256: String
    let sizeBytes: Int64, minRAM: Int, recRAM: Int
}

enum Home {
    static var dir: URL {
        if let h = ProcessInfo.processInfo.environment["MUNSHI_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Munshi", isDirectory: true)
    }
    static var modelsDir: URL { dir.appendingPathComponent("models", isDirectory: true) }
    static var settingsFile: URL { dir.appendingPathComponent("settings.json") }
    static func ensure(_ u: URL) throws {
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    }
    static func path(_ e: ModelEntry) -> URL { modelsDir.appendingPathComponent(e.file) }
}

enum Settings {
    static func read() -> [String: Any] {
        guard let d = try? Data(contentsOf: Home.settingsFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }
    static var pick: String? { read()["model"] as? String }
    static func setPick(_ id: String) throws {
        try Home.ensure(Home.dir)
        var o = read()
        o["model"] = id
        let d = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
        try d.write(to: Home.settingsFile, options: .atomic)
    }
}

enum AppPaths {
    static var resources: URL {
        let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
        return exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources", isDirectory: true)
    }
    static var engineBin: String {
        if let e = ProcessInfo.processInfo.environment["MUNSHI_ENGINE_BIN"], !e.isEmpty { return e }
        return resources.appendingPathComponent("engine/llama-server").path
    }
}

func isLoopback(_ host: String) -> Bool {
    let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    return h == "127.0.0.1" || h == "localhost" || h == "::1"
}

enum Catalog {
    static func load() throws -> [ModelEntry] {
        var path = AppPaths.resources.appendingPathComponent("catalog.json").path
        if let c = ProcessInfo.processInfo.environment["MUNSHI_CATALOG"], !c.isEmpty { path = c }
        guard let d = FileManager.default.contents(atPath: path),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let arr = o["models"] as? [[String: Any]] else {
            throw MunshiError(message: "The model catalogue is missing or unreadable")
        }
        var out: [ModelEntry] = []
        for m in arr {
            guard let id = m["id"] as? String, !id.isEmpty, let name = m["name"] as? String,
                  let file = m["file"] as? String, let us = m["url"] as? String,
                  let sha = m["sha256"] as? String, let size = (m["size_bytes"] as? NSNumber)?.int64Value,
                  let minR = (m["min_ram_gb"] as? NSNumber)?.intValue,
                  let recR = (m["recommended_ram_gb"] as? NSNumber)?.intValue,
                  let url = URL(string: us), let scheme = url.scheme?.lowercased(), let host = url.host else {
                throw MunshiError(message: "The model catalogue is invalid")
            }
            if file.isEmpty || file.contains("/") || file.contains("..") {
                throw MunshiError(message: "The model catalogue is invalid (bad file name)")
            }
            guard scheme == "https" || (scheme == "http" && isLoopback(host)) else {
                throw MunshiError(message: "The model catalogue is invalid (bad URL)")
            }
            out.append(ModelEntry(id: id, name: name, file: file, url: url, sha256: sha, sizeBytes: size, minRAM: minR, recRAM: recR))
        }
        return out
    }

    static var ramGB: Int {
        if let s = ProcessInfo.processInfo.environment["MUNSHI_RAM_GB"], let v = Int(s), v > 0 { return v }
        return Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0).rounded())
    }

    static func fits(_ m: ModelEntry) -> Bool { m.minRAM <= ramGB }

    static func recommended(_ ms: [ModelEntry]) -> ModelEntry? {
        let ram = ramGB
        let fitting = ms.filter { $0.minRAM <= ram }
        var best: ModelEntry?
        for m in fitting where m.recRAM <= ram {
            if best == nil || m.recRAM > best!.recRAM { best = m }
        }
        if best != nil { return best }
        for m in fitting where best == nil || m.minRAM < best!.minRAM { best = m }
        return best
    }

    static func installed(_ m: ModelEntry) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: Home.path(m).path),
              let s = (a[.size] as? NSNumber)?.int64Value else { return false }
        return s == m.sizeBytes
    }

    static func inUse(_ ms: [ModelEntry]) -> ModelEntry? {
        if let p = Settings.pick, let m = ms.first(where: { $0.id == p }), installed(m) { return m }
        if let r = recommended(ms), installed(r) { return r }
        return ms.first(where: installed)
    }
}

final class Downloader: NSObject, URLSessionDataDelegate {
    let entry: ModelEntry
    var onProgress: ((Int64, Int64) -> Void)?
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var received: Int64 = 0
    private var failure: String?
    private var cancelled = false
    private var task: URLSessionDataTask?
    private let sem = DispatchSemaphore(value: 0)
    private var part: URL { Home.modelsDir.appendingPathComponent(entry.file + ".part") }

    init(_ e: ModelEntry) { entry = e }

    func cancel() { cancelled = true; task?.cancel() }

    /// Blocking. Throws on any failure; removes the .part file then.
    func run() throws {
        try Home.ensure(Home.modelsDir)
        let fm = FileManager.default
        try? fm.removeItem(at: part)
        guard fm.createFile(atPath: part.path, contents: nil), let h = FileHandle(forWritingAtPath: part.path) else {
            throw MunshiError(message: "Cannot write to \(Home.modelsDir.path)")
        }
        handle = h
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        if let host = entry.url.host, isLoopback(host) { cfg.connectionProxyDictionary = [:] }
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        task = session.dataTask(with: entry.url)
        if cancelled { failure = "Download cancelled" } else { task!.resume(); sem.wait() }
        session.invalidateAndCancel()
        try? handle?.close()
        handle = nil
        if failure == nil {
            if received != entry.sizeBytes {
                failure = "Downloaded size \(received) does not match the expected \(entry.sizeBytes)"
            } else {
                let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                if hex.lowercased() != entry.sha256.lowercased() { failure = "Checksum mismatch" }
            }
        }
        if let f = failure {
            try? fm.removeItem(at: part)
            throw MunshiError(message: f)
        }
        let dest = Home.path(entry)
        try? fm.removeItem(at: dest)
        do { try fm.moveItem(at: part, to: dest) } catch {
            try? fm.removeItem(at: part)
            throw MunshiError(message: "Cannot finish the download: \(error.localizedDescription)")
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let h = response as? HTTPURLResponse, h.statusCode == 200 { completionHandler(.allow) }
        else {
            failure = "Download failed: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            completionHandler(.cancel)
        }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if failure != nil { return }
        do { try handle?.write(contentsOf: data) } catch { failure = "Cannot write the model file"; dataTask.cancel(); return }
        hasher.update(data: data)
        received += Int64(data.count)
        onProgress?(received, entry.sizeBytes)
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if failure == nil, let e = error {
            failure = cancelled ? "Download cancelled" : "Download failed: \(e.localizedDescription)"
        }
        sem.signal()
    }
}
