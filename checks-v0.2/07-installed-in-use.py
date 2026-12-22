#!/usr/bin/python3 -B
"""Sections 4-5: a model is installed when <home>/models/<file> exists with exactly size_bytes;
the model in use is the picked one (settings.json "model") if installed, else the recommended one
if installed, else the first installed in catalogue order."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, models_json

ws = workspace_arg()
binary_path(ws)
A, B, C = b"aaaa", b"bbbbbb", b"cccccccc"
entries = [entry("a", A, min_ram=4, rec_ram=4), entry("b", B, min_ram=8, rec_ram=8),
           entry("c", C, min_ram=8, rec_ram=8)]
catalog = write_catalog(entries)
RAM = 16  # recommended: b


def scenario(what, installs, settings=None, want_installed=(), want_in_use=None, ram=RAM):
    home = Home()
    for name, data in installs:
        home.install(name, data)
    if settings is not None:
        with open(os.path.join(home.path, "settings.json"), "w") as f:
            f.write(settings)
    got = models_json(ws, home, catalog=catalog, ram=ram)
    inst = sorted(g["id"] for g in got if g["installed"])
    if inst != sorted(want_installed):
        fail("`Munshi --models` %s reported installed=%s instead of %s" % (what, inst or "none", list(want_installed) or "none"))
    use = [g["id"] for g in got if g["in_use"]]
    if use != ([want_in_use] if want_in_use else []):
        fail("`Munshi --models` %s reported %s in use instead of %s" % (what, use or "nothing", want_in_use or "nothing"))


scenario("with nothing installed", [], want_installed=(), want_in_use=None)
scenario("with only the recommended model installed", [("b.gguf", B)], want_installed=("b",), want_in_use="b")
scenario("with a model file of the wrong size", [("b.gguf", B + b"x"), ("c.gguf", C[:-1])], want_installed=(), want_in_use=None)
scenario("with a model file of the right size but other bytes", [("b.gguf", b"zzzzzz")], want_installed=("b",), want_in_use="b")
scenario("with a non-recommended model installed", [("c.gguf", C)], want_installed=("c",), want_in_use="c")
scenario("with two non-recommended models installed", [("c.gguf", C), ("a.gguf", A)], want_installed=("a", "c"), want_in_use="a")
scenario("with the recommended model and others installed", [("a.gguf", A), ("b.gguf", B), ("c.gguf", C)],
         want_installed=("a", "b", "c"), want_in_use="b")
scenario("with an installed model picked in settings.json", [("a.gguf", A), ("b.gguf", B), ("c.gguf", C)],
         settings='{"model": "c"}', want_installed=("a", "b", "c"), want_in_use="c")
scenario("with a picked model that is not installed", [("b.gguf", B), ("c.gguf", C)],
         settings='{"model": "a"}', want_installed=("b", "c"), want_in_use="b")
scenario("with a picked id that is not in the catalogue", [("a.gguf", A), ("c.gguf", C)],
         settings='{"model": "zzz"}', want_installed=("a", "c"), want_in_use="a")
scenario("with an unreadable settings.json", [("b.gguf", B), ("c.gguf", C)],
         settings='{not json', want_installed=("b", "c"), want_in_use="b")
scenario("with the picked model installed but not fitting this Mac", [("a.gguf", A), ("c.gguf", C)],
         settings='{"model": "c"}', want_installed=("a", "c"), want_in_use="c", ram=6)
scenario("with only a model that does not fit installed", [("c.gguf", C)],
         want_installed=("c",), want_in_use="c", ram=6)
sys.exit(0)
