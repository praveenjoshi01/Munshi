#!/usr/bin/python3 -B
"""Section 2: config/google_client_id.txt (whitespace stripped) is written into the built bundle's
MunshiGoogleClientID; the source files are not modified; without the file the key is empty.
Works on a throw-away copy of the workspace, so the workspace itself is never touched."""
import hashlib, os, plistlib, shutil, subprocess, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg

ws = workspace_arg()
SKIP_TOP = {"build", ".build", ".git", "config", ".swiftpm", "models"}


def skipped(name):
    # Build outputs, the checks (current and archived) and other workspaces are not part of the build.
    return name in SKIP_TOP or name.startswith("checks") or name.startswith("workspace-")

CLIENT_ID = "1234567890-munshicheckabc.apps.googleusercontent.com"

tmp = tempfile.mkdtemp(prefix="munshi-check-cid-")
try:
    copy = os.path.join(tmp, "ws")
    shutil.copytree(ws, copy, symlinks=True,
                    ignore=lambda d, names: [n for n in names if os.path.samefile(d, ws) and skipped(n)])
    if os.path.isdir(os.path.join(ws, "config")):
        shutil.copytree(os.path.join(ws, "config"), os.path.join(copy, "config"), symlinks=True)
        try:
            os.remove(os.path.join(copy, "config", "google_client_id.txt"))
        except FileNotFoundError:
            pass
    os.makedirs(os.path.join(copy, "config"), exist_ok=True)
    cfg = os.path.join(copy, "config", "google_client_id.txt")
    with open(cfg, "w") as f:
        f.write("  \n\t" + CLIENT_ID + " \n\n")

    def snapshot():
        out = {}
        for base, dirs, names in os.walk(copy):
            rel = os.path.relpath(base, copy)
            if rel == ".":
                dirs[:] = [d for d in dirs if d not in ("build", ".build", ".swiftpm")]
            for n in names:
                p = os.path.join(base, n)
                if os.path.islink(p) or not os.path.isfile(p):
                    continue
                with open(p, "rb") as fh:
                    out[os.path.relpath(p, copy)] = hashlib.sha256(fh.read()).hexdigest()
        return out

    def build():
        try:
            p = subprocess.run([os.path.join(copy, "scripts", "build.sh")], cwd=tmp,
                               capture_output=True, text=True, timeout=540)
        except (OSError, subprocess.TimeoutExpired) as e:
            print(e)
            return None
        if p.returncode != 0:
            print((p.stdout + p.stderr)[-2000:])
            return None
        info = os.path.join(copy, "build", "Munshi.app", "Contents", "Info.plist")
        try:
            with open(info, "rb") as f:
                return plistlib.load(f)
        except Exception:
            return {}

    before = snapshot()
    pl = build()
    if pl is None:
        fail("scripts/build.sh failed when config/google_client_id.txt was present")
    if pl.get("MunshiGoogleClientID") != CLIENT_ID:
        fail("a build with config/google_client_id.txt did not put the whitespace-stripped client ID into the bundle's MunshiGoogleClientID")
    after = snapshot()
    changed = sorted(k for k in set(before) | set(after) if before.get(k) != after.get(k))
    if changed:
        fail("building with a client ID modified source files: %s" % ", ".join(changed[:3]))
    for rel in after:
        if rel.startswith("config" + os.sep):
            continue
        with open(os.path.join(copy, rel), "rb") as fh:
            if CLIENT_ID.encode() in fh.read():
                fail("building with a client ID wrote it into a source file (%s)" % rel)

    os.remove(cfg)
    pl = build()
    if pl is None:
        fail("scripts/build.sh failed after config/google_client_id.txt was removed")
    if pl.get("MunshiGoogleClientID") != "":
        fail("after removing config/google_client_id.txt and rebuilding, MunshiGoogleClientID is not empty")
finally:
    shutil.rmtree(tmp, ignore_errors=True)
sys.exit(0)
