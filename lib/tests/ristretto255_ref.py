#!/usr/bin/env python3
"""ristretto255 (RFC 9496) in plain Python: a second implementation for
the tests of lib/ristretto255.al and lib/zkp.al.  Points are extended
coordinates (X, Y, Z, T) of edwards25519; the group operations follow
section 4 of the RFC.

    encode(P) -> 32 bytes, decode(b) -> P or None, eq(P, Q)
    derive(b64) -> P (the element derivation function, 4.3.4)
    add, neg, mul(k, P), BASE, ZERO, L

As a program it checks itself against the vectors of RFC 9496, appendix A
(ristretto255_vectors.json)."""
import json, os, sys

P = 2 ** 255 - 19
L = 2 ** 252 + 27742317777372353535851937790883648493
D = 37095705934669439343138083508754565189542113879843219016388785533085940283555
SQRT_M1 = 19681161376707505956807079304988542015446066515923890162744021073123829784752
SQRT_AD_MINUS_ONE = 25063068953384623474111414158702152701244531502492656460079210482610430750235
INVSQRT_A_MINUS_D = 54469307008909316920995813868745141605393597292927456921205312896311721017578
ONE_MINUS_D_SQ = 1159843021668779879193775521855586647937357759715417654439879720876111806838
D_MINUS_ONE_SQ = 40440834346308536858101042469323190826248399146238708352240133220865137265952
ZERO = (0, 1, 1, 0)


def is_neg(x): return (x % P) & 1


def ct_abs(x): return (-x) % P if is_neg(x) else x % P


def sqrt_ratio_m1(u, v):
    u, v = u % P, v % P
    r = (u * pow(v, 3, P)) * pow(u * pow(v, 7, P), (P - 5) // 8, P) % P
    check = v * r * r % P
    correct = check == u
    flipped = check == (-u) % P
    flipped_i = check == (-u * SQRT_M1) % P
    if flipped or flipped_i:
        r = r * SQRT_M1 % P
    return correct or flipped, ct_abs(r)


def add(p, q):
    a = (p[1] - p[0]) * (q[1] - q[0]) % P
    b = (p[1] + p[0]) * (q[1] + q[0]) % P
    c = 2 * p[3] * q[3] * D % P
    d = 2 * p[2] * q[2] % P
    e, f, g, h = b - a, d - c, d + c, b + a
    return (e * f % P, g * h % P, f * g % P, e * h % P)


def neg(p): return ((-p[0]) % P, p[1], p[2], (-p[3]) % P)


def mul(k, p):
    q = ZERO
    k %= L
    while k > 0:
        if k & 1: q = add(q, p)
        p = add(p, p)
        k >>= 1
    return q


def decode(b):
    if len(b) != 32: return None
    s = int.from_bytes(b, 'little')
    if s >= P or is_neg(s): return None
    ss = s * s % P
    u1, u2 = (1 - ss) % P, (1 + ss) % P
    u2_sqr = u2 * u2 % P
    v = (-(D * u1 * u1) - u2_sqr) % P
    was_square, invsqrt = sqrt_ratio_m1(1, v * u2_sqr)
    den_x = invsqrt * u2 % P
    den_y = invsqrt * den_x * v % P
    x = ct_abs(2 * s * den_x)
    y = u1 * den_y % P
    t = x * y % P
    if not was_square or is_neg(t) or y == 0: return None
    return (x, y, 1, t)


def encode(p):
    x0, y0, z0, t0 = p
    u1 = (z0 + y0) * (z0 - y0) % P
    u2 = x0 * y0 % P
    _, invsqrt = sqrt_ratio_m1(1, u1 * u2 * u2)
    den1, den2 = invsqrt * u1 % P, invsqrt * u2 % P
    z_inv = den1 * den2 * t0 % P
    ix0, iy0 = x0 * SQRT_M1 % P, y0 * SQRT_M1 % P
    ench = den1 * INVSQRT_A_MINUS_D % P
    rotate = is_neg(t0 * z_inv)
    x, y = (iy0, ix0) if rotate else (x0, y0)
    den_inv = ench if rotate else den2
    if is_neg(x * z_inv): y = (-y) % P
    s = ct_abs(den_inv * (z0 - y))
    return s.to_bytes(32, 'little')


def eq(p, q):
    return (p[0] * q[1] - p[1] * q[0]) % P == 0 or (p[1] * q[1] - p[0] * q[0]) % P == 0


def map32(b):
    t = (int.from_bytes(b, 'little') & ((1 << 255) - 1)) % P
    r = SQRT_M1 * t * t % P
    u = (r + 1) * ONE_MINUS_D_SQ % P
    v = (-1 - r * D) * (r + D) % P
    was_square, s = sqrt_ratio_m1(u, v)
    s_prime = (-ct_abs(s * t)) % P
    if not was_square: s = s_prime
    c = (P - 1) if was_square else r
    n = (c * (r - 1) * D_MINUS_ONE_SQ - v) % P
    w0 = 2 * s * v % P
    w1 = n * SQRT_AD_MINUS_ONE % P
    w2 = (1 - s * s) % P
    w3 = (1 + s * s) % P
    return (w0 * w3 % P, w2 * w1 % P, w1 * w3 % P, w0 * w2 % P)


def derive(b): return add(map32(b[:32]), map32(b[32:64]))


BASE = decode(bytes.fromhex('e2f2ae0a6abc4e71a884a961c500515f58e30b6aa582dd8db6a65945e08d2d76'))


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    v = json.load(open(os.path.join(here, 'ristretto255_vectors.json')))
    fails = 0
    acc = ZERO
    for i, m in enumerate(v['multiples']):
        if encode(acc).hex() != m: fails += 1; print('FAIL multiple', i)
        if i and decode(bytes.fromhex(m)) is None: fails += 1; print('FAIL decode multiple', i)
        acc = add(acc, BASE)
    for s in v['invalid']:
        if decode(bytes.fromhex(s)) is not None: fails += 1; print('FAIL accepted', s)
    for i, o in v['derive']:
        if encode(derive(bytes.fromhex(i))).hex() != o: fails += 1; print('FAIL derive', i[:16])
    for i in v['same_inputs']:
        if encode(derive(bytes.fromhex(i))).hex() != v['same_output']: fails += 1; print('FAIL derive same', i[:16])
    if encode(mul(L - 1, BASE)) != encode(neg(BASE)): fails += 1; print('FAIL order')
    if fails: sys.exit(1)
    print('ristretto255_ref: ok')


if __name__ == '__main__':
    main()
