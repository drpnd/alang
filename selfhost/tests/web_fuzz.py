#!/usr/bin/env python3
"""Random DFVM assembly for run_web_tests.sh.

    web_fuzz.py SEED FUNCTIONS > program.dfasm

The program prints one number for each function.  A function is a list of
blocks with a label in front of each and random branches between them, in
every direction and with values on the operand stack, so the WebAssembly
writer has to find blocks and loops for code that no compiler would write.
Machine code and the module must print the same numbers.  Each function
counts the blocks it runs and stops at a limit.
"""

import random
import sys

BINARY = ["i64.add", "i64.sub", "i64.mul", "i64.and", "i64.or", "i64.xor",
          "i64.eq", "i64.ne", "i64.lt", "i64.le", "i64.gt", "i64.ge",
          "i64.lt_u", "i64.le_u"]
LOADS = ["i64.load", "i64.load8_u", "i64.load8_s", "i64.load16_u", "i64.load16_s",
         "i64.load32_u", "i64.load32_s"]
STORES = ["i64.store", "i64.store8", "i64.store16", "i64.store32"]


def number(rng):
    return rng.choice([0, 1, -1, 2, 7, 63, 64, 255, 65535, -128, 2**31, -2**31, 2**63 - 1,
                       -2**63, rng.randrange(-1000, 1000), rng.randrange(-2**63, 2**63)])


def make_function(rng, index, out, plain):
    """One function; plain: what a compiler could write (an empty stack at
    every label)."""
    blocks = rng.randrange(2, 14)
    names = ["a", "b", "c", "v0", "v1"]
    depth_at = [0 if plain else rng.choice([0, 0, 0, 1, 2, 4]) for _ in range(blocks)]
    depth_at[0] = 0
    kind = rng.choice([".func", ".func", ".coro"])
    out.append(f"{kind} @f{index}")
    out += ["    param a: i64", "    param b: i64", "    param c: i64",
            "    local v0: i64", "    local v1: i64", "    local fuel: i64",
            "    push_i64 5", "    pop_local v0", "    push_i64 9", "    pop_local v1",
            "    push_i64 60", "    pop_local fuel"]
    depth = 0
    exits = []

    def push():
        nonlocal depth
        if rng.random() < 0.4:
            out.append(f"    push_i64 {number(rng)}")
        else:
            out.append(f"    push_local {rng.choice(names)}")
        depth += 1

    def address():
        nonlocal depth
        push()
        out.extend([f"    push_i64 {rng.choice([7, 56, 63])}", "    i64.and", "    push_global @memory", "    i64.add"])

    def work():
        nonlocal depth
        what = rng.randrange(13)
        if what <= 3 and depth >= 2:
            out.append("    " + rng.choice(BINARY))
            depth -= 1
        elif what == 4 and depth >= 1:
            out.append("    " + rng.choice(["i64.eqz", "i64.neg"]))
        elif what == 5 and depth >= 1:
            out.append(f"    push_i64 {rng.randrange(0, 64)}")
            out.append("    " + rng.choice(["i64.shl", "i64.shr"]))
        elif what == 6 and depth >= 1:
            out.append(f"    pop_local {rng.choice(names)}")
            depth -= 1
        elif what == 7:
            address()
            out.append(f"    {rng.choice(LOADS)} {rng.choice([0, 8, -8, 64])}")
        elif what == 8:
            address()
            push()
            out.append(f"    {rng.choice(STORES)} {rng.choice([0, 8, -8, 64])}")
            depth -= 2
        elif what == 9:
            push()
            push()
            out.append(f"    push_i64 {rng.choice([3, -5, 10, 1000])}")
            out.append("    " + rng.choice(["i64.div", "i64.rem"]))
            out.append("    call @mix 2")
            out.append("    push_ret2")
        elif what == 10:
            out.append("    push_fn @three")
            depth += 1
            push()
            push()
            push()
            out.append("    call_ptr 4")
            depth -= 3
        elif what == 11 and kind == ".coro" and depth <= 8:
            push()
            out.append("    yield")
            depth -= 1
        else:
            push()
        while depth > 9:
            out.append(f"    pop_local {rng.choice(names)}")
            depth -= 1

    def go_to(want):
        nonlocal depth
        while depth > want:
            out.append(f"    pop_local {rng.choice(names)}")
            depth -= 1
        while depth < want:
            push()

    for k in range(blocks):
        depth = depth_at[k]
        out.append(f"L{k}:")
        out += ["    push_local fuel", "    push_i64 1", "    i64.sub", "    pop_local fuel",
                "    push_local fuel", f"    br_ifz X{k}"]
        exits.append((f"X{k}", depth))
        for _ in range(rng.randrange(0, 9)):
            work()
        for _ in range(rng.randrange(0, 3)):
            t = rng.randrange(blocks)
            go_to(depth_at[t])
            if rng.random() < 0.5:
                out += [f"    push_local {rng.choice(names)}", "    push_i64 1", "    i64.and"]
            else:
                out += [f"    push_local {rng.choice(names)}", f"    push_local {rng.choice(names)}",
                        "    " + rng.choice(["i64.lt", "i64.eq", "i64.ge", "i64.lt_u"])]
                if rng.random() < 0.3:
                    out.append("    i64.eqz")
            out.append(f"    {rng.choice(['br_if', 'br_ifz'])} L{t}")
            for _ in range(rng.randrange(0, 4)):
                work()
        end = rng.random()
        if k + 1 < blocks and end < 0.55:
            go_to(depth_at[k + 1])
        elif end < 0.9:
            t = rng.randrange(blocks)
            go_to(depth_at[t])
            out.append(f"    br L{t}")
        else:
            go_to(0)
            out.append("    br END")
    for name, d in exits:
        out.append(f"{name}:")
        depth = d
        go_to(0)
        out.append("    br END")
    out.append("END:")
    out += ["    push_local a", "    push_local b", "    push_i64 31", "    i64.mul", "    i64.add",
            "    push_local c", "    push_i64 961", "    i64.mul", "    i64.add",
            "    push_local v0", "    i64.xor", "    push_local v1", "    i64.sub", "    ret", ".endfunc"]
    return kind


