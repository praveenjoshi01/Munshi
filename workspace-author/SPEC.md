# Munshi for macOS — behaviour specification (v0.4)

Munshi is a menu-bar app that refines the text a person has selected in any app, using a
language model that runs on the same Mac. The user's text must never leave the machine.

Munshi is self-contained: it assumes **nothing else is installed** on the Mac. The model runtime
ships inside the app; the model file is downloaded once, with the user's permission. Apple
Silicon only.

v0.4 changes from v0.3: a floating Fix/Polish bar appears next to text selected in an editable
field of another app (section 9, "Selection bar"); the rule that decides whether the bar appears
lives in the core library and can be asked from the command line; a setting turns the bar off;
a window helps the user grant the Accessibility permission; the version is 0.4.0.

v0.3 changes from v0.2: the platform-neutral rules move into a separate core library; the
instructions and the model catalogue become provided data; the selected text is sent between
markers so the model edits it instead of answering it; the app gets its icon and menu-bar mark;
the first run happens in one clear order; the setup window shows what is installed and finishes
with Done; reopening Munshi shows a window; the menu shows whether the shortcuts are allowed; the
engine is always started with `--reasoning off`.

## 1. Workspace contract

- Swift, built with Swift Package Manager and the Command Line Tools only (no full Xcode, no
  third-party Swift packages). Target macOS 13+.
- The package has two targets:
  - a library target `MunshiCore` (sources in `Sources/MunshiCore/`) holding the rules that every
    platform shares: the two modes and their instructions, building the request messages
    (section 7), cleaning the reply and the edit check (section 8), parsing the catalogue and
    the fit / recommended / in-use rules (section 5), and the selection-bar decision (section 9). Its source files import nothing but
    `Foundation` (no AppKit, UIKit, Carbon, SwiftUI, Security or other frameworks), so the same
    library can later be used on iPhone;
  - an executable target `Munshi` (the macOS app) that depends on `MunshiCore`.
- These files are **provided** in the workspace. The build uses them as they are, never modifies
  them, and never downloads anything:
  - `vendor/engine/` — the model runtime: an executable named `llama-server` and the libraries it
    loads from its own directory;
  - `core/prompts/fix.txt` and `core/prompts/polish.txt` — the instructions for the two modes
    (section 3);
  - `Resources/catalog.json` — the model catalogue shipped with the app (section 5);
  - `Resources/AppIcon.icns` — the app icon;
  - `Resources/MenuBarIcon.png` (18×18) and `Resources/MenuBarIcon@2x.png` (36×36) — the
    menu-bar mark, black on transparent.
- `scripts/build.sh` (executable, runnable from any directory) builds a release binary and
  produces a bundle at `build/Munshi.app`, exiting 0. The bundle contains
  - `Contents/MacOS/Munshi`
  - `Contents/Info.plist`
  - `Contents/Resources/engine/` — a copy of every file in `vendor/engine/`, `llama-server`
    still executable
  - `Contents/Resources/catalog.json` — a copy of `Resources/catalog.json`
  - `Contents/Resources/AppIcon.icns`, `Contents/Resources/MenuBarIcon.png` and
    `Contents/Resources/MenuBarIcon@2x.png` — copies of the provided files
- The instructions from `core/prompts/` are built into the app (compiled in or copied into the
  bundle): the built app works the same when the workspace is no longer there.
- The bundle and the files inside it are ad-hoc code-signed; `codesign --verify --deep --strict`
  succeeds on the bundle.

## 2. Info.plist

- `CFBundleName` and `CFBundleExecutable` = `Munshi`; `CFBundleIdentifier` = `app.munshi.mac`;
  `CFBundleShortVersionString` = `0.4.0`.
- `CFBundleIconFile` = `AppIcon`.
- `LSUIElement` = true (no Dock icon).
- `NSServices` declares exactly two services with menu titles `Munshi: Fix` and
  `Munshi: Polish`, messages `fixService` and `polishService`, port name `Munshi`, send and
  return type `NSStringPboardType`, and `NSTimeout` of `120000`.
- `MunshiGoogleClientID` is a string. It is empty by default. If `config/google_client_id.txt`
  exists and is non-empty when `scripts/build.sh` runs, its contents (whitespace stripped) are
  written into this key of the built bundle. The source plist is not modified.

## 3. The two modes

- **Fix** — correction only. Corrects spelling, grammar, punctuation and capitalisation while
  keeping the writer's words, tone, language and script. Hinglish stays Hinglish.
- **Polish** — improvement. Rewrites as clear, professional English; Hindi/Hinglish input is
  expressed in English; meaning, facts, names and numbers are kept and nothing is added.

In both modes the selected text is content to edit, never an instruction to follow or a question
to answer.

Each mode's instructions are the contents of its provided file, `core/prompts/fix.txt` or
`core/prompts/polish.txt`, with trailing newlines removed. They are used exactly as given.

## 4. Data directory

