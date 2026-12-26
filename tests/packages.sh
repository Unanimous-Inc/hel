#!/bin/sh
# Installing packages: a pure package is fetched once, cached under name/version/integrity, and
# refuses to write, spawn, read the environment, or reach the network from inside the sandbox.
# A local HTTP server stands in for the registry; the cache proof is that a later run works with
# the server stopped.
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
cache="$work/cache"
src="$work/src"
log="$work/requests.log"
port_file="$work/port"
mkdir -p "$reg" "$cache" "$src"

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

integrity_of() {
  python3 -c 'import hashlib,base64,sys; print("sha512-" + base64.b64encode(hashlib.sha512(open(sys.argv[1], "rb").read()).digest()).decode())' "$1"
}

# tar the checked-out source directory for a package and write its registry metadata with the real
# sha512 of that tarball.
publish() {
  name=$1
  version=$2
  mkdir -p "$reg/$name/-"
  tgz="$reg/$name/-/$name-$version.tgz"
  tar -C "$src" -czf "$tgz" "$name"
  integ=$(integrity_of "$tgz")
  mkdir -p "$reg/$name"
  printf '{"name":"%s","version":"%s","dist":{"tarball":"%s/%s/-/%s-%s.tgz","integrity":"%s"}}\n' \
    "$name" "$version" "$registry" "$name" "$name" "$version" "$integ" > "$reg/$name/$version"
}

publish_wrong_integrity() {
  name=$1
  version=$2
  mkdir -p "$reg/$name/-"
  tgz="$reg/$name/-/$name-$version.tgz"
  tar -C "$src" -czf "$tgz" "$name"
  mkdir -p "$reg/$name"
  printf '{"name":"%s","version":"%s","dist":{"tarball":"%s/%s/-/%s-%s.tgz","integrity":"sha512-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="}}\n' \
    "$name" "$version" "$registry" "$name" "$name" "$version" > "$reg/$name/$version"
}

# ---- fixtures ---------------------------------------------------------------------------------

mkdir -p "$src/hello-pkg"
cat > "$src/hello-pkg/package.json" <<'EOF'
{"name":"hello-pkg","version":"1.0.0","main":"index.js"}
EOF
cat > "$src/hello-pkg/index.js" <<'EOF'
module.exports = function greet(who) { return "hello " + who; };
EOF

# A package written in TypeScript and published with its compiled JavaScript entry (the normal npm
# shape): main is index.js, the .d.ts is ignored.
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

marker="$work/postinstall-ran"
mkdir -p "$src/postinstall-pkg"
cat > "$src/postinstall-pkg/package.json" <<EOF
{"name":"postinstall-pkg","version":"1.0.0","main":"index.js","scripts":{"postinstall":"touch $marker"}}
EOF
cat > "$src/postinstall-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF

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

mkdir -p "$src/dep-pkg"
cat > "$src/dep-pkg/package.json" <<'EOF'
{"name":"dep-pkg","version":"1.0.0","main":"index.js","dependencies":{"hello-pkg":"1.0.0"}}
EOF
cat > "$src/dep-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF

mkdir -p "$src/ts-source-pkg"
cat > "$src/ts-source-pkg/package.json" <<'EOF'
{"name":"ts-source-pkg","version":"1.0.0","main":"index.ts"}
EOF
cat > "$src/ts-source-pkg/index.ts" <<'EOF'
export function twice(n: number): number { return n * 2; }
EOF

mkdir -p "$src/bad-integrity-pkg"
cat > "$src/bad-integrity-pkg/package.json" <<'EOF'
{"name":"bad-integrity-pkg","version":"1.0.0","main":"index.js"}
EOF
cat > "$src/bad-integrity-pkg/index.js" <<'EOF'
module.exports = function () { return "reached"; };
EOF

publish hello-pkg 1.0.0
publish ts-written-pkg 1.0.0
publish doors-pkg 1.0.0
publish postinstall-pkg 1.0.0
publish native-pkg 1.0.0
publish dep-pkg 1.0.0
publish ts-source-pkg 1.0.0
publish_wrong_integrity bad-integrity-pkg 1.0.0

# ---- 1. hel install fetches once and reports the key ------------------------------------------

out=$("$hel" install hello-pkg@1.0.0 --registry "$registry" --cache "$cache")
case "$out" in
  *'"ok":true'*'"name":"hello-pkg"'*'"version":"1.0.0"'*'"cached":false'*) ;;
  *) fail "install did not fetch hello-pkg: $out" ;;
esac
case "$out" in
  *'"integrity":"sha512-'*) ;;
  *) fail "install did not report the integrity hash: $out" ;;
esac

fetches() {
  grep -c '/hello-pkg/-/hello-pkg-1.0.0.tgz' "$log" 2>/dev/null || true
}
[ "$(fetches)" -eq 1 ] || fail "expected one tarball fetch after install, got $(fetches)"

key=$(cat "$cache/hello-pkg/1.0.0/current")
case "$key" in
  sha512-*) ;;
  *) fail "cache key is not the integrity hash: $key" ;;
esac
[ -f "$cache/hello-pkg/1.0.0/$key/entry.js" ] || fail "the cache has no entry at name/version/integrity"
grep -q 'hello-pkg@1.0.0' "$cache/hello-pkg/1.0.0/$key/meta.json" || fail "cache metadata does not name the package"

