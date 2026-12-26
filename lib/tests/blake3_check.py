#!/usr/bin/env python3
"""Check lib/blake3.al: against the official test vectors of the BLAKE3
team (lib/tests/blake3_vectors.json, the test_vectors.json of
https://github.com/BLAKE3-team/BLAKE3: 35 lengths in the three modes,
131 bytes of output each); against a second implementation in Python
(blake3_ref.py, itself checked with those vectors) for lengths around
the borders of blocks, chunks, the 8 chunks of the vector kernel and the
groups of 64 KiB, for outputs of other lengths, and for random messages;
the outboard of blake3_tree and of a stream; and the proofs of ranges:
every range of some inputs, and bytes, nodes, hashes and lengths that
are changed, which the check must refuse.

    blake3_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import json, os, random, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blake3_ref as ref

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL blake3: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    if p.returncode != 0:
        print(f'FAIL blake3: the program ended with status {p.returncode}: {p.stderr[-300:]}')
        sys.exit(1)
    return p.stdout.split('\n')[:-1]


def made(n, seed):
    """The bytes that the test program makes from a seed."""
    x = (seed * 2 + 1) & (2**64 - 1)
    out = bytearray(n)
    for i in range(n):
        x ^= (x << 13) & (2**64 - 1)
        x ^= x >> 7
        x ^= (x << 17) & (2**64 - 1)
        out[i] = x & 255
    return bytes(out)


with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'blake3_vectors.json')) as f:
    V = json.load(f)
KEY = V['key'].encode()
CTX = V['context_string'].encode()
inp = lambda n: bytes(i % 251 for i in range(n))

# the official vectors: the second implementation first
for c in V['cases']:
    n = c['input_len']
    if n <= 8193:
        check(f'the reference, {n} bytes', ref.blake3(inp(n), 131).hex() == c['hash']
              and ref.blake3(inp(n), 131, 'k', KEY).hex() == c['keyed_hash']
              and ref.blake3(inp(n), 131, 'd', CTX).hex() == c['derive_key'])
asks, want, names = [], [], []
for c in V['cases']:
    for outlen in (131, 32):
        asks.append(f"vec {c['input_len']} {outlen} {h(KEY)} {h(CTX)}")
        want += [c['hash'][:outlen * 2], c['keyed_hash'][:outlen * 2], c['derive_key'][:outlen * 2]]
        names += [f"official vector, {c['input_len']} bytes, {m}, {outlen} bytes out" for m in ('plain', 'keyed', 'derived')]

# lengths around every border, against the second implementation
rnd = random.Random(3)
lengths = [0, 1, 2, 55, 56, 63, 64, 65, 127, 128, 129, 1023, 1024, 1025, 1088, 2047, 2048, 2049,
           3 * 1024, 5 * 1024 + 7, 7 * 1024, 8 * 1024 - 1, 8 * 1024, 8 * 1024 + 1, 9 * 1024, 15 * 1024 + 1,
           16 * 1024, 16 * 1024 + 1, 17 * 1024 + 63, 24 * 1024 + 64, 63 * 1024, 64 * 1024 - 1, 65536, 65537,
           65536 + 1024, 65536 + 8 * 1024 + 1, 131071, 131072, 131073, 3 * 65536 + 5]
lengths += [rnd.randrange(1, 70000) for _ in range(12)]
for n in lengths:
    msg = bytes(rnd.randrange(256) for _ in range(n))
    for kind, arg in (('p', b''), ('k', KEY), ('d', b'lib/tests/blake3_check.py 2026')):
        outlen = rnd.choice((1, 16, 32, 33, 64, 65, 200))
        asks.append(f'msg {kind} {h(arg)} {outlen} {h(msg)}')
        want.append(ref.blake3(msg, outlen, kind, arg).hex())
        names.append(f'{n} bytes, mode {kind}, {outlen} bytes out')

# the tree: the hash and the outboard
trees = [(0, 1), (1, 2), (65535, 3), (65536, 4), (65537, 5), (131072, 6), (131073, 7), (3 * 65536, 8),
         (3 * 65536 + 1, 9), (5 * 65536 - 1, 10), (7 * 65536 + 4000, 11), (8 * 65536, 12), (9 * 65536 + 70, 13),
         (17 * 65536 + 1023, 14)]
made_of = {}
for n, seed in trees:
    for kind, arg in (('p', b''), ('d', b'alang store 2026-12 tree')) if n in (65537, 9 * 65536 + 70) else (('p', b''),):
        data = made(n, seed)
        id, ob = ref.tree(data, kind, arg)
        made_of[(n, seed, kind)] = (data, id, ob, arg)
        asks.append(f'tree {kind} {h(arg)} {n} {seed}')
        want += [id.hex(), h(ob)]
        names += [f'tree of {n} bytes, mode {kind}: the hash', f'tree of {n} bytes, mode {kind}: the outboard']
        check(f'the reference: the tree of {n} bytes has the hash of the bytes', id == ref.blake3(data, 32, kind, arg))

# proofs of ranges: all of some inputs, and what is changed
for (n, seed, kind), (data, id, ob, arg) in made_of.items():
    g = ref.groups(n)
    ranges = [(a, b) for a in range(g) for b in range(a + 1, g + 1)]
    if g > 6:
        ranges = rnd.sample(ranges, 12) + [(0, g), (g - 1, g), (0, 1)]
    for ga, gb in ranges:
        pr = ref.proof(ob, g, ga, gb)
        piece = data[ga * 65536:gb * 65536]
        if gb - ga <= 3:
            check(f'the reference: range {ga}..{gb} of {n} bytes', ref.range_ok(id, n, ga, gb, pr, piece, kind, arg))
        asks.append(f'range {kind} {h(arg)} {n} {seed} {ga} {gb} - 0')
        want.append('ok ' + h(pr))
        names.append(f'range {ga}..{gb} of {n} bytes, mode {kind}')
        if not piece:
            continue
        at = rnd.randrange(len(piece))
        asks.append(f'range {kind} {h(arg)} {n} {seed} {ga} {gb} data {at}')
        want.append('bad ' + h(pr))
        names.append(f'range {ga}..{gb} of {n} bytes: byte {at} of the data changed')
        bad = bytearray(piece)
        bad[at] ^= 1
        if gb - ga <= 3:
            check(f'the reference refuses a changed byte, range {ga}..{gb} of {n} bytes',
                  not ref.range_ok(id, n, ga, gb, pr, bytes(bad), kind, arg))
        at = rnd.randrange(32)
        asks.append(f'range {kind} {h(arg)} {n} {seed} {ga} {gb} id {at}')
        want.append('bad ' + h(pr))
        names.append(f'range {ga}..{gb} of {n} bytes: byte {at} of the hash changed')
        if pr:
            at = rnd.randrange(len(pr))
            asks.append(f'range {kind} {h(arg)} {n} {seed} {ga} {gb} node {at}')
            # the test program shows the proof as it was made
            want.append('bad ' + h(pr))
            names.append(f'range {ga}..{gb} of {n} bytes: byte {at} of the proof changed')
            asks.append(f'range {kind} {h(arg)} {n} {seed} {ga} {gb} short 0')
            want.append('bad ' + h(pr))
            names.append(f'range {ga}..{gb} of {n} bytes: the proof without its last node')
        # another length: one more byte, one more group.  A check sees a
        # wrong length only where it changes the part of the tree it walks:
        # always when the range has the last group
        for more in (1, 65536):
            if ref.groups(n + more) >= gb and n > 0:
                padded = piece + bytes(131072)
                fine = gb - ga <= 3 and ref.range_ok(id, n + more, ga, gb, pr, padded, kind, arg)
                if gb == g:
                    check(f'the reference refuses the length {n + more} for the last group of {n} bytes', not fine)
                if gb - ga <= 3:
                    asks.append(f'range {kind} {h(arg)} {n} {seed} {ga} {gb} len {more}')
                    want.append(('ok ' if fine else 'bad ') + h(pr))
                    names.append(f'range {ga}..{gb} of {n} bytes: told {n + more} bytes')

got = run(asks)
check('the number of answers', len(got) == len(want), f'{len(got)} for {len(want)}')
for name, g, w in zip(names, got, want):
    check(name, g == w, f'gives {g[:80]}, expected {w[:80]}')

if fails:
    print(f'blake3: {fails} of {count} checks failed')
    sys.exit(1)
print(f'blake3: {count} checks passed')