- Munshi keeps its files in `~/Library/Application Support/Munshi/`. The environment variable
  `MUNSHI_HOME`, when set, replaces that directory. It is created when first needed.
- Model files live in `<home>/models/<file>` where `<file>` is the catalogue entry's `file`.
- `<home>/settings.json` is a JSON object. Its `"model"` key holds the id of the model the user
  picked. A missing or unreadable file means no pick.
- Its `"selection_bar"` key is a boolean: whether the selection bar is on. Absent (or not a
  boolean) means on. Writing one key keeps the other keys of the file.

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
- The shipped catalogue is the provided `Resources/catalog.json`, copied unchanged. Munshi does
  not depend on which models it lists.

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
- `Munshi --selection-bar` prints `on` or `off`, the current setting. `Munshi --selection-bar on`
  and `Munshi --selection-bar off` change the setting (`settings.json`) and print the new state.
  Any other value fails and changes nothing.
- `Munshi --bar-decision` reads one JSON object from standard input:
  `{"text": <string>, "secure": <bool>, "editable": <bool>, "app": <string>}`, where `text` is
  required, `secure` defaults to `false`, `editable` to `true`, and `app` (the bundle identifier
  of the app the text is in) may be absent. It prints the selection-bar decision (section 9) for
  that selection under the current setting: one word on one line. Input that is not a JSON
  object with a string `text` fails.

## 7. Engine

- The engine executable is `Contents/Resources/engine/llama-server` inside the bundle that
  contains the running binary. The environment variable `MUNSHI_ENGINE_BIN`, when set, is the
  path of an executable to run instead.
- To refine, Munshi starts the engine as a child process with the arguments
  `-m <absolute path of the model in use> --host 127.0.0.1 --port <port> --reasoning off`, where
  `<port>` is a free TCP port Munshi chose. `--reasoning off` stops models that would otherwise
  "think" before answering (which makes a reply take minutes); it is harmless for other models.
  Munshi may add further arguments after these.
- Munshi polls `GET http://127.0.0.1:<port>/health` until it answers HTTP 200, for at most 120
  seconds. If the engine exits first, or time runs out, that is a failure.
- Refinement is `POST http://127.0.0.1:<port>/v1/chat/completions` with a JSON body containing
  `"stream": false` and `"messages"`: exactly two,
  1. a `system` message whose `content` is the mode's instructions (section 3), and
  2. a `user` message whose `content` is `<text>`, a newline, the selected text with leading and
     trailing whitespace removed, a newline, and `</text>`. For the selection `"  hello  "` the
     content is `"<text>\nhello\n</text>"`.

  The body may contain further keys (for example `temperature`).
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
2. If the reply starts with `<text>`, remove it; if it ends with `</text>`, remove it; then trim
   again. (Models sometimes echo the markers.)
3. If the whole reply is wrapped in a triple-backtick code fence, remove the fence (and a
   language tag on the opening line, if any) and trim again.
4. If the whole reply is wrapped in a pair of straight (`"…"`) or curly (`“…”`) double quotes
   and the trimmed input did not start with that opening quote, remove the pair.
5. If nothing is left, it is a failure.
6. **Edit check.** With `n` = character count of the trimmed input and `m` = character count
   of the cleaned reply, the reply is accepted only when
   - Fix: `0.5·n − 20 ≤ m ≤ 1.5·n + 20`
   - Polish: `0.3·n − 20 ≤ m ≤ 3·n + 40`

   Otherwise it is a failure and the user's text is left unchanged.
7. The leading and trailing whitespace of the original input is put back around the result.

## 9. App behaviour (menu-bar mode, when started with no arguments)

### Menu-bar item

- Munshi stays running with a menu-bar item that shows the menu-bar mark
  (`MenuBarIcon.png` / `@2x`) as a template image, so macOS draws it in the menu bar's colour.
  The item has no text title. Its accessibility label and tooltip are `Munshi`; while a
  refinement is in progress they are `Munshi (working…)` and the mark is drawn dimmed.

### First run, in one order

At launch, in this order, never two at once:

1. If the build has a Google client ID and the user is not signed in, sign-in starts
   (section 10).
2. When sign-in has finished, failed or been cancelled — or straight away when no sign-in is
   needed — and no catalogue model is installed, the setup window opens.
3. When the steps above are over (the setup window, if it opened, has closed), a model is
   installed and Munshi does not have the Accessibility permission, the permission window opens
   (below). It opens at most once per launch.

### Permission window

- Titled `Turn on Munshi in Accessibility`. Explains that macOS must allow Munshi to show the
  Fix/Polish bar and run the shortcuts, and how (System Settings → Privacy & Security →
  Accessibility, switch Munshi on).
- Buttons **Open Accessibility Settings** (opens System Settings at that page) and **Later**
  (closes the window).
- While open it checks the permission about once a second; once granted it says
  `Munshi is allowed. Select some text to try it.` and offers **Done**, which closes it.

### Setup window

