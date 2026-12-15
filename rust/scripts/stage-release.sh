#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PUBKEY_PEM="$REPO_ROOT/rust/installer/release-key.pub.pem"
INSTALL_SH="$REPO_ROOT/rust/installer/linux/install.sh"
BUILD_TARBALL="$REPO_ROOT/rust/installer/linux/build-tarball.sh"
BASE_URL="https://friday.vastveit.dev"
VERSION=""
BUILD_NUM=""
COMMIT=""
SHORT_COMMIT=""
OUT_DIR=""
KEY_FILE=""
WIN_ARCH="x86_64"
LINUX_ARCH="x86_64"
WIN_EXE=""
LINUX_TARBALL=""
LINUX_BIN=""

usage() {
  cat <<'EOF' >&2
Usage: stage-release.sh --out DIR [OPTIONS]
  --out DIR                 Destination staging root (writes releases/<os>/ and install)
  --windows-exe PATH        Signed FridaySetup.exe to stage under releases/windows/
  --windows-arch ARCH       Windows arch (default: x86_64)
  --linux-tarball PATH      Prebuilt friday-<ver>-linux-<arch>.tar.gz to stage
  --linux-binary PATH       Linux friday binary to pack via build-tarball.sh
  --linux-arch ARCH         Linux arch (default: x86_64)
  --version VER             Release version (default: from rust/Cargo.toml)
  --build NUM               Build number (default: git rev-list --count of --commit, which the app embeds)
  --commit SHA              Commit the binaries were built from (default: git rev-parse HEAD)
  --base-url URL            Origin base URL for manifest URLs (default: https://friday.vastveit.dev)
  --key PATH                Ed25519 private key PEM (default: env FRIDAY_RELEASE_SIGNING_KEY or Keychain)
EOF
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --out) OUT_DIR="${2:-}"; shift 2 ;;
    --windows-exe) WIN_EXE="${2:-}"; shift 2 ;;
    --windows-arch) WIN_ARCH="${2:-}"; shift 2 ;;
    --linux-tarball) LINUX_TARBALL="${2:-}"; shift 2 ;;
    --linux-binary) LINUX_BIN="${2:-}"; shift 2 ;;
    --linux-arch) LINUX_ARCH="${2:-}"; shift 2 ;;
    --version) VERSION="${2:-}"; shift 2 ;;
    --build) BUILD_NUM="${2:-}"; shift 2 ;;
    --commit) COMMIT="${2:-}"; shift 2 ;;
    --base-url) BASE_URL="${2:-}"; shift 2 ;;
    --key) KEY_FILE="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "error: unknown option: $1" >&2; usage ;;
  esac
done

[ -n "$OUT_DIR" ] || usage
if [ -n "$LINUX_TARBALL" ] && [ -n "$LINUX_BIN" ]; then
  echo "error: pass either --linux-tarball or --linux-binary, not both" >&2
  exit 2
fi
if [ -z "$WIN_EXE" ] && [ -z "$LINUX_TARBALL" ] && [ -z "$LINUX_BIN" ]; then
  echo "error: provide at least one artifact (--windows-exe, --linux-tarball, or --linux-binary)" >&2
  exit 2
fi

pick_openssl() {
  for cand in /opt/homebrew/opt/openssl@3/bin/openssl /opt/homebrew/bin/openssl /usr/local/opt/openssl@3/bin/openssl "$(command -v openssl || true)"; do
    if [ -n "$cand" ] && [ -x "$cand" ] && "$cand" version 2>/dev/null | grep -qi '^OpenSSL'; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  echo "error: OpenSSL with Ed25519 support is required (macOS LibreSSL does not support Ed25519)" >&2
  exit 1
}

OPENSSL_BIN="$(pick_openssl)"
OPENSSL_DIR="$(dirname "$OPENSSL_BIN")"
export PATH="${OPENSSL_DIR}:$PATH"

