# Maintainers

Release, signing and deploy notes for the people who ship FRIDAY. These steps need the maintainer's Apple, Google Cloud, Cloudflare and Resend accounts. Contributors do not need any of this: `AGENTS.md` and the subdirectory `AGENTS.md` files cover building and testing.

## Release (`scripts/release.sh`, DMG)

- Publishing is one local command, `scripts/release.sh`, run by the maintainer or an agent on the maintainer's Mac (user decision 2026-12-09). A push to `main` publishes nothing. The push-triggered `Release` workflow and its self-hosted runner service were removed: 10 of 25 runs had failed unseen in the runner's separate environment, and each successful run reinstalled `/Applications/Friday.app` over newer local builds. The runner folder `~/actions-runner` is left in place, unused.
- It ships exactly `origin/main`. It pushes `main` when it is ahead, checks that commit out into a clean worktree, `../FRIDAY-release` (`FRIDAY_RELEASE_DIR`), and runs that checkout's `scripts/release.sh --here`. Uncommitted edits in the working checkout can neither block a release nor reach it. The build number is the commit count of `main`, set by `scripts/bundle.sh`.
- `--here` first checks the checkout (clean, at `origin/main`), the notary credentials and the Cloudflare credentials. It then builds a signed `.build/Friday-<version>.dmg` with `uvx dmgbuild` from `scripts/dmg.json`. The install window uses `Assets/dmg-background.png` and `Assets/dmg-background@2x.png`, rendered from `Assets/dmg-background.svg` with `rsvg-convert`. Finder draws icon labels black, hence the mint pills.
- The DMG is notarized through the keychain profile `friday-notary`, stapled, checked with `spctl`, copied to `site-v2/download/Friday.dmg`, deployed, and checked with `scripts/live-check.sh` until the live manifest and DMG hash match this build (up to 30 checks, each printed).
- The public DMG leaves Friday Chat out: `scripts/release.sh` bundles with `FRIDAY_SKIP_AGENTS=1 --no-install`. With the chat app included the DMG is 269 MiB, over the 25 MiB Workers asset limit. Users install the chat app from the Extensions page's Friday Agents listing (user decision 2026-12-04). A release never installs anything on this Mac: only a local `scripts/bundle.sh` run changes `/Applications`.
- Result: the last line is `RELEASE PUBLISHED: build <n> at <commit>` or `RELEASE FAILED at <step>: ...`, the exit code matches, and a macOS notification says the same. The full output is in `~/Library/Logs/Friday/releases/<UTC time>.log`, with one line per run in `ledger.txt` beside it. An agent that publishes reports that last line.
- `scripts/live-check.sh` answers whether users have `main`: it compares the live `latest.json` and the hash of the live `Friday.dmg` with `origin/main` (or a commit you pass) and prints `MATCH` or `MISMATCH`.
- Credentials: notarization uses the keychain profile `friday-notary`, or `FRIDAY_NOTARY_KEY`, `FRIDAY_NOTARY_KEY_ID` and `FRIDAY_NOTARY_ISSUER` when set. Cloudflare uses `CLOUDFLARE_API_TOKEN` (Workers edit), read from the keychain item `cloudflare-api-token` when the variable is unset: agent shells are plain bash and do not load the zsh and fish config that exports it. Google sign-in uses the Desktop OAuth client "Friday Mac" (project friday-voice-tvomt); `scripts/bundle.sh` writes its ID and secret into Info.plist from the keychain items `friday-google-client-id` and `friday-google-client-secret` (account `friday`), and a release build stops when they are missing. They stay out of git, which GitHub push protection enforces.
- Known gap: on 2026-12-07 and 2026-12-08 a deploy succeeded but the live `Friday.dmg` hash stayed different for over two minutes, cause unknown. The verify step prints every check, so the next occurrence shows what the site served and for how long.

## Signing and notarization

