#!/usr/bin/env bash
# help-binary.sh DIST [OS ARCH]: the path of the binary goreleaser built in DIST for this machine (or OS and ARCH),
# read from DIST/artifacts.json; nothing when it built none, so help-assets.sh can say why.
set -euo pipefail

dist="${1:?help-binary: the dist folder goreleaser wrote}"
os="${2:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
arch="${3:-$(uname -m)}"
case "$arch" in
  x86_64) arch=amd64 ;;
  aarch64) arch=arm64 ;;
esac
[ -f "$dist/artifacts.json" ] && command -v jq >/dev/null || exit 0
# A list that cannot be read names no binary, so help-assets.sh says why instead of failing the release.
jq -r --arg os "$os" --arg arch "$arch" \
  '[.[] | select(.type == "Binary" and .goos == $os and .goarch == $arch)][0].path // empty' "$dist/artifacts.json" 2>/dev/null || true
