#!/usr/bin/env python3
"""Check the zero-knowledge proofs of examples/zkp against a second
implementation (zkp_ref.py): honest proofs verify on both sides, and
proofs that were forged or changed do not.

    zkp_check.py SCHNORR RANGE_PROOF THREE_COLORING BULLETPROOFS

(the four programs, built from examples/zkp/*.al)."""

import os
import random
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import zkp_ref as z  # noqa: E402

SCHNORR, RANGE, COLORING, BULLET = sys.argv[1:5]
fails = 0
checks = 0


def run(*args, stdin=None):
    p = subprocess.run(list(args), input=stdin, capture_output=True, text=True, timeout=120)
    return p.stdout, p.returncode


def check(ok, what):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
        print(f'FAIL: {what}')


def demo_lines(prog, want):
    """Run PROG demo; WANT maps a regular expression to a test of its
    groups (or None: the line must be there)."""
    out, rc = run(prog, 'demo')
    check(rc == 0, f'{os.path.basename(prog)} demo exits with 0 ({rc})')
    for pat, test in want:
        m = re.search(pat, out, re.M)
        if m is None:
            check(False, f'{os.path.basename(prog)} demo: no line {pat!r}')
        elif test is not None:
            check(test(*m.groups()), f'{os.path.basename(prog)} demo: {m.group(0).strip()!r}')
        else:
            check(True, '')


def flip(b, i, bit=1):
    c = bytearray(b)
    c[i] ^= bit
    return bytes(c)


# --- Schnorr ---

def schnorr_verify_alang(pub, proof, msg):
    out, rc = run(SCHNORR, 'verify', pub.hex(), proof.hex(), msg)
    if (rc, out.strip()) not in ((0, 'valid'), (1, 'invalid')):
        check(False, f'schnorr verify said {out!r} with status {rc}')
    return rc == 0


