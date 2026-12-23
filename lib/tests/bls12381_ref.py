#!/usr/bin/env python3
"""The curve BLS12-381 in plain Python on whole numbers: a second
implementation for the tests of lib/bls12381.al (and of lib/bbs.al).
It follows the texts (the parameters of the curve, RFC 9380 for hashing
to G1, the serialization of ZCash that the BBS draft uses) step by step
and is slow: a pairing takes about a second.

    p, r, X              the field, the order of the groups, the seed x
    G1, G2               the generators (affine: (x, y), None the point
                         at infinity; on G2 x and y are pairs (c0, c1))
    g1_add, g1_mul, g2_add, g2_mul, g1_neg, g2_neg
    g1_compress(P) -> 48 bytes, g1_decompress(b) -> P or raises
    g2_compress(Q) -> 96 bytes, g2_decompress(b) -> Q or raises
    expand_message_xmd(msg, dst, n), hash_to_field(msg, dst, count)
    hash_to_g1(msg, dst)          BLS12381G1_XMD:SHA-256_SSWU_RO_
    pairing(P, Q)                 the optimal ate pairing, in Fp12 as 12
                                  numbers of the tower (gt_tower)
    pairing_product([(P, Q), ...])

As a program it checks itself: the generators lie on their curves and
have order r, the vectors of RFC 9380 (J.9.1 and K.1), and that the
pairing is bilinear and not 1."""
import hashlib, sys

p = 0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab
r = 0x73eda753299d7d483339d80809a1d80553bda402fffe5bfeffffffff00000001
X = -0xd201000000010000

# --- Fp2 = Fp[u] / (u^2 + 1): pairs (c0, c1) -------------------------------

def f2(a, b=0):
    return (a % p, b % p)

def f2add(a, b): return ((a[0] + b[0]) % p, (a[1] + b[1]) % p)
def f2sub(a, b): return ((a[0] - b[0]) % p, (a[1] - b[1]) % p)
def f2neg(a): return ((-a[0]) % p, (-a[1]) % p)
def f2mul(a, b): return ((a[0] * b[0] - a[1] * b[1]) % p, (a[0] * b[1] + a[1] * b[0]) % p)
def f2muls(a, k): return (a[0] * k % p, a[1] * k % p)
def f2sqr(a): return f2mul(a, a)
def f2inv(a):
    n = pow(a[0] * a[0] + a[1] * a[1], p - 2, p)
    return (a[0] * n % p, (-a[1]) * n % p)
def f2pow(a, e):
    out = (1, 0)
    while e:
        if e & 1: out = f2mul(out, a)
        a = f2mul(a, a)
        e >>= 1
    return out

