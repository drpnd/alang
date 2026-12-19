"""P-256 and ECDSA with SHA-256 (FIPS 186-5, RFC 6979) in plain Python,
for p256_check.py: a second implementation that shares no code with
lib/p256.al."""
import hashlib, hmac

p = 2**256 - 2**224 + 2**192 + 2**96 - 1
n = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
b = 0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b
G = (0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296,
     0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5)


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
    return b'\x04' + x.to_bytes(32, 'big') + y.to_bytes(32, 'big')


def nonce(d, h):
    x = d
    hn = (int.from_bytes(h, 'big') % n).to_bytes(32, 'big')
    V, K = b'\x01' * 32, b'\x00' * 32
    for c in (b'\x00', b'\x01'):
        K = hmac.new(K, V + c + x + hn, hashlib.sha256).digest()
        V = hmac.new(K, V, hashlib.sha256).digest()
    while True:
        V = hmac.new(K, V, hashlib.sha256).digest()
        k = int.from_bytes(V, 'big')
        if 1 <= k < n:
            return k
        K = hmac.new(K, V + b'\x00', hashlib.sha256).digest()
        V = hmac.new(K, V, hashlib.sha256).digest()


def sign(d, h):
    k = nonce(d, h)
    r = mul(k, G)[0] % n
    s = (int.from_bytes(h, 'big') + r * int.from_bytes(d, 'big')) * pow(k, -1, n) % n
    return r.to_bytes(32, 'big') + s.to_bytes(32, 'big')


def verify(pk, h, sig):
    if len(pk) != 65 or pk[0] != 4 or len(sig) != 64:
        return False
    x, y = int.from_bytes(pk[1:33], 'big'), int.from_bytes(pk[33:], 'big')
    if x >= p or y >= p or (y * y - x ** 3 + 3 * x - b) % p:
        return False
    r, s = int.from_bytes(sig[:32], 'big'), int.from_bytes(sig[32:], 'big')
    if not (0 < r < n and 0 < s < n):
        return False
    si = pow(s, -1, n)
    R = add(mul(int.from_bytes(h, 'big') * si % n, G), mul(r * si % n, (x, y)))
    return R is not None and R[0] % n == r
