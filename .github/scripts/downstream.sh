#!/usr/bin/env bash
# The rules of the shared workflow downstream (V-12): a shared part's pull request, tested in each sold product.
#   downstream.sh products <product-lines.yaml>            the sold products, as a JSON list: ["alpha"]; fails when the file or its products: can't be read
#   downstream.sh breaking <title>                          true when the title is breaking (<type>!: or <type>(<scope>)!:), else false
#   downstream.sh repositories <product> <part> <others>    the repositories the token reads, comma separated, each once
#   downstream.sh plan <product dir> <part dir> <owner/repo> <sha> <product>
#                                                           how the product is pointed at the part's head, one line each:
#     go <go.mod folder> <module>=<part dir>               go mod edit -replace in that folder
#     npm <package.json> <name> github:<owner/repo>#<sha>  that dependency set to the head commit
#     note <text>                                          why a use is not pointed (a new major path)
#   downstream.sh npm-set <package.json> <name> <spec>     sets that dependency's spec in the file
#   downstream.sh verdict <product> <part@sha> <breaking> <point> <install> <tests>
#                                                           the summary line (stdout) and the annotation (stderr) from the
#                                                           steps' outcomes; exits 1 when the check fails
set -euo pipefail
# No globbing: lists are word-split below (for f in $(...), ${others//,/ }), and a word is never a pattern.
set -f

