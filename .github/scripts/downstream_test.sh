#!/usr/bin/env bash
# Tests downstream.sh against throwaway files and git repositories. All names and versions are invented.
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/downstream.sh"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
failed=0

expect() {
  local name="$1" want="$2" got
  shift 2
  got=$(bash "$script" "$@" 2>&1) || got="exit $?: $got"
  if [ "$got" = "$want" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want', got '$got'"
    failed=1
  fi
}

same() {
  if [ "$2" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: want '$3', got '$2'"
    failed=1
  fi
}

# A folder with files, added, so git ls-files sees them: repo <dir> <path> <content> ...
repo() {
  local dir="$root/$1"
  shift
  mkdir -p "$dir"
  while [ $# -gt 0 ]; do
    mkdir -p "$(dirname "$dir/$1")"
    printf '%s\n' "$2" > "$dir/$1"
    shift 2
  done
  git -C "$dir" init -q -b main
  git -C "$dir" add -A
}

# products

cat > "$root/lines.yaml" <<'EOF'
# The sold lines of the products.
products:
  alpha:
    current: 1
    lines:
      - line: 1
        first: v1.2.3
  # beta:
  #   current: 1
EOF
expect "the sold products, commented ones left out" '["alpha"]' products "$root/lines.yaml"

cat > "$root/two.yaml" <<'EOF'
other:
  notaproduct: {}
products:
  alpha:
    current: 1

  beta: # sold since line 1
    current: 1
later:
  x: 1
EOF
expect "two products, keys outside products: left out" '["alpha","beta"]' products "$root/two.yaml"

printf 'products: {}\n' > "$root/none.yaml"
expect "products: {} is an empty list" '[]' products "$root/none.yaml"

cat > "$root/commented.yaml" <<'EOF'
products:
  # alpha:
  #   current: 1
later:
  x: 1
EOF
expect "only commented-out products is an empty list" '[]' products "$root/commented.yaml"

printf 'products:\n' > "$root/bare.yaml"
expect "products: with no entries is an empty list" '[]' products "$root/bare.yaml"

expect "a missing file fails" "exit 1: downstream: $root/missing.yaml: no such file" products "$root/missing.yaml"

cat > "$root/four.yaml" <<'EOF'
products:
    alpha:
        current: 1
EOF
expect "a four-space indent fails" "exit 1: downstream: $root/four.yaml: cannot read the line \"    alpha:\" under products: (a product is a two-space key)" products "$root/four.yaml"

cat > "$root/nokey.yaml" <<'EOF'
# products:
lines:
  alpha:
    current: 1
EOF
expect "no products: key fails" "exit 1: downstream: $root/nokey.yaml: no products: key" products "$root/nokey.yaml"

cat > "$root/list.yaml" <<'EOF'
products:
  - alpha
EOF
expect "a list under products: fails" "exit 1: downstream: $root/list.yaml: cannot read the line \"  - alpha\" under products: (a product is a two-space key)" products "$root/list.yaml"

printf 'products: [alpha]\n' > "$root/flow.yaml"
expect "a value on the products: line fails" "exit 1: downstream: $root/flow.yaml: products: has a value on its own line" products "$root/flow.yaml"

# breaking

expect "feat! is breaking" true breaking "feat!: new format"
expect "a scope with ! is breaking" true breaking "fix(api)!: drop the old field"
expect "feat is not breaking" false breaking "feat: a thing"
expect "a scope without ! is not breaking" false breaking "feat(api): a thing"
expect "a ! later in the title is not breaking" false breaking "fix: say hi!: twice"
expect "no Conventional title is not breaking" false breaking "Update things"
expect "an empty title is not breaking" false breaking ""
expect "a BREAKING CHANGE: body line does not count" false breaking "feat: a thing

BREAKING CHANGE: the old field is gone"

# repositories

expect "each repository once" "app,kit,contracts,rules,ui" repositories app kit "contracts,kit,rules,ui"
expect "a part outside the list is added" "app,other,contracts" repositories app other contracts

# plan: Go

app_mod='module go.example.com/app/cli

go 1.2.3

require (
	github.com/example/flags v1.2.3
	go.example.com/contracts/v2 v2.1.0
	go.example.com/kit/v5 v5.2.3
	go.example.com/rules v0.3.0
)

require go.example.com/ui v0.2.0 // indirect'
app_pkg='{
  "name": "app",
  "dependencies": {
    "@example/ui": "github:example/ui#v0.2.0",
    "yaml": "^1.2.3"
  }
}'
repo app src/cli/go.mod "$app_mod" package.json "$app_pkg" \
  node_modules/x/go.mod "module x

require go.example.com/kit/v5 v5.1.0" \
  src/cli/testdata/m/go.mod "module m

require go.example.com/kit/v5 v5.1.0"
p="$root/app"

repo kit go.mod "module go.example.com/kit/v5

go 1.2"
expect "a Go part the product requires is replaced in its folder" "go src/cli go.example.com/kit/v5=$root/kit" plan "$p" "$root/kit" example/kit abc123 app

repo rules go.mod 'module "go.example.com/rules"'
expect "a quoted module path" "go src/cli go.example.com/rules=$root/rules" plan "$p" "$root/rules" example/rules abc123 app

repo kit6 go.mod "module go.example.com/kit/v6"
expect "a new major path is not used" "note new major path; app stays on v5: src/cli/go.mod requires go.example.com/kit/v5, the head is go.example.com/kit/v6" plan "$p" "$root/kit6" example/kit abc123 app

repo other go.mod "module go.example.com/other"
expect "a part the product does not use gives no plan" "" plan "$p" "$root/other" example/other abc123 app

repo rootmod go.mod "module go.example.com/tool

require go.example.com/contracts/v2 v2.1.0"
repo contracts go.mod "module go.example.com/contracts/v2"
expect "a go.mod at the product's root" "go . go.example.com/contracts/v2=$root/contracts" plan "$root/rootmod" "$root/contracts" example/contracts abc123 tool

repo twomods go.mod "module go.example.com/two

require go.example.com/kit/v5 v5.2.3" tools/go.mod "module go.example.com/two/tools

require (
	go.example.com/kit/v5 v5.1.0
)"
expect "two go.mod files that both require the part" "go . go.example.com/kit/v5=$root/kit
go tools go.example.com/kit/v5=$root/kit" plan "$root/twomods" "$root/kit" example/kit abc123 two

# plan: npm, and both

repo ui go.mod "module go.example.com/ui" package.json '{
    "name": "@example/ui",
    "private": true
}'
expect "ui: the indirect Go module and the npm package, both at the head" "go src/cli go.example.com/ui=$root/ui
npm package.json @example/ui github:example/ui#0123abcd" plan "$p" "$root/ui" example/ui 0123abcd app

repo goonly go.mod "module go.example.com/tool"
expect "a product without the npm package gives no npm line" "" plan "$root/goonly" "$root/ui" example/ui 0123abcd tool

repo nameonly package.json '{
  "name": "tool",
  "config": {
    "@example/ui": "github:example/ui#v0.2.0"
  },
  "scripts": { "check": "echo \"@example/ui\": \"x\"" }
}'
expect "the name outside the dependency blocks is no use" "" plan "$root/nameonly" "$root/ui" example/ui 0123abcd tool

