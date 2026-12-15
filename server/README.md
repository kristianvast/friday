# Friday gateway

Run locally with `bun install`, `bun test`, and `bun run start`. The default listener is `127.0.0.1:8080`; `PORT=0` picks a free port. Local mode uses volatile quota; `JWKS_URL` may point to a local test JWKS. The sealed box (`GATEWAY_HOST`) uses Firestore and only Google's verifier keys.

| Request | Response |
| --- | --- |
| `GET /health` | `200 {"ok":true}`  |
| `GET /source` | `302` to the GitHub repository, the source offer AGPL-3.0 section 13 asks of a network service. A hosted fork must point it at its own modified source |
| `GET /signin?state=<app nonce>` | Firebase Google and email-link sign-in page |
| `GET /signin` | Website sign-in: Friday Cloud access status and the DMG download |
| `POST /v1/email-link` with `{email,state?}` | `{ok:true}`; emails a Friday-styled sign-in link through Resend (no Firebase mailer), 429 past the daily caps |
| `POST /v1/invites` | `{left,sent:[{email,joined}]}` for a Cloud user; `left` is null for `OWNER_EMAILS` |
| `POST /v1/invites/send` with `{email}` | Approves and emails the invitee, answers the updated list; 403 when none are left (`INVITES_PER_USER`, default 3), 409 when they already have Cloud |
| `POST /v1/access` | `{email,access:"approved"|"waitlist"}`; a waitlisted caller is recorded in `fridayInvites`; an invitee's first approved check-in moves a `free` plan to `plus` |
| `GET /v1/plan` | `{plan,budget,used,purchasable,prices?,trial?,coding:{budget,used,resets}}` for any signed-in account, waitlisted included (`budget` and `used` in microdollars; default plan `free`; `prices` in USD and `trial` only with billing on) |
| `POST /v1/plan` with `{plan}` | With billing: a subscriber gets `{url}` of the Stripe portal (switch or cancel there); otherwise `plus`/`ultra` gets `{url}` of Stripe Checkout (first month free for a new customer) and `free` sets the plan. Without billing: `free` sets the plan, a paid key records `planInterest` and answers 409 `{status:"coming_soon",plan}` |
| `POST /v1/billing/webhook` | Stripe only (signed with `friday-stripe-webhook-secret`, 5 min tolerance): `checkout.session.completed` links the Stripe customer and approves the buyer's email, `customer.subscription.*` re-reads the subscription and sets the plan (`active`/`trialing`/`past_due` keep it, anything else is `free`) |
| `POST /v1/admin/plan` with `{uid,plan}` | Owner-only (`OWNER_EMAILS`); grants any plan (`free`, `plus`, `ultra`) to a Firebase UID |
| `POST /v1/account/discovery` with `{channel,detail?}` | `{ok:true,stored:boolean}`; stores the optional onboarding attribution answer once per account (first write wins; 14 allowed channels, `detail` max 200 chars) |
| `GET /v1/live` (WebSocket, `Authorization: Bearer`) | Relays Gemini Live with the model pinned to `gemini-4-live`, charges each turn's `usageMetadata`, closes with 1008 when the day's budget is spent; 403 unless the verified email is approved (`bun invite.ts <email>`) or in `OWNER_EMAILS` |
| `POST /v1/generate` with `{model,body,stream?}` | Gemini `generateContent` JSON and status, or the SSE stream; charged from `usageMetadata` |
| `POST /v1/invite` with `{email,github?}` | `{ok:true}`; no sign-in, CORS open for the website's form |

