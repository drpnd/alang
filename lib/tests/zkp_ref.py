#!/usr/bin/env python3
"""The proofs of lib/zkp.al in plain Python, over ristretto255
(ristretto255_ref.py) and G1 of BLS12-381 (bls12381_ref.py): the
transcript, Pedersen commitments, proofs of linear relations and the
range proofs of Bulletproofs, step by step as the library has them, for
lib/tests/zkp_check.py.  Carried over from examples/zkp/tests/zkp_ref.py
(the group of Ed25519 there) to the two groups and the library's
transcript.

    G = group('ristretto255') or group('bls12381_g1')
    t = Transcript(label)
    commit(G, v, r) -> bytes
    lin_prove(G, t, bases, ys, xs, rand), lin_verify(G, t, proof, bases, ys)
    range_prove(G, t, V, v, gamma, n, rand), range_verify(G, t, proof, V, n)"""
import hashlib, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ristretto255_ref as RR
import bls12381_ref as BR

DST = b'ALANG-ZKP-V01-CS01-with-BLS12381G1_XMD:SHA-256_SSWU_RO_'


class group:
    def __init__(self, name):
        self.name = name
        if name == 'ristretto255':
            self.order, self.es = RR.L, 32
            self.base, self.zero = RR.BASE, RR.ZERO
        else:
            self.order, self.es = BR.r, 48
            self.base, self.zero = BR.G1, None
        self.H = self.hash_name(b'zkp/pedersen/H')
        self.U = self.hash_name(b'zkp/bulletproofs/U')
        self.gens = []

    def add(self, p, q): return RR.add(p, q) if self.name == 'ristretto255' else BR.g1_add(p, q)
    def mul(self, k, p): return RR.mul(k % self.order, p) if self.name == 'ristretto255' else BR.g1_mul(k % self.order, p)
    def neg(self, p): return RR.neg(p) if self.name == 'ristretto255' else BR.g1_neg(p)
    def eq(self, p, q): return RR.eq(p, q) if self.name == 'ristretto255' else p == q

    def encode(self, p): return RR.encode(p) if self.name == 'ristretto255' else BR.g1_compress(p)

    def decode(self, b):
        if self.name == 'ristretto255':
            return RR.decode(b)
        try:
            return BR.g1_decompress(b)
        except ValueError:
            return 'bad'

    def bad(self, p): return p is None if self.name == 'ristretto255' else p == 'bad'

    def msm(self, pts, ks):
        acc = self.zero
        for p, k in zip(pts, ks):
            acc = self.add(acc, self.mul(k, p))
        return acc

    def hash(self, msg):
        if self.name == 'ristretto255':
            return RR.derive(hashlib.sha512(b'zkp/ristretto255' + msg).digest())
        return BR.hash_to_g1(msg, DST)

    def hash_name(self, s, i=None):
        return self.hash(s + (i.to_bytes(8, 'big') if i is not None else b''))

    def generators(self, n):
        while len(self.gens) < n:
            i = len(self.gens)
            self.gens.append((self.hash_name(b'zkp/bulletproofs/G', i), self.hash_name(b'zkp/bulletproofs/H', i)))
        return self.gens[:n]

    def uniform(self, b):
        return int.from_bytes(b, 'little' if self.name == 'ristretto255' else 'big') % self.order

    def sbytes(self, k):
        return (k % self.order).to_bytes(32, 'little' if self.name == 'ristretto255' else 'big')

    def sread(self, b):
        k = int.from_bytes(b, 'little' if self.name == 'ristretto255' else 'big')
        return k if k < self.order else None


class Transcript:
    def __init__(self, label):
        self.h = hashlib.sha512()
        self.absorb(b'zkp/v1', label)

    def absorb(self, s, data):
        self.h.update(bytes([len(s)]) + s + len(data).to_bytes(8, 'big') + data)

    def challenge(self, G, s):
        st = self.h.copy()
        st.update(bytes([len(s)]) + s + (0).to_bytes(8, 'big'))
        d = st.digest()
        self.absorb(b'challenge', d)
        return G.uniform(d)


def randoms(G, rand, n):
    return [G.uniform(rand[64 * i:64 * i + 64]) for i in range(n)]


def commit(G, v, r):
    return G.encode(G.add(G.mul(v, G.base), G.mul(r, G.H)))


