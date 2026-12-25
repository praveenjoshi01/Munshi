# Munshi

<img src="design/logo/munshi-icon-512.png" width="128" alt="Munshi icon" align="right">

Write it your way. Munshi makes it right, on your device, privately.

A *munshi* was the trusted scribe who turned what you said into a well-written letter. Munshi does the same for what you type on your Mac, with an AI model that runs on the Mac itself: your text never leaves it.

- **Fix**: corrects spelling, grammar and punctuation and keeps your own words and tone. Hinglish stays Hinglish.
- **Polish**: rewrites your text as clear, professional English, including from Hindi or Hinglish.

Select text in an editable field and a small **Fix / Polish** bar appears next to it (turn it off from the menu). Or press **⌃⌥F** (Fix) or **⌃⌥P** (Polish), or right-click → **Services → Munshi: Fix / Munshi: Polish**. The selection is replaced in place.

Status: macOS preview (v0.2). Windows, iPhone and Android follow, in that order: see the [roadmap](ROADMAP.md).

**New here? Follow the [getting-started guide](https://praveenjoshi01.github.io/Munshi/)** to build and install Munshi from this repository in about ten minutes.

## How it works

- A menu-bar app (`म`) written in Swift with AppKit, built with SwiftPM and the Command Line Tools (no Xcode needed).
- The model runtime, [llama.cpp](https://github.com/ggml-org/llama.cpp)'s `llama-server`, is bundled inside the app and started on `127.0.0.1` only.
- Nothing needs to be preinstalled. On first launch Munshi lists the models that fit the Mac's memory, recommends one, and downloads it only after the user clicks Download. Every download is checked against a fixed size and SHA-256.
- The model list lives in `Resources/catalog.json`; later it will come from a control plane.
- Optional Google sign-in (OAuth 2 with PKCE, no client secret) keeps only the user's name and email.

## Build

Requirements: a Mac with Apple silicon, macOS 13 or later, and the Command Line Tools (`xcode-select --install`).

```bash
scripts/make_signing_cert.sh   # optional, once per Mac: keeps the shortcut permission across updates
scripts/install.sh             # fetches the runtime, builds, installs to /Applications and opens Munshi
```

`scripts/install.sh` runs these, which you can also run on their own:

```bash
scripts/fetch_engine.sh        # downloads and verifies the llama.cpp runtime into vendor/engine/
scripts/build.sh               # builds build/Munshi.app (ad-hoc signed)
```

Optional Google sign-in: create an OAuth client of type *iOS* with bundle ID `app.munshi.mac` and put its client ID on one line in `config/google_client_id.txt` (ignored by git). Without it the app runs with no sign-in.

Command-line use of the built app:

```bash
build/Munshi.app/Contents/MacOS/Munshi --models                     # models for this Mac, as JSON
build/Munshi.app/Contents/MacOS/Munshi --download gemma4-e4b --accept
build/Munshi.app/Contents/MacOS/Munshi --fix "i has went to office yesterday"
build/Munshi.app/Contents/MacOS/Munshi --polish "kal meeting hai, sab log time pe aa jana"
```

## Code layout

| Path | What it is |
|---|---|
| `core/` | What every platform shares: the Fix/Polish prompts, the pipeline and catalogue rules ([core/README.md](core/README.md)), real-model test sentences |
| `Sources/MunshiCore/` | That core in Swift, Foundation only (reusable on iPhone); prompts generated from `core/prompts/` |
| `Sources/Munshi/` | The macOS app: menu bar, selection bar, Services, shortcuts, setup window, engine process, downloads, sign-in |
| `Resources/` | Info.plist, model catalogue, app icon |
| `scripts/` | Build, install, engine fetch, signing certificate, icon and prompt generators |
| `docs/` | Getting-started page |
| `design/logo/` | Logo and icon sources |
| `SPEC.md`, `checks/`, `verify.py` | Behaviour spec, frozen black-box checks, verifier |

## How it is built and checked

Development follows a three-role process:

1. **Test designer** works only on the original implementation in this repository. It writes black-box checks, switches each feature off in turn, and adds a check whenever nothing fails. The checks are then frozen (`checks/FROZEN.sha256`).
2. **Author** implements the app independently in an empty workspace from the behaviour specification (`SPEC.md`) alone, with no test files. Its v0.2 build is in `workspace-author/`.
3. **Verifier** (`verify.py`, plain code) refuses to run if the frozen checks were changed, runs them, and reports only which checks failed and a one-line reason.

```bash
python3 verify.py .                   # the original
python3 verify.py workspace-author    # the independent build
```

`SPEC-v0.1.md` and `checks-v0.1/` keep the first round for reference.

## Known limitations

- Small models occasionally answer the selected text instead of editing it. The request marks the text as material to edit, and the edit check refuses replies that aren't edits; on the default Gemma 4 E4B model this leaves about 2% of cases wrong in `scripts/eval_models.py` (none on Gemma 4 12B).
- The right-click Services menu is unreliable in apps that draw their own menus (Chrome, Slack, VS Code); the shortcuts work there.

## Licences

The bundled runtime is llama.cpp (MIT, `vendor/engine/LICENSE` after fetching). Models are downloaded from Hugging Face under their own licences (the default Gemma 4 models: Apache 2.0).
