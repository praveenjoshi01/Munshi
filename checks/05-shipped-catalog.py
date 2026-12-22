#!/usr/bin/python3 -B
"""Section 5: the shipped catalogue is the provided Resources/catalog.json, copied unchanged into
the bundle, and it is the one used when MUNSHI_CATALOG is not set (`Munshi --models` lists its
entries, in order, with their ids, names and sizes)."""
import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, bundle_path, Home, models_json

ws = workspace_arg()
binary_path(ws)
src = os.path.join(ws, "Resources", "catalog.json")
dst = os.path.join(bundle_path(ws), "Contents", "Resources", "catalog.json")
try:
    with open(src, "rb") as f:
        provided = f.read()
except FileNotFoundError:
    fail("the provided Resources/catalog.json does not exist")
try:
    with open(dst, "rb") as f:
        shipped = f.read()
except FileNotFoundError:
    fail("the bundle has no Contents/Resources/catalog.json")
if shipped != provided:
    fail("the bundle's catalog.json is not an unchanged copy of Resources/catalog.json")
try:
    models = json.loads(provided.decode("utf-8"))["models"]
    want = [(m["id"], m["name"], m["size_bytes"]) for m in models]
except Exception:
    fail("the provided Resources/catalog.json cannot be read as a catalogue")

for ram in (8, 64):
    got = models_json(ws, Home(), ram=ram)
    if [(m["id"], m["name"], m["size_bytes"]) for m in got] != want:
        fail("without MUNSHI_CATALOG `Munshi --models` does not list the entries of the shipped catalog.json in order")
sys.exit(0)
