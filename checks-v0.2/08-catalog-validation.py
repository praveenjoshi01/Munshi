#!/usr/bin/python3 -B
"""Section 5: MUNSHI_CATALOG replaces the catalogue; a url must be https, or http on 127.0.0.1 /
localhost / ::1; a file containing '/' or '..' or any other url makes the catalogue invalid; an
unreadable or invalid catalogue is a failure for every command that needs it (and nothing is fetched)."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import (fail, workspace_arg, binary_path, Home, entry, write_catalog, models_json, run,
                    failure_problem, Server, Response, FakeEngine, tempdir)

ws = workspace_arg()
binary_path(ws)
DATA = b"model-bytes-0123456789"

with Server() as srv:
    srv.routes[("GET", "/m.gguf")] = Response(200, DATA)
    good = entry("good", DATA, url=srv.url() + "/m.gguf")

    # Valid URL forms are accepted.
    for url in ("https://example.invalid/x.gguf", "http://127.0.0.1:9/x.gguf", "http://localhost:9/x.gguf",
                "http://[::1]:9/x.gguf"):
        got = models_json(ws, Home(), catalog=write_catalog([good, entry("other", url=url)]), ram=8)
        if [g["id"] for g in got] != ["good", "other"]:
            fail("`Munshi --models` did not list the entries of the catalogue named by MUNSHI_CATALOG")

    bad_path = os.path.join(tempdir(), "bad.json")
    with open(bad_path, "w") as f:
        f.write('{"version": 1, "models": [ {"id": ')
    invalid = [
        ("an entry with a plain-http URL on another host", write_catalog([good, entry("x", url="http://example.com/x.gguf")])),
        ("an entry with an ftp URL", write_catalog([good, entry("x", url="ftp://127.0.0.1/x.gguf")])),
        ("an entry with a file: URL", write_catalog([good, entry("x", url="file:///tmp/x.gguf")])),
        ("an entry whose file contains '/'", write_catalog([good, entry("x", file="sub/x.gguf")])),
        ("an entry whose file contains '..'", write_catalog([good, entry("x", file="..x.gguf")])),
        ("an entry whose file climbs out with '../'", write_catalog([good, entry("x", file="../x.gguf")])),
        ("a catalogue file that does not exist", os.path.join(tempdir(), "missing.json")),
        ("a catalogue that is not valid JSON", bad_path),
    ]
    for what, cat in invalid:
        code, out, err = run(ws, ["--models"], Home(), catalog=cat, ram=8)
        problem = failure_problem(code, out, err)
        if problem:
            fail("`Munshi --models` with %s %s" % (what, problem))

        home = Home()
        code, out, err = run(ws, ["--download", "good", "--accept"], home, catalog=cat, ram=8)
        problem = failure_problem(code, out, err)
        if problem:
            fail("`Munshi --download` with %s %s" % (what, problem))
        if srv.requests:
            fail("`Munshi --download` with %s still made a download request" % what)

        home = Home()
        home.install("good.gguf", DATA)
        code, out, err = run(ws, ["--use", "good"], home, catalog=cat, ram=8)
        problem = failure_problem(code, out, err)
        if problem:
            fail("`Munshi --use` with %s %s" % (what, problem))

        engine = FakeEngine(reply="Hello world.")
        code, out, err = run(ws, ["--fix", "helo world"], home, catalog=cat, ram=8, engine_bin=engine)
        problem = failure_problem(code, out, err)
        if problem:
            fail("`Munshi --fix` with %s %s" % (what, problem))
        if engine.starts():
            fail("`Munshi --fix` with %s still started the engine" % what)
sys.exit(0)
