#!/usr/bin/env python3
"""Check the vector kernels against selfhost/tests/vec_reference.py.

  vec_check.py run WORKDIR COMMAND...
      Write the test data and the cases into WORKDIR, run
      COMMAND DATA CASES OUT once for every set of data (COMMAND is a build
      of selfhost/tests/vec_kernels.al), and compare what it wrote with
      the reference, bit for bit.

  vec_check.py write WORKDIR
      Only write the files: data.N.bin and cases.bin.  For a machine
      without python3: run the program there and bring out.N.bin back.

  vec_check.py compare WORKDIR
      Only compare out.N.bin in WORKDIR with the reference.

A result that is not a number (NaN) may differ in its sign and payload
bits between processors, so there every NaN is accepted.  Everything else
must match in every bit.

Needs nothing but the standard library.
"""
import os
import random
import struct
import subprocess
import sys

# no __pycache__ directory next to the tests
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vec_reference as ref  # noqa: E402

GUARD = 8
GUARDWORD = 0x7FC0DEAD
N = 4200
SETS = 5

KINDS = {"dot": 1, "sumsq": 2, "dotbf": 3, "sum": 4, "max": 5, "argmax": 6,
         "add": 7, "sub": 8, "mul": 9, "scale": 10, "axpy": 11, "sqrt": 12,
         "bf2f": 13, "fill": 14, "exp": 15, "tanh": 16, "gelu": 17,
         "matvec": 18, "f2q8": 19, "bf2q8": 20, "mvq8": 21, "f2q8k": 22, "mvq4k": 23, "mvq6k": 24, "mvq40": 25}
SCALARS = [0.1, -3.5, 1e-3, 1.0, 0.0, 1e39, 3.0000000001]
# every length up to 70 covers each count of elements left over after the
# blocks of 32, 8 and 4; the others sit around the block sizes
LENGTHS = list(range(0, 71)) + [95, 96, 97, 127, 128, 129, 255, 256, 257,
                                1000, 1536, 4097, -1, -7]
OFFSETS = [0, 1, 5]
# matrix times vector: (rows, columns); the matrix is the w data
MATRICES = [(1, 0), (0, 5), (-1, 3), (3, 1), (5, 31), (4, 32), (3, 33),
            (7, 64), (2, 95), (6, 100), (2, 257), (1, 1000), (4, 1000)]
# 8-bit matrix times vector: every count of whole blocks left over after
# the groups of 256 values, with and without a part of a block
Q8_MATRICES = [(1, 0), (0, 5), (-1, 3), (2, -5), (3, 1), (5, 31), (4, 32),
               (3, 33), (2, 64), (2, 95), (2, 255), (2, 256), (2, 257),
               (3, 300), (1, 511), (1, 512), (1, 513), (1, 800), (2, 1000),
               (4, 1000), (1, 2560)]
# Q4_K rows (the bytes of w) times a q8k vector (b made q8k by the kernel):
# whole blocks of 256 values
Q4K_MATRICES = [(1, 0), (0, 256), (-1, 256), (1, 256), (3, 256), (2, 512), (4, 1280), (2, 2560),
                (3, 4096)]
# Q6_K rows the same way (210 bytes for 256 values); Q4_0 rows (18 bytes
# for 32 values) times b made q8: every count of whole blocks left over
# after the groups of 8
Q6K_MATRICES = [(1, 0), (0, 256), (-1, 256), (1, 256), (3, 256), (2, 512), (4, 1280), (2, 2560),
                (2, 3584)]
Q40_MATRICES = [(1, 0), (0, 32), (-1, 32), (1, 32), (3, 64), (2, 96), (2, 224), (2, 256), (3, 288),
                (1, 480), (2, 512), (4, 800), (3, 1024), (2, 2560), (1, 4096)]


