"""Tests of the kernel functions of the DFVM assembler (.kernel,
dfvm/ASSEMBLY.md, "Kernel functions"); run_kernel_tests.sh runs them.

    kernel_tests.py ops DIR          writes DIR/ops.dfasm and DIR/ops.expect
    kernel_tests.py random SEED DIR  writes DIR/random.dfasm
    kernel_tests.py loops SEED DIR   writes DIR/loops.dfasm
    kernel_tests.py regs SEED DIR    writes DIR/regs.dfasm and DIR/regs.expect
    kernel_tests.py turns SEED DIR   writes DIR/turns.al
    kernel_tests.py pairs FILE       checks the output of random.dfasm or
                                     loops.dfasm
    kernel_tests.py counted FILE N   checks the report of --loops for
                                     loops.dfasm with --pipeline=N

ops: every vector instruction on fixed data, with the bits that each
result must have (computed here: an operation of f32 numbers done with
doubles and rounded to f32 once is rounded correctly).  The program
prints the 32 bits of every result, one per line, and then the result of
a kernel with more locals than registers.

random: random functions of whole numbers, loads, stores, branches,
loops and float builtins, each written twice with the same body: as a
.func (the stack machine, the oracle) and as a .kernel.  main runs both
on the same arguments and on two copies of a buffer, and prints the two
results and the hashes of the two buffers; pairs checks that they are
equal, line by line, and that there were some.

loops: random kernels with loops of vector instructions, each written
twice: as it is (the oracle) and with .loop and .bound in front of its
loops, so that the assembler may write counted loops for them.  The
loops carry values from turn to turn, load and store through addresses
that may overlap, and take from 0 to 40 turns.

turns: a program in alang with random kernels whose loops have
independent turns (dfvm/ASSEMBLY.md, "Turns that wait for memory"):
lookups in tables at indexes that come from other lookups, with ifs,
loops inside the turn, a stack of the turn's own (frame) and more
locals than registers.  It prints sums of what the kernels give for
many numbers of turns; run_kernel_tests.sh builds it with --pipeline=0,
1 and 2, which must print the same.

regs: random functions for the code writer of the register functions
(dfvm/ASSEMBLY.md, "Register functions"): more locals than registers, an
operand stack deeper than its registers, calls with up to 12 arguments,
results of 2 to 8 words, function values, builtins, globals, strings,
alloca, a system call and returns in the middle.  Some functions cannot
be register functions (one holds another function, one yields), and a
coroutine calls register functions.  The program prints the results and
the hashes of the memory the functions wrote; run_kernel_tests.sh runs
it with --registers=1 and with --registers=0, which must print the same.
regs.expect is the last line of --functions: how many of the functions
have their values in registers."""
import math
import platform
import random
import struct
import sys


def fb(x):
    return struct.unpack('<q', struct.pack('<d', x))[0]


def f32(x):
    return struct.unpack('<f', struct.pack('<f', x))[0]


def bits(x):
    return struct.unpack('<I', struct.pack('<f', x))[0]


# === ops ===

A = [1, 2, 3, 4, 5, 6, 7, 8.5, 8, 2, 6, 4, 5, 3, 7, 1]
H = [i + 0.5 - 3 for i in range(16)]


def ops_f32(L):
    e = L.append
    e(".kernel @kf")
    for p in ["a", "h", "o"]:
        e("    param %s: i64" % p)
    e("    ret r: i64")
    e("    local v: f32x8")
    e("    local w: f32x8")
    e("    push_local a\n    f32x8.load\n    pop_local v")
    e("    push_local a\n    f32x8.load 32\n    pop_local w")
    for k, op in enumerate(["add", "sub", "mul", "div", "min", "max"]):
        e("    push_local o\n    push_local v\n    push_local w\n    f32x8.%s\n    f32x8.store %d" % (op, 32 * k))
    e("    push_local o\n    push_local w\n    push_local v\n    f32x8.min\n    f32x8.store 192")
    e("    push_local o\n    push_local w\n    push_local v\n    f32x8.max\n    f32x8.store 224")
    e("    push_local o\n    push_local v\n    f32x8.sqrt\n    f32x8.store 256")
    e("    push_local o\n    push_local h\n    f32x8.load_bf16\n    f32x8.store 288")
    e("    push_local o\n    push_local h\n    f32x8.load_bf16 16\n    f32x8.store 320")
    e("    push_local o\n    push_i64 %d\n    f32x8.splat\n    push_local v\n    f32x8.mul\n    f32x8.store 352" % fb(2.5))
    e("    push_local o\n    push_local v\n    push_local w\n    f32x8.add\n    push_local v\n    push_local w\n"
      "    f32x8.sub\n    f32x8.mul\n    push_local w\n    push_local w\n    f32x8.add\n    f32x8.div\n    f32x8.store 384")
    e("    push_local o\n    push_local v\n    f32x8.sum\n    f32.store 416")
    e("    push_local o\n    push_local w\n    f32x8.hmax\n    f32.store 420")
    e("    push_local o\n    push_i64 %d\n    call_builtin fsqrt 1\n    push_i64 %d\n    call_builtin fmul 2\n"
      "    push_i64 %d\n    call_builtin fsub 2\n    f32.store 424" % (fb(2.0), fb(3.0), fb(1.0)))
    e("    push_i64 0\n    pop_local r\n    push_local r\n    ret")
    e(".endfunc")
    # more locals than registers: 17 whole numbers, 10 vectors
    e(".kernel @kspill")
    e("    param s0: i64")
    for i in range(1, 17):
        e("    local s%d: i64" % i)
    for i in range(10):
        e("    local u%d: f32x8" % i)
    e("    ret r: i64")
    for i in range(1, 17):
        e("    push_local s%d\n    push_i64 %d\n    i64.add\n    pop_local s%d" % (i - 1, i, i))
    for i in range(10):
        e("    push_local s%d\n    call_builtin i2f 1\n    f32x8.splat\n    pop_local u%d" % (i, i))
    e("    push_local u0")
    for i in range(1, 10):
        e("    push_local u%d\n    f32x8.add" % i)
    e("    f32x8.sum\n    call_builtin f2i 1")
    for i in range(17):
        e("    push_local s%d\n    i64.add" % i)
    e("    pop_local r\n    push_local r\n    ret")
    e(".endfunc")

    v = [f32(x) for x in A[:8]]
    w = [f32(x) for x in A[8:]]
    h = [f32(x) for x in H]
    out = []
    out += [f32(a + b) for a, b in zip(v, w)]
    out += [f32(a - b) for a, b in zip(v, w)]
    out += [f32(a * b) for a, b in zip(v, w)]
    out += [f32(a / b) for a, b in zip(v, w)]
    out += [a if a < b else b for a, b in zip(v, w)]
    out += [a if a > b else b for a, b in zip(v, w)]
    out += [b if b < a else a for a, b in zip(v, w)]
    out += [b if b > a else a for a, b in zip(v, w)]
    out += [f32(math.sqrt(x)) for x in v]
    out += h
    out += [f32(f32(2.5) * a) for a in v]
    out += [f32(f32(f32(a + b) * f32(a - b)) / f32(b + b)) for a, b in zip(v, w)]
    s = [f32(v[j] + v[j + 4]) for j in range(4)]
    s = [f32(s[j] + s[j + 2]) for j in range(2)]
    out.append(f32(s[0] + s[1]))
    m = [w[j + 4] if w[j + 4] > w[j] else w[j] for j in range(4)]
    m = [m[j + 2] if m[j + 2] > m[j] else m[j] for j in range(2)]
    out.append(m[1] if m[1] > m[0] else m[0])
    out.append(f32(math.sqrt(2.0) * 3.0 - 1.0))
    return [bits(x) for x in out]


