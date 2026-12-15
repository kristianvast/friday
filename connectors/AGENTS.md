# connectors/ - coding-agent connectors for the Agent Bridge

Agent-side clients that put interactive coding-agent sessions on Friday's Agent Bridge (turn finishes, questions answered from the Mac or iPhone, follow-up prompts). Own runtime (TypeScript on Bun/Node) and its own wire contract, so it has its own file (score ~9, distinct domain). Protocol: `docs/agent-bridge.md`; Friday's side: `Sources/Friday/AgentBridge.swift`.

## STRUCTURE
- `omo/friday-connector.ts` (~820 lines): omo / pi-coding-agent extension, default export `fridayConnector(pi)`; works in the omo TUI and the OmO desktop app. `scripts/bundle.sh` copies it into Friday.app's Resources, and `MCPRegistration.syncOmoConnector` writes it to `~/.omo/agent/extensions/friday-connector.ts` while omo is installed and Agent Sessions is on (at launch, on toggle, after the Extensions page installs omo), so a change here reaches users with the next Friday release.
- `omo/friday-connector.test.ts`: `bun:test` suite (5 tests).
- The Claude Code connector is NOT here: it is `Sources/Friday/ClaudeConnector/`, a mod Friday installs into `~/.claude/skills/friday-connector` while the Claude Code skill is on, sending one-shot messages through `Friday --agent-relay <socket>`.

## WHERE TO LOOK
| Task | Symbol | Notes |
|------|--------|-------|
| Socket path | `defaultSocketPath(env)` | `$FRIDAY_HOME/agent-bridge.sock`, else Friday's Application Support folder; mode 0600 |
| Should this session connect? | `detectSurface`, `isDesktopHostEnv` | returns `tui`, `desktop` or `null` |
| Working / finished state | `TurnTracker` | `idle` / `working`; `finished` waits until active wake sources (`omo.task`, `omo.dag`, `wake_source_state`) drain |
| Titles and summaries | `readFirstUserPrompt`, `readFirstUserTitle`, `readRecentTurnContext` | bounded `fs.readSync` head/tail reads of the JSONL transcript; strip scaffolding tags (`<system-reminder>`, `<recalled-memory>`, `<environment_context>`, mode tags) |
| Socket client | `FridayBridgeClient` | NDJSON over a Unix socket, reconnect 500 ms -> 10 s, 20-message offline queue, coalesces `session_update`, cancels stale `question_opened` |
| Questions | `installFridayQuestionBridge`, `installRunnerBridge` | patches `ExtensionRunner.prototype.setUIContext` once (guard `Symbol.for("friday-connector.ui-binding.v1")`) so the local prompt races Friday's `answer_question` |

## WIRE MESSAGES
- Agent -> Friday: `hello` (v1), `session_update`, `turn_finished`, `question_opened`, `question_resolved`, `prompt_ack`.
- Friday -> agent: `hello_ack`, `answer_question`, `send_prompt` (`mode`: `follow_up` | `steer`).
- A field change here must change `docs/agent-bridge.md` and `Sources/Friday/AgentBridge.swift` in the same change.

## CONVENTIONS
- One `WeakMap` from each `QuestionUI` to its connector state, so concurrent threads in the desktop host answer under their own `session_id`; single-session fallback only outside desktop hosts.
- Node built-ins only (`node:net`, `node:fs`, `node:crypto`); no npm dependencies.
- Bridge failures never break the agent: the client queues and reconnects, and the local UI keeps working without Friday.

## ANTI-PATTERNS
- Never connect subagents or headless runs: `SENPI_SUBAGENT=1`, `OMO_SUBAGENT=1`, `isSubagent`, `parentSession`, `spawnedBy`, and `print` / `json` / headless `rpc` modes must return `null`.
- Never read whole transcripts: keep the byte caps on the JSONL readers.
- Never patch the runner prototype twice; keep the symbol guard.
- No fixed sleeps in tests: await the exact socket message with a bounded timeout.

## COMMANDS
```bash
bun test connectors/omo/friday-connector.test.ts
```
