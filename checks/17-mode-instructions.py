#!/usr/bin/python3 -B
"""Sections 3 and 7: each mode's system message carries that mode's instructions: Fix is about
correcting (spelling/grammar/punctuation/capitalisation), Polish is about clear professional English."""
import os, re, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, refine, binary_path, chats

ws = workspace_arg()
binary_path(ws)

def system_of(mode):
    code, out, err, stub = refine(ws, mode, "yeh ek tst hai", "Yeh ek test hai.")
    for body in chats(stub.requests):
        for m in (body or {}).get("messages", []) or []:
            if isinstance(m, dict) and m.get("role") == "system" and isinstance(m.get("content"), str):
                return m["content"].lower()
    fail("--%s sent no system message to the engine" % mode)

fix = system_of("fix")
polish = system_of("polish")
if not re.search(r"spell|grammar|punctuat|capitali[sz]|correct|proofread", fix):
    fail("the Fix system message does not instruct the model to correct spelling, grammar, punctuation or capitalisation")
if "english" not in polish:
    fail("the Polish system message does not ask for English")
if not re.search(r"spell|grammar|punctuat|capitali[sz]|correct|proofread", fix) or fix == polish:
    fail("Fix and Polish send the same instructions")
sys.exit(0)
