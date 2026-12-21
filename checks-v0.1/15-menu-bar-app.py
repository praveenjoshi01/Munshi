#!/usr/bin/python3 -B
"""Section 7: started with no arguments, the app stays running (menu-bar mode) until terminated,
and refines nothing on its own. Skipped for builds with a Google client ID (sign-in would open
a browser)."""
import os, plistlib, signal, subprocess, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Stub, base_env, isolated_home

ws = workspace_arg()
binary = binary_path(ws)
try:
    with open(os.path.join(ws, "build", "Munshi.app", "Contents", "Info.plist"), "rb") as f:
        if plistlib.load(f).get("MunshiGoogleClientID"):
            print("skipped: this build has a Google client ID")
            sys.exit(0)
except Exception:
    fail("the bundle's Info.plist cannot be read")

with Stub(models=["gemma3:4b"], chat="Should not be asked.") as stub:
    proc = subprocess.Popen([binary], env=base_env(stub.url), cwd=isolated_home(),
                            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            start_new_session=True)
    try:
        time.sleep(3)
        alive = proc.poll() is None
        code = proc.returncode
    finally:
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(5)
    if not alive:
        fail("the app started with no arguments exited after less than 3 seconds (status %r) instead of staying in the menu bar" % code)
    if stub.chats():
        fail("the app started with no arguments sent text to the engine without being asked")
sys.exit(0)