def test_schnorr():
    demo_lines(SCHNORR, [
        (r'verifier: s B = R \+ c X, accepted$', None),
        (r'honest prover: (\d+) of (\d+) accepted', lambda a, n: a == n == '50'),
        (r'random answers: (\d+) of 50 accepted', lambda a: a == '0'),
        (r'guessed challenges: (\d+) of 50 accepted', lambda a: a == '0'),
        # 1-bit challenges: half pass, binomial(200, 1/2) lies in 60..140
        (r'guessed challenges of 1 bit: (\d+) of 200 accepted', lambda a: 60 <= int(a) <= 140),
        (r'x found: ', None),
        (r'simulated transcripts: (\d+) of 50 accepted', lambda a: a == '50'),
        (r'checked with "hello": (\w+)', lambda v: v == 'valid'),
        (r'checked with "hellO": (\w+)', lambda v: v == 'invalid'),
        (r'with a bit of s changed: (\w+)', lambda v: v == 'invalid'),
        (r'for another public point: (\w+)', lambda v: v == 'invalid'),
    ])
    out, rc = run(SCHNORR, 'keygen')
    x, pub = [bytes.fromhex(t) for t in out.split()]
    check(rc == 0 and z.encode(z.mul(int.from_bytes(x, 'little'), z.B)) == pub, 'schnorr keygen: X = x B')

    msgs = ['hello', '', 'a longer message, with spaces and punctuation!', 'x' * 300, 'grüße']
    proofs = []
    for msg in msgs:
        x = os.urandom(32)
        xi = int.from_bytes(x, 'little') % z.L
        out, rc = run(SCHNORR, 'prove', x.hex(), msg)
        pub, proof = [bytes.fromhex(t) for t in out.split()]
        m = msg.encode()
        check(pub == z.encode(z.mul(xi, z.B)), 'schnorr prove: the public point is x B')
        check(z.schnorr_verify(pub, proof, m), f'schnorr: Python accepts the proof of alang for {msg[:20]!r}')
        check(schnorr_verify_alang(pub, proof, msg), f'schnorr: alang accepts its proof for {msg[:20]!r}')
        proofs.append((pub, proof, msg))
    # proofs of Python, with nonces of its own
    for msg in msgs[:3]:
        xi = random.randrange(1, z.L)
        pub, proof = z.schnorr_prove(xi, msg.encode(), random.randrange(1, z.L))
        check(schnorr_verify_alang(pub, proof, msg), f'schnorr: alang accepts a proof of Python for {msg[:20]!r}')

    # forged and changed proofs
    pub, proof, msg = proofs[0]
    other_pub = proofs[1][0]
    s = int.from_bytes(proof[32:], 'little')
    r_point = z.decode(proof[:32])
    t2 = (0, z.P - 1, 1, 0)                    # (0, -1), of order 2
    t4 = (z.SQRTM1, 0, 1, 0)                   # of order 4
    not_on_curve = next(bytes([i]) + bytes(31) for i in range(2, 256) if z.decode_curve(bytes([i]) + bytes(31)) is None)
    forged = {
        'another message': (pub, proof, msg + '!'),
        'another public point': (other_pub, proof, msg),
        's + l, the same number written otherwise': (pub, proof[:32] + (s + z.L).to_bytes(32, 'little'), msg),
        'R plus a point of order 4': (pub, z.encode(z.add(r_point, t4)) + proof[32:], msg),
        'X plus a point of order 2': (z.encode(z.add(z.decode(pub), t2)), proof, msg),
        'R not on the curve': (pub, not_on_curve + proof[32:], msg),
        'R = 0 written as y = p + 1': (pub, (z.P + 1).to_bytes(32, 'little') + proof[32:], msg),
        'a random R and s (no secret)': (pub, z.encode(z.mul(random.randrange(z.L), z.B)) + os.urandom(31) + b'\0', msg),
        'a proof of 63 bytes': (pub, proof[:63], msg),
    }
    for i in (0, 1, 13, 31, 32, 33, 47, 62):
        for bit in (1, 0x80):
            forged[f'byte {i} changed ({bit})'] = (pub, flip(proof, i, bit), msg)
    for what, (p, q, m) in forged.items():
        check(not z.schnorr_verify(p, q, m.encode()), f'schnorr: Python refuses {what}')
        check(not schnorr_verify_alang(p, q, m), f'schnorr: alang refuses {what}')


# --- Range proofs ---

def range_prove(cmd, v, n):
    out, rc = run(RANGE, cmd, str(v), str(n))
    check(rc == 0, f'range_proof {cmd} {v} {n} exits with 0 ({rc})')
    com, blind, proof = [bytes.fromhex(t) for t in out.split()]
    return com, blind, proof


def range_verify_alang(n, com, proof):
    out, rc = run(RANGE, 'verify', str(n), com.hex(), proof.hex())
    if (rc, out.strip()) not in ((0, 'valid'), (1, 'invalid')):
        check(False, f'range_proof verify said {out!r} with status {rc}')
    return rc == 0


def opens(com, v, blind):
    """C = v B + r H"""
    c = z.decode(com)
    r = int.from_bytes(blind, 'little')
    return c is not None and z.eq(c, z.add(z.mul(v, z.B), z.mul(r, z.H)))


