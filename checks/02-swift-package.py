#!/usr/bin/python3 -B
"""Section 1: a Swift Package Manager package with no third-party packages, targeting macOS 13+."""
import json, os, re, subprocess, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path

ws = workspace_arg()
if not os.path.isfile(os.path.join(ws, "Package.swift")):
    fail("the workspace has no Package.swift (not a Swift package)")
try:
    p = subprocess.run(["swift", "package", "dump-package"], cwd=ws, capture_output=True, timeout=300)
    pkg = json.loads(p.stdout.decode())
except Exception:
    fail("the Swift package manifest could not be read by Swift Package Manager")
if pkg.get("dependencies"):
    fail("the Swift package declares package dependencies (third-party packages are not allowed)")
if not any(t.get("type") == "executable" for t in pkg.get("targets", [])):
    fail("the Swift package has no executable target")

binary = binary_path(ws)
otool = subprocess.run(["otool", "-L", binary], capture_output=True, text=True).stdout
libs = [l.split(" (")[0].strip() for l in otool.splitlines()[1:] if l.strip()]
if not any("libswiftCore" in l for l in libs):
    fail("the app binary is not a Swift program")
foreign = [l for l in libs if not (l.startswith("/System/") or l.startswith("/usr/lib/"))]
if foreign:
    fail("the app binary links non-system libraries: %s" % ", ".join(foreign))

out = subprocess.run(["otool", "-l", binary], capture_output=True, text=True).stdout
mins = re.findall(r"cmd LC_BUILD_VERSION.*?minos (\d+)(?:\.(\d+))?", out, re.S)
mins += re.findall(r"cmd LC_VERSION_MIN_MACOSX.*?version (\d+)(?:\.(\d+))?", out, re.S)
if not mins:
    fail("the app binary does not record a minimum macOS version")
for major, minor in mins:
    if (int(major), int(minor or 0)) > (13, 0):
        fail("the app binary requires macOS %s.%s, but it must run on macOS 13" % (major, minor or 0))
sys.exit(0)
