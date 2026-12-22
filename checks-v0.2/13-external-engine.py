#!/usr/bin/python3 -B
"""Section 7: MUNSHI_ENGINE names an already-running engine on 127.0.0.1, localhost or ::1: no
child is started, no model is needed, no health wait; the same POST /v1/chat/completions goes there.
Any other host is a failure and no request of any kind is made."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, run, failure_problem, FakeEngine, engine_server, chats, entry, write_catalog

ws = workspace_arg()
binary_path(ws)
TEXT, REPLY = "helo world", "Hello world."

with engine_server(REPLY, hosts=("127.0.0.1", "::1")) as srv:
    for host in ("127.0.0.1", "localhost", "[::1]"):
        engine = FakeEngine(reply="Wrong engine.")
        before = len(srv.requests)
        code, out, err = run(ws, ["--polish", TEXT], Home(), engine_bin=engine,
                             engine_url="http://%s:%d" % (host, srv.port))
        new = srv.requests[before:]
        if engine.starts():
            engine.kill_all()
            fail("with MUNSHI_ENGINE set Munshi still started an engine of its own")
        if [(r["method"], r["path"]) for r in new if r["method"] == "POST"] != [("POST", "/v1/chat/completions")]:
            fail("with MUNSHI_ENGINE on host %s Munshi did not send one POST /v1/chat/completions there" % host.strip("[]"))
        if any(r["path"] == "/health" for r in new):
            fail("with MUNSHI_ENGINE set Munshi still waited on /health instead of skipping the health wait")
        body = chats(new)[0]
        msgs = body.get("messages") if isinstance(body, dict) else None
        if body.get("stream") is not False or not isinstance(msgs, list) or len(msgs) != 2:
            fail("the chat request sent to MUNSHI_ENGINE is not the same stream:false, two-message request")
        if code != 0 or out != REPLY + "\n":
            fail("with MUNSHI_ENGINE on host %s and no model installed the refinement did not succeed" % host.strip("[]"))

    # Even with a model installed, MUNSHI_ENGINE means no child engine.
    M = b"model!"
    home = Home()
    home.install("m.gguf", M)
    engine = FakeEngine(reply="Wrong engine.")
    before = len(srv.requests)
    code, out, err = run(ws, ["--fix", TEXT], home, engine_bin=engine, engine_url=srv.url(),
                         catalog=write_catalog([entry("m", M, min_ram=1, rec_ram=1)]), ram=8)
    if engine.starts():
        engine.kill_all()
        fail("with MUNSHI_ENGINE set and a model installed Munshi still started an engine of its own")
    if code != 0 or out != REPLY + "\n" or len(chats(srv.requests[before:])) != 1:
        fail("with MUNSHI_ENGINE set and a model installed the refinement did not go to that engine")

    for host in ("0.0.0.0", "127.1", "127.0.0.2", "[::ffff:127.0.0.1]"):
        engine = FakeEngine(reply="Wrong engine.")
        before = len(srv.requests)
        code, out, err = run(ws, ["--fix", TEXT], Home(), engine_bin=engine,
                             engine_url="http://%s:%d" % (host, srv.port))
        if len(srv.requests) != before:
            fail("with MUNSHI_ENGINE on non-local host %s Munshi still made a network request" % host.strip("[]"))
        if engine.starts():
            engine.kill_all()
            fail("with MUNSHI_ENGINE on non-local host %s Munshi started an engine instead of failing" % host.strip("[]"))
        problem = failure_problem(code, out, err)
        if problem:
            fail("with MUNSHI_ENGINE on non-local host %s Munshi %s" % (host.strip("[]"), problem))
sys.exit(0)
