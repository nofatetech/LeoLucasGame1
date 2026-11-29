#!/usr/bin/env python3
"""Fetch big third-party assets listed in assets.json files (they are not committed).

Small assets live in the repo (sets/<id>/assets/). Big ones (cities, vehicles, packs) are
listed in a manifest next to the set or actor that uses them, and fetched into a git-ignored
`fetched/<asset id>/` folder beside it, checked against SHA-256 sums. Renders never download.

    tools/fetch_assets.py                  # fetch everything every manifest lists
    tools/fetch_assets.py sets/city_night  # one folder's manifest
    tools/fetch_assets.py --status         # what is present / missing (no network)

    # Record a new asset (downloads it once to compute the checksums):
    tools/fetch_assets.py add sets/city_night car_kit --manual https://kenney.nl/assets/car-kit \\
        --file kenney_car-kit.zip --license CC0 [--subdir "Models/GLB format"]
    tools/fetch_assets.py add sets/loading_yard sky --polyhaven hdri:kloppenheim_06_puresky:1k
    tools/fetch_assets.py add sets/x tree --url https://example.org/tree.zip --license CC-BY-4.0 \\
        --source https://example.org/tree --credit "Tree by Someone"

Manifest (assets.json): {"assets": [{"id", "license", "source", "credit"?,
  one of: "url" + "sha256" | "manual" (page) + "file" + "sha256" | "polyhaven" ("kind:id:res")
  + "files" {relpath: sha256}, optional "subdir" (only this folder of a zip)}]}
Manual downloads (sites that refuse scripts: Kenney, itch.io) are picked up from ~/Downloads.
Downloads are cached in ~/.cache/vids1-assets/ by checksum, so a re-fetch is offline.
"""
import hashlib
import json
import os
import shutil
import sys
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(os.path.expanduser("~"), ".cache", "vids1-assets")
DOWNLOADS = os.path.join(os.path.expanduser("~"), "Downloads")
UA = {"User-Agent": "vids1-asset-fetch"}
POLYHAVEN = "https://api.polyhaven.com"
STAMP = ".fetched"   # written last: its presence means the asset is complete


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def download(url, dest):
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = dest + ".part"
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r, open(tmp, "wb") as f:
        shutil.copyfileobj(r, f)
    os.replace(tmp, dest)


def cached(url_or_file, want_sha, manual_name=None):
    """A local file with this checksum: the cache, then ~/Downloads (manual), then the web."""
    if want_sha:
        hit = os.path.join(CACHE, want_sha)
        if os.path.exists(hit):
            return hit
    if manual_name:
        cand = os.path.join(DOWNLOADS, manual_name)
        if not os.path.exists(cand):
            return None
        src = cand
    else:
        src = os.path.join(CACHE, "incoming")
        download(url_or_file, src)
    got = sha256(src)
    if want_sha and got != want_sha:
        raise SystemExit(f"checksum mismatch for {manual_name or url_or_file}:\n  want {want_sha}\n  got  {got}")
    os.makedirs(CACHE, exist_ok=True)
    final = os.path.join(CACHE, got)
    if src.startswith(CACHE):
        os.replace(src, final)
    else:
        shutil.copyfile(src, final)
    return final


def unpack(archive, dest, subdir, name):
    os.makedirs(dest, exist_ok=True)
    if not zipfile.is_zipfile(archive):
        shutil.copyfile(archive, os.path.join(dest, name))
        return
    prefix = (subdir.strip("/") + "/") if subdir else ""
    with zipfile.ZipFile(archive) as z:
        for info in z.infolist():
            path = info.filename
            if info.is_dir() or (prefix and not path.startswith(prefix) and f"/{prefix}" not in f"/{path}"):
                continue
            rel = path[path.find(prefix) + len(prefix):] if prefix else path
            out = os.path.normpath(os.path.join(dest, rel))
            if not out.startswith(os.path.abspath(dest) + os.sep):   # no ../ escapes from a zip
                continue
            os.makedirs(os.path.dirname(out), exist_ok=True)
            with z.open(info) as src, open(out, "wb") as f:
                shutil.copyfileobj(src, f)


def polyhaven_files(spec):
    kind, asset, res = (spec.split(":") + ["1k"])[:3]
    files = json.loads(urllib.request.urlopen(urllib.request.Request(f"{POLYHAVEN}/files/{asset}", headers=UA), timeout=60).read())
    if kind == "model":
        g = files["gltf"][res]["gltf"]
        out = {f"{asset}.gltf": g["url"]}
        out.update({rel: inc["url"] for rel, inc in g["include"].items()})
        return out
    if kind == "hdri":
        return {f"{asset}_{res}.hdr": files["hdri"][res]["hdr"]["url"]}
    if kind == "texture":
        return {f"{asset}_{n}_{res}.jpg": files[k][res]["jpg"]["url"]
                for k, n in (("Diffuse", "diff"), ("nor_gl", "nor_gl"), ("arm", "arm")) if k in files and res in files[k]}
    raise SystemExit(f"polyhaven kind must be model, texture or hdri: {spec}")