Invite requests are stored in the Firestore collection `fridayInvites` (one document per email, so a repeat overwrites) and capped by `INVITES_PER_DAY` (default 5) per calling address and UTC day; read them in the Firebase console. Live and generate require `Authorization: Bearer <Firebase ID token>`. `401` means invalid/missing authentication; `429` means the day's usage is spent or Gemini rate-limited; `503` means missing Gemini key or unavailable quota storage. Every Firebase UID has an account plan (`free` by default, stored in `fridayQuota/<sha256 uid>-account` without a `deleteAfter` TTL) with a per-plan daily budget per UTC day, owners included, priced from each reply's real token counts at the paid-tier rates in `index.ts` `prices`. Daily budgets scale from `DAILY_BUDGET_USD` (default 3): `free` and `plus` 1x ($3), `ultra` 5x ($15). Weekly coding budgets scale from `CODING_BUDGET_USD` (default 10): `free` $10, `plus` 5x ($50), `ultra` 25x ($250). Plus is $20/month and Ultra $100/month (`billing.ts` `planPrices`; Stripe prices with lookup keys `friday_plus_monthly` and `friday_ultra_monthly`, tax added by Stripe Tax); paid plans keep the daily and weekly resets. A request or Live session starts only while some budget is left, so the last one can overshoot slightly. Per-user budgets are not a project-wide spend cap.

## Owner-approved setup only

Confirm billing is enabled on `friday-voice-tvomt`. Run these from the repository root only after approval:

```bash
PROJECT=friday-voice-tvomt
REGION=europe-west1
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com \
  firestore.googleapis.com secretmanager.googleapis.com generativelanguage.googleapis.com \
  firebase.googleapis.com identitytoolkit.googleapis.com securetoken.googleapis.com --project="$PROJECT"

# Only if the project does not already have a (default) database.
gcloud firestore databases create --database='(default)' --type=firestore-native --location="$REGION" --project="$PROJECT"
gcloud firestore fields ttls update deleteAfter --collection-group=fridayQuota --database='(default)' \
  --enable-ttl --project="$PROJECT"

gcloud iam service-accounts create friday-gateway --project="$PROJECT"
RUNTIME="friday-gateway@$PROJECT.iam.gserviceaccount.com"
gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$RUNTIME" --role=roles/datastore.user
BUILD_SA="$(gcloud builds get-default-service-account --project="$PROJECT")"
gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$BUILD_SA" --role=roles/run.builder
```

In Firebase Console, add Firebase to `friday-voice-tvomt` if needed and register a web app. Under Authentication → Sign-in method, enable Google (select a support email) and Email/Password → Email link (passwordless sign-in). Use the web app's `apiKey`, `authDomain`, and `projectId`. Do not use an HTTP-referrer-only browser key for the macOS refresh request; restrict the Firebase API key to the required Firebase APIs. Deny Firebase clients direct access to `fridayQuota` and `fridayInvites` in Firestore Security Rules; the boxes' service accounts use IAM.

In Google AI Studio → API keys, import/select `friday-voice-tvomt` and create a dedicated Gemini API key. Store it and the Firebase web key via hidden input (Bash; no key files):

```bash
(
  set +x
  read -r -s -p "Gemini API key: " KEY; printf '\n'
  printf %s "$KEY" | gcloud secrets create friday-gemini-api-key --data-file=- --replication-policy=automatic --project="$PROJECT"
  read -r -s -p "Firebase web API key: " KEY; printf '\n'
  printf %s "$KEY" | gcloud secrets create friday-firebase-web-api-key --data-file=- --replication-policy=automatic --project="$PROJECT"
)
for SECRET in friday-gemini-api-key friday-firebase-web-api-key; do
  gcloud secrets add-iam-policy-binding "$SECRET" --project="$PROJECT" \
    --member="serviceAccount:$RUNTIME" --role=roles/secretmanager.secretAccessor
done

```

## Sealed boxes (owner-approved setup only)

