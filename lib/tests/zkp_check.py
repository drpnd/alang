#!/usr/bin/env python3
"""Check lib/zkp.al against a second implementation in Python (zkp_ref.py)
over both groups: commitments, the proofs of linear relations (Schnorr,
several secrets, the same secret in two relations) and range proofs of
8, 16, 32 and 64 bits made from the same random bytes, byte for byte, and
checked both ways; and proofs that must be refused: from a prover that
cheats (a wrong secret, a number of 2^n or more), changed in one place,
moved to another transcript, for another commitment.

    zkp_check.py PROGRAM [ARGUMENTS OF A RUNNER...]

ZKP_TIMES=1 also prints the times of range proofs."""
import os, random, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import zkp_ref as Z

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL zkp: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=3600)
    if p.returncode != 0: print(p.stderr[-2000:])
    return p.stdout.split('\n')[:-1]


rnd = random.Random(22)
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))
asks, want, names = [], [], []


def ask(line, w, name):
    asks.append(line); want.append(w); names.append(name)


fast = len(cmd) > 1    # WebAssembly: fewer of the long range proofs
for gname, gw in (('ristretto255', 'r'), ('bls12381_g1', 'g')):
    G = Z.group(gname)
    rs = lambda: rnd.randrange(G.order)
    ask(f'{gw} h', G.encode(G.H).hex(), f'{gname}: H')
    for _ in range(2):
        v, r = rs(), rs()
        ask(f'{gw} commit {G.sbytes(v).hex()} {G.sbytes(r).hex()}', Z.commit(G, v, r).hex(), f'{gname}: a commitment')
    ask(f'{gw} commit {(G.order).to_bytes(32, "little" if gw == "r" else "big").hex()} {G.sbytes(1).hex()}', '-1', f'{gname}: a commitment to a scalar not below the order')
    # linear relations: Schnorr, two secrets, the same secret twice, a relation with a missing base
    B1, B2, B3 = G.base, G.hash(b'B2'), G.hash(b'B3')
    x1, x2 = rs(), rs()
    cases = [
        ('Schnorr', 1, 1, [B1], [x1], [G.mul(x1, B1)]),
        ('two secrets', 1, 2, [B1, B2], [x1, x2], [G.add(G.mul(x1, B1), G.mul(x2, B2))]),
        ('the same secret in two relations', 2, 1, [B2, B3], [x1], [G.mul(x1, B2), G.mul(x1, B3)]),
        ('a base left out', 2, 2, [B1, B2, None, B3], [x1, x2], [G.add(G.mul(x1, B1), G.mul(x2, B2)), G.mul(x2, B3)]),
    ]
    for name, m, n, bs, xs, ys in cases:
        bases = b''.join(bytes(G.es) if b is None else G.encode(b) for b in bs)
        yb = b''.join(G.encode(y) for y in ys)
        rand = rb(64 * n)
        label = rb(rnd.randrange(1, 40))
        pr = Z.lin_prove(G, Z.Transcript(label), bases, yb, xs, m, n, rand)
        xb = b''.join(G.sbytes(x) for x in xs)
        ask(f'{gw} linprove {m} {n} {h(label)} {h(bases)} {h(yb)} {h(xb)} {h(rand)}', pr.hex(), f'{gname}: {name}, as the reference')
        ask(f'{gw} linverify {m} {n} {h(label)} {h(bases)} {h(yb)} {h(pr)}', '1', f'{gname}: {name} holds')
        check(f'{gname}: {name} holds in the reference', Z.lin_verify(G, Z.Transcript(label), pr, bases, yb, m, n))
        ask(f'{gw} linverify {m} {n} {h(label + b"x")} {h(bases)} {h(yb)} {h(pr)}', '0', f'{gname}: {name} in another transcript')
        bad = bytearray(pr); bad[40] ^= 1
        ask(f'{gw} linverify {m} {n} {h(label)} {h(bases)} {h(yb)} {h(bytes(bad))}', '0', f'{gname}: {name} changed')
        # a prover that cheats: a wrong secret
        wrong = b''.join(G.sbytes(x + 1) for x in xs)
        ask(f'{gw} linprove {m} {n} {h(label)} {h(bases)} {h(yb)} {h(wrong)} {h(rand)}', None, f'{gname}: {name} of a wrong secret')
    # range proofs
    for bits in ((8, 16, 32, 64) if not fast else (8, 64)):
        v = rnd.randrange(1 << bits)
        gamma = rs()
        V = Z.commit(G, v, gamma)
        label = rb(16)
        rand = rb(64 * (4 + 2 * bits))
        if bits <= 16 or gname == 'ristretto255':
            pr = Z.range_prove(G, Z.Transcript(label), V, v, gamma, bits, rand)
            ask(f'{gw} rangeprove {bits} {h(label)} {h(V)} {v} {G.sbytes(gamma).hex()} {h(rand)}', pr.hex(), f'{gname}: a range proof of {bits} bits, as the reference')
            check(f'{gname}: the range proof of {bits} bits holds in the reference', Z.range_verify(G, Z.Transcript(label), pr, V, bits))
        else:
            ask(f'{gw} rangeprove {bits} {h(label)} {h(V)} {v} {G.sbytes(gamma).hex()} {h(rand)}', None, f'{gname}: a range proof of {bits} bits')
            pr = None
        if pr is not None:
            ask(f'{gw} rangeverify {bits} {h(label)} {h(V)} {h(pr)}', '1', f'{gname}: the range proof of {bits} bits holds')
            ask(f'{gw} rangeverify {bits} {h(label + b"!")} {h(V)} {h(pr)}', '0', f'{gname}: in another transcript')
            ask(f'{gw} rangeverify {bits} {h(label)} {h(Z.commit(G, v + 1, gamma))} {h(pr)}', '0', f'{gname}: for another commitment')
            bad = bytearray(pr); bad[-40] ^= 1
            ask(f'{gw} rangeverify {bits} {h(label)} {h(V)} {h(bytes(bad))}', '0', f'{gname}: changed in one place')
    # a prover that cheats: a number of 2^8 or more in 8 bits
    v = 300
    gamma = rs()
    V = Z.commit(G, v, gamma)
    rand = rb(64 * 20)
    pr = Z.range_prove(G, Z.Transcript(b'cheat'), V, v, gamma, 8, rand)
    check(f'{gname}: the reference refuses its own proof of 300 in 8 bits', not Z.range_verify(G, Z.Transcript(b'cheat'), pr, V, 8))
    ask(f'{gw} rangeprove 8 {h(b"cheat")} {h(V)} {v} {G.sbytes(gamma).hex()} {h(rand)}', pr.hex(), f'{gname}: the proof of a prover that cheats, as the reference')
    ask(f'{gw} rangeverify 8 {h(b"cheat")} {h(V)} {h(pr)}', '0', f'{gname}: refuses a number of 2^8 or more')

