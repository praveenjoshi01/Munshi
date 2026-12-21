"""Shared helpers for the Munshi black-box checks (stdlib only).

- Stub: a fake local model engine (GET /api/tags, POST /api/chat) that records every request.
- run_cli: runs the built binary in command-line mode against an engine URL, with an isolated
  home directory so that no saved preference of the real user can influence the result.
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BUNDLE_REL = os.path.join("build", "Munshi.app")
BINARY_REL = os.path.join(BUNDLE_REL, "Contents", "MacOS", "Munshi")


def fail(reason):
    """Print the one-line reason (last line of stdout) and exit non-zero."""
    sys.stdout.flush()
    print(" ".join(str(reason).split()))
    sys.exit(1)


def workspace_arg():
    if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
        fail("check was not given a workspace directory")
    return os.path.abspath(sys.argv[1])


def binary_path(ws):
    path = os.path.join(ws, BINARY_REL)
    if not (os.path.isfile(path) and os.access(path, os.X_OK)):
        fail("build/Munshi.app/Contents/MacOS/Munshi does not exist or is not executable (did the build succeed?)")
    return path


def free_port(family=socket.AF_INET, host="127.0.0.1"):
    s = socket.socket(family, socket.SOCK_STREAM)
    s.bind((host, 0))
    port = s.getsockname()[1]
    s.close()
    return port


def chat_reply(content):
    return 200, {"model": "x", "message": {"role": "assistant", "content": content}, "done": True}


class Stub:
    """Fake engine.

    models: list of model names for /api/tags (or None to return 404 on /api/tags).
    chat: callable(request_json) -> (status, json_obj_or_bytes), or a plain string reply content.
    """

    def __init__(self, models=("gemma3:4b",), chat="OK", hosts=("127.0.0.1",), port=None):
        self.models = list(models) if models is not None else None
        self.chat = chat
        self.requests = []
        self.lock = threading.Lock()
        self.servers = []
        self.hosts = hosts
        self.port = port

    # -- server -----------------------------------------------------------------------
    def _handler(self):
        stub = self

        class H(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def _record(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length) if length else b""
                if not length and self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                    chunks = []
                    while True:
                        size = int(self.rfile.readline().strip() or b"0", 16)
                        if size == 0:
                            self.rfile.readline()
                            break
                        chunks.append(self.rfile.read(size))
                        self.rfile.readline()
                    body = b"".join(chunks)
                entry = {"method": self.command, "path": self.path,
                         "headers": dict(self.headers.items()), "body": body}
                with stub.lock:
                    stub.requests.append(entry)
                return entry

            def _send(self, status, obj):
                data = obj if isinstance(obj, (bytes, bytearray)) else json.dumps(obj).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                self._record()
                path = self.path.split("?")[0].rstrip("/")
                if path.endswith("/api/tags") and stub.models is not None:
                    self._send(200, {"models": [{"name": n, "model": n} for n in stub.models]})
                elif path.endswith("/api/version"):
                    self._send(200, {"version": "0.0.0"})
                else:
                    self._send(404, {"error": "not found"})

            def do_HEAD(self):
                self._record()
                self.send_response(200)
                self.send_header("Content-Length", "0")
                self.end_headers()

            def do_POST(self):
                entry = self._record()
                path = self.path.split("?")[0].rstrip("/")
                if not path.endswith("/api/chat"):
                    self._send(404, {"error": "not found"})
                    return
                try:
                    req = json.loads(entry["body"].decode("utf-8"))
                except Exception:
                    req = None
                if callable(stub.chat):
                    status, obj = stub.chat(req)
                else:
                    status, obj = chat_reply(stub.chat)
                self._send(status, obj)

        return H

    def start(self):
        handler = self._handler()
        for host in self.hosts:
            family = socket.AF_INET6 if ":" in host else socket.AF_INET

            class Server(ThreadingHTTPServer):
                address_family = family
                daemon_threads = True

            if self.port is None:
                self.port = free_port(family, host)
            srv = Server((host, self.port), handler)
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            self.servers.append(srv)
        return self

    def stop(self):
        for s in self.servers:
            s.shutdown()
            s.server_close()

    @property
    def url(self):
        return "http://127.0.0.1:%d" % self.port

    # -- inspection -------------------------------------------------------------------
    def chats(self):
        out = []
        for r in self.requests:
            if r["method"] == "POST" and r["path"].split("?")[0].rstrip("/").endswith("/api/chat"):
                try:
                    out.append(json.loads(r["body"].decode("utf-8")))
                except Exception:
                    out.append(None)
        return out

    def __enter__(self):
        return self.start()

    def __exit__(self, *a):
        self.stop()


_HOME = None


def isolated_home():
    """A throw-away home directory so that saved preferences of the real user never apply."""
    global _HOME
    if _HOME is None:
        _HOME = tempfile.mkdtemp(prefix="munshi-check-home-")
        os.makedirs(os.path.join(_HOME, "Library", "Preferences"), exist_ok=True)
        import atexit
        atexit.register(shutil.rmtree, _HOME, True)
    return _HOME


def base_env(engine):
    env = {k: v for k, v in os.environ.items() if not k.startswith("MUNSHI_")}
    home = isolated_home()
    env["HOME"] = home
    env["CFFIXED_USER_HOME"] = home
    if engine is not None:
        env["MUNSHI_ENGINE"] = engine
    return env


def run_cli(ws, mode, text, engine, timeout=60):
    """Runs `Munshi --<mode> <text>`; returns (exit code, stdout, stderr) as text."""
    binary = binary_path(ws)
    try:
        p = subprocess.run([binary, "--" + mode, text], env=base_env(engine), capture_output=True,
                           timeout=timeout, stdin=subprocess.DEVNULL, cwd=isolated_home())
    except subprocess.TimeoutExpired:
        fail("command-line %s did not finish within %d seconds" % (mode, timeout))
    return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")


def refine(ws, mode, text, reply, models=("gemma3:4b",)):
    """Runs one refinement against a fresh stub whose chat reply content is `reply`.
    Returns (code, stdout, stderr, stub)."""
    with Stub(models=models, chat=reply) as stub:
        code, out, err = run_cli(ws, mode, text, stub.url)
    return code, out, err, stub


def is_failure(code, out, err):
    """Section 4 failure: exit 1, nothing on stdout, a one-line message on stderr."""
    return code == 1 and out == "" and len([l for l in err.splitlines() if l.strip()]) == 1


def describe(code, out, err):
    return "exit %r, stdout %r, stderr %r" % (code, out[:80], err.strip()[:80])


def saved_model():
    """The model the real user picked from the menu, if any (read-only; never modified)."""
    try:
        p = subprocess.run(["/usr/bin/defaults", "read", "app.munshi.mac", "model"],
                           capture_output=True, text=True, timeout=10)
        return p.stdout.strip() if p.returncode == 0 and p.stdout.strip() else None
    except Exception:
        return None


PREFERRED = ["gemma3:4b", "gemma3:12b", "gemma3:27b"]


def expected_model(installed):
    """Section 5 model choice for an installed list (honouring a still-installed saved pick)."""
    saved = saved_model()
    if saved and saved in installed:
        return saved
    for name in PREFERRED:
        if name in installed:
            return name
    return installed[0] if installed else None


def failure_problem(code, out, err):
    """None if (code, out, err) is a proper section-4 failure, else what was wrong with it."""
    if code == 0:
        return "reported success"
    if out != "":
        return "printed text on stdout although it failed"
    if code != 1:
        return "exited with status %r instead of 1" % code
    if len([l for l in err.splitlines() if l.strip()]) != 1:
        return "did not write exactly a one-line message to stderr"
    return None