- `scripts/bundle.sh` signs `.build/Friday.app` with Developer ID, or else Apple Development, or else the self-signed local identity `"Friday Local"` in the login keychain. It uses hardened runtime and `scripts/Friday.entitlements`, installs `/Applications/Friday.app`, and prints a one-time TCC reset hint when the signing authority changes.
- Overrides: `FRIDAY_SIGN_IDENTITY`, `FRIDAY_NOTARY_PROFILE`.
- Create the notary profile once: `xcrun notarytool store-credentials friday-notary --key ~/.orbit-signing/AuthKey_UT2KT44DG9.p8 --key-id UT2KT44DG9 --issuer <issuer id>`.
- Apple Developer Team ID `CVJWS3US42`, set in `../friday-chat/apps/mobile/app.config.ts`; contributors override it locally and do not commit the change.

## iPhone TestFlight

- App Store Connect app HeyFriday (id 6840610815, SKU heyfriday-ios). App Group `group.com.kristianvastveit.friday` is on all three bundle ids (`com.kristianvastveit.friday` plus its share and widget extensions).
- Release signing is manual. The Apple Distribution certificate is in `~/.orbit-signing/friday-dist.keychain-db` (unlock it with `friday-dist.keychain.pass`). Profiles `Friday AppStore friday|share|widget` were made with API key 9Q5DLBF9P9 (key file in `~/.private`); key UT2KT44DG9 cannot provision.
- The iPhone app is the Expo app in `../friday-chat/apps/mobile` (Friday, store name HeyFriday). The production variant uses these bundle ids; `development` and `preview` add `.dev` / `.preview`.
- Ship, from `../friday-chat/apps/mobile`:
  1. `env -u SSL_CERT_FILE -u SSL_CERT_DIR APP_VARIANT=production T3CODE_MOBILE_VERSION=3.0.0 EXPO_NO_GIT_STATUS=1 EXPO_USE_PRECOMPILED_MODULES=0 npx expo prebuild --platform ios --clean` (without `T3CODE_MOBILE_VERSION` the app is 2.4.0), set the Release configurations of the app, widget and share targets to manual signing with `Apple Distribution` and their `Friday AppStore` profile (prebuild writes automatic development signing, which fails the archive), then `xcodebuild -workspace ios/Friday.xcworkspace -scheme Friday -configuration Release -destination 'generic/platform=iOS' CURRENT_PROJECT_VERSION=<higher than the last upload> archive`
  2. `-exportArchive` with method `app-store-connect` and those profiles
  3. `xcrun altool --upload-app -t ios --apiKey 9Q5DLBF9P9 --apiIssuer 19b90ce7-6c90-4d8e-8c57-c2c7eff6c309` (key file in `API_PRIVATE_KEYS_DIR`)
  4. `bun scripts/testflight.ts <build number>` (from this repo): waits until the build has processed, adds it to the external group `Friday Beta` and submits it for beta review. It ends with `TESTFLIGHT: build <n> in Friday Beta, beta review <state>, link ...`.
- Public link: https://testflight.apple.com/join/wg38agYN (group `Friday Beta`, no tester limit). External testers only get builds that passed beta review, and Apple deletes each build 90 days after upload, so skipping step 4 leaves the link turning new testers away. Until 2026-12-09 no build had ever been submitted, and the link accepted nobody. Run `bun scripts/testflight.ts` with no argument to put the newest valid build on the link. Review contact and reviewer notes live in App Store Connect (Beta App Review Information).
- Build numbers must grow. `CURRENT_PROJECT_VERSION` on the command line only reaches the share extension: prebuild writes the number as a literal into `ios/Friday/Info.plist` and `ios/ExpoWidgetsTarget/Info.plist`, so set `CFBundleVersion` there (`plutil -replace CFBundleVersion -string <n>`) when archiving without a fresh prebuild, and check the archived app's `Info.plist` before exporting.
- The prebuilt `hermesvm.framework` ships without `MinimumOSVersion`, and App Store Connect rejects the upload (90360, 90530). After archiving, add it to the archived framework's `Info.plist` from the binary's own `minos` (`otool -l .../hermesvm | grep -A4 LC_BUILD_VERSION`, 15.1 today) with `plutil -insert MinimumOSVersion -string <minos>`; `-exportArchive` re-signs it.
- Simulator QA of anything that touches saved environments or the Mac link needs a signed build: `CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES`. With `CODE_SIGNING_ALLOWED=NO` the app has no entitlements, keychain calls fail with -34018, and the connection layer never loads. The app writes each step of linking the Mac to `Documents/mac-link.json` in its data container.

