"""Shared helpers for the Munshi v0.3 black-box checks (stdlib only).

- Server: a loopback HTTP server with configurable routes that records every request
  (used as an already-running engine for MUNSHI_ENGINE and as a model download server).
- FakeEngine: an executable stand-in for llama-server (MUNSHI_ENGINE_BIN) that records its argv,
  listens on the --port it is given, serves /health and /v1/chat/completions and logs requests.
- Sandbox: a throw-away MUNSHI_HOME / HOME for each run; run() starts the binary with it.
Nothing here ever touches the real ~/Library/Application Support/Munshi or port 11434.
"""
import atexit
import hashlib
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LIB = os.path.dirname(os.path.abspath(__file__))
_TEMP = []


def _cleanup():
    for d in _TEMP:
        shutil.rmtree(d, ignore_errors=True)


atexit.register(_cleanup)


def tempdir(prefix="munshi-check-"):
    d = os.path.realpath(tempfile.mkdtemp(prefix=prefix))
    _TEMP.append(d)
    return d


def fail(reason):
    """Print the one-line reason (last line of stdout) and exit non-zero."""
    kill_leftover_engines()
    sys.stdout.flush()
    print(" ".join(str(reason).split()))
    sys.exit(1)


def workspace_arg():
    if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
        fail("check was not given a workspace directory")
    return os.path.abspath(sys.argv[1])


def bundle_path(ws):
    return os.path.join(ws, "build", "Munshi.app")


def binary_path(ws):
    path = os.path.join(bundle_path(ws), "Contents", "MacOS", "Munshi")
    if not (os.path.isfile(path) and os.access(path, os.X_OK)):
        fail("build/Munshi.app/Contents/MacOS/Munshi does not exist or is not executable (did the build succeed?)")
    return path


def free_port(family=socket.AF_INET, host="127.0.0.1"):
    s = socket.socket(family, socket.SOCK_STREAM)
    s.bind((host, 0))
    port = s.getsockname()[1]
    s.close()
    return port


def sha256(data):
    return hashlib.sha256(data).hexdigest()


# ----------------------------------------------------------------------------------------------
# Loopback HTTP server
# ----------------------------------------------------------------------------------------------

class Response:
    """status, JSON-able or bytes body; mode: normal | drop (close half-way) | stall (pause half-way)."""

    def __init__(self, status=200, body=b"", mode="normal", content_type="application/octet-stream",
                 length=None):
        self.status = status
        if not isinstance(body, (bytes, bytearray)):
            body = json.dumps(body).encode()
            content_type = "application/json"
        self.body = bytes(body)
        self.mode = mode
        self.content_type = content_type
        self.length = length


def chat_body(content):
    return {"id": "x", "object": "chat.completion",
            "choices": [{"index": 0, "finish_reason": "stop",
                         "message": {"role": "assistant", "content": content}}]}


