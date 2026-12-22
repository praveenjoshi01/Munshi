#!/usr/bin/python3 -B
"""Section 7: to refine, Munshi starts the engine (bundled engine/llama-server, or MUNSHI_ENGINE_BIN)
with `-m <absolute model path> --host 127.0.0.1 --port <port>`, polls /health until 200, then POSTs
/v1/chat/completions on that port; the child is terminated before the command exits. With no model
installed it fails (telling the user to download one) and starts nothing."""
import json, os, shutil, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import (fail, workspace_arg, binary_path, bundle_path, Home, entry, write_catalog, run,
                    failure_problem, FakeEngine, chats, tempdir)

ws = workspace_arg()
binary_path(ws)
A, B, C = b"aaaa", b"bbbbbb", b"cccccccc"
cat = write_catalog([entry("a", A, min_ram=4, rec_ram=4), entry("b", B, min_ram=8, rec_ram=8),
                     entry("c", C, min_ram=8, rec_ram=8)])
RAM = 16  # recommended: b


def check_launch(engine, home, file, what):
    starts = engine.starts()
    if len(starts) != 1:
        fail("Munshi started the engine %d times for one refinement %s" % (len(starts), what))
    argv = starts[0]["argv"]
    if len(argv) < 6 or argv[0] != "-m" or argv[2:4] != ["--host", "127.0.0.1"] or argv[4] != "--port":
        fail("the engine was not started with `-m <model> --host 127.0.0.1 --port <port>` as its first arguments")
    if not argv[5].isdigit() or not (0 < int(argv[5]) < 65536):
        fail("the engine was not given a valid --port")
    if not os.path.isabs(argv[1]):
        fail("the engine's -m argument is not an absolute path")
    want = home.model_path(file)
    if not (os.path.exists(argv[1]) and os.path.samefile(argv[1], want)):
        fail("the engine was started with -m %s instead of the model in use %s" % (os.path.basename(argv[1]), what))


def refine_with(engine, home, mode="fix", text="helo world", what=""):
    code, out, err = run(ws, ["--" + mode, text], home, catalog=cat, ram=RAM, engine_bin=engine)
    alive = engine.alive_pids()
    if alive:
        engine.kill_all()
        fail("the engine child was still running after `Munshi --%s` exited %s" % (mode, what))
    return code, out, err


# Which model the engine is started with.
for what, installs, pick, file in (
        ("(the recommended model)", [("a.gguf", A), ("b.gguf", B), ("c.gguf", C)], None, "b.gguf"),
        ("(the picked model)", [("a.gguf", A), ("b.gguf", B), ("c.gguf", C)], "c", "c.gguf"),
        ("(the first installed model)", [("c.gguf", C), ("a.gguf", A)], None, "a.gguf")):
    home = Home()
    for f, d in installs:
        home.install(f, d)
    if pick:
        home.pick(pick)
    engine = FakeEngine(reply="Hello world.")
    code, out, err = refine_with(engine, home, what=what)
    check_launch(engine, home, file, what)
    if code != 0 or out != "Hello world.\n":
        fail("a refinement through the started engine did not succeed %s" % what)

