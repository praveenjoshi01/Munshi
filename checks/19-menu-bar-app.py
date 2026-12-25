#!/usr/bin/python3 -B
"""Section 9: started with no arguments the app stays running. With no catalogue model installed
(none, or only a file of the wrong size) it shows the setup window, but downloads nothing and starts
no engine before any user action; with a model installed it starts no engine until first use. The
first-run windows open one at a time (never two windows at once). Whether the permission window
opens depends on the Accessibility permission of the binary, so it is not asserted. Skipped for
builds with a Google client ID (sign-in would start first)."""
import json, os, plistlib, signal, subprocess, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, entry, write_catalog, build_env, FakeEngine, Server, Response, LIB, fake_user_home

ws = workspace_arg()
binary = binary_path(ws)
try:
    with open(os.path.join(ws, "build", "Munshi.app", "Contents", "Info.plist"), "rb") as f:
        if plistlib.load(f).get("MunshiGoogleClientID"):
            print("skipped: this build has a Google client ID")
            sys.exit(0)
except Exception:
    fail("the bundle's Info.plist cannot be read")


def windows(pid):
    p = subprocess.run(["osascript", "-l", "JavaScript", os.path.join(LIB, "windows.js"), str(pid)],
                       capture_output=True, text=True, timeout=20)
    try:
        return json.loads(p.stdout)
    except Exception:
        return None


def count_windows(ws_list):
    return sum(1 for w in ws_list or [] if w.get("layer") == 0 and w.get("onscreen")
               and w["bounds"]["Width"] >= 150 and w["bounds"]["Height"] >= 100)


def has_window(ws_list):
    return any(w.get("layer") == 0 and w.get("onscreen") and w["bounds"]["Width"] >= 150 and w["bounds"]["Height"] >= 100
               for w in ws_list or [])


M = b"model-bytes"
with Server() as dl:
    dl.routes[("GET", "/m.gguf")] = Response(200, M)
    cat = write_catalog([entry("m", M, min_ram=4, rec_ram=4, url=dl.url() + "/m.gguf")])
    for state in ("none", "wrong size", "installed"):
        installed = state == "installed"
        home = Home()
        if installed:
            home.install("m.gguf", M)
        elif state == "wrong size":
            home.install("m.gguf", M + b"!")
        engine = FakeEngine(reply="Should not be asked.")
        proc = subprocess.Popen([binary], env=build_env(home, catalog=cat, engine_bin=engine, ram=8),
                                cwd=fake_user_home(), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, start_new_session=True)
        seen = None
        most = 0
        try:
            deadline = time.time() + 4
            while time.time() < deadline:
                time.sleep(0.5)
                if proc.poll() is not None:
                    break
                w = windows(proc.pid)
                most = max(most, count_windows(w))
                if not seen:
                    seen = has_window(w)
            alive = proc.poll() is None
            if alive and not seen:
                w = windows(proc.pid)
                most = max(most, count_windows(w))
                seen = has_window(w)
            code = proc.returncode
        finally:
            if proc.poll() is None:
                proc.send_signal(signal.SIGTERM)
                try:
                    proc.wait(5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(5)
            started = engine.starts()
            engine.kill_all()
        state = {"none": "with no model installed", "wrong size": "with only a wrong-size model file",
                 "installed": "with a model installed"}[state]
        if not alive:
            fail("the app started with no arguments %s exited (status %r) instead of staying in the menu bar" % (state, code))
        if dl.requests:
            fail("the app started %s contacted the download server before the user clicked Download" % state)
        if started:
            fail("the app started %s launched the engine before any refinement was asked for" % state)
        if not installed and not seen:
            fail("the app started %s did not show the first-run setup window" % state)
        if most > 1:
            fail("the app started %s showed %d windows at once (the first-run steps must come one at a time)" % (state, most))
sys.exit(0)
