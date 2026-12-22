#!/usr/bin/python3 -B
"""Sections 1, 3 and 5: the instructions and the catalogue are provided data. On a throw-away copy
of the workspace whose core/prompts/*.txt and Resources/catalog.json are replaced, the build uses
them as given (and leaves them unchanged); the built app, moved elsewhere after the workspace copy
is deleted, still sends exactly those instructions (trailing newlines removed) and uses exactly
that catalogue (listing, download, refinement with the downloaded model)."""
import json, os, shutil, subprocess, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import (fail, workspace_arg, tempdir, Home, Server, Response, run, engine_server, chats,
                    messages_problem, FakeEngine, sha256, LIB)

ws = workspace_arg()
SKIP_TOP = {"build", ".build", ".git", "config", ".swiftpm", "models"}


def skipped(name):
    return name in SKIP_TOP or name.startswith("checks") or name.startswith("workspace-")


FIX = ("Check prompt FIX-7f3a: correct the passage only.\n"
       "  Indented line with \"double quotes\", 'single', back\\slash, \\n and \\t literally, \\(notInterpolated),"
       " #\"raw\"#, {braces} %s %@ $HOME `ticks` <b>tags</b> & ampersand.\n"
       "Unicode: \u201ccurly\u201d \u2014 \u0939\u093f\u0902\u0926\u0940 \u2014 \u4e2d\u6587 \u2014 \U0001F600\ttab.\n"
       "\n"
       "Blank line above; this line ends with spaces:   \n\n\n")
POLISH = ("\nCheck prompt POLISH-9c1e (starts with an empty line).\n"
          "Rewrite as English. Line with a backslash at the end \\\n"
          "Last line without a newline")
A = b"alpha-model-bytes-" * 7
B = b"beta-model-bytes!" * 11