def test_range():
    demo_lines(RANGE, [
        (r'^   the same point$', None),
        (r'v = 200: (\w+)', lambda v: v == 'valid'),
        (r'v = 0: (\w+)', lambda v: v == 'valid'),
        (r'v = 255: (\w+)', lambda v: v == 'valid'),
        (r'v = 256: (\w+)', lambda v: v == 'invalid'),
        (r'v = 383: (\w+)', lambda v: v == 'invalid'),
        (r'v = 77: (\w+)', lambda v: v == 'valid'),
        (r'a bit of c0 of bit 3 changed: (\w+)', lambda v: v == 'invalid'),
        (r'checked as a proof of 7 bits: (\w+)', lambda v: v == 'invalid'),
        (r'for a commitment to 78: (\w+)', lambda v: v == 'invalid'),
    ])
    cases = [(0, 1), (1, 1), (5, 3), (0, 8), (255, 8), (random.randrange(1 << 16), 16), ((1 << 32) - 1, 32)]
    keep = None
    for v, n in cases:
        com, blind, proof = range_prove('prove', v, n)
        check(len(proof) == 192 * n, f'range_proof: {192 * n} bytes for {n} bits')
        check(opens(com, v, blind), f'range_proof: C = {v} B + r H')
        check(z.range_verify(n, com, proof), f'range_proof: Python accepts the proof of {v} in {n} bits')
        check(range_verify_alang(n, com, proof), f'range_proof: alang accepts the proof of {v} in {n} bits')
        if n == 8 and v == 255:
            keep = (com, blind, proof)
    # 62 bits, the most that prove takes (alang alone: Python is slow there)
    com, blind, proof = range_prove('prove', (1 << 62) - 1, 62)
    check(range_verify_alang(62, com, proof), 'range_proof: alang accepts the proof of 2^62 - 1 in 62 bits')
    out, rc = run(RANGE, 'prove', '256', '8')
    check(rc == 1, 'range_proof prove 256 8 refuses')

    # a prover that cheats: the commitment is right, the proof is not
    for v, n in ((16, 4), (256, 8), (300, 8), ((1 << 20) + 7, 20)):
        com, blind, proof = range_prove('forge', v, n)
        check(opens(com, v, blind), f'range_proof forge: C = {v} B + r H')
        check(not z.range_verify(n, com, proof), f'range_proof: Python refuses the forged proof of {v} in {n} bits')
        check(not range_verify_alang(n, com, proof), f'range_proof: alang refuses the forged proof of {v} in {n} bits')

    # changed proofs
    com, blind, proof = keep
    changed = {}
    for field, at in (('C_i', 0), ('R0', 32), ('R1', 64), ('c0', 96), ('s0', 128), ('s1', 160)):
        for bit in (0, 5):
            i = 192 * bit + at + 3
            changed[f'{field} of bit {bit} changed'] = (8, com, flip(proof, i))
    changed['bits 0 and 1 swapped'] = (8, com, proof[192:384] + proof[:192] + proof[384:])
    changed['checked as 7 bits'] = (7, com, proof[:192 * 7])
    changed['another commitment'] = (8, z.encode(z.add(z.decode(com), z.B)), proof)
    changed['c0 + l, written otherwise'] = (8, com, proof[:96] + (int.from_bytes(proof[96:128], 'little') + z.L).to_bytes(32, 'little') + proof[128:])
    for what, (n, c, q) in changed.items():
        check(not z.range_verify(n, c, q), f'range_proof: Python refuses {what}')
        check(not range_verify_alang(n, c, q), f'range_proof: alang refuses {what}')


# --- 3-coloring ---

def random_graph(n, m, rng):
    colors = [i % 3 for i in range(n)]
    rng.shuffle(colors)
    edges = set()
    while len(edges) < m:
        u, v = rng.randrange(n), rng.randrange(n)
        if colors[u] != colors[v]:
            edges.add((min(u, v), max(u, v)))
    edges = sorted(edges)
    # every vertex up to n - 1 is the end of an edge
    used = {x for e in edges for x in e}
    if n - 1 not in used:
        return random_graph(n, m, rng)
    return edges, colors


def text(edges):
    return ','.join(f'{u}-{v}' for u, v in edges)


