#!/bin/sh
# Run the vendored test262 subset one directory at a time and print the table as markdown.
# One directory per run keeps a slow area from stalling the rest and keeps the output short enough
# to read. Needs bin/hel and a vendored test262/cases (see script/test262.sh).
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
work=${TEST262_OUT:-$here/test262/.run}
mkdir -p "$work"
rm -f "$work"/*.part
python3 - "$here" <<'PY' > "$work/dirs.txt"
import re, sys, os
here = sys.argv[1]
src = open(os.path.join(here, 'script', 'vendor_test262.py')).read()
m = re.search(r'DIRECTORIES = \[(.*?)\]', src, re.S)
for d in re.findall(r'"([^"]+)"', m.group(1)):
    if os.path.isdir(os.path.join(here, 'test262', 'cases', d)):
        print(d)
PY
while read -r dir; do
  safe=$(printf '%s' "$dir" | tr '/' '_')
  timeout "${TEST262_TIMEOUT:-180}" "$here/bin/hel" test262 "$here/test262/cases/$dir" > "$work/$safe.part" 2>&1 || true
done < "$work/dirs.txt"
python3 - "$work" <<'PY'
import glob, sys, os
work = sys.argv[1]
rows = {}
missing = []
for path in sorted(glob.glob(os.path.join(work, '*.part'))):
    lines = open(path).read().splitlines()
    total = [l for l in lines if l.startswith('total ')]
    name = os.path.basename(path)[:-5].replace('_', '/')
    if not total:
        missing.append(name)
        continue
    parts = total[0].split()
    rows[name] = (int(parts[1]), int(parts[3]))
groups = {}
for k, (p, t) in rows.items():
    parts = k.split('/')
    g = '/'.join(parts[:2]) if len(parts) > 1 else k
    gp, gt = groups.get(g, (0, 0))
    groups[g] = (gp + p, gt + t)
print('| area | pass | total | share |')
print('|---|---:|---:|---:|')
tp = tt = 0
for g in sorted(groups):
    p, t = groups[g]
    tp += p
    tt += t
    print('| %s | %d | %d | %.1f%% |' % (g, p, t, 100.0 * p / t if t else 0))
print('| **total** | **%d** | **%d** | **%.1f%%** |' % (tp, tt, 100.0 * tp / tt if tt else 0))
if missing:
    print()
    print('Not measured (timed out or crashed): ' + ', '.join(sorted(missing)))
PY
