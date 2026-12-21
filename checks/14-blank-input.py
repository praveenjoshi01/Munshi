#!/usr/bin/python3 -B
"""Section 6: empty or whitespace-only text is printed back unchanged with exit 0; no engine is
started and no request is made."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, run, FakeEngine, engine_server

ws = workspace_arg()
binary_path(ws)
M = b"model!"
cat = write_catalog([entry("m", M, min_ram=4, rec_ram=4)])
installed = Home()
installed.install("m.gguf", M)
for text, label in (("", "empty text"), ("   ", "spaces-only text"), (" \n\t  \n", "whitespace-only text")):
    for mode in ("fix", "polish"):
        for home, what in ((installed, "with a model installed"), (Home(), "with no model installed")):
            engine = FakeEngine(reply="Something else entirely.")
            code, out, err = run(ws, ["--" + mode, text], home, catalog=cat, ram=8, engine_bin=engine)
            if engine.starts():
                engine.kill_all()
                fail("%s of %s started the engine" % (mode.capitalize(), label))
            if code != 0 or out not in (text, text + "\n"):
                fail("%s of %s %s did not print the text back unchanged with exit 0" % (mode.capitalize(), label, what))
        with engine_server("Something else entirely.") as srv:
            code, out, err = run(ws, ["--" + mode, text], Home(), engine_url=srv.url())
        if srv.requests:
            fail("%s of %s made a request to the engine named by MUNSHI_ENGINE" % (mode.capitalize(), label))
        if code != 0 or out not in (text, text + "\n"):
            fail("%s of %s did not print the text back unchanged with exit 0" % (mode.capitalize(), label))
sys.exit(0)