def ops_i8(L, R):
    e = L.append
    a8 = [R.randrange(-128, 128) for _ in range(64)]
    b8 = [R.randrange(-128, 128) for _ in range(64)]
    a8[:4] = [-128, -128, 127, -128]
    b8[:4] = [-128, 127, -128, -128]
    fl = [R.uniform(-100, 100) for _ in range(16)]
    fl[0:6] = [2068403382.0, -1231122442.7, -2147483520.0, 2147483520.0, -2.5, 2.5]
    fl[6:9] = [-0.5, 1e9 + 0.75, 0.0]
    e(".kernel @ki")
    for p in ["a", "b", "f", "o"]:
        e("    param %s: i64" % p)
    e("    ret r: i64")
    e("    local u: i32x8\n    local w: i32x8\n    local x: i8x32\n    local y: i32x8")
    e("    push_local o\n    push_local a\n    i8x32.load\n    push_local b\n    i8x32.load\n"
      "    i8x32.dot4\n    i32x8.to_f32\n    f32x8.store")
    e("    push_local a\n    i8x32.load 32\n    pop_local x")
    e("    push_local x\n    push_local b\n    i8x32.load 32\n    i8x32.dot4\n    pop_local u")
    e("    push_local o\n    push_local u\n    i32x8.to_f32\n    f32x8.store 32")
    e("    push_local o\n    push_local x\n    push_local x\n    i8x32.dot4\n    i32x8.to_f32\n    f32x8.store 64")
    e("    push_local a\n    i8x32.load\n    push_local b\n    i8x32.load\n    i8x32.dot4\n    pop_local w")
    e("    push_local o\n    push_local w\n    push_local u\n    i32x8.hadd\n    i32x8.to_f32\n    f32x8.store 96")
    e("    push_local o\n    push_local u\n    push_local u\n    i32x8.hadd\n    i32x8.to_f32\n    f32x8.store 128")
    e("    push_local o\n    push_i64 1000\n    i32x8.splat\n    push_local w\n    i32x8.add\n    push_local u\n"
      "    i32x8.sub\n    i32x8.to_f32\n    f32x8.store 160")
    e("    push_local o\n    push_i64 -7\n    i32x8.splat\n    push_local u\n    i32x8.sub\n    i32x8.to_f32\n"
      "    f32x8.store 192")
    e("    push_local o\n    push_local f\n    f32x8.load\n    f32x8.to_i32\n    i32x8.to_f32\n    f32x8.store 224")
    e("    push_local o\n    push_local f\n    f32x8.load 32\n    f32x8.to_i32\n    i32x8.to_f32\n    f32x8.store 256")
    e("    push_local o\n    push_local w\n    i32x8.sum\n    i64.store 288")
    e("    push_local o\n    push_local w\n    push_local u\n    i32x8.hadd\n    push_local u\n    push_local w\n"
      "    i32x8.hadd\n    i32x8.hadd\n    i32x8.sum\n    i64.store 296")
    e("    push_local o\n    push_local a\n    i8x32.load\n    push_local b\n    i8x32.load\n    i8x32.dot4\n"
      "    push_local a\n    i8x32.load 32\n    push_local b\n    i8x32.load 32\n    i8x32.dot4\n    i32x8.hadd\n"
      "    push_local u\n    i32x8.hadd\n    i32x8.to_f32\n    f32x8.store 304")
    # xor, rotl (from a result, into the same local, by 16), load and store
    e("    push_local o\n    push_local u\n    push_local w\n    i32x8.xor\n    i32x8.store 336")
    e("    push_local o\n    push_local u\n    push_local w\n    i32x8.xor\n    i32x8.rotl 7\n    i32x8.store 368")
    e("    push_local a\n    i32x8.load 32\n    i32x8.rotl 16\n    pop_local y")
    e("    push_local y\n    i32x8.rotl 31\n    pop_local y")
    e("    push_local o\n    push_local y\n    i32x8.store 400")
    e("    push_local y\n    i32x8.rotl 16\n    pop_local y")
    e("    push_local o\n    push_local y\n    i32x8.rotl 1\n    push_local y\n    i32x8.xor\n    i32x8.store 432")
    e("    push_local w\n    push_local y\n    i32x8.xor\n    pop_local y")
    e("    push_local o\n    push_local y\n    push_local y\n    i32x8.rotl 12\n    i32x8.add\n    i32x8.store 464")
    e("    push_i64 0\n    pop_local r\n    push_local r\n    ret")
    e(".endfunc")

    def dot4(x, y):
        return [sum(x[4 * k + m] * y[4 * k + m] for m in range(4)) for k in range(8)]

    def hadd(x, y):
        return [x[0] + x[1], x[2] + x[3], x[4] + x[5], x[6] + x[7],
                y[0] + y[1], y[2] + y[3], y[4] + y[5], y[6] + y[7]]

    def w32(n):
        n &= 0xffffffff
        return n - (1 << 32) if n >= 1 << 31 else n

    d0 = dot4(a8[:32], b8[:32])
    d1 = dot4(a8[32:], b8[32:])
    dxx = dot4(a8[32:], a8[32:])
    out = []
    for v in (d0, d1, dxx, hadd(d0, d1), hadd(d1, d1), [1000 + d0[i] - d1[i] for i in range(8)],
              [-7 - d1[i] for i in range(8)]):
        out += [bits(float(w32(z))) for z in v]
    ff = [f32(x) for x in fl]
    for blk in (ff[0:8], ff[8:16]):
        out += [bits(f32(float(int(x)))) for x in blk]
    for v in (w32(sum(d0)), w32(sum(hadd(hadd(d0, d1), hadd(d1, d0))))):
        q = v & 0xffffffffffffffff
        out += [q & 0xffffffff, q >> 32]
    out += [bits(float(z)) for z in hadd(hadd(d0, d1), d1)]

    def rotl(x, k):
        return [(z << k | (z & 0xffffffff) >> (32 - k)) & 0xffffffff for z in x]

    def xor(x, y):
        return [(p ^ q) & 0xffffffff for p, q in zip(x, y)]

    out += xor(d0, d1) + rotl(xor(d0, d1), 7)
    y = rotl(rotl(struct.unpack('<8I', bytes(x & 255 for x in a8[32:])), 16), 31)
    out += y
    y = rotl(y, 16)
    out += xor(rotl(y, 1), y)
    y = xor(d0, y)
    out += [(p + q) & 0xffffffff for p, q in zip(y, rotl(y, 12))]
    data = (bytes(x & 255 for x in a8), bytes(x & 255 for x in b8),
            b"".join(struct.pack('<f', x) for x in fl))
    return out, data


def ops(d):
    R = random.Random(5)
    L = []
    expf = ops_f32(L)
    expi, (da, db, df) = ops_i8(L, R)
    e = L.append
    e(".func @main")
    e("    ret r: i64\n    local a: i64\n    local h: i64\n    local o: i64\n    local i: i64")
    e("    local p: i64\n    local q: i64\n    local f: i64")
    e("    push_i64 64\n    call_builtin alloc 1\n    pop_local a")
    e("    push_i64 32\n    call_builtin alloc 1\n    pop_local h")
    e("    push_i64 512\n    call_builtin alloc 1\n    pop_local o")
    for i, x in enumerate(A):
        e("    push_local a\n    push_i64 %d\n    f32.store %d" % (fb(float(x)), 4 * i))
    for i, x in enumerate(H):
        e("    push_local h\n    push_i64 %d\n    bf16.store %d" % (fb(x), 2 * i))
    e("    push_local a\n    push_local h\n    push_local o\n    call @kf 3\n    pop")
    e("    push_i64 0\n    pop_local i")
    e("M1:\n    push_local i\n    push_i64 %d\n    i64.lt\n    br_ifz M2" % len(expf))
    e("    push_local o\n    push_local i\n    push_i64 4\n    i64.mul\n    i64.add\n    i64.load32_u\n"
      "    call_builtin println_i64 1\n    pop")
    e("    push_local i\n    push_i64 1\n    i64.add\n    pop_local i\n    br M1")
    e("M2:")
    e("    push_i64 100\n    call @kspill 1\n    call_builtin println_i64 1\n    pop")
    for nm, data in (("p", da), ("q", db), ("f", df)):
        e("    push_i64 %d\n    call_builtin alloc 1\n    pop_local %s" % (len(data), nm))
        for i in range(0, len(data), 8):
            e("    push_local %s\n    push_i64 %d\n    i64.store %d" % (nm, struct.unpack('<q', data[i:i + 8])[0], i))
    e("    push_i64 512\n    call_builtin alloc 1\n    pop_local o")
    e("    push_local p\n    push_local q\n    push_local f\n    push_local o\n    call @ki 4\n    pop")
    e("    push_i64 0\n    pop_local i")
    e("M3:\n    push_local i\n    push_i64 %d\n    i64.lt\n    br_ifz M4" % len(expi))
    e("    push_local o\n    push_local i\n    push_i64 4\n    i64.mul\n    i64.add\n    i64.load32_u\n"
      "    call_builtin println_i64 1\n    pop")
    e("    push_local i\n    push_i64 1\n    i64.add\n    pop_local i\n    br M3")
    e("M4:")
    e("    push_i64 0\n    pop_local r\n    push_local r\n    ret")
    e(".endfunc")
    # s_i = 100 + 1 + ... + i; the 8 lanes of u0 + ... + u9, then every s_i
    s = [100 + sum(range(1, i + 1)) for i in range(17)]
    spill = 8 * sum(s[:10]) + sum(s)
    with open(d + "/ops.dfasm", "w") as f:
        f.write("\n".join(L) + "\n")
    with open(d + "/ops.expect", "w") as f:
        f.write("\n".join(str(x) for x in expf + [spill] + expi) + "\n")


# === random ===

NLOC = 20
BUF = 128


