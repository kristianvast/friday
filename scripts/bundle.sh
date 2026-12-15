#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="release"
RELAUNCH=0
ALLOW_OLDER=0
SKIP_INSTALL="${FRIDAY_SKIP_INSTALL:-0}"
for arg in "$@"; do
    case "$arg" in
        --debug) CONFIG="debug" ;;
        --release) CONFIG="release" ;;
        --relaunch) RELAUNCH=1 ;;
        --no-install) SKIP_INSTALL=1 ;;
        --allow-older) ALLOW_OLDER=1 ;;
        -h|--help)
            echo "Usage: scripts/bundle.sh [--debug|--release] [--relaunch] [--no-install] [--allow-older]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

cert_authority() {
    codesign -dvv "$1" 2>&1 | awk -F= '/^Authority=/{print $2; exit}'
}

cdhash() {
    codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}'
}

chat_source_key() {
    git -C "$1" rev-parse HEAD >/dev/null 2>&1 || return 0
    {
        echo "$IDENTITY"
        git -C "$1" rev-parse HEAD
        git -C "$1" status --porcelain
        (cd "$1" && git ls-files -z -m -o --exclude-standard | xargs -0 shasum 2>/dev/null) || true
    } | shasum | awk '{print $1}'
}

identity() {
    if [ -n "${FRIDAY_SIGN_IDENTITY:-}" ]; then echo "$FRIDAY_SIGN_IDENTITY"; return; fi
    local valid kind dir
    valid=$(security find-identity -v -p codesigning)
    for kind in "Developer ID Application" "Apple Development"; do
        if grep -q "\"$kind: " <<<"$valid"; then
            grep -o "\"$kind: [^\"]*\"" <<<"$valid" | head -1 | tr -d '"'
            return
        fi
    done
    if ! security find-identity -p codesigning | grep -q '"Friday Local"'; then
        dir=$(mktemp -d)
        /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Friday Local" \
            -keyout "$dir/key.pem" -out "$dir/cert.pem" -addext "keyUsage=critical,digitalSignature" \
            -addext "extendedKeyUsage=critical,codeSigning" -addext "basicConstraints=critical,CA:false" 2>/dev/null
        /usr/bin/openssl pkcs12 -export -inkey "$dir/key.pem" -in "$dir/cert.pem" -name "Friday Local" \
            -passout pass:friday -out "$dir/id.p12"
        security import "$dir/id.p12" -P friday -T /usr/bin/codesign >/dev/null
        rm -rf "$dir"
        echo "Created the signing certificate \"Friday Local\" in your login keychain" >&2
    fi
    echo "Friday Local"
}

IDENTITY="$(identity)"
TIMESTAMP="--timestamp=none"
[[ "$IDENTITY" == "Developer ID Application:"* ]] && TIMESTAMP="--timestamp"
echo "Building ($CONFIG) and signing with $IDENTITY"
APP=".build/Friday.app"
INSTALL="/Applications/Friday.app"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
CHANNEL="${FRIDAY_BUILD_CHANNEL:-local}"
COMMIT="$(git rev-parse HEAD 2>/dev/null || true)"
BRANCH="$(git branch --show-current 2>/dev/null || true)"
DIRTY_TAG="<false/>"
if [ -n "$(git status --porcelain 2>/dev/null || true)" ]; then DIRTY_TAG="<true/>"; fi
xml_escape() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
SOURCE_REPO_LINE=""
if [ "$CHANNEL" != "release" ] && [ -d .git ]; then
    SOURCE_REPO_LINE="    <key>FridaySourceRepo</key><string>$(xml_escape "$(pwd)")</string>"
fi
PREV_AUTHORITY=""
[ -d "$INSTALL" ] && PREV_AUTHORITY="$(cert_authority "$INSTALL" || true)"

if [ "$SKIP_INSTALL" != "1" ] && [ "$ALLOW_OLDER" != "1" ] && [ -d "$INSTALL" ]; then
    INSTALLED_COMMIT="$(/usr/libexec/PlistBuddy -c "Print FridayBuildCommit" "$INSTALL/Contents/Info.plist" 2>/dev/null || true)"
    if [ -n "$INSTALLED_COMMIT" ] && ! git merge-base --is-ancestor "$INSTALLED_COMMIT" HEAD 2>/dev/null; then
        echo "Not installing: $INSTALL was built from ${INSTALLED_COMMIT:0:7}, which this checkout (${BRANCH:-detached} at ${COMMIT:0:7}) does not contain. Installing would go back to older code."
        echo "Merge that commit first, pass --allow-older to install anyway, or --no-install to only build."
        exit 1
    fi
fi

AGENTS_INSTALL="/Applications/Friday Chat.app"
AGENTS_LEGACY_INSTALL="/Applications/Friday Agents Chat.app"
AGENTS_STAGED="$HOME/Library/Application Support/Friday/Pending/Friday Chat.app"

