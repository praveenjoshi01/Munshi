import Foundation

public struct RefineError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Cleaner {
    private static let ws = CharacterSet.whitespacesAndNewlines

    /// Pull the reply text out of an engine response body.
    public static func replyContent(from data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RefineError("The engine sent a reply Munshi could not read.")
        }
        if object["error"] != nil { throw RefineError("The engine reported an error.") }
        guard let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: ws).isEmpty
        else { throw RefineError("The engine sent an empty reply.") }
        return content
    }

    /// Sections 8.1 – 8.7: clean the reply, run the edit check, restore the outer whitespace.
    public static func finish(reply: String, input: String, mode: Mode) throws -> String {
        let trimmedInput = input.trimmingCharacters(in: ws)
        var s = reply.trimmingCharacters(in: ws)

        // 2. echoed markers
        if s.hasPrefix("<text>") { s.removeFirst("<text>".count) }
        if s.hasSuffix("</text>") { s.removeLast("</text>".count) }
        s = s.trimmingCharacters(in: ws)

        // 3. code fence around everything
        if s.count >= 6, s.hasPrefix("```"), s.hasSuffix("```") {
            var inner = String(s.dropFirst(3).dropLast(3))
            if let nl = inner.firstIndex(of: "\n") {
                let tag = inner[inner.startIndex..<nl].trimmingCharacters(in: ws)
                if tag.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "_+-.#".unicodeScalars.contains($0) }) {
                    inner = String(inner[inner.index(after: nl)...])
                }
            }
            s = inner.trimmingCharacters(in: ws)
        }

        // 4. wrapped in a pair of double quotes the input did not start with
        for (open, close) in [("\"", "\""), ("\u{201C}", "\u{201D}")] {
            if s.count >= 2, s.hasPrefix(open), s.hasSuffix(close), !trimmedInput.hasPrefix(open) {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: ws)
                break
            }
        }

        // 5. nothing left
        if s.isEmpty { throw RefineError("The model returned nothing.") }

        // 6. edit check (character = Unicode scalar)
        let n = trimmedInput.unicodeScalars.count
        let m = Double(s.unicodeScalars.count)
        if !mode.acceptedRange(inputLength: n).contains(m) {
            throw RefineError("The model's reply did not look like an edit of your text, so it was left unchanged.")
        }

        // 7. put the original outer whitespace back
        let scalars = Array(input.unicodeScalars)
        var lead = 0
        while lead < scalars.count, ws.contains(scalars[lead]) { lead += 1 }
        var trail = 0
        while trail < scalars.count - lead, ws.contains(scalars[scalars.count - 1 - trail]) { trail += 1 }
        var prefix = String.UnicodeScalarView(); prefix.append(contentsOf: scalars[0..<lead])
        var suffix = String.UnicodeScalarView(); suffix.append(contentsOf: scalars[(scalars.count - trail)...])
        return String(prefix) + s + String(suffix)
    }
}
