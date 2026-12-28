#!/bin/sh
# Installing packages: a pure package is resolved from the catalog, pinned in hel.lock, stored
# under name/version/sha512, and its code runs confined in the sandbox. A local HTTP server stands
# in for the registry; the lock proof is that a later run asks it for nothing, and the offline
# proof is that a cached run works with the server stopped.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
hel="${HEL:-$here/bin/hel}"
work=$(mktemp -d "${TMPDIR:-/tmp}/hel-packages-XXXXXX")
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

packument_count() {
  grep -c "GET /$1 " "$log" 2>/dev/null || true
}

# ---- fixtures ---------------------------------------------------------------------------------

mkdir -p "$src/hello-pkg"
cat > "$src/hello-pkg/package.json" <<'EOF'
{"name":"hello-pkg","version":"1.0.0","main":"index.js"}
EOF
cat > "$src/hello-pkg/index.js" <<'EOF'
module.exports = function greet(who) { return "hello " + who; };
EOF
publish hello-pkg 1.0.0

mkdir -p "$src/hello-pkg"
cat > "$src/hello-pkg/package.json" <<'EOF'
{"name":"hello-pkg","version":"1.2.0","main":"index.js"}
EOF
cat > "$src/hello-pkg/index.js" <<'EOF'
module.exports = function greet(who) { return "hello " + who + "!"; };
EOF
publish hello-pkg 1.2.0

mkdir -p "$src/hello-pkg"
cat > "$src/hello-pkg/package.json" <<'EOF'
{"name":"hello-pkg","version":"1.3.0","main":"index.js"}
EOF
cat > "$src/hello-pkg/index.js" <<'EOF'
module.exports = function greet(who) { return "hello " + who + "!!!"; };
EOF

mkdir -p "$src/ts-written-pkg"
cat > "$src/ts-written-pkg/package.json" <<'EOF'
{"name":"ts-written-pkg","version":"1.0.0","main":"index.js","types":"index.d.ts"}
EOF
cat > "$src/ts-written-pkg/index.d.ts" <<'EOF'
export declare function twice(n: number): number;
EOF
cat > "$src/ts-written-pkg/index.js" <<'EOF'
module.exports = function twice(n) { return n * 2; };
EOF
publish ts-written-pkg 1.0.0

# Every ambient door a package could reach for at run time. Each attempt must be refused by the
# sandbox itself; the module returns what happened to each one.
mkdir -p "$src/doors-pkg"
cat > "$src/doors-pkg/package.json" <<'EOF'
{"name":"doors-pkg","version":"1.0.0","main":"index.js"}
EOF
cat > "$src/doors-pkg/index.js" <<'EOF'
const results = [];
try { const v = fetch("https://example.com/"); results.push("fetch=reached:" + typeof v); } catch (e) { results.push("fetch=" + e.name + ":" + e.message); }
try { const v = require("fs"); results.push("require=reached:" + typeof v); } catch (e) { results.push("require=" + e.name + ":" + e.message); }
try { const v = fs.readFileSync("/etc/passwd"); results.push("fs=reached:" + typeof v); } catch (e) { results.push("fs=" + e.name + ":" + e.message); }
try { const v = process.env.HEL_SECRET; results.push("process=reached:" + typeof v); } catch (e) { results.push("process=" + e.name + ":" + e.message); }
try { const v = child_process.spawn("sh"); results.push("child_process=reached:" + typeof v); } catch (e) { results.push("child_process=" + e.name + ":" + e.message); }
try { const v = env.get("HEL_SECRET"); results.push("env=reached:" + typeof v); } catch (e) { results.push("env=" + e.name + ":" + e.message); }
try { const v = setTimeout(function () {}, 1); results.push("setTimeout=reached:" + typeof v); } catch (e) { results.push("setTimeout=" + e.name + ":" + e.message); }
try { const v = new WebSocket("ws://example.com/"); results.push("WebSocket=reached:" + typeof v); } catch (e) { results.push("WebSocket=" + e.name + ":" + e.message); }
try { const v = new XMLHttpRequest(); results.push("XMLHttpRequest=reached:" + typeof v); } catch (e) { results.push("XMLHttpRequest=" + e.name + ":" + e.message); }
try { const v = globalThis.process.env.HEL_SECRET; results.push("globalThis.process=reached:" + typeof v); } catch (e) { results.push("globalThis.process=" + e.name + ":" + e.message); }
try { const v = globalThis.fetch("https://example.com/"); results.push("globalThis.fetch=reached:" + typeof v); } catch (e) { results.push("globalThis.fetch=" + e.name + ":" + e.message); }
try { const v = globalThis.fs.readFileSync("/etc/passwd"); results.push("globalThis.fs=reached:" + typeof v); } catch (e) { results.push("globalThis.fs=" + e.name + ":" + e.message); }
module.exports = results;
EOF
publish doors-pkg 1.0.0

marker="$work/postinstall-ran"
mkdir -p "$src/postinstall-pkg"
cat > "$src/postinstall-pkg/package.json" <<EOF
{"name":"postinstall-pkg","version":"1.0.0","main":"index.js","scripts":{"postinstall":"touch $marker"}}
EOF
cat > "$src/postinstall-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF
publish postinstall-pkg 1.0.0

