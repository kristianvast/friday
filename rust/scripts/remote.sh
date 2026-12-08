#!/usr/bin/env bash
# Copies rust/ and the files it builds against (Vendor/WebRTCAEC3, the released sealed-cloud
# digests) to a test machine and runs a command in its rust/ folder.
#   FRIDAY_LINUX_HOST=<ssh host>      scripts/remote.sh linux   <work folder> '<command>'
#   FRIDAY_WINDOWS_HOST=<user@host>   scripts/remote.sh windows <work folder> '<command>'
# Linux works in ~/friday-qa/<work folder>, Windows in C:\friday\<work folder> (cmd syntax).
# Use the work folder `qa` so builds reuse its target/; only use another for isolated work.
# Windows runs hold C:\friday\build.lock from the copy to the end and use line-table debug info. Copies never keep modification times: a
# changed file arriving with an older time than the last build is skipped by cargo.
set -euo pipefail

target=${1:?linux or windows}
workdir=${2:?work folder name}
command=${3:?command to run}
repo=$(cd "$(dirname "$0")/../.." && pwd)
released=FridayChat/Sources/FridayChat/Released

case $target in
linux)
  host=${FRIDAY_LINUX_HOST:?set FRIDAY_LINUX_HOST}
  ssh "$host" "mkdir -p friday-qa/$workdir/Vendor friday-qa/$workdir/$released"
  rsync -rlpDc --delete --exclude target --exclude node_modules \
    "$repo/rust" "$host:friday-qa/$workdir/"
  rsync -a --delete "$repo/Vendor/WebRTCAEC3" "$host:friday-qa/$workdir/Vendor/"
  rsync -a --delete "$repo/$released/" "$host:friday-qa/$workdir/$released/"
  ssh "$host" "cd friday-qa/$workdir/rust && export PATH=\$HOME/.cargo/bin:\$HOME/.bun/bin:\$PATH && $command"
  ;;
windows)
  host=${FRIDAY_WINDOWS_HOST:?set FRIDAY_WINDOWS_HOST}
  ssh() { command ssh -o ServerAliveInterval=30 -o ServerAliveCountMax=4 "$@"; }
  lock='C:\friday\build.lock'
  until ssh "$host" "mkdir $lock" >/dev/null 2>&1; do
    since=$(ssh "$host" "type $lock\\since 2>nul" | tr -dc 0-9 || true)
    if [ -n "$since" ] && [ $(($(date +%s) - since)) -gt 5400 ]; then
      ssh "$host" "rmdir /s /q $lock" >/dev/null 2>&1 || true
      continue
    fi
    sleep 10
  done
  trap 'ssh "$host" "rmdir /s /q $lock" >/dev/null 2>&1 || true' EXIT
  ssh "$host" "echo $(date +%s)> $lock\\since"
  COPYFILE_DISABLE=1 tar -C "$repo" --exclude rust/target --exclude node_modules \
    -cf - rust Vendor/WebRTCAEC3 "$released" |
    ssh "$host" "(if exist C:\\friday\\$workdir\\.incoming rmdir /s /q C:\\friday\\$workdir\\.incoming) & mkdir C:\\friday\\$workdir\\.incoming && tar -xmf - -C C:\\friday\\$workdir\\.incoming"
  for part in rust Vendor\\WebRTCAEC3 FridayChat\\Sources\\FridayChat\\Released; do
    ssh "$host" "robocopy C:\\friday\\$workdir\\.incoming\\$part C:\\friday\\$workdir\\$part /MIR /XD target node_modules /NFL /NDL /NJH /NJS /NP >nul & if errorlevel 8 (exit 1) else (exit 0)"
  done
  ssh "$host" "cd /d C:\\friday\\$workdir\\rust && set CARGO_PROFILE_DEV_DEBUG=line-tables-only&& $command"
  ;;
*)
  echo "unknown target: $target" >&2
  exit 2
  ;;
esac
