# server/ - Friday Cloud gateway + context service

Bun/TypeScript package (deps: `jose`, `e2b` only; Firestore, Secret Manager, Resend, APNs and ACME are plain `fetch`/`node:http2`) with two entries, each sealed in its own Confidential Space box: `index.ts` (gateway: Firebase sign-in, invite allowlist, daily budget, server-held model key) and `context.ts` (encrypted cloud context, remote MCP, OAuth 2.1). Apps trust a box only when its attestation names a digest in `FridayChat/Sources/FridayChat/Released/` (`FridayChat/Sources/FridayChat/Released/gateway.txt` or `FridayChat/Sources/FridayChat/Released/context.txt`) and pins its TLS key (`FridayChat/Sources/FridayChat/Sealed.swift`, SECURITY.md). Own runtime, tests and deploy (score ~22).

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Gateway routes, auth, env | `index.ts` `gateway()` | `/health`, `/source` (302 to the repo, AGPL s13), `/signin`, sealed-only `GET /v1/attest?nonce=` (`{token, imageDigest}`, `eat_nonce` = [nonce, sha256 TLS leaf SPKI]), `/v1/{email-link,access,invites,invites/send,plan,admin/plan,account/discovery}`, `/v1/live` (WS), `/v1/generate`, `/v1/turns`, `/v1/preview`, `/v1/agents/relay`, `/v1/push/{register,send}`, parked `/v1/cloud`, public `/v1/invite` (`site/` form) |
| Pricing | `index.ts` `cost()`, `prices` | USD per 1M tokens by modality, thoughts at text-output rate, `cachedContentTokenCount` at the model's implicit-cache rate (`cached`; agent loops are mostly cache hits); update when upstream prices change (`gemini-3.8-flash` doubles 2027-01-01) |
| Quota, plans, invites | `quota.ts` | `Memory*` locally, `Firestore*` sealed: `fridayQuota` (`<uid hash>-<day>-usage`, `<uid hash>-<Monday YYYY-MM-DD>-coding`, persistent `<uid hash>-account`: plan, planInterest, discovery), `fridayInvites` (`approved`, `invitedBy`, `joinedAt`), `fridayInviters` (`sent`); `grant` = one commit guarded by `updateTime`; `googleHeaders()` (metadata-server token) used by 5 modules |
| Sealed box | `tee.ts` | `attestation()`, `boxKey()` (RAM RSA-OAEP-3072), `localAttestor`, `launcherToken`, `serveSealed` (ACME http-01 on 80, TLS 443, renew at 2/3), `secret()` |
| Sign-in / account page | `signin.ts` | Firebase Google + email link, CSP, no-store; `?state=` hands off to the app, else account page (site Worker serves it as `/account`); calls the gateway at absolute `api` origin |
| Emails | `email.ts` | `signInMail`, `inviteMail`, `signInLink` (Identity Toolkit `returnOobLink`), `sendMail` (Resend); sender `EMAIL_FROM` |
| Push | `push.ts` | APNs ES256 over `node:http2`, `fridayDevices`; prunes 410 / `BadDeviceToken` / `Unregistered` |
| Link previews | `preview.ts` | `allowedURL`, `linkPreviews`, `parsePreview` |
| Mac-phone relay | `agentsRelay.ts` | binary frames only, <=4 MB frame, 1013 on backpressure |
| Texting Friday (iMessage) | `imessage.ts` | off unless Secret Manager holds `friday-imessage-relay-secret` and `friday-imessage-address`; signed-in `POST /v1/imessage/link` -> `{code, address}` (6 chars, 10 min, RAM only); relay-secret `POST /v1/imessage/claim` and `/v1/imessage/generate` (generateContent charged to the claimed uid's daily budget). Relay and its own SECURITY.md: `../friday-extensions/extensions/text-friday` |
| Parked cloud hand-off | `cloud.ts`, `provider.ts` | 503 unless `E2B_API_KEY`; keep the code |
| Tests | `*.test.ts` (4 suites) | hermetic on `127.0.0.1:0`: local JWKS, fake upstream, injected `web`/`mail`/`apnsSender`/`attest`/`now` |
| Images | `Dockerfile`, `Dockerfile.context` | explicit `COPY` file lists + `tee.launch_policy` labels |
| Owner-only ops | `deploy-box.sh`, `invite.ts`, `README.md` | need the maintainer's cloud project; see `docs/maintainers.md` |
| Swift client | `Sources/Friday/Account.swift`, `Sources/Friday/Support.swift` | `<gatewayURL>/v1/<path>`; URL/Firebase key from UserDefaults, else Info.plist from `scripts/bundle.sh` |

## GATEWAY CONVENTIONS
- Sealed mode = `GATEWAY_HOST` (Firestore stores, Secret Manager, TLS in the box); `JWKS_URL` is local-test only and throws there.
- Access: verified email in `OWNER_EMAILS` (`;`/`,`) or `fridayInvites.approved` (cached 5 min), else 403. `POST /v1/access` -> `{email, access: approved|waitlist}`, records waitlist, sets `joinedAt` on first approved check-in. Invite writes use `updateMask` (never clear `approved`). `INVITES_PER_USER` 3, owners unlimited; `/v1/invites/send` 409 = already has Cloud, 403 = none left.
- Models: `/v1/generate` + `/v1/turns` allow `gemini-4-neon` (task summaries), `gemini-4-hydrogen` (chat), `gemini-3.8-flash`, `gemini-3.5-flash-lite`, `gemini-3.1-flash-image`; `stream: true` passes SSE through. `/v1/live` needs a `{setup}` first frame and pins `gemini-4-live`. Clients never get a model token.
- `/v1/turns`: gateway reads the stream itself and buffers in RAM, so the reply finishes and is charged if the client drops. SSE `event: turn {id}`, then `id: <n>` chunks; `GET /v1/turns/<id>?after=<n>` replays for the owner, 404 5 min after end or after restart (client asks again).
- Errors: 401 auth, 403 not invited, 429 budget/rate, 503 missing key/store, 502 upstream. Live out of budget closes 1008; the app stops reconnecting on 1008 or a 4xx handshake.
- Plans and billing (user decision 2026-12-11): `free`, `plus` $20/mo, `ultra` $100/mo (`billing.ts`, Stripe over plain `fetch`; on only when Secret Manager holds `friday-stripe-secret-key` and `friday-stripe-webhook-secret`). `POST /v1/plan` answers a Checkout or portal `{url}`; new customers get 30 days free with a card; `POST /v1/billing/webhook` checks Stripe's signature, approves the buyer's email (paying skips the invite list) and sets the plan from a fresh read of the subscription, so event order does not matter. `/v1/plan` is open to waitlisted callers. Stored legacy `mini`/`pro` read as `plus`, `max` as `ultra`.
- Budget: one per user per UTC day, owners included, by plan (`planBudgetRatios`: `free` and `plus` 1x = `DAILY_BUDGET_USD` default 3, `ultra` 5x). Coding pot: `/v1/generate` and `/v1/turns` with `pot: "coding"` (only `gemini-4-neon`, `gemini-4-hydrogen`; Friday's local endpoint for Friday Agents Chat sends it) skip the daily budget and spend a separate weekly one by plan (UTC week from Monday; `codingBudgetRatios` over `CODING_BUDGET_USD` default 10: `free` $10, `plus` $50 (about 1.3 h of Neon agent work, a little above ChatGPT Plus's Codex allowance), `ultra` $250; `<uid hash>-<Monday YYYY-MM-DD>-coding`); at the cap a 429 whose message starts `insufficient_quota:` and says "Weekly usage limit reached", which omo treats as a billing failure and moves to the user's fallback model. `GET /v1/plan` -> `{plan, budget, used, purchasable, prices?, trial?, coding: {budget, used, resets}}` (microdollars); without billing `POST /v1/plan` paid key -> 409 `coming_soon`; `/v1/admin/plan` owners only. `/v1/account/discovery` first write wins, `detail` <=200 chars. Generate charged at reply end, Live per turn; a call starts while any budget is left, so the last can overshoot.
- Email sign-in never uses Firebase's mailer: Identity Toolkit link rewritten onto `/signin` with the app's `state`, sent through Resend; `EMAILS_PER_ADDRESS_PER_DAY` 5, `EMAILS_PER_CALLER_PER_DAY` 20. Without `state` from the site origin it returns to the site's `/account`.
- CORS: `/v1/invite` `*` (no token, `INVITES_PER_DAY` 5 per last `x-forwarded-for`); `/v1/email-link`, `/v1/access`, `/v1/invites*`, `/v1/plan` allow the site origin only.
- `/v1/preview`: not charged, `PREVIEWS_PER_DAY` 300; public default-port https only on every hop, no IP literals / `localhost` / `.local` `.internal` `.lan` `.home`, <=5 redirects, 5 s, <=512 KB, cache 1 h / 2000 entries. Hostnames are not resolved (public name -> private IP is not caught). Tests inject `web`.
- `/v1/agents/relay?mac=<32 hex>&role=mac|phone`: pairs two sockets per `(uid, room)`, sends `paired`, never persists or logs bodies. The QR secret keys end-to-end AEAD, so the gateway sees account, timing and lengths only.
- Sign-in page: handoff to `friday://` always needs a click; sign-in starts and ends on the same Mac (nonce 30 min). The site Worker proxies `/__/auth/*` so Firebase's auth domain is the site domain.

