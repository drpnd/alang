"""A second implementation of what examples/zkp computes, in Python, for
zkp_check.py: the group of Ed25519 (after the code in RFC 8032), the
challenges of the Fiat-Shamir transform, and the three proofs.  It shares
no code with the alang programs; it follows the same descriptions."""

import hashlib

P = 2**255 - 19
L = 2**252 + 27742317777372353535851937790883648493
D = -121665 * pow(121666, P - 2, P) % P
SQRTM1 = pow(2, (P - 1) // 4, P)

# A point is (X, Y, Z, T) with x = X/Z, y = Y/Z, x y = T/Z.
ZERO = (0, 1, 1, 0)


def add(p, q):
    a = (p[1] - p[0]) * (q[1] - q[0]) % P
    b = (p[1] + p[0]) * (q[1] + q[0]) % P
    c = 2 * p[3] * q[3] * D % P
    d = 2 * p[2] * q[2] % P
    e, f, g, h = b - a, d - c, d + c, b + a
    return (e * f % P, g * h % P, f * g % P, e * h % P)


def neg(p):
    return (-p[0] % P, p[1], p[2], -p[3] % P)


def mul(k, p):
    q = ZERO
    while k > 0:
        if k & 1:
            q = add(q, p)
        p = add(p, p)
        k >>= 1
    return q


def eq(p, q):
    return (p[0] * q[2] - q[0] * p[2]) % P == 0 and (p[1] * q[2] - q[1] * p[2]) % P == 0


def encode(p):
    zi = pow(p[2], P - 2, P)
    x, y = p[0] * zi % P, p[1] * zi % P
    return (y | ((x & 1) << 255)).to_bytes(32, 'little')


def decode_curve(s):
    """The point of the curve with the bytes s, or None."""
    if len(s) != 32:
        return None
    v = int.from_bytes(s, 'little')
    sign, y = v >> 255, v & ((1 << 255) - 1)
    if y >= P:
        return None
    x2 = (y * y - 1) * pow(D * y * y + 1, P - 2, P) % P
    if x2 == 0:
        if sign:
            return None
        return (0, y, 1, 0)
    x = pow(x2, (P + 3) // 8, P)
    if (x * x - x2) % P != 0:
        x = x * SQRTM1 % P
    if (x * x - x2) % P != 0:
        return None
    if (x & 1) != sign:
        x = P - x
    return (x, y, 1, x * y % P)


def decode(s):
    """The element of the group with the bytes s, or None."""
    p = decode_curve(s)
    if p is None or not eq(mul(L, p), ZERO):
        return None
    return p


B = decode_curve(bytes.fromhex('58' + '66' * 31))


def from_label(label):
    k = 0
    while True:
        y = bytearray(hashlib.sha256(label + bytes([k])).digest())
        y[31] &= 127
        p = decode_curve(bytes(y))
        if p is not None:
            p = mul(8, p)
            if not eq(p, ZERO):
                return p
        k += 1


H = from_label(b'alang zkp examples: the generator H')


def challenge(t):
    """The scalar of the transcript t (bytes)."""
    w = hashlib.sha256(b'\0' + t).digest() + hashlib.sha256(b'\1' + t).digest()
    return int.from_bytes(w, 'little') % L


def scalar(s):
    """The scalar of 32 bytes, or None when they are l or more."""
    v = int.from_bytes(s, 'little')
    return v if len(s) == 32 and v < L else None


def sbytes(v):
    return (v % L).to_bytes(32, 'little')


# --- Schnorr (examples/zkp/schnorr.al) ---

def schnorr_transcript(pub, r, msg):
    return b'alang zkp: schnorr\0' + pub + r + msg


def schnorr_prove(x, msg, k):
    pub = encode(mul(x, B))
    r = encode(mul(k, B))
    c = challenge(schnorr_transcript(pub, r, msg))
    return pub, r + sbytes(k + c * x)


def schnorr_verify(pub, proof, msg):
    if len(pub) != 32 or len(proof) != 64:
        return False
    x, r, s = decode(pub), decode(proof[:32]), scalar(proof[32:])
    if x is None or r is None or s is None:
        return False
    c = challenge(schnorr_transcript(pub, proof[:32], msg))
    return eq(mul(s, B), add(r, mul(c, x)))


# --- The range proof (examples/zkp/range_proof.al) ---

def range_verify(bits, com, proof):
    if not 1 <= bits <= 64 or len(com) != 32 or len(proof) != 192 * bits:
        return False
    c = decode(com)
    if c is None:
        return False
    t = b'alang zkp: range\0' + bits.to_bytes(8, 'little') + com
    parts = []
    total = ZERO
    for i in range(bits):
        q = proof[192 * i:192 * (i + 1)]
        ci, r0, r1 = decode(q[0:32]), decode(q[32:64]), decode(q[64:96])
        c0, s0, s1 = scalar(q[96:128]), scalar(q[128:160]), scalar(q[160:192])
        if None in (ci, r0, r1, c0, s0, s1):
            return False
        parts.append((ci, r0, r1, c0, s0, s1))
        total = add(total, mul(1 << i, ci))
        t += q[0:96]
    if not eq(total, c):
        return False
    ch = challenge(t)
    for ci, r0, r1, c0, s0, s1 in parts:
        c1 = (ch - c0) % L
        if not eq(mul(s0, H), add(r0, mul(c0, ci))):
            return False
        if not eq(mul(s1, H), add(r1, mul(c1, add(ci, neg(B))))):
            return False
    return True


# --- 3-coloring (examples/zkp/three_coloring.al) ---

def color_commit(nonce, color):
    return hashlib.sha256(nonce + bytes([color])).digest()


def edge_of(e, j, edges):
    """The edge that the challenge e picks for round j."""
    h = hashlib.sha256(e + j.to_bytes(8, 'little')).digest()
    return int.from_bytes(h[:7], 'little') % len(edges)


def coloring_verify(n, edges, rounds, proof):
    size = rounds * (32 * n + 66)
    if len(proof) != size or not edges:
        return False
    t = b'alang zkp: 3-coloring\0' + n.to_bytes(8, 'little') + len(edges).to_bytes(8, 'little')
    for u, v in edges:
        t += u.to_bytes(8, 'little') + v.to_bytes(8, 'little')
    t += rounds.to_bytes(8, 'little')
    step = 32 * n + 66
    for j in range(rounds):
        t += proof[j * step:j * step + 32 * n]
    e = hashlib.sha256(t).digest()
    for j in range(rounds):
        q = proof[j * step:(j + 1) * step]
        u, v = edges[edge_of(e, j, edges)]
        o = q[32 * n:]
        nu, cu, nv, cv = o[0:32], o[32], o[33:65], o[65]
        if cu > 2 or cv > 2 or cu == cv:
            return False
        if color_commit(nu, cu) != q[32 * u:32 * u + 32]:
            return False
        if color_commit(nv, cv) != q[32 * v:32 * v + 32]:
            return False
    return True
