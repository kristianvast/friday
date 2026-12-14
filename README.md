<div align="center">

<img src="Assets/AppIcon.png" width="128" height="128" alt="Friday app icon">

# F R I D A Y

**A second pair of hands for any app.**

Friday sees what you're working on, remembers what matters, writes anywhere,<br>
teaches with live drawings, and helps you get it done. On Mac, Windows, Linux, and iPhone.

### [🌐 friday.vastveit.dev](https://friday.vastveit.dev)

<br>

![macOS](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%2026%20for%20Liquid%20Glass-000000?style=for-the-badge&logo=apple&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%2F%2011%20x64-0078D4?style=for-the-badge&logo=windows&logoColor=white)
![Linux](https://img.shields.io/badge/Linux-Wayland%20%28Hyprland%20%C2%B7%20KDE%29-FCC624?style=for-the-badge&logo=linux&logoColor=black)
![iOS](https://img.shields.io/badge/iOS-iPhone%20app-000000?style=for-the-badge&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.1-F05138?style=for-the-badge&logo=swift&logoColor=white)
![Rust](https://img.shields.io/badge/Rust-Tauri%202-DEA584?style=for-the-badge&logo=rust&logoColor=black)
![Local first](https://img.shields.io/badge/memory-local%20first%20%2B%20E2EE%20sync-2ea44f?style=for-the-badge)
![MCP](https://img.shields.io/badge/Context%20API-MCP%20%2B%20Agent%20Bridge-8A2BE2?style=for-the-badge)
[![License](https://img.shields.io/badge/license-AGPL--3.0-blue?style=for-the-badge)](LICENSE)

<br>

<kbd>right ⌥</kbd> / <kbd>right Ctrl</kbd> tap to talk &nbsp;·&nbsp; hold for push-to-talk &nbsp;·&nbsp; double tap in a text field to write &nbsp;·&nbsp; *"Hey Friday"* &nbsp;·&nbsp; **circle &amp; ask**

</div>

---

## ✦ What she does

<table>
<tr>
<td width="50%" valign="top">

### <a id="talk"></a>🎙️ Hear you &amp; see your screen
Lives at the top of your screen and in the menu bar or system tray (the hardware notch and Liquid Glass are Mac). Tap your talk key (<kbd>right ⌥</kbd> on Mac, <kbd>right Ctrl</kbd> on Windows and Linux) or say *"Hey Friday"* to talk while you work. She looks at your screen when you ask, so you don't have to explain, and keeps local Git-backed Markdown memory of what matters.

### <a id="write-anywhere"></a>✍️ Write anywhere
Double tap the talk key in any text box to open the edit bar. Tap once more with nothing typed and she writes the reply from the thread and your memory, fixes your draft, or rewrites what you've selected. Type or say a few words before that tap whenever you want to steer her.

</td>
<td width="50%" valign="top">

### <a id="teach"></a>✏️ Teach with live drawings
Circle anything on your screen and ask (**circle &amp; ask**). Friday draws directly on a click-through overlay over your apps with 2D callouts, arrows, and live 3D shapes while she walks you through it, and saves lessons so you can replay them later.

### <a id="run"></a>🖱️ Work your apps
Friday opens apps and links, switches tabs, moves the mouse, clicks, drags, scrolls, and types directly on your screen, sending several steps at once and watching the screen while she works. Move the mouse or type to pause her, press Esc twice to stop her, and she counts down at the spot before she sends, deletes or buys.

</td>
</tr>
</table>

---

## ⌨️ One key, every mode

Your talk key is <kbd>right ⌥</kbd> on Mac and <kbd>right Ctrl</kbd> on Windows and Linux (on KDE Plasma Wayland the default is <kbd>Pause</kbd>, changeable in settings, or <kbd>right Ctrl</kbd> via an opt-in udev keyboard rule).

| Gesture | What happens |
| :-- | :-- |
| **Talk key tap** | Toggle open talk anywhere (text fields included); tap again to end the conversation. |
| **Talk key hold** | Push-to-talk: she hears you only while the key is down and keeps the half second before the press. |
| **Talk key double tap** in a text field | Open the edit bar so you can type or say what to change across as many rounds as you like. |
| **Talk key tap** inside the edit bar (nothing typed) | Write from context: draft a reply, fix or continue a draft, or rewrite the selection. A line starting with `/f` asks her a question instead. |
| **Talk key** + <kbd>esc</kbd> | Stop everything, background tasks included. |
| *"Hey Friday"* | Hands-free wake phrase, run locally on device (Apple's speech engine on Mac, Silero VAD + Parakeet on Windows and Linux). No audio leaves your computer until she wakes. |
| **Circle &amp; ask** | Circle anything on screen to ask about that exact spot and get a visual walkthrough. |
| <kbd>⌘</kbd> <kbd>,</kbd> (Mac) · tray / island menu | Dashboard: Timeline, Wiki, About you, Reminders, Memory, Extensions, Privacy, Voice &amp; Keys. |

Option shortcuts such as <kbd>⌥</kbd><kbd>2</kbd> for `@` on Mac and <kbd>Ctrl</kbd> chords on Windows and Linux keep typing normally. A conversation closes on its own after 30 seconds of quiet, or after three turns of only background speech.

---

## 🧭 Everything around the companion

<table>
<tr>
<td width="50%" valign="top">

### <a id="memory"></a>🧠 Context layer, MCP &amp; Agent Bridge
Local Git-backed Markdown memory (`memory/core.md`, `notes/`, `people/`, `inbox/`, `sessions/`, `ARCHIVE.md`) plus `activity.sqlite` for passive activity capture, daily summaries, and your personal wiki. Friday serves that context locally over MCP (`--mcp`), connects interactive coding sessions to the island and iPhone through the [Agent Bridge](docs/agent-bridge.md) (`connectors/`), and offers opt-in end-to-end encrypted **Cloud Context** sync.

### 📱 iPhone app &amp; FridayChat
iPhone app ([public TestFlight beta](https://testflight.apple.com/join/wg38agYN); source in [kristianvast/friday-chat](https://github.com/kristianvast/friday-chat), `apps/mobile`) for voice, chat, browsing your synced context, Share sheet saves, widgets, Siri / App Intents, and your coding agents on your computer over Wi-Fi/Tailscale or the end-to-end encrypted Friday Cloud relay. The Mac app's shared chat lives in [`FridayChat/`](FridayChat/) (chat streaming, rich Markdown, face rendering, cloud verification), while the Windows and Linux app shares the web chat engine and face in [`rust/ui/`](rust/ui/).

### 🧑‍💻 Friday Chat &amp; the Rust port
Hand off coding and multi-step project work by voice or from the island composer to **Casual** and **Complex** coding agents in [Friday Chat](https://github.com/kristianvast/friday-chat) (Mac, Windows, and Linux). **Friday Complex built Friday in Rust**: it ported the companion to Windows and Linux as the Tauri 2 app in [`rust/`](rust/), with 68 of 70 Mac selftests passing on Windows, Hyprland, and KDE Plasma in [`rust/PARITY.md`](rust/PARITY.md).

</td>
<td width="50%" valign="top">

### 🧩 Extensions
Native libraries (`.dylib` on Mac, `.dll` on Windows, `.so` on Linux) from [kristianvast/friday-extensions](https://github.com/kristianvast/friday-extensions). The live store index currently publishes signed Mac binaries; the Rust ports of the core extensions build and pass selftests on Windows and Linux while store binaries are being published:
- **Local Models**: fully offline text and vision for **Incognito Mode** (MLX on Apple Silicon Mac; portable `llama-server` GGUF or Ollama in `~/.friday-local` on Windows and Linux, paired with on-device Parakeet STT and Kokoro TTS).
- **Animations**: local lesson rendering engine.

### 🛡️ Sealed Friday Cloud
**Friday Cloud** (`server/`) runs the gateway and the context service inside separate Confidential Space locked servers. Every Friday app (Mac, Windows, Linux, and iPhone) verifies hardware attestation and checks the server image digest against [`FridayChat/Sources/FridayChat/Released/`](FridayChat/Sources/FridayChat/Released/) before sending a byte, so we can't look into user traffic or memory keys. Full threat model in [SECURITY.md](SECURITY.md).

</td>
</tr>
</table>

---

## 🧩 How it fits together

```mermaid
flowchart LR
    subgraph Computer["🖥️  Your Mac, Windows, or Linux PC"]
        direction TB
        Key["⌨️ right ⌥ / right Ctrl / Hey Friday<br/><sub>on-device wake + dictation</sub>"]
        Agent["🧠 Agent<br/><sub>voice, chat, writer, ink</sub>"]
        Ext["🧩 Extensions<br/><sub>Local Models, Animations</sub>"]
        Screen["📸 Screen<br/><sub>frames on demand</sub>"]
        Memory[("🗄️ memory/ (Git Markdown)<br/>activity.sqlite")]
        Capture["👁️ Capture + Chronicle<br/><sub>timeline, wiki</sub>"]
        Island["🏝️ Island<br/>Dashboard"]
        MCP["🔌 MCP + Agent Bridge"]
    end

    Cloud["🛡️ Friday Cloud<br/><sub>sealed gateway + context boxes</sub>"]
    Phone["📱 iPhone app<br/><sub>FridayChat + Context</sub>"]
    Clients["🤖 Coding agents<br/><sub>Friday Chat · Claude Code · Codex · Cursor</sub>"]

    Key --> Agent
    Agent <--> Cloud
    Agent --> Ext
    Agent --> Screen --> Cloud
    Agent <--> Memory
    Capture --> Memory
    Agent --> Island
    Phone <--> Cloud
    MCP --> Memory
    Clients <--> MCP
```

Screen frames go to the live session when a conversation opens, when speech resumes after quiet, after a tool changes the screen, when she asks to look, and while she works on a task (at most one a second, only when the screen changed). There is no constant video stream otherwise. Friday runs built-in mouse and keyboard actions as batches of commands in both voice and text chat, checking a fresh screenshot after each batch.

---

## 🚀 Quick start

### Download &amp; install

- **Mac** (macOS 14+, macOS 26 for Liquid Glass): download [**Friday.dmg**](https://friday.vastveit.dev/download/Friday.dmg) and drag Friday to Applications.
- **Windows** (Windows 10/11 x64, per user, no admin needed): download and run [**FridaySetup.exe**](https://friday.vastveit.dev/releases/windows/FridaySetup.exe).
- **Linux** (Wayland: Hyprland or KDE Plasma, x86_64 / aarch64):
  ```bash
  curl -fsSL https://friday.vastveit.dev/install | sh
  ```
- **iPhone** (iOS 17+): join the public [**TestFlight beta**](https://testflight.apple.com/join/wg38agYN).

### Build from source (Mac)

**Requirements:** macOS 14 or later (macOS 26 for Liquid Glass and Apple's speech engine), Xcode 26 / Swift 6.1; or Windows 10/11 (x64) or Linux Wayland (Hyprland / KDE Plasma) with Rust 1.85+ and Bun for the `rust/` build; plus a Friday Cloud invite or your own model key.

```bash
git clone https://github.com/kristianvast/friday.git
git clone https://github.com/kristianvast/friday-chat.git
cd friday
corepack pnpm --dir ../friday-chat install
scripts/bundle.sh          # release build, signs and installs /Applications/Friday.app
open /Applications/Friday.app
```

> [!NOTE]
> `scripts/bundle.sh` signs with your Developer ID or Apple Development certificate, or creates a local "Friday Local" one, so macOS keeps Friday's permissions across rebuilds. See [CONTRIBUTING.md](CONTRIBUTING.md#-setup).

Friday Chat (the Casual and Complex agent app that hand-offs run in) lives in its own repo, [kristianvast/friday-chat](https://github.com/kristianvast/friday-chat), cloned next to this one. `scripts/bundle.sh` builds it from `../friday-chat` (or `FRIDAY_AGENTS_SOURCE`) and installs it to `/Applications/Friday Chat.app`, the same place the Extensions page installs it, and stops if it can't; set `FRIDAY_SKIP_AGENTS=1` to build Friday without it.

On Mac, Friday asks for three permissions on first launch: **Microphone**, **Screen Recording** and **Accessibility**. The menu bar icon shows which are still missing.

### Build for Windows and Linux

The Windows and Linux app lives in [`rust/`](rust/) (Tauri 2: Rust core + React/TypeScript UI). **Friday Complex built Friday in Rust**, porting the Mac app crate by crate and proving 68 of 70 Mac selftests across Windows, Hyprland, and KDE Plasma. Architecture notes live in [`rust/AGENTS.md`](rust/AGENTS.md) and per-system selftest status lives in [`rust/PARITY.md`](rust/PARITY.md).

```bash
cd rust && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace
bash rust/scripts/check-setup-parity.sh
cd rust/ui && bun run typecheck && bun test
FRIDAY_HOME=$(mktemp -d) rust/target/debug/friday --selftest <name>
```

### Sign in or bring your own key

Sign in to **Friday Cloud** (invite only; sign in at [friday.vastveit.dev/account](https://friday.vastveit.dev/account) to join the waitlist), or click **Use your own key** in onboarding or **Dashboard → Account** to bring your own **Gemini API key**, **OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible** endpoint, or a self-hosted [`server/`](server/) gateway. For fully offline **Incognito Mode**, install the **Local Models** extension in **Dashboard → Extensions** (runs local MLX text and vision servers on Apple Silicon Mac, or `llama-server` / Ollama in `~/.friday-local` on Windows and Linux, with on-device Parakeet STT and Kokoro TTS; your cloud or API key stays active while models download and warm up, and takes over again when turned off). If you already signed in from an installer and later build from source, your session in `account.json` carries over automatically.

---

## 🔒 Privacy

Everything Friday remembers lives in one local folder on your computer:
- **Mac:** `~/Library/Application Support/Friday`
- **Windows:** `%APPDATA%\Friday`
- **Linux:** `~/.local/share/Friday` (or `$XDG_DATA_HOME/Friday`)

<details>
<summary><b>What's in the folder</b></summary>

| File | Holds |
| :-- | :-- |
| `memory/core.md` | Short notes about you, always in her instructions. She edits it, and so can you. |
| `memory/notes/` · `people/` · `inbox/` · `sessions/` | Git-backed Markdown slip-box of facts, preferences, procedures, people, and conversation notes (`ARCHIVE.md` holds retired items). |
| `activity.sqlite` | Front-window titles and text, foreground time, Chronicle summaries and the wiki. |
| `profile.md` | Your "About you" profile, refreshed weekly while keeping your edits. |
| `proactive.json` | Reminders, morning brief, evening wrap and nudges. |
| `account.json` | Your Friday Cloud session (owner-only permissions; separate from macOS Keychain on Mac so rebuilds don't prompt on every sign change). |
| `frames/` | Opt-in extensive capture: screenshots and OCR text, kept 14 days. Off by default. |
| `friday.log` | What she did, how long each step took, and why each conversation ended. |

</details>

- Password managers, private windows, sign-in pages, banking and payment sites are **never captured**, and secrets are masked before anything is stored.
- She never reads or writes password fields.
- Pause capture or manage the ignore list in **Dashboard → Privacy**.

> [!IMPORTANT]
> **Friday Cloud can't see your data, and you can check that in the code.** Both Friday Cloud services run inside sealed Confidential Space VMs. Every Friday app refuses to send anything until each server proves it runs a released open-source build ([`FridayChat/Sources/FridayChat/Sealed.swift`](FridayChat/Sources/FridayChat/Sealed.swift), [`rust/crates/friday-cloud/`](rust/crates/friday-cloud/), [released digests](FridayChat/Sources/FridayChat/Released/)). Your memory key (`vault.key`) stays yours and is never stored in the cloud. What is covered and what is not: [SECURITY.md](SECURITY.md#what-friday-cloud-can-and-cannot-see).

---

## 🔌 MCP, Agent Bridge &amp; Cloud Context

Other AI apps on your computer can call Friday's local MCP server (`Friday --mcp` on Mac, `friday --mcp` on Windows and Linux):

`friday_core_memory` · `friday_recall` · `friday_remember` · `friday_snapshots` · `friday_chronicle`

Interactive coding agents (omo, Claude Code, custom tools) also connect over the local [Agent Bridge](docs/agent-bridge.md) socket (Unix socket on Mac and Linux, Unix socket + named pipe on Windows) so turn finishes and questions show up right in Friday's island and on your iPhone.

**Cloud Context** (off by default, **Dashboard → Account**) gives your iPhone and remote agents the same memory and tools with OAuth 2.1 and scoped tokens. Every 5 minutes Friday encrypts your memory, wiki, summaries, time reports, and the last 7 days of snapshots with a key that never leaves your computer unwrapped. She hands that key only to a sealed Friday Cloud context server that proves its attestation digest matches a released Friday build. That server holds the key in RAM only and never writes it to disk. Turning Cloud Context off deletes the cloud copy.

---

## 🔓 Open source

Friday is split across three public repositories:

| Repository | What lives there | License |
| :-- | :-- | :-- |
| [github.com/kristianvast/friday](https://github.com/kristianvast/friday) | Mac app (`Sources/`), Windows and Linux Rust app (`rust/`), `FridayChat`, sealed gateway + context service (`server/`), Agent Bridge connectors (`connectors/`), docs, and sites | [AGPL-3.0](LICENSE) + [CLA](CLA.md) |
| [github.com/kristianvast/friday-chat](https://github.com/kristianvast/friday-chat) | **Friday Chat** (Casual and Complex coding agents) and the **iPhone app** (`apps/mobile`), checked out as `../friday-chat` when bundling | MIT |
| [github.com/kristianvast/friday-extensions](https://github.com/kristianvast/friday-extensions) | Reviewed extensions index and source (`../friday-extensions`, Swift + Rust): Local Models, Animations, and community extensions | First-party: AGPL-3.0 · Community: MIT |

---

## 🗺️ Project layout

```
Sources/
├── Friday/       the Mac app: voice, tools, writer, ink lessons, lasso, extensions host, memory, capture, dashboard, selftests
├── FridayUI/     notch island, drop composer, Agent Home/Zoo, InkOverlay + InkEngine, onboarding, Liquid Glass
└── IslandDemo/   render any Mac island, cursor, onboarding, or ink state without running the agent
Tests/            FridayUITests (island physics, mini chat, ink overlay)
FridayChat/       standalone Swift package (macOS 14 + iOS 17): chat engine, face, markdown, Sealed.swift + Released/ digests
rust/             Friday for Windows and Linux (Tauri 2: Rust core crates, Win32/Wayland platform backends, React UI, installers, PARITY.md)
server/           Bun gateway and context service, each deployed in a sealed Confidential Space box
connectors/       Agent Bridge connectors (omo extension; protocol in docs/agent-bridge.md)
docs/             documentation index, Agent Bridge spec, and maintainer release/deploy notes
Vendor/           vendored WebRTC AEC3 acoustic echo canceller
scripts/          bundle.sh (local Mac build, sign, install), release.sh (maintainers), entitlements
site/ site-v2/    original landing page and production 3D site on friday.vastveit.dev
video/            HyperFrames showcase clips, product films and the feature sizzle
Assets/           app icon and DMG artwork
```

---

## 🤖 Working with an AI agent (or contributing)

Every major directory carries a concise [`AGENTS.md`](AGENTS.md) knowledge base for contributors and coding agents: architecture, file maps, runtime invariants, and local traps, with a `CLAUDE.md` pointer beside each one so Claude Code loads it too. Start at the root [`AGENTS.md`](AGENTS.md), then check [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md), [`Sources/FridayUI/AGENTS.md`](Sources/FridayUI/AGENTS.md), [`FridayChat/AGENTS.md`](FridayChat/AGENTS.md), [`rust/AGENTS.md`](rust/AGENTS.md), [`server/AGENTS.md`](server/AGENTS.md), [`connectors/AGENTS.md`](connectors/AGENTS.md), and [`docs/README.md`](docs/README.md).

Common newcomer commands from a fresh clone:

```bash
swift build --product Friday                   # build the Mac app target
FRIDAY_SKIP_AGENTS=1 scripts/bundle.sh --debug # bundle + sign without ../friday-chat (drop the env var if cloned)
scripts/bundle.sh --debug                      # bundle + sign with ../friday-chat into /Applications/Friday.app
cd rust && cargo test --workspace              # test the Windows and Linux Rust workspace
cd server && bun install && bun test           # install + test gateway and context service
cd FridayChat && swift test                    # run shared chat + attestation package tests
```

Full contributor workflow, signing notes, and PR checklist: [CONTRIBUTING.md](CONTRIBUTING.md).

---

## 🧪 Checks

Every selftest runs against the real app code and prints `SELFTEST PASS` or `SELFTEST FAIL` under the same names on Mac, Windows, and Linux (always point `FRIDAY_HOME` at a scratch directory, never your real memory):

```bash
swift build --product Friday
FRIDAY_HOME=$(mktemp -d) .build/debug/Friday --selftest onboarding
swift test

# Windows and Linux (Rust):
FRIDAY_HOME=$(mktemp -d) rust/target/debug/friday --selftest onboarding
```

Off-screen checks include `onboarding` · `startup` · `provider` · `skills` · `plugins` · `permissions` · `guide` · `chat` · `local-routing` · `capture` · `files` · `memory` · `reminders` · `sealed` · `agent-bridge` · `subagents` · `dashboard`. Live voice, screen, and extension selftests (`doctor`, `audio`, `live`, `voice`, `wake`, `dictation`, `push-to-talk`, `open-talk`, `talk-over`, `writer`, `lessons`, `lasso`, `memory-dream`, `computer-use-direct`, `local-models`) are documented in [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md) and tracked per OS in [`rust/PARITY.md`](rust/PARITY.md).

Preview the Mac notch island without starting the agent:

```bash
swift run IslandDemo --phase listening --edge notch --hover
```

---

<div align="center">

**[Website](https://friday.vastveit.dev)** · **[Docs](docs/README.md)** · **[Contributing](CONTRIBUTING.md)** · **[Security](SECURITY.md)** · **[Gateway](server/README.md)** · **[Agent Guide](AGENTS.md)**

<sub>Copyright 2026 Kristian Vastveit. Licensed under [AGPL-3.0](LICENSE). Contributions are made under the [CLA](CLA.md).</sub>

<br>

🌱 **Made at [Green Room](https://joingreenroom.com), an institute for ambition in Dublin, Ireland 🇮🇪**

<sub>by [Kristian Vastveit](https://github.com/kristianvast) from Finnøy 🇳🇴</sub>

</div>
