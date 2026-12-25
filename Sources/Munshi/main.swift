import AppKit

// Command-line mode (no UI):
//   Munshi --models
//   Munshi --download <id> --accept
//   Munshi --use <id>
//   Munshi --selection-bar [on|off]     Munshi --bar-decision (JSON on stdin)
//   Munshi --fix "<text>"     Munshi --polish "<text>"
// Success: exit 0. Failure: nothing on stdout, one line on stderr, exit 1.

func fail(_ message: String) -> Never {
    Engine.shared.stop()
    let line = message.replacingOccurrences(of: "\n", with: " ")
    FileHandle.standardError.write("Munshi: \(line)\n".data(using: .utf8)!)
    exit(1)
}

func succeed(_ output: String) -> Never {
    Engine.shared.stop()
    FileHandle.standardOutput.write((output + "\n").data(using: .utf8)!)
    exit(0)
}

func jsonString(_ s: String) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
    return String(decoding: data, as: UTF8.self)
}

func runCommandLine(_ args: [String]) -> Never {
    Engine.installSignalHandlers()
    let cmd = args[0]
    let rest = Array(args.dropFirst())
    do {
        switch cmd {
        case "--models":
            let items = Store.statuses(try Store.loadCatalog()).map { s in
                "{\"id\":\(jsonString(s.model.id)),\"name\":\(jsonString(s.model.name)),\"size_bytes\":\(s.model.sizeBytes),"
                + "\"fits\":\(s.fits),\"recommended\":\(s.recommended),\"installed\":\(s.installed),\"in_use\":\(s.inUse)}"
            }
            succeed("[" + items.joined(separator: ",") + "]")

        case "--download":
            let accepted = rest.contains("--accept")
            let ids = rest.filter { $0 != "--accept" }
            guard accepted else { fail("Downloading a model needs your consent: add --accept.") }
            guard ids.count == 1 else { fail("Usage: Munshi --download <id> --accept") }
            let catalog = try Store.loadCatalog()
            guard let model = catalog.first(where: { $0.id == ids[0] }) else { fail("Unknown model id: \(ids[0])") }
            if Store.isInstalled(model) { succeed(model.id) }
            let downloader = Downloader(model: model)
            var lastPct = -1
            downloader.onProgress = { got, total in
                let pct = total > 0 ? Int(got * 100 / total) : 0
                if pct != lastPct {
                    lastPct = pct
                    FileHandle.standardError.write("Downloading \(model.name): \(pct)%\r".data(using: .utf8)!)
                }
            }
            try downloader.run()
            FileHandle.standardError.write("\n".data(using: .utf8)!)
            succeed(model.id)

        case "--use":
            guard rest.count == 1 else { fail("Usage: Munshi --use <id>") }
            let catalog = try Store.loadCatalog()
            guard let model = catalog.first(where: { $0.id == rest[0] }) else { fail("Unknown model id: \(rest[0])") }
            guard Store.isInstalled(model) else { fail("Model \(model.id) is not installed.") }
            try Store.setPick(model.id)
            succeed(model.id)

        case "--fix", "--polish":
            guard rest.count >= 1 else { fail("Usage: Munshi \(cmd) \"<text>\"") }
            let mode: Mode = cmd == "--fix" ? .fix : .polish
            let result = try Refiner.refineSync(rest[0], mode: mode)
            succeed(result)

        case "--selection-bar":
            if rest.isEmpty { succeed(Store.selectionBarEnabled ? "on" : "off") }
            guard rest.count == 1, rest[0] == "on" || rest[0] == "off" else {
                fail("Usage: Munshi --selection-bar [on|off]")
            }
            try Store.setSelectionBar(rest[0] == "on")
            succeed(rest[0])

        case "--bar-decision":
            let input = FileHandle.standardInput.readDataToEndOfFile()
            guard let obj = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] else {
                fail("--bar-decision needs one JSON object on stdin.")
            }
            guard obj["text"] is String,
                  (obj["secure"] == nil || obj["secure"] is Bool),
                  (obj["editable"] == nil || obj["editable"] is Bool),
                  (obj["app"] == nil || obj["app"] is String || obj["app"] is NSNull) else {
                fail("--bar-decision: text must be a string; secure and editable must be booleans; app a string.")
            }
            let ctx = SelectionContext(text: obj["text"] as? String ?? "",
                                       secure: obj["secure"] as? Bool ?? false,
                                       editable: obj["editable"] as? Bool ?? true,
                                       appBundleID: obj["app"] as? String)
            succeed(SelectionBar.decide(ctx, enabled: Store.selectionBarEnabled).rawValue)

        default:
            fail("Unknown option: \(cmd)")
        }
    } catch {
        fail(error.localizedDescription)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if let first = args.first, first.hasPrefix("--") { runCommandLine(args) }

Engine.installSignalHandlers()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
