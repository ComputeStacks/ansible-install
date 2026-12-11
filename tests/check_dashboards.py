#!/usr/bin/env python3
"""Structural checks for the importable Grafana dashboards (stdlib only).

Usage: check_dashboards.py DIR
"""
import glob
import json
import os
import sys

DS_REF = "${datasource}"


def panels_in(panels):
    for p in panels:
        yield p
        yield from panels_in(p.get("panels", []))


def datasource_objects(node, path=""):
    """Yield (path, value) for every 'datasource' key found anywhere."""
    if isinstance(node, dict):
        for k, v in node.items():
            if k == "datasource":
                yield f"{path}.{k}", v
            else:
                yield from datasource_objects(v, f"{path}.{k}")
    elif isinstance(node, list):
        for i, v in enumerate(node):
            yield from datasource_objects(v, f"{path}[{i}]")


def overlaps(a, b):
    return not (a["x"] + a["w"] <= b["x"] or b["x"] + b["w"] <= a["x"]
                or a["y"] + a["h"] <= b["y"] or b["y"] + b["h"] <= a["y"])


def check_scope(name, label, items, errs):
    for i, a in enumerate(items):
        for b in items[i + 1:]:
            if overlaps(a["gridPos"], b["gridPos"]):
                errs.append(f"{name}: panels {a.get('id')} and {b.get('id')} overlap in {label}")


def check(path):
    name = os.path.basename(path)
    errs = []
    try:
        with open(path) as f:
            d = json.load(f)
    except ValueError as e:
        return [f"{name}: not valid JSON: {e}"]
    for k in ("uid", "title"):
        if not d.get(k):
            errs.append(f"{name}: missing {k}")
    if "__inputs" in d:
        errs.append(f"{name}: has __inputs; use the datasource variable instead")
    allp = list(panels_in(d.get("panels", [])))
    seen = set()
    for p in allp:
        pid = p.get("id")
        if pid is None or pid in seen:
            errs.append(f"{name}: panel id {pid!r} ('{p.get('title')}') is missing or duplicated")
        seen.add(pid)
    for p, _ in ((p, 0) for p in allp):
        for t in p.get("targets", []):
            if "expr" in t and not str(t["expr"]).strip():
                errs.append(f"{name}: panel {p.get('id')} target {t.get('refId')} has an empty expr")
    for dpath, v in datasource_objects({"panels": d.get("panels", []),
                                        "templating": [
                                            x for x in d.get("templating", {}).get("list", [])
                                            if x.get("name") != "datasource"]}):
        if not (isinstance(v, dict) and v.get("uid") == DS_REF):
            errs.append(f"{name}: datasource at {dpath} is not {DS_REF}: {v!r}")
    top = d.get("panels", [])
    check_scope(name, "the top level", [p for p in top if "gridPos" in p], errs)
    for r in top:
        if r.get("type") == "row" and r.get("panels"):
            check_scope(name, f"collapsed row '{r.get('title')}'", [p for p in r["panels"] if "gridPos" in p], errs)
    return errs


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    files = sorted(glob.glob(os.path.join(sys.argv[1], "*.json")))
    if not files:
        print(f"check_dashboards: no *.json in {sys.argv[1]}", file=sys.stderr)
        return 1
    errs = [e for f in files for e in check(f)]
    for e in errs:
        print("FAIL " + e, file=sys.stderr)
    if errs:
        return 1
    print(f"check_dashboards: {len(files)} dashboard(s) OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
