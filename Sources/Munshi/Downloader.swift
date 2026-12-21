import Foundation
import CryptoKit

/// Downloads one catalogue model to <home>/models/<file>.part, verifies size and SHA-256,
/// then renames it. Blocking `run()`; `cancel()` may be called from any thread.
final class Downloader: NSObject, URLSessionDataDelegate {
    private let model: CatalogModel
    private let partURL: URL
    private let finalURL: URL
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var received: Int64 = 0
    private var failure: String?
    private var task: URLSessionDataTask?
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var cancelled = false
    var onProgress: ((Int64, Int64) -> Void)?

    init(model: CatalogModel) {
        self.model = model
        finalURL = Store.path(of: model)
        partURL = Store.modelsDir.appendingPathComponent(model.file + ".part")
    }

    func cancel() {
        lock.lock(); cancelled = true; let t = task; lock.unlock()
        t?.cancel()
    }

    func run() throws {
        try Store.ensureDir(Store.modelsDir)
        let fm = FileManager.default
        try? fm.removeItem(at: partURL)
        guard fm.createFile(atPath: partURL.path, contents: nil),
              let h = try? FileHandle(forWritingTo: partURL) else {
            throw MunshiError("Could not write to \(Store.modelsDir.path).")
        }
        handle = h

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 24
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        var request = URLRequest(url: model.url)
        request.httpMethod = "GET"
        lock.lock()
        let wasCancelled = cancelled
        let t = session.dataTask(with: request)
        task = t
        lock.unlock()
        if !wasCancelled { t.resume() } else { fail("Download cancelled."); done.signal() }
        done.wait()
        session.finishTasksAndInvalidate()

        try? handle?.close()
        handle = nil
        if let failure {
            try? fm.removeItem(at: partURL)
            throw MunshiError(failure)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        if received != model.sizeBytes {
            try? fm.removeItem(at: partURL)
            throw MunshiError("Downloaded size does not match the catalogue (\(received) bytes, expected \(model.sizeBytes)).")
        }
        if digest.lowercased() != model.sha256.lowercased() {
            try? fm.removeItem(at: partURL)
            throw MunshiError("Checksum of the downloaded file does not match the catalogue.")
        }
        do {
            try? fm.removeItem(at: finalURL)
            try fm.moveItem(at: partURL, to: finalURL)
        } catch {
            try? fm.removeItem(at: partURL)
            throw MunshiError("Could not save the model: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) { if failure == nil { failure = message } }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            fail("The download server answered HTTP \(status).")
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        received += Int64(data.count)
        if received > model.sizeBytes {
            fail("Downloaded more data than the catalogue says (expected \(model.sizeBytes) bytes).")
            dataTask.cancel()
            return
        }
        do { try handle?.write(contentsOf: data) } catch {
            fail("Could not write the model file: \(error.localizedDescription)")
            dataTask.cancel()
            return
        }
        hasher.update(data: data)
        onProgress?(received, model.sizeBytes)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let c = cancelled; lock.unlock()
        if let error {
            if c { fail("Download cancelled.") }
            else { fail("Download failed: \(error.localizedDescription)") }
        }
        done.signal()
    }
}
