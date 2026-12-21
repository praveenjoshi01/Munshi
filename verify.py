#!/usr/bin/env python3
"""Verifier: runs the frozen checks against a workspace and reports failures by name only.

    python3 verify.py <workspace-dir>

Each check is an executable `checks/NN-name.*` that takes the workspace path as its only
argument, exits 0 on pass, and on failure prints a one-line reason as its LAST line.
`checks/FROZEN.sha256` lists the sha256 of every file under checks/; if anything differs,
the verifier refuses to run. No check source is ever printed.
"""
import hashlib
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
CHECKS = os.path.join(ROOT, "checks")
MANIFEST = os.path.join(CHECKS, "FROZEN.sha256")
TIMEOUT = 600


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def files_under_checks():
    out = []
    for base, dirs, names in os.walk(CHECKS):
        dirs[:] = sorted(d for d in dirs if d != "__pycache__")
        for name in sorted(names):
            path = os.path.join(base, name)
            if path != MANIFEST and name != ".DS_Store":
                out.append(os.path.relpath(path, CHECKS))
    return sorted(out)


def frozen_ok():
    if not os.path.isfile(MANIFEST):
        return "checks are not frozen (no checks/FROZEN.sha256)"
    expected = {}
    with open(MANIFEST) as f:
        for line in f:
            if line.strip():
                digest, rel = line.split(None, 1)
                expected[rel.strip()] = digest
    actual = {rel: sha256(os.path.join(CHECKS, rel)) for rel in files_under_checks()}
    if actual != expected:
        return "checks differ from the frozen manifest"
    return None


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "--freeze":
        with open(MANIFEST, "w") as f:
            for rel in files_under_checks():
                f.write(f"{sha256(os.path.join(CHECKS, rel))}  {rel}\n")
        print(f"frozen {len(files_under_checks())} files")
        return 0
    if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
        print("usage: verify.py <workspace-dir> | --freeze")
        return 2
    problem = frozen_ok()
    if problem:
        print(f"REFUSED: {problem}")
        return 2

    workspace = os.path.abspath(sys.argv[1])
    checks = [n for n in sorted(os.listdir(CHECKS))
              if n[:2].isdigit() and os.access(os.path.join(CHECKS, n), os.X_OK)]
    failures = []
    for name in checks:
        label = os.path.splitext(name)[0]
        try:
            run = subprocess.run([os.path.join(CHECKS, name), workspace], cwd=CHECKS,
                                 capture_output=True, text=True, timeout=TIMEOUT)
            if run.returncode != 0:
                lines = [l.strip() for l in run.stdout.splitlines() if l.strip()]
                failures.append((label, (lines[-1] if lines else "no reason given")[:200]))
        except subprocess.TimeoutExpired:
            failures.append((label, "timed out"))

    print(f"{len(checks) - len(failures)} of {len(checks)} checks passed")
    for label, reason in failures:
        print(f"FAIL {label}: {reason}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
