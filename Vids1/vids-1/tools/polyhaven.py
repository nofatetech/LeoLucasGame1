#!/usr/bin/env python3
"""Fetch a Poly Haven asset (CC0) into the repo, ready for Godot to import.

    tools/polyhaven.py model   <id> <dest_dir> [res]   # glTF + its textures
    tools/polyhaven.py texture <id> <dest_dir> [res]   # diffuse, normal (GL), ARM jpgs
    tools/polyhaven.py hdri    <id> <dest_dir> [res]   # .hdr sky

res defaults to 1k (keeps the repo small; use 2k for hero props).
Each asset lands in <dest_dir>/<id>/ with a LICENSE.txt (CC0, source URL).
Assets are baked into the repo; renders never fetch (determinism).
"""
import json
import os
import sys
import urllib.request

API = "https://api.polyhaven.com"
UA = {"User-Agent": "vids1-asset-fetch"}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
        return r.read()


def save(url, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path):
        return
    with open(path, "wb") as f:
        f.write(get(url))


def main():
    if len(sys.argv) < 4 or sys.argv[1] not in ("model", "texture", "hdri"):
        print(__doc__)
        sys.exit(1)
    kind, asset, dest = sys.argv[1], sys.argv[2], sys.argv[3]
    res = sys.argv[4] if len(sys.argv) > 4 else "1k"
    files = json.loads(get(f"{API}/files/{asset}"))
    out = os.path.join(dest, asset)
    if kind == "model":
        g = files["gltf"][res]["gltf"]
        save(g["url"], os.path.join(out, f"{asset}.gltf"))
        for rel, inc in g["include"].items():
            save(inc["url"], os.path.join(out, rel))
    elif kind == "texture":
        for key, name in (("Diffuse", "diff"), ("nor_gl", "nor_gl"), ("arm", "arm")):
            if key in files and res in files[key]:
                save(files[key][res]["jpg"]["url"], os.path.join(out, f"{asset}_{name}_{res}.jpg"))
    else:
        save(files["hdri"][res]["hdr"]["url"], os.path.join(out, f"{asset}_{res}.hdr"))
    with open(os.path.join(out, "LICENSE.txt"), "w") as f:
        f.write(f"{asset} by Poly Haven, CC0 1.0 (public domain).\n"
                f"Source: https://polyhaven.com/a/{asset}\n")
    print(f"polyhaven: {kind} {asset} ({res}) -> {out}")


if __name__ == "__main__":
    main()
