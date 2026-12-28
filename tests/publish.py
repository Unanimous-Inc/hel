"""Pack one fixture directory as an npm-shaped tarball and add its version to the packument.

usage: publish.py <registry_dir> <source_root> <name> <version> <base_url> [wrong]
"""
import base64
import hashlib
import json
import os
import sys
import tarfile

reg, src_root, name, version, base_url = sys.argv[1:6]
wrong = len(sys.argv) > 6 and sys.argv[6] == "wrong"

src = os.path.join(src_root, name)
with open(os.path.join(src, "package.json")) as f:
    pkg = json.load(f)

tarballs = os.path.join(reg, "tarballs")
packs = os.path.join(reg, "packs")
os.makedirs(tarballs, exist_ok=True)
os.makedirs(packs, exist_ok=True)
tgz = os.path.join(tarballs, f"{name}-{version}.tgz")
with tarfile.open(tgz, "w:gz") as tar:
    tar.add(src, arcname="package")
with open(tgz, "rb") as f:
    data = f.read()

if wrong:
    integrity = "sha512-" + base64.b64encode(hashlib.sha512(b"not the tarball").digest()).decode()
else:
    integrity = "sha512-" + base64.b64encode(hashlib.sha512(data).digest()).decode()

pack_path = os.path.join(packs, name + ".json")
doc = {"name": name, "versions": {}}
if os.path.exists(pack_path):
    with open(pack_path) as f:
        doc = json.load(f)
doc["name"] = name
doc.setdefault("versions", {})[version] = {
    "name": name,
    "version": version,
    "dependencies": pkg.get("dependencies", {}),
    "dist": {
        "tarball": f"{base_url}/{name}/-/{name}-{version}.tgz",
        "integrity": integrity,
    },
}
with open(pack_path, "w") as f:
    json.dump(doc, f, indent=2, sort_keys=True)
    f.write("\n")
print(integrity)
