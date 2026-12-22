#!/usr/bin/python3 -B
"""Section 8 steps 1-5 and 7: trim, remove an echoed leading <text> / trailing </text> marker and trim
again, strip a wrapping code fence (and language tag), strip wrapping straight/curly quotes unless
the input started with that quote, in that order; nothing left is a failure; then restore the
input's surrounding whitespace."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, refine, chats, failure_problem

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
    ("fix", "helo world", "<text>\nHello world.\n</text>", "Hello world.",
     "an echoed <text> ... </text> pair of markers around the reply was not removed"),
    ("polish", "helo world", "  \n<text>Hello world.</text>\n ", "Hello world.",
     "echoed markers were not removed after trimming the reply"),
    ("fix", "helo world", "<text>\n  Hello world.", "Hello world.",
     "an echoed leading <text> marker was not removed (and the rest trimmed)"),
    ("polish", "helo world", "Hello world.  \n</text>", "Hello world.",
     "an echoed trailing </text> marker was not removed (and the rest trimmed)"),
    ("fix", "helo world", "<text>\n```\nHello world.\n```\n</text>", "Hello world.",
     "a code fence inside echoed markers was not removed after the markers (cleaning steps out of order)"),
    ("polish", "helo world", "<text>\n“Hello world.”\n</text>", "Hello world.",
     "quotes inside echoed markers were not removed after the markers (cleaning steps out of order)"),
    ("fix", "helo world", "\"<text>Hello world.</text>\"", "<text>Hello world.</text>",
     "markers that do not start or end the reply (here inside quotes) were removed, or the quotes were not"),
    ("fix", "use the <text> tag", "Use the <text> tag.", "Use the <text> tag.",
     "a <text> marker in the middle of the reply was removed"),
    ("polish", "helo </text> world", "Hello </text> world.", "Hello </text> world.",
     "a </text> marker in the middle of the reply was removed"),
]
failures = [
    ("fix", "helo world", "<text>\n</text>", "a reply that is only the echoed markers"),
    ("polish", "helo world", "  <text>  \n  </text>  ", "a reply that is only the echoed markers and whitespace"),
    ("fix", "helo world", "\n \t \n", "a whitespace-only reply"),
    ("polish", "helo world", "\"\"", "a reply that is only a pair of quotes"),
    ("fix", "helo world", "<text>\n```\n```\n</text>", "a reply that is only markers around an empty code fence"),
]
for mode, text, reply, what in failures:
    code, out, err, stub = refine(ws, mode, text, reply)
    problem = failure_problem(code, out, err)
    if problem:
        fail("%s of a short text given %s (nothing left after cleaning) %s" % (mode.capitalize(), what, problem))

for mode, text, reply, want, reason in cases:
    code, out, err, stub = refine(ws, mode, text, reply)
    if not chats(stub.requests):
        fail("Munshi sent no chat request for a normal piece of text")
    if code == 0 and out == want:
        fail("the refined text was printed without a trailing newline")
    if code != 0 or out != want + "\n":
        fail("%s: %s" % (mode.capitalize(), reason))
sys.exit(0)
