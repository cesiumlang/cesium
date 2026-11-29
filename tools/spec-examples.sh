#!/usr/bin/env bash
# Run the tested examples of the specification (spec/, code blocks marked
# %example) through cesium0: each must be accepted, or rejected when its
# category is `rejects` (proposals/0000-documentation-system.md, "Examples in
# the specification are tested"), with the errors its `error` attribute
# names (`%example[.open rejects error=E0101]`, bootstrap/diagnostics.md).
#
# usage: bash tools/spec-examples.sh [--results FILE] [CESIUM0] [SKEIN]
#   --results FILE  also write each example's result, for Skein
#                   (`skein coverage --results FILE`; #180): a TOML [[result]]
#                   per example, of the example and so of the rule it shows
#   CESIUM0         default: zig-out/bin/cesium0, after `zig build`
#   SKEIN           default: .skein-bin/bin/skein, from tools/fetch-skein.sh
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
results=""
if [ "${1:-}" = --results ]; then
  results=${2:?--results needs a file}
  shift 2
fi
cesium0=${1:-$ROOT/zig-out/bin/cesium0}
skein=${2:-$ROOT/.skein-bin/bin/skein}
[ -x "$cesium0" ] || [ -x "$cesium0.exe" ] || { echo "no cesium0 at $cesium0: zig build first" >&2; exit 2; }
[ -x "$skein" ] || [ -x "$skein.exe" ] || { echo "no skein at $skein: bash tools/fetch-skein.sh first" >&2; exit 2; }

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
"$skein" examples --root "$ROOT" --out "$out" > /dev/null

version=$(sed -nE 's/^\s*\.version = "([^"]+)",/\1/p' "$ROOT/build.zig.zon")
[ -z "$results" ] || : > "$results"
record () { # ID pass|fail [NOTE]
  [ -n "$results" ] || return 0
  {
    printf '[[result]]\ntest = "%s"\nitem = "%s"\nresult = "%s"\n' "$1" "$1" "$2"
    printf 'implementation = "cesium0"\nversion = "%s"\n' "$version"
    [ -z "${3:-}" ] || printf 'note = "%s"\n' "${3//\"/\\\"}"
    printf '\n'
  } >> "$results"
}

failed=0 count=0
# examples.json: one object per example, with "file" and "expect" before
# "messages", the error codes a rejected example must give (its `error`
# attribute, .skein/types/example.toml), one per line; here a line
# FILE TAB EXPECT TAB CODE...; a file is named after its example's ID
while IFS=$'\t' read -r file expect codes; do
  count=$((count + 1))
  id=${file%.csm}
  if "$cesium0" --emit-sir -o "$out/out.sir" "$out/$file" > "$out/err.txt" 2>&1; then got=accept; else got=reject; fi
  if [ "$got" != "$expect" ]; then
    echo "::error::$id: expected cesium0 to $expect it, and it did $got"
    sed 's/^/    /' "$out/err.txt"
    failed=$((failed + 1))
    record "$id" fail "expected cesium0 to $expect it, and it did $got"
    continue
  fi
  missing=""
  for code in $codes; do
    grep -qF "error[$code]: " "$out/err.txt" || missing="$missing $code"
  done
  if [ -n "$missing" ]; then
    echo "::error::$id: cesium0 rejected it without the error$missing"
    sed 's/^/    /' "$out/err.txt"
    failed=$((failed + 1))
    record "$id" fail "rejected without the error$missing"
    continue
  fi
  record "$id" pass
done < <(awk -F'"' '
  /"file":/ { f = $4 }
  /"expect":/ { e = $4 }
  /"messages": \[\]/ { print f "\t" e "\t"; next }
  /"messages": \[$/ { in_list = 1; codes = ""; next }
  in_list && /\]/ { in_list = 0; print f "\t" e "\t" codes; next }
  in_list { codes = codes (codes == "" ? "" : " ") $2 }
' "$out/examples.json")

echo "$count examples of the specification, $failed not as their category and errors say"
[ "$failed" -eq 0 ]
