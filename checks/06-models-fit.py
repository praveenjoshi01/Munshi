#!/usr/bin/python3 -B
"""Sections 5-6: `Munshi --models` prints a JSON array in catalogue order with id, name,
size_bytes and the booleans fits / recommended (MUNSHI_RAM_GB or physical RAM) / installed / in_use."""
import json, os, subprocess, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, models_json, expected_recommended

ws = workspace_arg()
binary_path(ws)


def compare(got, entries, ram, what):
    if [g["id"] for g in got] != [e["id"] for e in entries]:
        fail("`Munshi --models` %s did not list the catalogue's models in catalogue order" % what)
    rec = expected_recommended(entries, ram)
    for g, e in zip(got, entries):
        if g["name"] != e["name"] or g["size_bytes"] != e["size_bytes"] or isinstance(g["size_bytes"], bool):
            fail("`Munshi --models` %s did not report the catalogue's name and size_bytes for %s" % (what, e["id"]))
        if g["fits"] != (e["min_ram_gb"] <= ram):
            fail("`Munshi --models` with %d GB RAM %s reported fits=%s for %s (min_ram_gb %d)"
                 % (ram, what, g["fits"], e["id"], e["min_ram_gb"]))
    got_rec = [g["id"] for g in got if g["recommended"]]
    if got_rec != ([rec] if rec else []):
        fail("`Munshi --models` with %d GB RAM %s recommended %s instead of %s"
             % (ram, what, got_rec or "nothing", rec or "nothing"))


# Shipped catalogue, nothing installed.
with open(os.path.join(ws, "Resources", "catalog.json")) as f:
    shipped = json.load(f)["models"]
for ram in (2, 4, 7, 8, 16, 20, 24, 31, 32, 47, 48, 64, 128):
    got = models_json(ws, Home(), ram=ram)
    compare(got, shipped, ram, "on the shipped catalogue")
    if any(g["installed"] or g["in_use"] for g in got):
        fail("`Munshi --models` reported a model installed or in use in an empty data directory")

# Recommendation rules on test catalogues (via MUNSHI_CATALOG).
cases = [
    ("when no fitting model's recommended RAM is within RAM",
     [entry("x", min_ram=4, rec_ram=16), entry("y", min_ram=2, rec_ram=12), entry("z", min_ram=3, rec_ram=10)], 8),
    ("with equally recommended models",
     [entry("p", min_ram=4, rec_ram=8), entry("q", min_ram=2, rec_ram=8)], 8),
    ("with equal minimums and no recommended model within RAM",
     [entry("p", min_ram=4, rec_ram=16), entry("q", min_ram=4, rec_ram=12)], 8),
    ("with the best model listed first",
     [entry("a", min_ram=2, rec_ram=8), entry("b", min_ram=2, rec_ram=4), entry("c", min_ram=2, rec_ram=6)], 10),
    ("when a model's recommended RAM is low but it does not fit",
     [entry("a", min_ram=12, rec_ram=4), entry("b", min_ram=2, rec_ram=6)], 8),
    ("when nothing fits",
     [entry("a", min_ram=16, rec_ram=16), entry("b", min_ram=9, rec_ram=9)], 8),
    ("with fit exactly at the limit",
     [entry("a", min_ram=8, rec_ram=9), entry("b", min_ram=9, rec_ram=9)], 8),
]
for what, entries, ram in cases:
    got = models_json(ws, Home(), catalog=write_catalog(entries), ram=ram)
    compare(got, entries, ram, what)

# Without MUNSHI_RAM_GB the Mac's physical memory (whole GB, rounded) is used.
mem = int(subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True).stdout.strip())
candidates = {round(mem / 2 ** 30), round(mem / 1e9)}
probe = sorted({v for c in candidates for v in (c - 1, c, c + 1) if v > 0})
entries = [entry("m%d" % v, min_ram=v, rec_ram=v) for v in probe]
got = models_json(ws, Home(), catalog=write_catalog(entries))
fits = [g["fits"] for g in got]
if not any(fits == [v <= c for v in probe] for c in candidates):
    fail("without MUNSHI_RAM_GB, `Munshi --models` did not judge fit by this Mac's physical memory (%s GB)"
         % " or ".join(str(c) for c in sorted(candidates)))
sys.exit(0)
