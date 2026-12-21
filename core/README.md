# Munshi core: what every platform shares

Munshi will ship on macOS first, then Windows, iPhone and Android. Each platform has its own native
shell (menus, shortcuts, text capture, windows), but the rules that decide **what Munshi does with
text** are the same everywhere and live here, so that Fix and Polish behave identically on every
device.

| Shared piece | Source of truth | macOS implementation |
|---|---|---|
| The two modes and their instructions | `core/prompts/fix.txt`, `core/prompts/polish.txt` | `Sources/MunshiCore` (generated `Prompts.generated.swift`) |
| Request format, reply cleaning, edit check | This file, "Pipeline" | `Sources/MunshiCore/Core.swift` (`Refinement`) |
| Model catalogue and device-fit rules | `Resources/catalog.json` and this file, "Model catalogue" | `Sources/MunshiCore/Catalog.swift` (`Catalog`) |
| Real-model test sentences | `core/eval/sentences.json` | (v0.3: measured pass rates) |
| Behaviour contract and black-box checks | `SPEC.md`, `checks/` | `verify.py` |

`MunshiCore` uses Foundation only (no AppKit/UIKit), so the iPhone app can link it as it is. Windows
and Android re-implement these few hundred lines in their own language and must pass the same checks.

## Pipeline

1. Trim the selected text. If nothing is left, return the selection unchanged and do not call the model.
2. Send exactly two messages to the local model:
   - system: the mode's prompt from `core/prompts/`,
   - user: `<text>` + newline + the trimmed text + newline + `</text>`.
   Temperature 0.2, no streaming.
3. Clean the reply: trim; strip an echoed `<text>`/`</text>`; strip a wrapping code fence; strip
   wrapping straight or curly quotes unless the original started with one.
4. Empty reply: fail, change nothing.
5. Edit check (n = input length, m = reply length, in characters). Fix: `0.5n − 20 ≤ m ≤ 1.5n + 20`.
   Polish: `0.3n − 20 ≤ m ≤ 3n + 40`. Outside the range: fail, change nothing (the model answered or
   obeyed the text instead of editing it).
6. Put back the whitespace that surrounded the original selection.

## Inference backend

The pipeline talks to the model through one interface, `InferenceBackend.complete(system, user) → reply`:

| Platform | Backend |
|---|---|
| macOS (now) | llama.cpp `llama-server` bundled in the app, started as a child process on `127.0.0.1` |
| Windows | the same `llama-server` (Windows build), same HTTP contract |
| iPhone | llama.cpp linked as a library, in-process (iOS does not allow helper processes) |
| Android | llama.cpp through the NDK, in-process |

Text never leaves the device on any platform: the only network traffic is the one-time model
download and sign-in.

## Model catalogue

`catalog.json` lists models with `id`, `name`, `file`, `url` (https), `sha256`, `size_bytes`,
`min_ram_gb` and `recommended_ram_gb`. Today it ships inside the app; later it comes from the
control plane, per platform and device class.

- **Fits**: `min_ram_gb ≤` device memory in GB.
- **Recommended**: among fitting models, the highest `recommended_ram_gb ≤` memory; if none, the
  fitting model with the lowest `min_ram_gb`.
- **Installed**: the file exists in the models folder with exactly `size_bytes`.
- **In use**: the user's pick if installed, else the recommended model if installed, else the first installed one.
- Downloads happen only after the user agrees, go to a temporary file, and are kept only if size
  and SHA-256 match.

Phones will need their own, smaller entries (memory budgets for an app are far below device RAM).

## Command-line contract

The macOS app also runs as a command (`Munshi --models`, `--download <id> --accept`, `--use <id>`,
`--fix "<text>"`, `--polish "<text>"`). The frozen checks drive Munshi through this interface, so
the Windows build should offer the same commands and can then be verified by the same checks.
Phones cannot, so their shared logic is checked through the core's own tests instead.
