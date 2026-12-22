import Foundation

/// The two refinement modes and everything about them that is platform-neutral.
public enum Mode: String, CaseIterable {
    case fix
    case polish

    /// The instructions (system message) for this mode, trailing newlines removed.
    public var instructions: String {
        switch self {
        case .fix: return Prompts.fix
        case .polish: return Prompts.polish
        }
    }

    public var title: String { self == .fix ? "Fix" : "Polish" }

    /// Accepted range for the length of the cleaned reply, given the input length `n`.
    public func acceptedRange(inputLength n: Int) -> ClosedRange<Double> {
        let n = Double(n)
        switch self {
        case .fix: return (0.5 * n - 20)...(1.5 * n + 20)
        case .polish: return (0.3 * n - 20)...(3 * n + 40)
        }
    }
}

/// Building the chat request that every platform sends to its engine.
public enum RequestBuilder {
    /// The `user` message: `<text>\n<trimmed selection>\n</text>`.
    public static func userContent(for text: String) -> String {
        "<text>\n" + text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n</text>"
    }

    public static func messages(mode: Mode, text: String) -> [[String: String]] {
        [
            ["role": "system", "content": mode.instructions],
            ["role": "user", "content": userContent(for: text)],
        ]
    }

    /// JSON body of `POST /v1/chat/completions`.
    public static func body(mode: Mode, text: String) throws -> Data {
        let object: [String: Any] = [
            "stream": false,
            "temperature": 0.2,
            "messages": messages(mode: mode, text: text),
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }
}
