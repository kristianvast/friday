#!/bin/sh
set -eu

usage() {
    cat <<'EOF' >&2
Usage: build-agents-tarball.sh --dir UNPACKED_DIR --version VER --out DIR --key PRIVKEY.pem [--arch ARCH]
EOF
    exit 2
}

normalize_arch() {
    case "$1" in
        x86_64|amd64|x64) printf 'x86_64\n' ;;
        aarch64|arm64) printf 'aarch64\n' ;;
        *)
            printf 'error: unsupported architecture: %s\n' "$1" >&2
            exit 1
            ;;
    esac
}

sha256_file() {
    file_dir=$(dirname "$1")
    file_name=$(basename "$1")
    if command -v sha256sum >/dev/null 2>&1; then
        (cd "$file_dir" && sha256sum "$file_name")
    elif command -v shasum >/dev/null 2>&1; then
        (cd "$file_dir" && shasum -a 256 "$file_name")
    else
        printf 'error: neither sha256sum nor shasum is available\n' >&2
        exit 1
    fi
}

main() {
    src_dir=""
    version=""
    out_dir=""
    key_file=""
    arch=$(uname -m)

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dir) src_dir="${2:-}"; shift 2 ;;
            --version) version="${2:-}"; shift 2 ;;
            --out) out_dir="${2:-}"; shift 2 ;;
            --key) key_file="${2:-}"; shift 2 ;;
            --arch) arch="${2:-}"; shift 2 ;;
            -h|--help) usage ;;
            *) printf 'error: unknown option: %s\n' "$1" >&2; usage ;;
        esac
    done

    [ -n "$src_dir" ] && [ -n "$version" ] && [ -n "$out_dir" ] && [ -n "$key_file" ] || usage
    [ -d "$src_dir" ] || { printf 'error: unpacked directory not found: %s\n' "$src_dir" >&2; exit 1; }
    [ -x "$src_dir/friday-chat" ] || { printf 'error: executable missing: %s/friday-chat\n' "$src_dir" >&2; exit 1; }
    [ -r "$key_file" ] || { printf 'error: signing key not readable: %s\n' "$key_file" >&2; exit 1; }

    openssl_bin=""
    for cand in /opt/homebrew/opt/openssl@3/bin/openssl /opt/homebrew/bin/openssl /usr/local/opt/openssl@3/bin/openssl "$(command -v openssl || true)"; do
        if [ -n "$cand" ] && [ -x "$cand" ] && "$cand" version 2>/dev/null | grep -qi '^OpenSSL'; then
            openssl_bin="$cand"
            break
        fi
    done
    [ -n "$openssl_bin" ] || { printf 'error: OpenSSL with Ed25519 support is required\n' >&2; exit 1; }

    arch=$(normalize_arch "$arch")
    mkdir -p "$out_dir"
    out_dir=$(CDPATH='' cd -- "$out_dir" && pwd)

    stage=$(mktemp -d)
    trap 'rm -rf -- "$stage"' EXIT INT TERM

    stem="friday-chat-${version}-linux-${arch}"
    root="$stage/$stem"
    cp -a "$src_dir" "$root"
    printf '%s\n' "$version" > "$root/VERSION"
    cat <<'EOF' > "$root/friday-chat.desktop"
[Desktop Entry]
Type=Application
Name=Friday Chat
Comment=Friday coding agent desktop app
Exec=friday-chat %u
MimeType=x-scheme-handler/friday-chat;x-scheme-handler/t3code;
Terminal=false
Categories=Development;
StartupWMClass=com.t3tools.T3Code
EOF
    chmod 0644 "$root/friday-chat.desktop"

    tarball="$out_dir/${stem}.tar.gz"
    COPYFILE_DISABLE=1 tar -C "$stage" -czf "$tarball" "$stem"
    sha256_file "$tarball" > "${tarball}.sha256"
    "$openssl_bin" pkeyutl -sign -inkey "$key_file" -rawin -in "$tarball" -out "${tarball}.sig"

    printf '%s\n' "$tarball"
    printf '%s\n' "${tarball}.sha256"
    printf '%s\n' "${tarball}.sig"
}

main "$@"