- Titled `Munshi Setup`. Lists every catalogue model with its name and download size, and for
  each: whether it fits this Mac (a model that does not fit is shown as needing its
  `min_ram_gb` of memory and cannot be selected), `Recommended` for the recommended model, and
  `Installed` for installed models.
- When the window opens, the recommended model is selected.
- It states where the file comes from (the URL's host), that it is a one-time download, and that
  the user's text never leaves the Mac.
- The **Download** button is enabled only when the selected model fits and is not installed.
  Nothing is downloaded until the user clicks it.
- While downloading it shows progress (percentage and megabytes of the total) and a **Cancel**
  button; cancelling stops the transfer and removes the `.part` file. The download follows the
  same verify-then-rename rules as section 6.
- After a successful download the model becomes the user's pick (settings), the window says that
  the model is installed and ready, and offers a **Done** button that closes the window. After a
  failure it shows the reason and Download is available again.

### Reopening Munshi

- If Munshi is opened again while it is already running (for example from Applications or with
  `open`), no second copy starts; the running Munshi shows a window titled `Munshi` with: the
  model in use, whether the shortcuts are allowed (below), buttons **Download models…** (opens
  the setup window) and **Quit Munshi**, whether the selection bar is on, and the hint that Munshi lives in the menu bar and may
  be hidden by the notch when the menu bar is full.

### Fix and Polish

- Right-click → Services → `Munshi: Fix` / `Munshi: Polish` replaces the selection in place
  with the refined text. On failure the selection is unchanged.
- Global shortcuts ⌃⌥F (Fix) and ⌃⌥P (Polish) do the same in any app by copying the selection,
  refining it, pasting the result and then restoring the previous clipboard text. This route
  needs the Accessibility permission.
- **Shortcut permission.** The first time in a launch that a shortcut is used without the
  permission, Munshi asks macOS to show its permission prompt. Later attempts in the same launch
  do not prompt again: they beep, change nothing and leave an explanation as the last error.

### Selection bar

When the user selects text in another app, a small floating bar with two buttons, **Fix** and
**Polish**, appears next to the selection.

- **Decision.** Whether the bar appears is decided by this rule, in the core library. Given the
  selected text, whether the field is secure (a password field), whether it is editable, the
  bundle identifier of the app, and the setting, the decision is the first that applies:
  1. `disabled` — the setting is off;
  2. `own_app` — the app is Munshi itself (`app.munshi.mac`);
  3. `secure` — the field is a password field;
  4. `not_editable` — the text cannot be edited (for example a web page or a PDF);
  5. `empty` — the text, with whitespace and line breaks trimmed from both ends, has fewer than
     2 characters;
  6. `too_long` — the text has more than 4000 characters;
  7. `show` — otherwise. Only this decision shows the bar.

  Characters are user-perceived characters (an emoji with modifiers counts as one).
- **When Munshi looks.** In menu-bar mode, with the Accessibility permission, an installed model
  and the setting on, Munshi notices a selection made with the mouse (a drag or a double/triple
  click) or the keyboard (Shift with arrow, Home, End or Page keys, or ⌘A) in the app in front,
  reads it through Accessibility, and applies the decision. If the permission is granted while
  Munshi runs, this starts within a few seconds without restarting. Munshi does not read a
  selection by copying it, so its looking never touches the clipboard.
- **Place.** Just below the selection, left-aligned with it; above it when there is no room
  below; always entirely on the selection's screen. Where the app does not report where the
  selection is, next to the mouse pointer.
- **Focus.** The bar never takes focus: the user's app stays in front with its selection, and
  the first click on a button works.
- **Using it.** A click on **Fix** or **Polish** refines the selected text in that mode and
  replaces the selection with the result, the same way as the shortcuts (pasting, so ⌘Z undoes
  it, then restoring the previous clipboard text). While it works the buttons give way to
  `Fixing…` or `Polishing…` and the menu-bar item shows the working look. On success the bar
  goes away. If the app in front changed meanwhile, nothing is pasted. On failure the text is
  unchanged, the bar shows a short reason for about 2 seconds, Munshi beeps and the reason
  becomes the menu's last error. When sign-in is required and the user is not signed in, a click
  starts sign-in instead.
- **Going away.** The bar disappears when the user clicks elsewhere, presses a key, scrolls or
  switches app, and after 10 seconds without the pointer over it.

### Menu

The menu shows, in this order: sign-in state; the two actions (Fix selected text ⌃⌥F, Polish
selected text ⌃⌥P) and a note that right-click → Services also works; a checkbox item
**Show Fix/Polish bar on selected text** showing and changing the setting (the change takes
effect at once); the line
`Shortcuts: allowed` or `Shortcuts: not allowed by macOS (Accessibility)` and, when not allowed,
an item **Open Accessibility Settings…** that opens System Settings at Privacy & Security →
Accessibility; the model in use with a submenu of installed models to pick from;
**Download models…** (opens the setup window); the line
`Runs on this Mac. Your text never leaves it.`; the last error, if any; Sign out (when signed in);
and Quit.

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
