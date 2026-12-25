# Munshi roadmap

Munshi: write it your way, and Munshi makes it right, on your device, privately. Two functions,
**Fix** and **Polish**, with an AI model that runs on the user's device. Text never leaves it.

Platform order: **macOS → Windows → iPhone → Android**, then voice.

Every release goes through the same process: the behaviour spec is updated, the test designer
writes and freezes black-box checks against the original, an author rebuilds from the spec alone,
and the plain-code verifier must pass (see the README).

## Done

### v0.1: macOS prototype
- Menu-bar app (`म`), Fix and Polish through right-click Services and ⌃⌥F / ⌃⌥P.
- Optional Google sign-in (OAuth 2 + PKCE, name and email only).
- Used a locally installed Ollama.

### v0.2: self-contained macOS app
- Nothing preinstalled: llama.cpp runtime bundled inside the app, started on `127.0.0.1` only.
- Model list fitted to the Mac's memory, with a recommendation; download only after consent, with
  size and SHA-256 verification.
- 19 frozen checks; an independent build from the spec passed all 19.

### Since v0.2 (in the original, to be carried into the v0.3 spec)
- Selected text sent between `<text>` markers, so models edit questions and instructions instead of answering them.
- App icon and logo.
- Stable local code signing (`scripts/make_signing_cert.sh`, `scripts/install.sh`), so the shortcut
  permission survives updates; menu shows whether shortcuts are allowed; one permission prompt per launch.
- Shared core split out for the other platforms (`core/`, `Sources/MunshiCore`).
- Getting-started page for building from GitHub (`docs/index.html`).

### v0.3: quality and first run (macOS), done
- **Edit, never answer.** The `<text>` request format is in the spec and checks; `core/eval/sentences.json`
  with `scripts/eval_models.py` measures each model (25 cases, Fix and Polish).
- **Models on evidence.** Bake-off of Gemma 3 1B/4B/12B, Qwen 3.5 4B/9B and Gemma 4 E4B/12B, 3 runs each.
  Shipped: **Gemma 4 E4B** (4.6 GB, about 98% correct, 0.4 s) as the default, and **Gemma 4 12B**
  (7.2 GB, no mistakes, 0.9 s) recommended on Macs with 24 GB or more. Both Apache 2.0.
  The engine runs with reasoning off (thinking models otherwise take minutes per request).
- **First run.** Setup window with sizes, installed marks, progress and Done; one order for sign-in,
  model and shortcut permission; reopening from Applications shows a window; menu-bar icon from the logo.
- **Pipeline back in line.** Spec v0.3 covers everything above; 20 checks re-frozen, every feature
  switched off is caught; the independent build passes.

### v0.4: Fix and Polish next to the selection (macOS), done
- A floating **Fix / Polish** bar appears just under text selected in an editable field of any app,
  without taking focus; clicking pastes the result (⌘Z undoes it) and restores the clipboard.
- Not shown in password fields, on read-only text, in Munshi itself, or for selections under
  2 or over 4000 characters; this decision lives in the shared core (`--bar-decision`).
- Menu checkbox and `--selection-bar on|off`; a window guides the Accessibility permission.
- Spec v0.4, 22 frozen checks; original and independent build both pass 22/22.

## Next

### Public macOS release (waits for Apple Developer Program enrolment)
- Until then: users build from GitHub with `scripts/install.sh` (see `docs/index.html`).
- Enrol in the Apple Developer Program ($99/year): individual (fast, personal name shown) or
  organisation (company name shown, needs a D-U-N-S number).
- Developer ID signing with hardened runtime; notarisation and stapling (`notarytool` and `stapler`
  are already available with the Command Line Tools); disk image with a drag-to-Applications layout.
- Publish on GitHub Releases plus a download page; automatic updates (Sparkle).
- Not the Mac App Store: its sandbox does not allow reading and replacing text in other apps.
- Google sign-in to production: homepage, privacy policy, verified domain.
- Privacy policy (the core of the "privacy by design" promise).
- Model hosting on our own CDN instead of Hugging Face at scale; show model licence terms.

## Later

### Control plane
- Model catalogue served from the cloud per platform and device class, instead of the list shipped
  in the app. The app still verifies every download against size and SHA-256.
- No text or usage content ever goes to the control plane.

### Windows
- Native shell: tray icon, global shortcuts, text capture with simulated copy/paste, a
  right-click/selection entry where Windows allows it.
- Same runtime (llama.cpp `llama-server`, Windows build, CPU/Vulkan/CUDA), same HTTP contract.
- Re-implements the small shared core (`core/README.md`) and offers the same command-line
  interface (`--models`, `--download`, `--use`, `--fix`, `--polish`), so the existing black-box
  checks can verify it.
- Signed installer (code-signing certificate; MSIX or a standard installer).

### iPhone
- Delivered as a custom keyboard and/or a share/action extension (iOS does not let apps read other
  apps' text directly).
- llama.cpp linked in-process (no helper processes on iOS); `MunshiCore` reused unchanged (it
  depends on Foundation only).
- Small models only: memory limits for apps and extensions are far below the device's RAM.
- App Store distribution.

### Android
- A text-selection action ("Fix" / "Polish" in the selection menu via `PROCESS_TEXT`) and/or a
  keyboard.
- llama.cpp through the NDK, in-process; shared core re-implemented in Kotlin.
- Play Store distribution.

### Voice
- Speak in Hindi, Hinglish or English, get polished English text, still on device.