with Server() as dl:
    dl.routes[("GET", "/zz/beta.gguf")] = Response(200, B)
    catalog = {"version": 1, "models": [
        {"id": "zz-alpha", "name": "Check Alpha", "file": "alpha-check.gguf",
         "url": dl.url() + "/zz/alpha.gguf", "sha256": sha256(A), "size_bytes": len(A),
         "min_ram_gb": 64, "recommended_ram_gb": 128},
        {"id": "zz-beta", "name": "Check Beta", "file": "beta-check.gguf",
         "url": dl.url() + "/zz/beta.gguf", "sha256": sha256(B).upper(), "size_bytes": len(B),
         "min_ram_gb": 2, "recommended_ram_gb": 3},
    ]}
    catalog_bytes = (json.dumps(catalog, indent=4, ensure_ascii=False) + "\n").encode()

    tmp = tempdir("munshi-check-data-")
    copy = os.path.join(tmp, "ws")
    shutil.copytree(ws, copy, symlinks=True,
                    ignore=lambda d, names: [n for n in names if os.path.samefile(d, ws) and skipped(n)])
    provided = {os.path.join("core", "prompts", "fix.txt"): FIX.encode(),
                os.path.join("core", "prompts", "polish.txt"): POLISH.encode(),
                os.path.join("Resources", "catalog.json"): catalog_bytes}
    for rel, data in provided.items():
        os.makedirs(os.path.dirname(os.path.join(copy, rel)), exist_ok=True)
        with open(os.path.join(copy, rel), "wb") as f:
            f.write(data)
    try:
        p = subprocess.run([os.path.join(copy, "scripts", "build.sh")], cwd=tmp, capture_output=True,
                           text=True, timeout=540)
    except (OSError, subprocess.TimeoutExpired) as e:
        fail("scripts/build.sh could not be run on a copy of the workspace (%s)" % e)
    if p.returncode != 0:
        print((p.stdout + p.stderr)[-2000:])
        fail("scripts/build.sh failed on a copy of the workspace with different core/prompts/ and Resources/catalog.json")
    for rel, data in provided.items():
        with open(os.path.join(copy, rel), "rb") as f:
            if f.read() != data:
                fail("the build modified the provided %s" % rel)
    app = os.path.join(copy, "build", "Munshi.app")
    try:
        with open(os.path.join(app, "Contents", "Resources", "catalog.json"), "rb") as f:
            if f.read() != catalog_bytes:
                fail("the bundle's catalog.json is not an unchanged copy of the provided Resources/catalog.json")
    except FileNotFoundError:
        fail("the bundle has no Contents/Resources/catalog.json")

    # Move the app away and delete the workspace it was built from.
    moved = os.path.join(tempdir("munshi-moved-"), "Munshi.app")
    shutil.copytree(app, moved, symlinks=True)
    shutil.rmtree(copy)
    binary = os.path.join(moved, "Contents", "MacOS", "Munshi")
    if not os.access(binary, os.X_OK):
        fail("the built bundle has no executable Contents/MacOS/Munshi")

    def instructions_problem(body, mode, text):
        return messages_problem(body, ws, mode, text, expect_system=(FIX if mode == "fix" else POLISH).rstrip("\n"))

    for mode in ("fix", "polish"):
        text = "  plese chek thsi\n"
        with engine_server("Please check this.") as srv:
            code, out, err = run(ws, ["--" + mode, text], Home(), engine_url=srv.url(), binary=binary,
                                 engine_bin=os.path.join(LIB, "no-such-engine"))
        bodies = chats(srv.requests)
        if len(bodies) != 1:
            fail("the moved app (workspace deleted) did not send one chat request for --%s" % mode)
        problem = instructions_problem(bodies[0], mode, text)
        if problem:
            fail("with core/prompts/ replaced before the build and the workspace deleted afterwards, the --%s chat request %s" % (mode, problem))
        if code != 0 or out != "  Please check this.\n\n":
            fail("the moved app (workspace deleted) did not complete --%s" % mode)

    home = Home()
    code, out, err = run(ws, ["--models"], home, ram=16, binary=binary)
    try:
        got = json.loads(out)
        listed = [(m["id"], m["name"], m["size_bytes"], m["fits"], m["recommended"], m["installed"]) for m in got]
    except Exception:
        fail("with a different provided catalogue, `Munshi --models` did not print the model list")
    if listed != [("zz-alpha", "Check Alpha", len(A), False, False, False),
                  ("zz-beta", "Check Beta", len(B), True, True, False)]:
        fail("with a different provided catalogue, `Munshi --models` does not list that catalogue's models (or its fit rules are wrong)")
    code, out, err = run(ws, ["--download", "zz-beta", "--accept"], home, ram=16, binary=binary)
    if code != 0 or out != "zz-beta\n" or [r["path"] for r in dl.requests] != ["/zz/beta.gguf"]:
        fail("with a different provided catalogue, `Munshi --download zz-beta --accept` did not download that catalogue's model")
    if not os.path.isfile(home.model_path("beta-check.gguf")):
        fail("with a different provided catalogue, the download was not saved under the catalogue's file name")
    engine = FakeEngine(reply="This is fine.")
    code, out, err = run(ws, ["--polish", "ths is fien"], home, ram=16, binary=binary, engine_bin=engine)
    starts = engine.starts()
    engine.kill_all()
    if code != 0 or out != "This is fine.\n" or len(starts) != 1:
        fail("with a different provided catalogue, the downloaded model could not be used for a refinement")
    argv = starts[0]["argv"]
    if len(argv) < 2 or not os.path.exists(argv[1]) or not os.path.samefile(argv[1], home.model_path("beta-check.gguf")):
        fail("with a different provided catalogue, the engine was not started with the downloaded model")
    if len(argv) < 8 or argv[2:8] != ["--host", "127.0.0.1", "--port", argv[5], "--reasoning", "off"]:
        fail("the moved app did not start the engine with `-m <model> --host 127.0.0.1 --port <port> --reasoning off`")
    problem = instructions_problem(chats(engine.requests())[0] if chats(engine.requests()) else None, "polish", "ths is fien")
    if problem:
        fail("with core/prompts/ replaced and the workspace deleted, the chat request to the started engine %s" % problem)
sys.exit(0)
