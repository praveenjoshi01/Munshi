import Foundation
import MunshiCore

/// Synchronous loopback HTTP (no proxies, no cache).
enum Http {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func send(_ req: URLRequest) -> (Data, Int)? {
        var out: (Data, Int)?
        let sem = DispatchSemaphore(value: 0)
        session.dataTask(with: req) { d, r, e in
            if e == nil, let h = r as? HTTPURLResponse { out = (d ?? Data(), h.statusCode) }
            sem.signal()
        }.resume()
        sem.wait()
        return out
    }
}

/// Starts, keeps and stops the child llama-server.
final class EngineManager {
    static let shared = EngineManager()
    private let lock = NSLock()
    private var process: Process?
    private var port = 0
    private var modelPath: String?

    private static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RefineError("Could not find a free port.") }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: UInt32(0x7f000001).bigEndian)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { throw RefineError("Could not find a free port.") }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        guard got == 0 else { throw RefineError("Could not find a free port.") }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    /// Base URL of a healthy engine running `modelPath`, starting it when needed.
    func baseURL(modelPath: String) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        if let p = process, p.isRunning, self.modelPath == modelPath {
            return URL(string: "http://127.0.0.1:\(port)")!
        }
        stopLocked()
        let bin = Env.engineBinary
        guard FileManager.default.isExecutableFile(atPath: bin.path) else {
            throw RefineError("The Munshi engine was not found.")
        }
        let port = try EngineManager.freePort()
        let p = Process()
        p.executableURL = bin
        p.arguments = ["-m", modelPath, "--host", "127.0.0.1", "--port", String(port),
                       "--reasoning", "off", "-c", "16384", "-np", "1"]
        p.currentDirectoryURL = bin.deletingLastPathComponent()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { throw RefineError("The Munshi engine could not be started.") }
        process = p; self.port = port; self.modelPath = modelPath

        var health = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!)
        health.timeoutInterval = 2
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            if !p.isRunning { stopLocked(); throw RefineError("The Munshi engine stopped while starting.") }
            if let (_, status) = Http.send(health), status == 200 {
                return URL(string: "http://127.0.0.1:\(port)")!
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        stopLocked()
        throw RefineError("The Munshi engine did not become ready in time.")
    }

    func stop() { lock.lock(); stopLocked(); lock.unlock() }

    private func stopLocked() {
        guard let p = process else { return }
        process = nil; modelPath = nil
        if p.isRunning {
            p.terminate()
            let end = Date().addingTimeInterval(3)
            while p.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        p.waitUntilExit()
    }
}

enum Refiner {
    /// One refinement. Empty / whitespace-only text is returned unchanged with no engine and no request.
    static func refine(_ text: String, mode: Mode) throws -> String {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }

        let base: URL
        if let e = Env.env["MUNSHI_ENGINE"], !e.isEmpty {
            guard let u = URL(string: e), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = u.host, Catalog.isLoopbackHost(host) else {
                throw RefineError("MUNSHI_ENGINE must point to this Mac (127.0.0.1, localhost or ::1).")
            }
            base = u
        } else {
            let catalog: Catalog
            do { catalog = try Env.loadCatalog() } catch { throw RefineError(error.localizedDescription) }
            guard let model = Env.inUse(catalog) else {
                throw RefineError("No model is installed. Download a model first (menu → Download models…).")
            }
            base = try EngineManager.shared.baseURL(modelPath: Env.store.modelURL(model).path)
        }

        var endpoint = base.absoluteString
        while endpoint.hasSuffix("/") { endpoint.removeLast() }
        guard let url = URL(string: endpoint + "/v1/chat/completions") else {
            throw RefineError("The engine address is invalid.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try RequestBuilder.body(mode: mode, text: text)
        req.timeoutInterval = 300
        guard let (data, status) = Http.send(req) else { throw RefineError("The engine could not be reached.") }
        guard status == 200 else { throw RefineError("The engine answered with status \(status).") }
        let reply = try Cleaner.replyContent(from: data)
        return try Cleaner.finish(reply: reply, input: text, mode: mode)
    }
}