def write_license(dest, a):
    with open(os.path.join(dest, "LICENSE.txt"), "w") as f:
        f.write(f"{a['id']}: {a.get('credit', '')}\nLicense: {a['license']}\nSource: {a['source']}\n")


def fetch_one(folder, a):
    dest = os.path.join(folder, "fetched", a["id"])
    if os.path.exists(os.path.join(dest, STAMP)):
        return "present"
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    if "polyhaven" in a:
        urls = polyhaven_files(a["polyhaven"])
        for rel, want in a["files"].items():
            local = cached(urls[rel], want)
            out = os.path.join(dest, rel)
            os.makedirs(os.path.dirname(out), exist_ok=True)
            shutil.copyfile(local, out)
    else:
        manual = a.get("file") if "manual" in a else None
        local = cached(a.get("url"), a["sha256"], manual)
        if local is None:
            return (f"MISSING: download {a['file']} from {a['manual']} (the site doesn't allow scripted "
                    f"downloads), save it to ~/Downloads, then run this again")
        unpack(local, dest, a.get("subdir"), a.get("file") or os.path.basename(a.get("url", a["id"])))
    write_license(dest, a)
    open(os.path.join(dest, STAMP), "w").close()
    return "fetched"


def manifests(args):
    if args:
        return [os.path.join(ROOT, a) if not os.path.isabs(a) else a for a in args]
    out = []
    for base in ("sets", "actors"):
        d = os.path.join(ROOT, base)
        for name in sorted(os.listdir(d)) if os.path.isdir(d) else []:
            if os.path.exists(os.path.join(d, name, "assets.json")):
                out.append(os.path.join(d, name))
    return out


def load(folder):
    path = os.path.join(folder, "assets.json")
    return json.load(open(path)) if os.path.exists(path) else {"assets": []}


def add(argv):
    import argparse
    p = argparse.ArgumentParser(prog="fetch_assets.py add")
    p.add_argument("folder")
    p.add_argument("id")
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--url")
    g.add_argument("--manual", help="page to download from by hand")
    g.add_argument("--polyhaven", help="kind:id[:res]")
    p.add_argument("--file", help="manual: the file name saved in ~/Downloads")
    p.add_argument("--license", default="CC0")
    p.add_argument("--source")
    p.add_argument("--credit", default="")
    p.add_argument("--subdir")
    o = p.parse_args(argv)
    folder = os.path.join(ROOT, o.folder)
    a = {"id": o.id, "license": o.license, "credit": o.credit}
    if o.polyhaven:
        asset = o.polyhaven.split(":")[1]
        a.update(polyhaven=o.polyhaven, source=o.source or f"https://polyhaven.com/a/{asset}",
                 credit=o.credit or f"{asset} by Poly Haven")
        a["files"] = {rel: sha256(cached(url, None)) for rel, url in polyhaven_files(o.polyhaven).items()}
    elif o.manual:
        if not o.file:
            raise SystemExit("--manual needs --file (the name of the download in ~/Downloads)")
        src = os.path.join(DOWNLOADS, o.file)
        if not os.path.exists(src):
            raise SystemExit(f"download {o.file} from {o.manual} into ~/Downloads first")
        a.update(manual=o.manual, file=o.file, source=o.source or o.manual, sha256=sha256(src))
    else:
        a.update(url=o.url, source=o.source or o.url, sha256=os.path.basename(cached(o.url, None)))
    if o.subdir:
        a["subdir"] = o.subdir
    m = load(folder)
    m["assets"] = [x for x in m["assets"] if x["id"] != o.id] + [a]
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "assets.json"), "w") as f:
        json.dump(m, f, indent=2)
        f.write("\n")
    print(f"added {o.id} to {o.folder}/assets.json; now run tools/fetch_assets.py {o.folder}")


def main():
    argv = sys.argv[1:]
    if argv[:1] == ["add"]:
        return add(argv[1:])
    if argv[:1] in (["-h"], ["--help"]):
        print(__doc__)
        return
    status = "--status" in argv
    argv = [a for a in argv if a != "--status"]
    missing = 0
    for folder in manifests(argv):
        for a in load(folder)["assets"]:
            rel = os.path.relpath(os.path.join(folder, "fetched", a["id"]), ROOT)
            if status:
                ok = os.path.exists(os.path.join(ROOT, rel, STAMP))
                missing += not ok
                print(f"{'present' if ok else 'MISSING'}  {rel}  ({a['license']})")
                continue
            result = fetch_one(folder, a)
            missing += result.startswith("MISSING")
            print(f"{rel}: {result}")
    sys.exit(1 if missing else 0)


if __name__ == "__main__":
    main()
