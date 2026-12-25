#!/usr/bin/python3 -B
"""Section 6 --download: needs --accept; unknown id fails; an installed model needs no request;
otherwise GET the url into <home>/models/<file>.part, check size and sha256 (case-insensitive),
rename to <file>, print the id. Any failure removes the .part and leaves no <file>."""
import hashlib, os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import (fail, workspace_arg, binary_path, Home, entry, write_catalog, run, spawn,
                    failure_problem, Server, Response, free_port)

ws = workspace_arg()
binary_path(ws)
DATA = bytes(range(256)) * 400 + b"tail"          # ~100 KB "model"
FILE = "tiny-model-Q4_0.gguf"


def files(home):
    d = home.models()
    return sorted(os.listdir(d)) if os.path.isdir(d) else []


def expect_failure(what, home, srv, cat, args=None, requests=None):
    before = len(srv.requests)
    code, out, err = run(ws, args or ["--download", "tiny", "--accept"], home, catalog=cat, ram=16)
    problem = failure_problem(code, out, err)
    if problem:
        fail("`Munshi --download` %s %s" % (what, problem))
    if requests is not None and len(srv.requests) - before != requests:
        fail("`Munshi --download` %s made %d download requests instead of %d" % (what, len(srv.requests) - before, requests))
    left = [f for f in files(home) if f.startswith(FILE)]
    if left:
        fail("`Munshi --download` %s left %s behind in the models directory" % (what, ", ".join(left)))


with Server() as srv:
    url = srv.url() + "/files/" + FILE
    srv.routes[("GET", "/files/" + FILE)] = Response(200, DATA)
    cat = write_catalog([entry("other", b"x"), entry("tiny", DATA, url=url, file=FILE)])

    # Consent and unknown ids: no request at all.
    expect_failure("without --accept", Home(), srv, cat, args=["--download", "tiny"], requests=0)
    expect_failure("of an unknown id", Home(), srv, cat, args=["--download", "nope", "--accept"], requests=0)

    # Success into a data directory that does not exist yet.
    home = Home(create=False)
    code, out, err = run(ws, ["--download", "tiny", "--accept"], home, catalog=cat, ram=16)
    if code != 0 or out != "tiny\n":
        fail("a successful `Munshi --download tiny --accept` did not print the id and a newline with exit 0")
    gets = [r for r in srv.requests if r["method"] == "GET" and r["path"] == "/files/" + FILE]
    if len(gets) != 1 or len(srv.requests) != 1:
        fail("`Munshi --download` did not make exactly one HTTP GET to the catalogue URL")
    path = home.model_path(FILE)
    if not os.path.isfile(path) or open(path, "rb").read() != DATA:
        fail("`Munshi --download` did not save the downloaded file as <home>/models/<file>")
    if files(home) != [FILE]:
        fail("`Munshi --download` left other files in the models directory: %s" % ", ".join(files(home)))

    # Already installed (right size): success without a request, file untouched.
    before = len(srv.requests)
    stub = b"z" * len(DATA)
    home = Home()
    home.install(FILE, stub)
    code, out, err = run(ws, ["--download", "tiny", "--accept"], home, catalog=cat, ram=16)
    if code != 0 or out != "tiny\n" or len(srv.requests) != before:
        fail("`Munshi --download` of an already installed model did not succeed without a request")
    if open(home.model_path(FILE), "rb").read() != stub:
        fail("`Munshi --download` of an already installed model changed the file")

    # A file of the wrong size is not installed: it is downloaded and replaced.
    home = Home()
    home.install(FILE, b"short")
    code, out, err = run(ws, ["--download", "tiny", "--accept"], home, catalog=cat, ram=16)
    if code != 0 or open(home.model_path(FILE), "rb").read() != DATA:
        fail("`Munshi --download` did not replace a model file of the wrong size with the downloaded one")

    # Upper-case checksum in the catalogue.
    cat_upper = write_catalog([entry("tiny", DATA, url=url, file=FILE, sha=hashlib.sha256(DATA).hexdigest().upper())])
    home = Home()
    code, out, err = run(ws, ["--download", "tiny", "--accept"], home, catalog=cat_upper, ram=16)
    if code != 0 or not os.path.isfile(home.model_path(FILE)):
        fail("`Munshi --download` rejected a download whose catalogue sha256 is written in upper case")

    # The transfer goes to <file>.part and is renamed only at the end.
    srv.routes[("GET", "/files/" + FILE)] = Response(200, DATA, mode="stall")
    home = Home()
    p = spawn(ws, ["--download", "tiny", "--accept"], home, catalog=cat, ram=16)
    try:
        if not srv.stalled.wait(30):
            fail("`Munshi --download` did not start the transfer")
        time.sleep(0.5)
        during = files(home)
        srv.release.set()
        out, err = p.communicate(timeout=60)
    finally:
        if p.poll() is None:
            p.kill()
    if FILE + ".part" not in during or FILE in during:
        fail("during a download the data was not written to <file>.part (models directory held: %s)" % (", ".join(during) or "nothing"))
    if p.returncode != 0 or files(home) != [FILE]:
        fail("after a paused download completed, the .part file was not renamed to <file>")
    srv.stalled.clear()
    srv.release.clear()

    # Failures.
    route = ("GET", "/files/" + FILE)
    srv.routes[route] = Response(404, b"not found")
    expect_failure("when the server answers 404", Home(), srv, cat, requests=1)
    srv.routes[route] = Response(500, DATA)
    expect_failure("when the server answers 500 (even with the right bytes)", Home(), srv, cat)
    srv.routes[route] = Response(200, DATA[:-10])
    expect_failure("when fewer bytes than size_bytes arrive", Home(), srv, cat)
    srv.routes[route] = Response(200, DATA + b"0123456789")
    expect_failure("when more bytes than size_bytes arrive", Home(), srv, cat)
    srv.routes[route] = Response(200, DATA[:-4] + b"TAIL")
    expect_failure("when the checksum does not match", Home(), srv, cat)
    srv.routes[route] = Response(200, DATA)
    for delta in (5, -5):
        wrong_size = write_catalog([entry("tiny", DATA, url=url, file=FILE, size=len(DATA) + delta)])
        expect_failure("when the byte count differs from size_bytes (even with a matching checksum)", Home(), srv, wrong_size)
    srv.routes[route] = Response(200, DATA, mode="drop")
    expect_failure("when the connection drops mid-transfer", Home(), srv, cat)
    dead = write_catalog([entry("tiny", DATA, url="http://127.0.0.1:%d/x.gguf" % free_port(), file=FILE)])
    expect_failure("when the server cannot be reached", Home(), srv, dead)
    # A stale .part from before must not survive a failed download either.
    home = Home()
    home.install(FILE + ".part", b"old partial data")
    srv.routes[route] = Response(200, DATA[:-4] + b"TAIL")
    expect_failure("after an earlier interrupted download", home, srv, cat)
sys.exit(0)
