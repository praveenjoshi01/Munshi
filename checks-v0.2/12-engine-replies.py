#!/usr/bin/python3 -B
"""Section 7: the reply is {"choices":[{"message":{"content":...}}]}; a non-200 status, an "error"
key, or missing/empty content is a failure (exit 1, empty stdout); the child engine is terminated
on failure too."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, run, failure_problem, FakeEngine, chat_body

ws = workspace_arg()
binary_path(ws)
M = b"model!"
cat = write_catalog([entry("m", M, min_ram=4, rec_ram=4)])
home = Home()
home.install("m.gguf", M)
TEXT = "plese fix this sentense"
GOOD = "Please fix this sentence."

cases = [
    ("an HTTP 500 status with otherwise valid content", 500, chat_body(GOOD)),
    ("an HTTP 404 status", 404, {"error": {"code": 404, "message": "File Not Found"}}),
    ("an \"error\" object", 200, {"error": {"code": 500, "message": "context overflow"}}),
    ("an \"error\" key next to valid choices", 200, dict(chat_body(GOOD), error="something went wrong")),
    ("no choices", 200, {"id": "x", "object": "chat.completion"}),
    ("an empty choices list", 200, {"choices": []}),
    ("a choice without a message", 200, {"choices": [{"index": 0, "finish_reason": "stop"}]}),
    ("a message without content", 200, {"choices": [{"message": {"role": "assistant"}}]}),
    ("empty content", 200, chat_body("")),
    ("a body that is not JSON", 200, "<html>oops</html>"),
]
for mode in ("fix", "polish"):
    engine = FakeEngine(reply=GOOD)
    code, out, err = run(ws, ["--" + mode, TEXT], home, catalog=cat, ram=8, engine_bin=engine)
    if code != 0 or out != GOOD + "\n":
        fail("%s did not accept a valid {\"choices\":[{\"message\":{\"content\":...}}]} reply" % mode.capitalize())
    for what, status, body in cases:
        engine = FakeEngine(status=status, body=body)
        code, out, err = run(ws, ["--" + mode, TEXT], home, catalog=cat, ram=8, engine_bin=engine)
        if not [r for r in engine.requests() if r["method"] == "POST"]:
            fail("Munshi did not send a chat request to the engine it started")
        problem = failure_problem(code, out, err)
        if problem:
            fail("given %s from the engine, %s %s" % (what, mode.capitalize(), problem))
        if engine.alive_pids():
            engine.kill_all()
            fail("the engine child was still running after a failed `Munshi --%s` exited" % mode)
sys.exit(0)
