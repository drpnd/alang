"""Reference for the vector kernels of alang (dfvm/ASSEMBLY.md, "Vector
kernels"): every kernel computed in plain Python, in f32, in the order of
summation that defines its result.

A sum over n elements keeps 32 partial sums.  Element i goes to partial
sum i mod 32, in rising order of i, for the first 32 * (n // 32)
elements.  The 32 sums are folded in halves: sum j gets sum j + 16 added,
then j + 8, j + 4, j + 2 and j + 1.  The elements that are left are added
to that result one by one.  Every product and every sum is rounded to f32
on its own (no fused multiply-add).  The maximum follows the same scheme
with "replace when greater" in place of the addition.

Values are Python floats that hold f32 values.  Python computes in
doubles; rounding the double result of one +, -, * or square root of f32
values to f32 gives the correctly rounded f32 result.

Needs nothing but the standard library.
"""
import math
import struct

INF = float("inf")


def f32(v):
    """v rounded to the nearest f32 (infinity when it is too large)."""
    try:
        return struct.unpack("<f", struct.pack("<f", v))[0]
    except OverflowError:
        return INF if v > 0 else -INF


def f32_bits(v):
    """The 32 bits of the f32 value v."""
    return struct.unpack("<I", struct.pack("<f", v))[0]


def bits_f32(bits):
    """The f32 value with these 32 bits."""
    return struct.unpack("<f", struct.pack("<I", bits))[0]


def bf16_to_f32(w):
    """A bf16 value (16 bits) is the upper half of an f32."""
    return bits_f32((w & 0xFFFF) << 16)


def _add(low, high):
    return f32(low + high)


def _greater(low, high):
    return high if high > low else low


def _fold(acc, op):
    width = 32
    while width > 1:
        half = width // 2
        acc = [op(acc[j], acc[j + half]) for j in range(half)]
        width = half
    return acc[0]


def _reduce(terms, start, op):
    blocks = len(terms) // 32
    acc = [start] * 32
    for i in range(blocks * 32):
        acc[i % 32] = op(acc[i % 32], terms[i])
    total = _fold(acc, op)
    for value in terms[blocks * 32:]:
        total = op(total, value)
    return total


def vec_dot_f32(a, b):
    return _reduce([f32(x * y) for x, y in zip(a, b)], 0.0, _add)


def vec_dot_bf16_f32(w, x):
    return vec_dot_f32([bf16_to_f32(v) for v in w], x)


def vec_sum_f32(a):
    return _reduce(list(a), 0.0, _add)


def vec_sumsq_f32(a):
    return vec_dot_f32(a, a)


def vec_max_f32(a):
    """Negative infinity for no elements or when every element is NaN."""
    return _reduce(list(a), -INF, _greater)


def vec_argmax_f32(a):
    """The lowest index of the maximum; -1 for no elements or NaN only."""
    best = vec_max_f32(a)
    for i, value in enumerate(a):
        if value == best:
            return i
    return -1


def vec_add_f32(a, b):
    return [f32(x + y) for x, y in zip(a, b)]


def vec_sub_f32(a, b):
    return [f32(x - y) for x, y in zip(a, b)]


def vec_mul_f32(a, b):
    return [f32(x * y) for x, y in zip(a, b)]


def vec_scale_f32(a, s):
    s = f32(s)
    return [f32(x * s) for x in a]


def vec_axpy_f32(y, s, x):
    s = f32(s)
    return [f32(yv + f32(s * xv)) for yv, xv in zip(y, x)]


def _sqrt(v):
    if v != v or v < 0.0:
        return float("nan")
    return f32(math.sqrt(v))


def vec_sqrt_f32(a):
    return [_sqrt(x) for x in a]


def vec_fill_f32(n, s):
    return [f32(s)] * max(n, 0)


def vec_matvec_bf16_f32(w, x, rows, cols):
    """Row r of w (cols bf16 values, the rows one after another) times x."""
    return [vec_dot_bf16_f32(w[r * cols:(r + 1) * cols], x[:cols])
            for r in range(max(rows, 0))]


# exp, tanh and GELU: the steps of dfvm_vk_x64.s ("exp, tanh and GELU"),
# each one an f32 operation.  The constants are those of the Cephes
# library (expf, tanhf).
_LO = -87.0
_HI = 88.0
_LOG2E = bits_f32(0x3FB8AA3B)
_C1 = 0.693359375
_C2 = f32(-2.12194440e-4)
_P = [f32(v) for v in (1.9875691500e-4, 1.3981999507e-3, 8.3334519073e-3,
                       4.1665795894e-2, 1.6666665459e-1, 5.0000001201e-1)]