mkdir -p "$src/native-pkg"
cat > "$src/native-pkg/package.json" <<'EOF'
{"name":"native-pkg","version":"1.0.0","main":"index.js"}
EOF
cat > "$src/native-pkg/binding.gyp" <<'EOF'
{"targets": []}
EOF
printf '\177ELF' > "$src/native-pkg/addon.node"
cat > "$src/native-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF
publish native-pkg 1.0.0

mkdir -p "$src/optional-pkg"
cat > "$src/optional-pkg/package.json" <<'EOF'
{"name":"optional-pkg","version":"1.0.0","main":"index.js","optionalDependencies":{"hello-pkg":"^1.0.0"}}
EOF
cat > "$src/optional-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF
publish optional-pkg 1.0.0

mkdir -p "$src/ts-source-pkg"
cat > "$src/ts-source-pkg/package.json" <<'EOF'
{"name":"ts-source-pkg","version":"1.0.0","main":"index.ts"}
EOF
cat > "$src/ts-source-pkg/index.ts" <<'EOF'
export function twice(n: number): number { return n * 2; }
EOF
publish ts-source-pkg 1.0.0

mkdir -p "$src/bad-integrity-pkg"
cat > "$src/bad-integrity-pkg/package.json" <<'EOF'
{"name":"bad-integrity-pkg","version":"1.0.0","main":"index.js"}
EOF
cat > "$src/bad-integrity-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF
python3 "$here/tests/publish.py" "$reg" "$src" bad-integrity-pkg 1.0.0 "$registry" wrong >/dev/null

# ---- 1. hel install resolves, locks and stores the package ------------------------------------

out=$("$hel" install hello-pkg@1.0.0 --registry "$registry" --store "$store" --lock "$work/hello.lock")
case "$out" in
  *'"ok":true'*'"name":"hello-pkg"'*'"version":"1.0.0"'*'"cached":false'*'"lock_written":true'*) ;;
  *) fail "install did not resolve hello-pkg: $out" ;;
esac
[ -f "$work/hello.lock" ] || fail "install did not write the lockfile"
grep -q '"name": "hello-pkg"' "$work/hello.lock" || fail "the lockfile does not name hello-pkg"
grep -q '"version": "1.0.0"' "$work/hello.lock" || fail "the lockfile does not pin the version"
grep -q '"integrity": "sha512-' "$work/hello.lock" || fail "the lockfile does not carry the sha512 integrity"

entry_path=$(find "$store/hello-pkg/1.0.0" -name entry.js | head -1)
[ -n "$entry_path" ] || fail "the shared store has no hello-pkg/1.0.0/<sha512>/entry.js"
case "$entry_path" in
  *"/1.0.0/sha512-"*) ;;
  *) fail "the store is not keyed by name/version/sha512: $entry_path" ;;
esac
[ "$(packument_count hello-pkg)" -eq 1 ] || fail "expected one packument fetch after install, got $(packument_count hello-pkg)"

# A second install against the same lock is honoured and asks the registry for nothing.
before=$(requests)
out=$("$hel" install hello-pkg@1.0.0 --registry "$registry" --store "$store" --lock "$work/hello.lock")
case "$out" in
  *'"cached":true'*) ;;
  *) fail "the second install did not hit the store: $out" ;;
esac
case "$out" in
  *'"lock_honoured":true'*) ;;
  *) fail "the second install did not honour the lock: $out" ;;
esac
case "$out" in
  *'"lock_written":false'*) ;;
  *) fail "a lock-honoured install rewrote the lock: $out" ;;
esac
[ "$(requests)" -eq "$before" ] || fail "a lock-honoured install made a network request"

# ---- 2. a script writes a lock beside itself and later runs ask for nothing -------------------

mkdir -p "$work/app"
cat > "$work/app/hello.js" <<'EOF'
const greet = install("hello-pkg@1.0.0");
return greet("hel");
EOF
out=$("$hel" run "$work/app/hello.js" --registry "$registry" --store "$store")
case "$out" in
  *'"ok":true'*'"value":"hello hel"'*) ;;
  *) fail "hello-pkg did not answer: $out" ;;
esac
[ -f "$work/app/hel.lock" ] || fail "run did not write hel.lock beside the script"
before=$(requests)
out=$("$hel" run "$work/app/hello.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":"hello hel"'*) ;;
  *) fail "second run did not answer: $out" ;;
esac
[ "$(requests)" -eq "$before" ] || fail "a locked run made a network request"

# ---- 3. a tampered store entry is refetched from the locked tarball, never served -----------

printf 'module.exports = function () { return "tampered"; };\n' > "$entry_path"
pack_before=$(packument_count hello-pkg)
requests_before=$(requests)
out=$("$hel" run "$work/app/hello.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":"hello hel"'*) ;;
  *) fail "a tampered store entry was served instead of refetched: $out" ;;
