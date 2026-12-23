#!/usr/bin/env python3
"""Compare what a program of the LLM library printed with the reference
of hf_model.py.

    hf_compare.py REF_TRACE GOT_TRACE [REF_LOGITS GOT_LOGITS] [--rtol R] [--prompt N]

The traces (PROGRAM --trace; trace.txt of hf_model.py) must have the same
tokens in and out at every position and the same tokens at the end, and
the largest logit of every position must agree to R of its size (2e-4
unless given); so must every logit of the last position, when the two
files of logits (PROGRAM --logits; logits.f32) are given.  With
--prompt N only the largest logits of the first N positions (the prompt)
are compared, to R: for the 8-bit weights, whose rounding moves the
logits of a tiny model so far that another token wins now and then, and
the tokens that follow the prompt are then others.
"""
import sys

import numpy as np


def main():
    args = sys.argv[1:]
    rtol = 2e-4
    if "--rtol" in args:
        i = args.index("--rtol")
        rtol = float(args[i + 1])
        del args[i:i + 2]
    loose = "--prompt" in args
    nprompt = 0
    if loose:
        i = args.index("--prompt")
        nprompt = int(args[i + 1])
        del args[i:i + 2]
    ref = open(args[0]).read().split("\n")
    got = open(args[1]).read().split("\n")
    ok = len(ref) == len(got)
    if not ok:
        print("  the traces have %d and %d lines" % (len(ref), len(got)))
    if loose:
        ref, got = ref[:nprompt], got[:nprompt]
    worst = 0.0
    for x, y in zip(ref, got):
        if not x.startswith("pos "):
            if x != y:
                ok = False
                print("  the tokens differ:", x, "|", y)
            continue
        xs, ys = x.split(), y.split()
        if xs[:4] != ys[:4] or (xs[:6] != ys[:6] and not loose):
            ok = False
            print("  a line differs:", x, "|", y)
            continue
        worst = max(worst, abs(int(xs[7]) - int(ys[7])) / (abs(int(xs[7])) + 1e3))
    text = "largest logits within %.1e" % worst
    if worst > rtol:
        ok = False
    if len(args) >= 4:
        a = np.fromfile(args[2], dtype=np.float32)
        b = np.fromfile(args[3], dtype=np.float32)
        if a.shape != b.shape:
            ok = False
            print("  logits of %d and %d floats" % (a.size, b.size))
        else:
            ld = float(np.abs(a - b).max() / (np.abs(a).max() + 1e-9))
            text += ", every logit of the last position within %.1e" % ld
            if ld > rtol:
                ok = False
    print(text)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
