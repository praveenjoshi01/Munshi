#!/usr/bin/python3 -B
"""Section 1: a Swift Package Manager package with no third-party packages, targeting macOS 13+,
with two targets: a library target MunshiCore (Sources/MunshiCore/) whose Swift sources import
nothing but Foundation and hold the selection-bar decision (its decision words appear in their code), and an executable target Munshi that depends on (and uses) MunshiCore."""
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

targets = {t.get("name"): t for t in pkg.get("targets", []) if isinstance(t, dict)}
others = sorted(n for n, t in targets.items() if n not in ("MunshiCore", "Munshi") and t.get("type") != "test")
if others:
    fail("the Swift package has targets other than MunshiCore and Munshi: %s" % ", ".join(map(str, others)))
core = targets.get("MunshiCore")
if core is None:
    fail("the Swift package has no target named MunshiCore")
if core.get("type") != "regular":
    fail("MunshiCore is not a library (regular) target")
app = targets.get("Munshi")
if app is None or app.get("type") != "executable":
    fail("the Swift package has no executable target named Munshi")


def norm(path, name):
    return os.path.normpath(path) if path else os.path.join("Sources", name)


if norm(core.get("path"), "MunshiCore") != os.path.join("Sources", "MunshiCore"):
    fail("the MunshiCore target's sources are not in Sources/MunshiCore/")


def dep_names(t):
    out = []
    for d in t.get("dependencies") or []:
        for kind in ("byName", "target", "product"):
            v = d.get(kind) if isinstance(d, dict) else None
            if isinstance(v, list) and v:
                out.append(v[0])
    return out


if "MunshiCore" not in dep_names(app):
    fail("the Munshi executable target does not depend on MunshiCore")
if "Munshi" in dep_names(core):
    fail("MunshiCore depends on the Munshi app target")


def strip_comments_and_strings(src, keep_strings=False):
    """Swift source with comments removed and string literals emptied (newlines kept)."""
    out, i, n = [], 0, len(src)
    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        if src.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if src.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif src.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    if src[i] == "\n":
                        out.append("\n")
                    i += 1
            continue
        m = re.match(r'(#*)("""|")', src[i:])
        if m and (m.group(1) or src[i] == '"'):
            hashes, quote = m.group(1), m.group(2)
            end = quote + hashes
            start = i
            i += len(m.group(0))
            while i < n:
                if not hashes and src[i] == "\\":
                    i += 2
                    continue
                if src.startswith(end, i):
                    i += len(end)
                    break
                if src[i] == "\n" and not keep_strings:
                    out.append("\n")
                i += 1
            out.append(src[start:i] if keep_strings else '""')
            continue
        out.append(src[i])
        i += 1
    return "".join(out)


IMPORT = re.compile(r"^\s*(?:@\w+(?:\([^)\n]*\))?\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func|actor)\s+)?([A-Za-z_]\w*)", re.M)


def swift_files(d):
    out = []
    for base, dirs, names in os.walk(d):
        for name in names:
            if name.endswith(".swift"):
                out.append(os.path.join(base, name))
    return sorted(out)


core_dir = os.path.join(ws, "Sources", "MunshiCore")
core_files = swift_files(core_dir)
if not core_files:
    fail("Sources/MunshiCore/ has no Swift source files")
for path in core_files:
    with open(path, encoding="utf-8", errors="replace") as f:
        code = strip_comments_and_strings(f.read()).replace(";", "\n")
    for module in IMPORT.findall(code):
        if module != "Foundation":
            fail("MunshiCore source %s imports %s (only Foundation is allowed)" % (os.path.relpath(path, ws), module))
    for line in code.splitlines():
        if re.match(r"\s*#\s*(import|include)\b", line):
            fail("MunshiCore source %s includes non-Swift headers" % os.path.relpath(path, ws))

# Section 9: the selection-bar decision lives in MunshiCore (its decision words are in its code).
core_code = ""
for path in core_files:
    with open(path, encoding="utf-8", errors="replace") as f:
        core_code += strip_comments_and_strings(f.read(), keep_strings=True) + "\n"
for word in ("own_app", "not_editable", "too_long"):
    if word not in core_code:
        fail("the selection-bar decision is not in MunshiCore (its code never mentions %s)" % word)

app_dir = os.path.join(ws, norm(app.get("path"), "Munshi"))
uses_core = False
for path in swift_files(app_dir):
    with open(path, encoding="utf-8", errors="replace") as f:
        code = strip_comments_and_strings(f.read()).replace(";", "\n")
    if "MunshiCore" in IMPORT.findall(code):
        uses_core = True
if not uses_core:
    fail("no source file of the Munshi app target imports MunshiCore")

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
