<div align="center">

# 🛠️ Contributing to Friday

**Small, sharp, verified changes. Welcome aboard.**

</div>

---

## 🧭 The spirit

Friday is deliberately **slim**. Before you open a PR, check it against these:

- 🪶 **No extra abstractions.** Build on the code that already does the job. No helpers or protocols for hypothetical needs, no parallel copies.
- 🤫 **No comments unless essential.** Names and structure should carry the meaning.
- 🎛️ **User control over guardrails.** Prefer a simple mode the user picks (push-to-talk, a toggle) over extra prompt rules.
- 🏠 **Local first.** Memory stays on the Mac. Nothing new leaves the machine without a clear reason and a setting.
- ✅ **Proof over promises.** A change is done when a check shows it working on the real surface.

---

## ✍️ License and CLA

Friday is licensed under the [GNU AGPL v3.0](LICENSE). If you run a modified Friday gateway as a service, AGPL requires you to offer its users your source: point `GET /source` in `server/index.ts` at your fork. Before your first pull request can be merged, you sign the [Contributor License Agreement](CLA.md) once:

1. Open your pull request. The CLA Assistant bot comments on it.
2. Reply on the pull request with exactly: `I have read the CLA Document and I hereby sign the CLA`
3. The check turns green and covers all your later pull requests. If it doesn't update, comment `recheck`.

The CLA lets the project ship your work under AGPL and under other terms (dual licensing, Friday Cloud), while you keep the copyright. If your employer owns what you write, email kristian@agrointel.no before signing.

Companion repositories and extension rules:

