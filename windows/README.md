# Munshi for Windows

Select text in any app and press **Ctrl+Alt+F** (Fix) or **Ctrl+Alt+P** (Polish). An AI model that runs
on this PC writes the new text, and you decide whether to insert it. Your text never leaves the PC.

Status: preview (0.2).

- **Fix** corrects spelling and grammar and keeps your own words. **Polish** rewrites as clear English.
- The new text appears in a panel on the right of the screen, away from your text. Drag it by its title to
  move it. Choose **Insert** (Ctrl+Alt+Enter) or **Don't insert** (Ctrl+Alt+X).
- In the panel you can also choose a feeling: Original, Friendly, Polite, Professional, Confident,
  Apologetic or Excited.
- To insert the text without being asked, turn off **Ask me before inserting** in the Munshi window.

- When you select text with the mouse, a small hint next to it shows the two shortcuts. To switch it off, use
  **Show shortcuts when I select text** in the Munshi window.

## Build and run

Needs 64-bit Windows 10 or 11 and [Node.js](https://nodejs.org) 22.12 or later. In this folder:

```powershell
npm install
npm run engine    # once: downloads and verifies the llama.cpp runtime into vendor/engine/
npm run dev       # runs Munshi from the source
npm run dist      # builds the installer, dist/Munshi-Setup-<version>.exe
```

`npm test` runs the unit tests. On Linux, macOS or WSL, `scripts/run-checks.sh <path of the Mac
repository>` also runs the Mac project's black-box checks that apply to Windows. Check 06 needs macOS's
`sysctl`, and check 13 needs IPv6 on the loopback address.

The installed app has a command line with the same commands as the Mac app:

```powershell
cd "$env:LOCALAPPDATA\Programs\munshi-windows"
.\munshi-cli --models
.\munshi-cli --fix "i has went to office yesterday"
```

## Code layout

| Path | What it is |
|---|---|
| `shared/` | The Fix and Polish instructions, the model list and the logo, copied unchanged from the Mac repository |
| `src/core/` | The rules in TypeScript: reply cleaning, edit check, model choice, feelings (`tones.ts`) |
| `src/main/` | The app: tray and shortcuts (`index.ts`), the text being worked on (`job.ts`), the hint (`hints.ts`), copy and paste (`selection.ts`, `clipboard.ts`, `win32.ts`), engine process, downloads, command line |
| `src/renderer/` | The window, and the status card and preview panel (`Pill.tsx`), in React and Tailwind |
| `scripts/` | Engine download, command-line launcher, black-box checks |

Models and settings are in `%LOCALAPPDATA%\Munshi`. Uninstalling the app leaves them there; delete
the folder to free the space. `munshi.log` there records events such as errors and restarts, never your text.

## Known limitations

- The engine runs on the processor only, so a reply can take from a few seconds to a minute or more on a
  laptop, and so can each new feeling. The model loads when Munshi starts.
- The installer is not signed, so Windows SmartScreen warns about it (More info, then Run anyway).
- Windows does not let Munshi type into apps that run as administrator.
- Munshi presses Ctrl+C to read your selection. In a terminal, Ctrl+C with nothing selected stops the
  running command.
- **Insert** pastes into the window your text came from. If you clicked elsewhere in that window meanwhile,
  the text goes there. Ctrl+Z undoes it.
- The text you select passes through the clipboard. Munshi keeps its own result out of the Windows
  clipboard history, but the app you copy from may not do the same for the original.
- For the hint, Munshi checks the position, the button and the shape of the mouse pointer up to 20 times a second while
  it is ready. It does not read the text, the clipboard or the keys for that. The hint stays away in apps with a
  text pointer of their own, and when you select with the keyboard.
- No right-click menu entry and no Google sign-in yet.

## Origin and licences

Munshi began as a Mac app, [praveenjoshi01/Munshi](https://github.com/praveenjoshi01/Munshi). The
instructions, the model list, the logo and the rules for handling text come from there. Neither that
repository nor this one has a licence file yet.

The bundled runtime is llama.cpp (MIT, `scripts/LICENSE-llama.cpp`). Models are downloaded from Hugging
Face under their own licences (the Gemma 4 models: Apache 2.0).