def lin_points(G, bases, ys, m, n):
    es = G.es
    pts = []
    for k in range(m * n):
        b = bases[k * es:(k + 1) * es]
        pts.append(G.zero if not any(b) else G.decode(b))
    yp = [G.decode(ys[j * es:(j + 1) * es]) for j in range(m)]
    return pts, yp


def lin_prove(G, t, bases, ys, xs, m, n, rand):
    pts, _ = lin_points(G, bases, ys, m, n)
    ks = randoms(G, rand, n)
    ts = b''.join(G.encode(G.msm(pts[j * n:(j + 1) * n], ks)) for j in range(m))
    t.absorb(b'lin/bases', bases); t.absorb(b'lin/ys', ys); t.absorb(b'lin/ts', ts)
    c = t.challenge(G, b'lin/c')
    return G.sbytes(c) + b''.join(G.sbytes(k + c * x) for k, x in zip(ks, xs))


def lin_verify(G, t, proof, bases, ys, m, n):
    pts, yp = lin_points(G, bases, ys, m, n)
    if any(G.bad(p) for p in pts + yp) or len(proof) != 32 * (n + 1): return False
    c = G.sread(proof[:32])
    ss = [G.sread(proof[32 * (i + 1):32 * (i + 2)]) for i in range(n)]
    if c is None or None in ss: return False
    ts = b''.join(G.encode(G.add(G.msm(pts[j * n:(j + 1) * n], ss), G.mul(-c, yp[j]))) for j in range(m))
    t.absorb(b'lin/bases', bases); t.absorb(b'lin/ys', ys); t.absorb(b'lin/ts', ts)
    return t.challenge(G, b'lin/c') == c


def range_prove(G, t, V, v, gamma, n, rand):
    q = G.order
    gens = G.generators(n)
    Gs, Hs = [g for g, _ in gens], [h for _, h in gens]
    rs = randoms(G, rand, 4 + 2 * n)
    alpha, rho, tau1, tau2 = rs[:4]
    sL, sR = rs[4:4 + n], rs[4 + n:]
    aL = [(v >> i) & 1 for i in range(n)]
    aR = [(a - 1) % q for a in aL]
    A = G.msm(Gs + Hs + [G.H], aL + aR + [alpha])
    S = G.msm(Gs + Hs + [G.H], sL + sR + [rho])
    proof = G.encode(A) + G.encode(S)
    t.absorb(b'range/V', V); t.absorb(b'range/n', n.to_bytes(8, 'big'))
    t.absorb(b'range/A', G.encode(A)); t.absorb(b'range/S', G.encode(S))
    y = t.challenge(G, b'range/y'); z = t.challenge(G, b'range/z')
    yn = [pow(y, i, q) for i in range(n)]
    l0 = [(a - z) % q for a in aL]
    r0 = [(yn[i] * (aR[i] + z) + z * z * (1 << i)) % q for i in range(n)]
    r1 = [(yn[i] * sR[i]) % q for i in range(n)]
    t1 = (sum(a * b for a, b in zip(l0, r1)) + sum(a * b for a, b in zip(sL, r0))) % q
    t2 = sum(a * b for a, b in zip(sL, r1)) % q
    T1 = G.msm([G.base, G.H], [t1, tau1]); T2 = G.msm([G.base, G.H], [t2, tau2])
    proof += G.encode(T1) + G.encode(T2)
    t.absorb(b'range/T1', G.encode(T1)); t.absorb(b'range/T2', G.encode(T2))
    x = t.challenge(G, b'range/x')
    l = [(a + s * x) % q for a, s in zip(l0, sL)]
    r = [(a + s * x) % q for a, s in zip(r0, r1)]
    taux = (tau2 * x * x + tau1 * x + z * z * gamma) % q
    mu = (alpha + rho * x) % q
    that = sum(a * b for a, b in zip(l, r)) % q
    sc = G.sbytes(taux) + G.sbytes(mu) + G.sbytes(that)
    proof += sc
    t.absorb(b'range/scalars', sc)
    w = t.challenge(G, b'range/w')
    Q = G.mul(w, G.U)
    yinv = pow(y, q - 2, q)
    gv = list(Gs)
    hv = [G.mul(pow(yinv, i, q), Hs[i]) for i in range(n)]
    a, b = l, r
    m = n
    while m > 1:
        m //= 2
        cL = sum(a[i] * b[m + i] for i in range(m)) % q
        cR = sum(a[m + i] * b[i] for i in range(m)) % q
        L = G.msm(gv[m:] + hv[:m] + [Q], a[:m] + b[m:] + [cL])
        Rr = G.msm(gv[:m] + hv[m:] + [Q], a[m:] + b[:m] + [cR])
        proof += G.encode(L) + G.encode(Rr)
        t.absorb(b'range/L', G.encode(L)); t.absorb(b'range/R', G.encode(Rr))
        u = t.challenge(G, b'range/u'); ui = pow(u, q - 2, q)
        a = [(a[i] * u + a[m + i] * ui) % q for i in range(m)]
        b = [(b[i] * ui + b[m + i] * u) % q for i in range(m)]
        gv = [G.add(G.mul(ui, gv[i]), G.mul(u, gv[m + i])) for i in range(m)]
        hv = [G.add(G.mul(u, hv[i]), G.mul(ui, hv[m + i])) for i in range(m)]
    return proof + G.sbytes(a[0]) + G.sbytes(b[0])


