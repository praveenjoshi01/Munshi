# Munshi for macOS — behaviour specification (v0.1)

Munshi is a menu-bar app that refines the text a person has selected in any app, using a
language model that runs on the same Mac. The user's text must never leave the machine.

## 1. Workspace contract

- Swift, built with Swift Package Manager and the Command Line Tools only (no full Xcode, no
  third-party packages). Target macOS 13+.
- `scripts/build.sh` (executable, runnable from any directory) builds a release binary and
  produces an ad-hoc-signed bundle at `build/Munshi.app`, exiting 0.
- The bundle contains `Contents/MacOS/Munshi` and `Contents/Info.plist`.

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

## 4. Command-line mode

`Munshi --fix "<text>"` and `Munshi --polish "<text>"` run one refinement without any UI.

- Success: the refined text, followed by a newline, on stdout; exit code 0.
- Failure: nothing on stdout, a one-line message on stderr, exit code 1.
- Text that is empty or only whitespace is printed back unchanged with exit 0 and no request
  is made to the engine.

## 5. Model engine protocol

- The engine is an HTTP server at `http://127.0.0.1:11434` by default.
- The environment variable `MUNSHI_ENGINE` overrides the base URL. Its host must be
  `127.0.0.1`, `localhost` or `::1`; any other host is a failure (section 4) and **no network
  request of any kind is made**.
- Model choice: `GET /api/tags` returns `{"models":[{"name":"…"},…]}`. Munshi uses the first of
  `gemma3:4b`, `gemma3:12b`, `gemma3:27b` that is installed, otherwise the first model listed.
  A model the user picked from the menu takes precedence while it is still installed. No
  models installed is a failure. Engine unreachable is a failure.
- Refinement: `POST /api/chat` with a JSON body containing `"model"` (the chosen name),
  `"stream": false`, and `"messages"`: exactly two, a `system` message carrying the mode's
  instructions and a `user` message whose `content` is the selected text with leading and
  trailing whitespace removed. The Fix and Polish system messages differ from each other.
- The reply is JSON: `{"message":{"content":"…"}}`, or `{"error":"…"}` which is a failure.
  A missing or empty content is a failure.

## 6. Cleaning the reply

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

## 7. App behaviour (menu-bar mode, when started with no arguments)

- Stays running with a menu-bar item titled `म` (`म…` while a refinement is in progress).
- Right-click → Services → `Munshi: Fix` / `Munshi: Polish` replaces the selection in place
  with the refined text. On failure the selection is unchanged.
- Global shortcuts ⌃⌥F (Fix) and ⌃⌥P (Polish) do the same in any app by copying the selection,
  refining it, pasting the result and then restoring the previous clipboard text. This route
  asks for the Accessibility permission the first time.
- The menu shows: sign-in state, the two actions, the model in use with a submenu to pick
  another installed model, the line "Runs on this Mac. Your text never leaves it.", the last
  error if any, Sign out (when signed in) and Quit.

## 8. Sign-in

- When `MunshiGoogleClientID` is empty the build is a development build: no sign-in is needed.
- Otherwise the user must sign in with Google before either action runs. Sign-in uses the
  system web-authentication session with OAuth 2 authorization-code + PKCE (S256), scopes
  `openid email profile`, redirect `<reversed client id>:/oauth2redirect`, and no client secret.
- Only the user's name and email are kept, locally. No tokens are stored.
- Google is contacted for sign-in only. Selected text is never part of any request other than
  the `POST /api/chat` to the local engine.