- **[friday-chat](https://github.com/kristianvast/friday-chat)** (Friday Agents Chat, checked out as `../friday-chat`) is licensed under **MIT**.
- **[friday-extensions](https://github.com/kristianvast/friday-extensions)** (`../friday-extensions`, the reviewed native extensions index): first-party extensions are **AGPL-3.0**; community extensions are **MIT**.

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

---

## ⚡ Setup

| You need | Why |
| :-- | :-- |
| macOS 14+ (26 for Liquid Glass) + Xcode 26 (Swift 6.1) | Builds everything; Liquid Glass and Apple speech need macOS 26 |
| Friday Cloud sign-in **or** your own API key | Friday Cloud (invite), a Gemini API key, OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible API, Local Models, or a self-hosted gateway |
| [Bun](https://bun.sh) | For `server/`, `connectors/`, and the iOS QA harness |

```bash
git clone https://github.com/kristianvast/friday.git
git clone https://github.com/kristianvast/friday-chat.git
cd friday
corepack pnpm --dir ../friday-chat install
scripts/bundle.sh --debug --relaunch
```

If you don't need the embedded Friday Agents Chat helper while working on Friday itself, skip cloning `friday-chat` and build with `FRIDAY_SKIP_AGENTS=1 scripts/bundle.sh --debug --no-install` (or `--relaunch`).

- **Already signed in from the DMG?** Your Friday Cloud session (`~/Library/Application Support/Friday/account.json`), memory, and chats carry over automatically to your source build (including bare `swift build && .build/debug/Friday`).
- **No Friday Cloud invite?** Pick **Use your own key** during onboarding (or open **Dashboard → Account**) to paste a **Gemini API key** (voice, chat, writing, screen control), an **OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible** key (chat, writing, memory; an OpenAI key also runs voice through OpenAI Realtime, web search and screen control; add a Gemini key for voice with the others), or point at your own self-hosted gateway. Env vars (`GEMINI_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`) also work out of the box when not signed in.

`scripts/bundle.sh` builds a release app by default (`--debug` for fast edit-compile loops, `--relaunch` to restart Friday). It stops before installing over a build whose commit your checkout does not contain; `--allow-older` installs anyway. It signs with the first Developer ID or Apple Development certificate on your Mac (sign in to Xcode with any Apple ID to get a free one). With neither, it creates a self-signed "Friday Local" certificate in your login keychain once and uses that. `FRIDAY_SIGN_IDENTITY` picks one by name. macOS may ask once whether `codesign` can use the key; choose **Always Allow**.

> [!IMPORTANT]
> macOS ties Accessibility and Screen Recording grants to the certificate. Grant them once when Friday asks; they survive your rebuilds. They reset once when the certificate changes (for example switching from the downloaded DMG to your own build); `scripts/bundle.sh` detects this and prints the one-time reset command. To reset manually, remove Friday from **System Settings → Privacy & Security** and let her ask again.

---

## 🗺️ Find your way

Start with the root [`AGENTS.md`](AGENTS.md), then read the `AGENTS.md` next to the code you're touching. Each one has a "where to look" table, conventions, and known traps:

| Area | Map |
| :-- | :-- |
| 🧭 Root overview, repo map, commands, global rules | [`AGENTS.md`](AGENTS.md) |
| 🧠 App target: voice, tools, writer, memory, capture, dashboard, extensions host | [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md) |
| 🏝️ Notch island, drop composer, Agent Home/Zoo, ink overlay, onboarding, glass | [`Sources/FridayUI/AGENTS.md`](Sources/FridayUI/AGENTS.md) |
| 💬 Shared Mac + iPhone chat package and `Sealed.swift` cloud verification | [`FridayChat/AGENTS.md`](FridayChat/AGENTS.md) |
| 📱 iPhone app, launch args, and QA harness | `apps/mobile` in [kristianvast/friday-chat](https://github.com/kristianvast/friday-chat) |
| 🛡️ Sealed gateway and context service | [`server/AGENTS.md`](server/AGENTS.md) |
| 🔌 Agent Bridge connectors (`connectors/omo/`) and wire spec | [`connectors/AGENTS.md`](connectors/AGENTS.md) · [`docs/agent-bridge.md`](docs/agent-bridge.md) |
| 🌐 Landing pages, showcase clips, and films | [`site/AGENTS.md`](site/AGENTS.md) · [`site-v2/AGENTS.md`](site-v2/AGENTS.md) · [`video/clips-v2/AGENTS.md`](video/clips-v2/AGENTS.md) · [`video/film-v2/AGENTS.md`](video/film-v2/AGENTS.md) |
| 🚢 Release, signing, notarization, TestFlight, and box deploys (maintainers) | [`docs/maintainers.md`](docs/maintainers.md) |

`AppState.swift` is the contract between the agent and the UI. `Config` in `Support.swift` holds every setting. Full documentation index: [`docs/README.md`](docs/README.md).

---

## 🤖 Contributing with coding agents

If you work with an AI coding agent (omo, Claude Code, Codex, Cursor, or another tool):

1. **Start at [`AGENTS.md`](AGENTS.md)** and load the nested `AGENTS.md` in each directory your task touches (a `CLAUDE.md` pointer beside each one loads it in Claude Code).
2. **Keep the slim rules.** Reuse existing UI (`IslandController`, glass mini chat, `FridayStyle`) instead of building parallel views, add no non-essential comments, and add no prompt guardrails for overheard speech.
3. **Keep contributor docs portable.** Never commit machine-local absolute paths, personal account IDs, or secrets into `AGENTS.md` files; refer to sibling checkouts as `../friday-chat` and `../friday-extensions`.
4. **Protect your real data during checks.** Always run selftests with a scratch `FRIDAY_HOME` (and `FRIDAY_REGISTER_HOME` when testing MCP or real-app launches), one at a time, and don't loop screen- or mic-grabbing tests repeatedly.
5. **Maintainers** shipping releases, DMG notarization, TestFlight builds, or Confidential Space boxes should follow [`docs/maintainers.md`](docs/maintainers.md).

---

## 🔧 Adding a tool

The steps (details in [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md#adding-a-tool)):

1. Declare it in `Tools.declarations(live:)` and give it a status label in the switch atop `Tools.swift`.
2. Handle it in the device switch in `Tools.swift`, or in `Agent.perform` for session-level tools (`end_conversation`, `look_at_screen`, `ignore_audio`).
3. If it changes the screen, add it to `Tools.showsScreen` so the live session receives a fresh frame.
4. To expose it over MCP, add a case in `MCPServer.swift` and its client text in `MCPRegistration.swift`.
5. Update the matching topic in `Guide.swift`.

Tools return JSON error payloads (`["error": ...]`) and **never throw across the Live boundary**.

---

## 🧪 Verify your change

Match the checks to the change:

| You changed | Run |
| :-- | :-- |
| Anything Swift in the Mac app | `swift build --product Friday` and `swift test` (SourceKit can be stale; the build is the authority) |
| `FridayChat/` | `cd FridayChat && swift test` (plus `swift build --product Friday`) |
| A feature with a selftest | That selftest, alone, with a scratch `FRIDAY_HOME` |
| The island, Agent Home/Zoo, or onboarding | `swift run IslandDemo --phase <state>` and inspect it |
| The dashboard | `--selftest dashboard` (off-screen) or `--selftest dashboard-shot <page> [out.png]` |
| `server/` or `connectors/` | `cd server && bun install && bun test` / `bun test connectors/omo/friday-connector.test.ts` |

### Selftest rules

```bash
FRIDAY_HOME=$(mktemp -d) FRIDAY_REGISTER_HOME=$(mktemp -d) \
  .build/debug/Friday --selftest <name>
```

> [!WARNING]
> - **Always** set `FRIDAY_HOME` to a scratch folder, or the test writes into your real memory.
> - **Always** set `FRIDAY_REGISTER_HOME` for `mcp` and any real app launch, or Friday rewrites your real Claude Code, Codex and VS Code configs.
> - Run selftests **one at a time**. Parallel screen captures hang.
> - Screen, mic, or focus tests (`writer`, `capture-live`, `lessons`, `lasso`, `computer-use-direct`) drive real windows or audio for a few seconds. Run only the one matching your change, hands off the keyboard while it runs.
> - Live tests open the microphone and may create memories. Keep them short and clean up.

### Test hygiene

No fixed sleeps, and no tests that pass by timing luck. Wait on the exact event with a bounded timeout. Mocks must keep the behavior being asserted.

---

## 📬 Pull requests

- [ ] One focused change per PR, with a title that says what it does.
- [ ] `swift build --product Friday` is green (and `bun test` if you touched `server/`).
- [ ] The relevant selftest output (`SELFTEST PASS ...`) or a screenshot is in the description.
- [ ] Docs updated where behavior changed: `README.md`, the nearest `AGENTS.md`, `Guide.swift`.
- [ ] No secrets, personal memory files, or `friday.log` excerpts with private content.
- [ ] The CLA is signed.

Commit messages describe the user-visible result in plain words, for example:

```
Writer: a double tap opens the edit bar, Esc cancels from either place
```

---

## 🐞 Reporting bugs

Open an issue with:

1. What you did, what you expected, and what happened.
2. Your macOS version and whether you use Friday Cloud, your own API key, Local Models, or a self-hosted gateway.
3. The relevant lines from `~/Library/Application Support/Friday/friday.log`. It records each exchange, tool timings and why each conversation ended. **Strip anything private first.**
4. `--selftest doctor` output, if the problem is about reading apps or screens.

---

## 🔐 Security

Found a way to get audio, screen content or memory off the Mac unexpectedly, or a gateway bypass? Please **don't open a public issue**. See [SECURITY.md](SECURITY.md) for how to report it privately.

---

<div align="center">

<sub>Thanks for helping Friday get better. 🧡</sub>

</div>
