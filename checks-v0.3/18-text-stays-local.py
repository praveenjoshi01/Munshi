#!/usr/bin/python3 -B
"""Section 11: the selected text appears only in the loopback chat request to the engine: not in
the engine's arguments, not in /health or any other request, not in URLs or headers."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, run, FakeEngine, refine, Server, Response

ws = workspace_arg()
binary_path(ws)
MARK = "Zqxwv"
TEXT = "plese send the %s report to Ankit by monday" % MARK
REPLY = "Please send the %s report to Ankit by Monday." % MARK


def check(reqs, what):
    n = 0
    for r in reqs:
        head = (r.get("raw_path", r["path"]) + "\n" + "\n".join("%s: %s" % kv for kv in r["headers"].items())).encode()
        is_chat = r["method"] == "POST" and r["path"] == "/v1/chat/completions"
        n += is_chat
        if MARK.encode() in head:
            fail("%s put the selected text in a request URL or header" % what)
        if not is_chat and MARK.encode() in r["body"]:
            fail("%s sent the selected text in a request other than the chat request (%s %s)" % (what, r["method"], r["path"]))
    if n != 1:
        fail("%s did not make exactly one chat request" % what)


M = b"model!"
with Server() as dl:
    cat = write_catalog([entry("m", M, min_ram=4, rec_ram=4, url=dl.url() + "/m.gguf")])
    for mode in ("fix", "polish"):
        home = Home()
        home.install("m.gguf", M)
        engine = FakeEngine(reply=REPLY)
        code, out, err = run(ws, ["--" + mode, TEXT], home, catalog=cat, ram=8, engine_bin=engine)
        if code != 0:
            fail("%s through the started engine did not succeed" % mode.capitalize())
        if any(MARK in a for s in engine.starts() for a in s["argv"]):
            fail("%s passed the selected text to the engine on its command line" % mode.capitalize())
        check(engine.requests(), mode.capitalize())
        if dl.requests:
            fail("%s contacted the model download server" % mode.capitalize())
        code, out, err, srv = refine(ws, mode, TEXT, REPLY)
        if code != 0:
            fail("%s through MUNSHI_ENGINE did not succeed" % mode.capitalize())
        check(srv.requests, mode.capitalize() + " through MUNSHI_ENGINE")
sys.exit(0)