def fsqrt(a):
    """A square root in Fp (p = 3 mod 4), or None."""
    s = pow(a, (p + 1) // 4, p)
    return s if s * s % p == a % p else None

def f2sqrt(a):
    """A square root in Fp2 (algorithm 9 of Adj and Rodriguez-Henriquez),
    or None."""
    if a == (0, 0): return (0, 0)
    a1 = f2pow(a, (p - 3) // 4)
    alpha = f2mul(f2sqr(a1), a)
    x0 = f2mul(a1, a)
    if alpha == (p - 1, 0):
        x = f2mul((0, 1), x0)
    else:
        b = f2pow(f2add((1, 0), alpha), (p - 1) // 2)
        x = f2mul(b, x0)
    return x if f2sqr(x) == a else None

# --- the curves: E: y^2 = x^3 + 4 over Fp, E': y^2 = x^3 + 4 (1 + u) -------

B1 = 4
B2 = (4, 4)
G1 = (0x17f1d3a73197d7942695638c4fa9ac0fc3688c4f9774b905a14e3a3f171bac586c55e83ff97a1aeffb3af00adb22c6bb,
      0x08b3f481e3aaa0f1a09e30ed741d8ae4fcf5e095d5d00af600db18cb2c04b3edd03cc744a2888ae40caa232946c5e7e1)
G2 = ((0x024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8,
       0x13e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e),
      (0x0ce5d527727d6e118cc9cdc6da2e351aadfd9baa8cbdd3a76d429a695160d12c923ac9cc3baca289e193548608b82801,
       0x0606c4a02ea734cc32acd2b02bc28b99cb3e287e85a763af267492ab572e99ab3f370d275cec1da1aaa9075ff05f79be))

def g1_on(P):
    return P is None or (P[1] * P[1] - P[0] ** 3 - B1) % p == 0

def g2_on(Q):
    return Q is None or f2sub(f2sqr(Q[1]), f2add(f2mul(f2sqr(Q[0]), Q[0]), B2)) == (0, 0)

def g1_neg(P): return None if P is None else (P[0], (-P[1]) % p)
def g2_neg(Q): return None if Q is None else (Q[0], f2neg(Q[1]))

def g1_add(P, Q):
    if P is None: return Q
    if Q is None: return P
    if P[0] == Q[0]:
        if (P[1] + Q[1]) % p == 0: return None
        l = 3 * P[0] * P[0] * pow(2 * P[1], p - 2, p) % p
    else:
        l = (Q[1] - P[1]) * pow(Q[0] - P[0], p - 2, p) % p
    x = (l * l - P[0] - Q[0]) % p
    return (x, (l * (P[0] - x) - P[1]) % p)

def g2_add(P, Q):
    if P is None: return Q
    if Q is None: return P
    if P[0] == Q[0]:
        if f2add(P[1], Q[1]) == (0, 0): return None
        l = f2mul(f2muls(f2sqr(P[0]), 3), f2inv(f2muls(P[1], 2)))
    else:
        l = f2mul(f2sub(Q[1], P[1]), f2inv(f2sub(Q[0], P[0])))
    x = f2sub(f2sub(f2sqr(l), P[0]), Q[0])
    return (x, f2sub(f2mul(l, f2sub(P[0], x)), P[1]))

def mul(add, neg, k, P):
    if k < 0: return mul(add, neg, -k, neg(P))
    out = None
    while k:
        if k & 1: out = add(out, P)
        P = add(P, P)
        k >>= 1
    return out

def g1_mul(k, P): return mul(g1_add, g1_neg, k, P)
def g2_mul(k, Q): return mul(g2_add, g2_neg, k, Q)

# --- serialization (ZCash, the BBS draft): x big-endian; the top bits of
# the first byte: 0x80 compressed, 0x40 the point at infinity, 0x20 y is
# the larger of y and -y ------------------------------------------------

def be(n, k): return n.to_bytes(k, 'big')

def g1_compress(P):
    if P is None: return bytes([0xc0]) + bytes(47)
    b = bytearray(be(P[0], 48))
    b[0] |= 0x80 | (0x20 if P[1] > (p - 1) // 2 else 0)
    return bytes(b)

def g1_decompress(b):
    if len(b) != 48 or not b[0] & 0x80: raise ValueError('not a compressed point')
    if b[0] & 0x40:
        if b[0] != 0xc0 or any(b[1:]): raise ValueError('a bad point at infinity')
        return None
    x = int.from_bytes(bytes([b[0] & 0x1f]) + b[1:], 'big')
    if x >= p: raise ValueError('x is not below p')
    y = fsqrt((x ** 3 + B1) % p)
    if y is None: raise ValueError('not on the curve')
    if (y > (p - 1) // 2) != bool(b[0] & 0x20): y = p - y
    P = (x, y)
    if g1_mul(r, P) is not None: raise ValueError('not in G1')
    return P

def f2_larger(y):
    """1 when y is the larger of y and -y: by c1, or by c0 when c1 is 0."""
    return y[1] > (p - 1) // 2 if y[1] != 0 else y[0] > (p - 1) // 2

def g2_compress(Q):
    if Q is None: return bytes([0xc0]) + bytes(95)
    b = bytearray(be(Q[0][1], 48) + be(Q[0][0], 48))
    b[0] |= 0x80 | (0x20 if f2_larger(Q[1]) else 0)
    return bytes(b)

def g2_decompress(b):
    if len(b) != 96 or not b[0] & 0x80: raise ValueError('not a compressed point')
    if b[0] & 0x40:
        if b[0] != 0xc0 or any(b[1:]): raise ValueError('a bad point at infinity')
        return None
    x1 = int.from_bytes(bytes([b[0] & 0x1f]) + b[1:48], 'big')
    x0 = int.from_bytes(b[48:], 'big')
    if x0 >= p or x1 >= p: raise ValueError('x is not below p')
    x = (x0, x1)
    y = f2sqrt(f2add(f2mul(f2sqr(x), x), B2))
    if y is None: raise ValueError('not on the curve')
    if f2_larger(y) != bool(b[0] & 0x20): y = f2neg(y)
    Q = (x, y)
    if g2_mul(r, Q) is not None: raise ValueError('not in G2')
    return Q

# --- hashing to G1 (RFC 9380) ------------------------------------------------

def expand_message_xmd(msg, dst, n):
    """expand_message_xmd with SHA-256 (RFC 9380, 5.3.1)."""
    if len(dst) > 255:
        dst = hashlib.sha256(b'H2C-OVERSIZE-DST-' + dst).digest()
    ell = (n + 31) // 32
    assert ell <= 255 and n <= 65535
    dst_prime = dst + bytes([len(dst)])
    b0 = hashlib.sha256(bytes(64) + msg + n.to_bytes(2, 'big') + b'\x00' + dst_prime).digest()
    b = [hashlib.sha256(b0 + b'\x01' + dst_prime).digest()]
    for i in range(2, ell + 1):
        b.append(hashlib.sha256(bytes(x ^ y for x, y in zip(b0, b[-1])) + bytes([i]) + dst_prime).digest())
    return b''.join(b)[:n]

def hash_to_field(msg, dst, count):
    u = expand_message_xmd(msg, dst, count * 64)
    return [int.from_bytes(u[64 * i:64 * i + 64], 'big') % p for i in range(count)]

ISO_A = 0x144698a3b8e9433d693a02c96d4982b0ea985383ee66a8d8e8981aefd881ac98936f8da0e0f97f5cf428082d584c1d
ISO_B = 0x12e2908d11688030018b12e8753eee3b2016c1f0f24f4070a0b9c14fcef35ef55a23215a316ceaa5d1cc48e98e172be0
SSWU_Z = 11
ISO_XNUM = [
    0x11a05f2b1e833340b809101dd99815856b303e88a2d7005ff2627b56cdb4e2c85610c2d5f2e62d6eaeac1662734649b7,
    0x17294ed3e943ab2f0588bab22147a81c7c17e75b2f6a8417f565e33c70d1e86b4838f2a6f318c356e834eef1b3cb83bb,
    0x0d54005db97678ec1d1048c5d10a9a1bce032473295983e56878e501ec68e25c958c3e3d2a09729fe0179f9dac9edcb0,
    0x1778e7166fcc6db74e0609d307e55412d7f5e4656a8dbf25f1b33289f1b330835336e25ce3107193c5b388641d9b6861,
    0x0e99726a3199f4436642b4b3e4118e5499db995a1257fb3f086eeb65982fac18985a286f301e77c451154ce9ac8895d9,
    0x1630c3250d7313ff01d1201bf7a74ab5db3cb17dd952799b9ed3ab9097e68f90a0870d2dcae73d19cd13c1c66f652983,
    0x0d6ed6553fe44d296a3726c38ae652bfb11586264f0f8ce19008e218f9c86b2a8da25128c1052ecaddd7f225a139ed84,
    0x17b81e7701abdbe2e8743884d1117e53356de5ab275b4db1a682c62ef0f2753339b7c8f8c8f475af9ccb5618e3f0c88e,
    0x080d3cf1f9a78fc47b90b33563be990dc43b756ce79f5574a2c596c928c5d1de4fa295f296b74e956d71986a8497e317,
    0x169b1f8e1bcfa7c42e0c37515d138f22dd2ecb803a0c5c99676314baf4bb1b7fa3190b2edc0327797f241067be390c9e,
    0x10321da079ce07e272d8ec09d2565b0dfa7dccdde6787f96d50af36003b14866f69b771f8c285decca67df3f1605fb7b,
    0x06e08c248e260e70bd1e962381edee3d31d79d7e22c837bc23c0bf1bc24c6b68c24b1b80b64d391fa9c8ba2e8ba2d229,
]
ISO_XDEN = [
    0x08ca8d548cff19ae18b2e62f4bd3fa6f01d5ef4ba35b48ba9c9588617fc8ac62b558d681be343df8993cf9fa40d21b1c,
    0x12561a5deb559c4348b4711298e536367041e8ca0cf0800c0126c2588c48bf5713daa8846cb026e9e5c8276ec82b3bff,
    0x0b2962fe57a3225e8137e629bff2991f6f89416f5a718cd1fca64e00b11aceacd6a3d0967c94fedcfcc239ba5cb83e19,
    0x03425581a58ae2fec83aafef7c40eb545b08243f16b1655154cca8abc28d6fd04976d5243eecf5c4130de8938dc62cd8,
    0x13a8e162022914a80a6f1d5f43e7a07dffdfc759a12062bb8d6b44e833b306da9bd29ba81f35781d539d395b3532a21e,
    0x0e7355f8e4e667b955390f7f0506c6e9395735e9ce9cad4d0a43bcef24b8982f7400d24bc4228f11c02df9a29f6304a5,
    0x0772caacf16936190f3e0c63e0596721570f5799af53a1894e2e073062aede9cea73b3538f0de06cec2574496ee84a3a,
    0x14a7ac2a9d64a8b230b3f5b074cf01996e7f63c21bca68a81996e1cdf9822c580fa5b9489d11e2d311f7d99bbdcc5a5e,
    0x0a10ecf6ada54f825e920b3dafc7a3cce07f8d1d7161366b74100da67f39883503826692abba43704776ec3a79a1d641,
    0x095fc13ab9e92ad4476d6e3eb3a56680f682b4ee96f7d03776df533978f31c1593174e4b4b7865002d6384d168ecdd0a,
]
ISO_YNUM = [
    0x090d97c81ba24ee0259d1f094980dcfa11ad138e48a869522b52af6c956543d3cd0c7aee9b3ba3c2be9845719707bb33,
    0x134996a104ee5811d51036d776fb46831223e96c254f383d0f906343eb67ad34d6c56711962fa8bfe097e75a2e41c696,
    0x00cc786baa966e66f4a384c86a3b49942552e2d658a31ce2c344be4b91400da7d26d521628b00523b8dfe240c72de1f6,
    0x01f86376e8981c217898751ad8746757d42aa7b90eeb791c09e4a3ec03251cf9de405aba9ec61deca6355c77b0e5f4cb,
    0x08cc03fdefe0ff135caf4fe2a21529c4195536fbe3ce50b879833fd221351adc2ee7f8dc099040a841b6daecf2e8fedb,
    0x16603fca40634b6a2211e11db8f0a6a074a7d0d4afadb7bd76505c3d3ad5544e203f6326c95a807299b23ab13633a5f0,
    0x04ab0b9bcfac1bbcb2c977d027796b3ce75bb8ca2be184cb5231413c4d634f3747a87ac2460f415ec961f8855fe9d6f2,
    0x0987c8d5333ab86fde9926bd2ca6c674170a05bfe3bdd81ffd038da6c26c842642f64550fedfe935a15e4ca31870fb29,
    0x09fc4018bd96684be88c9e221e4da1bb8f3abd16679dc26c1e8b6e6a1f20cabe69d65201c78607a360370e577bdba587,
    0x0e1bba7a1186bdb5223abde7ada14a23c42a0ca7915af6fe06985e7ed1e4d43b9b3f7055dd4eba6f2bafaaebca731c30,
    0x19713e47937cd1be0dfd0b8f1d43fb93cd2fcbcb6caf493fd1183e416389e61031bf3a5cce3fbafce813711ad011c132,
    0x18b46a908f36f6deb918c143fed2edcc523559b8aaf0c2462e6bfe7f911f643249d9cdf41b44d606ce07c8a4d0074d8e,
    0x0b182cac101b9399d155096004f53f447aa7b12a3426b08ec02710e807b4633f06c851c1919211f20d4c04f00b971ef8,
    0x0245a394ad1eca9b72fc00ae7be315dc757b3b080d4c158013e6632d3c40659cc6cf90ad1c232a6442d9d3f5db980133,
    0x05c129645e44cf1102a159f748c4a3fc5e673d81d7e86568d9ab0f5d396a7ce46ba1049b6579afb7866b1e715475224b,
    0x15e6be4e990f03ce4ea50b3b42df2eb5cb181d8f84965a3957add4fa95af01b2b665027efec01c7704b456be69c8b604,
]
ISO_YDEN = [
    0x16112c4c3a9c98b252181140fad0eae9601a6de578980be6eec3232b5be72e7a07f3688ef60c206d01479253b03663c1,
    0x1962d75c2381201e1a0cbd6c43c348b885c84ff731c4d59ca4a10356f453e01f78a4260763529e3532f6102c2e49a03d,
    0x058df3306640da276faaae7d6e8eb15778c4855551ae7f310c35a5dd279cd2eca6757cd636f96f891e2538b53dbf67f2,
    0x16b7d288798e5395f20d23bf89edb4d1d115c5dbddbcd30e123da489e726af41727364f2c28297ada8d26d98445f5416,
    0x0be0e079545f43e4b00cc912f8228ddcc6d19c9f0f69bbb0542eda0fc9dec916a20b15dc0fd2ededda39142311a5001d,
    0x08d9e5297186db2d9fb266eaac783182b70152c65550d881c5ecd87b6f0f5a6449f38db9dfa9cce202c6477faaf9b7ac,
    0x166007c08a99db2fc3ba8734ace9824b5eecfdfa8d0cf8ef5dd365bc400a0051d5fa9c01a58b1fb93d1a1399126a775c,
    0x16a3ef08be3ea7ea03bcddfabba6ff6ee5a4375efa1f4fd7feb34fd206357132b920f5b00801dee460ee415a15812ed9,
    0x1866c8ed336c61231a1be54fd1d74cc4f9fb0ce4c6af5920abc5750c4bf39b4852cfe2f7bb9248836b233d9d55535d4a,
    0x167a55cda70a6e1cea820597d94a84903216f763e13d87bb5308592e7ea7d4fbc7385ea3d529b35e346ef48bb8913f55,
    0x04d2f259eea405bd48f010a01ad2911d9c6dd039bb61a6290e591b36e636a5c871a5c29f4f83060400f8b49cba8f6aa8,
    0x0accbb67481d033ff5852c1e48c50c477f94ff8aefce42d28c0f9a88cea7913516f968986f7ebbea9684b529e2561092,
    0x0ad6b9514c767fe3c3613144b45f1496543346d98adf02267d5ceef9a00d9b8693000763e3b90ac11e99b138573345cc,
    0x02660400eb2e4f3b628bdd0d53cd76f2bf565b94e72927c1cb748df27942480e420517bd8714cc80d1fadc1326ed06f7,
    0x0e0fa1d816ddc03e6b24255e0d7819c171c40f65e273b853324efcd6356caa205ca2f570f13497804415473a1d634b8f,
]

def sgn0(x): return x % 2

def map_to_curve_sswu(u):
    """The simplified SWU map to E' (RFC 9380, 6.6.2)."""
    A, B, Z = ISO_A, ISO_B, SSWU_Z
    tv1 = pow((Z * Z * u ** 4 + Z * u * u) % p, p - 2, p)
    x1 = (-B * pow(A, p - 2, p)) * (1 + tv1) % p
    if tv1 == 0:
        x1 = B * pow(Z * A, p - 2, p) % p
    gx1 = (x1 ** 3 + A * x1 + B) % p
    x2 = Z * u * u * x1 % p
    gx2 = (x2 ** 3 + A * x2 + B) % p
    y = fsqrt(gx1)
    if y is not None:
        x = x1
    else:
        x, y = x2, fsqrt(gx2)
    if sgn0(u) != sgn0(y): y = p - y
    return (x, y)

def iso_map(P):
    x, y = P
    def ev(cs): return sum(c * pow(x, i, p) for i, c in enumerate(cs)) % p
    xn, xd = ev(ISO_XNUM), (ev(ISO_XDEN) + pow(x, 10, p)) % p
    yn, yd = ev(ISO_YNUM), (ev(ISO_YDEN) + pow(x, 15, p)) % p
    if xd == 0 or yd == 0: return None
    return (xn * pow(xd, p - 2, p) % p, y * yn * pow(yd, p - 2, p) % p)

H_EFF = 0xd201000000010001

def hash_to_g1(msg, dst, out=None):
    u = hash_to_field(msg, dst, 2)
    q0 = iso_map(map_to_curve_sswu(u[0]))
    q1 = iso_map(map_to_curve_sswu(u[1]))
    if out is not None: out.extend([u, q0, q1])
    return g1_mul(H_EFF, g1_add(q0, q1))

# --- the pairing -------------------------------------------------------------
# Fp12 as polynomials in w modulo w^12 - 2 w^6 + 2: w^6 = 1 + u, so an
# element a + b u of Fp2 is (a - b) + b w^6.  The tower of lib/bls12381.al
# is Fp6 = Fp2[v] / (v^3 - (1 + u)), Fp12 = Fp6[w] / (w^2 - v): v = w^2.

def p12mul(a, b):
    c = [0] * 23
    for i, x in enumerate(a):
        if x:
            for j, y in enumerate(b):
                c[i + j] += x * y
    for k in range(22, 11, -1):      # w^12 = 2 w^6 - 2
        if c[k]:
            c[k - 6] += 2 * c[k]
            c[k - 12] -= 2 * c[k]
    return [x % p for x in c[:12]]

def p12pow(a, e):
    out = [1] + [0] * 11
    while e:
        if e & 1: out = p12mul(out, a)
        a = p12mul(a, a)
        e >>= 1
    return out

def p12_of_f2(a, k=0):
    """The element a of Fp2 times w^k."""
    c = [0] * 12
    c[k] = (a[0] - a[1]) % p
    c[k + 6] = a[1] % p
    return c

def p12add(a, b): return [(x + y) % p for x, y in zip(a, b)]

def line(R, l, P):
    """w^3 times the line through R of slope l of the twist, at P of G1:
    y_P w^3 - y_R - l (x_P w^2 - x_R)."""
    xr, yr = R
    t = [0] * 12
    t[3] = P[1] % p
    t = p12add(t, p12_of_f2(f2neg(yr)))
    t = p12add(t, p12_of_f2(f2mul(l, xr)))
    t = p12add(t, p12_of_f2(f2muls(f2neg(l), P[0]), 2))
    return t

def miller(P, Q):
    """f_{|x|, Q}(P), the lines on the twist in affine coordinates."""
    f = [1] + [0] * 11
    R = Q
    n = -X
    for i in range(n.bit_length() - 2, -1, -1):
        l = f2mul(f2muls(f2sqr(R[0]), 3), f2inv(f2muls(R[1], 2)))
        f = p12mul(p12mul(f, f), line(R, l, P))
        R = g2_add(R, R)
        if (n >> i) & 1:
            l = f2mul(f2sub(Q[1], R[1]), f2inv(f2sub(Q[0], R[0])))
            f = p12mul(f, line(R, l, P))
            R = g2_add(R, Q)
    return f

FINAL = (p ** 12 - 1) // r

def pairing_product(pairs):
    """The product of the pairings e(P, Q): f_{x, Q}(P) to the power
    (p^12 - 1) / r, with x negative (so the inverse of the value for |x|),
    in the tower (gt_tower)."""
    f = [1] + [0] * 11
    for P, Q in pairs:
        if P is not None and Q is not None:
            f = p12mul(f, miller(P, Q))
    e = p12pow(f, FINAL)
    return gt_tower(p12pow(e, r - 1))

def pairing(P, Q): return pairing_product([(P, Q)])

def gt_tower(c):
    """An element of Fp12 in polynomial form as the 12 numbers of the tower:
    for each of w^0 and w^1 the three of Fp6 (v^0, v^1, v^2), for each its
    c0 and c1."""
    # c = sum over j, k of (x + y (w^6 - 1)) w^(2k + j): solve for x, y
    out = [0] * 12
    for j in range(2):
        for k in range(3):
            e = 2 * k + j
            y = c[e + 6]
            x = (c[e] + y) % p
            out[(j * 3 + k) * 2] = x
            out[(j * 3 + k) * 2 + 1] = y
    return out

GT_ONE = [1] + [0] * 11

def main():
    fails = 0
    def check(name, ok):
        nonlocal fails
        if not ok:
            fails += 1
            print('FAIL bls12381_ref:', name)
    check('G1 on the curve, of order r', g1_on(G1) and g1_mul(r, G1) is None)
    check('G2 on the curve, of order r', g2_on(G2) and g2_mul(r, G2) is None)
    check('G1 compressed', g1_compress(G1).hex() == '97f1d3a73197d7942695638c4fa9ac0fc3688c4f9774b905a14e3a3f171bac586c55e83ff97a1aeffb3af00adb22c6bb')
    check('G2 compressed', g2_compress(G2).hex() == '93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8')
    check('G1 decompressed', g1_decompress(g1_compress(G1)) == G1 and g1_decompress(g1_compress(g1_neg(G1))) == g1_neg(G1))
    check('G2 decompressed', g2_decompress(g2_compress(G2)) == G2 and g2_decompress(g2_compress(g2_neg(G2))) == g2_neg(G2))
    # RFC 9380, K.1 and J.9.1
    dst = b'QUUX-V01-CS02-with-expander-SHA256-128'
    check('expand_message_xmd, empty, 0x20', expand_message_xmd(b'', dst, 32).hex() == '68a985b87eb6b46952128911f2a4412bbc302a9d759667f87f7a21d803f07235')
    check('expand_message_xmd, abc, 0x20', expand_message_xmd(b'abc', dst, 32).hex() == 'd8ccab23b5985ccea865c6c97b6e5b8350e794e603b4b97902f53a8a0d605615')
    dst = b'QUUX-V01-CS02-with-BLS12381G1_XMD:SHA-256_SSWU_RO_'
    want = {b'': (0x052926add2207b76ca4fa57a8734416c8dc95e24501772c814278700eed6d1e4e8cf62d9c09db0fac349612b759e79a1,
                  0x08ba738453bfed09cb546dbb0783dbb3a5f1f566ed67bb6be0e8c67e2e81a4cc68ee29813bb7994998f3eae0c9c6a265),
            b'abc': (0x03567bc5ef9c690c2ab2ecdf6a96ef1c139cc0b2f284dca0a9a7943388a49a3aee664ba5379a7655d3c68900be2f6903,
                     0x0b9c15f3fe6e5cf4211f346271d7b01c8f3b28be689c8429c85b67af215533311f0b8dfaaa154fa6b88176c229f2885d)}
    for m, P in want.items():
        check('hash_to_g1 ' + repr(m), hash_to_g1(m, dst) == P)
    # the pairing
    e = pairing(G1, G2)
    check('e(G1, G2) is not 1, its order is r', e != GT_ONE)
    a, b = 0x1234567890abcdef1357, 0xfedcba987654321
    check('e(aP, bQ) = e(abP, Q)', pairing(g1_mul(a, G1), g2_mul(b, G2)) == pairing(g1_mul(a * b, G1), G2))
    check('e(P, Q) e(-P, Q) = 1', pairing_product([(G1, G2), (g1_neg(G1), G2)]) == GT_ONE)
    if fails:
        sys.exit(1)
    print('bls12381_ref: ok')

if __name__ == '__main__':
    main()