def coloring_prove_py(n, edges, colors, rounds):
    """A proof made by Python, as three_coloring.al describes it."""
    perms = [(0, 1, 2), (0, 2, 1), (1, 0, 2), (1, 2, 0), (2, 0, 1), (2, 1, 0)]
    parts = []
    for _ in range(rounds):
        perm = random.choice(perms)
        nonces = [os.urandom(32) for _ in range(n)]
        shown = [perm[c] for c in colors]
        parts.append((nonces, shown, b''.join(z.color_commit(nonces[v], shown[v]) for v in range(n))))
    t = b'alang zkp: 3-coloring\0' + n.to_bytes(8, 'little') + len(edges).to_bytes(8, 'little')
    for u, v in edges:
        t += u.to_bytes(8, 'little') + v.to_bytes(8, 'little')
    t += rounds.to_bytes(8, 'little') + b''.join(p[2] for p in parts)
    e = z.hashlib.sha256(t).digest()
    proof = b''
    for j, (nonces, shown, coms) in enumerate(parts):
        u, v = edges[z.edge_of(e, j, edges)]
        proof += coms + nonces[u] + bytes([shown[u]]) + nonces[v] + bytes([shown[v]])
    return proof


def coloring_verify_alang(edges, rounds, proof):
    out, rc = run(COLORING, 'verify', text(edges), str(rounds), stdin=proof.hex() + '\n')
    if (rc, out.strip()) not in ((0, 'valid'), (1, 'invalid')):
        check(False, f'three_coloring verify said {out!r} with status {rc}')
    return rc == 0


def test_coloring():
    demo_lines(COLORING, [
        (r'with a 3-coloring: (\d+) of (\d+) accepted', lambda a, n: a == n == '300'),
        # 14 in 15 pass: all 300 only with a chance of 1 in 10^9
        (r'with one edge of one color: (\d+) of 300 accepted', lambda a: 230 <= int(a) < 300),
        (r'^   01: (\d+) 02: (\d+) 10: (\d+) 12: (\d+) 20: (\d+) 21: (\d+)$',
         lambda *k: all(50 <= int(x) <= 150 for x in k) and sum(map(int, k)) == 600),
        (r'a proof of (\d+) bytes', lambda b: b == str(700 * (32 * 10 + 66))),
        (r'checked: (\w+)', lambda v: v == 'valid'),
        (r'a commitment of round 5 changed: (\w+)', lambda v: v == 'invalid'),
        (r'a color opened in round 9 changed: (\w+)', lambda v: v == 'invalid'),
        (r'checked again: (\w+)', lambda v: v == 'valid'),
        (r'for the graph with edge 0-2 added: (\w+)', lambda v: v == 'invalid'),
        (r'made with one edge of one color: (\w+)', lambda v: v == 'invalid'),
    ])
    rng = random.Random(int.from_bytes(os.urandom(8), 'little'))
    rounds = 40
    keep = None
    for n, m in ((3, 3), (8, 14), (15, 30), (30, 70)):
        if n == 3:
            edges, colors = [(0, 1), (1, 2), (0, 2)], [0, 1, 2]
        else:
            edges, colors = random_graph(n, m, rng)
        out, rc = run(COLORING, 'prove', text(edges), ''.join(map(str, colors)), str(rounds))
        proof = bytes.fromhex(out.strip())
        check(rc == 0 and len(proof) == rounds * (32 * n + 66), f'three_coloring prove: {n} vertices, {len(edges)} edges')
        check(z.coloring_verify(n, edges, rounds, proof), f'three_coloring: Python accepts the proof of alang ({n} vertices)')
        check(coloring_verify_alang(edges, rounds, proof), f'three_coloring: alang accepts its proof ({n} vertices)')
        py = coloring_prove_py(n, edges, colors, rounds)
        check(coloring_verify_alang(edges, rounds, py), f'three_coloring: alang accepts a proof of Python ({n} vertices)')
        # every round shows two different colors and nothing else
        step = 32 * n + 66
        check(all(proof[j * step + 32 * n + 32] != proof[j * step + step - 1] for j in range(rounds)),
              'three_coloring: the opened colors differ in every round')
        if n == 15:
            keep = (edges, colors, proof)

    # colors that are not a 3-coloring
    petersen = [(0, 1), (1, 2), (2, 3), (3, 4), (4, 0), (0, 5), (1, 6), (2, 7), (3, 8), (4, 9),
                (5, 7), (7, 9), (9, 6), (6, 8), (8, 5)]
    out, rc = run(COLORING, 'prove', text(petersen), '0101200221', '700')
    check(rc == 1, 'three_coloring prove refuses colors that are not a 3-coloring')
    for colors, t in (('0101200221', 700), ('0000000000', 30)):
        out, rc = run(COLORING, 'forge', text(petersen), colors, str(t))
        proof = bytes.fromhex(out.strip())
        check(not z.coloring_verify(10, petersen, t, proof), f'three_coloring: Python refuses the forged proof ({colors})')
        check(not coloring_verify_alang(petersen, t, proof), f'three_coloring: alang refuses the forged proof ({colors})')

    # changed proofs
    edges, colors, proof = keep
    n, step = 15, 32 * 15 + 66
    changed = {
        'a commitment changed': (edges, rounds, flip(proof, 3 * step + 40)),
        'a nonce changed': (edges, rounds, flip(proof, 4 * step + 32 * n + 5)),
        'an opened color changed': (edges, rounds, flip(proof, 6 * step + 32 * n + 32, 3)),
        'one round less': (edges, rounds - 1, proof[:-step]),
        'checked for another graph': (edges[:-1], rounds, proof),
    }
    for what, (e, t, q) in changed.items():
        check(not z.coloring_verify(n, e, t, q), f'three_coloring: Python refuses {what}')
        check(not coloring_verify_alang(e, t, q), f'three_coloring: alang refuses {what}')