swift build -c "$CONFIG" --product Friday
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Friday"

AGENTS_APP="${FRIDAY_AGENTS_APP:-}"
AGENTS_STAGE=""
CHAT_STAMP=".build/friday-chat.stamp"
CHAT_KEY=""
trap 'if [ -n "$AGENTS_STAGE" ]; then rm -rf "$AGENTS_STAGE"; fi' EXIT

if [ -z "$AGENTS_APP" ] && [ "${FRIDAY_SKIP_AGENTS:-0}" != "1" ]; then
    AGENTS_SOURCE="${FRIDAY_AGENTS_SOURCE:-../friday-chat}"
    if [ ! -f "$AGENTS_SOURCE/scripts/build-desktop-artifact.ts" ]; then
        echo "Friday Chat source not found at $AGENTS_SOURCE. Clone kristianvast/friday-chat there, set FRIDAY_AGENTS_SOURCE, or set FRIDAY_SKIP_AGENTS=1 to build Friday without it."
        exit 1
    fi
    CHAT_KEY="$(chat_source_key "$AGENTS_SOURCE")"
    CHAT_CURRENT="$AGENTS_INSTALL"
    [ -d "$AGENTS_STAGED" ] && CHAT_CURRENT="$AGENTS_STAGED"
    if [ "$SKIP_INSTALL" != "1" ] && [ -n "$CHAT_KEY" ] && [ "$(cat "$CHAT_STAMP" 2>/dev/null)" = "$CHAT_KEY $(cdhash "$CHAT_CURRENT")" ]; then
        echo "Friday Chat source in $AGENTS_SOURCE is unchanged since the last build; keeping $CHAT_CURRENT"
    else
        AGENTS_STAGE="$(mktemp -d)"
        echo "Building Friday Chat from $AGENTS_SOURCE at $(git -C "$AGENTS_SOURCE" rev-parse --short HEAD 2>/dev/null || echo unknown)"
        (
            cd "$AGENTS_SOURCE"
            if ! command -v pnpm >/dev/null; then
                mkdir -p "$AGENTS_STAGE/bin"
                printf '#!/bin/sh\nexec corepack pnpm "$@"\n' > "$AGENTS_STAGE/bin/pnpm"
                chmod +x "$AGENTS_STAGE/bin/pnpm"
                PATH="$AGENTS_STAGE/bin:$PATH"
            fi
            CSC_NAME="${IDENTITY#*: }" PATH="$PWD/node_modules/.bin:$PATH" \
                node scripts/build-desktop-artifact.ts --platform mac --target dir --arch arm64 --signed --output-dir "$AGENTS_STAGE"
        )
        AGENTS_APP="$(find "$AGENTS_STAGE" -maxdepth 3 -name 'Friday Chat.app' -type d | head -1 || true)"
        if [ -z "$AGENTS_APP" ]; then
            echo "The Friday Chat build in $AGENTS_SOURCE produced no 'Friday Chat.app'."
            exit 1
        fi
    fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Friday"
for bundle in "$(dirname "$BIN")"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
cp site-v2/fonts/Doto-latin.woff2 site-v2/fonts/Doto-OFL.txt connectors/omo/friday-connector.ts "$APP/Contents/Resources/"
[ -f CLA.md ] && cp CLA.md "$APP/Contents/Resources/CLA.md"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
GOOGLE_CLIENT_ID="$(security find-generic-password -s friday-google-client-id -w 2>/dev/null || true)"
GOOGLE_CLIENT_SECRET="$(security find-generic-password -s friday-google-client-secret -w 2>/dev/null || true)"
if [ -z "$GOOGLE_CLIENT_ID" ] || [ -z "$GOOGLE_CLIENT_SECRET" ]; then
    if [ "$CHANNEL" = release ]; then
        echo "Keychain items friday-google-client-id and friday-google-client-secret are missing; a release needs them for Google sign-in." >&2
        exit 1
    fi
    echo "No Google client in the Keychain (friday-google-client-id/-secret): this build cannot sign in with Google." >&2
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Friday</string>
    <key>CFBundleDisplayName</key><string>Friday</string>
    <key>CFBundleIdentifier</key><string>com.kristianvastveit.friday</string>
    <key>CFBundleExecutable</key><string>Friday</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.2.0</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>com.kristianvastveit.friday.auth</string>
        <key>CFBundleURLSchemes</key><array><string>friday</string></array>
    </dict></array>
    <key>FridayGatewayURL</key><string>https://gateway.friday.vastveit.dev</string>
    <key>FridayContextURL</key><string>https://context.friday.vastveit.dev</string>
    <key>FridayTestFlightURL</key><string>https://testflight.apple.com/join/wg38agYN</string>
    <key>FridayUpdateURL</key><string>https://friday.vastveit.dev/download/latest.json</string>
    <key>FridayRepoURL</key><string>https://github.com/kristianvast/friday</string>
    <key>FridayTeamID</key><string>CVJWS3US42</string>
    <key>FridayBuildChannel</key><string>$(xml_escape "$CHANNEL")</string>
    <key>FridayBuildCommit</key><string>$(xml_escape "$COMMIT")</string>
    <key>FridayBuildBranch</key><string>$(xml_escape "$BRANCH")</string>
    <key>FridayBuildDirty</key>$DIRTY_TAG
