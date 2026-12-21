#!/usr/bin/python3 -B
"""Section 4: empty or whitespace-only text is printed back unchanged, exit 0, and no request
is made to the engine."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Stub, run_cli, free_port

ws = workspace_arg()
binary_path(ws)
dead = "http://127.0.0.1:%d" % free_port()
for text, label in (("", "empty text"), ("   ", "spaces-only text"), (" \n\t  \n", "whitespace-only text")):
    for mode in ("fix", "polish"):
        with Stub(models=["gemma3:4b"], chat="Something else entirely.") as stub:
            code, out, err = run_cli(ws, mode, text, stub.url)
        if stub.requests:
            fail("%s of %s made a request to the engine" % (mode.capitalize(), label))
        if code != 0 or out not in (text, text + "\n"):
            fail("%s of %s did not print the text back unchanged with exit 0" % (mode.capitalize(), label))
        code, out, err = run_cli(ws, mode, text, dead)
        if code != 0 or out not in (text, text + "\n"):
            fail("%s of %s failed when the engine was not running, although no engine is needed" % (mode.capitalize(), label))
sys.exit(0)
