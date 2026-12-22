import Foundation
import AppKit

// Command-line mode when there are arguments (Launch Services' -psn_ marker does not count).
let cliArgs = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
if !cliArgs.isEmpty { CLI.run(cliArgs) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
