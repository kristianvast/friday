# Security policy

Friday hears your microphone, sees your screen, controls your Mac and keeps a local memory of what you do. A bug that leaks any of that is a security bug.

## What Friday Cloud can and cannot see

Friday Cloud runs only inside sealed servers: Google Cloud Confidential Space VMs, where the processor encrypts the server's memory and the operator, including the developer of Friday, cannot log in or read it. Your Mac and iPhone check each server before they send it anything, and refuse one that is not running a released build of the open-source code in this repository.

**How it works, and where to check it in the code**

1. **Two sealed servers.** The gateway (voice, chat, generation, link previews, notifications) is [`server/index.ts`](server/index.ts); the context service (synced memory, chats, agents) is [`server/context.ts`](server/context.ts); the sealed parts they share are in [`server/tee.ts`](server/tee.ts). Each image is built from [`server/Dockerfile`](server/Dockerfile) or [`server/Dockerfile.context`](server/Dockerfile.context) with debugging off. Each server gets its TLS certificate at boot and keeps the private key in memory, so the connection ends inside the sealed server. The `tee.launch_policy` labels in the Dockerfiles list the only settings the operator may change, and none of them changes where your data goes. The code never logs what you say or send.
2. **Your apps check before they send.** [`FridayChat/Sources/FridayChat/Sealed.swift`](FridayChat/Sources/FridayChat/Sealed.swift), used by the Mac and the iPhone app, asks the server for a token signed by Google's attestation service. It accepts the server only if the token shows Confidential Space with debugging disabled since boot and an image digest listed in [`FridayChat/Sources/FridayChat/Released/`](FridayChat/Sources/FridayChat/Released/), and only if the token is bound to a fresh random value and to the server's TLS key. Every connection to the Friday Cloud addresses is then pinned to that key, and a new certificate is checked again. A server running any other code is refused. A new build is trusted only through that list: either the copy inside your app, or the same list published at `https://friday.vastveit.dev/sealed/` and signed with Friday's release key (the Ed25519 key in [`rust/installer/release-key.pub.pem`](rust/installer/release-key.pub.pem) that also signs Windows and Linux updates), so a server update does not need an app update. This means whoever holds that key can approve a new build without shipping an app. [`server/deploy-box.sh`](server/deploy-box.sh) signs only the committed list, so every trusted build still shows up in this repository's history, and an app update from the same developer could change the list anyway.
3. **You hold the memory key.** Your Mac makes the memory key (`vault.key`) and encrypts your context with it before anything leaves the Mac. It hands the key to the context server only after the check above, encrypted to a key the server generated in memory at boot. The server keeps it in memory only and never stores it. After a restart the key is gone until your Mac hands it over again (`PUT /v1/context/key` in `server/context.ts`).

**Check it yourself:** `curl "https://gateway.friday.vastveit.dev/v1/attest?nonce=$(openssl rand 32 | base64 | tr '+/' '-_' | tr -d '=')"` returns the Google-signed token; decode it and compare `submods.container.image_digest` with the released list. `server/deploy-box.sh` shows how each image is built and started.

**What this does not cover**

- **Google runs the models.** Your requests go from the sealed gateway to Google's Gemini API on a paid plan, where Google does not use them for training. Google's API settings for the project, such as request logging, are not visible in code; we keep logging off.
- **Notifications** to your iPhone carry a short summary through Apple's push service.
- **Link previews** are fetched from the gateway, so the linked site sees the request.
- **The phone's link to Friday Agents Chat** is encrypted end to end with a key your Mac makes, so the gateway that carries it cannot read it. With cloud context on, the Mac syncs that key like the rest of your context and the sealed context server hands it to your signed-in iPhone (`GET /v1/context/relay`), so the phone connects without a QR code. The key is then only as private as the sealed context server. With cloud context off, pair by QR and the key never leaves your devices.
- **Account details** are visible to the operator: your email, plan, daily usage and invites.
- **Payments** go through Stripe. The gateway sends Stripe your account id, email and chosen plan, Stripe's Checkout collects your card and billing address, and Stripe tells the gateway which plan you pay for (`server/billing.ts`). Stripe and the operator see your billing details, never your conversations.
- **The hardware and Google's attestation service** have to be trusted, as with any confidential computing.
- Nothing leaves your Mac at all with **Local Models**, or with your own model key and no cloud context.

## Reporting

Please **don't open a public issue**. Report privately through GitHub's [security advisories](https://github.com/kristianvast/friday/security/advisories/new), or email kristian@agrointel.no.

Include what an attacker can reach, the steps to reproduce it, and the Friday version (menu bar → About). You'll get a reply within a week. Fixes ship in the next release, and you're credited in it unless you'd rather not be.

## In scope

- Audio, screen content, captured activity or memory leaving the Mac without the user turning that on.
- Another app, web page or MCP client reading Friday's memory or driving her tools without permission.
- Prompt injection from on-screen or captured content that makes Friday act without the user.
- Secret masking in `Capture.swift` that misses a password field or a token.
- Bypassing the Friday Cloud gateway (`server/`): sign-in, invite allowlist, quota, or reaching the server-held key.

## Supported versions

Only the latest release gets fixes.