_Q = [f32(v) for v in (-5.70498872745e-3, 2.06390887954e-2, -5.37397155531e-2,
                       1.33314422036e-1, -3.33332819422e-1)]
_G1 = f32(0.044715)
_S2PI = bits_f32(0x3F4C422A)


def _max_nan(a, b):
    """The larger of a and b; NaN when either is NaN."""
    if a != a or b != b:
        return float("nan")
    return a if a > b else b


def _min_nan(a, b):
    if a != a or b != b:
        return float("nan")
    return a if a < b else b


def _exp(x):
    x = _min_nan(_max_nan(x, _LO), _HI)
    if x != x:
        return x
    t = f32(x * _LOG2E)
    k = round(t)  # to the nearest whole number, ties to even
    r = f32(x - f32(k * _C1))
    r = f32(r - f32(k * _C2))
    z = f32(r * r)
    p = _P[0]
    for c in _P[1:]:
        p = f32(f32(p * r) + c)
    p = f32(p * z)
    p = f32(p + r)
    p = f32(p + 1.0)
    return f32(p * 2.0 ** k)


def _tanh(x):
    ax = abs(x)
    if ax < 0.625:
        z = f32(x * x)
        s = _Q[0]
        for c in _Q[1:]:
            s = f32(f32(s * z) + c)
        s = f32(s * z)
        s = f32(s * x)
        return f32(s + x)
    c = _min_nan(ax, 10.0)
    e = _exp(f32(c + c))
    q = f32(2.0 / f32(e + 1.0))
    big = f32(1.0 - q)
    if x != x:
        return big
    return math.copysign(big, x)


def _gelu_tanh(x):
    u = f32(x * x)
    u = f32(u * x)
    u = f32(u * _G1)
    u = f32(x + u)
    u = f32(u * _S2PI)
    t = _tanh(u)
    w = f32(t + 1.0)
    h = f32(x * 0.5)
    return f32(h * w)


def vec_exp_f32(a):
    return [_exp(x) for x in a]


def vec_tanh_f32(a):
    return [_tanh(x) for x in a]


def vec_gelu_tanh_f32(a):
    return [_gelu_tanh(x) for x in a]


# 8-bit vectors (q8): nb = (n + 31) // 32 scales (f32), then n signed
# bytes; value i is byte i times the scale of block i // 32.  A block that
# holds a NaN or an infinity has no defined scale and bytes (they depend
# on the processor): there the functions give None.

def _finite(v):
    return v == v and v not in (INF, -INF)


def to_q8(values):
    """The q8 vector of the f32 values: (scales, bytes), with None for the
    scale and the bytes of a block that is not defined."""
    scales, data = [], []
    for start in range(0, len(values), 32):
        block = values[start:start + 32]
        if not all(_finite(v) for v in block):
            scales.append(None)
            data.extend([None] * len(block))
            continue
        a = max(abs(v) for v in block)
        d = f32(a / 127.0)
        scales.append(d)
        if d == 0.0:
            data.extend([0] * len(block))
            continue
        for v in block:
            q = round(f32(v / d))   # ties to even
            data.append(max(-127, min(127, q)))
    return scales, data


def vec_f32_to_q8(a):
    return to_q8(a)


def vec_bf16_to_q8(w):
    return to_q8([bf16_to_f32(v) for v in w])


def q8_dot(wq, xq, cols):
    """The dot product of two q8 vectors of cols values (dfvm_vk_x64.s,
    vec_matvec_q8), or None when a block of either is not defined."""
    if cols <= 0:
        return 0.0
    ws, wb = wq
    xs, xb = xq
    nb = (cols + 31) // 32
    terms = []
    for j in range(nb):
        lo, hi = 32 * j, min(32 * j + 32, cols)
        if ws[j] is None or xs[j] is None or None in wb[lo:hi] or None in xb[lo:hi]:
            return None
        s = sum(wb[i] * xb[i] for i in range(lo, hi))
        c = f32(ws[j] * xs[j])
        terms.append(f32(float(s) * c))
    groups = cols // 256
    acc = [0.0] * 8
    for j in range(8 * groups):
        acc[j % 8] = f32(acc[j % 8] + terms[j])
    width = 8
    while width > 1:
        half = width // 2
        acc = [f32(acc[k] + acc[k + half]) for k in range(half)]
        width = half
    total = acc[0]
    for t in terms[8 * groups:]:
        total = f32(total + t)
    return total


def vec_matvec_q8(rows_q8, xq, cols):
    """dst[r] for the q8 rows (a list of (scales, bytes)) and x."""
    return [q8_dot(wq, xq, cols) for wq in rows_q8]