out = run(asks)
check('as many answers', len(out) == len(asks), f'{len(out)} {len(asks)}')
G = {'r': Z.group('ristretto255'), 'g': Z.group('bls12381_g1')}
for a, w, name, line in zip(out, want, names, asks):
    if w is not None:
        check(name, a == w, f'\n  got  {a[:100]}\n  want {w[:100]}')
    elif 'wrong secret' in name and a != '-1':
        # the reference refuses the proof of a wrong secret
        g, _, m, n, label, bases, yb = line.split(' ')[:7]
        check(name + ' is refused', not Z.lin_verify(G[g], Z.Transcript(bytes.fromhex(label)), bytes.fromhex(a), bytes.fromhex(bases), bytes.fromhex(yb), int(m), int(n)))
    else:
        g, _, bits, label, V = line.split(' ')[:5]
        check(name + ' holds in the reference', Z.range_verify(G[g], Z.Transcript(bytes.fromhex(label)), bytes.fromhex(a), bytes.fromhex(V), int(bits)))
if os.environ.get('ZKP_TIMES') == '1':
    for g in ('r', 'g'):
        for bits in (8, 64):
            print(f'zkp, {"ristretto255" if g == "r" else "G1"}, {bits} bits:', run([f'{g} time {bits}'])[0])
if fails:
    print(f'{fails} of {count} checks of lib/zkp.al failed')
    sys.exit(1)
print(f'zkp: {count} checks passed')
