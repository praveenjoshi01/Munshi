#!/usr/bin/python3 -B
"""Section 5: MUNSHI_ENGINE overrides the engine URL; hosts 127.0.0.1, localhost and ::1 work,
any other host is a failure and no request at all is made."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Stub, run_cli, failure_problem

ws = workspace_arg()
binary_path(ws)
TEXT = "helo world"
REPLY = "Hello world."

with Stub(models=["gemma3:4b"], chat=REPLY, hosts=("127.0.0.1", "::1")) as stub:
    for host in ("127.0.0.1", "localhost", "[::1]"):
        before = len(stub.chats())
        code, out, err = run_cli(ws, "fix", TEXT, "http://%s:%d" % (host, stub.port))
        if len(stub.chats()) != before + 1:
            fail("with MUNSHI_ENGINE on host %s Munshi did not send its chat request to that engine" % host.strip("[]"))
        if code != 0 or out != REPLY + "\n":
            fail("with MUNSHI_ENGINE on host %s the refinement did not succeed" % host.strip("[]"))

    for host in ("0.0.0.0", "127.1", "127.0.0.2", "[::ffff:127.0.0.1]"):
        before = len(stub.requests)
        code, out, err = run_cli(ws, "fix", TEXT, "http://%s:%d" % (host, stub.port))
        if len(stub.requests) != before:
            fail("with MUNSHI_ENGINE on non-local host %s Munshi still made a network request" % host.strip("[]"))
        problem = failure_problem(code, out, err)
        if problem:
            fail("with MUNSHI_ENGINE on non-local host %s Munshi %s" % (host.strip("[]"), problem))
sys.exit(0)
