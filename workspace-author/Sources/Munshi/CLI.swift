import Foundation
import MunshiCore

enum CLI {
    static func fail(_ message: String) -> Never {
        EngineManager.shared.stop()
        log(message.replacingOccurrences(of: "\n", with: " "))
        exit(1)
    }

    static func succeed(_ out: String) -> Never {
        EngineManager.shared.stop()
        FileHandle.standardOutput.write(Data((out + "\n").utf8))
        exit(0)
    }

    static func run(_ args: [String]) -> Never {
        signal(SIGINT) { _ in EngineManager.shared.stop(); exit(1) }
        signal(SIGTERM) { _ in EngineManager.shared.stop(); exit(1) }
        guard let cmd = args.first else { fail("No command.") }
        let rest = Array(args.dropFirst())
        switch cmd {
        case "--models": models(rest)
        case "--download": download(rest)
        case "--use": use(rest)
        case "--fix": refine(rest, .fix)
        case "--polish": refine(rest, .polish)
        case "--selection-bar": selectionBar(rest)
        case "--bar-decision": barDecision(rest)
        default: fail("Unknown option \(cmd). Use --models, --download <id> --accept, --use <id>, --fix <text> or --polish <text>.")
        }
    }

    private static func catalog() -> Catalog {
        do { return try Env.loadCatalog() } catch { fail(error.localizedDescription) }
    }

    private static func models(_ rest: [String]) -> Never {
        guard rest.isEmpty else { fail("--models takes no arguments.") }
        let c = catalog(), store = Env.store, ram = Env.ramGB
        let rec = c.recommended(ramGB: ram)?.id
        let use = Env.inUse(c)?.id
        let arr: [[String: Any]] = c.models.map { m in
            ["id": m.id, "name": m.name, "size_bytes": m.sizeBytes,
             "fits": Catalog.fits(m, ramGB: ram), "recommended": m.id == rec,
             "installed": store.isInstalled(m), "in_use": m.id == use]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: arr, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { fail("Could not write the list.") }
        succeed(s)
    }

    private static func download(_ rest: [String]) -> Never {
        var id: String?; var accept = false
        for a in rest {
            if a == "--accept" { accept = true } else if id == nil, !a.hasPrefix("--") { id = a }
            else { fail("Unexpected argument \(a).") }
        }
        guard let id = id else { fail("--download needs a model id.") }
        guard accept else { fail("Downloading needs your consent: add --accept to confirm.") }
        let c = catalog()
        guard let m = c.model(id: id) else { fail("Unknown model \(id).") }
        let store = Env.store
        if store.isInstalled(m) { succeed(m.id) }

        let sem = DispatchSemaphore(value: 0)
        var result: Result<Void, Error>?
        var lastPct = -1
        let d = ModelDownload(model: m, store: store, onProgress: { got, total in
            let pct = total > 0 ? Int(got * 100 / total) : 0
            if pct / 5 != lastPct / 5 { lastPct = pct; log("downloading \(m.id): \(pct)%") }
        }, onDone: { r in result = r; sem.signal() })
        d.start()
        sem.wait()
        if case .failure(let e)? = result { fail(e.localizedDescription) }
        succeed(m.id)
    }

    private static func use(_ rest: [String]) -> Never {
        guard rest.count == 1 else { fail("--use needs exactly one model id.") }
        let c = catalog()
        guard let m = c.model(id: rest[0]) else { fail("Unknown model \(rest[0]).") }
        let store = Env.store
        guard store.isInstalled(m) else { fail("Model \(m.id) is not installed.") }
        do { try store.setPickedModel(m.id) } catch { fail("Could not save the setting.") }
        succeed(m.id)
    }

    private static func selectionBar(_ rest: [String]) -> Never {
        let store = Env.store
        switch rest.count {
        case 0: succeed(store.selectionBarEnabled() ? "on" : "off")
        case 1 where rest[0] == "on" || rest[0] == "off":
            do { try store.setSelectionBar(rest[0] == "on") } catch { fail("Could not save the setting.") }
            succeed(rest[0])
        default: fail("--selection-bar takes no value, on or off.")
        }
    }

    private static func barDecision(_ rest: [String]) -> Never {
        guard rest.isEmpty else { fail("--bar-decision takes no arguments; it reads JSON from standard input.") }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let text = obj["text"] as? String else {
            fail("Input must be a JSON object with a string \"text\".")
        }
        let secure = (obj["secure"] as? Bool) ?? false
        let editable = (obj["editable"] as? Bool) ?? true
        let app = obj["app"] as? String
        succeed(BarDecision.decide(text: text, secure: secure, editable: editable, app: app,
                                   enabled: Env.store.selectionBarEnabled()).rawValue)
    }

    private static func refine(_ rest: [String], _ mode: Mode) -> Never {
        guard rest.count == 1 else { fail("--\(mode.rawValue) needs exactly one text argument.") }
        do { succeed(try Refiner.refine(rest[0], mode: mode)) } catch { fail(error.localizedDescription) }
    }
}
