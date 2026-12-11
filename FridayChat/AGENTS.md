# FridayChat

Standalone Swift package (macOS 14) holding the Mac app's chat, plus the face, theme and the Friday Cloud attestation. Linked by root `Package.swift` (`FridayUI`, `Friday`). The iPhone app is the Expo app in `../friday-chat/apps/mobile`, which ports this chat engine to TypeScript; keep the two wire formats in step.

## WHERE TO LOOK
| Task | File | Notes |
|------|------|-------|
| Send, tool loop, streaming | `Sources/FridayChat/ChatEngine.swift` | `@MainActor`; up to 8 tool rounds; Auto (`ChatMode.fast`) answers on `gemini-3.5-flash-lite` with minimal thinking and hands the turn to `gemini-4-hydrogen` (high) when it calls `think_harder`; Thinking is Hydrogen high throughout; text/thought deltas flushed every 40 ms; `ask_question` waits on a continuation; `create_image`; regenerate/edit keep versions |
| Gateway turns | `Sources/FridayChat/TurnStream.swift` `TurnStream` | `POST /v1/turns`, SSE; on a transient drop reattaches with `GET /v1/turns/<id>?after=<last id>` (5 tries) |
| Context service | `Sources/FridayChat/ContextClient.swift` `ContextClient` | `/v1/context/chats`, `/v1/context/tool`, `/v1/context/task`, `/v1/context/events`, push registration |
| Phone model's tools | `Sources/FridayChat/ContextTools.swift` `ContextTools` | bridges context tools plus `friday_mac_task`, `friday_agent_reply`; `cloudHandoff = false` |
| Local storage | `Sources/FridayChat/ChatStore.swift` | `<id>.json` + `index.json` in `chats/` (`summary`, `base`, `dirty`) |
| Models, Codable | `Sources/FridayChat/ChatModel.swift` | `ChatMessage`, `Chat`, `ChatSummary`, `ChatQuestion`, `AgentEventItem`, `ChatAccount` |
| Markdown | `Sources/FridayChat/Markdown.swift` (parser), `Sources/FridayChat/MarkdownView.swift` (renderer), `Sources/FridayChat/RichBlocks.swift`, `Sources/FridayChat/WebAssets/render.html` | own block parser (mermaid, chart, math, tables); `NSCache` for blocks and inline text; mermaid/KaTeX render offline in a `WKWebView` |
| Views | `Sources/FridayChat/ThreadView.swift`, `Sources/FridayChat/ChatListView.swift`, `Sources/FridayChat/ComposerView.swift`, `Sources/FridayChat/ReplyView.swift`, `Sources/FridayChat/QuestionCardView.swift` | `ChatListView` is public but unused (iOS has `DrawerView`) |
| Face, theme | `Sources/FridayChat/FridayFace.swift`, `FridayFaceModels.swift`, `FaceBrain.swift`, `Sources/FridayChat/ChatTheme.swift`, `ChatChrome.swift` | `FaceBrain`, `EyeAvatar`, `EyeColor`, `FaceSettings`; web port is `site/face.js`; `FridayUI` re-exports face types by typealias |
| Attestation | `Sources/FridayChat/Sealed.swift`, `Sources/FridayChat/Released/gateway.txt`, `Sources/FridayChat/Released/context.txt` | see below |

## SEALED CLOUD
- `SealedCloud` calls `/v1/attest?nonce=<32 bytes>`, records the TLS leaf SPKI hash, verifies the RS256 token against Google's Confidential Computing JWKS: `swname == CONFIDENTIAL_SPACE`, `dbgstat == disabled-since-boot`, `image_digest` listed in `Sources/FridayChat/Released/` (`Sources/FridayChat/Released/gateway.txt` or `Sources/FridayChat/Released/context.txt`), `eat_nonce == [nonce, leaf hash, box key hash?]`. Then every request on `SealedCloud.session` is pinned to that leaf key; a new certificate is attested again.
- `Sources/FridayChat/Released/`: one `sha256:<hex>` per line, plus `<name>.txt.sig` (base64 Ed25519 over `friday-released:<name>\n` + the list, release key `SealedService.releaseKey` = `rust/installer/release-key.pub.pem`, pinned by a test). Written only by `server/deploy-box.sh`; `scripts/release.sh` publishes both at `https://friday.vastveit.dev/sealed/`. A digest missing from the bundled list is looked up there (`SealedService.signedDigests`), so a new box needs no app update. A box neither list knows posts `SealedCloud.untrusted`; the Mac's `Updater` nudges and installs the update, and `Account` reports it instead of a cancelled request. Never hand-edit or add an unpublished digest.
- Mac uses it via `Config.sealed`, iPhone via `Settings.sealed`. Gateway/context calls must go through that session, never `URLSession.shared`.
- What it covers: root `SECURITY.md`.

## CONVENTIONS
- Manifest `swift-tools-version:6.1` with `swiftLanguageModes: [.v5]`; shared state uses `@unchecked Sendable` + `NSLock`.
- Resources are `.copy` (WebAssets, Fonts, Released files); lookups try `Bundle.module` subdirectory, then flat.
- One target for both platforms: `#if canImport(UIKit)` / `#if os(iOS)`; `ChatHaptics` and some sheets are iOS only.
- Glass: `.glassEffect` on OS 26, `.ultraThinMaterial` before, solid tint with Reduce Transparency.
- Theme colors follow `EyeColor.current` (`UserDefaults` `friday.face.color`); `FaceSettings` sync is last-write-wins on `updated`.
- Decoding is tolerant: `decodeIfPresent ?? default`; questions/events accept camelCase and snake_case, encode camelCase; ids lowercased UUIDs.
- Sync: `ContextClient.save` strips images and file data (media stays on the device); HTTP 409 -> `Conflict(stored:)` -> `ChatEngine` merges by message id, keeps local images, retries once.
- Gemini bodies are untyped `[String: Any]`; model names live in `ChatEngine`.
- Tests: Swift Testing (`@Test`, `#expect`), no XCTest.

## ANTI-PATTERNS
- No state mutation from `onScrollVisibilityChange` inside `ThreadView`'s `LazyVStack`: it looped layout forever. The bottom marker stays outside the lazy stack and only the jump button reads it.
- Never weaken a `Sources/FridayChat/Sealed.swift` check or bypass `SealedCloud.session`.
- Never upload image/file bytes in chat sync.
- Do not flip `ContextTools.cloudHandoff` alone: the `/v1/cloud` hand-off is parked server-side.
- Never replay `thought` parts into multi-turn `contents` (pinned in `ChatEngineTests`).
- Register `WKScriptMessageHandler`s through `WeakScriptHandler`, or `WKWebView` rows leak.
- In `Sources/Friday/`, qualify `FridayChat.Chat` / `FridayChat.ChatMessage`: the app has its own `Chat` and `WriterOverlay.ChatMessage`.

## COMMANDS
```sh
swift build --package-path FridayChat
swift test --package-path FridayChat     # ChatEngine, cloud tool, Sealed tests
swift build --product Friday             # from repo root: package inside the Mac app
```
Mac integration: `--selftest chat` and `cloud-context` (see root AGENTS.md).
