#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset SSL_CERT_FILE SSL_CERT_DIR

step() { echo "==> $1"; }

publish_here() {
    local identity="${FRIDAY_SIGN_IDENTITY:-Developer ID Application: Kristian Vastveit (CVJWS3US42)}"
    local profile="${FRIDAY_NOTARY_PROFILE:-friday-notary}"
    local app=".build/Friday.app"
    local commit short_commit notary version build min_macos dmg sha256 size published_at tries

    step "check checkout and credentials"
    commit="$(git rev-parse HEAD)"
    short_commit="$(git rev-parse --short HEAD)"
    if [ "$commit" != "$(git rev-parse origin/main)" ] || [ -n "$(git status --porcelain)" ]; then
        echo "--here publishes only a clean checkout of origin/main. Run scripts/release.sh without it to publish from the clean copy."
        git status --short
        exit 1
    fi
    if [ -n "${FRIDAY_NOTARY_KEY:-}" ]; then
        notary=(--key "$FRIDAY_NOTARY_KEY" --key-id "$FRIDAY_NOTARY_KEY_ID" --issuer "$FRIDAY_NOTARY_ISSUER")
    else
        notary=(--keychain-profile "$profile")
    fi
    if ! xcrun notarytool history "${notary[@]}" >/dev/null 2>&1; then
        echo "Notary credentials don't work. Set FRIDAY_NOTARY_KEY, FRIDAY_NOTARY_KEY_ID and FRIDAY_NOTARY_ISSUER, or create the profile '$profile' once with:"
        echo "  xcrun notarytool store-credentials $profile --key <AuthKey_ID.p8> --key-id <KEY_ID> --issuer <ISSUER_ID>"
        exit 1
    fi
    if [ -z "${CLOUDFLARE_API_TOKEN:-}" ]; then
        CLOUDFLARE_API_TOKEN="$(security find-generic-password -s cloudflare-api-token -w 2>/dev/null || true)"
        [ -z "$CLOUDFLARE_API_TOKEN" ] || export CLOUDFLARE_API_TOKEN
    fi
    if ! (cd site-v2 && wrangler deployments list >/dev/null 2>&1); then
        echo "Cloudflare credentials don't work. Set CLOUDFLARE_API_TOKEN (Workers edit), store it in the keychain item 'cloudflare-api-token', or run 'wrangler login'."
        exit 1
    fi

    step "build"
    FRIDAY_BUILD_CHANNEL=release FRIDAY_SKIP_AGENTS=1 scripts/bundle.sh --no-install
    version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
    build=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$app/Contents/Info.plist")
    min_macos=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$app/Contents/Info.plist")
    dmg=".build/Friday-$version.dmg"

    step "package and notarize"
    rm -f "$dmg"
    uvx dmgbuild==2.0.0 -s scripts/dmg.json Friday "$dmg" >/dev/null
    codesign --force --timestamp --sign "$identity" "$dmg"
    xcrun notarytool submit "$dmg" "${notary[@]}" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler staple "$app"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
    spctl --assess --type execute --verbose=2 "$app"

    step "deploy site"
    mkdir -p site-v2/download site-v2/sealed
    cp FridayChat/Sources/FridayChat/Released/{gateway,context}.txt{,.sig} site-v2/sealed/
    cp "$dmg" site-v2/download/Friday.dmg
    sha256=$(shasum -a 256 "$dmg" | awk '{print $1}')
    size=$(stat -f%z "$dmg")
    published_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    /usr/bin/python3 - "$version" "$build" "$commit" "$short_commit" "$published_at" "$sha256" "$size" "$min_macos" <<'PY' > site-v2/download/latest.json
import json, subprocess, sys
version, build, commit, short_commit, published_at, sha256, size, min_macos = sys.argv[1:]
raw_notes = subprocess.check_output(["git", "log", "-n", "8", "--format=%s"], text=True).splitlines()
notes = [line.strip() for line in raw_notes if line.strip()]
manifest = {
    "version": version,
    "build": int(build),
    "commit": commit,
    "shortCommit": short_commit,
    "publishedAt": published_at,
    "url": "https://friday.vastveit.dev/download/Friday.dmg",
    "sha256": sha256,
    "size": int(size),
    "minMacOS": min_macos,
    "notes": notes,
}
print(json.dumps(manifest, indent=2))
PY
    (cd site-v2 && wrangler deploy)

    step "verify live site"
    tries=0
    until scripts/live-check.sh "$commit" "$sha256"; do
        tries=$((tries + 1))
        if [ "$tries" -ge 30 ]; then
            echo "friday.vastveit.dev still does not serve this release after $tries checks."
            exit 1
        fi
        sleep 10
    done
}

publish_main() {
    local release_dir="${FRIDAY_RELEASE_DIR:-$(dirname "$(pwd -P)")/FRIDAY-release}"
    local commit

    step "push main"
    git fetch -q origin main
    git merge-base --is-ancestor main origin/main || git push origin main
    commit="$(git rev-parse origin/main)"

    step "sync clean checkout"
    if [ ! -e "$release_dir/.git" ]; then
        git worktree prune
        git worktree add --detach "$release_dir" "$commit"
    fi
    git -C "$release_dir" checkout -q --detach --force "$commit"
    git -C "$release_dir" clean -qfd
    "$release_dir/scripts/release.sh" --here
}

ANNOUNCE=""
case "${1:-}" in
    --here)
        publish_here
        exit 0
        ;;
    --announce) ANNOUNCE=1 ;;
    "") ;;
    *)
        echo "Usage: scripts/release.sh [--here|--announce]"
        echo "Publishes origin/main to friday.vastveit.dev from the clean copy in ../FRIDAY-release, pushing main first."
        echo "--here publishes the current checkout instead; it must be clean and at origin/main."
        echo "--announce then drafts the release email to users and sends you a preview; nothing goes out until you run its send command."
        exit 2
        ;;
esac

LOG_DIR="$HOME/Library/Logs/Friday/releases"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/$(date -u +%Y%m%dT%H%M%SZ).log"
set +e
(set -e; publish_main) 2>&1 | tee "$LOG"
STATUS="${PIPESTATUS[0]}"
set -e

RESULT="PUBLISHED"
[ "$STATUS" -eq 0 ] || RESULT="FAILED at $(grep '^==> ' "$LOG" | tail -1 | cut -c5-)"
WHAT="build $(git rev-list --count origin/main) at $(git rev-parse --short origin/main)"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $WHAT $RESULT $LOG" >> "$LOG_DIR/ledger.txt"
osascript -e "display notification \"$WHAT\" with title \"Friday release $RESULT\"" >/dev/null 2>&1 || true
if [ "$STATUS" -eq 0 ] && [ -n "$ANNOUNCE" ]; then
    echo "==> announce" | tee -a "$LOG"
    if bun server/announce.ts draft 2>&1 | tee -a "$LOG"; then
        WHAT="$WHAT, email preview sent"
    else
        WHAT="$WHAT, email draft FAILED"
    fi
fi
echo "RELEASE $RESULT: $WHAT, log $LOG" | tee -a "$LOG"
exit "$STATUS"
