#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset SSL_CERT_FILE SSL_CERT_DIR

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    echo "Usage: scripts/live-check.sh [commit] [dmg-sha256]"
    echo "Compares friday.vastveit.dev/download with a commit (default: origin/main, fetched first)."
    exit 0
fi

SITE="https://friday.vastveit.dev/download"
if [ -n "${1:-}" ]; then
    COMMIT="$(git rev-parse "$1")"
else
    git fetch -q origin main
    COMMIT="$(git rev-parse origin/main)"
fi
BUILD="$(git rev-list --count "$COMMIT")"

MANIFEST="$(curl -fsSL "$SITE/latest.json")"
read -r LIVE_BUILD LIVE_COMMIT LIVE_SHA256 < <(/usr/bin/python3 -c '
import json, sys
data = json.load(sys.stdin)
print(data["build"], data["commit"], data["sha256"])' <<<"$MANIFEST")
DMG_SHA256="$(curl -fsSL "$SITE/Friday.dmg" | shasum -a 256 | awk '{print $1}')"

echo "LIVE build $LIVE_BUILD at ${LIVE_COMMIT:0:7}, Friday.dmg ${DMG_SHA256:0:12}"
PROBLEMS=()
if [ "$LIVE_BUILD $LIVE_COMMIT" != "$BUILD $COMMIT" ]; then
    PROBLEMS+=("latest.json is build $LIVE_BUILD at ${LIVE_COMMIT:0:7}, expected build $BUILD at ${COMMIT:0:7}")
fi
if [ "$DMG_SHA256" != "$LIVE_SHA256" ]; then
    PROBLEMS+=("Friday.dmg is ${DMG_SHA256:0:12}, latest.json promises ${LIVE_SHA256:0:12}")
fi
if [ -n "${2:-}" ] && [ "$DMG_SHA256" != "$2" ]; then
    PROBLEMS+=("Friday.dmg is ${DMG_SHA256:0:12}, expected ${2:0:12}")
fi
if [ "${#PROBLEMS[@]}" -gt 0 ]; then
    printf 'MISMATCH: %s\n' "${PROBLEMS[@]}"
    exit 1
fi
echo "MATCH: users get build $BUILD at ${COMMIT:0:7}"
