#!/bin/sh
# The install check: a clean project installs hel from the catalog, builds a
# program against the installed runtime and runs it. Set LOKI_CATALOG to check
# another catalog (a mirror, or a local fixture).
set -eu
loki=${LOKI:-loki}
catalog=${LOKI_CATALOG:-https://raw.githubusercontent.com/Unanimous-Inc/packages/main/index.tdm}
work=$(mktemp -d "${TMPDIR:-/tmp}/hel-install-check.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"

cat > package.tdm <<EOF
name     = "check"
version  = "0.1.0"
compiler = "4.12.0"
loki     = "loki.toon"
EOF

cat > loki.toon <<EOF
entry: src/main.tdm
deps: []
catalog: $catalog
targets[1]:
  - name: check
    kind: binary
    sources[1]: src/main.tdm
    roots[1]: src
EOF

mkdir src
cat > src/main.tdm <<'EOF'
import { make, execute } from "hel";

const r = execute(make(new Map()), "return [1, 2, 3].map(n => n * 2);");
println(String(r.get("value")));
EOF

"$loki" add hel
"$loki" install
"$loki" verify
"$loki" build
./build/dev/check/check/src-main.bin
