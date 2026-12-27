#!/usr/bin/env python3
"""Writes lib/term_width.al: which characters take no column on a terminal
and which take two.

    python3 lib/tests/term_width.py > lib/term_width.al
    python3 lib/tests/term_width.py --check PROGRAM

A character takes no column when it goes with the one before it (the
marks Mn and Me, the format characters Cf but the soft hyphen, the medial
vowels and final consonants of Hangul), two when East Asian Width says
wide or fullwidth (W, F), and one otherwise: the rule of wcwidth.  The
tables come from Python's unicodedata (take a Python with a new Unicode:
3.14 has 16.0); ranges that lie next to each other are one.

With --check, PROGRAM (lib/tests/lineedit_test.al, built) is asked for the
width of every character, and its answers must be those of the ranges
that lib/term_width.al holds; with the Unicode of that file in this
Python, the file must also be what this script writes.
"""
import io
import os
import re
import subprocess
import sys
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
TABLE = os.path.join(os.path.dirname(HERE), "term_width.al")
FIRST = 0x300       # below it every character that is shown takes one column


def width(c):
    ch = chr(c)
    cat = unicodedata.category(ch)
    if c == 0xAD:
        return 1
    if cat in ("Mn", "Me", "Cf") or 0x1160 <= c <= 0x11FF or c == 0x200B:
        return 0
    if unicodedata.east_asian_width(ch) in ("W", "F"):
        return 2
    return 1


def ranges(w):
    out = []
    start = None
    for c in range(FIRST, 0x110000):
        here = not (0xD800 <= c <= 0xDFFF) and width(c) == w
        if here and start is None:
            start = c
        if not here and start is not None:
            out.append((start, c))
            start = None
    if start is not None:
        out.append((start, 0x110000))
    return out


def lines_of(rs):
    """For every range: how far it starts behind the end of the one
    before, and its length; in lines of text."""
    words = []
    last = 0
    for a, b in rs:
        words.append(str(a - last))
        words.append(str(b - a))
        last = b
    lines = []
    line = ""
    for w in words:
        if len(line) + len(w) + 1 > 90:
            lines.append(line)
            line = ""
        line += (" " if line else "") + w
    if line:
        lines.append(line)
    return lines


def emit(out, name, const, what, rs):
    out.write("// %s.\n" % what)
    out.write("const %s = %d        // ranges\n" % (const, len(rs)))
    out.write("fn %s(t: [i64]) (n: i64) {\n" % name)
    out.write("    mut n = 0\n")
    for l in lines_of(rs):
        out.write("    mut n = term_ranges(t, n, \"%s\")\n" % l)
    out.write("}\n")


def write(out):
    out.write("// lib/term_width.al: the characters that take no column on a terminal and\n")
    out.write("// those that take two, for term_width of lib/term.al.\n")
    out.write("//\n")
    out.write("// Written by lib/tests/term_width.py from the tables of Unicode %s (the\n"
              % unicodedata.unidata_version)
    out.write("// rule of wcwidth: marks and format characters none, wide and fullwidth\n")
    out.write("// characters two); do not edit it by hand.  Each text is, for every\n")
    out.write("// range from U+0300 on, how far it starts behind the end of the one\n")
    out.write("// before, and its length (term_ranges of lib/term.al reads them).\n")
    out.write("\n")
    emit(out, "term_width_none", "TERM_WIDTH_NONE", "The characters of no column", ranges(0))
    out.write("\n")
    emit(out, "term_width_two", "TERM_WIDTH_TWO", "The characters of two columns", ranges(2))


def read_table(text, name):
    """The ranges of the function name in the text of lib/term_width.al."""
    body = text[text.index("fn %s(" % name):]
    body = body[:body.index("\n}\n")]
    nums = [int(x) for s in re.findall(r'"([0-9 ]*)"', body) for x in s.split()]
    out = []
    last = 0
    for k in range(0, len(nums), 2):
        a = last + nums[k]
        out.append((a, a + nums[k + 1]))
        last = a + nums[k + 1]
    return out


def check(program):
    text = open(TABLE, encoding="utf-8").read()
    want = bytearray(b"1" * 0x110000)
    for c in list(range(0x20)) + list(range(0x7F, 0xA0)):
        want[c] = ord("0")
    for digit, name in ((b"0", "term_width_none"), (b"2", "term_width_two")):
        for a, b in read_table(text, name):
            want[a:b] = digit * (b - a)
    got = subprocess.run([program, "--widths"], capture_output=True, timeout=120).stdout
    ok = True
    if got == bytes(want):
        print("ok: the width of every character is that of lib/term_width.al")
    else:
        bad = [c for c in range(min(len(got), len(want))) if got[c] != want[c]]
        print("FAIL: the width of %d characters differs (the first: U+%04X), %d answers of %d"
              % (len(bad), bad[0] if bad else 0, len(got), len(want)))
        ok = False
    m = re.search(r"Unicode ([0-9.]+)", text)
    if m and m.group(1) == unicodedata.unidata_version:
        fresh = io.StringIO()
        write(fresh)
        if fresh.getvalue() == text:
            print("ok: lib/term_width.al is what term_width.py writes")
        else:
            print("FAIL: lib/term_width.al is not what term_width.py writes: run it again")
            ok = False
    return 0 if ok else 1


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--check":
        return check(sys.argv[2])
    write(sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
