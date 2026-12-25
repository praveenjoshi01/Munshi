#!/usr/bin/python3 -B
"""Sections 4 and 6: `Munshi --selection-bar` prints the setting (on when settings.json or its
"selection_bar" key is absent, or the key is not a boolean); `--selection-bar on|off` stores a JSON
boolean under "selection_bar" in <home>/settings.json, keeps the file's other keys and prints the new
state; any other value fails (exit 1, nothing on stdout) and changes nothing. Writing the model pick
(--use) keeps the setting."""
import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, run, failure_problem, entry, write_catalog

ws = workspace_arg()
binary_path(ws)


def get(home, what):
    code, out, err = run(ws, ["--selection-bar"], home)
    if code != 0 or out not in ("on\n", "off\n"):
        fail("`Munshi --selection-bar` %s did not print on or off with exit 0" % what)
    return out.strip()


def write_settings(home, raw):
    os.makedirs(home.path, exist_ok=True)
    with open(os.path.join(home.path, "settings.json"), "w") as f:
        f.write(raw)


def read_raw(home):
    try:
        with open(os.path.join(home.path, "settings.json"), "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None


# Defaults.
if get(Home(create=False), "with no data directory") != "on":
    fail("the selection bar is not on by default (no settings.json)")
for raw, what in (('{"model": "x"}', "without a selection_bar key"),
                  ('{"selection_bar": "off"}', "when selection_bar is the string \"off\""),
                  ('{"selection_bar": null}', "when selection_bar is null"),
                  ('{"selection_bar": 0}', "when selection_bar is the number 0"),
                  ('{"selection_bar": [false]}', "when selection_bar is a list"),
                  ('not json', "when settings.json is unreadable")):
    h = Home()
    write_settings(h, raw)
    if get(h, what) != "on":
        fail("the selection bar setting is not on %s (absent or not a boolean means on)" % what)
h = Home()
write_settings(h, '{"selection_bar": false}')
if get(h, "with selection_bar false") != "off":
    fail("`Munshi --selection-bar` does not print off when settings.json has \"selection_bar\": false")

# Setting it.
home = Home(create=False)
for value in ("off", "on", "off", "off", "on"):
    code, out, err = run(ws, ["--selection-bar", value], home)
    if code != 0 or out != value + "\n":
        fail("`Munshi --selection-bar %s` did not print %s with exit 0" % (value, value))
    try:
        with open(os.path.join(home.path, "settings.json")) as f:
            s = json.load(f)
    except Exception:
        fail("`Munshi --selection-bar %s` did not leave a JSON settings.json in the data directory" % value)
    if not isinstance(s, dict) or s.get("selection_bar") is not (value == "on"):
        fail("`Munshi --selection-bar %s` did not store \"selection_bar\": %s in settings.json" % (value, "true" if value == "on" else "false"))
    if get(home, "after setting it") != value:
        fail("`Munshi --selection-bar` does not report the state set by `--selection-bar %s`" % value)

# Other keys are kept, both ways.
A = b"aaaa"
cat = write_catalog([entry("a", A, min_ram=1, rec_ram=1)])
home = Home()
home.install("a.gguf", A)
write_settings(home, json.dumps({"model": "a", "other": {"nested": [1, "two", None]}, "zz": 3.5}))
for value in ("off", "on"):
    code, out, err = run(ws, ["--selection-bar", value], home)
    if code != 0:
        fail("`Munshi --selection-bar %s` failed with other keys in settings.json" % value)
    s = json.loads(read_raw(home))
    if s.get("model") != "a" or s.get("other") != {"nested": [1, "two", None]} or s.get("zz") != 3.5:
        fail("`Munshi --selection-bar %s` did not keep the other keys of settings.json" % value)
run(ws, ["--selection-bar", "off"], home)
code, out, err = run(ws, ["--use", "a"], home, catalog=cat, ram=8)
if code != 0:
    fail("`Munshi --use` failed after the selection bar was turned off")
s = json.loads(read_raw(home))
if s.get("selection_bar") is not False or s.get("model") != "a" or s.get("zz") != 3.5:
    fail("`Munshi --use` did not keep the selection_bar setting and the other keys of settings.json")
if get(home, "after --use") != "off":
    fail("the selection bar setting did not survive `Munshi --use`")

# Bad values change nothing.
for state in ("on", "off"):
    home = Home()
    write_settings(home, json.dumps({"model": "a", "selection_bar": state == "on"}))
    before = read_raw(home)
    for bad in ("yes", "no", "true", "false", "ON", "Off", "", "1", "0", "enable", " on"):
        code, out, err = run(ws, ["--selection-bar", bad], home)
        problem = failure_problem(code, out, err)
        if problem:
            fail("`Munshi --selection-bar %r` %s (only on and off are allowed)" % (bad, problem))
        if read_raw(home) != before:
            fail("a failed `Munshi --selection-bar %r` changed settings.json" % bad)
fresh = Home(create=False)
code, out, err = run(ws, ["--selection-bar", "maybe"], fresh)
if failure_problem(code, out, err) or os.path.exists(os.path.join(fresh.path, "settings.json")):
    fail("`Munshi --selection-bar maybe` did not fail without writing settings.json")
sys.exit(0)
