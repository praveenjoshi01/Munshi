#!/usr/bin/python3 -B
"""Section 8 steps 1-3 and 5: trim, strip a wrapping code fence (and language tag), strip wrapping
straight/curly quotes unless the input started with that quote, in that order; then restore the
input's surrounding whitespace."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, refine, chats

ws = workspace_arg()
binary_path(ws)
cases = [
    # (mode, input, engine reply, expected result, what is being checked)
    ("fix", "helo world", "\n\n   Hello world.  \n\t", "Hello world.",
     "surrounding whitespace of the reply was not trimmed"),
    ("fix", "helo world", "```\nHello world.\n```", "Hello world.",
     "a reply wrapped in a ``` code fence was not unwrapped"),
    ("fix", "helo world", "```text\nHello world.\n```", "Hello world.",
     "a code fence with a language tag was not unwrapped together with its tag"),
    ("polish", "line one\nline two", "```markdown\nLine one.\nLine two.\n```", "Line one.\nLine two.",
     "a multi-line reply in a code fence with a language tag was not unwrapped correctly"),
    ("fix", "helo world", "  \n```\n  Hello world.  \n```\n  ", "Hello world.",
     "a code-fenced reply with surrounding whitespace was not trimmed, unwrapped and trimmed again"),
    ("fix", "helo world", "\"Hello world.\"", "Hello world.",
     "a reply wrapped in straight double quotes was not unwrapped"),
    ("polish", "helo world", "“Hello world.”", "Hello world.",
     "a reply wrapped in curly double quotes was not unwrapped"),
    ("fix", "helo world", "```\n\"Hello world.\"\n```", "Hello world.",
     "quotes inside a code fence were not removed after the fence (cleaning steps out of order)"),
    ("fix", "\"helo\" she sed, \"bye\"", "\"Hello,\" she said, \"bye\"", "\"Hello,\" she said, \"bye\"",
     "quotes were stripped from a reply although the input itself started with that quote"),
    ("polish", "“helo world”", "“Hello world.”", "“Hello world.”",
     "curly quotes were stripped from a reply although the input itself started with a curly quote"),
    ("fix", "\"helo world\"", "“Hello world.”", "Hello world.",
     "curly quotes around the reply were kept although the input started with a straight quote, not a curly one"),
    ("fix", "he sed \"hi\" to me", "He said \"hi\" to me.", "He said \"hi\" to me.",
     "a reply that is not wrapped in quotes or a fence was altered"),
    ("fix", "\n  helo world  \n", "Hello world.", "\n  Hello world.  \n",
     "the leading and trailing whitespace of the input was not put back around the result"),
    ("polish", "\thelo world", "  Hello world.\n", "\tHello world.",
     "the input's leading whitespace was not put back (or the reply's own whitespace was kept)"),
    ("fix", "helo world   ", "Hello world.", "Hello world.   ",
     "the input's trailing whitespace was not put back around the result"),
]
for mode, text, reply, want, reason in cases:
    code, out, err, stub = refine(ws, mode, text, reply)
    if not chats(stub.requests):
        fail("Munshi sent no chat request for a normal piece of text")
    if code == 0 and out == want:
        fail("the refined text was printed without a trailing newline")
    if code != 0 or out != want + "\n":
        fail("%s: %s" % (mode.capitalize(), reason))
sys.exit(0)
