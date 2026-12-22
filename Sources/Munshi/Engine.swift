import Foundation
import Darwin

/// The bundled model runtime (llama-server) as a child process, plus loopback HTTP helpers.
final class Engine {
    static let shared = Engine()

    private let lock = NSLock()
    private var process: Process?
    private var port = 0
    private var modelPath: String?

    static var binaryURL: URL {
        if let b = Store.env["MUNSHI_ENGINE_BIN"], !b.isEmpty { return URL(fileURLWithPath: b) }
        return Store.bundleResources.appendingPathComponent("engine/llama-server")
    }

    /// Base URL of a running engine for this model, starting (or restarting) the child if needed.
    func baseURL(forModel model: URL) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        let path = model.path
        if let p = process, p.isRunning, modelPath == path {
            return URL(string: "http://127.0.0.1:\(port)")!
        }
        stopLocked()
        let port = try Engine.freePort()
        let p = Process()
        p.executableURL = Engine.binaryURL
        p.arguments = ["-m", path, "--host", "127.0.0.1", "--port", String(port), "--reasoning", "off", "-c", "4096"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            throw MunshiError("Could not start the model engine: \(error.localizedDescription)")
        }
        process = p
        Engine.livePID = p.processIdentifier
        self.port = port
        modelPath = path
        let base = URL(string: "http://127.0.0.1:\(port)")!
        do { try waitUntilHealthy(base: base, process: p) } catch { stopLocked(); throw error }
        return base
    }

    private func waitUntilHealthy(base: URL, process p: Process) throws {
        let deadline = Date().addingTimeInterval(120)
        let health = base.appendingPathComponent("health")
        while true {
            if !p.isRunning { throw MunshiError("The model engine stopped before it was ready.") }
            var req = URLRequest(url: health)
            req.timeoutInterval = 2
            if let (_, status) = try? Engine.http(req), status == 200 { return }
            if Date() >= deadline { throw MunshiError("The model engine did not become ready within 120 seconds.") }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    func stop() { lock.lock(); stopLocked(); lock.unlock() }

    private func stopLocked() {
        guard let p = process else { return }
        process = nil
        modelPath = nil
        Engine.livePID = 0
        guard p.isRunning else { return }
        p.terminate()
        let deadline = Date().addingTimeInterval(5)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        while p.isRunning { Thread.sleep(forTimeInterval: 0.02) }
    }

    /// Stop the child when Munshi is told to quit by a signal.
    static func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: DispatchQueue.global())
            src.setEventHandler {
                let pid = Engine.livePID
                if pid > 0 { kill(pid, SIGKILL) }
                exit(1)
            }
            src.resume()
            signalSources.append(src)
        }
    }
    /// Pid of the running child, readable without the lock so a signal handler can never deadlock.
    nonisolated(unsafe) static var livePID: Int32 = 0
    nonisolated(unsafe) private static var signalSources: [DispatchSourceSignal] = []

    // MARK: Helpers

    static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MunshiError("Could not find a free port.") }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { throw MunshiError("Could not find a free port.") }
        var out = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &out) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        guard got == 0 else { throw MunshiError("Could not find a free port.") }
        return Int(UInt16(bigEndian: out.sin_port))
    }

    /// Blocking loopback HTTP call; returns body and status. Never uses a proxy.
    static func http(_ request: URLRequest) throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = request.timeoutInterval
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var result: Result<(Data, Int), Error> = .failure(MunshiError("No answer from the model engine."))
        session.dataTask(with: request) { data, response, error in
            if let error {
                if (error as? URLError)?.code == .timedOut { result = .failure(MunshiError("The local model took too long.")) }
                else { result = .failure(error) }
            } else if let http = response as? HTTPURLResponse {
                result = .success((data ?? Data(), http.statusCode))
            }
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}
