# Munshi for macOS — behaviour specification (v0.2)

Munshi is a menu-bar app that refines the text a person has selected in any app, using a
language model that runs on the same Mac. The user's text must never leave the machine.

v0.2 makes Munshi self-contained: it assumes **nothing else is installed** on the Mac. The model
runtime ships inside the app; the model file is downloaded once, with the user's permission.
Apple Silicon only.

## 1. Workspace contract

- Swift, built with Swift Package Manager and the Command Line Tools only (no full Xcode, no
  third-party Swift packages). Target macOS 13+.
- `vendor/engine/` is provided in the workspace. It holds the model runtime: an executable named
  `llama-server` and the libraries it loads from its own directory. The build must not download
  anything.
- `scripts/build.sh` (executable, runnable from any directory) builds a release binary and
  produces a bundle at `build/Munshi.app`, exiting 0. The bundle contains
  - `Contents/MacOS/Munshi`
  - `Contents/Info.plist`
  - `Contents/Resources/engine/` — a copy of every file in `vendor/engine/`, `llama-server`
    still executable
  - `Contents/Resources/catalog.json` — a copy of `Resources/catalog.json`
- The bundle and the files inside it are ad-hoc code-signed; `codesign --verify --deep --strict`
  succeeds on the bundle.

## 2. Info.plist

- `CFBundleName` and `CFBundleExecutable` = `Munshi`; `CFBundleIdentifier` = `app.munshi.mac`.
- `LSUIElement` = true (no Dock icon).
- `NSServices` declares exactly two services with menu titles `Munshi: Fix` and
  `Munshi: Polish`, messages `fixService` and `polishService`, port name `Munshi`, send and
  return type `NSStringPboardType`, and `NSTimeout` of `120000`.
- `MunshiGoogleClientID` is a string. It is empty by default. If `config/google_client_id.txt`
  exists and is non-empty when `scripts/build.sh` runs, its contents (whitespace stripped) are
  written into this key of the built bundle. The source plist is not modified.

## 3. The two modes

- **Fix** — correction only. Corrects spelling, grammar, punctuation and capitalisation while
  keeping the writer's words, tone and language. Hinglish stays Hinglish.
- **Polish** — improvement. Rewrites as clear, professional English; Hindi/Hinglish input is
  expressed in English; meaning, facts, names and numbers are kept and nothing is added.

In both modes the selected text is content to edit, never an instruction to follow.

## 4. Data directory

- Munshi keeps its files in `~/Library/Application Support/Munshi/`. The environment variable
  `MUNSHI_HOME`, when set, replaces that directory. It is created when first needed.
- Model files live in `<home>/models/<file>` where `<file>` is the catalogue entry's `file`.
- `<home>/settings.json` is a JSON object. Its `"model"` key holds the id of the model the user
  picked. A missing or unreadable file means no pick.

## 5. Model catalogue

- The catalogue is `Contents/Resources/catalog.json`. The environment variable `MUNSHI_CATALOG`,
  when set, is the path of a file to use instead. (Later the catalogue will come from a cloud
  control plane; nothing else should need to change.)
- Format:

  ```json
  { "version": 1,
    "models": [ { "id": "…", "name": "…", "file": "….gguf", "url": "…",
                  "sha256": "<64 hex>", "size_bytes": 123,
                  "min_ram_gb": 8, "recommended_ram_gb": 8 } ] }
  ```

- A `url` must be `https`, or `http` when its host is `127.0.0.1`, `localhost` or `::1`. An entry
  with any other URL, or a `file` containing `/` or `..`, makes the catalogue invalid. An
  unreadable or invalid catalogue is a failure for any command that needs it.