def range_verify(G, t, proof, V, n):
    q, es = G.order, G.es
    k = n.bit_length() - 1
    if len(proof) != (4 + 2 * k) * es + 5 * 32: return False
    Vp = G.decode(V)
    pts = [G.decode(proof[i * es:(i + 1) * es]) for i in range(4)]
    at = 4 * es
    pos = at + 96
    LR = [G.decode(proof[pos + j * es:pos + (j + 1) * es]) for j in range(2 * k)]
    if any(G.bad(p) for p in [Vp] + pts + LR): return False
    taux, mu, that = (G.sread(proof[at + 32 * i:at + 32 * i + 32]) for i in range(3))
    fa, fb = G.sread(proof[pos + 2 * k * es:pos + 2 * k * es + 32]), G.sread(proof[pos + 2 * k * es + 32:])
    if None in (taux, mu, that, fa, fb): return False
    A, S, T1, T2 = pts
    t.absorb(b'range/V', V); t.absorb(b'range/n', n.to_bytes(8, 'big'))
    t.absorb(b'range/A', proof[:es]); t.absorb(b'range/S', proof[es:2 * es])
    y = t.challenge(G, b'range/y'); z = t.challenge(G, b'range/z')
    t.absorb(b'range/T1', proof[2 * es:3 * es]); t.absorb(b'range/T2', proof[3 * es:4 * es])
    x = t.challenge(G, b'range/x')
    t.absorb(b'range/scalars', proof[at:at + 96])
    w = t.challenge(G, b'range/w')
    us = []
    for j in range(k):
        t.absorb(b'range/L', proof[pos + 2 * j * es:pos + (2 * j + 1) * es])
        t.absorb(b'range/R', proof[pos + (2 * j + 1) * es:pos + (2 * j + 2) * es])
        us.append(t.challenge(G, b'range/u'))
    delta = ((z - z * z) * sum(pow(y, i, q) for i in range(n)) - z ** 3 * sum(1 << i for i in range(n))) % q
    one = G.msm([G.base, G.H, Vp, T1, T2], [that - delta, taux, -z * z, -x, -x * x])
    if not G.eq(one, G.zero) if G.name == 'ristretto255' else one is not None: return False
    gens = G.generators(n)
    yinv = pow(y, q - 2, q)
    ptsb = [A, S, G.H, G.U]
    ks = [1, x, -mu, w * (that - fa * fb)]
    for j in range(k):
        ptsb += [LR[2 * j], LR[2 * j + 1]]
        ks += [us[j] * us[j], pow(us[j], 2 * (q - 2), q)]
    for i in range(n):
        s = 1
        for j in range(k):
            s = s * (us[j] if (i >> (k - 1 - j)) & 1 else pow(us[j], q - 2, q)) % q
        ptsb += [gens[i][0], gens[i][1]]
        ks += [-z - fa * s, z + (z * z * (1 << i) - fb * pow(s, q - 2, q)) * pow(yinv, i, q)]
    two = G.msm(ptsb, ks)
    return G.eq(two, G.zero) if G.name == 'ristretto255' else two is None