# The keys under products:, comments and commented-out products left out.
# Fails when the file is missing, has no products: key, or has lines under it that are not two-space keys
# (another indent, a list): a reshaped file never reads as no products. Only a products: with no entries,
# commented-out ones aside, or products: {}, is the empty list.
products() {
  local file="$1" list out='' sep='' p
  [ -f "$file" ] || { echo "downstream: $file: no such file" >&2; exit 1; }
  list=$(awk -v file="$file" '
    /^[^[:space:]#]/ {
      inside = 0
      if ($0 ~ /^products:/) {
        found = 1
        if ($0 ~ /^products:[[:space:]]*(\{\}[[:space:]]*)?(#.*)?$/) { inside = 1; next }
        bad = "products: has a value on its own line"; exit
      }
      next
    }
    !inside || /^[[:space:]]*(#.*)?$/ { next }
    {
      match($0, /^ */)
      if (RLENGTH == 2 && $0 ~ /^  [A-Za-z0-9_.-]+:[[:space:]]*(#.*)?$/) {
        key = $0; sub(/^  /, "", key); sub(/:.*/, "", key); print key; keys++; next
      }
      if (RLENGTH > 2 && keys) next
      bad = "cannot read the line \"" $0 "\" under products: (a product is a two-space key)"; exit
    }
    END {
      if (bad != "") { print "downstream: " file ": " bad > "/dev/stderr"; exit 1 }
      if (!found) { print "downstream: " file ": no products: key" > "/dev/stderr"; exit 1 }
    }
  ' "$file")
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    out+="$sep\"$p\""; sep=','
  done <<< "$list"
  echo "[$out]"
}

# Only the title's ! after the type or the scope: the pull request's title is the squash subject.
# Unlike next-version.sh, which reads a commit's body too, a BREAKING CHANGE: line in the body is not read.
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

# Every module a go.mod requires, with its version, indirect ones too: a replace reaches them as well.
go_requires() {
  awk '
    $1 == "require" && $2 == "(" { block = 1; next }
    block && $1 == ")" { block = 0; next }
    block && NF >= 2 && $1 !~ /^\/\// { print $1, $2; next }
    $1 == "require" && NF >= 3 { print $2, $3 }
  ' "$1" | tr -d '"'
}

# A module path without its major suffix: go.example.com/kit/v5 is go.example.com/kit.
go_base() {
  printf '%s\n' "$1" | sed -E 's#/v[0-9]+$##'
}

# get: the spec a package.json gives a dependency, or nothing; set: the file with that spec changed.
# Only entries of the top-level dependencies, devDependencies, peerDependencies and optionalDependencies
# blocks count; the depth counts the braces outside strings.
npm_deps() {
  awk -v mode="$1" -v key="\"$3\":" -v spec="${4:-}" '
    function bare(s) { gsub(/"([^"\\]|\\.)*"/, "\"\"", s); return s }
    {
      line = $0; t = line; sub(/^[[:space:]]+/, "", t)
      if (!done && block && depth == 2 && substr(t, 1, length(key)) == key) {
        rest = substr(t, length(key) + 1)
        if (match(rest, /^[[:space:]]*"[^"]*"/)) {
          lead = substr(rest, 1, RLENGTH); val = lead
          sub(/^[[:space:]]*"/, "", val); sub(/"$/, "", val)
          if (mode == "get") { print val; exit }
          sub(/"[^"]*"$/, "", lead)
          line = substr(line, 1, length(line) - length(t)) key lead "\"" spec "\"" substr(rest, RLENGTH + 1)
          done = 1
        }
      }
      if (depth == 1 && t ~ /^"(dependencies|devDependencies|peerDependencies|optionalDependencies)"[[:space:]]*:/) block = 1
      s = bare($0); depth += gsub(/\{/, "", s); depth -= gsub(/\}/, "", s)
      if (depth < 2) block = 0
      if (mode == "set") print line
    }
  ' "$2"
}

npm_spec() {
  npm_deps get "$2" "$1"
}

# The top-level name, at any indent.
npm_name() {
  awk '
    function bare(s) { gsub(/"([^"\\]|\\.)*"/, "\"\"", s); return s }
    {
      t = $0; sub(/^[[:space:]]+/, "", t)
      if (depth == 1 && match(t, /^"name"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
        v = substr(t, 1, RLENGTH); sub(/^"name"[[:space:]]*:[[:space:]]*"/, "", v); sub(/"$/, "", v); print v; exit
      }
      s = bare($0); depth += gsub(/\{/, "", s); depth -= gsub(/\}/, "", s)
    }
  ' "$1"
}

# The product's own files, from git, so node_modules, vendor and testdata modules are never touched.
product_files() {
  git -C "$1" ls-files -- "$2" "*/$2" | grep -Ev '(^|/)(node_modules|vendor|testdata)/' || true
}

plan() {
  local product="$1" part="$2" repo="$3" sha="$4" name="$5" f
  if [ -f "$part/go.mod" ]; then
    local module base dir reqs req ver major
    module=$(go_module "$part/go.mod")
    base=$(go_base "$module")
    for f in $(product_files "$product" go.mod); do
      dir=${f%go.mod}
      dir=${dir%/}
      reqs=$(go_requires "$product/$f")
      while read -r req ver; do
        if [ "$req" = "$module" ]; then
          echo "go ${dir:-.} $module=$part"
        elif [ -n "$req" ] && [ "$(go_base "$req")" = "$base" ]; then
          major=${ver#v}
          major=${major%%.*}
          echo "note new major path; $name stays on v$major: ${dir:-.}/go.mod requires $req, the head is $module"
        fi
      done <<< "$reqs"
    done
  fi
  if [ -f "$part/package.json" ]; then
    local pkg spec
    pkg=$(npm_name "$part/package.json")
    [ -n "$pkg" ] || return 0
    for f in $(product_files "$product" package.json); do
      spec=$(npm_spec "$pkg" "$product/$f")
      [ -z "$spec" ] || echo "npm $f $pkg github:$repo#$sha"
    done
  fi
}

npm_set() {
  local file="$1" name="$2" spec="$3" tmp have
  have=$(npm_spec "$name" "$file")
  [ -n "$have" ] || { echo "downstream: $file has no dependency $name" >&2; exit 1; }
  tmp=$(mktemp)
  npm_deps set "$file" "$name" "$spec" > "$tmp"
  cat "$tmp" > "$file"
  rm -f "$tmp"
}

# A set-up failure is never the change's fault: it fails the check, breaking or not.
# A product that can't be pointed at the head (go mod tidy after a removed package) is red as failing tests are.
verdict() {
  local product="$1" at="$2" breaking="$3" point="$4" install="$5" tests="$6" why
  if [ "$point" = success ] && [ "$install" != success ]; then
    echo "- could not set up $product against $at: not the change's fault; run it again, or fix the runner."
    echo "::error::could not set up $product." >&2
    return 1
  fi
  if [ "$point" != success ]; then
    why="it cannot be pointed at the head (go mod tidy or the npm spec failed, as a removed package does)"
  elif [ "$tests" = success ]; then
    echo "- $product passes against $at."
    return 0
  else
    why="its tests fail"
  fi
  if [ "$breaking" = true ]; then
    echo "- $product is red against $at: $why. The change is breaking: $product keeps its old pin, and a card is needed for $product's move; the seat that merges this makes it (V-12)."
    echo "::warning::$product is red ($why); the change is breaking: a card is needed for $product's move." >&2
    return 0
  fi
  echo "- $product is red against $at: $why. Make the change compatible, or mark it breaking (V-12)."
  if [ "$point" != success ]; then
    echo "::error::$product cannot be pointed at this change." >&2
  else
    echo "::error::$product's tests fail against this change." >&2
  fi
  return 1
}

cmd="${1:-}"
shift || true
case "$cmd" in
  products) products "$@" ;;
  breaking) breaking "$@" ;;
  repositories) repositories "$@" ;;
  plan) plan "$@" ;;
  npm-set) npm_set "$@" ;;
  verdict) verdict "$@" ;;
  *) echo "usage: downstream.sh products|breaking|repositories|plan|npm-set|verdict ..." >&2; exit 2 ;;
esac