class Gen:
    maxdepth = 5

    def __init__(self, R):
        self.R = R
        self.out = []
        self.label = 0

    def const(self):
        R = self.R
        k = R.random()
        if k < 0.4:
            return R.randint(0, 40)
        if k < 0.6:
            return R.randint(-5000, 5000)
        if k < 0.75:
            return R.choice([1, 2, 4, 8, 16, 32, 64, 4095, 4096, 65535])
        if k < 0.9:
            return R.randint(-(1 << 63), (1 << 63) - 1)
        return R.randint(0, (1 << 32) + 5)

    def e(self, s):
        self.out.append("    " + s)

    def newlabel(self):
        self.label += 1
        return "L%d" % self.label

    # an expression: the lines that compute it
    def expr(self, depth, budget):
        R = self.R
        k = R.random()
        if budget <= 0 or depth >= self.maxdepth or k < 0.25:
            return self.leaf()
        if k < 0.55:
            op = R.choice(["i64.add", "i64.sub", "i64.mul", "i64.and", "i64.or", "i64.xor"])
            a = self.expr(depth, budget - 1)
            b = self.expr(depth + 1, budget - 1)
            return a + b + [op]
        if k < 0.62:
            op = R.choice(["i64.shl", "i64.shr"])
            a = self.expr(depth, budget - 1)
            if R.random() < 0.5:
                return a + ["push_i64 %d" % R.randint(0, 63), op]
            b = self.expr(depth + 1, budget - 1)
            return a + b + ["push_i64 63", "i64.and", op]
        if k < 0.67:
            op = R.choice(["i64.div", "i64.rem"])
            a = self.expr(depth, budget - 1)
            b = self.expr(depth + 1, budget - 1)
            return a + b + ["push_i64 65535", "i64.and", "push_i64 1", "i64.or", op]
        if k < 0.70:
            return self.expr(depth, budget - 1) + ["i64.neg"]
        if k < 0.80:
            return self.cond(depth, budget - 1)
        if k < 0.88:
            return self.load()
        return self.flt(depth, budget - 1)

    def leaf(self):
        if self.R.random() < 0.6:
            return ["push_local %s" % self.R.choice(self.names)]
        return ["push_i64 %d" % self.const()]

    def cond(self, depth, budget):
        R = self.R
        op = R.choice(["i64.eq", "i64.ne", "i64.lt", "i64.le", "i64.gt", "i64.ge", "i64.lt_u", "i64.le_u"])
        a = self.expr(depth, budget - 1)
        b = self.expr(depth + 1, budget - 1)
        c = a + b + [op]
        k = R.random()
        if k < 0.2:
            c = c + ["i64.eqz"]
        elif k < 0.4 and depth <= 3:
            op2 = R.choice(["i64.lt", "i64.le_u", "i64.ne", "i64.ge"])
            c = c + self.expr(depth + 1, 1) + self.expr(depth + 2, 1) + [op2, R.choice(["i64.and", "i64.or"])]
        return c

    def load(self):
        R = self.R
        t, sz = R.choice([("i64.load", 8), ("i64.load8_u", 1), ("i64.load8_s", 1),
                          ("i64.load16_u", 2), ("i64.load16_s", 2),
                          ("i64.load32_u", 4), ("i64.load32_s", 4),
                          ("f32.load", 4), ("bf16.load", 2)])
        off = R.randrange(0, BUF - 8, sz)
        if R.random() < 0.5:
            return ["push_local %s" % self.addr(), "%s %d" % (t, off)]
        # p + i * size with an index from a local
        return ["push_local %s" % self.addr(), "push_local %s" % R.choice(self.names), "push_i64 %d" % (BUF // sz - 8),
                "i64.and", "push_i64 %d" % sz, "i64.mul", "i64.add", t]

    def flt(self, depth, budget):
        # float builtins, kept in range so that f2i gives the same on every
        # processor
        R = self.R
        a = self.expr(depth, budget - 1) + ["push_i64 1048575", "i64.and", "call_builtin i2f 1"]
        k = R.random()
        if k < 0.5 and depth <= 4:
            op = R.choice(["fadd", "fsub", "fmul", "fdiv"])
            b = self.expr(depth + 1, budget - 1) + ["push_i64 255", "i64.and", "push_i64 1", "i64.or",
                                                    "call_builtin i2f 1"]
            a = a + b + ["call_builtin %s 2" % op]
        elif k < 0.7:
            a = a + ["call_builtin fsqrt 1"]
        elif k < 0.85:
            return a + ["call_builtin f32_round 1"]
        return a + ["call_builtin f2i 1"]

    # the local with the address of the memory of a load or a store
    def addr(self):
        return "p"

    # a kernel has 6 registers for its operand stack
    def fits(self, code):
        return self.depth_of(code) <= 6

    def depth_of(self, code):
        d = 0
        m = 0
        for c in code:
            w = c.split()[0]
            if w in ("push_local", "push_i64"):
                d += 1
            elif w in ("i64.neg", "i64.eqz"):
                pass
            elif w == "call_builtin":
                if not c.endswith(" 1"):
                    d -= 1
            elif w.startswith("i64.load") or w in ("f32.load", "bf16.load"):
                pass
            else:
                d -= 1
            m = max(m, d)
        return m

    def stmt(self, depth_budget):
        R = self.R
        k = R.random()
        if k < 0.45 or depth_budget <= 0:
            while True:
                c = self.expr(0, 4)
                if self.fits(c):
                    break
            for x in c:
                self.e(x)
            self.e("pop_local %s" % R.choice(self.locals))
        elif k < 0.65:
            t, sz = R.choice([("i64.store", 8), ("i64.store8", 1), ("i64.store16", 2),
                              ("i64.store32", 4), ("f32.store", 4), ("bf16.store", 2)])
            off = R.randrange(0, BUF - 8, sz)
            while True:
                c = self.expr(1, 3)
                if t in ("f32.store", "bf16.store") and R.random() < 0.5:
                    c = self.flt(1, 2)
                if self.fits(["push_local p"] + c):
                    break
            self.e("push_local %s" % self.addr())
            for x in c:
                self.e(x)
            self.e("%s %d" % (t, off))
        elif k < 0.85:
            el = self.newlabel()
            en = self.newlabel()
            while True:
                c = self.cond(0, 3)
                if self.fits(c):
                    break
            for x in c:
                self.e(x)
            self.e(R.choice(["br_ifz", "br_if"]) + " " + el)
            for _ in range(R.randint(1, 3)):
                self.stmt(depth_budget - 1)
            self.e("br " + en)
            self.out.append(el + ":")
            for _ in range(R.randint(0, 2)):
                self.stmt(depth_budget - 1)
            self.out.append(en + ":")
        else:
            cnt = self.counters.pop() if self.counters else None
            if cnt is None:
                return self.stmt(0)
            lh = self.newlabel()
            lx = self.newlabel()
            self.e("push_i64 0")
            self.e("pop_local %s" % cnt)
            self.out.append(lh + ":")
            self.e("push_local %s" % cnt)
            self.e("push_i64 %d" % R.randint(1, 5))
            self.e("i64.lt")
            self.e("br_ifz " + lx)
            for _ in range(R.randint(1, 3)):
                self.stmt(depth_budget - 1)
            self.e("push_local %s" % cnt)
            self.e("push_i64 1")
            self.e("i64.add")
            self.e("pop_local %s" % cnt)
            self.e("br " + lh)
            self.out.append(lx + ":")

    def function(self):
        self.out = []
        self.names = ["x", "y", "z"] + ["l%d" % i for i in range(NLOC)]
        self.locals = ["l%d" % i for i in range(NLOC)]
        self.counters = ["c%d" % i for i in range(4)]
        for p in ["x", "y", "z", "p"]:
            self.e("param %s: i64" % p)
        self.e("ret r: i64")
        for i in range(NLOC):
            self.e("local l%d: i64" % i)
        for i in range(4):
            self.e("local c%d: i64" % i)
        for _ in range(self.R.randint(4, 14)):
            self.stmt(2)
        # the result: a mix of every local
        self.e("push_i64 0")
        for nm in self.names:
            self.e("push_i64 31")
            self.e("i64.mul")
            self.e("push_local %s" % nm)
            self.e("i64.xor")
        self.e("ret")
        return self.out


def rand(seed, d, nfn=40):
    R = random.Random(seed)
    g = Gen(R)
    L = []
    for n in range(nfn):
        body = g.function()
        L.append(".func @f%d" % n)
        L += body
        L.append(".endfunc")
        L.append(".kernel @k%d" % n)
        L += body
        L.append(".endfunc")
    cases = []
    for _ in range(6):
        cases.append(([g.const() for _ in range(3)], bytes(R.randrange(256) for _ in range(BUF))))
    e = L.append
    e(".func @main")
    e("    ret r: i64\n    local b1: i64\n    local b2: i64\n    local h: i64")
    e("    push_i64 %d\n    call_builtin alloc 1\n    pop_local b1" % BUF)
    e("    push_i64 %d\n    call_builtin alloc 1\n    pop_local b2" % BUF)

    def fill(b, buf):
        for i in range(0, BUF, 8):
            e("    push_local %s\n    push_i64 %d\n    i64.store %d" % (b, struct.unpack('<q', buf[i:i + 8])[0], i))

    def hashbuf(b):
        e("    push_i64 0\n    pop_local h")
        for i in range(0, BUF, 8):
            e("    push_local h\n    push_i64 1000003\n    i64.mul\n    push_local %s\n    i64.load %d\n"
              "    i64.xor\n    pop_local h" % (b, i))
        e("    push_local h\n    call_builtin println_i64 1\n    pop")

    for n in range(nfn):
        for xs, buf in cases:
            fill("b1", buf)
            fill("b2", buf)
            for nm, b in (("f", "b1"), ("k", "b2")):
                for x in xs:
                    e("    push_i64 %d" % x)
                e("    push_local %s\n    call @%s%d 4\n    call_builtin println_i64 1\n    pop" % (b, nm, n))
            hashbuf("b1")
            hashbuf("b2")
    e("    push_i64 0\n    pop_local r\n    push_local r\n    ret")
    e(".endfunc")
    with open(d + "/random.dfasm", "w") as f:
        f.write("\n".join(L) + "\n")


# === register functions ===

RSTR = ["", "a", "register", "values in registers and on the machine stack"]
FOLD = ["i64.add", "i64.xor", "i64.sub"]


def write_nr():
    """The number of the system call write on the machine that runs the
    tests, None when it is not known here."""
    if platform.system() in ("Darwin", "FreeBSD"):
        return 4
    if platform.system() == "Linux":
        return 1 if platform.machine() in ("x86_64", "amd64") else 64
    return None


class RegGen(Gen):
    """The functions of regs.dfasm.  self.funcs has what can be called:
    (name, number of parameters, number of results, level).  A function
    calls random functions at 3 places at most, and one of level 1 only
    outside of its loops, so that no run takes long; there is no level
    above 2."""
    maxdepth = 12

    def __init__(self, R):
        Gen.__init__(self, R)
        self.funcs = []
        self.nr = write_nr()

    def fits(self, code):
        return True

    def addr(self):
        if self.hasq and self.R.random() < 0.4:
            return "q"
        return "p"

    def expr(self, depth, budget):
        R = self.R
        if budget > 0 and depth < self.maxdepth:
            k = R.random()
            if k < 0.12:
                return self.call(depth, budget - 1)
            if k < 0.20:
                return self.other(depth, budget - 1)
        return Gen.expr(self, depth, budget)

    # the lines after a call that take the words of its result and make
    # one value of them
    def words(self, nres):
        R = self.R
        c = []
        if nres == 2:
            c = ["push_ret2", R.choice(FOLD)]
        if nres > 2:
            m = R.randint(1, nres)
            c = ["push_retn %d" % k for k in range(2, m + 1)]
            c += [R.choice(FOLD) for _ in range(m - 1)]
        return c

    def call(self, depth, budget):
        R = self.R
        cands = [f for f in self.funcs
                 if not f[0].startswith("@f") or (self.sites < 3 and (f[3] == 0 or (f[3] == 1 and self.top)))]
        name, npar, nres, level = R.choice(cands)
        if name.startswith("@f"):
            self.sites += 1
        self.level = max(self.level, level + 1)
        ptr = R.random() < 0.25
        c = ["push_fn %s" % name] if ptr else []
        d = depth + len(c)
        for i in range(npar):
            if name.startswith("@f") and i == npar - 1:
                c += ["push_local p"]
            else:
                c += self.expr(d + i, min(budget, 1))
        c += ["call_ptr %d" % (npar + 1)] if ptr else ["call %s %d" % (name, npar)]
        return c + self.words(nres)

    def other(self, depth, budget):
        R = self.R
        k = R.randrange(10)
        if k == 0:
            return ["push_global @g%d" % R.randrange(4)]
        if k == 1:
            return ["push_null"]
        if k == 2:
            s = R.choice(RSTR[1:])
            return ['push_str "%s"' % s, "i64.load8_u %d" % R.randint(0, len(s))]
        if k == 3:
            return ['push_str "%s"' % R.choice(RSTR), "call_builtin str_len 1"]
        if k == 4:
            return ['push_str "%s"' % R.choice(RSTR), 'push_str "%s"' % R.choice(RSTR), "call_builtin str_eq 2"]
        if k == 5:
            return ["call_builtin target_os 0", "call_builtin target_cpu 0", "i64.add"]
        if k == 6:
            op = R.choice(["i64.div_u", "i64.rem_u"])
            a = self.expr(depth, budget)
            b = self.expr(depth + 1, budget)
            return a + b + ["push_i64 65535", "i64.and", "push_i64 1", "i64.or", op]
        if k == 7:
            return self.expr(depth, budget) + ["push_i64 %d" % R.randint(0, 63), "i64.shr_u"]
        if k == 8:
            # nothing is written: the result is 0
            if self.nr is None or R.random() < 0.5:
                return ["push_i64 1", "push_local p", "push_i64 0", "call_builtin os_write 3"]
            return ["push_i64 %d" % self.nr, "push_i64 1", "push_local p", "push_i64 0", "syscall 3"]
        return ["push_i64 16", "call_builtin alloc 1", "i64.load"]

    # the lines that return from the function, first the words
    def ret_code(self, first):
        R = self.R
        c = list(first)
        for i in range(1, self.nres):
            c += self.expr(i, 1)
        return c + [["ret"], ["ret2"]][self.nres - 1] if self.nres <= 2 else c + ["retn %d" % self.nres]

    def stmt(self, depth_budget):
        top = self.top
        self.top = depth_budget == 2
        self.stmt1(depth_budget)
        self.top = top

    def stmt1(self, depth_budget):
        R = self.R
        k = R.random()
        if k < 0.08 and depth_budget > 0 and self.base < 12:
            # statements with n values below them on the operand stack
            n = R.randint(2, 11)
            for i in range(n):
                for x in self.expr(i, 1):
                    self.e(x)
            self.base += n
            for _ in range(R.randint(1, 3)):
                self.stmt(depth_budget - 1)
            self.base -= n
            for i in range(n - 1):
                self.e(R.choice(FOLD))
            self.e("pop_local %s" % R.choice(self.locals))
        elif k < 0.12:
            for x in self.expr(0, 3):
                self.e(x)
            self.e("pop_global @g%d" % R.randrange(4))
        elif k < 0.15:
            for x in self.expr(0, 3):
                self.e(x)
            self.e("pop")
        elif k < 0.19 and depth_budget > 0:
            # a return in the middle, and lines that never run behind it
            lk = self.newlabel()
            for x in self.cond(0, 2):
                self.e(x)
            self.e(R.choice(["br_ifz", "br_if"]) + " " + lk)
            for x in self.ret_code(self.expr(0, 2)):
                self.e(x)
            if R.random() < 0.5:
                self.e("push_i64 %d" % self.const())
                self.e("pop_local %s" % R.choice(self.locals))
            self.out.append(lk + ":")
        else:
            Gen.stmt(self, depth_budget)

    def function(self, name):
        R = self.R
        self.out = []
        self.base = 0
        self.level = 0
        self.sites = 0
        self.top = True
        npar = R.randint(0, 9)
        nloc = R.choice([R.randint(2, 18), R.randint(2, 18), R.randint(30, 70)])
        self.nres = R.choice([1, 1, 1, 2, 2, 3, 4, 5, 8])
        self.hasq = R.random() < 0.3
        pars = ["x%d" % i for i in range(npar)]
        self.locals = ["l%d" % i for i in range(nloc)]
        self.names = pars + self.locals
        self.counters = ["c%d" % i for i in range(4)]
        for p in pars + ["p"]:
            self.e("param %s: i64" % p)
        self.e("ret r: i64")
        for nm in self.locals + self.counters:
            self.e("local %s: i64" % nm)
        if self.hasq:
            # memory on the stack, with every word written
            self.e("local q: i64")
            self.e("push_i64 %d\n    call_builtin alloca 1\n    pop_local q" % BUF)
            for i in range(0, BUF, 8):
                self.e("push_local q\n    push_i64 %d\n    i64.store %d" % (R.randint(-99, 99), i))
        for _ in range(R.randint(4, 14)):
            self.stmt(2)
        # the result: a mix of every local
        mix = ["push_i64 0"]
        for nm in self.names:
            mix += ["push_i64 31", "i64.mul", "push_local %s" % nm, "i64.xor"]
        for x in self.ret_code(mix):
            self.e(x)
        self.funcs.append((name, npar + 1, self.nres, self.level))
        return self.out


# the functions of regs.dfasm that are the same for every seed: @w12
# takes more arguments than the operand stack has registers; @outer holds
# another function and @drop yields, so neither is a register function;
# @drive resumes the coroutine @gen, which calls @w12, until it is done;
# @big (regs_big) has 600 locals, a frame of more than 4096 bytes.
REGS_FIXED = """.func @w12
%s
    ret r: i64
    push_i64 0
%s
    ret
.endfunc
.func @outer
    param a: i64
    param b: i64
    ret r: i64
    br L1
.func @inner
    param a: i64
    ret r: i64
    push_local a
    push_i64 3
    i64.mul
    ret
.endfunc
L1:
    push_local a
    call @inner 1
    push_local b
    i64.add
    ret
.endfunc
.func @drop
    param a: i64
    ret r: i64
    push_local a
    yield
    push_local a
    push_i64 1
    i64.add
    ret
.endfunc
.coro @gen
    param n: i64
    param b: i64
    ret r: i64
    local i: i64
L1:
    push_local i
    push_local n
    i64.lt
    br_ifz L2
%s
    call @w12 12
    yield
    push_local i
    push_i64 1
    i64.add
    pop_local i
    br L1
L2:
    push_local b
    push_local i
    call @outer 2
    coro_ret
.endfunc
.func @drive
    param n: i64
    param b: i64
    ret r: i64
    local c: i64
    local keep: i64
    push_local n
    push_i64 7
    i64.and
    pop_local n
    push_fn @gen
    push_local n
    push_local b
    call_builtin coro_create 3
    pop_local c
    push_local n
    push_i64 7
    i64.mul
    pop_local keep
L1:
    push_local r
    push_i64 31
    i64.mul
    push_local keep
    push_local c
    call_builtin coro_resume 1
    i64.add
    i64.xor
    pop_local r
    push_local c
    call_builtin coro_done 1
    br_ifz L1
    push_local r
    push_local keep
    call @drop 1
    i64.add
    ret
.endfunc
"""


def regs_big():
    L = [".func @big", "    param a: i64", "    ret r: i64"]
    L += ["    local v%d: i64" % i for i in range(600)]
    used = list(range(0, 600, 7)) + [599]
    for i in used:
        L += ["    push_local a", "    push_i64 %d" % (i * i + 1), "    i64.mul", "    pop_local v%d" % i]
    # v1 was never written: it is 0
    L += ["    push_local v1"]
    for i in used:
        L += ["    push_i64 31", "    i64.mul", "    push_local v%d" % i, "    i64.xor"]
    L += ["    push_local v%d" % used[-1 - i] for i in range(12)]
    L += ["    call @w12 12", "    i64.add", "    ret", ".endfunc"]
    return L


def regs(seed, d, nfn=40):
    R = random.Random(seed)
    g = RegGen(R)
    L = [".global @g%d: i64 = %d" % (i, v) for i, v in enumerate([0, 5, -77, 1 << 40])]
    L.append((REGS_FIXED % ("\n".join("    param a%d: i64" % i for i in range(12)),
                            "\n".join("    push_i64 %d\n    i64.mul\n    push_local a%d\n    i64.add" % (i + 3, i)
                                       for i in range(12)),
                            "\n".join("    push_local %s" % "inb"[i % 3] for i in range(12)))).rstrip())
    L += regs_big()
    g.funcs += [("@w12", 12, 1, 0), ("@outer", 2, 1, 0), ("@drop", 1, 1, 0), ("@drive", 2, 1, 0),
                ("@big", 1, 1, 0)]
    for n in range(nfn):
        L.append(".func @f%d" % n)
        L += g.function("@f%d" % n)
        L.append(".endfunc")
    cases = []
    for _ in range(4):
        cases.append(([g.const() for _ in range(9)], bytes(R.randrange(256) for _ in range(BUF))))
    e = L.append
    e(".func @main")
    e("    ret r: i64\n    local b: i64\n    local h: i64")
    e("    push_i64 %d\n    call_builtin alloc 1\n    pop_local b" % BUF)
    for name, npar, nres, level in g.funcs:
        if not name.startswith("@f"):
            continue
        for xs, buf in cases:
            for i in range(0, BUF, 8):
                e("    push_local b\n    push_i64 %d\n    i64.store %d" % (struct.unpack('<q', buf[i:i + 8])[0], i))
            for x in xs[:npar - 1]:
                e("    push_i64 %d" % x)
            e("    push_local b\n    call %s %d" % (name, npar))
            if nres == 2:
                e("    push_ret2")
            for k in range(2, nres + 1 if nres > 2 else 0):
                e("    push_retn %d" % k)
            for k in range(nres - 1):
                e("    push_i64 31\n    i64.mul\n    i64.add")
            e("    call_builtin println_i64 1\n    pop")
            e("    push_i64 0\n    pop_local h")
            for i in range(0, BUF, 8):
                e("    push_local h\n    push_i64 1000003\n    i64.mul\n    push_local b\n    i64.load %d\n"
                  "    i64.xor\n    pop_local h" % i)
            e("    push_local h\n    call_builtin println_i64 1\n    pop")
    for n in (0, 1, 5):
        e("    push_i64 %d\n    push_i64 %d\n    call @drive 2\n    call_builtin println_i64 1\n    pop" % (n, 1000 - n))
        e("    push_i64 %d\n    call @big 1\n    call_builtin println_i64 1\n    pop" % (n * 1000003 - 7))
    for i in range(4):
        e("    push_global @g%d\n    call_builtin println_i64 1\n    pop" % i)
    e("    push_i64 0\n    pop_local r\n    push_local r\n    ret")
    e(".endfunc")
    with open(d + "/regs.dfasm", "w") as f:
        f.write("\n".join(L) + "\n")
    # every function but @outer and @drop: @w12, @inner, @drive, @big,
    # the random ones and main, of all but the coroutine
    with open(d + "/regs.expect", "w") as f:
        f.write("%d of %d functions have their values in registers\n" % (nfn + 5, nfn + 7))


# === loops ===

LBUF = 32768


class LoopGen:
    """One kernel: params a0 .. (addresses), n, m (the limits), i0, j0
    (the first values of the counters), x (a number for splats), o (where
    the vector locals go behind the loop)."""

    def __init__(self, R):
        self.R = R

    def e(self, *lines):
        for s in lines:
            self.out.append("    " + s)

    def address(self, k):
        """The address of stream k in this turn, in one of many forms."""
        R = self.R
        base, cnt, scale = self.streams[k]
        c = R.choice([0, 0, 0, 1, 2, 5]) if scale < 64 else 0
        idx = ["push_local %s" % cnt]
        if c:
            idx += ["push_i64 %d" % c, "i64.add"]
        if scale != 1 or R.random() < 0.3:
            if R.random() < 0.3:
                idx += ["push_i64 %d" % (scale.bit_length() - 1), "i64.shl"]
            elif R.random() < 0.2:
                idx = ["push_i64 %d" % scale] + idx + ["i64.mul"]
            else:
                idx += ["push_i64 %d" % scale, "i64.mul"]
        if R.random() < 0.2:
            a = idx + ["push_local %s" % base, "i64.add"]
        else:
            a = ["push_local %s" % base] + idx + ["i64.add"]
        return a

    def load(self, ty, depth):
        R = self.R
        k = R.randrange(len(self.streams))
        a = self.address(k)
        if ty == "f":
            if depth < 2 and R.random() < 0.3:
                # any 16 bits may be a NaN: a < b ? a : b makes it b
                off = R.randrange(-64, 96, 2)
                return a + ["f32x8.load_bf16 %d" % off] + self.clamp()
            off = R.choice([0, 0, 32, 64, R.randrange(-64, 96, 4)])
            return a + ["f32x8.load %d" % off]
        off = R.choice([0, 0, 32, 64, 96, R.randrange(-64, 96)])
        return a + ["%s.load %d" % ("i32x8" if ty == "i" else "i8x32", off)]

    def clamp(self):
        return ["push_i64 %d" % fb(100.0), "f32x8.splat", "f32x8.min",
                "push_i64 %d" % fb(-100.0), "f32x8.splat", "f32x8.max"]

    def expr(self, ty, depth, budget):
        """Lines that leave a vector of type ty on the vector stack, which
        has depth vectors before (3 is the most it may have)."""
        R = self.R
        have = [v for v, t in self.vecs if t == ty]
        k = R.random()
        if budget <= 0 or depth >= 2 or k < 0.25:
            if have and R.random() < 0.6:
                return ["push_local %s" % R.choice(have)]
            return self.load(ty, depth)
        if ty == "f":
            if k < 0.80:
                op = R.choice(["add", "add", "sub", "mul", "min", "max"])
                return self.expr("f", depth, budget - 1) + self.expr("f", depth + 1, budget - 1) + ["f32x8." + op]
            if k < 0.86:
                return self.expr("f", depth, budget - 1) + ["push_i64 %d" % fb(R.choice([0.5, 3.0, -1.25])), "f32x8.splat",
                                                            "f32x8." + R.choice(["div", "mul", "add"])]
            if k < 0.90:
                return self.expr("f", depth, budget - 1) + ["push_i64 0", "f32x8.splat", "f32x8.max", "f32x8.sqrt"]
            if k < 0.95:
                return ["push_local x", "call_builtin i2f 1", "f32x8.splat"] if R.random() < 0.2 else \
                    ["push_local y", "f32x8.splat"]
            return self.clamped(depth, budget) + ["f32x8.to_i32", "i32x8.to_f32"]
        if ty == "i":
            if k < 0.60:
                op = R.choice(["add", "sub", "xor", "hadd"])
                return self.expr("i", depth, budget - 1) + self.expr("i", depth + 1, budget - 1) + ["i32x8." + op]
            if k < 0.75:
                return self.expr("i", depth, budget - 1) + ["i32x8.rotl %d" % R.randint(1, 31)]
            if k < 0.80:
                return ["push_local x", "i32x8.splat"]
            return self.expr("b", depth, budget - 1) + self.expr("b", depth + 1, budget - 1) + ["i8x32.dot4"]
        return self.load("b", depth)

    def clamped(self, depth, budget):
        return self.expr("f", min(depth, 2), budget - 1) + self.clamp()

    def vec_type(self):
        if self.world == "f":
            return "f"
        return self.R.choice(["i", "i", "i", "b"])

    def stmt(self):
        R = self.R
        if R.random() < 0.3:
            # a store
            k = R.randrange(len(self.streams))
            self.e(*self.address(k))
            if self.world == "f":
                self.e(*self.clamped(0, 3))
                self.e("f32x8.store %d" % R.choice([0, 0, 32, 64, R.randrange(-64, 96, 4)]))
            else:
                if R.random() < 0.15:
                    self.e(*(self.expr("i", 0, 3) + ["i32x8.to_f32", "f32x8.store %d" % R.randrange(-64, 96)]))
                else:
                    self.e(*self.expr("i", 0, 3))
                    self.e("i32x8.store %d" % R.choice([0, 0, 32, 64, R.randrange(-64, 96)]))
            return
        v, t = R.choice(self.vecs)
        if t == "f":
            # v may be in it: a sum or a product that grows
            if R.random() < 0.5:
                self.e("push_local %s" % v, *(self.expr("f", 1, 2) + ["f32x8.add", "pop_local %s" % v]))
            else:
                self.e(*self.clamped(0, 3))
                self.e("pop_local %s" % v)
        else:
            self.e(*self.expr(t, 0, 4))
            self.e("pop_local %s" % v)

    def step(self, c):
        self.e("push_local %s" % c, "push_i64 %d" % self.steps[c], "i64.add", "pop_local %s" % c)

    def loop(self, label, n):
        R = self.R
        bounds = []
        for c, lim in (("i", "n"), ("j", "m")):
            if c == "j" and not self.two:
                continue
            bounds.append((c, self.consts[c], self.rel[c], lim))
        self.out.append("    .loop H%d" % label)
        for b in bounds:
            self.out.append("    .bound %s %d %s %s" % b)
        self.out.append("H%d:" % label)
        for k, (c, v, rel, lim) in enumerate(bounds):
            self.e("push_local %s" % c)
            if v:
                self.e("push_i64 %d" % v, "i64.add")
            self.e("push_local %s" % lim, "i64.%s" % rel)
            if k:
                self.e("i64.and")
        self.e("br_ifz E%d" % label)
        body = R.randint(1, n)
        early = R.randrange(body) if R.random() < 0.2 else -1
        for k in range(body):
            self.stmt()
            if k == early:
                self.step("j")
        if early < 0:
            self.step("j")
        self.step("i")
        self.e("br H%d" % label)
        self.out.append("E%d:" % label)

    def function(self):
        R = self.R
        self.out = []
        self.world = R.choice(["f", "i"])
        self.two = R.random() < 0.4
        self.steps = {"i": R.choice([1, 2, 4, 8, 8, 16, 32]), "j": R.choice([1, 2, 4, 8, 32])}
        if not self.two and R.random() < 0.2:
            self.steps["j"] = R.choice([3, 5, 12])
        self.rel = {c: R.choice(["le", "lt"]) for c in "ij"}
        self.consts = {c: R.choice([0, self.steps[c], self.steps[c], R.randint(-9, 40)]) for c in "ij"}
        self.streams = []
        for k in range(R.choice([1, 2, 2, 3, 3, 4, 5, 6, 8])):
            c = R.choice("iiij")
            stride = R.choice([32, 32, 32, 64, 16, 4, 128])
            scale = 1
            while self.steps[c] * scale < stride:
                scale *= 2
            if self.world == "f" and self.steps[c] * scale % 4:
                scale *= 4
            self.streams.append(("a%d" % k, c, scale))
        nv = R.choice([1, 2, 3, 4, 5, 6, 8, 14])
        self.vecs = [("v%d" % k, self.vec_type()) for k in range(nv)]
        for k in range(8):
            self.e("param a%d: i64" % k)
        for p in ["n", "m", "i0", "j0", "x", "o"]:
            self.e("param %s: i64" % p)
        self.e("ret r: i64", "local i: i64", "local j: i64", "local y: i64", "local w: i64", "local t: i64")
        for v, t in self.vecs:
            self.e("local %s: %s" % (v, {"f": "f32x8", "i": "i32x8", "b": "i8x32"}[t]))
        busy = R.random() < 0.3
        if busy:
            # 14 more locals that need a register more than the others
            for k in range(14):
                self.e("local q%d: i64" % k)
            self.e("push_i64 0", "pop_local w")
            self.out.append("B1:")
            self.out.append("B2:")
            self.out.append("B3:")
            for k in range(14):
                self.e("push_local q%d" % k, "push_local w", "i64.add", "push_i64 %d" % k, "i64.add", "pop_local q%d" % k)
            self.e("push_local w", "push_i64 1", "i64.add", "pop_local w")
            for k in (3, 2, 1):
                self.e("push_local w", "push_i64 %d" % (4 * k), "i64.rem", "br_if B%d" % k)
        self.e("push_local i0", "pop_local i", "push_local j0", "pop_local j")
        self.e("push_local x", "push_i64 1023", "i64.and", "call_builtin i2f 1", "push_i64 %d" % fb(64.0),
               "call_builtin fdiv 2", "pop_local y")
        for v, t in self.vecs:
            if t == "b":
                self.e("push_local o", "i8x32.load %d" % R.randrange(0, 64), "pop_local %s" % v)
            elif t == "i":
                self.e("push_local x", "push_i64 %d" % R.randint(1, 1 << 20), "i64.mul", "i32x8.splat", "pop_local %s" % v)
            else:
                self.e("push_i64 %d" % fb(R.randint(-40, 40) / 4.0), "f32x8.splat", "pop_local %s" % v)
        n = R.choice([3, 5, 8, 16])
        k = R.random()
        if k < 0.6:
            self.loop(1, n)
        elif k < 0.8:
            # the next loop goes on where this one ended
            self.loop(1, n)
            self.e("push_local n", "push_i64 %d" % (self.steps["i"] * 5), "i64.add", "pop_local n")
            self.e("push_local m", "push_i64 %d" % (self.steps["j"] * 6), "i64.add", "pop_local m")
            self.loop(2, n)
        else:
            # a loop around it
            self.e("push_i64 0", "pop_local t")
            self.out.append("O1:")
            self.loop(1, n)
            self.e("push_local n", "push_i64 %d" % (self.steps["i"] * 7), "i64.add", "pop_local n")
            self.e("push_local m", "push_i64 %d" % (self.steps["j"] * 4), "i64.add", "pop_local m")
            self.e("push_local t", "push_i64 1", "i64.add", "pop_local t")
            self.e("push_local t", "push_i64 3", "i64.lt", "br_if O1")
        at = 0
        for v, t in self.vecs:
            if R.random() < 0.8:
                self.e("push_local o", "push_local %s" % v)
                if t == "b":
                    self.e("push_local %s" % v, "i8x32.dot4")
                self.e("%s.store %d" % ("f32x8" if t == "f" else "i32x8", at))
            at += 32
        self.e("push_local i", "push_i64 31", "i64.mul", "push_local j", "i64.xor")
        if busy:
            for k in range(14):
                self.e("push_i64 31", "i64.mul", "push_local q%d" % k, "i64.xor")
        self.e("ret")
        return self.out

    def case(self):
        """The arguments, the addresses as offsets into the buffer."""
        R = self.R
        big = R.random() < 0.2
        start = {"i": R.choice([0, 0, 8, -16, 100]), "j": R.choice([0, 0, 3, -7])}
        if big:
            start = {"i": (1 << 40) + 24, "j": -(1 << 33) + 1}
        lim = {}
        for c in "ij":
            t = R.choice([0, 1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 13, 20, 40])
            if c == "j" and R.random() < 0.5:
                t = 40
            st = self.steps[c]
            last = start[c] + self.consts[c] + (t - 1) * st
            lim[c] = last + R.randrange(st) + (1 if self.rel[c] == "lt" else 0)
        args = []
        mid = R.randrange(2048, 4096, 4)
        for k in range(8):
            if k >= len(self.streams):
                args.append(R.randrange(1000))
                continue
            _, c, scale = self.streams[k]
            p = R.random()
            if p < 0.25:
                at = mid
            elif p < 0.5:
                at = mid + R.randrange(-300, 300, 4)
            else:
                at = 1024 + 1600 * R.randrange(6) + R.randrange(0, 64, 4)
            if self.world == "i" and R.random() < 0.2:
                at += R.randrange(4)
            args.append(("b", at - start[c] * scale))
        return args + [lim["i"], lim["j"], start["i"], start["j"], R.randrange(1 << 20), ("b", LBUF - 512)]


def loops(seed, d, nfn=80, ncase=8):
    R = random.Random(1000 + seed)
    g = LoopGen(R)
    L = []
    e = L.append
    calls = []
    for n in range(nfn):
        body = g.function()
        e(".kernel @f%d" % n)
        L.extend(s for s in body if not s.startswith("    .loop") and not s.startswith("    .bound"))
        e(".endfunc")
        e(".kernel @k%d" % n)
        L.extend(body)
        e(".endfunc")
        for _ in range(ncase):
            calls.append((n, g.case()))
    # words that are f32 of k / 8, |k| < 512
    e(".func @fill")
    e("    param b: i64\n    param s: i64\n    ret r: i64\n    local i: i64")
    e("F1:\n    push_local i\n    push_i64 %d\n    i64.lt\n    br_ifz F2" % (LBUF // 4))
    e("    push_local s\n    push_i64 6364136223846793005\n    i64.mul\n    push_i64 1442695040888963407\n"
      "    i64.add\n    pop_local s")
    e("    push_local b\n    push_local i\n    push_i64 4\n    i64.mul\n    i64.add")
    e("    push_local s\n    push_i64 33\n    i64.shr\n    push_i64 1023\n    i64.and\n    push_i64 512\n    i64.sub\n"
      "    call_builtin i2f 1\n    push_i64 %d\n    call_builtin fdiv 2\n    f32.store" % fb(8.0))
    e("    push_local i\n    push_i64 1\n    i64.add\n    pop_local i\n    br F1")
    e("F2:\n    push_i64 0\n    ret\n.endfunc")
    e(".func @hash")
    e("    param b: i64\n    ret r: i64\n    local i: i64\n    local h: i64")
    e("G1:\n    push_local i\n    push_i64 %d\n    i64.lt\n    br_ifz G2" % (LBUF // 8))
    e("    push_local h\n    push_i64 1000003\n    i64.mul\n    push_local b\n    push_local i\n    push_i64 8\n"
      "    i64.mul\n    i64.add\n    i64.load\n    i64.xor\n    pop_local h")
    e("    push_local i\n    push_i64 1\n    i64.add\n    pop_local i\n    br G1")
    e("G2:\n    push_local h\n    ret\n.endfunc")
    e(".func @main")
    e("    ret r: i64\n    local b1: i64\n    local b2: i64")
    for b in ("b1", "b2"):
        e("    push_i64 %d\n    call_builtin alloc 1\n    pop_local %s" % (LBUF, b))
    for c, (n, args) in enumerate(calls):
        for nm, b in (("f", "b1"), ("k", "b2")):
            e("    push_local %s\n    push_i64 %d\n    call @fill 2\n    pop" % (b, c + 1))
            for a in args:
                if isinstance(a, tuple):
                    e("    push_local %s\n    push_i64 %d\n    i64.add" % (b, a[1]))
                else:
                    e("    push_i64 %d" % a)
            e("    call @%s%d 14\n    call_builtin println_i64 1\n    pop" % (nm, n))
        for b in ("b1", "b2"):
            e("    push_local %s\n    call @hash 1\n    call_builtin println_i64 1\n    pop" % b)
    e("    push_i64 0\n    pop_local r\n    push_local r\n    ret")
    e(".endfunc")
    with open(d + "/loops.dfasm", "w") as f:
        f.write("\n".join(L) + "\n")


class TurnGen:
    """Random kernels of alang whose while loop has independent turns."""

    def __init__(self, R):
        self.R = R

    def simple(self):
        """A value without a load from a table: a variable, the key, a
        number, a local of the function, the turn's own element."""
        R = self.R
        k = R.randrange(7)
        if k < 3 and self.vars:
            return R.choice(self.vars)
        if k < 4:
            return "u64(x[i])"
        if k < 5:
            return str(R.choice([0, 1, 2, 3, 5, 7, 63, 255, 1000003, 0xffffffff]))
        if k < 6 or not self.own:
            return "u64(%s)" % R.choice(self.outer)
        return "out[i]"

    def load(self):
        """A load at an index made of simple values: every value is a
        u64.  (A load inside the index of a load, with its checks, needs
        more than the 6 numbers that a kernel's expression may hold; the
        chains of loads go through variables.)"""
        R = self.R
        ix = self.simple()
        if R.randrange(2):
            ix = "(%s %s %s)" % (ix, R.choice(["+", "^", "*"]), self.simple())
        if self.stack and R.randrange(4) == 0:
            return "st[%s & 7]" % ix
        t = R.choice(["t0", "t0", "t1", "t2"])
        return "u64(%s[%s %% u64(%s.len)])" % (t, ix, t)

    def term(self, depth):
        if depth <= 1 and self.R.randrange(3) == 0:
            return self.load()
        return self.simple()

    def expr(self, depth=0):
        R = self.R
        if depth >= 2 or R.randrange(3) == 0:
            return self.term(depth)
        k = R.randrange(8)
        a = self.expr(depth + 1)
        if k == 0:
            return "u64(popcount(%s))" % a
        if k == 1:
            return "(%s >> %d)" % (a, R.randrange(1, 40))
        b = self.term(depth + 1)
        return "(%s %s %s)" % (a, R.choice(["+", "+", "-", "*", "^", "&", "|"]), b)

    def cond(self):
        R = self.R
        return "(%s & %d) %s %d" % (self.expr(1), R.choice([1, 3, 7, 15]), R.choice(["==", "!=", "<"]), R.randrange(1, 4))

    def stmts(self, n, depth, pad):
        R = self.R
        L = []
        for _ in range(n):
            k = R.randrange(10)
            if k < 4 or not self.vars:
                v = "v%d" % self.nv
                self.nv += 1
                L.append("%slet %s: u64 = %s" % (pad, v, self.load() if R.randrange(2) else self.expr()))
                self.new.append(v)
            elif k < 6:
                L.append("%smut %s = %s" % (pad, R.choice(self.vars), self.expr()))
            elif k < 8 and depth < 2:
                L.append("%sif %s {" % (pad, self.cond()))
                L.extend(self.block(R.randrange(1, 3), depth + 1, pad + "    "))
                if R.randrange(2):
                    L.append("%s} else {" % pad)
                    L.extend(self.block(R.randrange(1, 3), depth + 1, pad + "    "))
                L.append("%s}" % pad)
            elif k < 9 and depth < 2:
                j = "j%d" % self.nv
                self.nv += 1
                L.append("%slet %s: u64 = 0" % (pad, j))
                L.append("%swhile %s < (%s & 7) {" % (pad, j, R.choice(self.vars)))
                L.extend(self.block(R.randrange(1, 3), depth + 1, pad + "    "))
                if R.randrange(4) == 0:
                    L.append("%s    if %s {" % (pad, self.cond()))
                    L.append("%s        break" % pad)
                    L.append("%s    }" % pad)
                L.append("%s    mut %s = %s + 1" % (pad, j, j))
                L.append("%s}" % pad)
            elif self.stack:
                # (the value first: behind the address of a store an
                # expression with a check has no room on the stack)
                v = "v%d" % self.nv
                self.nv += 1
                L.append("%slet %s: u64 = %s" % (pad, v, self.expr()))
                L.append("%smut st[%s & 7] = %s" % (pad, self.simple(), v))
            else:
                L.append("%smut %s = %s" % (pad, R.choice(self.vars), self.expr()))
            # a variable is known to the statements behind its let, in
            # its block
            self.vars.extend(self.new)
            self.new = []
        return L

    def block(self, n, depth, pad):
        keep = list(self.vars)
        L = self.stmts(n, depth, pad)
        self.vars = keep
        return L

    def function(self, n):
        R = self.R
        self.nv = 0
        self.vars = []
        self.new = []
        self.nc = R.choice([1, 2, 6, 12])
        self.own = R.randrange(4) == 0
        self.stack = R.randrange(3) == 0
        step = R.choice([1, 1, 1, 2, 4])
        L = ["kernel fn k%d(t0: [u64], t1: [u32], t2: [u16], x: [u32], out: [u64]%s) (r: i64) {"
             % (n, "".join(", c%d: i64" % c for c in range(self.nc)))]
        L.append("    let i: i64 = 0")
        # locals of the function that the loop reads: with 12 parameters
        # more than there are registers
        self.outer = ["c%d" % c for c in range(self.nc)]
        for c in range(self.nc):
            if R.randrange(2):
                L.append("    let d%d: i64 = c%d * %d + %d" % (c, c, R.randrange(1, 9), R.randrange(100)))
                self.outer.append("d%d" % c)
        L.append("    while i < x.len && i < out.len {")
        if self.stack:
            L.append("        let st: [u64] = frame([u64], 8)")
        L.extend(self.stmts(R.randrange(2, 7), 0, "        "))
        L.append("        let res: u64 = %s" % self.expr())
        L.append("        mut out[i] = res")
        L.append("        mut i = i + %d" % step)
        L.append("    }")
        L.append("    mut r = i")
        L.append("}")
        return L, self.nc


def turns(seed, d, nfn=24):
    R = random.Random(5000 + seed)
    g = TurnGen(R)
    L = ["// written by kernel_tests.py turns %d" % seed, ""]
    fns = []
    for n in range(nfn):
        body, nc = g.function(n)
        L.extend(body)
        L.append("")
        fns.append(nc)
    L.append("""fn mix(s: u64) (r: u64) {
    let x: u64 = s
    mut x = x ^ (x >> 12)
    mut x = x ^ (x << 25)
    mut x = x ^ (x >> 27)
    mut r = x * 0x2545f4914f6cdd1d
}

fn main() (r: i64) {
    let t0: [u64] = make([u64], 4099)
    let t1: [u32] = make([u32], 1021)
    let t2: [u16] = make([u16], 257)
    let x: [u32] = make([u32], 3000)
    let out: [u64] = make([u64], 3000)
    let s: u64 = %d
    for i in 0..4099 {
        mut s = mix(s + 1)
        mut t0[i] = s
    }
    for i in 0..1021 {
        mut s = mix(s + 1)
        mut t1[i] = u32(s >> 32)
    }
    for i in 0..257 {
        mut s = mix(s + 1)
        mut t2[i] = u16(s >> 48)
    }
    for i in 0..3000 {
        mut s = mix(s + 1)
        mut x[i] = u32(s >> 32)
    }
    let h: u64 = 0
    let e: i64 = 0""" % (seed * 7919 + 13))
    counts = [0, 1, 2, 7, 8, 9, 31, 64, 300, 2600]
    for n, nc in enumerate(fns):
        for c in counts:
            args = "".join(", %d" % R.randrange(-50, 1000) for _ in range(nc))
            L.append("    for i in 0..%d {" % c)
            L.append("        mut out[i] = x[i] * %d" % R.randrange(1, 99))
            L.append("    }")
            L.append("    mut e = k%d(t0, t1, t2, x[0..%d], out[0..%d]%s)" % (n, c, c, args))
            L.append("    mut h = u64(e)")
            L.append("    for i in 0..%d {" % c)
            L.append("        mut h = h * 1000003 + out[i]")
            L.append("    }")
            L.append("    println(h)")
    L.append("    mut r = 0")
    L.append("}")
    with open(d + "/turns.al", "w") as f:
        f.write("\n".join(L) + "\n")


def pow2(d):
    """pow2.al in d: divisions, remainders and masks by powers of two,
    which the code writers make shifts of, in kernel functions and in
    ordinary ones, against the same with the number in a variable, which
    is a real division.  The program prints how many it tried and how
    many were wrong."""
    ks = [1, 2, 6, 8, 16, 31, 32, 33, 47, 62]
    out = []
    for kind, pre in (("kernel fn", "k"), ("fn", "f")):
        for k in ks:
            c = 1 << k
            out.append(f"""{kind} {pre}_div_{k}(x: i64) (r: i64) {{
    mut r = x / {c}
}}

{kind} {pre}_rem_{k}(x: i64) (r: i64) {{
    mut r = x % {c}
}}

{kind} {pre}_divu_{k}(x: u64) (r: u64) {{
    mut r = x / {c}
}}

{kind} {pre}_remu_{k}(x: u64) (r: u64) {{
    mut r = x % {c}
}}

{kind} {pre}_low_{k}(x: u64) (r: u64) {{
    mut r = x & {c - 1}
}}

// in an expression, with the flags of a comparison around it
{kind} {pre}_mix_{k}(x: i64, y: i64) (r: i64) {{
    let a: i64 = 0
    if x / {c} < y % {c} {{
        mut a = (x % {c}) * 3 + y / {c}
    }} else {{
        mut a = (y / {c}) - (x % {c})
    }}
    mut r = a + (x & {c - 1})
}}

""")
    out.append("""fn sdiv(x: i64, c: i64) (r: i64) {
    mut r = x / c
}

fn srem(x: i64, c: i64) (r: i64) {
    mut r = x % c
}

fn udiv(x: u64, c: u64) (r: u64) {
    mut r = x / c
}

fn urem(x: u64, c: u64) (r: u64) {
    mut r = x % c
}

fn mix(x: i64, y: i64, c: i64) (r: i64) {
    let a: i64 = 0
    if sdiv(x, c) < srem(y, c) {
        mut a = srem(x, c) * 3 + sdiv(y, c)
    } else {
        mut a = sdiv(y, c) - srem(x, c)
    }
    mut r = a + (x & (c - 1))
}

fn check(x: i64, y: i64) (bad: i64) {
    let ux: u64 = u64(x)
    mut bad = 0
""")
    for pre in ("k", "f"):
        for k in ks:
            c = 1 << k
            out.append(f"""    if {pre}_div_{k}(x) != sdiv(x, {c}) {{ mut bad = bad + 1 }}
    if {pre}_rem_{k}(x) != srem(x, {c}) {{ mut bad = bad + 1 }}
    if {pre}_divu_{k}(ux) != udiv(ux, {c}) {{ mut bad = bad + 1 }}
    if {pre}_remu_{k}(ux) != urem(ux, {c}) {{ mut bad = bad + 1 }}
    if {pre}_low_{k}(ux) != urem(ux, {c}) {{ mut bad = bad + 1 }}
    if {pre}_mix_{k}(x, y) != mix(x, y, {c}) {{ mut bad = bad + 1 }}
""")
    out.append("""}

fn main() (r: i64) {
    let bad: i64 = 0
    let n: i64 = 0
    // around 0, around every power of two with both signs, the ends of
    // the range, and numbers of a generator
    let edge: [i64] = make([i64], 10 + 63 * 6 + 600)
    let m: i64 = 0
    for d in 0..5 {
        mut edge[m] = d - 2
        mut edge[m + 1] = 9223372036854775805 + d
        mut m = m + 2
    }
    for b in 0..63 {
        for d in 0..3 {
            mut edge[m] = (1 << b) + d - 1
            mut edge[m + 1] = -(1 << b) + d - 1
            mut m = m + 2
        }
    }
    let s: u64 = 88172645463325252
    for i in 0..300 {
        mut s = s ^ (s << 13)
        mut s = s ^ (s >> 7)
        mut s = s ^ (s << 17)
        mut edge[m] = i64(s)
        mut edge[m + 1] = i64(s) >> (i % 60)
        mut m = m + 2
    }
    for i in 0..edge.len {
        mut bad = bad + check(edge[i], edge[(i * 7 + 3) % edge.len])
        mut n = n + 1
    }
    print("numbers: ")
    println(n)
    print("wrong: ")
    println(bad)
    mut r = 0
    if bad != 0 { mut r = 1 }
}
""")
    with open(d + "/pow2.al", "w") as f:
        f.write("".join(out))


def counted(path, level):
    """Enough loops of loops.dfasm must have become counted loops, with
    --pipeline=2 most of them of two stages or more."""
    lines = [s for s in open(path) if "loop" in s]
    one = sum("one turn at a time" in s for s in lines)
    many = sum("stages of" in s for s in lines)
    ok = len(lines) > 0
    if level == "0":
        ok = len(lines) == 0
    if level == "1":
        ok = ok and many == 0 and one * 2 >= len(lines)
    if level == "2":
        ok = ok and many * 3 >= len(lines)
    if not ok:
        print("%d loops, %d counted, %d of them with more than one stage" % (len(lines), one + many, many))
    return 0 if ok else 1


def pairs(path):
    v = open(path).read().split()
    calls = len(v) // 4
    bad = [i for i in range(calls) if v[4 * i] != v[4 * i + 1] or v[4 * i + 2] != v[4 * i + 3]]
    if calls == 0 or len(v) % 4 != 0 or bad:
        print("%d calls, %d differ (the first: function %s)" % (calls, len(bad), bad[0] // 6 if bad else "-"))
        return 1
    return 0


if __name__ == "__main__":
    if sys.argv[1] == "ops":
        ops(sys.argv[2])
    elif sys.argv[1] == "random":
        rand(int(sys.argv[2]), sys.argv[3])
    elif sys.argv[1] == "loops":
        loops(int(sys.argv[2]), sys.argv[3])
    elif sys.argv[1] == "regs":
        regs(int(sys.argv[2]), sys.argv[3])
    elif sys.argv[1] == "turns":
        turns(int(sys.argv[2]), sys.argv[3])
    elif sys.argv[1] == "pow2":
        pow2(sys.argv[2])
    elif sys.argv[1] == "counted":
        sys.exit(counted(sys.argv[2], sys.argv[3]))
    else:
        sys.exit(pairs(sys.argv[2]))
