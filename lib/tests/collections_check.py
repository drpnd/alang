#!/usr/bin/env python3
"""Checks lib/vec.al, lib/map.al and lib/set.al (collections_test.al).

The test takes random steps of a generator on a Vec, Maps and Sets, and
writes a line for every result.  This script takes the same steps on
Python's list and on a dict with the order of lib/map.al (a remove moves
the last entry into the place of the one that leaves), and compares.

    python3 lib/tests/collections_check.py PROGRAM [ARGS...]

PROGRAM and ARGS run the test: the executable, or deno and web_run.js
with the WebAssembly module.
"""

import subprocess
import sys

M64 = (1 << 64) - 1


def wrap(x):
    """x as a whole number of 64 bits with a sign."""
    x &= M64
    return x - (1 << 64) if x >> 63 else x


class Gen:
    def __init__(self, seed):
        self.s = seed

    def next(self):
        self.s = (self.s * 6364136223846793005 + 1442695040888963407) & M64
        return self.s >> 33


class OrderMap:
    """The entries of lib/map.al: in the order they came, and a remove
    moves the last one into the place of the one that leaves."""

    def __init__(self):
        self.keys, self.vals, self.at = [], [], {}

    def put(self, k, v):
        if k in self.at:
            i = self.at[k]
            old = self.vals[i]
            self.vals[i] = v
            return old
        self.at[k] = len(self.keys)
        self.keys.append(k)
        self.vals.append(v)
        return None

    def remove(self, k):
        if k not in self.at:
            return None
        i = self.at.pop(k)
        old = self.vals[i]
        last = len(self.keys) - 1
        if i != last:
            self.keys[i] = self.keys[last]
            self.vals[i] = self.vals[last]
            self.at[self.keys[i]] = i
        self.keys.pop()
        self.vals.pop()
        return old

    def get(self, k):
        return self.vals[self.at[k]] if k in self.at else None


def opt(what, v):
    return what + ("none" if v is None else str(v))


def b(x):
    return "true" if x else "false"


def vec_steps(out, n):
    g = Gen(1)
    v = []
    for step in range(n):
        r = g.next()
        op = r % 8
        ln = len(v)
        if op <= 2:
            v.append(step)
        elif op == 3:
            out.append(opt("pop ", v.pop() if v else None))
        elif op == 4 and ln > 0:
            i = (r // 8) % ln
            out.append("get %d" % v[i])
            v[i] = step
        elif op == 5:
            v.insert((r // 8) % (ln + 1), step)
        elif op == 6 and ln > 0:
            out.append("remove %d" % v.pop((r // 8) % ln))
        elif op == 7:
            out.append(opt("last ", v[-1] if v else None))
    out.append("len %d" % len(v))
    s = 0
    for x in v:
        s = wrap(s * 31 + x)
    out.append("sum %d" % s)
    v = sorted(v, key=lambda x: x % 1000)
    out.append("".join(" %d" % x for x in v[:20]))


def map_steps(out, n):
    g = Gen(2)
    m = OrderMap()
    for step in range(n):
        r = g.next()
        op = r % 8
        k = (r // 8) % 600
        if op <= 2:
            out.append(opt("put ", m.put(k, step)))
        elif op <= 4:
            out.append(opt("remove ", m.remove(k)))
        elif op == 5:
            out.append(opt("get ", m.get(k)))
        elif op == 6:
            out.append("has " + b(k in m.at))
        else:
            out.append("index %d" % m.at.get(k, -1))
    out.append("len %d" % len(m.keys))
    for k, v in zip(m.keys, m.vals):
        out.append("%d %d" % (k, v))


def smap_steps(out, n):
    g = Gen(3)
    m = OrderMap()
    for step in range(n):
        r = g.next()
        op = r % 4
        k = "k%d" % ((r // 4) % 300)
        if op <= 1:
            old = m.get(k)
            m.put(k, (0 if old is None else old) + step)
        elif op == 2:
            out.append(opt("remove ", m.remove(k)))
        else:
            out.append(opt("get ", m.get(k)))
    out.append("len %d" % len(m.keys))
    for k, v in zip(m.keys, m.vals):
        out.append("%s %d" % (k, v))


def set_steps(out, n):
    g = Gen(4)
    m = OrderMap()
    for _ in range(n):
        r = g.next()
        op = r % 3
        x = (r // 3) % 400 - 200
        if op == 0:
            out.append("add " + b(m.put(x, True) is None))
        elif op == 1:
            out.append("remove " + b(m.remove(x) is not None))
        else:
            out.append("has " + b(x in m.at))
    out.append("len %d" % len(m.keys))
    out.append("".join(" %d" % x for x in m.keys))


def expected():
    out = []
    vec_steps(out, 20000)
    out.append("stable true")
    map_steps(out, 20000)
    out.append("clear 0")
    smap_steps(out, 20000)
    set_steps(out, 20000)
    map_steps(out, 20000)
    smap_steps(out, 20000)
    set_steps(out, 20000)
    out += ["true", "true", "true"]
    return out


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    run = subprocess.run(sys.argv[1:], stdout=subprocess.PIPE, timeout=120)
    got = run.stdout.decode().split("\n")
    if got and got[-1] == "":
        got.pop()
    want = expected()
    if run.returncode != 0:
        print("FAIL: collections_test: exit status %d" % run.returncode)
        sys.exit(1)
    for i, (a, w) in enumerate(zip(got, want)):
        if a != w:
            print("FAIL: collections_test: line %d is %r, and %r was expected" % (i + 1, a, w))
            sys.exit(1)
    if len(got) != len(want):
        print("FAIL: collections_test: %d lines, and %d were expected" % (len(got), len(want)))
        sys.exit(1)
    print("collections_test: ok (%d lines)" % len(want))


if __name__ == "__main__":
    main()
