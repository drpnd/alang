#!/usr/bin/env python3
"""Check lib/bls12381.al against a second implementation in Python
(bls12381_ref.py) and the vectors of RFC 9380: products of scalars and
points of G1 and G2, sums, sums of products, compressed points that are
read back and those that must be refused (not on the curve, not in the
group, x not below p, bad flags), hashing to G1 and expand_message_xmd,
the pairing and products of pairings, and scalars modulo r.

    bls12381_check.py PROGRAM [ARGUMENTS OF A RUNNER...]

BLS_TIMES=1 also prints the times of the operations."""
import os, random, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bls12381_ref as R

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL bls12381: {name} {more}')


def run(lines, timeout=1200):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=timeout)
    if p.returncode != 0:
        print(p.stderr[-2000:])
    return p.stdout.split('\n')[:-1]


rnd = random.Random(381)
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))
asks, want, names = [], [], []


def ask(line, w, name):
    asks.append(line)
    want.append(w)
    names.append(name)


# products with the generators: scalars of 32, 48 and 64 bytes, 0, 1, r - 1, r
for n in (32, 32, 48, 64, 1):
    k = rb(n)
    ask(f'g1mul {h(k)}', R.g1_compress(R.g1_mul(int.from_bytes(k, 'big') % R.r, R.G1)).hex(), f'g1mul of {n} bytes')
for k in (0, 1, 2, R.r - 1, R.r, R.r + 5):
    kb = k.to_bytes(32, 'big')
    ask(f'g1mul {h(kb)}', R.g1_compress(R.g1_mul(k % R.r, R.G1)).hex(), f'g1mul {k:#x}'[:40])
for k in (1, R.r - 1, int.from_bytes(rb(32), 'big')):
    ask(f'g2mul {h(k.to_bytes(32, "big"))}', R.g2_compress(R.g2_mul(k % R.r, R.G2)).hex(), 'g2mul')
# sums: random points, P + P, P + (-P), with the point at infinity
pts1 = [R.g1_mul(int.from_bytes(rb(32), 'big'), R.G1) for _ in range(4)]
pts2 = [R.g2_mul(int.from_bytes(rb(32), 'big'), R.G2) for _ in range(3)]
c1, c2 = R.g1_compress, R.g2_compress
for a, b in [(pts1[0], pts1[1]), (pts1[2], pts1[2]), (pts1[3], R.g1_neg(pts1[3])), (None, pts1[0]), (pts1[1], None), (None, None)]:
    ask(f'g1add {c1(a).hex()} {c1(b).hex()}', c1(R.g1_add(a, b)).hex(), 'g1add')
for a, b in [(pts2[0], pts2[1]), (pts2[2], pts2[2]), (pts2[0], R.g2_neg(pts2[0])), (None, pts2[1])]:
    ask(f'g2add {c2(a).hex()} {c2(b).hex()}', c2(R.g2_add(a, b)).hex(), 'g2add')
# sums of products
for m in (1, 2, 5):
    ps = pts1[:m] if m <= 4 else pts1 + [R.G1]
    ks = [rb(32) for _ in ps]
    acc = None
    for P, k in zip(ps, ks):
        acc = R.g1_add(acc, R.g1_mul(int.from_bytes(k, 'big') % R.r, P))
    ask('g1msm ' + ' '.join(f'{c1(P).hex()} {k.hex()}' for P, k in zip(ps, ks)), c1(acc).hex(), f'g1msm of {m}')
ks = [rb(32) for _ in pts2[:2]]
acc = None
for P, k in zip(pts2, ks):
    acc = R.g2_add(acc, R.g2_mul(int.from_bytes(k, 'big') % R.r, P))
ask('g2msm ' + ' '.join(f'{c2(P).hex()} {k.hex()}' for P, k in zip(pts2, ks)), c2(acc).hex(), 'g2msm of 2')
# reading points
for P in pts1 + [R.G1, None]:
    ask(f'g1dec {c1(P).hex()}', c1(P).hex(), 'g1dec')
