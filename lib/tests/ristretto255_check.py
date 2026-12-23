#!/usr/bin/env python3
"""Check lib/ristretto255.al against the vectors of RFC 9496 (multiples of
the generator, encodings that must be refused, elements from uniform
bytes) and a second implementation in Python (ristretto255_ref.py):
products, sums, negation, sums of products, equality, decoding and
encoding again, and scalars modulo l.

    ristretto255_check.py PROGRAM [ARGUMENTS OF A RUNNER...]

R255_TIMES=1 also prints the times of the operations."""
import json, os, random, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import ristretto255_ref as R

cmd = sys.argv[1:]
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL ristretto255: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=600)
    if p.returncode != 0: print(p.stderr[-2000:])
    return p.stdout.split('\n')[:-1]


vec = json.load(open(os.path.join(here, 'ristretto255_vectors.json')))
asks, want, names = [], [], []


def ask(line, w, name):
    asks.append(line); want.append(w); names.append(name)


le = lambda k: (k % R.L).to_bytes(32, 'little').hex()
enc = lambda P: R.encode(P).hex()
for i, m in enumerate(vec['multiples']):
    ask(f'mul {i.to_bytes(32, "little").hex()}', m, f'RFC 9496 A.1: {i} B')
    if i:
        ask(f'dec {m}', m, f'RFC 9496 A.1: decode {i} B')
for i in range(1, 15):
    ask(f'add {vec["multiples"][i]} {vec["multiples"][1]}', vec['multiples'][i + 1], f'RFC 9496 A.1: {i} B + B')
for s in vec['invalid']:
    ask(f'dec {s}', '-1', 'RFC 9496 A.2 refuses ' + s[:16])
for i, o in vec['derive']:
    ask(f'derive {i}', o, 'RFC 9496 A.3: ' + i[:16])
for i in vec['same_inputs']:
    ask(f'derive {i}', vec['same_output'], 'RFC 9496 A.3, the same element: ' + i[:16])
rnd = random.Random(9496)
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))
pts = [R.mul(int.from_bytes(rb(32), 'little'), R.BASE) for _ in range(5)]
for n in (32, 32, 64, 1):
    k = rb(n)
    ask(f'mul {k.hex()}', enc(R.mul(int.from_bytes(k, 'little'), R.BASE)), f'a product, {n} bytes')
for k in (0, 1, R.L - 1, R.L, R.L + 3):
    kb = k.to_bytes(32, 'little')
    ask(f'mul {kb.hex()}', enc(R.mul(k, R.BASE)), f'a product by {k:#x}'[:40])
for a, b in [(pts[0], pts[1]), (pts[2], pts[2]), (pts[3], R.neg(pts[3])), (R.ZERO, pts[4])]:
    ask(f'add {enc(a)} {enc(b)}', enc(R.add(a, b)), 'a sum')
ask(f'neg {enc(pts[0])}', enc(R.neg(pts[0])), 'a negation')
for m in (1, 2, 5):
    ks = [rb(32) for _ in range(m)]
    acc = R.ZERO
    for P, k in zip(pts[:m], ks):
        acc = R.add(acc, R.mul(int.from_bytes(k, 'little'), P))
    ask('msm ' + ' '.join(f'{enc(P)} {k.hex()}' for P, k in zip(pts[:m], ks)), enc(acc), f'a sum of {m} products')
ask(f'eq {enc(pts[0])} {enc(pts[0])}', '1', 'equal')
ask(f'eq {enc(pts[0])} {enc(pts[1])}', '0', 'not equal')
for _ in range(3):
    I = rb(64)
    ask(f'derive {I.hex()}', enc(R.derive(I)), 'an element of uniform bytes')
for n in (1, 31, 32, 64):
    k = rb(n)
    ask(f'sc {k.hex()}', le(int.from_bytes(k, 'little')), f'a scalar of {n} bytes')
for _ in range(3):
    a, b = rb(32), rb(64)
    ia, ib = int.from_bytes(a, 'little') % R.L, int.from_bytes(b, 'little') % R.L
    ask(f'scmul {a.hex()} {b.hex()}', le(ia * ib), 'a product of scalars')
    ask(f'scinv {a.hex()}', le(pow(ia, R.L - 2, R.L)), 'an inverse')
out = run(asks)
check('as many answers', len(out) == len(asks), f'{len(out)} {len(asks)}')
for a, w, name in zip(out, want, names):
    check(name, a == w, f'\n  got  {a}\n  want {w}')
if os.environ.get('R255_TIMES') == '1':
    print('ristretto255:', run(['time'])[0])
if fails:
    print(f'{fails} of {count} checks of lib/ristretto255.al failed')
    sys.exit(1)
print(f'ristretto255: {count} checks passed')
