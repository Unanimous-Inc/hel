#!/bin/sh
# Vendor the pinned test262 subset from a checkout (when one is given or found) and print the table.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
checkout=${TEST262_CHECKOUT:-}
if [ -z "$checkout" ]; then
  for candidate in "$HOME"/.capy/work/hel/t262/test262-* "$HOME"/test262; do
    [ -d "$candidate/test" ] && checkout=$candidate && break
  done
fi
if [ -n "$checkout" ]; then
  python3 "$here/script/vendor_test262.py" "$checkout" >/dev/null
else
  printf 'no test262 checkout: set TEST262_CHECKOUT, or see README.md\n' >&2
  exit 1
fi
"$here/bin/hel" test262 "$here/test262/cases"