for Q in pts2 + [R.G2, None]:
    ask(f'g2dec {c2(Q).hex()}', c2(Q).hex(), 'g2dec')


def off_group1():
    """a point of E that is not in G1"""
    while True:
        x = rnd.randrange(R.p)
        y = R.fsqrt((x ** 3 + 4) % R.p)
        if y is not None and R.g1_mul(R.r, (x, y)) is not None:
            return (x, y)


def off_group2():
    while True:
        x = (rnd.randrange(R.p), rnd.randrange(R.p))
        y = R.f2sqrt(R.f2add(R.f2mul(R.f2sqr(x), x), R.B2))
        if y is not None and R.g2_mul(R.r, (x, y)) is not None:
            return (x, y)


bad1 = [c1(off_group1()), bytes([0x80 | 0x1a]) + bytes([0xff]) * 47, bytes(48), bytes([0xc0, 1]) + bytes(46),
        bytes([0xe0]) + bytes(47)]
# x with no y on the curve
while True:
    x = rnd.randrange(R.p)
    if R.fsqrt((x ** 3 + 4) % R.p) is None:
        bad1.append(bytes([0x80 | (x >> 376)]) + (x % (1 << 376)).to_bytes(47, 'big'))
        break
for s in bad1:
    ask(f'g1dec {s.hex()}', '-1', 'g1dec refuses ' + s.hex()[:16])
bad2 = [c2(off_group2()), bytes(96), bytes([0xc0, 0, 1]) + bytes(93), bytes([0x9a]) + bytes([0xff]) * 95]
for s in bad2:
    ask(f'g2dec {s.hex()}', '-1', 'g2dec refuses ' + s.hex()[:16])
# hashing to G1: RFC 9380, J.9.1, and others
dst = b'QUUX-V01-CS02-with-BLS12381G1_XMD:SHA-256_SSWU_RO_'
msgs = [b'', b'abc', b'abcdef0123456789', b'q128_' + b'q' * 128, b'a512_' + b'a' * 512]
rfc = ['052926add2207b76ca4fa57a8734416c8dc95e24501772c814278700eed6d1e4e8cf62d9c09db0fac349612b759e79a1',
       '03567bc5ef9c690c2ab2ecdf6a96ef1c139cc0b2f284dca0a9a7943388a49a3aee664ba5379a7655d3c68900be2f6903',
       '11e0b079dea29a68f0383ee94fed1b940995272407e3bb916bbf268c263ddd57a6a27200a784cbc248e84f357ce82d98',
       '15f68eaa693b95ccb85215dc65fa81038d69629f70aeee0d0f677cf22285e7bf58d7cb86eefe8f2e9bc3f8cb84fac488',
       '082aabae8b7dedb0e78aeb619ad3bfd9277a2f77ba7fad20ef6aabdc6c31d19ba5a6d12283553294c1825c4b3ca2dcfe']
for m, x in zip(msgs, rfc):
    P = R.hash_to_g1(m, dst)
    check(f'RFC 9380 J.9.1 in the reference, {m[:8]!r}', P[0] == int(x, 16))
    ask(f'h2c {h(m)} {h(dst)}', c1(P).hex(), f'RFC 9380 J.9.1, {m[:8]!r}')
for n in (0, 1, 33, 100):
    m, d = rb(n), rb(rnd.choice((1, 20, 255, 300)))
    ask(f'h2c {h(m)} {h(d)}', c1(R.hash_to_g1(m, d)).hex(), f'h2c of {n} bytes, dst of {len(d)}')