TMP_KEY=""
cleanup() {
  if [ -n "$TMP_KEY" ]; then
    rm -f "$TMP_KEY"
  fi
}
trap cleanup EXIT INT TERM

load_signing_key() {
  if [ -n "$KEY_FILE" ]; then
    [ -r "$KEY_FILE" ] || { echo "error: key file not readable: $KEY_FILE" >&2; exit 1; }
    return 0
  fi
  TMP_KEY="$(mktemp)"
  chmod 0600 "$TMP_KEY"
  if [ -n "${FRIDAY_RELEASE_SIGNING_KEY:-}" ]; then
    printf '%s\n' "$FRIDAY_RELEASE_SIGNING_KEY" > "$TMP_KEY"
  elif command -v security >/dev/null 2>&1; then
    local raw
    raw="$(security find-generic-password -s friday-release-ed25519 -w)"
    case "$raw" in
      -----BEGIN*) printf '%s\n' "$raw" > "$TMP_KEY" ;;
      *) printf '%s' "$raw" | xxd -r -p > "$TMP_KEY" ;;
    esac
  else
    echo "error: supply --key, FRIDAY_RELEASE_SIGNING_KEY, or macOS Keychain friday-release-ed25519" >&2
    exit 1
  fi
  KEY_FILE="$TMP_KEY"
}

load_signing_key
if [ "$("$OPENSSL_BIN" pkey -in "$KEY_FILE" -pubout)" != "$(cat "$PUBKEY_PEM")" ]; then
  echo "error: signing key public half does not match $PUBKEY_PEM" >&2
  exit 1
fi

if [ -z "$VERSION" ]; then
  VERSION="$(awk -F'"' '/^version = / { print $2; exit }' "$REPO_ROOT/rust/Cargo.toml")"
fi
if [ -z "$COMMIT" ]; then
  COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD)"
fi
if [ -z "$BUILD_NUM" ]; then
  BUILD_NUM="$(git -C "$REPO_ROOT" rev-list --count "$COMMIT")"
fi
SHORT_COMMIT="${COMMIT:0:7}"
PUBLISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
BASE_URL="${BASE_URL%/}"

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

size_of() {
  if stat -f%z "$1" >/dev/null 2>&1; then
    stat -f%z "$1"
  else
    stat -c%s "$1"
  fi
}

sign_and_verify() {
  local target="$1"
  "$OPENSSL_BIN" pkeyutl -sign -inkey "$KEY_FILE" -rawin -in "$target" -out "${target}.sig"
  "$OPENSSL_BIN" pkeyutl -verify -pubin -inkey "$PUBKEY_PEM" -rawin -in "$target" -sigfile "${target}.sig" >/dev/null
}

write_manifest() {
  local os="$1" arch="$2" filename="$3" artifact_path="$4" dir="$5"
  local sha size url manifest
  sha="$(sha256_of "$artifact_path")"
  size="$(size_of "$artifact_path")"
  url="${BASE_URL}/releases/${os}/${filename}"
  manifest="${dir}/latest.json"
  python3 - "$REPO_ROOT" "$VERSION" "$BUILD_NUM" "$COMMIT" "$SHORT_COMMIT" "$PUBLISHED_AT" "$os" "$arch" "$filename" "$url" "$sha" "$size" <<'PY' > "$manifest"
import json, subprocess, sys
repo, version, build, commit, short_commit, published_at, os_name, arch, filename, url, sha256, size = sys.argv[1:]
try:
    raw = subprocess.check_output(["git", "-C", repo, "log", "-n", "8", "--format=%s"], text=True).splitlines()
    notes = [line.strip() for line in raw if line.strip()]
except Exception:
    notes = []
data = {
    "version": version,
    "build": int(build),
    "commit": commit,
    "shortCommit": short_commit,
    "publishedAt": published_at,
    "notes": notes,
    "os": os_name,
    "artifacts": {
        arch: {
            "filename": filename,
            "url": url,
            "sha256": sha256,
            "size": int(size),
        }
    },
}
print(json.dumps(data, indent=2))
PY
  sign_and_verify "$manifest"
  printf '%s\n' "$VERSION" > "${dir}/latest.txt"
}

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

