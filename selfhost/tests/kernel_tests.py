"""Tests of the kernel functions of the DFVM assembler (.kernel,
dfvm/ASSEMBLY.md, "Kernel functions"); run_kernel_tests.sh runs them.

    kernel_tests.py ops DIR          writes DIR/ops.dfasm and DIR/ops.expect
    kernel_tests.py random SEED DIR  writes DIR/random.dfasm
    kernel_tests.py pairs FILE       checks the output of random.dfasm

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
equal, line by line, and that there were some."""
import math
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
        if budget <= 0 or depth >= 5 or k < 0.25:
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
            return ["push_local p", "%s %d" % (t, off)]
        # p + i * size with an index from a local
        return ["push_local p", "push_local %s" % R.choice(self.names), "push_i64 %d" % (BUF // sz - 8),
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
                if self.depth_of(c) <= 6:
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
                if self.depth_of(["push_local p"] + c) <= 6:
                    break
            self.e("push_local p")
            for x in c:
                self.e(x)
            self.e("%s %d" % (t, off))
        elif k < 0.85:
            el = self.newlabel()
            en = self.newlabel()
            while True:
                c = self.cond(0, 3)
                if self.depth_of(c) <= 6:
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
    else:
        sys.exit(pairs(sys.argv[2]))
