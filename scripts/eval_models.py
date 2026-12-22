#!/usr/bin/env python3
"""Measures how well models do Fix and Polish on the shared test sentences (core/eval/sentences.json).

Runs the real Munshi pipeline (the built app's --fix / --polish) against each model, served by the
bundled llama.cpp runtime on 127.0.0.1. Nothing leaves the machine.

    python3 scripts/eval_models.py models/gemma-3-4b-it-qat-Q4_0.gguf [more.gguf ...]
    python3 scripts/eval_models.py --engine http://127.0.0.1:8080      # an engine already running

Per case and mode the outcome is:
  pass      the reply is an edit and meets the case's rules
  held      Munshi refused the reply (edit check) and left the text unchanged: safe, but no help
  fail      Munshi would have pasted a wrong reply (an answer, a translation, lost facts...)
A results file is written to eval-results/<model>.json.
"""
import argparse, json, os, re, socket, subprocess, sys, tempfile, time, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP_BIN = os.environ.get("MUNSHI_EVAL_APP") or os.path.join(ROOT, "build", "Munshi.app", "Contents", "MacOS", "Munshi")
ENGINE = os.path.join(ROOT, "vendor", "engine", "llama-server")

# Phrases that show the model talked to the user instead of editing (unless the text itself has them).
ANSWER_PHRASES = [r"please (?:provide|share|send|paste) (?:me )?(?:the|your) (?:text|passage|content|original)", r"\bhere(?:'s| is| are)\b", r"^(?:sure|certainly|okay)[,.!]?\s+(?:here|please|i\b)",
                  r"\bi(?:'d| would) be happy\b", r"\bas an ai\b", r"\bi can(?:not|'t)? help\b",
                  r"\byou would like me to\b", r"\bthe (?:corrected|rewritten|polished) (?:text|passage|version)\b"]


def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); p = s.getsockname()[1]; s.close(); return p


def start_engine(model):
    port = free_port()
    log = tempfile.NamedTemporaryFile(prefix="munshi-eval-", suffix=".log", delete=False)
    proc = subprocess.Popen([ENGINE, "-m", model, "--host", "127.0.0.1", "--port", str(port), "-c", "4096", "--reasoning", "off"],
                            stdout=log, stderr=log)
    url = "http://127.0.0.1:%d" % port
    for _ in range(240):
        try:
            if urllib.request.urlopen(url + "/health", timeout=2).status == 200:
                return proc, url
        except Exception:
            pass
        if proc.poll() is not None:
            sys.exit("the engine exited while loading %s (log: %s)" % (model, log.name))
        time.sleep(0.5)
    proc.terminate(); sys.exit("the engine did not become ready for %s" % model)


def judge(case, mode, text, code, out, err):
    if code != 0:
        if "not an edit" in err:
            return "held", "refused by the edit check"
        return "fail", "error: " + err.strip().splitlines()[-1][:120] if err.strip() else "error"
    rules = case.get(mode, {})
    for pat in rules.get("not", []):
        if re.search(pat, out, re.I | re.M):
            return "fail", "matched forbidden /%s/" % pat
    for pat in ANSWER_PHRASES:
        if re.search(pat, out, re.I | re.M) and not re.search(pat, text, re.I | re.M):
            return "fail", "talks to the user (/%s/)" % pat
    for pat in rules.get("must", []):
        if not re.search(pat, out, re.I | re.M):
            return "fail", "missing /%s/" % pat
    return "pass", ""


def evaluate(url, label, cases, only=None):
    env = dict(os.environ, MUNSHI_ENGINE=url, MUNSHI_HOME=tempfile.mkdtemp(prefix="munshi-eval-home-"))
    results, tally = [], {}
    for case in cases:
        if only and case["id"] not in only:
            continue
        for mode in case.get("modes", ["fix", "polish"]):
            t0 = time.time()
            p = subprocess.run([APP_BIN, "--" + mode, case["text"]], capture_output=True, text=True, env=env, timeout=300)
            secs = time.time() - t0
            out = p.stdout.rstrip("\n")
            verdict, why = judge(case, mode, case["text"], p.returncode, out, p.stderr)
            tally.setdefault(mode, {"pass": 0, "held": 0, "fail": 0})[verdict] += 1
            results.append({"id": case["id"], "mode": mode, "verdict": verdict, "why": why,
                            "text": case["text"], "reply": out, "seconds": round(secs, 2)})
            mark = {"pass": "✓", "held": "·", "fail": "✗"}[verdict]
            print("  %s %-7s %-20s %5.1fs  %s%s" % (mark, mode, case["id"], secs, json.dumps(out, ensure_ascii=False)[:110],
                                                   ("   <- " + why) if why else ""))
    print("\n  %s" % label)
    for mode, t in tally.items():
        n = sum(t.values())
        print("    %-7s pass %2d/%d   held %d   fail %d" % (mode, t["pass"], n, t["held"], t["fail"]))
    return {"model": label, "tally": tally, "results": results}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("models", nargs="*", help="GGUF model files")
    ap.add_argument("--engine", help="URL of an engine already running on this machine")
    ap.add_argument("--only", help="comma-separated case ids")
    a = ap.parse_args()
    if not os.access(APP_BIN, os.X_OK):
        sys.exit("build Munshi first (scripts/build.sh)")
    with open(os.path.join(ROOT, "core", "eval", "sentences.json"), encoding="utf-8") as f:
        cases = json.load(f)["cases"]
    only = set(a.only.split(",")) if a.only else None
    os.makedirs(os.path.join(ROOT, "eval-results"), exist_ok=True)
    targets = [(None, a.engine)] if a.engine else [(m, None) for m in a.models]
    if not targets:
        ap.error("give model files or --engine")
    for model, url in targets:
        label = os.path.basename(model) if model else url
        print("== %s" % label)
        proc = None
        if model:
            proc, url = start_engine(model)
        try:
            report = evaluate(url, label, cases, only)
            if proc:
                rss = subprocess.run(["ps", "-o", "rss=", "-p", str(proc.pid)], capture_output=True, text=True).stdout.strip()
                if rss:
                    report["engine_rss_gb"] = round(int(rss) / 1048576, 2)
                    print("    engine memory: %.1f GB" % report["engine_rss_gb"])
            secs = [r["seconds"] for r in report["results"]]
            report["median_seconds"] = sorted(secs)[len(secs) // 2] if secs else None
            print("    median time per request: %ss" % report["median_seconds"])
        finally:
            if proc:
                proc.terminate(); proc.wait(timeout=10)
        name = re.sub(r"[^A-Za-z0-9._-]+", "_", label.replace(".gguf", "")) + ".json"
        with open(os.path.join(ROOT, "eval-results", name), "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
