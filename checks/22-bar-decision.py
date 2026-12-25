#!/usr/bin/python3 -B
"""Sections 6 and 9: `Munshi --bar-decision` reads {"text","secure","editable","app"} from stdin
(text required; secure defaults to false, editable to true, app may be absent) and prints the first
decision that applies: disabled (setting off), own_app (app.munshi.mac), secure, not_editable,
empty (fewer than 2 user-perceived characters after trimming whitespace and line breaks), too_long
(more than 4000 user-perceived characters), else show. Input that is not a JSON object with a
string text fails (exit 1, nothing on stdout)."""
import itertools, json, os, subprocess, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, Home, build_env, fake_user_home, failure_problem

ws = workspace_arg()
binary = binary_path(ws)
ON, OFF = Home(), Home()
with open(os.path.join(OFF.path, "settings.json"), "w") as f:
    json.dump({"selection_bar": False}, f)
WORDS = ("show", "disabled", "own_app", "secure", "not_editable", "empty", "too_long")


def ask(raw, home=ON):
    try:
        p = subprocess.run([binary, "--bar-decision"], input=raw, env=build_env(home), capture_output=True,
                           timeout=30, cwd=fake_user_home())
    except subprocess.TimeoutExpired:
        fail("`Munshi --bar-decision` did not finish within 30 seconds")
    return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")


def decide(obj, home=ON):
    code, out, err = ask(json.dumps(obj, ensure_ascii=False).encode("utf-8"), home)
    if code != 0:
        fail("`Munshi --bar-decision` failed for a valid input object (exit %r)" % code)
    if not out.endswith("\n") or out.count("\n") != 1 or out.strip() not in WORDS or out != out.strip() + "\n":
        fail("`Munshi --bar-decision` did not print one decision word on one line")
    return out.strip()


def expect(obj, want, what, home=ON):
    got = decide(obj, home)
    if got != want:
        fail("--bar-decision gave %s instead of %s for %s" % (got, want, what))


# Each decision on its own, and the defaults.
expect({"text": "hello world"}, "show", "editable, non-secure text with secure/editable/app absent (defaults)")
expect({"text": "hello world", "secure": False, "editable": True, "app": "com.apple.TextEdit"}, "show", "an ordinary selection")
expect({"text": "hello world"}, "disabled", "any selection with the setting off", OFF)
expect({"text": "hello world", "app": "app.munshi.mac"}, "own_app", "text in Munshi itself")
expect({"text": "hello world", "app": "app.munshi.mac.helper"}, "show", "an app whose identifier only starts with app.munshi.mac")
expect({"text": "hello world", "app": "com.example.app.munshi.mac"}, "show", "an app whose identifier only ends with app.munshi.mac")
expect({"text": "hello world", "secure": True}, "secure", "a password field")
expect({"text": "hello world", "editable": False}, "not_editable", "text that cannot be edited")
expect({"text": "hello world", "secure": False}, "show", "secure: false with the other keys absent")
expect({"text": "hello world", "editable": True, "app": "com.apple.Safari"}, "show", "editable: true with secure absent")

# Boundaries of empty and too_long.
for text, want, what in (
        ("", "empty", "empty text"),
        ("a", "empty", "one character"),
        ("  \n\t a \r\n  ", "empty", "one character surrounded by whitespace and line breaks"),
        (" \t\r\n ", "empty", "only whitespace and line breaks"),
        ("ab", "show", "two characters"),
        ("\n  ab\t \n", "show", "two characters surrounded by whitespace and line breaks"),
        ("a b", "show", "two characters with a space between them"),
        ("x" * 4000, "show", "exactly 4000 characters"),
        ("x" * 4001, "too_long", "4001 characters"),
        ("x" * 10000, "too_long", "10000 characters"),
        (" " + "x" * 3998 + " ", "show", "4000 characters including surrounding spaces"),
        ("x" * 3999 + "  ", "too_long", "4001 characters including trailing spaces"),
        ("\U0001F44D\U0001F3FD", "empty", "a single emoji with a skin-tone modifier (one character)"),
        ("\U0001F468\u200d\U0001F469\u200d\U0001F467\u200d\U0001F466", "empty", "a single family emoji (one character)"),
        ("\U0001F1EE\U0001F1F3", "empty", "a single flag emoji (one character)"),
        ("e\u0301", "empty", "a letter with a combining accent (one character)"),
        ("  e\u0301\n", "empty", "a letter with a combining accent and surrounding whitespace"),
        ("\U0001F44D\U0001F3FD\U0001F44D\U0001F3FD", "show", "two emoji with skin-tone modifiers"),
        ("e\u0301e\u0301", "show", "two letters with combining accents"),
        ("\U0001F44D\U0001F3FD" * 4000, "show", "4000 emoji with skin-tone modifiers"),
        ("\U0001F44D\U0001F3FD" * 4001, "too_long", "4001 emoji with skin-tone modifiers"),
        ("e\u0301" * 4000, "show", "4000 letters with combining accents"),
        ("\U0001F600" * 3000 + "x" * 1000, "show", "4000 characters, 3000 of them emoji"),
        ("x" * 3999 + "\r\n", "show", "3999 letters and a CR LF line break (one character)"),
):
    expect({"text": text}, want, what)

# Order of precedence: every combination of conditions gives the first that applies.
ORDER = ("disabled", "own_app", "secure", "not_editable", "empty", "too_long")
for n in range(2, len(ORDER) + 1):
    for combo in itertools.combinations(ORDER, n):
        obj = {"text": "hello world", "secure": "secure" in combo, "editable": "not_editable" not in combo}
        if "own_app" in combo:
            obj["app"] = "app.munshi.mac"
        if "empty" in combo and "too_long" in combo:
            obj["text"] = " " * 2500 + "x" + "\n" * 2500
        elif "empty" in combo:
            obj["text"] = " x "
        elif "too_long" in combo:
            obj["text"] = "y" * 4001
        expect(obj, combo[0], "a selection where %s all apply" % ", ".join(combo),
               OFF if "disabled" in combo else ON)

# Invalid input.
for raw, what in ((b"", "empty input"), (b"not json", "text that is not JSON"), (b"{", "truncated JSON"),
                  (b"[]", "a JSON array"), (b'["text"]', "a JSON array of a string"), (b'"hello"', "a JSON string"),
                  (b"42", "a JSON number"), (b"null", "JSON null"), (b"{}", "an object without text"),
                  (b'{"secure": false, "editable": true}', "an object without text"),
                  (b'{"text": 5}', "a number as text"), (b'{"text": null}', "null as text"),
                  (b'{"text": ["hello"]}', "a list as text"), (b'{"text": {"a": "b"}}', "an object as text"),
                  (b'{"text": true}', "a boolean as text")):
    for home in (ON, OFF):
        code, out, err = ask(raw, home)
        problem = failure_problem(code, out, err)
        if problem:
            fail("`Munshi --bar-decision` given %s %s" % (what, problem))
sys.exit(0)