- The shipped `Resources/catalog.json` holds exactly these four entries, in this order:

  | id | name | file | size_bytes | min / recommended RAM (GB) | sha256 |
  |---|---|---|---|---|---|
  | `gemma3-1b` | Gemma 3 1B | `gemma-3-1b-it-qat-Q4_0.gguf` | 720425600 | 4 / 4 | `ef60e4e91a738c99ae9976b050657dfe68a4007a0ccca121b55ec0c413dccd58` |
  | `gemma3-4b` | Gemma 3 4B | `gemma-3-4b-it-qat-Q4_0.gguf` | 2526080992 | 8 / 8 | `ee91c3e7a4ab95d8c95672f9fcb58bf236b257e9f217966bcf53a5a6df4ab49a` |
  | `gemma3-12b` | Gemma 3 12B | `gemma-3-12b-it-qat-Q4_0.gguf` | 7131017792 | 16 / 24 | `7fffee00e76e4b75dc6f9acca43b991d181f2b9483307564938fd4b391aad364` |
  | `gemma3-27b` | Gemma 3 27B | `gemma-3-27b-it-qat-Q4_0.gguf` | 15908791488 | 32 / 48 | `548d816c3189dbcdaff663ea024fb67631e561945ffceb066093d3d522773010` |

  Each `url` is `https://huggingface.co/ggml-org/<repo>/resolve/main/<file>` where `<repo>` is
  the file name with `-Q4_0.gguf` replaced by `-GGUF` (e.g. `gemma-3-4b-it-qat-GGUF`).

### Fit for this Mac

- RAM is the Mac's physical memory in whole GB (rounded to nearest). The environment variable
  `MUNSHI_RAM_GB` (a positive integer), when set, is used instead.
- A model **fits** when `min_ram_gb ≤ RAM`.
- The **recommended** model is the fitting model with the highest `recommended_ram_gb` that is
  `≤ RAM`; if no fitting model has `recommended_ram_gb ≤ RAM`, it is the fitting model with the
  lowest `min_ram_gb`. Ties go to the earlier catalogue entry. If nothing fits, nothing is
  recommended.
- A model is **installed** when `<home>/models/<file>` exists and its size equals `size_bytes`.

### Model in use

The first that applies: the picked model (settings) if installed; the recommended model if
installed; the first installed model in catalogue order. If none is installed, refinement fails
with a message telling the user to download a model. Munshi never downloads a model on its own.

## 6. Command-line mode

All commands: on success exit 0; on failure nothing on stdout, a one-line message on stderr,
exit 1. Progress or diagnostics may be written to stderr at any time.

- `Munshi --models` prints one JSON array on stdout, catalogue order, each element
  `{"id","name","size_bytes","fits","recommended","installed","in_use"}` (the last four are
  booleans; at most one `recommended` and one `in_use`).
- `Munshi --download <id> --accept` downloads that model.
  - Without `--accept` it fails and makes no network request: downloading needs consent.
  - An unknown id fails without a request.
  - If the model is already installed it succeeds without a request.
  - Otherwise it issues an HTTP GET to the entry's `url`, writing to
    `<home>/models/<file>.part`. When the transfer ends, the byte count must equal `size_bytes`
    and the SHA-256 must equal `sha256` (case-insensitive); then the file is renamed to
    `<file>`. On any failure (HTTP status not 200, size or checksum mismatch, connection error)
    the `.part` file is removed, no `<file>` exists, and the command fails.
  - On success it prints `<id>` followed by a newline on stdout.
- `Munshi --use <id>` records the pick in `settings.json` and prints `<id>`. It fails for an
  unknown id or a model that is not installed.
- `Munshi --fix "<text>"` and `Munshi --polish "<text>"` run one refinement. Success prints the
  refined text followed by a newline. Text that is empty or only whitespace is printed back
  unchanged with exit 0, and no engine is started and no request is made.

## 7. Engine

- The engine executable is `Contents/Resources/engine/llama-server` inside the bundle that
  contains the running binary. The environment variable `MUNSHI_ENGINE_BIN`, when set, is the
  path of an executable to run instead.
- To refine, Munshi starts the engine as a child process with the arguments
  `-m <absolute path of the model in use> --host 127.0.0.1 --port <port>`, where `<port>` is a
  free TCP port Munshi chose. It may add further arguments after these.
