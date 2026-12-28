#!/bin/sh
# Dependency resolution and the lockfile: a transitive graph resolved over the catalog, a
# backtrack when the highest version conflicts, a cycle, a lock honoured without asking the
# registry again, and a relock that picks up a newly published version.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
hel="${HEL:-$here/bin/hel}"
work=$(mktemp -d "${TMPDIR:-/tmp}/hel-deps-XXXXXX")
server_pid=""
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

reg="$work/registry"
store="$work/store"
src="$work/src"
log="$work/requests.log"
port_file="$work/port"
mkdir -p "$reg" "$store" "$src"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

python3 "$here/tests/packages_server.py" "$reg" "$port_file" "$log" &
server_pid=$!
i=0
while [ ! -s "$port_file" ]; do
  i=$((i + 1))
  [ "$i" -gt 200 ] && fail "the local registry did not start"
  sleep 0.05
done
port=$(cat "$port_file")
registry="http://127.0.0.1:$port"

publish() {
  python3 "$here/tests/publish.py" "$reg" "$src" "$1" "$2" "$registry" >/dev/null
}

requests() {
  if [ -f "$log" ]; then
    wc -l < "$log" | tr -d ' '
  else
    echo 0
  fi
}

# A small package source directory: pkg <name> <version> <package.json> <index.js>
pkg() {
  mkdir -p "$src/$1"
  printf '%s\n' "$3" > "$src/$1/package.json"
  printf '%s\n' "$4" > "$src/$1/index.js"
  publish "$1" "$2"
}

# ---- fixtures: a three-level dependency chain -------------------------------------------------

pkg deep 1.0.0 \
  '{"name":"deep","version":"1.0.0","main":"index.js"}' \
  'module.exports = function triple(x) { return x * 3; };'
pkg mid 1.0.0 \
  '{"name":"mid","version":"1.0.0","main":"index.js","dependencies":{"deep":"^1.0.0"}}' \
  'const deep = require("deep"); module.exports = function mid(x) { return deep(x) + 1; };'
pkg top 1.0.0 \
  '{"name":"top","version":"1.0.0","main":"index.js","dependencies":{"mid":"^1.0.0"}}' \
  'const mid = require("mid"); module.exports = function top(x) { return mid(x) + 10; };'

# ---- fixtures: backtracking (a@1.1.0 would need shared@2, the root pins shared@1) -------------

pkg shared 1.0.0 \
  '{"name":"shared","version":"1.0.0","main":"index.js"}' \
  'module.exports = function () { return "s10"; };'
pkg shared 2.0.0 \
  '{"name":"shared","version":"2.0.0","main":"index.js"}' \
  'module.exports = function () { return "s20"; };'
pkg a 1.0.0 \
  '{"name":"a","version":"1.0.0","main":"index.js","dependencies":{"shared":"^1.0.0"}}' \
  'const shared = require("shared"); module.exports = function () { return "a10+" + shared(); };'
pkg a 1.1.0 \
  '{"name":"a","version":"1.1.0","main":"index.js","dependencies":{"shared":"^2.0.0"}}' \
  'const shared = require("shared"); module.exports = function () { return "a11+" + shared(); };'

# ---- fixtures: an unsatisfiable conflict ------------------------------------------------------

pkg x 1.0.0 \
  '{"name":"x","version":"1.0.0","main":"index.js","dependencies":{"shared":"^1.0.0"}}' \
  'const shared = require("shared"); module.exports = function () { return shared(); };'
pkg y 1.0.0 \
  '{"name":"y","version":"1.0.0","main":"index.js","dependencies":{"shared":"^2.0.0"}}' \
  'const shared = require("shared"); module.exports = function () { return shared(); };'

# ---- fixtures: a dependency cycle -------------------------------------------------------------

pkg cyc-a 1.0.0 \
  '{"name":"cyc-a","version":"1.0.0","main":"index.js","dependencies":{"cyc-b":"^1.0.0"}}' \
  'module.exports = { name: "a", other: function () { return require("cyc-b").name; } };'
