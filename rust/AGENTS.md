# rust/ - FRIDAY FOR WINDOWS AND LINUX

Tauri 2 app: Rust core plus the React/TypeScript UI in `ui/`. The Mac app stays Swift. Plan: `.omo/plans/friday-windows-linux.md`. Evidence per milestone: `.omo/evidence/rust-port/<milestone>/`.

## STRUCTURE
```
rust/
├── crates/friday-core/         # everything platform-neutral: account, sealed cloud, memory, agent + tool registry, voice, chat, mcp, capture, plugins host
├── crates/friday-setup/        # mirror of Sources/Friday/Setup.swift (tools, tool sets, prompts)
├── crates/friday-platform*/    # trait + Windows (Win32/UIA/SendInput) and Linux (Wayland, AT-SPI, KWin, Hyprland IPC) backends
├── crates/friday-audio, friday-speech, friday-plugin-abi, friday-updater
├── app/                        # Tauri shell: island, overlays, tray, links, bridges to the UI, GUI selftests
├── ui/                         # React UI; reuses ../friday-chat's ChatEngine, face.js and the ink engine
├── installer/windows, linux/   # FridaySetup.exe; install.sh + build-tarball.sh; release-key.pub.pem
├── scripts/                    # remote.sh, linux-session.sh, windows-session.sh, check-setup-parity.sh
└── PARITY.md                   # one row per Mac selftest, PASS per OS only where actually run
```

## RULES THAT BITE
- `Setup.swift` is the source. A change there needs the same change in `friday-setup`, or `scripts/check-setup-parity.sh` (CI) fails. A new Swift helper in Setup.swift needs a branch in `check-setup-parity.ts` (`coordinate` was added 2026-12-07).
- Every voice tool declared in `friday-setup` needs an entry in the agent registry (`friday-core/src/agent/`); a test fails otherwise. Tools a system cannot do yet return an explicit "not available on this system yet", never a silent success.
- Tauri on Windows: create windows and webviews on the main thread (`run_on_main_thread`) and only after `RunEvent::Ready`. Off the main thread `build()` returns `Ok` while the window is never created and the error is only logged. Each scratch `FRIDAY_HOME` gets its own WebView2 folder (`$FRIDAY_HOME/webview`), or an orphaned `msedgewebview2.exe` locks the shared one.
- Tests that need built fixtures build them with `cargo build --message-format=json`; never derive paths from `current_exe()`.
- Pinned TLS only for the sealed boxes; plain ws only to localhost.
- Optimized QA builds use `--profile qa` (thin LTO, parallel codegen, binaries in `target/qa`); only shipped builds use `--release` (fat LTO, one codegen unit, many minutes of single-core linking on the VM).

## RELEASE KEY AND UPDATER
- Ed25519 release key. Private half: login Keychain item `friday-release-ed25519` and the Actions secret `FRIDAY_RELEASE_SIGNING_KEY`. Public half: `installer/release-key.pub.pem`, copied into `installer/linux/install.sh` and embedded by `friday-updater/build.rs` (a test fails if they differ). It also signs the sealed-server lists at `/sealed/` (`friday-cloud` reads the PEM at build time; `Sealed.swift` `SealedService.releaseKey`, pinned by a FridayChat test). Rotating means changing all of them together and re-signing with `server/deploy-box.sh <box> --sign-only`.
- The updater reads `<base>/releases/<os>/latest.json` + `.sig` (raw Ed25519, same as the tarball's), then checks the artifact's `.sig` and SHA-256 before writing anything. On Windows the downloaded `FridaySetup.exe` must also be Authenticode-signed by AGROINTEL AS.
- Build identity: `app/build.rs` embeds `FRIDAY_BUILD_NUMBER` (the env var, else `git rev-list --count HEAD`; `stage-release.sh` counts at `--commit`, so build CI from the staged commit with full history) and `FRIDAY_BUILD_CHANNEL` (`release` only from `release-desktop.yml`, else `local`). Local builds never check or install releases (one would replace your build with the last release); they still install a staged Friday Agents Chat while away. A build number of 0 never counts as older than a release of the same version.
- Background updates (`app/src/updater_service.rs`, `updater_install.rs`, `friday-updater/src/staged.rs`, `friday-core/src/plugins/app_stage.rs`): on release builds, Friday checks the signed manifest 8 s after launch and every 4 h (respecting `autoUpdate`, on by default), downloads and verifies updates into `<FRIDAY_HOME>/pending/friday/`, and also stages newer Friday Agents Chat releases from the Extensions index into `<FRIDAY_HOME>/pending/friday-chat/`. A 60 s timer installs staged updates while the user is away (`IdleMonitor`) and nothing is in use (no onboarding, active voice, or running subagent threads); staged updates also apply on restart (`links::restart_app`) and before opening Friday Agents Chat when it is not running. When a sealed Friday Cloud host fails attestation with an unreleased digest (after the signed-list retry), `friday-cloud` records `refused(host)` and fires one untrusted event per launch: `Account` and `cloud_coding` return `"Friday needs an update to keep using Friday Cloud. Updating now."`, and the app nudges the island and runs the update.
- Windows file details (version, product, company) are never written by hand. `friday.exe` takes its version from the workspace `Cargo.toml` (`app/tauri.conf.json` has no `version`) and its company from `bundle.publisher`; `FridaySetup.exe` gets the same from `installer/windows/build.rs`. `scripts/stage-release.sh` refuses an installer whose details differ from the release version and AGROINTEL AS (0.1.2 shipped saying 0.1.0 and `kristianvastveit`).
- Windows trust, checked 2026-12-09: the installer and the `friday.exe` inside it are signed through Azure Artifact Signing (`scripts/sign-windows.sh`), Windows reports the signature valid and Defender finds nothing. A browser or SmartScreen warning on a fresh release is download reputation, which Microsoft builds per publisher and per file; each new installer file starts with none.

## MACHINES
- Windows: `orbit-winqa-west` (e2-standard-8, SSD boot disk, static IP 130.211.108.191). `scripts/remote.sh windows qa "<cmd.exe>"` mirrors sources into `C:\friday\qa` and runs one build at a time behind `C:\friday\build.lock` (held from the copy on). Use the work folder `qa` on both machines so builds reuse `target/`; a fresh folder rebuilds everything. GUI checks run in a desktop session via `FRIDAY_WINDOWS_GUI_USER=<user> scripts/windows-session.sh`: create a local user, connect it through an SSH tunnel and a remote-desktop container (xfreerdp on the Arch PC), and install VB-CABLE for a mic; all of that was torn down on 2026-12-08 and must be set up again first. Keep `C:\friday\qa\rust\target`; delete the target of any other folder when done.
- Linux: `ssh arch`. `scripts/remote.sh linux <dir> '<cmd>'`; screen, input and mic checks only inside `scripts/linux-session.sh hyprland|kde|kde-nested` (headless outputs), never on the real desktop. Hyprland's front window comes from `hyprctl -j activewindow`.
- CI: `.github/workflows/release-desktop.yml` runs on pushes to the `rust-ci` branch (not `main`); it builds both systems and signs the Linux tarball with the release key.

## COMMANDS
```bash
cd rust && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace
bash rust/scripts/check-setup-parity.sh
cd rust/ui && bun run typecheck && bun test
FRIDAY_HOME=$(mktemp -d) rust/target/debug/friday --selftest <name>
```