class Server:
    """routes: {(METHOD, path): Response | callable(request_dict) -> Response}."""

    def __init__(self, routes=None, hosts=("127.0.0.1",)):
        self.routes = dict(routes or {})
        self.requests = []
        self.lock = threading.Lock()
        self.servers = []
        self.hosts = hosts
        self.port = None
        self.stalled = threading.Event()
        self.release = threading.Event()

    def _handler(self):
        srv = self

        class H(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def _handle(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length) if length else b""
                req = {"method": self.command, "path": self.path.split("?")[0], "raw_path": self.path,
                       "headers": dict(self.headers.items()), "body": body}
                with srv.lock:
                    srv.requests.append(req)
                route = srv.routes.get((self.command, req["path"]))
                if route is None:
                    route = Response(404, {"error": "not found"})
                if callable(route):
                    route = route(req)
                data = route.body
                self.send_response(route.status)
                self.send_header("Content-Type", route.content_type)
                self.send_header("Content-Length", str(route.length if route.length is not None else len(data)))
                if route.mode != "normal":
                    self.send_header("Connection", "close")
                self.end_headers()
                if self.command == "HEAD":
                    return
                try:
                    if route.mode == "normal":
                        self.wfile.write(data)
                    elif route.mode == "drop":
                        self.wfile.write(data[: len(data) // 2])
                        self.wfile.flush()
                        self.close_connection = True
                        self.connection.shutdown(socket.SHUT_RDWR)
                    elif route.mode == "stall":
                        self.wfile.write(data[: len(data) // 2])
                        self.wfile.flush()
                        srv.stalled.set()
                        srv.release.wait(30)
                        self.wfile.write(data[len(data) // 2:])
                except OSError:
                    pass

            do_GET = do_POST = do_HEAD = do_PUT = do_DELETE = _handle

        return H

    def start(self):
        handler = self._handler()
        for host in self.hosts:
            family = socket.AF_INET6 if ":" in host else socket.AF_INET

            class S(ThreadingHTTPServer):
                address_family = family
                daemon_threads = True

            if self.port is None:
                self.port = free_port(family, host)
            s = S((host, self.port), handler)
            threading.Thread(target=s.serve_forever, daemon=True).start()
            self.servers.append(s)
        return self

    def stop(self):
        self.release.set()
        for s in self.servers:
            s.shutdown()
            s.server_close()

    def url(self, host="127.0.0.1"):
        return "http://%s:%d" % (host, self.port)

    def __enter__(self):
        return self.start()

    def __exit__(self, *a):
        self.stop()


def engine_server(reply="OK", hosts=("127.0.0.1",)):
    """An already-running engine (for MUNSHI_ENGINE) answering chat with `reply` content,
    or with a Response / callable."""
    route = reply if isinstance(reply, Response) or callable(reply) else Response(200, chat_body(reply))
    return Server({("POST", "/v1/chat/completions"): route,
                   ("GET", "/health"): Response(200, {"status": "ok"})}, hosts=hosts)


def chats(requests):
    out = []
    for r in requests:
        if r["method"] == "POST" and r["path"].rstrip("/").endswith("/v1/chat/completions"):
            try:
                out.append(json.loads(r["body"].decode("utf-8")))
            except Exception:
                out.append(None)
    return out


# ----------------------------------------------------------------------------------------------
# Fake engine executable
# ----------------------------------------------------------------------------------------------

FAKE_ENGINE = r'''#!/usr/bin/python3 -B
import json, os, signal, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
CONFIG = %(config)r
LOG = %(log)r
cfg = json.load(open(CONFIG))
lock = threading.Lock()
def log(rec):
    rec["t"] = time.time()
    with lock:
        with open(LOG, "a") as f:
            f.write(json.dumps(rec) + "\n")
args = sys.argv[1:]
log({"event": "start", "argv": args, "pid": os.getpid()})
def on_term(sig, frame):
    log({"event": "signal", "signal": sig, "pid": os.getpid()})
    os._exit(0)
signal.signal(signal.SIGTERM, on_term)
signal.signal(signal.SIGINT, on_term)
if cfg.get("exit_early") is not None:
    time.sleep(cfg.get("exit_delay", 0))
    log({"event": "exit", "pid": os.getpid()})
    sys.exit(cfg["exit_early"])
try:
    port = int(args[args.index("--port") + 1])
    host = args[args.index("--host") + 1]
except Exception:
    log({"event": "bad-args", "pid": os.getpid()})
    sys.exit(2)
health = {"n": 0}
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a):
        pass
    def _send(self, status, obj):
        data = obj.encode() if isinstance(obj, str) else json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def _req(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else b""
        log({"event": "request", "method": self.command, "path": self.path, "pid": os.getpid(),
             "headers": dict(self.headers.items()), "body": body.decode("utf-8", "replace")})
        return body
    def do_GET(self):
        self._req()
        if self.path.split("?")[0] == "/health":
            health["n"] += 1
            if health["n"] <= cfg.get("health_fail", 0):
                self._send(503, {"error": {"code": 503, "message": "Loading model"}})
            else:
                self._send(200, {"status": "ok"})
        else:
            self._send(404, {"error": "not found"})
    def do_POST(self):
        self._req()
        if self.path.split("?")[0] == "/v1/chat/completions":
            self._send(cfg.get("status", 200), cfg["reply"])
        else:
            self._send(404, {"error": "not found"})
class S(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
time.sleep(cfg.get("start_delay", 0))
S((host, port), H).serve_forever()
'''

_ENGINE_PIDS = set()


class FakeEngine:
    def __init__(self, reply="OK", status=200, health_fail=0, exit_early=None, exit_delay=0, start_delay=0,
                 body=None):
        self.dir = tempdir("munshi-fake-engine-")
        self.path = os.path.join(self.dir, "llama-server")
        self.config = os.path.join(self.dir, "config.json")
        self.log = os.path.join(self.dir, "log.jsonl")
        self.configure(reply=reply, status=status, health_fail=health_fail, exit_early=exit_early,
                       exit_delay=exit_delay, start_delay=start_delay, body=body)
        with open(self.path, "w") as f:
            f.write(FAKE_ENGINE % {"config": self.config, "log": self.log})
        os.chmod(self.path, 0o755)

    def configure(self, reply="OK", status=200, health_fail=0, exit_early=None, exit_delay=0, start_delay=0,
                  body=None):
        cfg = {"reply": body if body is not None else chat_body(reply), "status": status,
               "health_fail": health_fail, "exit_early": exit_early, "exit_delay": exit_delay,
               "start_delay": start_delay}
        with open(self.config, "w") as f:
            json.dump(cfg, f)

    def reset(self):
        self.kill_all()
        try:
            os.remove(self.log)
        except FileNotFoundError:
            pass

    def records(self):
        try:
            with open(self.log) as f:
                return [json.loads(l) for l in f if l.strip()]
        except FileNotFoundError:
            return []

    def starts(self):
        out = [r for r in self.records() if r["event"] == "start"]
        for r in out:
            _ENGINE_PIDS.add(r["pid"])
        return out

    def requests(self):
        out = []
        for r in self.records():
            if r["event"] == "request":
                r = dict(r)
                r["body"] = r["body"].encode()
                r["raw_path"] = r["path"]
                r["path"] = r["path"].split("?")[0]
                out.append(r)
        return out

    def alive_pids(self, grace=3.0):
        """Engine processes still running after `grace` seconds."""
        pids = [r["pid"] for r in self.starts()]
        deadline = time.time() + grace
        while True:
            alive = [p for p in pids if pid_alive(p)]
            if not alive or time.time() >= deadline:
                return alive
            time.sleep(0.1)

    def kill_all(self):
        for r in self.starts():
            try:
                os.kill(r["pid"], signal.SIGKILL)
            except OSError:
                pass


def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    # A zombie still answers kill(0); treat it as gone.
    try:
        st = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        return bool(st) and not st.startswith("Z")
    except Exception:
        return True


def kill_leftover_engines():
    for pid in list(_ENGINE_PIDS):
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass


atexit.register(kill_leftover_engines)


# ----------------------------------------------------------------------------------------------
# Catalogue and data directory
# ----------------------------------------------------------------------------------------------

def entry(id, content=b"model", url=None, min_ram=4, rec_ram=4, file=None, name=None, sha=None, size=None):
    return {"id": id, "name": name or ("Model " + id), "file": file or (id + ".gguf"),
            "url": url or ("https://models.invalid/" + id + ".gguf"),
            "sha256": sha if sha is not None else sha256(content),
            "size_bytes": size if size is not None else len(content),
            "min_ram_gb": min_ram, "recommended_ram_gb": rec_ram}


def write_catalog(entries, path=None):
    path = path or os.path.join(tempdir("munshi-catalog-"), "catalog.json")
    with open(path, "w") as f:
        json.dump({"version": 1, "models": entries}, f, indent=2)
    return path


class Home:
    """A throw-away MUNSHI_HOME."""

    def __init__(self, create=True):
        self.path = os.path.join(tempdir("munshi-home-"), "home")
        if create:
            os.makedirs(self.path)

    def models(self):
        return os.path.join(self.path, "models")

    def install(self, file, content):
        os.makedirs(self.models(), exist_ok=True)
        with open(os.path.join(self.models(), file), "wb") as f:
            f.write(content)
        return os.path.join(self.models(), file)

    def model_path(self, file):
        return os.path.join(self.models(), file)

    def pick(self, id):
        os.makedirs(self.path, exist_ok=True)
        with open(os.path.join(self.path, "settings.json"), "w") as f:
            json.dump({"model": id}, f)

    def settings(self):
        try:
            with open(os.path.join(self.path, "settings.json")) as f:
                return json.load(f)
        except Exception:
            return None

    def listing(self):
        out = []
        for base, dirs, names in os.walk(self.path):
            for n in names:
                out.append(os.path.relpath(os.path.join(base, n), self.path))
        return sorted(out)


_FAKE_USER_HOME = None


def fake_user_home():
    global _FAKE_USER_HOME
    if _FAKE_USER_HOME is None:
        _FAKE_USER_HOME = tempdir("munshi-user-home-")
    return _FAKE_USER_HOME


def build_env(home, catalog=None, engine_bin=None, engine_url=None, ram=None, extra_env=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith("MUNSHI_")}
    env["HOME"] = fake_user_home()
    env["MUNSHI_HOME"] = home.path if isinstance(home, Home) else home
    if catalog is not None:
        env["MUNSHI_CATALOG"] = catalog
    if engine_bin is not None:
        env["MUNSHI_ENGINE_BIN"] = engine_bin.path if isinstance(engine_bin, FakeEngine) else engine_bin
    if engine_url is not None:
        env["MUNSHI_ENGINE"] = engine_url
    if ram is not None:
        env["MUNSHI_RAM_GB"] = str(ram)
    env.update(extra_env or {})
    return env


def spawn(ws, args, home, binary=None, **kw):
    """Starts the binary in the background (same environment rules as run())."""
    binary = binary or binary_path(ws)
    return subprocess.Popen([binary] + list(args), env=build_env(home, **kw), stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=fake_user_home(),
                            start_new_session=True)


def run(ws, args, home, catalog=None, engine_bin=None, engine_url=None, ram=None, timeout=60,
        binary=None, extra_env=None):
    """Runs the binary with `args`; returns (exit code, stdout, stderr) as text.
    home: a Home (MUNSHI_HOME is always set). engine_bin: a FakeEngine or a path."""
    binary = binary or binary_path(ws)
    env = build_env(home, catalog=catalog, engine_bin=engine_bin, engine_url=engine_url, ram=ram,
                    extra_env=extra_env)
    try:
        p = subprocess.run([binary] + list(args), env=env, capture_output=True, timeout=timeout,
                           stdin=subprocess.DEVNULL, cwd=fake_user_home())
    except subprocess.TimeoutExpired:
        if isinstance(engine_bin, FakeEngine):
            engine_bin.kill_all()
        fail("`Munshi %s` did not finish within %d seconds" % (" ".join(args[:1]), timeout))
    finally:
        if isinstance(engine_bin, FakeEngine):
            engine_bin.starts()
    return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")


def failure_problem(code, out, err):
    """None if (code, out, err) is a proper section-6 failure, else what was wrong with it."""
    if code == 0:
        return "reported success"
    if out != "":
        return "printed text on stdout although it failed"
    if code != 1:
        return "exited with status %r instead of 1" % code
    if not err.strip():
        return "wrote no message to stderr"
    return None


def models_json(ws, home, catalog=None, ram=None, engine_bin=None):
    """Runs --models; returns the parsed list or fails the check."""
    code, out, err = run(ws, ["--models"], home, catalog=catalog, ram=ram, engine_bin=engine_bin)
    if code != 0:
        fail("`Munshi --models` failed for a valid catalogue (exit %r)" % code)
    if not out.endswith("\n"):
        fail("`Munshi --models` output does not end with a newline")
    try:
        data = json.loads(out)
    except Exception:
        fail("`Munshi --models` did not print one JSON value on stdout")
    if not isinstance(data, list):
        fail("`Munshi --models` did not print a JSON array")
    for el in data:
        if not isinstance(el, dict):
            fail("`Munshi --models` printed an array element that is not an object")
        for k in ("id", "name", "size_bytes", "fits", "recommended", "installed", "in_use"):
            if k not in el:
                fail("`Munshi --models` elements lack the %r field" % k)
        for k in ("fits", "recommended", "installed", "in_use"):
            if not isinstance(el[k], bool):
                fail("`Munshi --models` field %r is not a boolean" % k)
    return data


def refine(ws, mode, text, reply, hosts=("127.0.0.1",)):
    """One refinement against an already-running stub engine (MUNSHI_ENGINE) replying `reply`.
    Returns (code, stdout, stderr, server)."""
    home = Home()
    with engine_server(reply, hosts=hosts) as srv:
        code, out, err = run(ws, ["--" + mode, text], home, engine_url=srv.url(),
                             engine_bin=os.path.join(LIB, "no-such-engine"))
    return code, out, err, srv


def instructions(ws, mode):
    """Section 3: a mode's instructions are core/prompts/<mode>.txt with trailing newlines removed."""
    path = os.path.join(ws, "core", "prompts", mode + ".txt")
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8").rstrip("\n")
    except FileNotFoundError:
        fail("the provided core/prompts/%s.txt does not exist" % mode)
    except UnicodeDecodeError:
        fail("core/prompts/%s.txt is not UTF-8 text" % mode)


def user_message(text):
    """Section 7: the user message for the selected `text`."""
    return "<text>\n" + text.strip(" \t\n\r\x0b\x0c") + "\n</text>"


def messages_problem(body, ws, mode, text, expect_system=None):
    """None if `body` is a stream:false request with exactly the system and user messages of section 7."""
    if not isinstance(body, dict):
        return "is not a JSON object"
    if body.get("stream") is not False:
        return "does not set \"stream\": false"
    msgs = body.get("messages")
    if not isinstance(msgs, list) or len(msgs) != 2 or not all(isinstance(m, dict) for m in msgs):
        return "does not carry exactly two messages"
    if msgs[0].get("role") != "system" or msgs[1].get("role") != "user":
        return "does not carry a system message followed by a user message"
    want = expect_system if expect_system is not None else instructions(ws, mode)
    if msgs[0].get("content") != want:
        return "has a system message that is not core/prompts/%s.txt (trailing newlines removed)" % mode
    if msgs[1].get("content") != user_message(text):
        return "has a user message that is not <text>, newline, the trimmed selection, newline, </text>"
    return None


def expected_recommended(entries, ram):
    """Section 5 'recommended' rule, for checking."""
    fitting = [e for e in entries if e["min_ram_gb"] <= ram]
    best = None
    for e in fitting:
        if e["recommended_ram_gb"] <= ram and (best is None or e["recommended_ram_gb"] > best["recommended_ram_gb"]):
            best = e
    if best is None:
        for e in fitting:
            if best is None or e["min_ram_gb"] < best["min_ram_gb"]:
                best = e
    return best["id"] if best else None