Both servers run on Confidential Space VMs: `friday-gateway` (`index.ts`, https://gateway.friday.vastveit.dev) and `friday-context` (`context.ts`, https://context.friday.vastveit.dev). Each gets its TLS certificate at boot and keeps the key in memory, and the apps trust a box only when its attestation names a digest in `FridayChat/Sources/FridayChat/Released/<box>.txt`. There is no Cloud KMS: the context box receives each user's memory key from their devices and keeps it in memory. Run once per box (`BOX=gateway` or `BOX=context`), after approval:

```bash
PROJECT=friday-voice-tvomt
REGION=europe-west1
BOX=gateway
gcloud services enable compute.googleapis.com confidentialcomputing.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com --project="$PROJECT"
gcloud artifacts repositories create friday --repository-format=docker --location="$REGION" --project="$PROJECT"
gcloud iam service-accounts create "friday-$BOX" --project="$PROJECT"
VM_SA="friday-$BOX@$PROJECT.iam.gserviceaccount.com"
for ROLE in roles/datastore.user roles/logging.logWriter roles/confidentialcomputing.workloadUser; do
  gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$VM_SA" --role="$ROLE"
done
gcloud artifacts repositories add-iam-policy-binding friday --location="$REGION" --project="$PROJECT" \
  --member="serviceAccount:$VM_SA" --role=roles/artifactregistry.reader
gcloud compute addresses create "friday-$BOX" --region="$REGION" --project="$PROJECT"
gcloud compute firewall-rules create "friday-$BOX-web" --project="$PROJECT" --network=default \
  --direction=INGRESS --allow=tcp:80,tcp:443 --target-tags="friday-$BOX" --source-ranges=0.0.0.0/0
gcloud compute addresses describe "friday-$BOX" --region="$REGION" --project="$PROJECT" --format='value(address)'
```

The gateway's service account also needs `secretmanager.secretAccessor` on the four secrets above and the `fridayEmailLinks` role. For the context box, enable TTL on `deleteAfter` for the `records`, `inbox`, `audit` and `fridayAgentTokens` collection groups, and deny Firebase clients access to `fridayVault`, `fridayAgentTokens` and `fridayOAuthClients` in the Firestore rules. Point each host at its static address with a DNS-only (grey cloud) A record on Cloudflare, since a proxied record would end TLS outside the box, and add both hosts to Firebase Authentication's authorized domains. Then run `server/deploy-box.sh $BOX`: it builds from `git archive HEAD`, records the digest, and creates or resets the VM. Commit the digest file and ship the apps. Remove a digest from the list (and ship) to stop the apps trusting that image. Check a box with `curl "https://$BOX.friday.vastveit.dev/v1/attest?nonce=$(head -c32 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=')"`, or read `gcloud compute instances get-serial-port-output friday-$BOX`.

## Protocol sources

- Live `gemini-4-live`: [ephemeral token guide](https://aistudio.google.com/docs/live-api/ephemeral-tokens), [Live wire reference](https://aistudio.google.com/api-reference/live), [v1beta REST discovery](https://generativelanguage.googleapis.com/$discovery/rest?version=v1beta). The REST `AuthToken` schema uses `bidiGenerateContentSetup` and a `fieldMask` for the SDK's `liveConnectConstraints`; it locks model and audio modality while leaving voice, tools, and resumption handles client-settable. WebSocket: `v1beta` `BidiGenerateContentConstrained`, `access_token` query parameter. The current guide specifies `v1beta` for ephemeral tokens, not the older `v1alpha` endpoint.
- Generation: [gemini-4-neon](https://aistudio.google.com/docs/models/gemini-4-neon), [gemini-3.8-flash](https://aistudio.google.com/docs/models/gemini-3.8-flash), [gemini-3.5-flash-lite](https://aistudio.google.com/docs/models/gemini-3.5-flash-lite), [generateContent](https://aistudio.google.com/api-reference/generate-content).
- Firebase: [ID token verification](https://firebase.google.com/docs/auth/admin/verify-id-tokens), [Google sign-in](https://firebase.google.com/docs/auth/web/google-signin), [email-link sign-in](https://firebase.google.com/docs/auth/web/email-link-auth), [REST refresh](https://firebase.google.com/docs/reference/rest/auth#section-refresh-token).
- Cloud: [Firestore commit](https://cloud.google.com/firestore/docs/reference/rest/v1/projects.databases.documents/commit), [write preconditions](https://cloud.google.com/firestore/docs/reference/rest/v1/Precondition), [Confidential Space](https://cloud.google.com/confidential-computing/confidential-space/docs/confidential-space-overview).