# expand_message_xmd: RFC 9380, K.1, and others
kdst = b'QUUX-V01-CS02-with-expander-SHA256-128'
ask(f'xmd 32 - {h(kdst)}', '68a985b87eb6b46952128911f2a4412bbc302a9d759667f87f7a21d803f07235', 'RFC 9380 K.1, empty, 0x20')
ask(f'xmd 32 {h(b"abc")} {h(kdst)}', 'd8ccab23b5985ccea865c6c97b6e5b8350e794e603b4b97902f53a8a0d605615', 'RFC 9380 K.1, abc, 0x20')
for n in (1, 32, 33, 64, 128, 255, 1000, 8160):
    m, d = rb(n % 77), rb(rnd.choice((1, 38, 255, 256, 400)))
    ask(f'xmd {n} {h(m)} {h(d)}', R.expand_message_xmd(m, d, n).hex(), f'xmd of {n} bytes, dst of {len(d)}')
ask(f'xmd 8161 - {h(kdst)}', '-1', 'xmd of 8161 bytes is refused')
# scalars
for n in (1, 31, 32, 48, 64):
    k = rb(n)
    ask(f'fr {h(k)}', (int.from_bytes(k, 'big') % R.r).to_bytes(32, 'big').hex(), f'fr of {n} bytes')
for _ in range(3):
    a, b = rb(32), rb(48)
    ia, ib = int.from_bytes(a, 'big') % R.r, int.from_bytes(b, 'big') % R.r
    ask(f'frmul {h(a)} {h(b)}', (ia * ib % R.r).to_bytes(32, 'big').hex(), 'frmul')
    ask(f'frinv {h(a)}', pow(ia, R.r - 2, R.r).to_bytes(32, 'big').hex(), 'frinv')
ask(f'frinv {h(bytes(32))}', bytes(32).hex(), 'frinv of 0')
# pairings
a, b = int.from_bytes(rb(32), 'big') % R.r, int.from_bytes(rb(32), 'big') % R.r
P, Q = R.g1_mul(a, R.G1), R.g2_mul(b, R.G2)
e = R.pairing(P, Q)
ask(f'pair {c1(P).hex()} {c2(Q).hex()}', ''.join(v.to_bytes(48, 'big').hex() for v in e), 'pair of aG1, bG2')
e = R.pairing(R.G1, R.G2)
ask(f'pair {c1(R.G1).hex()} {c2(R.G2).hex()}', ''.join(v.to_bytes(48, 'big').hex() for v in e), 'pair of the generators')
e = R.pairing_product([(P, Q), (R.G1, R.G2)])
ask(f'pair {c1(P).hex()} {c2(Q).hex()} {c1(R.G1).hex()} {c2(R.G2).hex()}', ''.join(v.to_bytes(48, 'big').hex() for v in e), 'pair of two pairs')
ask(f'pair {c1(None).hex()} {c2(Q).hex()}', ''.join(v.to_bytes(48, 'big').hex() for v in R.GT_ONE), 'pair with the point at infinity')
ab = a * b % R.r
ask(f'pcheck {c1(P).hex()} {c2(Q).hex()} {c1(R.g1_neg(R.g1_mul(ab, R.G1))).hex()} {c2(R.G2).hex()}', '1', 'e(aP, bQ) e(-abP, Q) = 1')
ask(f'pcheck {c1(P).hex()} {c2(Q).hex()} {c1(R.g1_neg(P)).hex()} {c2(Q).hex()}', '1', 'e(P, Q) e(-P, Q) = 1')
ask(f'pcheck {c1(P).hex()} {c2(Q).hex()} {c1(R.g1_neg(R.g1_mul(ab + 1, R.G1))).hex()} {c2(R.G2).hex()}', '0', 'e(aP, bQ) e(-(ab+1)P, Q) is not 1')
ask(f'pcheck {c1(P).hex()} {c2(Q).hex()}', '0', 'e(aP, bQ) is not 1')

out = run(asks)
check('as many answers', len(out) == len(asks), f'{len(out)} {len(asks)}')
for a, w, name in zip(out, want, names):
    check(name, a == w, f'\n  got  {a[:100]}\n  want {w[:100]}')
if os.environ.get('BLS_TIMES') == '1':
    print('bls12381:', run(['time'])[0])
if fails:
    print(f'{fails} of {count} checks of lib/bls12381.al failed')
    sys.exit(1)
print(f'bls12381: {count} checks passed')