def main():
    rng = random.Random(int(sys.argv[1]))
    count = int(sys.argv[2])
    out = [".global @memory: i64 = 0",
           ".func @mix", "    param x: i64", "    param y: i64",
           "    push_local x", "    push_i64 3", "    i64.mul", "    push_local y", "    i64.add",
           "    push_local x", "    push_local y", "    i64.xor", "    ret2", ".endfunc",
           ".func @three", "    param x: i64", "    param y: i64", "    param z: i64",
           "    push_local x", "    push_local y", "    i64.sub", "    push_local z", "    i64.xor",
           "    ret", ".endfunc",
           # run a coroutine to its end and mix what it yields
           ".func @drain", "    param co: i64", "    local h: i64", "    push_i64 0", "    pop_local h",
           "more:", "    push_local h", "    push_i64 31", "    i64.mul", "    push_local co",
           "    call_builtin coro_resume 1", "    i64.add", "    pop_local h",
           "    push_local co", "    call_builtin coro_done 1", "    br_ifz more",
           "    push_local h", "    ret", ".endfunc"]
    kinds = [make_function(rng, i, out, i % 3 == 0) for i in range(count)]
    out += [".func @main", "    push_i64 256", "    call_builtin alloc 1", "    push_i64 64", "    i64.add",
            "    pop_global @memory"]
    for i, kind in enumerate(kinds):
        args = [number(rng) for _ in range(3)]
        if kind == ".coro":
            out.append(f"    push_fn @f{i}")
            out += [f"    push_i64 {a}" for a in args]
            out += ["    call_builtin coro_create 4", "    call @drain 1"]
        else:
            out += [f"    push_i64 {a}" for a in args]
            out.append(f"    call @f{i} 3")
        out += ["    call_builtin println_i64 1", "    pop"]
    out += ["    push_i64 0", "    ret", ".endfunc"]
    print("\n".join(out))


main()
