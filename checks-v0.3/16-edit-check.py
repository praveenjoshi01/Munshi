#!/usr/bin/python3 -B
"""Section 8 step 6: the edit check. Fix accepts 0.5n-20 <= m <= 1.5n+20, Polish accepts
0.3n-20 <= m <= 3n+40 (n = trimmed input length, m = cleaned reply length); otherwise failure."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from munshi import fail, workspace_arg, binary_path, refine, failure_problem, chats

ws = workspace_arg()
binary_path(ws)


def text_of(length, seed="the quick brown fox jumps over a lazy dog "):
    s = list((seed * (length // len(seed) + 2))[:length])
    if length:
        s[0] = "T"
        s[-1] = "."
        if length > 2 and s[-2] == " ":
            s[-2] = "s"
    return "".join(s)


def expect(mode, text, reply, accept, what):
    code, out, err, stub = refine(ws, mode, text, reply)
    if not chats(stub.requests):
        fail("Munshi sent no chat request for a normal piece of text")
    if accept:
        if code != 0 or out == "":
            fail("%s rejected %s" % (mode.capitalize(), what))
    else:
        problem = failure_problem(code, out, err)
        if problem == "reported success":
            fail("%s accepted %s" % (mode.capitalize(), what))
        if problem:
            fail("%s rejected %s but %s" % (mode.capitalize(), what, problem))


inp100 = text_of(100, "teh quik brown fox jumpd ovr a lazzy dog ")
inp10 = text_of(10, "helo wrld ")
# Fix bounds for n=100: [30, 170]
expect("fix", inp100, text_of(170), True, "a reply of 1.5n+20 characters (upper limit)")
expect("fix", inp100, text_of(171), False, "a reply longer than 1.5n+20 characters")
expect("fix", inp100, text_of(30), True, "a reply of 0.5n-20 characters (lower limit)")
expect("fix", inp100, text_of(29), False, "a reply shorter than 0.5n-20 characters")
expect("fix", inp10, text_of(35), True, "a reply of 1.5n+20 characters for a short input")
expect("fix", inp10, text_of(36), False, "a reply longer than 1.5n+20 characters for a short input")
expect("fix", inp10, "Ok.", True, "a short reply to a short input (lower limit below zero)")
# Polish bounds for n=100: [10, 340]
expect("polish", inp100, text_of(340), True, "a reply of 3n+40 characters (upper limit)")
expect("polish", inp100, text_of(341), False, "a reply longer than 3n+40 characters")
expect("polish", inp100, text_of(10), True, "a reply of 0.3n-20 characters (lower limit)")
expect("polish", inp100, text_of(9), False, "a reply shorter than 0.3n-20 characters")
expect("polish", inp10, text_of(70), True, "a reply of 3n+40 characters for a short input")
expect("polish", inp10, text_of(71), False, "a reply longer than 3n+40 characters for a short input")
# A reply ten times longer than the input (the model answered instead of editing).
expect("polish", inp100, text_of(1000), False, "a reply 10x longer than the input")
expect("fix", inp100, text_of(1000), False, "a reply 10x longer than the input")

# n is measured on the trimmed input.
padded = " " * 60 + text_of(20, "plese fix ths text ") + "\n" * 40
expect("fix", padded, text_of(51), False, "a reply longer than 1.5n+20 where n is the input length without surrounding whitespace")
expect("fix", padded, text_of(5), True, "a short reply that fits the limits of the input without its surrounding whitespace")

# m is measured on the cleaned reply.
expect("fix", inp100, "\"" + text_of(170) + "\"", True,
       "a quoted reply whose length is within limits once the quotes are removed")
expect("fix", inp100, "```\n" + text_of(170) + "\n```", True,
       "a code-fenced reply whose length is within limits once the fence is removed")
expect("fix", inp100, " " * 50 + text_of(170) + "\n" * 50, True,
       "a reply whose length is within limits once surrounding whitespace is trimmed")
expect("polish", inp100, "```text\n\"" + text_of(340) + "\"\n```", True,
       "a fenced and quoted reply whose length is within limits once cleaned")
expect("fix", inp100, "<text>\n" + text_of(170) + "\n</text>", True,
       "a reply in echoed <text> markers whose length is within limits once the markers are removed")
expect("polish", inp100, "<text>\n```\n\"" + text_of(340) + "\"\n```\n</text>", True,
       "a reply in markers, a fence and quotes whose length is within limits once cleaned")
expect("fix", inp100, "<text>\n" + text_of(171) + "\n</text>", False,
       "a reply in echoed <text> markers that is longer than 1.5n+20 characters once cleaned")
sys.exit(0)
