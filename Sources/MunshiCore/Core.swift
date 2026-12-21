// MunshiCore: the platform-neutral part of Munshi. Foundation only (no AppKit, no UIKit), so the
// same rules can be reused or ported unchanged to Windows, iPhone and Android.
// The language-neutral contract lives in core/README.md; prompts come from core/prompts/.
import Foundation

public struct MunshiError: LocalizedError {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// The two things Munshi does.
public enum Mode: String, CaseIterable, Sendable {
    case fix      // correction only: keep the writer's words
    case polish   // improvement: rewrite as clear professional English

    public var title: String { self == .fix ? "Fix" : "Polish" }
    public var systemPrompt: String { self == .fix ? Prompts.fix : Prompts.polish }
}

/// Anything that can run the local model: a llama.cpp server child process on desktop, an
/// in-process llama.cpp library on phones. It receives exactly two messages and returns the reply.
public protocol InferenceBackend {
    func complete(system: String, user: String) throws -> String
}

/// The whole Fix/Polish pipeline, identical on every platform.
public enum Refinement {
    public static let openMarker = "<text>"
    public static let closeMarker = "</text>"

    /// The user message: the selected text, marked as material to edit, never a request to answer.
    public static func userMessage(for core: String) -> String { "\(openMarker)\n\(core)\n\(closeMarker)" }

    /// Runs `mode` on `text` with `backend`. Blank text is returned unchanged without calling the model.
    public static func refine(_ text: String, mode: Mode, backend: InferenceBackend) throws -> String {
        let core = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty else { return text }
        let reply = try backend.complete(system: mode.systemPrompt, user: userMessage(for: core))
        let cleaned = clean(reply, original: core)
        guard !cleaned.isEmpty else { throw MunshiError("Empty reply from the local model.") }
        guard looksLikeEdit(cleaned, of: core, mode: mode) else {
            throw MunshiError("The model's reply was not an edit of your text, so nothing was changed.")
        }
        return restoreWhitespace(of: text, around: cleaned)
    }

    /// A reply far longer or shorter than the input is not an edit of it (the model answered or obeyed the text).
    public static func looksLikeEdit(_ output: String, of input: String, mode: Mode) -> Bool {
        let n = Double(input.count), m = Double(output.count)
        switch mode {
        case .fix: return m >= n * 0.5 - 20 && m <= n * 1.5 + 20
        case .polish: return m >= n * 0.3 - 20 && m <= n * 3.0 + 40
        }
    }

    /// Trims the reply and strips an echoed marker, a wrapping code fence or wrapping quotes.
    public static func clean(_ output: String, original: String) -> String {
        var s = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix(openMarker) { s = String(s.dropFirst(openMarker.count)) }
        if s.hasSuffix(closeMarker) { s = String(s.dropLast(closeMarker.count)) }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```"), s.hasSuffix("```"), s.count > 6 {
            s = String(s.dropFirst(3).dropLast(3))
            if let nl = s.firstIndex(of: "\n"), !s[..<nl].contains(" ") { s = String(s[s.index(after: nl)...]) }
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\"", "\""), ("“", "”")] where s.count > 1 {
            if s.hasPrefix(open), s.hasSuffix(close), !original.hasPrefix(open) {
                s = String(s.dropFirst().dropLast())
            }
        }
        return s
    }

    /// Puts back the whitespace that surrounded the selection.
    public static func restoreWhitespace(of text: String, around cleaned: String) -> String {
        let lead = String(text.prefix { $0.isWhitespace })
        let trail = String(text.reversed().prefix { $0.isWhitespace }.reversed())
        return lead + cleaned + trail
    }
}