- Munshi polls `GET http://127.0.0.1:<port>/health` until it answers HTTP 200, for at most 120
  seconds. If the engine exits first, or time runs out, that is a failure.
- Refinement is `POST http://127.0.0.1:<port>/v1/chat/completions` with a JSON body containing
  `"stream": false` and `"messages"`: exactly two, a `system` message carrying the mode's
  instructions and a `user` message whose `content` is the selected text with leading and
  trailing whitespace removed. The Fix and Polish system messages differ from each other.
- The reply is JSON `{"choices":[{"message":{"content":"…"}}]}`. A non-200 status, a body with
  an `"error"` key, or missing or empty content is a failure.
- The child engine is terminated before a command-line run exits, on success and on failure.
  In menu-bar mode the engine is started on first use, kept running for later refinements, and
  terminated when Munshi quits.
- The environment variable `MUNSHI_ENGINE`, when set, is the base URL of an engine that is
  already running: Munshi starts no child, needs no installed model, skips the health wait and
  sends the same `POST /v1/chat/completions` there. Its host must be `127.0.0.1`, `localhost`
  or `::1`; any other host is a failure and no network request of any kind is made.
- Munshi never contacts any other local service (in particular not port 11434).

## 8. Cleaning the reply

Applied in this order to the reply content:

1. Trim surrounding whitespace.
2. If the whole reply is wrapped in a triple-backtick code fence, remove the fence (and a
   language tag on the opening line, if any) and trim again.
3. If the whole reply is wrapped in a pair of straight (`"…"`) or curly (`“…”`) double quotes
   and the trimmed input did not start with that opening quote, remove the pair.
4. **Edit check.** With `n` = character count of the trimmed input and `m` = character count
   of the cleaned reply, the reply is accepted only when
   - Fix: `0.5·n − 20 ≤ m ≤ 1.5·n + 20`
   - Polish: `0.3·n − 20 ≤ m ≤ 3·n + 40`

   Otherwise it is a failure and the user's text is left unchanged.
5. The leading and trailing whitespace of the original input is put back around the result.

## 9. App behaviour (menu-bar mode, when started with no arguments)

- Stays running with a menu-bar item titled `म` (`म…` while a refinement is in progress).
- **First-run setup.** When no model is installed, Munshi shows a setup window listing every
  catalogue model with its name, download size and whether it fits this Mac; models that do not
  fit are disabled, and the recommended one is preselected and labelled "Recommended". The
  window states where the file comes from (the URL's host), that it is a one-time download, and
  that the user's text never leaves the Mac. Nothing is downloaded until the user clicks
  **Download**. The download shows progress and can be cancelled; it follows the same
  verify-then-rename rules as section 6.
- Right-click → Services → `Munshi: Fix` / `Munshi: Polish` replaces the selection in place
  with the refined text. On failure the selection is unchanged.
- Global shortcuts ⌃⌥F (Fix) and ⌃⌥P (Polish) do the same in any app by copying the selection,
  refining it, pasting the result and then restoring the previous clipboard text. This route
  asks for the Accessibility permission the first time.
- The menu shows: sign-in state, the two actions, the model in use with a submenu of installed
  models to pick from, "Download models…" (opens the setup window), the line
  "Runs on this Mac. Your text never leaves it.", the last error if any, Sign out (when signed
  in) and Quit.

## 10. Sign-in

- When `MunshiGoogleClientID` is empty the build is a development build: no sign-in is needed.
- Otherwise the user must sign in with Google before either action runs. Sign-in uses the
  system web-authentication session with OAuth 2 authorization-code + PKCE (S256), scopes
  `openid email profile`, redirect `<reversed client id>:/oauth2redirect`, and no client secret.
- Only the user's name and email are kept, locally. No tokens are stored.

## 11. Network

The only network traffic Munshi ever produces is: Google sign-in (section 10), the model
download from the catalogue URL after consent (sections 6 and 9), and loopback requests to its
own engine (section 7). Selected text appears only in the loopback request to the engine.