pkg cyc-b 1.0.0 \
  '{"name":"cyc-b","version":"1.0.0","main":"index.js","dependencies":{"cyc-a":"^1.0.0"}}' \
  'module.exports = { name: "b", other: function () { return require("cyc-a").name; } };'

# ---- fixtures: a lock pinned against a later version -----------------------------------------

pkg pinned 1.0.0 \
  '{"name":"pinned","version":"1.0.0","main":"index.js"}' \
  'module.exports = function () { return "1.0.0"; };'

# ---- fixtures: a dependency that is ineligible -----------------------------------------------

marker="$work/naughty-postinstall"
pkg naughty 1.0.0 \
  "{\"name\":\"naughty\",\"version\":\"1.0.0\",\"main\":\"index.js\",\"scripts\":{\"postinstall\":\"touch $marker\"}}" \
  'module.exports = function () { return "reached"; };'
pkg holder 1.0.0 \
  '{"name":"holder","version":"1.0.0","main":"index.js","dependencies":{"naughty":"^1.0.0"}}' \
  'const n = require("naughty"); module.exports = function () { return n(); };'

# ---- 1. a transitive graph resolves and runs ------------------------------------------------

mkdir -p "$work/chain"
cat > "$work/chain/chain.js" <<'EOF'
const top = install("top@1.0.0");
return top(2);
EOF
out=$("$hel" run "$work/chain/chain.js" --registry "$registry" --store "$store")
case "$out" in
  *'"ok":true'*'"value":17'*) ;;
  *) fail "the transitive chain did not run: $out" ;;
esac
for name in top mid deep; do
  grep -q "\"name\": \"$name\"" "$work/chain/hel.lock" || fail "the lock does not list $name"
done
grep -q '"name": "mid", "version": "1.0.0"' "$work/chain/hel.lock" || fail "the lock does not pin mid"
grep -q '"dependencies": {"deep": "^1.0.0"}' "$work/chain/hel.lock" || fail "the lock does not record mid's edge"
before=$(requests)
out=$("$hel" run "$work/chain/chain.js" --registry "$registry" --store "$store")
[ "$out" = "$out" ] || fail "unreachable"
case "$out" in
  *'"value":17'*) ;;
  *) fail "the locked chain did not run again: $out" ;;
esac
[ "$(requests)" -eq "$before" ] || fail "a locked transitive run made a network request"

# ---- 2. backtracking picks a lower version when the highest conflicts -------------------------

mkdir -p "$work/backtrack"
cat > "$work/backtrack/backtrack.js" <<'EOF'
const a = install("a@^1.0.0");
const s = install("shared@^1.0.0");
return [a(), s()];
EOF
out=$("$hel" run "$work/backtrack/backtrack.js" --registry "$registry" --store "$store")
case "$out" in
  *'"ok":true'*'"value":["a10+s10","s10"]'*) ;;
  *) fail "the resolver did not backtrack to a@1.0.0/shared@1.0.0: $out" ;;
esac
grep -q '"name": "a", "version": "1.0.0"' "$work/backtrack/hel.lock" || fail "the lock did not backtrack a to 1.0.0"
grep -q '"name": "shared", "version": "1.0.0"' "$work/backtrack/hel.lock" || fail "the lock did not choose shared 1.0.0"

# Resolving the same graph in another directory and store writes the same bytes.
mkdir -p "$work/backtrack2"
cp "$work/backtrack/backtrack.js" "$work/backtrack2/backtrack.js"
out=$("$hel" run "$work/backtrack2/backtrack.js" --registry "$registry" --store "$work/store2")
case "$out" in
  *'"value":["a10+s10","s10"]'*) ;;
  *) fail "the second resolution gave a different answer: $out" ;;
esac
cmp -s "$work/backtrack/hel.lock" "$work/backtrack2/hel.lock" || fail "the same graph produced two different lockfiles"

# ---- 3. a conflicting graph is refused with the package and ranges named ---------------------

mkdir -p "$work/conflict"
cat > "$work/conflict/conflict.js" <<'EOF'
const x = install("x@1.0.0");
const y = install("y@1.0.0");
return x() + y();
EOF
if out=$("$hel" run "$work/conflict/conflict.js" --registry "$registry" --store "$store" 2>&1); then
  fail "a conflicting graph was installed: $out"
