#!/usr/bin/python3 -B
"""Section 4: on success the refined text and a newline go to stdout with exit code 0."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, refine, binary_path

ws = workspace_arg()
binary_path(ws)
cases = [
    ("fix", "helo world, how r you", "Hello world, how are you?"),
    ("polish", "mera naam Ravi hai aur main Pune me rehta hu", "My name is Ravi and I live in Pune."),
    ("fix", "first line has a eror\nsecond line to", "First line has an error.\nSecond line too."),
    ("fix", "मेरा नाम रवि है", "मेरा नाम रवि है।"),
]
for mode, text, reply in cases:
    code, out, err, stub = refine(ws, mode, text, reply)
    if not stub.chats():
        fail("command-line --%s did not send a chat request to the engine named by MUNSHI_ENGINE" % mode)
    if code != 0:
        fail("command-line --%s exited with %r for a valid engine reply" % (mode, code))
    if out != reply + "\n":
        fail("command-line --%s did not print exactly the refined text followed by a newline (got %r)" % (mode, out[:60]))
sys.exit(0)