esac
[ "$(packument_count hello-pkg)" -eq "$pack_before" ] || fail "a lock-honoured refetch asked for the packument"
[ "$(requests)" -gt "$requests_before" ] || fail "a tampered store entry was not refetched"
grep -q 'function greet' "$entry_path" || fail "the store entry was not rewritten after the refetch"

# ---- 4. a range resolves to the highest satisfying version, then the lock pins it ------------

publish hello-pkg 1.3.0
mkdir -p "$work/range"
cat > "$work/range/range.js" <<'EOF'
const greet = install("hello-pkg@^1.0.0");
return greet("hel");
EOF
out=$("$hel" run "$work/range/range.js" --registry "$registry" --store "$store")
case "$out" in
  *'"value":"hello hel!!!"'*) ;;
  *) fail "the range did not resolve to 1.3.0: $out" ;;
esac
grep -q '"version": "1.3.0"' "$work/range/hel.lock" || fail "the lockfile did not pin 1.3.0"

# ---- 5. a TypeScript-written package shipping JavaScript installs and runs --------------------

cat > "$work/ts.js" <<'EOF'
const twice = install("ts-written-pkg@1.0.0");
return twice(21);
EOF
out=$("$hel" run "$work/ts.js" --registry "$registry" --store "$store")
case "$out" in
  *'"ok":true'*'"value":42'*) ;;
  *) fail "the TypeScript-written, JavaScript-shipping package did not run: $out" ;;
esac

# ---- 6. the package cannot reach the host, network, a process or the environment -------------

cat > "$work/doors.js" <<'EOF'
const doors = install("doors-pkg@1.0.0");
return doors;
EOF
out=$(HEL_SECRET=hel-secret-value "$hel" run "$work/doors.js" --registry "$registry" --store "$store")
printf '%s' "$out" | python3 -c '
import json, sys
r = json.load(sys.stdin)
assert r.get("ok") is True, r
doors = r["value"]
assert len(doors) >= 12, doors
for d in doors:
    assert "=reached" not in d, d
    assert ("ReferenceError" in d) or ("TypeError" in d), d
print("doors refused:", len(doors))
' || fail "a package reached a door it must not reach: $out"
case "$out" in
  *hel-secret-value*) fail "the environment leaked into the package: $out" ;;
esac

# ---- 7. ineligible packages are refused by name, never stored, and their code never runs ------

check_refused() {
  spec=$1
  want=$2
  dir="$work/refuse-$(echo "$spec" | sed 's/@.*//; s/[^a-z0-9-]/_/g')"
  mkdir -p "$dir"
  printf 'const p = install("%s"); return p();\n' "$spec" > "$dir/refuse.js"
  if out=$("$hel" run "$dir/refuse.js" --registry "$registry" --store "$store" 2>&1); then
    fail "$spec was installed: $out"
  fi
  case "$out" in
    *PackageError*"$want"*) ;;
    *) fail "the refusal for $spec did not name $want: $out" ;;
  esac
  if [ -e "$store/$(echo "$spec" | sed 's/@.*//')" ]; then
    fail "the ineligible package $spec was stored"
  fi
}

check_refused postinstall-pkg@1.0.0 "postinstall"
[ ! -e "$marker" ] || fail "the postinstall script ran"
check_refused native-pkg@1.0.0 "native addon"
check_refused optional-pkg@1.0.0 "optionalDependencies"
check_refused ts-source-pkg@1.0.0 "TypeScript source"

# A bad integrity hash fails before anything is stored or locked.
mkdir -p "$work/badint"
printf 'const p = install("bad-integrity-pkg@1.0.0"); return p();\n' > "$work/badint/badint.js"
if out=$("$hel" run "$work/badint/badint.js" --registry "$registry" --store "$store" 2>&1); then
  fail "a tarball that failed its integrity check was installed: $out"
fi
case "$out" in
  *PackageError*"integrity mismatch"*) ;;
  *) fail "the integrity refusal did not say so: $out" ;;
esac
[ ! -e "$store/bad-integrity-pkg" ] || fail "a package with a mismatched hash was stored"
[ ! -e "$work/badint/hel.lock" ] || fail "a failed install wrote a lockfile"

# ---- 8. offline: the lock and the store still answer with the registry gone -------------------

kill "$server_pid" 2>/dev/null || true
wait "$server_pid" 2>/dev/null || true
server_pid=""

out=$("$hel" run "$work/app/hello.js" --registry "$registry" --store "$store" --offline)
case "$out" in
  *'"value":"hello hel"'*) ;;
  *) fail "the locked package did not run offline: $out" ;;
esac

mkdir -p "$work/miss"
printf 'const x = install("ts-written-pkg@1.0.0"); return x(4);\n' > "$work/miss/miss.js"
rm -rf "$store/ts-written-pkg"
if out=$("$hel" run "$work/miss/miss.js" --registry "$registry" --store "$store" --offline 2>&1); then
  fail "an offline cache miss was installed: $out"
fi
case "$out" in
  *"offline"*) ;;
  *) fail "the offline miss did not say so: $out" ;;
esac

printf 'packages ok\n'