fi
case "$out" in
  *PackageError*"cannot resolve dependencies"*"shared"*) ;;
  *) fail "the conflict refusal did not name shared: $out" ;;
esac
[ ! -e "$work/conflict/hel.lock" ] || fail "a failed resolution wrote a lockfile"

# ---- 4. a dependency cycle resolves and loads lazily ------------------------------------------

mkdir -p "$work/cycle"
cat > "$work/cycle/cycle.js" <<'EOF'
const a = install("cyc-a@1.0.0");
const b = install("cyc-b@1.0.0");
return [a.other(), b.other()];
EOF
out=$("$hel" run "$work/cycle/cycle.js" --registry "$registry" --store "$store")
case "$out" in
  *'"ok":true'*'"value":["b","a"]'*) ;;
  *) fail "the dependency cycle did not run: $out" ;;
esac

# ---- 5. the lock is honoured when a newer version appears; --relock picks it up ---------------

mkdir -p "$work/pin"
cat > "$work/pin/pin.js" <<'EOF'
const p = install("pinned@^1.0.0");
return p();
EOF
out=$("$hel" run "$work/pin/pin.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":"1.0.0"'*) ;;
  *) fail "pinned did not resolve to 1.0.0: $out" ;;
esac
pkg pinned 1.1.0 \
  '{"name":"pinned","version":"1.1.0","main":"index.js"}' \
  'module.exports = function () { return "1.1.0"; };'
before=$(requests)
out=$("$hel" run "$work/pin/pin.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":"1.0.0"'*) ;;
  *) fail "the lock did not hold pinned at 1.0.0: $out" ;;
esac
[ "$(requests)" -eq "$before" ] || fail "a lock-honoured run asked the registry about a newer version"
out=$("$hel" run "$work/pin/pin.js" --registry "$registry" --store "$store" --relock)
case "$out" in
  *'"value":"1.1.0"'*) ;;
  *) fail "relock did not pick up pinned 1.1.0: $out" ;;
esac
grep -q '"name": "pinned", "version": "1.1.0"' "$work/pin/hel.lock" || fail "relock did not rewrite the lock"

# ---- 6. an ineligible transitive dependency refuses the whole install -------------------------

mkdir -p "$work/holder"
cat > "$work/holder/holder.js" <<'EOF'
const h = install("holder@1.0.0");
return h();
EOF
if out=$("$hel" run "$work/holder/holder.js" --registry "$registry" --store "$store" 2>&1); then
  fail "a graph with an ineligible dependency was installed: $out"
fi
case "$out" in
  *PackageError*"naughty@1.0.0"*"postinstall"*) ;;
  *) fail "the transitive refusal did not name naughty and its script: $out" ;;
esac
[ ! -e "$marker" ] || fail "the transitive postinstall script ran"
[ ! -e "$store/naughty" ] || fail "the ineligible transitive package was stored"
[ ! -e "$work/holder/hel.lock" ] || fail "a failed transitive install wrote a lockfile"

# ---- 7. an edited lock whose edges disagree with package.json is re-resolved ----------------

mkdir -p "$work/edited"
cat > "$work/edited/edited.js" <<'EOF'
const mid = install("mid@1.0.0");
return mid(5);
EOF
out=$("$hel" run "$work/edited/edited.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":16'*) ;;
  *) fail "mid did not resolve through deep: $out" ;;
esac
python3 - "$work/edited/hel.lock" <<'EOF'
import json, sys
path = sys.argv[1]
doc = json.load(open(path))
for p in doc["packages"]:
    if p["name"] == "mid":
        p["dependencies"] = {}
with open(path, "w") as f:
    json.dump(doc, f)
    f.write("\n")
EOF
out=$("$hel" run "$work/edited/edited.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":16'*) ;;
  *) fail "an edited lock with wrong edges was not re-resolved: $out" ;;
esac
grep -q '"dependencies": {"deep": "^1.0.0"}' "$work/edited/hel.lock" || fail "re-resolution did not restore mid's edge in the lock"

printf 'dependencies ok\n'
