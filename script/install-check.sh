#!/bin/sh
# The install check: a clean project installs hel from the catalog, and the
# module shim a bare `import ... from "hel"` resolves to is in place. Set
# LOKI_CATALOG to check another catalog (a mirror, or a local fixture).
set -eu
loki=${LOKI:-loki}
catalog=${LOKI_CATALOG:-https://raw.githubusercontent.com/Unanimous-Inc/packages/main/index.tdm}
work=$(mktemp -d "${TMPDIR:-/tmp}/hel-install-check.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"

cat > package.tdm <<'EOF'
name     = "check"
version  = "0.1.0"
compiler = "4.12.0"
loki     = "loki.toon"
EOF

printf 'entry: src/main.tdm\ndeps: []\ncatalog: %s\n' "$catalog" > loki.toon

mkdir src
cat > src/main.tdm <<'EOF'
import { make, execute } from "hel";

const r = execute(make(new Map()), "return [1, 2, 3].map(n => n * 2);");
println(String(r.get("value")));
EOF

"$loki" add hel
"$loki" install
"$loki" verify
"$loki" list
cat .loki/lib/hel/package.tdm
