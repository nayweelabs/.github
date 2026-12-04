#!/usr/bin/env bash
# help-assets.sh TAG BINARY [HELP WORDS...]: writes help.json, the product's own help as data, when the binary
# answers `help -o json` for exactly TAG; docs.naywee.com draws each version's pages from it (docs D-ARCH-2).
# HELP WORDS are the catalog's help words without the binary, `help` when none are given; -o json is added.
# A binary that gives no help as data, or help of another version, writes nothing and says why: the release goes on.
set -euo pipefail

tag="${1:?help-assets: a tag, like v1.2.3}"
binary="${2:?help-assets: the binary just built}"
shift 2
[ "$#" -gt 0 ] || set -- help
out="${OUT:-help.json}"

home=""
no() { echo "help-assets: no help.json for $tag: $*"; rm -f "$out.part"; [ -z "$home" ] || rm -rf "$home"; exit 0; }

command -v jq >/dev/null || no "this runner has no jq"
[ -x "$binary" ] || no "$binary is not a program that runs here"
# The binary gets no token and no lasting home: only PATH, a home thrown away after, no input, and a minute.
home=$(mktemp -d)
if ! env -i PATH="$PATH" HOME="$home" LANG=C.UTF-8 timeout -k 5 60 "$binary" "$@" -o json < /dev/null > "$out.part" 2>/dev/null; then
  no "$(basename "$binary") $* -o json failed; this release gives no help as data"
fi
rm -rf "$home"
home=""
kind=$(jq -r '.kind // empty' "$out.part" 2>/dev/null) || no "$(basename "$binary") $* -o json printed no JSON"
[ "$kind" = Help ] || no "$(basename "$binary") $* -o json is not help (kind: ${kind:-none})"
version=$(jq -r '(.ran.version? // .source.version?) // empty' "$out.part" 2>/dev/null) || no "its help names no version"
[ "$version" = "$tag" ] || no "it says version ${version:-none}, the release is $tag"
mv "$out.part" "$out"
echo "help-assets: help.json for $tag"
