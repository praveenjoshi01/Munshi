#!/usr/bin/python3 -B
"""Section 8 (last point) / 5: the selected text is part of no request other than the POST /api/chat."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, refine

ws = workspace_arg()
binary_path(ws)
MARK = "Zqxwv"
text = "plese send the %s report to Ankit by monday" % MARK
for mode in ("fix", "polish"):
    code, out, err, stub = refine(ws, mode, text, "Please send the %s report to Ankit by Monday." % MARK)
    chats = 0
    for r in stub.requests:
        blob = (r["path"] + "\n" + "\n".join("%s: %s" % kv for kv in r["headers"].items())).encode() + b"\n" + r["body"]
        is_chat = r["method"] == "POST" and r["path"].split("?")[0] == "/api/chat"
        chats += is_chat
        if not is_chat and MARK.encode() in blob:
            fail("%s sent the selected text in a request other than POST /api/chat (%s %s)" % (mode.capitalize(), r["method"], r["path"].split("?")[0]))
        if is_chat and MARK.encode() in (r["path"] + "".join(r["headers"].values())).encode():
            fail("%s put the selected text in the chat request's URL or headers" % mode.capitalize())
    if chats != 1 or code != 0:
        fail("%s did not complete one chat request with the local engine" % mode.capitalize())
sys.exit(0)
