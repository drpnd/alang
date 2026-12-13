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
