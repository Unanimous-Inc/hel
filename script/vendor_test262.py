#!/usr/bin/env python3
"""Vendor the test262 files hel runs.

Copies the selected directories out of a tc39/test262 checkout into test262/cases, leaving out every
file whose frontmatter asks for something this runtime does not have: a module, an async test, a
harness include beyond the prelude, a language feature outside the subset, or a construct the
reference itself calls a boundary. Every exclusion is counted and named in test262/VENDORED, so the
table the runner prints is read against a known denominator.

    python3 script/vendor_test262.py ~/.capy/work/hel/t262/test262-<sha>

The selection is a starting point, not a ceiling: add a directory to DIRECTORIES, re-vendor, and the
runner's table grows or names what broke.
"""

import collections
import os
import re
import shutil
import sys

REVISION = "250f204f23a9249ff204be2baec29600faae7b75"

DIRECTORIES = [
    "language/expressions/addition",
    "language/expressions/subtraction",
    "language/expressions/multiplication",
    "language/expressions/division",
    "language/expressions/remainder",
    "language/expressions/unary-minus",
    "language/expressions/unary-plus",
    "language/expressions/logical-and",
    "language/expressions/logical-or",
    "language/expressions/logical-not",
    "language/expressions/typeof",
    "language/expressions/does-not-equals",
    "language/expressions/equals",
    "language/expressions/strict-does-not-equals",
    "language/expressions/strict-equals",
    "language/expressions/conditional",
    "language/statements/if",
    "language/statements/while",
    "language/statements/do-while",
    "language/statements/for",
    "language/statements/block",
    "language/statements/try",
    "language/statements/throw",
    "language/statements/return",
    "language/statements/break",
    "language/statements/continue",
    "built-ins/Array/prototype/push",
    "built-ins/Array/prototype/pop",
    "built-ins/Array/prototype/join",
    "built-ins/Array/prototype/slice",
    "built-ins/Array/prototype/indexOf",
    "built-ins/Array/prototype/forEach",
    "built-ins/Array/prototype/map",
    "built-ins/Array/prototype/filter",
    "built-ins/Array/prototype/reduce",
    "built-ins/Array/prototype/reverse",
    "built-ins/Array/prototype/concat",
    "built-ins/Array/isArray",
    "built-ins/String/prototype/charAt",
    "built-ins/String/prototype/charCodeAt",
    "built-ins/String/prototype/indexOf",
    "built-ins/String/prototype/slice",
    "built-ins/String/prototype/toUpperCase",
    "built-ins/String/prototype/toLowerCase",
    "built-ins/String/prototype/trim",
    "built-ins/String/prototype/split",
    "built-ins/String/prototype/repeat",
    "built-ins/String/fromCharCode",
    "built-ins/Math/abs",
    "built-ins/Math/floor",
    "built-ins/Math/ceil",
    "built-ins/Math/max",
    "built-ins/Math/min",
    "built-ins/Math/pow",
    "built-ins/Math/round",
    "built-ins/Math/sqrt",
    "built-ins/Math/trunc",
    "built-ins/Object/keys",
    "built-ins/Object/is",
    "built-ins/Object/assign",
    "built-ins/Object/entries",
    "built-ins/Object/values",
]

ALLOWED_FLAGS = {"onlyStrict"}
ALLOWED_FEATURES = {
    "let", "const", "arrow-function", "computed-property-names", "optional-chaining",
    "nullish-coalescing", "default-parameters", "array-spread", "spread-parameters",
    "exponentiation", "template", "destructuring-binding", "default-parameters",
}
ALLOWED_INCLUDES = set()

BOUNDARY = re.compile(
    r"\beval\s*\(|\bwith\s*\(|\bProxy\b|\bReflect\b|\bSymbol\b|\bWeakRef\b|"
    r"\bFinalizationRegistry\b|\bSharedArrayBuffer\b|\bBigInt\b|\bclass\b|\bnew\s+target\b|"
    r"__proto__|\bObject\.setPrototypeOf\b|\bTemporal\b|\bRegExp\b|/[gimsuy]*\.(test|exec)\b"
)

# Frontmatter fields hel judges tests by; the rest of a file's metadata is not read.
LIST_FIELDS = ("flags", "features", "includes")


def frontmatter(text):
    start = text.find("/*---")
    if start < 0:
        return {}, text
    end = text.find("---*/", start)
    if end < 0:
        return {}, text
    block = text[start + 5:end]
    body = text[end + 5:]
    meta = {}
    field = None
    for line in block.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("-"):
            if field and stripped.startswith("- "):
                meta.setdefault(field, []).append(stripped[2:].strip())
            continue
        if ":" in stripped:
            key, _, value = stripped.partition(":")
            field = key.strip()
            value = value.strip()
            if field in LIST_FIELDS:
                meta[field] = []
                if value:
                    for item in value.strip("[]").split(","):
                        item = item.strip()
                        if item:
                            meta[field].append(item)
            elif field in ("negative",):
                meta[field] = {}
            elif field in ("phase", "type") and "negative" in meta:
                meta["negative"][field] = value
    return meta, body


def main():
    if len(sys.argv) != 2:
        print(__doc__.strip())
        return 2
    checkout = sys.argv[1]
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(here, "test262", "cases")
    if os.path.isdir(out):
        shutil.rmtree(out)
    os.makedirs(out, exist_ok=True)

    kept = 0
    excluded = collections.Counter()
    missing = []
    for directory in DIRECTORIES:
        source_root = os.path.join(checkout, "test", directory)
        if not os.path.isdir(source_root):
            missing.append(directory)
            continue
        for base, _, files in os.walk(source_root):
            for name in sorted(files):
                if not name.endswith(".js") or name.endswith("_FIXTURE.js"):
                    continue
                full = os.path.join(base, name)
                with open(full, "r", encoding="utf-8", errors="replace") as handle:
                    text = handle.read()
                meta, body = frontmatter(text)
                reason = None
                for flag in meta.get("flags", []):
                    if flag not in ALLOWED_FLAGS:
                        reason = "flag " + flag
                        break
                if reason is None:
                    for feature in meta.get("features", []):
                        if feature not in ALLOWED_FEATURES:
                            reason = "feature " + feature
                            break
                if reason is None:
                    for include in meta.get("includes", []):
                        if include not in ALLOWED_INCLUDES:
                            reason = "include " + include
                            break
                if reason is None and BOUNDARY.search(body):
                    reason = "boundary"
                if reason:
                    excluded[reason] += 1
                    continue
                relative = os.path.relpath(full, os.path.join(checkout, "test"))
                target = os.path.join(out, relative)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with open(target, "w", encoding="utf-8") as handle:
                    handle.write(text)
                kept += 1

    total = kept + sum(excluded.values())
    lines = [
        "hel: test262 %s" % REVISION,
        "kept %d of %d files from %d directories" % (kept, total, len(DIRECTORIES)),
        "",
        "excluded, by reason:",
    ]
    for reason, count in sorted(excluded.items(), key=lambda item: (-item[1], item[0])):
        lines.append("  %6d  %s" % (count, reason))
    if missing:
        lines.append("")
        lines.append("missing directories:")
        for directory in missing:
            lines.append("  " + directory)
    with open(os.path.join(here, "test262", "VENDORED"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
