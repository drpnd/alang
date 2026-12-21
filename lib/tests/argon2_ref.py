#!/usr/bin/env python3
"""Argon2id (RFC 9106, version 0x13) in plain Python on hashlib.blake2b:
a second implementation for the tests of lib/argon2.al.  It follows the
text of the RFC step by step and is slow (about a millisecond for each
block of 1 KiB), so it is for small memories.

    argon2_ref.argon2id(password, salt, secret, ad, m, t, p, taglen)

As a program it checks itself against the vector of RFC 9106, section
5.3."""
import hashlib, struct

M64 = (1 << 64) - 1
M32 = (1 << 32) - 1


def le32(n):
    return struct.pack('<I', n)


def hprime(n, data):
    """The hash H' of variable length (RFC 9106, 3.3)."""
    if n <= 64:
        return hashlib.blake2b(le32(n) + data, digest_size=n).digest()
    r = (n + 31) // 32 - 2
    v = hashlib.blake2b(le32(n) + data, digest_size=64).digest()
    out = v[:32]
    for _ in range(2, r + 1):
        v = hashlib.blake2b(v, digest_size=64).digest()
        out += v[:32]
    return out + hashlib.blake2b(v, digest_size=n - 32 * r).digest()


def rotr(x, n):
    return ((x >> n) | (x << (64 - n))) & M64


def gb(v, a, b, c, d):
    """The quarter round GB of the permutation P (3.6), with the
    multiplications of BlaMka."""
    v[a] = (v[a] + v[b] + 2 * (v[a] & M32) * (v[b] & M32)) & M64
    v[d] = rotr(v[d] ^ v[a], 32)
    v[c] = (v[c] + v[d] + 2 * (v[c] & M32) * (v[d] & M32)) & M64
    v[b] = rotr(v[b] ^ v[c], 24)
    v[a] = (v[a] + v[b] + 2 * (v[a] & M32) * (v[b] & M32)) & M64
    v[d] = rotr(v[d] ^ v[a], 16)
    v[c] = (v[c] + v[d] + 2 * (v[c] & M32) * (v[d] & M32)) & M64
    v[b] = rotr(v[b] ^ v[c], 63)


def perm(v, idx):
    """P on the 16 words of v at the places idx."""
    for a, b, c, d in ((0, 4, 8, 12), (1, 5, 9, 13), (2, 6, 10, 14), (3, 7, 11, 15),
                       (0, 5, 10, 15), (1, 6, 11, 12), (2, 7, 8, 13), (3, 4, 9, 14)):
        gb(v, idx[a], idx[b], idx[c], idx[d])


def compress(x, y):
    """G(X, Y) (3.5): blocks of 128 words."""
    r = [a ^ b for a, b in zip(x, y)]
    z = list(r)
    for i in range(8):
        perm(z, [16 * i + j for j in range(16)])
    for i in range(8):
        perm(z, [2 * i + 16 * (j // 2) + (j % 2) for j in range(16)])
    return [a ^ b for a, b in zip(z, r)]


def argon2id(password, salt, secret, ad, m, t, p, taglen):
    y = 2       # Argon2id
    h0 = hashlib.blake2b(
        le32(p) + le32(taglen) + le32(m) + le32(t) + le32(0x13) + le32(y)
        + le32(len(password)) + password + le32(len(salt)) + salt
        + le32(len(secret)) + secret + le32(len(ad)) + ad, digest_size=64).digest()
    mm = 4 * p * (m // (4 * p))     # m': blocks
    q = mm // p                     # columns of a lane
    seg = q // 4                    # columns of a segment
    words = lambda b: list(struct.unpack('<128Q', b))
    B = [[None] * q for _ in range(p)]
    for i in range(p):
        B[i][0] = words(hprime(1024, h0 + le32(0) + le32(i)))
        B[i][1] = words(hprime(1024, h0 + le32(1) + le32(i)))
    zero = [0] * 128
    for r in range(t):
        for s in range(4):
            for l in range(p):
                independent = r == 0 and s < 2
                counter = 0
                addr = None
                start = 2 if (r == 0 and s == 0) else 0
                for k in range(start, seg):
                    j = s * seg + k
                    prev = B[l][(j - 1) % q]
                    if independent:
                        if addr is None or k % 128 == 0:
                            counter += 1
                            z = [r, l, s, mm, t, y, counter] + [0] * 121
                            addr = compress(zero, compress(zero, z))
                        j1, j2 = addr[k % 128] & M32, addr[k % 128] >> 32
                    else:
                        j1, j2 = prev[0] & M32, prev[0] >> 32
                    # the lane and the block to refer to (3.4.2)
                    rl = l if (r == 0 and s == 0) else j2 % p
                    if r == 0:
                        if s == 0 or rl == l:
                            area = j - 1
                        else:
                            area = s * seg - (1 if k == 0 else 0)
                    else:
                        if rl == l:
                            area = q - seg + k - 1
                        else:
                            area = q - seg - (1 if k == 0 else 0)
                    x = (j1 * j1) >> 32
                    rel = area - 1 - ((area * x) >> 32)
                    first = 0 if (r == 0 or s == 3) else (s + 1) * seg
                    ref = B[rl][(first + rel) % q]
                    new = compress(prev, ref)
                    if r > 0:
                        new = [a ^ b for a, b in zip(new, B[l][j])]
                    B[l][j] = new
    c = B[0][q - 1]
    for i in range(1, p):
        c = [a ^ b for a, b in zip(c, B[i][q - 1])]
    return hprime(taglen, struct.pack('<128Q', *c))


if __name__ == '__main__':
    tag = argon2id(bytes([1]) * 32, bytes([2]) * 16, bytes([3]) * 8, bytes([4]) * 12, 32, 3, 4, 32)
    want = '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659'
    print('RFC 9106, section 5.3:', 'ok' if tag.hex() == want else 'WRONG ' + tag.hex())
    raise SystemExit(0 if tag.hex() == want else 1)
