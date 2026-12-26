#!/usr/bin/env python3
"""lib/mlx.al against NumPy.

    mlx_check.py MLX_TEST

runs MLX_TEST (lib/tests/mlx_test.al, built by tools/mlx/build.sh) with a
folder, where it writes its inputs and every result as files of NumPy,
and computes each result again with NumPy (float64, then compared with
the tolerance of float32 on the GPU).  The exit status is the number of
failures.
"""

import math
import os
import subprocess
import sys
import tempfile

import numpy as np

FAILS = 0
CHECKS = 0


def fail(what):
    global FAILS
    FAILS += 1
    print("FAIL " + what)


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    with tempfile.TemporaryDirectory() as d:
        run = subprocess.run([sys.argv[1], d], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        out = run.stdout.decode(errors="replace")
        sys.stdout.write(out)
        if run.returncode != 0:
            fail("mlx_test ended with status %d" % run.returncode)
        check_all(d)
    print("mlx_check: %d checks, %d failed" % (CHECKS, FAILS))
    sys.exit(min(FAILS, 100))


def check_all(d):
    def load(name):
        return np.load(os.path.join(d, name + ".npy"))

    def same(name, want, rtol=2e-5, atol=2e-6, exact=False):
        global CHECKS
        CHECKS += 1
        try:
            got = load(name)
        except Exception as e:
            fail("%s: %s" % (name, e))
            return
        want = np.asarray(want)
        if got.shape != want.shape:
            fail("%s: the shape %s, NumPy's %s" % (name, got.shape, want.shape))
            return
        if exact:
            ok = np.array_equal(got, want)
        else:
            ok = np.allclose(got.astype(np.float64), want.astype(np.float64), rtol=rtol, atol=atol, equal_nan=True)
        if not ok:
            diff = np.max(np.abs(got.astype(np.float64) - want.astype(np.float64)))
            fail("%s: differs by up to %g\n  got  %s\n  want %s" % (name, diff, got.ravel()[:6], want.ravel()[:6]))

    x = load("x").astype(np.float64)
    y = load("y").astype(np.float64)
    m1 = load("m1").astype(np.float64)
    m2 = load("m2").astype(np.float64)
    b1 = load("b1").astype(np.float64)
    row = load("row").astype(np.float64)
    global CHECKS
    CHECKS += 1
    if not (x.shape == (3, 5) and y.min() >= 0.5 and y.max() < 2.0 and b1.shape == (2, 4, 6)):
        fail("the inputs: %s %s %s" % (x.shape, y.min(), y.max()))

    same("add", x + y)
    same("sub", x - y)
    same("mul", x * y)
    same("div", x / y)
    same("maximum", np.maximum(x, y))
    same("minimum", np.minimum(x, y))
    same("pow", y ** x, rtol=5e-5)
    same("rem", np.mod(x, y), atol=1e-5)
    same("eq", np.ones_like(x, dtype=bool), exact=True)
    same("lt", x < y, exact=True)
    same("gt", x > y, exact=True)
    same("le", x <= y, exact=True)
    same("ge", x >= y, exact=True)
    same("ne", x != y, exact=True)
    same("add_s", x + 2.5)
    same("sub_s", x - 2.5)
    same("mul_s", x * -3.0)
    same("div_s", x / 4.0)
    same("add_row", x + row)

    erf = np.vectorize(math.erf)
    same("neg", -x)
    same("exp", np.exp(x))
    same("log", np.log(y))
    same("sqrt", np.sqrt(y))
    same("rsqrt", 1 / np.sqrt(y))
    same("tanh", np.tanh(x))
    same("sigmoid", 1 / (1 + np.exp(-x)))
    same("abs", np.abs(x))
    same("sin", np.sin(x))
    same("cos", np.cos(x))
    same("square", x * x)
    same("floor", np.floor(load("x").astype(np.float32) * np.float32(3)))
    same("round", np.round(load("x").astype(np.float32) * np.float32(3)))
    same("erf", erf(x))
    same("relu", np.maximum(x, 0))
    same("silu", x / (1 + np.exp(-x)))
    same("gelu", 0.5 * x * (1 + erf(x / math.sqrt(2))), rtol=5e-5)
    same("recip", 1 / y)
    same("not", ~(x < y), exact=True)

    same("sum", x.sum(), rtol=1e-5)
    same("mean", x.mean(), rtol=1e-5)
    same("max", x.max())
    same("min", x.min())
    same("sum0", x.sum(0))
    same("sum1", x.sum(1))
    same("sum1k", x.sum(1, keepdims=True))
    same("mean0", x.mean(0))
    same("max1", x.max(1))
    same("min0", x.min(0))
    same("argmax1", x.argmax(1), exact=True)
    same("argmin0", x.argmin(0), exact=True)
    same("prod1", y.prod(1))
    same("logsumexp1", np.log(np.exp(x).sum(1)))

    def softmax(a, axis):
        e = np.exp(a - a.max(axis, keepdims=True))
        return e / e.sum(axis, keepdims=True)

    same("softmax0", softmax(x, 0))
    same("softmax1", softmax(x, 1))
    same("softmax_last", softmax(x, -1))

    same("matmul", m1 @ m2, rtol=1e-4, atol=1e-5)
    same("bmatmul", b1 @ m2, rtol=1e-4, atol=1e-5)
    same("t", x.T, exact=True)
    same("transpose", load("b1").transpose(2, 0, 1), exact=True)
    same("reshape", load("x").reshape(5, 3), exact=True)
    same("reshape_any", load("x").reshape(-1), exact=True)
    same("expand", load("x")[:, None, :], exact=True)
    same("slice", load("x")[1:3, 1:4], exact=True)
    idx = load("idx")
    same("take0", load("x")[idx], exact=True)
    same("take1", load("x")[:, idx], exact=True)
    same("concat0", np.concatenate([load("x"), load("y")], 0), exact=True)
    same("concat1", np.concatenate([load("x"), load("y"), load("x")], 1), exact=True)
    same("where", np.where(x > y, x, y))

    x32 = load("x").astype(np.float32) * np.float32(1000)
    same("f16", x32.astype(np.float16).astype(np.float32), exact=True)
    # bfloat16: the upper 16 bits of the f32, rounded to the nearest even
    bits = x32.view(np.uint32).astype(np.uint64)
    bits = ((bits + 0x7FFF + ((bits >> 16) & 1)) >> 16) << 16
    same("bf16", bits.astype(np.uint32).view(np.float32), exact=True)
    same("i32", (load("x").astype(np.float32) * np.float32(10)).astype(np.int32), exact=True)

    w = load("w").astype(np.float64)
    bias = load("bias").astype(np.float64)
    eps = 1e-5
    rms = x / np.sqrt((x * x).mean(-1, keepdims=True) + eps)
    same("rms_norm", rms * w, rtol=1e-4)
    same("rms_norm_plain", rms, rtol=1e-4)
    mu = x.mean(-1, keepdims=True)
    var = ((x - mu) ** 2).mean(-1, keepdims=True)
    same("layer_norm", (x - mu) / np.sqrt(var + eps) * w + bias, rtol=1e-4, atol=1e-5)

    same("arange", np.arange(1.0, 4.0, 0.5))
    same("eye", np.eye(4), exact=True)
    same("full", np.full((2, 3), 7.25), exact=True)
    same("zeros", np.zeros((3, 2)), exact=True)
    same("ones", np.ones((2, 2)), exact=True)

    CHECKS += 2
    normal = load("normal").astype(np.float64)
    if not (abs(normal.mean()) < 0.05 and abs(normal.std() - 1) < 0.05):
        fail("normal: mean %g, deviation %g" % (normal.mean(), normal.std()))
    uniform = load("uniform").astype(np.float64)
    if not (uniform.min() >= -2 and uniform.max() < 3 and abs(uniform.mean() - 0.5) < 0.05):
        fail("uniform: %g .. %g, mean %g" % (uniform.min(), uniform.max(), uniform.mean()))

    k = np.arange(64.0)
    same("kernel", k * k + 0.5, exact=True)
    same("cpu", load("gpu"), rtol=1e-5, atol=1e-6)
    t = np.tanh(m1 @ m2)
    same("gpu", softmax(t, 1), rtol=1e-4, atol=1e-6)


main()
