import AppKit

let args = Array(CommandLine.arguments.dropFirst())

func fail(_ msg: String) -> Never {
    Engine.stop()
    FileHandle.standardError.write(("Munshi: " + msg.replacingOccurrences(of: "\n", with: " ") + "\n").data(using: .utf8)!)
    exit(1)
}
func succeed(_ out: String) -> Never {
    Engine.stop()
    FileHandle.standardOutput.write((out + "\n").data(using: .utf8)!)
    exit(0)
}

func jsonString(_ s: String) -> String {
    let d = try! JSONSerialization.data(withJSONObject: [s])
    let t = String(data: d, encoding: .utf8)!
    return String(t.dropFirst().dropLast())
}

func installSignalHandlers() {
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        src.setEventHandler { Engine.child?.terminate(); Engine.stop(); exit(1) }
        src.resume()
        signalSources.append(src)
    }
}
var signalSources: [DispatchSourceSignal] = []

func runCLI(_ flag: String) -> Never {
    installSignalHandlers()
    do {
        switch flag {
        case "--models":
            let ms = try Catalog.load()
            let rec = Catalog.recommended(ms)?.id
            let use = Catalog.inUse(ms)?.id
            let items = ms.map { m in
                "{\"id\":\(jsonString(m.id)),\"name\":\(jsonString(m.name)),\"size_bytes\":\(m.sizeBytes),\"fits\":\(Catalog.fits(m)),\"recommended\":\(m.id == rec),\"installed\":\(Catalog.installed(m)),\"in_use\":\(m.id == use)}"
            }
            succeed("[" + items.joined(separator: ",") + "]")
        case "--download":
            guard args.count > 1, args[1] != "--accept" else { fail("--download needs a model id") }
            let id = args[1]
            let accepted = args.contains("--accept")
            let ms = try Catalog.load()
            guard let m = ms.first(where: { $0.id == id }) else { fail("Unknown model id: \(id)") }
            guard accepted else { fail("Downloading needs your consent: add --accept to download \(m.name) from \(m.url.host ?? "its host")") }
            if Catalog.installed(m) { succeed(id) }
            let d = Downloader(m)
            var last = Date(timeIntervalSince1970: 0)
            d.onProgress = { got, total in
                if Date().timeIntervalSince(last) > 2 {
                    last = Date()
                    FileHandle.standardError.write("Downloading \(m.id): \(got * 100 / max(total, 1))%\n".data(using: .utf8)!)
                }
            }
            try d.run()
            succeed(id)
        case "--use":
            guard args.count > 1 else { fail("--use needs a model id") }
            let ms = try Catalog.load()
            guard let m = ms.first(where: { $0.id == args[1] }) else { fail("Unknown model id: \(args[1])") }
            guard Catalog.installed(m) else { fail("Model \(m.id) is not installed") }
            try Settings.setPick(m.id)
            succeed(m.id)
        default:
            let text = args.count > 1 ? args[1] : ""
            let out = try Engine.refine(text, mode: flag == "--fix" ? .fix : .polish)
            succeed(out)
        }
    } catch let e as MunshiError {
        fail(e.message)
    } catch {
        fail(error.localizedDescription)
    }
}

if let flag = args.first, ["--fix", "--polish", "--models", "--download", "--use"].contains(flag) {
    runCLI(flag)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
