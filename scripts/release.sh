#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${FRIDAY_SIGN_IDENTITY:-Developer ID Application: Kristian Vastveit (CVJWS3US42)}"
PROFILE="${FRIDAY_NOTARY_PROFILE:-friday-notary}"
APP=".build/Friday.app"

if [ "$(git branch --show-current)" != main ]; then
    echo "Release only from main."
    exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
    echo "Commit or remove these first, so the release is exactly main:"
    git status --short
    exit 1
fi

if [ -n "${FRIDAY_NOTARY_KEY:-}" ]; then
    NOTARY=(--key "$FRIDAY_NOTARY_KEY" --key-id "$FRIDAY_NOTARY_KEY_ID" --issuer "$FRIDAY_NOTARY_ISSUER")
else
    NOTARY=(--keychain-profile "$PROFILE")
fi
if ! xcrun notarytool history "${NOTARY[@]}" >/dev/null 2>&1; then
    echo "Notary credentials don't work. Set FRIDAY_NOTARY_KEY, FRIDAY_NOTARY_KEY_ID and FRIDAY_NOTARY_ISSUER, or create the profile '$PROFILE' once with:"
    echo "  xcrun notarytool store-credentials $PROFILE --key <AuthKey_ID.p8> --key-id <KEY_ID> --issuer <ISSUER_ID>"
    exit 1
fi

[ -n "${GITHUB_ACTIONS:-}" ] || git push origin main
FRIDAY_BUILD_CHANNEL=release FRIDAY_SKIP_AGENTS=1 scripts/bundle.sh --no-install
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")
MIN_MACOS=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$APP/Contents/Info.plist")
COMMIT=$(git rev-parse HEAD)
SHORT_COMMIT=$(git rev-parse --short HEAD)
DMG=".build/Friday-$VERSION.dmg"

rm -f "$DMG"
uvx dmgbuild==2.0.0 -s scripts/dmg.json Friday "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait
xcrun stapler staple "$DMG"
xcrun stapler staple "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
spctl --assess --type execute --verbose=2 "$APP"

mkdir -p site-v2/download
cp "$DMG" site-v2/download/Friday.dmg
SHA256=$(shasum -a 256 "$DMG" | awk '{print $1}')
SIZE=$(stat -f%z "$DMG")
PUBLISHED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
/usr/bin/python3 - "$VERSION" "$BUILD" "$COMMIT" "$SHORT_COMMIT" "$PUBLISHED_AT" "$SHA256" "$SIZE" "$MIN_MACOS" <<'PY' > site-v2/download/latest.json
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
(cd site-v2 && env -u SSL_CERT_FILE -u SSL_CERT_DIR wrangler deploy)
for _ in $(seq 12); do
    LIVE_SHA256=$(env -u SSL_CERT_FILE -u SSL_CERT_DIR curl -fsSL -H 'Cache-Control: no-cache' https://friday.vastveit.dev/download/Friday.dmg | shasum -a 256 | awk '{print $1}')
    [ "$LIVE_SHA256" = "$SHA256" ] && break
    sleep 10
done
if [ "$LIVE_SHA256" != "$SHA256" ]; then
    echo "friday.vastveit.dev serves $LIVE_SHA256, not this release ($SHA256)"
    exit 1
fi
LIVE_MANIFEST=$(env -u SSL_CERT_FILE -u SSL_CERT_DIR curl -fsSL -H 'Cache-Control: no-cache' https://friday.vastveit.dev/download/latest.json)
/usr/bin/python3 - "$LIVE_MANIFEST" "$SHA256" "$COMMIT" "$BUILD" <<'PY'
import json, sys
data = json.loads(sys.argv[1])
sha256, commit, build = sys.argv[2], sys.argv[3], int(sys.argv[4])
if data.get("sha256") != sha256 or data.get("commit") != commit or data.get("build") != build:
    sys.exit(f"latest.json mismatch on friday.vastveit.dev: {data}")
PY
FRIDAY_BUILD_CHANNEL=release scripts/bundle.sh
echo "RELEASED $DMG, build $BUILD at $SHORT_COMMIT, live on friday.vastveit.dev"
