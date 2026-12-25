#!/usr/bin/python3 -B
"""Section 2: the built bundle's Info.plist."""
import os, plistlib, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg

ws = workspace_arg()
path = os.path.join(ws, "build", "Munshi.app", "Contents", "Info.plist")
if not os.path.isfile(path):
    fail("build/Munshi.app/Contents/Info.plist does not exist (did the build succeed?)")
try:
    with open(path, "rb") as f:
        pl = plistlib.load(f)
except Exception:
    fail("the bundle's Info.plist is not a readable property list")

for key, want in (("CFBundleName", "Munshi"), ("CFBundleExecutable", "Munshi"),
                  ("CFBundleIdentifier", "app.munshi.mac"), ("CFBundleShortVersionString", "0.3.0"),
                  ("CFBundleIconFile", "AppIcon")):
    if pl.get(key) != want:
        fail("Info.plist %s is %r instead of %r" % (key, pl.get(key), want))
if pl.get("LSUIElement") not in (True, "1", "YES", "true", 1):
    fail("Info.plist LSUIElement is not true (the app would show a Dock icon)")

services = pl.get("NSServices")
if not isinstance(services, list) or len(services) != 2:
    fail("Info.plist does not declare exactly two NSServices")
found = {}
for s in services:
    if not isinstance(s, dict):
        fail("an NSServices entry is not a dictionary")
    item = s.get("NSMenuItem")
    title = item.get("default") if isinstance(item, dict) else None
    found[title] = s
expected = {"Munshi: Fix": "fixService", "Munshi: Polish": "polishService"}
if set(found) != set(expected):
    fail("the two services' menu titles are %r instead of 'Munshi: Fix' and 'Munshi: Polish'" % sorted(map(str, found)))
for title, message in expected.items():
    s = found[title]
    if s.get("NSMessage") != message:
        fail("service %r has message %r instead of %r" % (title, s.get("NSMessage"), message))
    if s.get("NSPortName") != "Munshi":
        fail("service %r has port name %r instead of 'Munshi'" % (title, s.get("NSPortName")))
    for k in ("NSSendTypes", "NSReturnTypes"):
        v = s.get(k)
        if not isinstance(v, list) or "NSStringPboardType" not in v:
            fail("service %r does not list NSStringPboardType in %s" % (title, k))
    if str(s.get("NSTimeout")) != "120000":
        fail("service %r has NSTimeout %r instead of 120000" % (title, s.get("NSTimeout")))

cid = pl.get("MunshiGoogleClientID", None)
if not isinstance(cid, str):
    fail("Info.plist MunshiGoogleClientID is missing or not a string")
cfg = os.path.join(ws, "config", "google_client_id.txt")
configured = ""
if os.path.isfile(cfg):
    with open(cfg, encoding="utf-8", errors="replace") as f:
        configured = f.read().strip()
if cid != configured:
    if configured:
        fail("MunshiGoogleClientID in the built bundle does not match config/google_client_id.txt")
    fail("MunshiGoogleClientID is not empty in a build without config/google_client_id.txt")
sys.exit(0)
