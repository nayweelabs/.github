#!/usr/bin/env bash
# The rules of the shared workflow downstream (V-12): a shared part's pull request, tested in each sold product.
#   downstream.sh products <product-lines.yaml>            the sold products, as a JSON list: ["designer"]
#   downstream.sh breaking <title>                          true when the title is breaking (<type>!: or <type>(<scope>)!:), else false
#   downstream.sh repositories <product> <part> <others>    the repositories the token reads, comma separated, each once
#   downstream.sh plan <product dir> <part dir> <owner/repo> <sha>
#                                                           how the product is pointed at the part's head, one line each:
#     go <go.mod folder> <module>=<part dir>               go mod edit -replace in that folder
#     npm <package.json> <name> github:<owner/repo>#<sha>  that dependency set to the head commit
#     note <text>                                          why a use is not pointed (another major path)
#   downstream.sh npm-set <package.json> <name> <spec>     sets that dependency's spec in the file
set -euo pipefail

# The keys under products:, comments and commented-out products left out.
products() {
  awk '
    /^[^[:space:]#]/ { inside = ($0 ~ /^products:[[:space:]]*(#.*)?$/); next }
    inside && /^  [A-Za-z0-9_.-]+:[[:space:]]*(#.*)?$/ { sub(/^  /, ""); sub(/:.*/, ""); print }
  ' "$1" | {
    out='' sep=''
    while read -r p; do out+="$sep\"$p\""; sep=','; done
    echo "[$out]"
  }
}

# The same syntax as next-version.sh: ! after the type or the scope.
breaking() {
  local re='^[A-Za-z]+(\([^)]*\))?!: '
  if [[ $1 =~ $re ]]; then echo true; else echo false; fi
}

repositories() {
  local product="$1" part="$2" others="$3"
  printf '%s\n' "$product" "$part" ${others//,/ } | awk 'NF && !seen[$0]++' | paste -sd, -
}

# The module a go.mod declares.
go_module() {
  awk '$1 == "module" { gsub(/"/, "", $2); print $2; exit }' "$1"
}

# Every module a go.mod requires, indirect ones too: a replace reaches them as well.
go_requires() {
  awk '
    $1 == "require" && $2 == "(" { block = 1; next }
    block && $1 == ")" { block = 0; next }
    block && NF >= 2 && $1 !~ /^\/\// { print $1; next }
    $1 == "require" && NF >= 3 { print $2 }
  ' "$1" | tr -d '"'
}

# A module path without its major suffix: go.naywee.com/mankit/v5 is go.naywee.com/mankit.
go_base() {
  printf '%s\n' "$1" | sed -E 's#/v[0-9]+$##'
}

# The string a package.json gives a dependency, or nothing.
npm_spec() {
  local name="$1" file="$2"
  grep -F "\"$name\":" "$file" | head -n1 | sed -E 's/.*"[^"]*":[[:space:]]*"([^"]*)".*/\1/' || true
}

npm_name() {
  sed -nE 's/^  "name":[[:space:]]*"([^"]*)".*/\1/p' "$1" | head -n1
}

# The product's own files, from git, so node_modules, vendor and testdata modules are never touched.
product_files() {
  git -C "$1" ls-files -- "$2" "*/$2" | grep -Ev '(^|/)(node_modules|vendor|testdata)/' || true
}

plan() {
  local product="$1" part="$2" repo="$3" sha="$4"
  if [ -f "$part/go.mod" ]; then
    local module base
    module=$(go_module "$part/go.mod")
    base=$(go_base "$module")
    for f in $(product_files "$product" go.mod); do
      local dir=${f%go.mod} req
      dir=${dir%/}
      for req in $(go_requires "$product/$f"); do
        if [ "$req" = "$module" ]; then
          echo "go ${dir:-.} $module=$part"
        elif [ "$(go_base "$req")" = "$base" ]; then
          echo "note ${dir:-.}/go.mod requires $req, not $module: the head changed the major path, so this product does not use it"
        fi
      done
    done
  fi
  if [ -f "$part/package.json" ]; then
    local name
    name=$(npm_name "$part/package.json")
    [ -n "$name" ] || return 0
    for f in $(product_files "$product" package.json); do
      [ -z "$(npm_spec "$name" "$product/$f")" ] || echo "npm $f $name github:$repo#$sha"
    done
  fi
}

npm_set() {
  local file="$1" name="$2" spec="$3" tmp
  [ -n "$(npm_spec "$name" "$file")" ] || { echo "downstream: $file has no dependency $name" >&2; exit 1; }
  tmp=$(mktemp)
  awk -v key="\"$name\":" -v spec="$spec" '
    !done && index($0, key) {
      i = index($0, key) + length(key)
      head = substr($0, 1, i - 1); rest = substr($0, i)
      match(rest, /^[[:space:]]*"[^"]*"/)
      lead = substr(rest, 1, RSTART + RLENGTH - 1); sub(/"[^"]*"$/, "", lead)
      print head lead "\"" spec "\"" substr(rest, RSTART + RLENGTH)
      done = 1; next
    }
    { print }
  ' "$file" > "$tmp"
  cat "$tmp" > "$file"
  rm -f "$tmp"
}

cmd="${1:-}"
shift || true
case "$cmd" in
  products) products "$@" ;;
  breaking) breaking "$@" ;;
  repositories) repositories "$@" ;;
  plan) plan "$@" ;;
  npm-set) npm_set "$@" ;;
  *) echo "usage: downstream.sh products|breaking|repositories|plan|npm-set ..." >&2; exit 2 ;;
esac
