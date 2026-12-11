# FRIDAY - PROJECT KNOWLEDGE BASE

**Generated:** 2026-12-04 · **Commit:** 2b02e86 · **Branch:** main

## OVERVIEW
FRIDAY is a native macOS menu bar companion (Swift 6.1 package, language mode v5, macOS 14+). It talks with you by voice (Gemini Live through Friday Cloud), looks at your screen on demand, writes for you in any text field (right Option), teaches with drawings on a click-through overlay, and acts on the Mac directly with built-in mouse and keyboard tools. It keeps local Git-backed Markdown memory and passive activity capture. The rest of the project:
- **Context layer:** Friday's memory and activity, served to other agents over MCP (`--mcp`), the Agent Bridge (`connectors/`) and opt-in encrypted cloud sync.
- **iPhone app**: the Expo app in `../friday-chat/apps/mobile` (Friday Agents Chat's phone client plus Friday chat, voice, Context, widget and Siri), and the Mac's chat package `FridayChat/`.
- **Friday Agents Chat:** coding agents (Casual and Complex), a separate MIT repo checked out as `../friday-chat`.
- **Extensions:** native dylibs from the reviewed index `kristianvast/friday-extensions`, checked out as `../friday-extensions` (first-party AGPL-3.0, community MIT): animations, local models, cloud hand-off, text-friday, ableton, friday-dance.
- **Friday Cloud** (`server/`): gateway and context service, each sealed in a Confidential Space box that the apps verify. The operator must not be able to see user data, and the code must make that checkable. What is covered and what is not: SECURITY.md.
User docs: README.md. Contributing: CONTRIBUTING.md, CLA.md. Release, signing and deploys: `docs/maintainers.md`.

## FINISHING A CHANGE
Every agent, Casual and Complex, does this itself after each change, small jobs included, in this repo and in `../friday-chat` and `../friday-extensions` (user decision 2026-12-09):
1. Verify it.
2. Commit it in the repo you changed, staging only your own files.
3. Build and install it: `scripts/bundle.sh` here for an app or Friday Chat change (never `--relaunch`), `bun scripts/install.ts <id>` in `../friday-extensions` for an extension.
4. Tell the user to press **Restart Friday**. Never restart it yourself, and push or publish only when asked.

If a step cannot be done, say which and why in your final message.

## STRUCTURE
```
./
├── Sources/Friday/       # app target: voice, tools, memory, capture, dashboard, extensions host
├── Sources/FridayUI/     # notch island, drop, glass, ink overlay, onboarding (AppState = agent<->UI contract)
├── Sources/IslandDemo/   # swift run IslandDemo --phase <state>: one island state, no pointer needed
├── Tests/FridayUITests/  # swift test
├── FridayChat/           # own SwiftPM package (macOS 14, iOS 17): chat engine, Sealed.swift, Released/ digests
├── server/               # Bun gateway + context service (sealed boxes)
├── rust/                 # Friday for Windows and Linux (Tauri 2, Rust core + React UI)
├── connectors/           # omo Agent Bridge connector (contract also in docs/agent-bridge.md)
├── Vendor/WebRTCAEC3/    # vendored echo canceller
├── scripts/              # bundle.sh (local app), release.sh (publish), live-check.sh (site vs main), dmg.json, Friday.entitlements
├── site/ site-v2/        # original landing page / production 3D site (friday.vastveit.dev)
├── video/                # HyperFrames projects: clips-v2/ (site clips), film-v2/ (current film), film/ (older film, kept for its assets), sizzle/ (58.5 s feature sizzle), films-onboarding/ (onboarding film scripts), creator-film/, creator-film-v2/ and creator-film-v3/ (launch films; local only, untracked; absent in a clone; notes in each `SPEC.md`; v3 builds the Mac and notch in code from `assets/js/mackit.js`)
├── reference-chat/       # where FridayChat's ideas come from (local only, git-ignored; absent in a clone)
└── ink-reference/ blender/ Assets/ # ink-reference/ (local only, git-ignored; absent in a clone), site 3D models, icon + DMG art
```

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| App file map, adding a tool, runtime facts, selftests | `Sources/Friday/AGENTS.md` | read before touching the app |
| Island, drop, glass, ink, onboarding, IslandDemo flags | `Sources/FridayUI/AGENTS.md` | layout and motion rules |
| Shared chat, sealed-cloud verification | `FridayChat/AGENTS.md` | `FridayChat/Sources/FridayChat/Released/` is written only by `server/deploy-box.sh` |
| iPhone app, launch args, QA harness | `../friday-chat/apps/mobile` | `bun qa/harness.mjs` imports `server/` (`cd server && bun install`) |
| Gateway, context service, routes, budget | `server/AGENTS.md` | |
| Windows and Linux app, installers, updater | `rust/AGENTS.md` | `rust/PARITY.md` tracks each Mac selftest per OS; a `Setup.swift` change needs the same change in `rust/crates/friday-setup` |
| Agent Bridge connector | `connectors/AGENTS.md` | spans `connectors/omo/`, `Sources/Friday/AgentBridge.swift`, `Sources/Friday/ClaudeConnector/`, `docs/agent-bridge.md` |
| Landing pages | `site/AGENTS.md`, `site-v2/AGENTS.md` | change `site/` in place, never rebuild it from scratch |
| Showcase clips / film / sizzle | `video/clips-v2/AGENTS.md`, `video/film-v2/AGENTS.md`, `video/sizzle/AGENTS.md` | `video/film/AGENTS.md` is HyperFrames boilerplate |
| Computer use, animations, local models | `../friday-extensions` | not in the app; host side is `Sources/Friday/PluginHost.swift` |

## CODE MAP
| Symbol | Type | Location | Refs | Role |
|--------|------|----------|------|------|
| `JSON` | typealias + helpers | `Sources/Friday/Support.swift` | ~770 | Gemini-shaped dictionaries everywhere |
| `Config` | enum | `Sources/Friday/Support.swift` | ~390 | settings, `home`, `signedIn`, `sealed` |
| `FridayStyle` | enum | `Sources/Friday/DashboardComponents.swift` | ~270 | dashboard tokens (mint accent) |
| `Log.write` | func | `Sources/Friday/Support.swift` | ~160 | `friday.log` |
| `GlassSettings` | class | `Sources/FridayUI/GlassSurface.swift` | ~85 | glass style for every window |
| `Memory.shared` | singleton | `Sources/Friday/Memory.swift` | ~50 | MemFS + BM25 recall + dream |
| `AppState` | class | `Sources/FridayUI/AppState.swift` | ~45 | agent-to-UI contract |
| `Vertex` | enum | `Sources/Friday/Google.swift` | ~35 | model calls through the gateway |
| `Plugins` | enum | `Sources/Friday/Plugins.swift` | ~30 | extension install, load, call |
| `Screen` | enum | `Sources/Friday/Screen.swift` | ~30 | capture, frames to Live |
| `Capture.shared` | singleton | `Sources/Friday/Capture.swift` | ~20 | passive capture |
Package.swift targets: `FridayUI` (resources `InkEngine`, `VoicePreviews`), `IslandDemo`, `Friday` (resource `ClaudeConnector`; deps FluidAudio, `FridayChat`, `WebRTCAEC3`), test `FridayUITests`.

## CONVENTIONS
- Slim: no extra abstractions, no code comments unless essential, reuse existing UI (sub-agents reuse `IslandController` and the glass mini chat; no new UI for them).
- Sign-in requires Friday Cloud (the gcloud Developer Mode was removed 2026-11-30). The Mac stores it in `account.json` (0600) under `Config.home`, not the keychain; the iPhone keeps its token in the keychain.
- Name clash: `Sources/Friday/Chat.swift` `Chat` and `WriterOverlay.ChatMessage` vs `FridayChat.Chat` / `ChatMessage`. `FridayUI` re-exports FridayChat face types (`FaceMood`, `EyeAvatar`, `EyeColor`, `FaceSettings`, `FridayFacePreview`).
- Pairs that must change together: `site/face.js`, `site-v2/face.js` and the phone's `../friday-chat/apps/mobile/src/features/friday-chat/facePose.ts` (ports `FridayChat/Sources/FridayChat/FridayFace.swift`; the phone's `fridayIslandColors.ts` and `facePreferencesModel.ts` port `ChatTheme.swift` and `EyeColor`); `video/clips-v2/assets/js/friday-face.js`, `video/film-v2/assets/js/friday-face.js` and `video/sizzle/assets/js/friday-face.js`.
- Generated assets: `blender/` -> `site-v2/models/`, `video/clips-v2/` -> `site-v2/media/work/` (five clips), `video/film-v2/` -> `site/media/friday-film.mp4` + `site/media/friday-film.jpg`.
- Git on `main`; commit verified increments.