# Health polling, the chat request and the port.
home = Home()
home.install("b.gguf", B)
systems = {}
for mode in ("fix", "polish"):
    engine = FakeEngine(reply="This sentence has an error in it.", health_fail=4)
    code, out, err = refine_with(engine, home, mode=mode, text="  \n\tthis sentance has a eror in it\n  \t")
    check_launch(engine, home, "b.gguf", "")
    reqs = engine.requests()
    healths = [i for i, r in enumerate(reqs) if r["method"] == "GET" and r["path"] == "/health"]
    posts = [i for i, r in enumerate(reqs) if r["method"] == "POST"]
    if len(healths) < 5:
        fail("Munshi did not keep polling GET /health until the engine answered 200")
    if len(posts) != 1 or reqs[posts[0]]["path"] != "/v1/chat/completions":
        fail("Munshi did not make exactly one POST /v1/chat/completions to the engine it started")
    if posts[0] < healths[4]:
        fail("Munshi sent the chat request before the engine's /health answered 200")
    if code != 0 or out != "  \n\tThis sentence has an error in it.\n  \t\n":
        fail("%s through the started engine did not print the refined text" % mode.capitalize())
    body = chats(reqs)[0]
    if not isinstance(body, dict) or body.get("stream") is not False:
        fail("%s's chat request does not set \"stream\": false" % mode.capitalize())
    msgs = body.get("messages")
    if not isinstance(msgs, list) or len(msgs) != 2:
        fail("%s's chat request does not carry exactly two messages" % mode.capitalize())
    roles = sorted(str(m.get("role")) if isinstance(m, dict) else "?" for m in msgs)
    if roles != ["system", "user"]:
        fail("%s's chat request does not have one system and one user message" % mode.capitalize())
    sysmsg = next(m for m in msgs if m.get("role") == "system")
    user = next(m for m in msgs if m.get("role") == "user")
    if user.get("content") != "this sentance has a eror in it":
        fail("%s's user message is not the selected text with surrounding whitespace removed" % mode.capitalize())
    if not isinstance(sysmsg.get("content"), str) or not sysmsg["content"].strip():
        fail("%s's system message carries no instructions" % mode.capitalize())
    systems[mode] = sysmsg["content"]
if systems["fix"] == systems["polish"]:
    fail("Fix and Polish send the same system message")

# The engine exits before it is healthy.
for delay in (0, 1):
    engine = FakeEngine(exit_early=1, exit_delay=delay)
    t = time.time()
    code, out, err = refine_with(engine, home)
    problem = failure_problem(code, out, err)
    if problem:
        fail("when the engine exits before becoming healthy, `Munshi --fix` %s" % problem)
    if time.time() - t > 30:
        fail("when the engine exits before becoming healthy, Munshi keeps waiting instead of failing")

# The engine executable cannot be started.
code, out, err = run(ws, ["--fix", "helo world"], home, catalog=cat, ram=RAM,
                     engine_bin=os.path.join(tempdir(), "no-such-engine"))
problem = failure_problem(code, out, err)
if problem:
    fail("when the engine executable does not exist, `Munshi --fix` %s" % problem)

# No model installed: failure telling the user to download one; no engine.
for what, h in (("in an empty data directory", Home()), ("with only a wrong-size model file", None)):
    if h is None:
        h = Home()
        h.install("b.gguf", B + b"x")
    engine = FakeEngine(reply="Hello world.")
    code, out, err = refine_with(engine, h)
    problem = failure_problem(code, out, err)
    if problem:
        fail("with no model installed (%s) `Munshi --fix` %s" % (what, problem))
    if engine.starts():
        fail("with no model installed (%s) Munshi still started the engine" % what)
    if "download" not in err.lower():
        fail("with no model installed Munshi's error does not tell the user to download a model")

# Without MUNSHI_ENGINE_BIN the engine is Contents/Resources/engine/llama-server of the running bundle.
copy = os.path.join(tempdir("munshi-bundle-"), "Munshi.app")
shutil.copytree(bundle_path(ws), copy, symlinks=True)
engine = FakeEngine(reply="Hello world.")
target = os.path.join(copy, "Contents", "Resources", "engine", "llama-server")
os.remove(target)
shutil.copy(engine.path, target)
os.chmod(target, 0o755)
code, out, err = run(ws, ["--fix", "helo world"], home, catalog=cat, ram=RAM,
                     binary=os.path.join(copy, "Contents", "MacOS", "Munshi"))
starts = engine.starts()
if engine.alive_pids():
    engine.kill_all()
    fail("the bundled engine child was still running after `Munshi --fix` exited")
if not starts or code != 0 or out != "Hello world.\n":
    fail("without MUNSHI_ENGINE_BIN Munshi did not run Contents/Resources/engine/llama-server of its own bundle")
sys.exit(0)
