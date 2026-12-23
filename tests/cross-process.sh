#!/bin/sh
# The proof that matters: a run suspends in one process, leaves as bytes, and completes in another
# process with the same result. Two `hel` invocations, two exits, one suspended run.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
hel="${HEL:-$here/bin/hel}"
state="${TMPDIR:-/tmp}/hel-cross-process-$$.bin"
trap 'rm -f "$state"' EXIT

first=$("$hel" run "$here/examples/resume.js" --suspend-to "$state")
printf 'process 1: %s\n' "$first"
case "$first" in
  *'"ok":"suspended"'*) ;;
  *) printf 'expected a suspended run, got: %s\n' "$first" >&2; exit 1 ;;
esac
[ -s "$state" ] || { printf 'expected a state file at %s\n' "$state" >&2; exit 1; }
printf 'state: %s bytes\n' "$(wc -c < "$state" | tr -d ' ')"

second=$("$hel" resume "$state" --answer 41)
printf 'process 2: %s\n' "$second"
case "$second" in
  *'"ok":true'*'"value":["hello",41,82]'*) ;;
  *) printf 'the resumed run did not answer what the program computed\n' >&2; exit 1 ;;
esac
printf 'cross-process resume ok\n'
