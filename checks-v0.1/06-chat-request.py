#!/usr/bin/python3 -B
"""Section 5: the POST /api/chat request: model, stream false, exactly a system and a user message,
user content = input trimmed; Fix and Polish system messages differ."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, refine, binary_path

ws = workspace_arg()
binary_path(ws)
systems = {}
for mode in ("fix", "polish"):
    text = "  \n\tthis sentance has a eror in it\n  \t"
    core = "this sentance has a eror in it"
    code, out, err, stub = refine(ws, mode, text, "This sentence has an error in it.", models=["zz-only-model:1b"])
    posts = [r for r in stub.requests if r["method"] == "POST"]
    chats = stub.chats()
    if len(chats) != 1:
        fail("%s made %d chat requests to the engine instead of one" % (mode.capitalize(), len(chats)))
    req = posts[-1]
    if req["path"].split("?")[0] != "/api/chat":
        fail("%s posted to %r instead of /api/chat" % (mode.capitalize(), req["path"]))
    body = chats[0]
    if not isinstance(body, dict):
        fail("%s's chat request body is not a JSON object" % mode.capitalize())
    if body.get("model") != "zz-only-model:1b":
        fail("%s's chat request did not name the only installed model" % mode.capitalize())
    if body.get("stream") is not False:
        fail("%s's chat request does not set \"stream\": false" % mode.capitalize())
    msgs = body.get("messages")
    if not isinstance(msgs, list) or len(msgs) != 2:
        fail("%s's chat request does not carry exactly two messages" % mode.capitalize())
    roles = [m.get("role") if isinstance(m, dict) else None for m in msgs]
    if sorted(map(str, roles)) != ["system", "user"]:
        fail("%s's chat request messages have roles %r instead of one system and one user message" % (mode.capitalize(), roles))
    sysmsg = next(m for m in msgs if m.get("role") == "system")
    usermsg = next(m for m in msgs if m.get("role") == "user")
    if not isinstance(sysmsg.get("content"), str) or not sysmsg["content"].strip():
        fail("%s's system message carries no instructions" % mode.capitalize())
    if usermsg.get("content") != core:
        fail("%s's user message is not the selected text with surrounding whitespace removed" % mode.capitalize())
    if code != 0:
        fail("%s failed for a valid engine reply" % mode.capitalize())
    systems[mode] = sysmsg["content"]
if systems["fix"] == systems["polish"]:
    fail("Fix and Polish send the same system message")
sys.exit(0)