def make_data(number):
    rng = random.Random(1000 + number)
    a = [ref.f32(rng.gauss(0, 1) * rng.choice([1e-3, 1.0, 50.0, 1e6])) for _ in range(N)]
    b = [ref.f32(rng.gauss(0, 1) * rng.choice([1e-2, 1.0, 7.0])) for _ in range(N)]
    w = [ref.f32_bits(ref.f32(rng.gauss(0, 1))) >> 16 for _ in range(N)]
    if number == 1:
        # nothing below zero (square roots), equal values and zeros of
        # both signs
        a = [abs(v) for v in a]
        for i in range(0, N, 7):
            a[i] = a[3]
        for i in range(5, N, 11):
            a[i] = 0.0
        for i in range(6, N, 13):
            a[i] = -0.0
        # whole blocks of zeros, and of numbers so small that their
        # scale is zero
        for i in range(100, 170):
            a[i] = 0.0 if i % 3 else -0.0
        for i in range(300, 372):
            a[i] = ref.bits_f32(1 + i % 2)
    if number == 2:
        # NaN, infinities, negative zero and a denormal number
        for values in (a, b):
            idx = rng.sample(range(N), 300)
            for i in idx[:60]:
                values[i] = float("nan")
            for i in idx[60:120]:
                values[i] = ref.INF
            for i in idx[120:180]:
                values[i] = -ref.INF
            for i in idx[180:240]:
                values[i] = -0.0
            for i in idx[240:]:
                values[i] = ref.f32(1e-42)
        for i in rng.sample(range(N), 40):
            w[i] = 0x7FC0
        for i in rng.sample(range(N), 40):
            w[i] = 0xFF80
        for i in rng.sample(range(N), 40):
            w[i] = 0x8000
    if number == 3:
        # NaN and nothing else in front: a maximum over NaN only
        for i in range(200):
            a[i] = float("nan")
    if number == 4:
        # nothing above zero and zeros of both signs: the sign of the
        # maximum shows the order of the comparisons
        a = [-abs(v) for v in a]
        zeros = rng.sample(range(N), N // 3)
        for i in zeros[::2]:
            a[i] = 0.0
        for i in zeros[1::2]:
            a[i] = -0.0
    return a, b, w


def all_cases():
    out = []
    for off in OFFSETS:
        for n in LENGTHS:
            if n > 300 and off == 5:
                continue
            for name in ("dot", "sumsq", "dotbf", "sum", "max", "argmax"):
                out.append((name, off, n, 0.0, 0))
            for name in ("add", "sub", "mul", "sqrt"):
                out.append((name, off, n, 0.0, 0))
                out.append((name, off, n, 0.0, 1))
            out.append(("bf2f", off, n, 0.0, 0))
            s = SCALARS[(n + off) % len(SCALARS)]
            out.append(("scale", off, n, s, 0))
            out.append(("scale", off, n, s, 1))
            out.append(("axpy", off, n, s, 0))
            out.append(("fill", off, n, s, 0))
            # same 2: the source is b
            for name in ("exp", "tanh", "gelu"):
                for same in (0, 1, 2):
                    out.append((name, off, n, 0.0, same))
        for rows, cols in MATRICES:
            # the number of columns goes where the float of the others is
            out.append(("matvec", off, rows, cols, 0))
        for n in LENGTHS:
            if n > 300 and off == 5:
                continue
            out.append(("f2q8", off, n, 0.0, 0))
            out.append(("bf2q8", off, n, 0.0, 0))
        # same 0: the rows of w and the vector b, made q8 by the kernels
        # above; same 1: the bytes of w and of a taken as q8 data
        for rows, cols in Q8_MATRICES:
            out.append(("mvq8", off, rows, cols, 0))
            out.append(("mvq8", off, rows, cols, 1))
        for n in (0, 256, 512, 1024, 4096, -256):
            out.append(("f2q8k", off, n, 0.0, 0))
        for rows, cols in Q4K_MATRICES:
            out.append(("mvq4k", off, rows, cols, 0))
        for rows, cols in Q6K_MATRICES:
            out.append(("mvq6k", off, rows, cols, 0))
        for rows, cols in Q40_MATRICES:
            out.append(("mvq40", off, rows, cols, 0))
    return out


def q8k_size(n):
    """The bytes of a q8k vector of n values (whole blocks of 256)."""
    return max(n, 0) // 256 * 304


def q8k_from_bytes(data, pos, n):
    """The q8k blocks of n values in the bytes data at pos."""
    blocks = []
    for b in range(max(n, 0) // 256):
        p = pos + 304 * b
        values = [v - 256 if v >= 128 else v for v in data[p:p + 256]]
        sums = list(struct.unpack_from("<16h", data, p + 256))
        scale = struct.unpack_from("<f", data, p + 288)[0]
        blocks.append((scale, values, sums, data[p + 292:p + 304]))
    return blocks


def q8_size(n):
    """The bytes of a q8 vector of n values."""
    n = max(n, 0)
    return 4 * ((n + 31) // 32) + n


def out_words(name, n):
    """The words of 4 bytes a kernel that writes to a destination writes."""
    if name in ("f2q8", "bf2q8"):
        return (q8_size(n) + 3) // 4
    if name == "f2q8k":
        return q8k_size(n) // 4
    return max(n, 0)


def q8_from_bytes(data, pos, cols):
    """The q8 vector of cols values in the bytes data at pos."""
    nb = (max(cols, 0) + 31) // 32
    scales = list(struct.unpack_from(f"<{nb}f", data, pos))
    values = [v - 256 if v >= 128 else v for v in data[pos + 4 * nb:pos + 4 * nb + max(cols, 0)]]
    return scales, values


def out_size(cases):
    total = 0
    for name, _off, n, _s, _same in cases:
        total += 8 if KINDS[name] <= 6 else 4 * (out_words(name, n) + 2 * GUARD)
    return total


def write_files(work):
    cases = all_cases()
    with open(os.path.join(work, "cases.bin"), "wb") as f:
        f.write(struct.pack("<4q", N, len(cases), out_size(cases), 0))
        for name, off, n, s, same in cases:
            bits = struct.unpack("<q", struct.pack("<d", s))[0]
            if name in ("matvec", "mvq8", "mvq4k", "mvq6k", "mvq40"):
                bits = s
            f.write(struct.pack("<5q", KINDS[name], off, n, bits, same))
    for number in range(SETS):
        a, b, w = make_data(number)
        with open(os.path.join(work, f"data.{number}.bin"), "wb") as f:
            f.write(struct.pack(f"<{N}f", *a))
            f.write(struct.pack(f"<{N}f", *b))
            f.write(struct.pack(f"<{N}H", *w))


def expected(case, a, b, w):
    name, off, n, s, _same = case
    nn = max(n, 0)
    A, B, W = a[off:off + nn], b[off:off + nn], w[off:off + nn]
    if name == "dot":
        return ref.vec_dot_f32(A, B)
    if name == "sumsq":
        return ref.vec_sumsq_f32(A)
    if name == "dotbf":
        return ref.vec_dot_bf16_f32(W, B)
    if name == "sum":
        return ref.vec_sum_f32(A)
    if name == "max":
        return ref.vec_max_f32(A)
    if name == "argmax":
        return ref.vec_argmax_f32(A)
    if name == "add":
        return ref.vec_add_f32(A, B)
    if name == "sub":
        return ref.vec_sub_f32(A, B)
    if name == "mul":
        return ref.vec_mul_f32(A, B)
    if name == "scale":
        return ref.vec_scale_f32(A, s)
    if name == "axpy":
        return ref.vec_axpy_f32(A, s, B)
    if name == "sqrt":
        return ref.vec_sqrt_f32(A)
    if name == "fill":
        return ref.vec_fill_f32(n, s)
    src = B if _same == 2 else A
    if name == "exp":
        return ref.vec_exp_f32(src)
    if name == "tanh":
        return ref.vec_tanh_f32(src)
    if name == "gelu":
        return ref.vec_gelu_tanh_f32(src)
    if name == "matvec":
        return ref.vec_matvec_bf16_f32(w[off:], b[off:], n, s)
    if name == "f2q8":
        return ref.vec_f32_to_q8(A)
    if name == "bf2q8":
        return ref.vec_bf16_to_q8(W)
    if name == "mvq8":
        cols = s
        if _same == 0:
            if cols <= 0:
                rows_q8 = [([], [])] * nn
            else:
                rows_q8 = [ref.vec_bf16_to_q8(w[off + r * cols:off + (r + 1) * cols])
                           for r in range(nn)]
            xq = ref.vec_f32_to_q8(b[off:off + max(cols, 0)])
        else:
            wbytes = struct.pack(f"<{len(w)}H", *w)
            abytes = struct.pack(f"<{len(a)}f", *a)
            size = q8_size(cols)
            rows_q8 = [q8_from_bytes(wbytes, 2 * off + r * size, cols) for r in range(nn)]
            xq = q8_from_bytes(abytes, 4 * off, cols)
        return ref.vec_matvec_q8(rows_q8, xq, cols)
    if name == "f2q8k":
        return ref.vec_f32_to_q8k(A)
    if name == "mvq4k":
        cols = s
        wbytes = struct.pack(f"<{len(w)}H", *w)
        size = max(cols, 0) // 256 * 144
        rows = [wbytes[2 * off + r * size:2 * off + (r + 1) * size] for r in range(nn)]
        return ref.vec_matvec_q4k(rows, ref.vec_f32_to_q8k(b[off:off + max(cols, 0)]))
    if name == "mvq6k":
        cols = s
        wbytes = struct.pack(f"<{len(w)}H", *w)
        size = max(cols, 0) // 256 * 210
        rows = [wbytes[2 * off + r * size:2 * off + (r + 1) * size] for r in range(nn)]
        return ref.vec_matvec_q6k(rows, ref.vec_f32_to_q8k(b[off:off + max(cols, 0)]))
    if name == "mvq40":
        cols = s
        wbytes = struct.pack(f"<{len(w)}H", *w)
        size = max(cols, 0) // 32 * 18
        rows = [wbytes[2 * off + r * size:2 * off + (r + 1) * size] for r in range(nn)]
        return ref.vec_matvec_q4_0(rows, ref.vec_f32_to_q8(b[off:off + max(cols, 0)]), max(cols, 0))
    raise ValueError(name)


def is_nan_bits(bits):
    return (bits & 0x7F800000) == 0x7F800000 and (bits & 0x007FFFFF) != 0


def compare(work):
    cases = all_cases()
    total = 0
    failures = 0
    for number in range(SETS):
        a, b, w = make_data(number)
        path = os.path.join(work, f"out.{number}.bin")
        try:
            out = open(path, "rb").read()
        except OSError:
            print(f"FAIL: {path} is missing")
            failures += 1
            continue
        if len(out) != out_size(cases):
            print(f"FAIL: {path} has {len(out)} bytes, not {out_size(cases)}")
            failures += 1
            continue
        pos = 0
        for case in cases:
            name, off, n, s, same = case
            nn = max(n, 0)
            total += 1
            ok = True
            if name == "argmax":
                got = struct.unpack_from("<q", out, pos)[0]
                pos += 8
                want = expected(case, a, b, w)
                ok = got == want
            elif KINDS[name] <= 6:
                got = struct.unpack_from("<d", out, pos)[0]
                got_bits = out[pos:pos + 8]
                pos += 8
                want = expected(case, a, b, w)
                if want != want:
                    ok = got != got
                else:
                    ok = got_bits == struct.pack("<d", want)
            elif name == "f2q8k":
                m = out_words(name, n)
                words = struct.unpack_from(f"<{m + 2 * GUARD}I", out, pos)
                ok = all(g == GUARDWORD for g in words[:GUARD] + words[GUARD + m:])
                body = out[pos + 4 * GUARD:pos + 4 * (GUARD + m)]
                pos += 4 * (m + 2 * GUARD)
                got = q8k_from_bytes(body, 0, n)
                want = expected(case, a, b, w)
                ok = ok and len(got) == len(want)
                for gb, wb in zip(got, want):
                    ok = ok and gb[3] == bytes(12)
                    if wb is not None:
                        ok = ok and ref.f32_bits(gb[0]) == ref.f32_bits(wb[0]) and gb[1] == wb[1] \
                            and gb[2] == wb[2]
            elif name in ("f2q8", "bf2q8"):
                m = out_words(name, n)
                words = struct.unpack_from(f"<{m + 2 * GUARD}I", out, pos)
                ok = all(g == GUARDWORD for g in words[:GUARD] + words[GUARD + m:])
                body = out[pos + 4 * GUARD:pos + 4 * (GUARD + m)]
                pos += 4 * (m + 2 * GUARD)
                guard = struct.pack("<I", GUARDWORD) * 2
                size = q8_size(n)
                # the bytes after the vector up to the end of its last word
                ok = ok and body[size:] == (guard[size % 4:4] if size % 4 else b"")
                got = q8_from_bytes(body, 0, n)
                want = expected(case, a, b, w)
                for gv, wv in zip(got[0], want[0]):
                    # (a block with NaN or an infinity: anything)
                    if wv is not None:
                        ok = ok and ref.f32_bits(gv) == ref.f32_bits(wv)
                for gv, wv in zip(got[1], want[1]):
                    if wv is not None:
                        ok = ok and gv == wv
                ok = ok and len(want[1]) == nn
            else:
                words = struct.unpack_from(f"<{nn + 2 * GUARD}I", out, pos)
                pos += 4 * (nn + 2 * GUARD)
                got = words[GUARD:GUARD + nn]
                ok = all(g == GUARDWORD for g in words[:GUARD] + words[GUARD + nn:])
                if name == "bf2f":
                    # only bits move: these must match also for NaN
                    want = [(v & 0xFFFF) << 16 for v in w[off:off + nn]]
                    ok = ok and list(got) == want
                else:
                    want = expected(case, a, b, w)
                    for g, v in zip(got, want):
                        if v is None:
                            # a q8 block of NaN or an infinity
                            continue
                        if v != v:
                            ok = ok and is_nan_bits(g)
                        else:
                            ok = ok and g == ref.f32_bits(v)
                    ok = ok and len(want) == nn
            if not ok:
                failures += 1
                if failures <= 10:
                    print(f"FAIL: data {number}, {name}, first element {off}, {n} elements, "
                          f"float {s!r}, same {same}: got {got!r}, want {want!r}"[:400])
    print(f"{total - failures} of {total} results equal the reference")
    return 1 if failures else 0


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("run", "write", "compare"):
        print(__doc__)
        return 2
    mode, work = sys.argv[1], sys.argv[2]
    if mode in ("run", "write"):
        write_files(work)
    if mode == "run":
        if len(sys.argv) < 4:
            print(__doc__)
            return 2
        for number in range(SETS):
            out = os.path.join(work, f"out.{number}.bin")
            if os.path.exists(out):
                os.remove(out)
            done = subprocess.run(sys.argv[3:] + [os.path.join(work, f"data.{number}.bin"),
                                                  os.path.join(work, "cases.bin"), out],
                                  stdin=subprocess.DEVNULL)
            if done.returncode != 0:
                print(f"FAIL: the program ended with status {done.returncode} on data {number}")
                return 1
    if mode in ("run", "compare"):
        return compare(work)
    return 0


sys.exit(main())