repo nested package.json '{
  "name": "tool",
  "devDependencies": {
    "@example/ui": "github:example/ui#v0.2.0"
  }
}' part/package.json '{
  "description": "a nested name: { not the top one",
  "dependencies": {
    "name": "nested"
  },
  "name": "@example/ui"
}'
expect "the part's top-level name, not a nested one" "npm package.json @example/ui github:example/ui#0123abcd" plan "$root/nested" "$root/nested/part" example/ui 0123abcd tool

# npm-set

cp "$p/package.json" "$root/pkg.json"
expect "npm-set prints nothing" "" npm-set "$root/pkg.json" @example/ui "github:example/ui#0123abcd"
same "npm-set changes only that spec" "$(cat "$root/pkg.json")" '{
  "name": "app",
  "dependencies": {
    "@example/ui": "github:example/ui#0123abcd",
    "yaml": "^1.2.3"
  }
}'
expect "npm-set a dependency the file lacks" "exit 1: downstream: $root/pkg.json has no dependency left-pad" npm-set "$root/pkg.json" left-pad 1.0.0

cat > "$root/both.json" <<'EOF'
{
  "name": "app",
  "config": {
    "@example/ui": "keep"
  },
  "devDependencies": {
    "@example/ui": "github:example/ui#v0.2.0"
  }
}
EOF
expect "npm-set with the name outside the blocks too" "" npm-set "$root/both.json" @example/ui "github:example/ui#0123abcd"
same "npm-set changes only the dependency block's entry" "$(cat "$root/both.json")" '{
  "name": "app",
  "config": {
    "@example/ui": "keep"
  },
  "devDependencies": {
    "@example/ui": "github:example/ui#0123abcd"
  }
}'
printf '{\n  "config": {\n    "@example/ui": "keep"\n  }\n}\n' > "$root/config.json"
expect "npm-set with the name outside the blocks only" "exit 1: downstream: $root/config.json has no dependency @example/ui" npm-set "$root/config.json" @example/ui x

# verdict: <product> <part@sha> <breaking> <point> <install> <tests>

at=example/kit@abc123
expect "green passes" "- app passes against $at." verdict app "$at" false success success success
expect "red tests fail the check" "exit 1: - app is red against $at: its tests fail. Make the change compatible, or mark it breaking (V-12).
::error::app's tests fail against this change." verdict app "$at" false success success failure
expect "red tests under a breaking title warn and name the card" "- app is red against $at: its tests fail. The change is breaking: app keeps its old pin, and a card is needed for app's move; the seat that merges this makes it (V-12).
::warning::app is red (its tests fail); the change is breaking: a card is needed for app's move." verdict app "$at" true success success failure
pointing="it cannot be pointed at the head (go mod tidy or the npm spec failed, as a removed package does)"
expect "a failed pointing fails the check, in its own words" "exit 1: - app is red against $at: $pointing. Make the change compatible, or mark it breaking (V-12).
::error::app cannot be pointed at this change." verdict app "$at" false failure skipped skipped
expect "a failed pointing under a breaking title warns and names the card" "- app is red against $at: $pointing. The change is breaking: app keeps its old pin, and a card is needed for app's move; the seat that merges this makes it (V-12).
::warning::app is red ($pointing); the change is breaking: a card is needed for app's move." verdict app "$at" true failure skipped skipped
expect "a failed set-up fails the check" "exit 1: - could not set up app against $at: not the change's fault; run it again, or fix the runner.
::error::could not set up app." verdict app "$at" false success failure skipped
expect "a failed set-up fails the check under a breaking title too" "exit 1: - could not set up app against $at: not the change's fault; run it again, or fix the runner.
::error::could not set up app." verdict app "$at" true success failure skipped

expect "an unknown command" "exit 2: usage: downstream.sh products|breaking|repositories|plan|npm-set|verdict ..." nope

exit $failed
