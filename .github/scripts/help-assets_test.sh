#!/usr/bin/env bash
# Tests help-assets.sh.
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/help-assets.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

# fake writes a program that prints $2 for the words in $3, and fails for any other.
fake() {
  local name="$1" body="$2" words="$3"
  cat > "$work/$name" <<EOF
#!/bin/sh
[ "\$*" = "$words" ] || { echo "unknown command: \$*" >&2; exit 2; }
cat <<'JSON'
$body
JSON
EOF
  chmod +x "$work/$name"
}

# expect NAME SAID WANT-FILE ARGS...: the script's line is SAID, and help.json is there or not (yes/no).
expect() {
  local name="$1" said="$2" file="$3" got
  shift 3
  rm -f "$work/help.json"
  got=$(cd "$work" && bash "$script" "$@" 2>&1) || got="exit $?: $got"
  if [ "$got" != "$said" ]; then
    echo "FAIL $name: said '$got', want '$said'"
    failed=1
  elif [ "$file" = yes ] && [ ! -s "$work/help.json" ]; then
    echo "FAIL $name: no help.json"
    failed=1
  elif [ "$file" = no ] && [ -e "$work/help.json" ]; then
    echo "FAIL $name: help.json written"
    failed=1
  else
    echo "ok   $name"
  fi
}

fake nw-designer '{"kind":"Help","ran":{"app":"designer","version":"v10.4.0","contract":"v1"},"data":{"name":"nw-designer"}}' "help -o json"
expect "help of this tag is attached" "help-assets: help.json for v10.4.0" yes v10.4.0 "$work/nw-designer"
expect "help of another version is not" "help-assets: no help.json for v10.5.0: it says version v10.4.0, the release is v10.5.0" no v10.5.0 "$work/nw-designer"

fake nw-hubman '{"kind":"Help","source":{"app":"hubman","version":"v1.3.1","contract":"v1"},"data":{}}' "product help -o json"
expect "the envelope's source names the version too, and the catalog's help words are used" "help-assets: help.json for v1.3.1" yes v1.3.1 "$work/nw-hubman" product help

fake gitman 'gitman: commands: clone, sync' "nothing"
expect "a binary with no help as data releases as before" "help-assets: no help.json for v2.1.0: gitman help -o json failed; this release gives no help as data" no v2.1.0 "$work/gitman"

fake plain 'not json at all' "help -o json"
expect "output that is no JSON is not attached" "help-assets: no help.json for v1.0.0: plain help -o json printed no JSON" no v1.0.0 "$work/plain"

fake other '{"kind":"Version","data":{}}' "help -o json"
expect "JSON that is not help is not attached" "help-assets: no help.json for v1.0.0: other help -o json is not help (kind: Version)" no v1.0.0 "$work/other"

fake oddran '{"kind":"Help","ran":"v1.0.0","data":{}}' "help -o json"
expect "help of an odd shape names no version" "help-assets: no help.json for v1.0.0: it says version none, the release is v1.0.0" no v1.0.0 "$work/oddran"

cat > "$work/nosy" <<'EOF2'
#!/bin/sh
if [ -n "$GH_TOKEN$GITHUB_TOKEN$GIT_CONFIG_KEY_0" ] || [ "$HOME" = "$REAL_HOME" ]; then echo leaked; exit 1; fi
echo '{"kind":"Help","ran":{"version":"v1.0.0"},"data":{}}'
EOF2
chmod +x "$work/nosy"
rm -f "$work/help.json"
got=$(cd "$work" && GH_TOKEN=t GITHUB_TOKEN=t GIT_CONFIG_KEY_0=k REAL_HOME="$HOME" bash "$script" v1.0.0 "$work/nosy" 2>&1)
if [ "$got" = "help-assets: help.json for v1.0.0" ]; then echo "ok   the binary gets no token and no lasting home"; else echo "FAIL the binary saw a token or the real home: $got"; failed=1; fi

expect "a binary that is not there says so" "help-assets: no help.json for v1.0.0: $work/missing is not a program that runs here" no v1.0.0 "$work/missing"

# help-binary.sh picks the binary goreleaser built for the machine the release runs on.
binary="$(cd "$(dirname "$0")" && pwd)/help-binary.sh"
mkdir -p "$work/dist"
cat > "$work/dist/artifacts.json" <<'JSON'
[{"type":"Archive","goos":"linux","goarch":"amd64","path":"dist/x_linux_amd64.tar.gz"},
 {"type":"Binary","goos":"darwin","goarch":"arm64","path":"dist/x_darwin_arm64/nw-x"},
 {"type":"Binary","goos":"linux","goarch":"amd64","path":"dist/x_linux_amd64_v1/nw-x"},
 {"type":"Binary","goos":"linux","goarch":"arm64","path":"dist/x_linux_arm64/nw-x"}]
JSON
pick() {
  local name="$1" want="$2" got
  shift 2
  got=$(bash "$binary" "$@" 2>&1) || got="exit $?: $got"
  if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name: got '$got', want '$want'"; failed=1; fi
}
pick "the linux amd64 binary, not its archive" "dist/x_linux_amd64_v1/nw-x" "$work/dist" linux x86_64
pick "the linux arm64 binary on an arm machine" "dist/x_linux_arm64/nw-x" "$work/dist" linux aarch64
pick "no binary for the machine: nothing" "" "$work/dist" freebsd amd64
pick "no goreleaser build: nothing" "" "$work/none" linux amd64
echo 'not json' > "$work/dist/artifacts.json"
pick "a list that cannot be read: nothing, not a failure" "" "$work/dist" linux amd64

if [ -e "$work/help.json.part" ]; then
  echo "FAIL a refused help left help.json.part behind"
  failed=1
fi
exit "$failed"
