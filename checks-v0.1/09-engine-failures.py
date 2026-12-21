#!/usr/bin/python3 -B
"""Sections 4-5: engine problems are failures (exit 1, empty stdout, one-line stderr):
no models installed, engine unreachable, {"error": ...} reply, missing or empty content."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Stub, run_cli, free_port, failure_problem

ws = workspace_arg()
binary_path(ws)
TEXT = "plese fix this sentense"

# No models installed.
with Stub(models=[], chat="Please fix this sentence.") as stub:
    code, out, err = run_cli(ws, "fix", TEXT, stub.url)
if stub.chats():
    fail("Munshi sent a chat request although no models were installed")
problem = failure_problem(code, out, err)
if problem:
    fail("with no models installed Munshi %s" % problem)

# Engine unreachable.
port = free_port()
code, out, err = run_cli(ws, "polish", TEXT, "http://127.0.0.1:%d" % port)
problem = failure_problem(code, out, err)
if problem:
    fail("with the engine unreachable Munshi %s" % problem)

replies = [
    ("an {\"error\"} reply", lambda req: (200, {"error": "model 'x' not found"})),
    ("an {\"error\"} reply with HTTP 500", lambda req: (500, {"error": "out of memory"})),
    ("a reply without a message", lambda req: (200, {"model": "gemma3:4b", "done": True})),
    ("a reply whose message has no content", lambda req: (200, {"message": {"role": "assistant"}, "done": True})),
    ("a reply with empty content", lambda req: (200, {"message": {"role": "assistant", "content": ""}, "done": True})),
]
for label, handler in replies:
    for mode in ("fix", "polish"):
        with Stub(models=["gemma3:4b"], chat=handler) as stub:
            code, out, err = run_cli(ws, mode, TEXT, stub.url)
        if not stub.chats():
            fail("Munshi sent no chat request to a working engine")
        problem = failure_problem(code, out, err)
        if problem:
            fail("given %s from the engine, %s %s" % (label, mode.capitalize(), problem))
sys.exit(0)