## Friday Cloud boxes deploy

- VMs `friday-gateway` and `friday-context` run in europe-west1-b on n2d SEV Confidential Space.
- `server/deploy-box.sh` runs Cloud Build from `git archive HEAD`, appends the new digest to `FridayChat/Sources/FridayChat/Released/` (`FridayChat/Sources/FridayChat/Released/gateway.txt` or `FridayChat/Sources/FridayChat/Released/context.txt`), removes stale `tee-env-*` metadata and resets the VM. Afterwards, commit the digest and ship both apps. Installed apps refuse a digest they do not list, so a plain deploy cuts Friday Cloud for them until they update: for a live box, run `deploy-box.sh <box> --build-only` (build and record the digest, VM untouched), commit it and ship both apps, then switch with `deploy-box.sh <box> --digest <sha256:...>` once users have the update.
- Secrets: `friday-gemini-api-key`, `friday-resend-api-key`, and later `friday-e2b-api-key`. The runtime service account has the custom role `fridayEmailLinks` (`firebaseauth.users.sendEmail` only). `OWNER_EMAILS` is set in `server/deploy-box.sh`. Each box gets its env list through `tee-env-*`: `GATEWAY_HOST`/`CONTEXT_HOST`, Firebase/Firestore ids, `DAILY_BUDGET_USD`, `APNS_*`, `ACME_*`.
- Context files bucket: `friday-context` stores sealed user files in Google Cloud Storage bucket `<project>-friday-vault` (e.g. `friday-voice-tvomt-friday-vault`), under `fridayVault/<sha256 uid>/files/<sha256 of id>`. Create the bucket once with uniform bucket-level access and public access prevention (`gcloud storage buckets create gs://$PROJECT-friday-vault --project="$PROJECT" --location="$REGION" --uniform-bucket-level-access --public-access-prevention`) and grant `roles/storage.objectAdmin` on that bucket to `friday-context@$PROJECT.iam.gserviceaccount.com`.
- Firebase: the site domain must stay in Firebase's authorized domains, and its `/__/auth/handler` in the Google OAuth client's redirect URIs. The `/__/auth/*` proxy uses the Firebase project id.
- DNS: the sealed hosts `gateway.` and `context.` must be DNS-only (grey cloud) on Cloudflare.
- Resend: the domain is in region eu-west-1, with DKIM, a `send` MX + SPF and an `rsend` CNAME on Cloudflare. Deploy a domain-scoped key only once the domain reads exactly `verified` (`resend domains get <id>`). `server/invite.ts` uses the logged-in `resend` CLI and `gcloud auth print-access-token`.
- GCP, Firestore, IAM and secret setup: `server/README.md`. Owner approval is required.
- Reviving the cloud VM hand-off (parked 2026-12-02): create the secret `friday-e2b-api-key` and read it inside the box like the other secrets (an operator-set env would sit outside the attestation). Then flip the phone's `ContextTools.cloudHandoff`, publish the Cloud Hand-off extension, and restore the Connections toggle.

## Site deploy

- `site-v2/` deploys as the Cloudflare Worker `friday` at friday.vastveit.dev; `scripts/release.sh` copies the DMG into `site-v2/download/` and deploys.
- After a release, verify `/download/latest.json` and `/download/Friday.dmg` live.

## Local machine notes

- Selftests that call a model need a signed-in Friday Cloud `account.json` copied into the scratch `FRIDAY_HOME`; QA accounts are created by the maintainer.
- The omo shell's `SSL_CERT_FILE` breaks curl, so probe HTTP from the eval kernel instead. Do not change certificate settings.
- Run `elevenlabs` (film voiceovers) as `env -u SSL_CERT_FILE -u SSL_CERT_DIR elevenlabs ...`.
- Doc drift to fix: `.github/ISSUE_TEMPLATE/bug_report.yml` and `CONTRIBUTING.md` still mention the removed gcloud Developer Mode; the `README.md` privacy table mentions `memory.sqlite`; `Vendor/WebRTCAEC3/README.md` says the high-pass filter is off, while the wrapper turns it on.