## ANTI-PATTERNS (THIS PROJECT)
- Overheard speech is handled only by the `ignore_audio` tool (three in a row ends the conversation) and the 30 s idle close; add no prompt guardrails.
- No Mac App Store build: the sandbox forbids controlling other apps through accessibility, synthetic input and AppleScript.
- Never run selftests against your real memory (`~/Library/Application Support/Friday`); always use a scratch `FRIDAY_HOME`. Never run screen-capturing selftests in parallel.
- Live QA on the real app opens the microphone: keep it short and delete any memory it creates.
- No git submodule for Friday Agents Chat (see NOTES).

## COMMANDS
```bash
swift build --product Friday                     # authoritative over SourceKit
swift test                                       # FridayUITests
FRIDAY_SKIP_AGENTS=1 scripts/bundle.sh --debug --no-install   # local .build/Friday.app without ../friday-chat
scripts/bundle.sh [--debug]                      # build, sign, install /Applications/Friday.app (agents: no --relaunch)
scripts/release.sh                               # publish origin/main to users; ends with RELEASE PUBLISHED|FAILED at <step>
scripts/live-check.sh                            # do users have main? prints MATCH or MISMATCH
FRIDAY_HOME=$(mktemp -d) .build/debug/Friday --selftest <name>   # see Sources/Friday/AGENTS.md
cd server && bun install && bun test
swift test --package-path FridayChat
swift run IslandDemo --phase listening
```