# --- Bulletproofs ---

def bp_verify_alang(n, com, proof):
    out, rc = run(BULLET, 'verify', str(n), com.hex(), proof.hex())
    if (rc, out.strip()) not in ((0, 'valid'), (1, 'invalid')):
        check(False, f'bulletproofs verify said {out!r} with status {rc}')
    return rc == 0


def bp_prove_alang(cmd, v, n):
    out, rc = run(BULLET, cmd, str(v), str(n))
    check(rc == 0, f'bulletproofs {cmd} {v} {n} exits with 0 ({rc})')
    return [bytes.fromhex(t) for t in out.split()]


def test_bulletproofs():
    demo_lines(BULLET, [
        (r'v = 200 in 8 bits, (\d+) bytes .*: (\w+)$', lambda b, v: b == '480' and v == 'valid'),
        (r'v = 40000 in 16 bits, (\d+) bytes .*: (\w+)$', lambda b, v: b == '544' and v == 'valid'),
        (r'v = 9000000000000000000 in 64 bits, (\d+) bytes .*: (\w+)$', lambda b, v: b == '672' and v == 'valid'),
        (r'v = 3000000000 in 32 bits, (\d+) bytes .*: (\w+)$', lambda b, v: b == '608' and v == 'valid'),
        (r'v = 256 in 8 bits, .*: (.+)$', lambda v: v == 'invalid (check 1, of t, fails)'),
        (r'v = 4294967301 in 32 bits, .*: (.+)$', lambda v: v == 'invalid (check 1, of t, fails)'),
        (r'   unchanged: (.+)$', lambda v: v == 'valid'),
        (r'a bit of t changed: (.+)$', lambda v: v == 'invalid (check 1, of t, fails)'),
        (r'a bit of mu changed: (.+)$', lambda v: v == 'invalid (check 2, of the inner products, fails)'),
        (r'L and R of the first round swapped: (.+)$', lambda v: v == 'invalid (check 2, of the inner products, fails)'),
        (r'a bit of the last a changed: (.+)$', lambda v: v == 'invalid (check 2, of the inner products, fails)'),
        (r'unchanged again: (.+)$', lambda v: v == 'valid'),
        (r'for V \+ B, a commitment to v \+ 1: (.+)$', lambda v: v == 'invalid (check 1, of t, fails)'),
        (r'checked as a proof of 16 bits: (.+)$', lambda v: v == 'invalid (not a proof)'),
    ])
    keep = None
    for v, n in ((0, 1), (1, 1), (2, 2), (5, 4), (0, 8), (255, 8), (random.randrange(1 << 16), 16),
                 ((1 << 32) - 1, 32), ((1 << 63) - 1, 64), (random.randrange(1 << 63), 64)):
        com, blind, proof = bp_prove_alang('prove', v, n)
        check(len(proof) == z.bp_size(n), f'bulletproofs: {z.bp_size(n)} bytes for {n} bits')
        check(opens(com, v, blind), f'bulletproofs: V = {v} B + gamma H')
        check(z.bp_verify(n, com, proof), f'bulletproofs: Python accepts the proof of {v} in {n} bits')
        check(bp_verify_alang(n, com, proof), f'bulletproofs: alang accepts the proof of {v} in {n} bits')
        if n == 8 and v == 255:
            keep = (com, proof)
    for v, n in ((77, 8), ((1 << 40) + 3, 64)):
        com, proof = z.bp_prove(v, n, random.randrange(z.L))
        check(bp_verify_alang(n, com, proof), f'bulletproofs: alang accepts a proof of Python of {v} in {n} bits')
    out, rc = run(BULLET, 'prove', '256', '8')
    check(rc == 1, 'bulletproofs prove 256 8 refuses')
    out, rc = run(BULLET, 'prove', '5', '3')
    check(rc == 2, 'bulletproofs prove 5 3 refuses 3 bits')

    # provers that cheat: a digit 2, or the bits of v modulo 2^n
    for v, n in ((16, 4), (256, 8), ((1 << 32) + 5, 32)):
        com, blind, proof = bp_prove_alang('forge', v, n)
        check(opens(com, v, blind), f'bulletproofs forge: V = {v} B + gamma H')
        check(not z.bp_verify(n, com, proof), f'bulletproofs: Python refuses the forged proof of {v} in {n} bits')
        check(not bp_verify_alang(n, com, proof), f'bulletproofs: alang refuses the forged proof of {v} in {n} bits')
    com, proof = z.bp_prove(300, 8, random.randrange(z.L), [(300 >> i) & 1 for i in range(8)])
    check(not z.bp_verify(8, com, proof), 'bulletproofs: Python refuses the bits of 300 modulo 256')
    check(not bp_verify_alang(8, com, proof), 'bulletproofs: alang refuses the bits of 300 modulo 256')

    # changed proofs: each part of a proof of 8 bits (A, S, T1, T2, tau_x,
    # mu, t, L and R of 3 rounds, a, b)
    com, proof = keep
    names = ['A', 'S', 'T1', 'T2', 'tau_x', 'mu', 't', 'L1', 'R1', 'L2', 'R2', 'L3', 'R3', 'a', 'b']
    changed = {}
    for i, name in enumerate(names):
        changed[f'{name} changed'] = (8, com, flip(proof, 32 * i + 5, 2))
    changed['L1 and R1 swapped'] = (8, com, proof[:224] + proof[256:288] + proof[224:256] + proof[288:])
    changed['the rounds in another order'] = (8, com, proof[:224] + proof[288:352] + proof[224:288] + proof[352:])
    changed['tau_x + l, written otherwise'] = (8, com, proof[:128] + (int.from_bytes(proof[128:160], 'little') + z.L).to_bytes(32, 'little') + proof[160:])
    changed['another commitment'] = (8, z.encode(z.add(z.decode(com), z.H)), proof)
    changed['checked as 16 bits'] = (16, com, proof + bytes(64))
    changed['one byte less'] = (8, com, proof[:-1])
    for what, (n, c, q) in changed.items():
        check(not z.bp_verify(n, c, q), f'bulletproofs: Python refuses {what}')
        check(not bp_verify_alang(n, c, q), f'bulletproofs: alang refuses {what}')


test_schnorr()
test_range()
test_coloring()
test_bulletproofs()
if fails:
    print(f'zkp: {fails} of {checks} checks failed')
    sys.exit(1)
print(f'zkp: {checks} checks passed')
