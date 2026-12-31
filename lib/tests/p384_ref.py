"""P-384 and ECDSA with SHA-384 (FIPS 186-5, RFC 6979) in plain Python,
for p384_check.py: a second implementation that shares no code with
lib/p384.al."""
import hashlib, hmac

p = 2**384 - 2**128 - 2**96 + 2**32 - 1
n = 0xffffffffffffffffffffffffffffffffffffffffffffffffc7634d81f4372ddf581a0db248b0a77aecec196accc52973
b = 0xb3312fa7e23ee7e4988e056be3f82d19181d9c6efe8141120314088f5013875ac656398d8a2ed19d2a85c8edd3ec2aef
G = (0xaa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7,
     0x3617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f)


def add(P, Q):
    if P is None:
        return Q
    if Q is None:
        return P
    if P[0] == Q[0] and (P[1] + Q[1]) % p == 0:
        return None
    if P == Q:
        lam = (3 * P[0] * P[0] - 3) * pow(2 * P[1], -1, p) % p
    else:
        lam = (Q[1] - P[1]) * pow(Q[0] - P[0], -1, p) % p
    x = (lam * lam - P[0] - Q[0]) % p
    return (x, (lam * (P[0] - x) - P[1]) % p)


def mul(k, P):
    R = None
    while k:
        if k & 1:
            R = add(R, P)
        P = add(P, P)
        k >>= 1
    return R


def public(d):
    x, y = mul(int.from_bytes(d, 'big'), G)
    return b'\x04' + x.to_bytes(48, 'big') + y.to_bytes(48, 'big')


def nonce(d, h):
    hn = (int.from_bytes(h, 'big') % n).to_bytes(48, 'big')
    V, K = b'\x01' * 48, b'\x00' * 48
    for c in (b'\x00', b'\x01'):
        K = hmac.new(K, V + c + d + hn, hashlib.sha384).digest()
        V = hmac.new(K, V, hashlib.sha384).digest()
    while True:
        V = hmac.new(K, V, hashlib.sha384).digest()
        k = int.from_bytes(V, 'big')
        if 1 <= k < n:
            return k
        K = hmac.new(K, V + b'\x00', hashlib.sha384).digest()
        V = hmac.new(K, V, hashlib.sha384).digest()


def sign(d, h):
    k = nonce(d, h)
    r = mul(k, G)[0] % n
    s = (int.from_bytes(h, 'big') + r * int.from_bytes(d, 'big')) * pow(k, -1, n) % n
    return r.to_bytes(48, 'big') + s.to_bytes(48, 'big')


def verify(pk, h, sig):
    if len(pk) != 97 or pk[0] != 4 or len(sig) != 96:
        return False
    x, y = int.from_bytes(pk[1:49], 'big'), int.from_bytes(pk[49:], 'big')
    if x >= p or y >= p or (y * y - x ** 3 + 3 * x - b) % p:
        return False
    r, s = int.from_bytes(sig[:48], 'big'), int.from_bytes(sig[48:], 'big')
    if not (0 < r < n and 0 < s < n):
        return False
    si = pow(s, -1, n)
    R = add(mul(int.from_bytes(h, 'big') * si % n, G), mul(r * si % n, (x, y)))
    return R is not None and R[0] % n == r
