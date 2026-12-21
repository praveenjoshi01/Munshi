#!/usr/bin/python3 -B
"""Section 5: model choice from GET /api/tags: first installed of gemma3:4b, gemma3:12b, gemma3:27b
in that order of preference, otherwise the first model listed."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, refine, binary_path, expected_model

ws = workspace_arg()
binary_path(ws)
lists = [
    ["llama3.2:3b", "gemma3:12b", "gemma3:4b", "gemma3:27b"],
    ["qwen2.5:7b", "gemma3:27b", "gemma3:12b"],
    ["mistral:7b", "gemma3:27b", "phi4:14b"],
    ["phi4:14b", "mistral:7b", "gemma3:1b"],
    ["only-one:latest"],
]
for installed in lists:
    want = expected_model(installed)
    code, out, err, stub = refine(ws, "fix", "helo there", "Hello there.", models=installed)
    if not any(r["method"] == "GET" and r["path"].split("?")[0] == "/api/tags" for r in stub.requests):
        fail("Munshi did not ask the engine for installed models (GET /api/tags)")
    chats = stub.chats()
    if not chats:
        fail("Munshi sent no chat request when models %s were installed" % ", ".join(installed))
    got = chats[-1].get("model") if isinstance(chats[-1], dict) else None
    if got != want:
        fail("with models %s installed Munshi used %r instead of %r" % (", ".join(installed), got, want))
    if code != 0 or out != "Hello there.\n":
        fail("refinement failed although models %s were installed" % ", ".join(installed))
sys.exit(0)