cp "$INSTALL_SH" "$OUT_DIR/install"
chmod 0644 "$OUT_DIR/install"

if [ -n "$WIN_EXE" ]; then
  [ -f "$WIN_EXE" ] || { echo "error: windows installer not found: $WIN_EXE" >&2; exit 1; }
  python3 - "$WIN_EXE" "$VERSION" <<'PY'
import re, sys

data, version = open(sys.argv[1], "rb").read(), sys.argv[2]


def values(key, chars):
    pattern = key.encode("utf-16-le") + rb"(?:\x00\x00){1,2}((?:" + chars + rb"\x00)+)"
    return [value.decode("utf-16-le") for value in re.findall(pattern, data)]


expected = {
    "FileVersion": (version, rb"[0-9.]"),
    "ProductVersion": (version, rb"[0-9.]"),
    "CompanyName": ("AGROINTEL AS", rb"[A-Za-z0-9 .,&-]"),
}
problems = [
    f"{key} is {found}, expected {want!r} twice (FridaySetup.exe and the friday.exe inside it)"
    for key, (want, chars) in expected.items()
    if (found := values(key, chars)).count(want) < 2
]
if problems:
    sys.exit("error: windows installer file details are stale: " + "; ".join(problems))
PY
  win_dir="$OUT_DIR/releases/windows"
  mkdir -p "$win_dir"
  win_name="FridaySetup-${VERSION}-windows-${WIN_ARCH}.exe"
  cp "$WIN_EXE" "${win_dir}/${win_name}"
  cp "$WIN_EXE" "${win_dir}/FridaySetup.exe"
  for f in "$win_name" "FridaySetup.exe"; do
    printf '%s  %s\n' "$(sha256_of "${win_dir}/${f}")" "$f" > "${win_dir}/${f}.sha256"
    sign_and_verify "${win_dir}/${f}"
  done
  write_manifest "windows" "$WIN_ARCH" "$win_name" "${win_dir}/${win_name}" "$win_dir"
fi

if [ -n "$LINUX_BIN" ]; then
  linux_dir="$OUT_DIR/releases/linux"
  mkdir -p "$linux_dir"
  "$BUILD_TARBALL" --binary "$LINUX_BIN" --version "$VERSION" --out "$linux_dir" --key "$KEY_FILE" --arch "$LINUX_ARCH" >/dev/null
  linux_name="friday-${VERSION}-linux-${LINUX_ARCH}.tar.gz"
  "$OPENSSL_BIN" pkeyutl -verify -pubin -inkey "$PUBKEY_PEM" -rawin -in "${linux_dir}/${linux_name}" -sigfile "${linux_dir}/${linux_name}.sig" >/dev/null
  write_manifest "linux" "$LINUX_ARCH" "$linux_name" "${linux_dir}/${linux_name}" "$linux_dir"
elif [ -n "$LINUX_TARBALL" ]; then
  [ -f "$LINUX_TARBALL" ] || { echo "error: linux tarball not found: $LINUX_TARBALL" >&2; exit 1; }
  linux_dir="$OUT_DIR/releases/linux"
  mkdir -p "$linux_dir"
  linux_name="friday-${VERSION}-linux-${LINUX_ARCH}.tar.gz"
  cp "$LINUX_TARBALL" "${linux_dir}/${linux_name}"
  printf '%s  %s\n' "$(sha256_of "${linux_dir}/${linux_name}")" "$linux_name" > "${linux_dir}/${linux_name}.sha256"
  sign_and_verify "${linux_dir}/${linux_name}"
  write_manifest "linux" "$LINUX_ARCH" "$linux_name" "${linux_dir}/${linux_name}" "$linux_dir"
fi

echo "Staged Friday ${VERSION} (build ${BUILD_NUM}, ${SHORT_COMMIT}) in ${OUT_DIR}"
