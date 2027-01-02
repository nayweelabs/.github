#!/usr/bin/env bash
# Tests downstream.sh against throwaway files and git repositories.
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

# A folder with files, committed, so git ls-files sees them: repo <dir> <path> <content> ...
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
# The sold lines of the org's products (V-10); the only home of product lines.
products:
  designer:
    current: 1
    lines:
      - line: 1
        first: v10.0.0
  # fleet:
  #   current: 1
EOF
expect "the sold products, commented ones left out" '["designer"]' products "$root/lines.yaml"

cat > "$root/two.yaml" <<'EOF'
other:
  notaproduct: {}
products:
  designer:
    current: 1
  fleet: # sold since line 1
    current: 1
later:
  x: 1
EOF
expect "two products, keys outside products: left out" '["designer","fleet"]' products "$root/two.yaml"

printf 'products: {}\n' > "$root/none.yaml"
expect "no products is an empty list" '[]' products "$root/none.yaml"

# breaking

expect "feat! is breaking" true breaking "feat!: new format"
expect "a scope with ! is breaking" true breaking "fix(api)!: drop the old field"
expect "feat is not breaking" false breaking "feat: a thing"
expect "a scope without ! is not breaking" false breaking "feat(api): a thing"
expect "a ! later in the title is not breaking" false breaking "fix: say hi!: twice"
expect "no Conventional title is not breaking" false breaking "Update things"
expect "an empty title is not breaking" false breaking ""

# repositories

expect "each repository once" "designer,mankit,contracts,rule-kit,ui-kit" repositories designer mankit "contracts,mankit,rule-kit,ui-kit"
expect "a part outside the list is added" "designer,other,contracts" repositories designer other contracts

# plan: Go

designer_mod='module go.naywee.com/designer/cli

go 1.27.5

require (
	github.com/spf13/cobra v1.10.2
	go.naywee.com/contracts/v2 v2.52.1
	go.naywee.com/mankit/v5 v5.26.4
	go.naywee.com/rule-kit v0.3.0
)

require go.naywee.com/ui-kit v0.26.0 // indirect'
designer_pkg='{
  "name": "designer",
  "dependencies": {
    "@naywee/ui-kit": "github:nayweelabs/ui-kit#v0.26.0",
    "yaml": "^2.9.0"
  }
}'
repo designer src/cli/go.mod "$designer_mod" package.json "$designer_pkg" \
  node_modules/x/go.mod "module x

require go.naywee.com/mankit/v5 v5.1.0" \
  src/cli/testdata/m/go.mod "module m

require go.naywee.com/mankit/v5 v5.1.0"
p="$root/designer"

repo mankit go.mod "module go.naywee.com/mankit/v5

go 1.27"
expect "a Go part the product requires is replaced in its folder" "go src/cli go.naywee.com/mankit/v5=$root/mankit" plan "$p" "$root/mankit" nayweelabs/mankit abc123

repo rulekit go.mod 'module "go.naywee.com/rule-kit"'
expect "a quoted module path" "go src/cli go.naywee.com/rule-kit=$root/rulekit" plan "$p" "$root/rulekit" nayweelabs/rule-kit abc123

repo mankit6 go.mod "module go.naywee.com/mankit/v6"
expect "a new major path is not used" "note src/cli/go.mod requires go.naywee.com/mankit/v5, not go.naywee.com/mankit/v6: the head changed the major path, so this product does not use it" plan "$p" "$root/mankit6" nayweelabs/mankit abc123

repo other go.mod "module go.naywee.com/other"
expect "a part the product does not use gives no plan" "" plan "$p" "$root/other" nayweelabs/other abc123

repo rootmod go.mod "module go.naywee.com/tool

require go.naywee.com/contracts/v2 v2.1.0"
repo contracts go.mod "module go.naywee.com/contracts/v2"
expect "a go.mod at the product's root" "go . go.naywee.com/contracts/v2=$root/contracts" plan "$root/rootmod" "$root/contracts" nayweelabs/contracts abc123

# plan: npm, and both

repo uikit go.mod "module go.naywee.com/ui-kit" package.json '{
  "name": "@naywee/ui-kit",
  "private": true
}'
expect "ui-kit: the indirect Go module and the npm package, both at the head" "go src/cli go.naywee.com/ui-kit=$root/uikit
npm package.json @naywee/ui-kit github:nayweelabs/ui-kit#0123abcd" plan "$p" "$root/uikit" nayweelabs/ui-kit 0123abcd

repo goonly go.mod "module go.naywee.com/tool"
expect "a product without the npm package gives no npm line" "" plan "$root/goonly" "$root/uikit" nayweelabs/ui-kit 0123abcd

# npm-set

cp "$p/package.json" "$root/pkg.json"
expect "npm-set prints nothing" "" npm-set "$root/pkg.json" @naywee/ui-kit "github:nayweelabs/ui-kit#0123abcd"
same "npm-set changes only that spec" "$(cat "$root/pkg.json")" '{
  "name": "designer",
  "dependencies": {
    "@naywee/ui-kit": "github:nayweelabs/ui-kit#0123abcd",
    "yaml": "^2.9.0"
  }
}'
expect "npm-set a dependency the file lacks" "exit 1: downstream: $root/pkg.json has no dependency left-pad" npm-set "$root/pkg.json" left-pad 1.0.0

expect "an unknown command" "exit 2: usage: downstream.sh products|breaking|repositories|plan|npm-set ..." nope

exit $failed