$SOURCE_REPO_LINE
    <key>FirebaseAPIKey</key><string>AIzaSyBOFFWj9kmKo8rGsPKNRG9eu3t_eOhTa54</string>
    <key>FridayGoogleClientID</key><string>$(xml_escape "$GOOGLE_CLIENT_ID")</string>
    <key>FridayGoogleClientSecret</key><string>$(xml_escape "$GOOGLE_CLIENT_SECRET")</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Friday listens for her name on this Mac and hears you while a conversation is open.</string>
    <key>NSAudioCaptureUsageDescription</key><string>Friday takes meeting notes from your calls when you ask her to, transcribed on this Mac.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>Friday recognizes her name on this Mac, without sending audio anywhere.</string>
    <key>NSAppleEventsUsageDescription</key><string>Friday controls apps on your behalf when you ask it to.</string>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Friday shows your upcoming events and meeting links in the notch.</string>
    <key>NSCalendarsUsageDescription</key><string>Friday shows your upcoming events and meeting links in the notch.</string>
    <key>NSBluetoothAlwaysUsageDescription</key><string>Friday reads your Sony headphones' wear sensor to pause playback when you take them off.</string>
</dict>
</plist>
PLIST

codesign --force --options runtime "$TIMESTAMP" --entitlements scripts/Friday.entitlements \
    --sign "$IDENTITY" --identifier com.kristianvastveit.friday "$APP"
codesign --verify --deep --strict "$APP"
NEW_AUTHORITY="$(cert_authority "$APP" || true)"

if [ "$SKIP_INSTALL" = "1" ]; then
    echo "BUNDLED $APP"
    exit 0
fi

if [ "$RELAUNCH" = "1" ]; then
    pkill -f "^$INSTALL/Contents/MacOS/Friday" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -f "^$INSTALL/Contents/MacOS/Friday" >/dev/null 2>&1 || break
        sleep 0.2
    done
fi

rm -rf "$INSTALL"
ditto "$APP" "$INSTALL"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL"
echo "INSTALLED $INSTALL"
if [ -d "$AGENTS_APP" ]; then
    codesign --verify --deep --strict "$AGENTS_APP"
    if pgrep -f "^($AGENTS_INSTALL|$AGENTS_LEGACY_INSTALL)/Contents/" >/dev/null; then
        PENDING_DIR="$(dirname "$AGENTS_STAGED")"
        mkdir -p "$PENDING_DIR"
        touch "$PENDING_DIR/.metadata_never_index"
        STAGED_TMP="$PENDING_DIR/.Friday Chat.app.tmp.$$"
        rm -rf "$STAGED_TMP"
        ditto "$AGENTS_APP" "$STAGED_TMP"
        codesign --verify --deep --strict "$STAGED_TMP"
        rm -rf "$AGENTS_STAGED"
        mv "$STAGED_TMP" "$AGENTS_STAGED"
        echo "STAGED $AGENTS_STAGED (Friday Chat is running; will install on next quit or Restart Friday)"
    else
        rm -rf "$AGENTS_STAGED"
        INSTALL_TMP="$AGENTS_INSTALL.tmp.$$"
        rm -rf "$INSTALL_TMP"
        ditto "$AGENTS_APP" "$INSTALL_TMP"
        codesign --verify --deep --strict "$INSTALL_TMP"
        rm -rf "$AGENTS_INSTALL" "$AGENTS_LEGACY_INSTALL"
        mv "$INSTALL_TMP" "$AGENTS_INSTALL"
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$AGENTS_INSTALL"
        echo "INSTALLED $AGENTS_INSTALL"
    fi
    [ -z "$CHAT_KEY" ] || echo "$CHAT_KEY $(cdhash "$AGENTS_APP")" > "$CHAT_STAMP"
fi

if [ -n "$PREV_AUTHORITY" ] && [ -n "$NEW_AUTHORITY" ] && [ "$PREV_AUTHORITY" != "$NEW_AUTHORITY" ]; then
    echo ""
    echo "Signing certificate changed:"
    echo "  before: $PREV_AUTHORITY"
    echo "  now:    $NEW_AUTHORITY"
    echo "macOS ties Accessibility and Screen Recording to the signing certificate."
    echo "If permissions stop working, remove Friday in System Settings -> Privacy & Security"
    echo "or run once:"
    echo "  tccutil reset Accessibility com.kristianvastveit.friday && tccutil reset ScreenCapture com.kristianvastveit.friday"
fi

if [ "$RELAUNCH" = "1" ]; then
    TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" open "$INSTALL"
fi