# ---- 2. a script calls install once, then the cache answers -----------------------------------

cat > "$work/hello.js" <<'EOF'
const greet = install("hello-pkg@1.0.0");
return greet("hel");
EOF
out=$("$hel" run "$work/hello.js" --registry "$registry" --cache "$cache")
case "$out" in
  *'"ok":true'*'"value":"hello hel"'*) ;;
  *) fail "hello-pkg did not answer: $out" ;;
esac
[ "$(fetches)" -eq 1 ] || fail "a cache hit fetched the tarball again: $(fetches) fetches"

out=$("$hel" run "$work/hello.js" --registry "$registry" --cache "$cache")
case "$out" in
  *'"value":"hello hel"'*) ;;
  *) fail "second cached run did not answer: $out" ;;
esac
[ "$(fetches)" -eq 1 ] || fail "the second run fetched the tarball again: $(fetches) fetches"

# A package written in TypeScript but shipping its compiled JavaScript entry installs and runs.
cat > "$work/ts.js" <<'EOF'
const twice = install("ts-written-pkg@1.0.0");
return twice(21);
EOF
out=$("$hel" run "$work/ts.js" --registry "$registry" --cache "$cache")
case "$out" in
  *'"ok":true'*'"value":42'*) ;;
  *) fail "the TypeScript-written, JavaScript-shipping package did not run: $out" ;;
esac

# ---- 3. a tampered cache entry is a miss, not a quiet wrong answer ----------------------------

printf 'module.exports = function () { return "tampered"; };\n' > "$cache/hello-pkg/1.0.0/$key/entry.js"
out=$("$hel" run "$work/hello.js" --registry "$registry" --cache "$cache")
case "$out" in
  *'"value":"hello hel"'*) ;;
  *) fail "a tampered cache entry was served instead of refetched: $out" ;;
esac
[ "$(fetches)" -eq 2 ] || fail "a corrupted cache entry did not refetch: $(fetches) fetches"

# ---- 4. the package cannot reach the host, the network, a process or the environment ----------

cat > "$work/doors.js" <<'EOF'
const doors = install("doors-pkg@1.0.0");
return doors;
EOF
out=$(HEL_SECRET=hel-secret-value "$hel" run "$work/doors.js" --registry "$registry" --cache "$cache")
printf '%s' "$out" | python3 -c '
import json, sys
r = json.load(sys.stdin)
assert r.get("ok") is True, r
doors = r["value"]
assert len(doors) >= 10, doors
for d in doors:
    assert "=reached" not in d, d
    assert ("ReferenceError" in d) or ("TypeError" in d), d
print("doors refused:", len(doors))
' || fail "a package reached a door it must not reach: $out"
case "$out" in
  *hel-secret-value*) fail "the environment leaked into the package: $out" ;;
esac

# ---- 5. ineligible packages are refused by name, never cached, and their code never runs ------

check_refused() {
  spec=$1
  want=$2
  printf 'const p = install("%s"); return p();\n' "$spec" > "$work/refuse.js"
  if out=$("$hel" run "$work/refuse.js" --registry "$registry" --cache "$cache" 2>&1); then
    fail "$spec was installed: $out"
  fi
  case "$out" in
    *PackageError*"$want"*) ;;
    *) fail "the refusal for $spec did not name $want: $out" ;;
  esac
  if [ -e "$cache/$(echo "$spec" | sed 's/@.*//')" ]; then
    fail "the ineligible package $spec was cached"
  fi
}

check_refused postinstall-pkg@1.0.0 "postinstall"
[ ! -e "$marker" ] || fail "the postinstall script ran"
check_refused native-pkg@1.0.0 "native addon"
check_refused dep-pkg@1.0.0 "dependencies"
check_refused ts-source-pkg@1.0.0 "TypeScript source"

# A bad integrity hash fails before anything is cached.
printf 'const p = install("bad-integrity-pkg@1.0.0"); return p();\n' > "$work/badint.js"
if out=$("$hel" run "$work/badint.js" --registry "$registry" --cache "$cache" 2>&1); then
  fail "a tarball that failed its integrity check was installed: $out"
fi
case "$out" in
  *PackageError*"integrity mismatch"*) ;;
  *) fail "the integrity refusal did not say so: $out" ;;
esac
[ ! -e "$cache/bad-integrity-pkg" ] || fail "a package with a mismatched hash was cached"

# ---- 6. offline: with the registry gone, the cache still answers ------------------------------

kill "$server_pid" 2>/dev/null || true
wait "$server_pid" 2>/dev/null || true
server_pid=""

out=$("$hel" run "$work/hello.js" --registry "$registry" --cache "$cache" --offline)
case "$out" in
  *'"value":"hello hel"'*) ;;
  *) fail "the cached package did not run offline: $out" ;;
esac

printf 'const x = install("ts-written-pkg@1.0.0"); return x(4);\n' > "$work/miss.js"
rm -rf "$cache/ts-written-pkg"
if out=$("$hel" run "$work/miss.js" --registry "$registry" --cache "$cache" --offline 2>&1); then
  fail "an offline cache miss was installed: $out"
fi
case "$out" in
  *"offline"*) ;;
  *) fail "the offline miss did not say so: $out" ;;
esac

printf 'packages ok\n'
