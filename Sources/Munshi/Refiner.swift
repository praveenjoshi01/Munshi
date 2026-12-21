import Foundation

/// Talks to the model runtime on this machine only (127.0.0.1). No text leaves the device.
enum Refiner {
    /// MUNSHI_ENGINE: an already running engine; only ever on this machine.
    static func externalEngine() throws -> URL? {
        guard let override = Store.env["MUNSHI_ENGINE"], !override.isEmpty else { return nil }
        guard let url = URL(string: override), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), ["127.0.0.1", "localhost", "::1"].contains(host) else {
            throw MunshiError("MUNSHI_ENGINE must be an address on this machine.")
        }
        return url
    }

    /// The model file to run, or a failure telling the user to download one.
    static func modelToRun() throws -> URL {
        let catalog = try Store.loadCatalog()
        guard let m = Store.modelInUse(in: catalog, ram: Store.ramGB) else {
            throw MunshiError("No model is installed. Download a model first (Munshi --download <id> --accept, or Download models… in the menu).")
        }
        return Store.path(of: m)
    }

    /// Blocking call. Safe on any thread, including the main thread (used by the Services menu).
    static func refineSync(_ text: String, mode: Mode) throws -> String {
        try Refinement.refine(text, mode: mode, backend: LlamaServerBackend())
    }

    static func refine(_ text: String, mode: Mode) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(with: Result { try refineSync(text, mode: mode) })
            }
        }
    }
}

/// The desktop backend: Munshi's own llama.cpp server on 127.0.0.1 (or MUNSHI_ENGINE, loopback only).
struct LlamaServerBackend: InferenceBackend {
    func complete(system: String, user: String) throws -> String {
        let base: URL
        if let external = try Refiner.externalEngine() {
            base = external
        } else {
            base = try Engine.shared.baseURL(forModel: try Refiner.modelToRun())
        }
        let body: [String: Any] = [
            "stream": false,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, status) = try Engine.http(request)
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let json, let err = json["error"] {
            let msg = ((err as? [String: Any])?["message"] as? String) ?? (err as? String) ?? "error"
            throw MunshiError("The local model reported an error: \(msg)")
        }
        guard status == 200 else { throw MunshiError("The local model answered HTTP \(status).") }
        guard let json, let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw MunshiError("Empty reply from the local model.")
        }
        return content
    }
}
