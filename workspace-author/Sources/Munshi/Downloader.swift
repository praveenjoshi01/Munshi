import Foundation
import CryptoKit
import MunshiCore

/// Downloads one catalogue model to `<file>.part`, verifies size and SHA-256, then renames.
final class ModelDownload: NSObject, URLSessionDataDelegate {
    private let model: CatalogModel
    private let store: Store
    private let onProgress: (Int64, Int64) -> Void
    private let onDone: (Result<Void, Error>) -> Void

    private var session: URLSession!
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var received: Int64 = 0
    private var failure: Error?
    private var cancelled = false
    private var finished = false
    private var lastReport = Date.distantPast
    private let queue = OperationQueue()

    init(model: CatalogModel, store: Store,
         onProgress: @escaping (Int64, Int64) -> Void,
         onDone: @escaping (Result<Void, Error>) -> Void) {
        self.model = model; self.store = store; self.onProgress = onProgress; self.onDone = onDone
        super.init()
        queue.maxConcurrentOperationCount = 1
    }

    func start() {
        queue.addOperation { [self] in
            guard Catalog.isAllowedURL(model.url), let url = URL(string: model.url) else {
                return finish(RefineError("The download address is not allowed."))
            }
            do {
                try store.ensureModelsDirectory()
                let part = store.partURL(model)
                try? FileManager.default.removeItem(at: part)
                guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
                    throw RefineError("Could not write to \(part.deletingLastPathComponent().path).")
                }
                handle = try FileHandle(forWritingTo: part)
            } catch { return finish(error) }
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 60
            c.timeoutIntervalForResource = 24 * 3600
            session = URLSession(configuration: c, delegate: self, delegateQueue: queue)
            task = session.dataTask(with: url)
            task?.resume()
        }
    }

    func cancel() {
        queue.addOperation { [self] in
            guard !finished else { return }
            cancelled = true
            task?.cancel()
            if task == nil { finish(RefineError("Download cancelled.")) }
        }
    }

    private func finish(_ error: Error?) {
        guard !finished else { return }
        finished = true
        try? handle?.close(); handle = nil
        session?.invalidateAndCancel()
        let part = store.partURL(model)
        let final = store.modelURL(model)
        var err = error
        if err == nil {
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            if received != model.sizeBytes {
                err = RefineError("The downloaded file has the wrong size.")
            } else if digest.lowercased() != model.sha256.lowercased() {
                err = RefineError("The downloaded file failed its checksum.")
            } else {
                do {
                    try? FileManager.default.removeItem(at: final)
                    try FileManager.default.moveItem(at: part, to: final)
                } catch { err = RefineError("Could not save the model.") }
            }
        }
        if let err = err {
            try? FileManager.default.removeItem(at: part)
            onDone(.failure(err))
        } else {
            onDone(.success(()))
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let h = response as? HTTPURLResponse, h.statusCode != 200 {
            failure = RefineError("The server answered with status \(h.statusCode).")
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, !cancelled else { return }
        received += Int64(data.count)
        if received > model.sizeBytes {
            failure = RefineError("The downloaded file is larger than expected.")
            dataTask.cancel(); return
        }
        do { try handle?.write(contentsOf: data) } catch {
            failure = RefineError("Could not write the model file (disk full?)."); dataTask.cancel(); return
        }
        hasher.update(data: data)
        if Date().timeIntervalSince(lastReport) > 0.25 {
            lastReport = Date()
            onProgress(received, model.sizeBytes)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let u = request.url?.absoluteString, Catalog.isAllowedURL(u) {
            completionHandler(request)
        } else {
            failure = RefineError("The download was redirected to an address that is not allowed.")
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if cancelled { return finish(RefineError("Download cancelled.")) }
        if let f = failure { return finish(f) }
        if let e = error { return finish(RefineError("The download failed: \(e.localizedDescription)")) }
        onProgress(received, model.sizeBytes)
        finish(nil)
    }
}
