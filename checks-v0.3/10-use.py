#!/usr/bin/python3 -B
"""Sections 4 and 6 --use: records the pick as "model" in <home>/settings.json (a JSON object)
and prints the id; fails for an unknown id or a model that is not installed."""
import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, run, failure_problem, models_json

ws = workspace_arg()
binary_path(ws)
A, B = b"aaaa", b"bbbbbb"
cat = write_catalog([entry("a", A, min_ram=4, rec_ram=4), entry("b", B, min_ram=4, rec_ram=4)])

home = Home()
home.install("a.gguf", A)
home.install("b.gguf", B)
code, out, err = run(ws, ["--use", "b"], home, catalog=cat, ram=8)
if code != 0 or out != "b\n":
    fail("`Munshi --use` of an installed model did not print the id and a newline with exit 0")
s = home.settings()
if not isinstance(s, dict) or s.get("model") != "b":
    fail("`Munshi --use b` did not record \"model\": \"b\" in <home>/settings.json as a JSON object")
got = models_json(ws, home, catalog=cat, ram=8)
if [g["id"] for g in got if g["in_use"]] != ["b"]:
    fail("after `Munshi --use b` the picked model was not reported in use")
code, out, err = run(ws, ["--use", "a"], home, catalog=cat, ram=8)
if code != 0 or (home.settings() or {}).get("model") != "a":
    fail("a second `Munshi --use` did not replace the recorded pick")

# Failures leave the pick alone.
home.install("b.gguf", B + b"!")  # wrong size: no longer installed
for args, what in ((["--use", "zzz"], "of an unknown id"), (["--use", "b"], "of a model that is not installed")):
    code, out, err = run(ws, args, home, catalog=cat, ram=8)
    problem = failure_problem(code, out, err)
    if problem:
        fail("`Munshi --use` %s %s" % (what, problem))
    if (home.settings() or {}).get("model") != "a":
        fail("a failed `Munshi --use` %s changed the recorded pick" % what)

# In a data directory that does not exist yet nothing is installed, so the pick fails.
home = Home(create=False)
code, out, err = run(ws, ["--use", "a"], home, catalog=cat, ram=8)
problem = failure_problem(code, out, err)
if problem:
    fail("`Munshi --use` of a model that is not installed (empty data directory) %s" % problem)
sys.exit(0)