## ANTI-PATTERNS
- Never ship the model key to a client; it is read from Secret Manager inside the box.
- Never add to `tee.launch_policy.allow_env_override` anything that changes where data goes (upstream URLs, `E2B_API_KEY`, `JWKS_URL`): operator env is not attested.
- Never log bodies, chat/context data, tokens or tool arguments: `log_redirect=always` sends stdout to operator-visible logs.
- Both Dockerfiles copy explicit file lists: a new import must be added to every image that loads it (`context.ts` imports `index.ts`, so all of `index.ts`'s imports too).
- `/v1/turns` buffers and relay rooms are single-process `Map`s: do not scale out without a shared rendezvous.
- Never put a CDN proxy in front of the sealed hosts: TLS must end in the box to match the attested SPKI.
- Keep Firestore client access denied for every `friday*` collection; no HTTP-referrer-restricted key for the macOS token refresh.
- Do not run owner-only ops (deploy, invites, cloud setup) without the maintainer.

## CONTEXT SERVICE (`context.ts`)
`contextService(config)`: the user's encrypted context for their devices and remote agents. Same sealed-box model; `CONTEXT_HOST` turns on sealed mode.
- `GET /v1/attest?nonce=` -> `{token, publicKey, imageDigest}`, `eat_nonce` adds sha256 of the box key DER.
- Vault key in RAM only: `PUT /v1/context/key` unwraps it with the boot-time `boxKey()` into the `keys` map; nothing key-related is stored (no KMS, legacy `wrapped` field deleted). After a restart sync/ids/inbox/tool/task/preferences/chats/events answer 409 until the Mac re-sends it (next inbox pull, <=20 s).
- Routes (Firebase token + invite allowlist): key, `DELETE /v1/context`, sync (<=4 MB, <=500 items), ids, relay (devices only: `GET` returns the synced `relay` record `{mac, secret}`, the Friday Agents Chat link key the phone uses to connect without a QR; never indexed, never reachable by agent tokens), inbox (+ack), tokens, audit, tool, task (devices only: `friday_task` inbox item), preferences (LWW), chats (`chat:<uuid>` <=700 KB, `PUT` needs `base` = last `updated`, else 409 with the stored chat), events (24 h TTL, <=256 KB, `/reply`), files (`PUT`/`GET`/`DELETE /v1/context/files/<id>` where `<id>` matches `^file:[0-9a-f]{64}$` and equals `file:` + SHA-256 hex of body, <=20 MB; `fri_` write tokens may `PUT`/`GET`, read-only `fri_` tokens may `GET`, agent access audited as `file_put`/`file_get`, 409 without RAM key).
- Sealing: AES-256-GCM, AAD `${uid}|${id}`, `fridayVault/<sha256 uid>/{records,inbox,audit}`, TTL `deleteAfter`. Files are sealed the same way (content type + raw bytes) and stored in GCS bucket `${project}-friday-vault` (derived from `FIRESTORE_PROJECT_ID ?? FIREBASE_PROJECT_ID`, the same operator-set project as the records, so a redirect exposes only sealed bytes) under `fridayVault/<sha256 uid>/files/<sha256 of id>`; `DELETE /v1/context` wipes files too. Before deploying `friday-context`, create bucket `<project>-friday-vault` (uniform access, public access prevention) and grant `roles/storage.objectAdmin` on it to `friday-context@<project>.iam.gserviceaccount.com`. Record ids are only base64url-encoded: keep anything sensitive inside the sealed data. Tokens/OAuth grants in `fridayAgentTokens`, clients in `fridayOAuthClients`.
- Index: per-user `:memory:` FTS5, dropped after 30 min idle; sync updates a warm index but never loads a cold one; expired records purged before any tool reads.
- 6 MemFS tools (`tools`, shared by `/v1/context/tool` and `/mcp`): `friday_core_memory`, `friday_recall` (scopes all/memory/activity/recent/summary, top 8; returns optional `source`/`collection`/`file` on notes that have them), `friday_remember` (write token, optional `source`, `collection`, `file` and `kind: "saved"`, seals `inbox:<uuid>`), `friday_today`, `friday_snapshots`, `friday_chronicle` (`meta.timeZone`/`meta.weekStart`, Foundation numbering, default UTC, 2 = Monday). Legacy tool names and record prefixes are rejected. Devices also get `friday_agent_reply`.
- `POST /mcp`: `fri_` tokens or OAuth 2.1 PKCE S256 (`/.well-known/*`, `/oauth/{register,authorize,token}`, one-time codes, refresh rotation).
- Local mode: plain HTTP, `Bearer test:<uid>:<email>` (all approved), fake attestor with `GET /test/jwks`, memory stores; `CONTEXT_DIGEST` sets the fake digest.

## COMMANDS
```bash
cd server && bun install && bun test          # 4 hermetic suites
cd server && bun index.ts                     # gateway, HOST 127.0.0.1 PORT 8080 (PORT=0 = free port)
cd server && CONTEXT_LOCAL=1 bun context.ts   # context service, PORT 8787
FRIDAY_HOME=<scratch> .build/debug/Friday --selftest cloud-context -contextURL http://127.0.0.1:<port> -contextTestIdentity test:<uid>:<email>
cd ../friday-chat/apps/mobile && bun qa/harness.mjs   # scripted model + real gateway + real context for the iPhone app
```