## NOTES
- `scripts/bundle.sh` builds release by default, writes the Info.plist keys the app reads (`FridayGatewayURL`, `FridayContextURL`, `FirebaseAPIKey`, build metadata), hides `.build/Friday.app` from Spotlight, uses the icon `Assets/AppIcon.png`, applies hardened runtime with `scripts/Friday.entitlements`, and signs with the best identity it finds (details in docs/maintainers.md). It rebuilds Friday Chat only when `../friday-chat` changed since the last install (stamp `.build/friday-chat.stamp`; delete it to force a rebuild), and it stops before installing over a build whose commit the checkout does not contain, so a stale worktree or branch cannot roll the installed app back (`--allow-older` installs anyway). `--relaunch` stops only the installed `/Applications/Friday.app`: the old `pkill -x Friday` also killed debug builds from other checkouts (exit 143, no crash report). Agents build and install with `scripts/bundle.sh` and never pass `--relaunch` or restart Friday or Friday Agents Chat themselves: the user restarts from the menu's **Restart Friday** (user decision 2026-12-04). The menu shows the running build and commit, the item reads **Restart to Load Build N** while a newer install waits, and each `app: launched` line in `friday.log` names the build. Quitting Friday quits Friday Agents Chat, whose agents run inside it, and asks first when a thread is running; While the chat is open, Restart asks whether to restart it too (Restart Both, Only Friday, Cancel; it names running agents). Only Friday leaves the chat and its agents running, and a staged chat update waits. An unattended restart (Screen Recording grant) still takes the chat with it and is skipped while agents run.
- Publishing: `scripts/release.sh` is the only way a build or the site reaches users (user decision 2026-12-09); a push publishes nothing. It builds `origin/main` in the clean worktree `../FRIDAY-release`, never installs on this Mac, and ends with `RELEASE PUBLISHED: build <n> at <commit>` or `RELEASE FAILED at <step>`, with the full log under `~/Library/Logs/Friday/releases/`. After publishing, report that line. Details in docs/maintainers.md.
- Friday Agents Chat is built from `../friday-chat` (`FRIDAY_AGENTS_SOURCE`) and installed to `/Applications/Friday Agents Chat.app`, where the Extensions page installs it for everyone else; the bundle stops when the source is missing or the build yields no app, unless `FRIDAY_SKIP_AGENTS=1`. Friday looks only there (`FridayAgents.app` = `Plugins.appsFolder`), so the store row shows Open or Update on this Mac too. The public DMG leaves it out, so users install it from the Extensions page's Friday Agents listing. There is no submodule: a stale second copy plus a silent skip once shipped a Friday.app without the helper, and Friday fell back to an old `/Applications/Friday Complex.app` with the old data folder.
- Casual and Complex are one engine in `../friday-chat`. Complex is omo. Casual is the same omo binary started with `--no-extensions` from `~/.friday/agents/casual`: `SYSTEM.md` is its base prompt (`--system-prompt`, the only way to set aside the engine's per-model prompts), `settings.json` turns engine built-ins off (`disabledBuiltinExtensions`), `mcp.json` lists its servers (Friday's `--mcp`), and `extensions/` holds user tools. `--system-prompt` also drops the project's `AGENTS.md`, so Friday Chat appends the thread folder's root `AGENTS.md` by path (`--append-system-prompt`, `plainEngineArgs` in `../friday-chat/packages/provider-omo/src/binary.ts`); before that fix (2026-12-09) two Casual threads left Friday Chat and extension edits uncommitted and unbuilt. The same call appends the project's omo memory read-only (person card, agreements, boundaries, lessons; user decision 2026-12-09), found under `~/.omo/memory/agents/<name>-<first 8 hex of sha256(path)>/repo/system/`. Who the user is has one source, Friday's `memory/core.md` (user decision 2026-12-09): the same call appends it for Casual, Friday Chat writes it into the `<!-- friday -->` block of `~/.omo/agent/AGENTS.md` for Complex each time its provider starts (`ensureComplexRules`), and Friday registers its `--mcp` server in `~/.omo/agent/mcp.json` (`exposure: search`) so Complex can recall and save too; omo's `system/human.md` keeps only work rules and project facts. Casual cannot write omo memory, runs no memory advisor, and gets no nested `AGENTS.md`. Its sign-ins link to `~/.omo/agent`, and `~/.friday/agents/complex` links to that folder. A project's `.friday` and `.omo` link to whichever exists. A started thread can switch between Casual and Complex in the composer: omo restarts under the other agent on the same session file, so the conversation carries over. Stock pi cannot load omo's plugin.
- Model lanes (Daily/Nerd x Normal/Heavy, ids `daily-*`/`geeky-*`): the defaults are the `laneDefaults` table in `../friday-chat/apps/server/src/friday/fridayModelLanes.ts`; bump models there and ship. omo would otherwise run its own built-in chains, so each read of the lanes writes them into `~/.omo/omo.json` `model_profiles`. `~/.friday/agents/lane-defaults.json` records what Friday last wrote: a lane that is empty or still matches it takes the new default, and a lane the user changed is kept.
- Hand-off: the goal goes to the agent as the user's own words, with no wrapper brief. Always pass `--provider`/`--model`: without them `thread start` uses the project's default or the first ready agent, which once sent Complex tasks to Casual (omo lists `default` as its model). A sub-agent card shows plain text at once; the summary follows 6-30 s later.
- Memory slip-box: every save lands in `inbox/` under `Config.home` first and is recalled at once (user decision 2026-12-09): each exchange's `learn` guesses, `remember`, agent, phone and onboarding saves, and saved items. Only core lines and meeting notes skip it (`Memory.add` `inbox: false`). The edit bar learns too (user decision 2026-12-09): after a delivered edit where the user said or typed something, `Memory.learnWriting` (`Prompts.memoryWriting`) saves how they write and who they write to from their own words, the app and the window title, never from the window's content or Friday's rewrite; the Windows and Linux writer has the prompt but does not call it yet. The dream runs twice a day, judges all of it the same way, and promotes them or archives them into `ARCHIVE.md` under `Config.home`, alone writes a note's `links:` frontmatter (at most 4 ids), and retitles notes as short claims. Only the dream and `remember` (kind `core`) write `core.md`; the end-of-conversation pass cannot (user decision 2026-12-09), because core is in every agent's prompt and one session once put a test answer there. `learn` skips what only Friday's reply said, names that look misheard, requests to build or change Friday, and app-opening procedures, and the dream archives such notes instead of retitling them: a 2026-12-09 audit found each of these saved as a fact about the user. Recall (in-process BM25, Kibitzer-lite) adds up to 2 linked notes, and about 1 recall in 5 adds a two-hop `surprise`. The dashboard shows links as a `Related:` line. Saved items (kind `saved`, from Kami/SuperLazy, 2026-12-07): links, images, PDFs and voice notes dropped on the island, saved by `remember`, chat or Text Friday get a summary, `collection:` and `source:`, and their original in `memory/files/`, synced sealed through Cloud Context file storage (GCS bucket `<project>-friday-vault`, see `server/AGENTS.md`). Recall lines show collection and source so Friday cites them; the morning brief resurfaces one saved note; the dream sees each note's age and last recall and decides what fades.
- Friday and omo memory (user decision 2026-12-10): Friday's memory is the one cross-project layer (you, preferences, people, `lesson` notes); each omo project store keeps only that project's detail. Casual and Complex get the same: each new top-level message gets up to 4 matching Friday notes from the Agent Bridge (`memory_recall`; `fridayRecall` in `../friday-chat/packages/provider-omo`, 800 ms or nothing), and both save with `friday_remember`, passing `project` (the folder) for project-only notes. The dream first lifts new entries out of omo's `self-aware`, `human`, `boundaries` and people cards (`OmoMemory`, `Prompts.memoryLift`): cross-project ones go to Friday's inbox, duplicates are dropped, project ones stay. It then files project-tagged inbox notes into that store's `notes/` and writes one `project` index note per project. It skips a store with held locks or uncommitted changes and commits there as `Friday dream`; omo's hooks accept only `description:` frontmatter. `FRIDAY_OMO_MEMORY` points the dream at a copy; a scratch `FRIDAY_HOME` gets no omo access. Removed empty test stores are in `~/.omo/memory/agents-removed-2026-12-10/`.
- Built-in computer use: voice and text chat both have direct `move_mouse`, `click`, `drag`, `scroll`, `type_text`, and `press_keys` (0–1000 over the latest screenshot via `Computer.screenPoint`, with a fresh screenshot attached after each action via `Tools.showsScreen`). The old separate `computer-use` extension was removed on 2026-12-08; generic screen/input ops remain in `PluginHost` for any extension that declares `uses`.
- Animations extension installs its local engine on first use; legacy animation lessons keep their movie files but are no longer replayed.
- Cloud Hand-off (Mac): the `../friday-extensions/extensions/cloud-handoff` extension (unpublished). Its `cloud_handoff_start` starts the job through host op `handoff`; Friday asks it for each turn (`Plugins.turn`), which it posts to `/v1/cloud` with the token from host op `account`. The phone's `ContextTools.cloudHandoff` is `false`; the whole feature is parked (see `server/AGENTS.md`). Local hand-off to Friday Agents Chat is unaffected.
- Audio: AEC3 is a copy of spacevibes365/webrtc-aec3 @999742d, whose 622 upstream files were re-vendored from freedesktop webrtc-audio-processing 2.1 + abseil 20240722.0 and diffed identical. Our only change: the wrapper turns the high-pass filter on. Apple voice processing was dropped: about 1 s to start, it muted every input on the device meanwhile, attenuated other apps' mic (-74 vs -31 dB), and its device-change notices once left the mic deaf. Pairing by arrival put the reference 17 ms late (4 dB); anchored timelines (AVAudioConverter chunk sizes jitter) give a steady ~60 ms lead and 25-44 dB after ~5 s of Friday's voice. Talk-over listens above 0.06 (a voice through the canceller reads ~0.2, below `AudioIO.speechLevel`), and pauses do not reset its count. Live's `NO_INTERRUPTION` stops input transcription while it talks. The `audio` selftest sets output volume 60 and restores it, plays voice Daniel beside a raw listener and Samantha (afplay) talking over. Quit the installed Friday first: it opens and closes a conversation when a selftest starts (cause unknown).
- Live sees a screenshot sharply (0.0-unit aim error) only as a user turn; inside `functionResponse.parts` it rates 0-2/10. The old 1 fps frame stream was most of the Live bill. A failed capture re-raises the island note via `Permissions.failed(.screen)`.
- Speech: Apple's engine (SpeechAnalyzer/SpeechTranscriber, macOS 26) falls back to en-US for dictation. The wake phrase (`Config.wakePhrase`, default "Hey Friday") matches whole consecutive words; the first start downloads the model (~6 s) and needs no speech-recognition prompt. Onboarding voice previews are bundled because the picker comes before sign-in.
- Selftest specifics: `writer` opens its own fixture window, takes focus, and uses a stubbed generator plus one real model call; real-field checks need a focused field in another app and synthetic right Option events. `capture` runs on synthetic readings; `capture-live` opens TextEdit and Finder fixtures for ~5 s each and fails if you take focus. `dashboard` mounts every page off-screen. `lessons` replays at zero volume and draws in 2D and 3D on a synthetic screenshot. `doctor` prints `list_open` and captures each screen. `memory-dream` adds two inbox guesses and passes when the inbox empties and links are written. `plugins` builds a fixture dylib with swiftc and installs it from a file:// index. `local-models` waits up to an hour and caches models in the Hugging Face cache and `~/.friday-local`; uninstalling stops its servers. `cloud-handoff` needs a signed-in home; its stub returns `sessionId` `selftest-session` and a `changedTarGz` holding `b.txt`. `local-routing` covers generate, SSE, vision routing, markup tool-call fallback and restore. `google-calendar-live` creates, edits and deletes one event tomorrow at 09:00.
- Dashboard QA: a System Events menu click never makes Friday frontmost. With an app in fullscreen the menu bar is hidden, so a synthetic click at the status item lands in that app.
- Films: `video/film-v2/` is the current film (33.8 s, eleven beats, notes in `video/film-v2/REVIEW.md`). It leads with the zero-input reply: one tap of right Option and Friday writes from the thread and memory, while typing or saying a few words is only a nudge. `video/film/` is the older 54 s demo (`video/film/compositions/screen.html`). Run `npx hyperframes check --json`, then `npx hyperframes render --quality delivery --output renders/friday-demo.mp4`; every `video/*/renders/` is git-ignored.
- Sealed boxes: after a box deploy, commit the new digest in `FridayChat/Sources/FridayChat/Released/` and ship both apps.
