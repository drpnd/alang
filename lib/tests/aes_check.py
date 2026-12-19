#!/usr/bin/env python3
"""Check lib/aes.al: AES of FIPS 197 and AES-GCM against the vectors of
FIPS 197 and of the GCM specification, a second implementation here (AES
from the field GF(2^8), GHASH bit by bit), and the openssl command where
it is there (AES-ECB and AES-CTR); with random keys, nonces, data and
lengths, and tags, texts, data and nonces that were changed, which open
must refuse.

    aes_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import os, random, shutil, struct, subprocess, sys

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL aes: {name} {more}')


# --- AES from its definition ---

def gmul(a, b):
    r = 0
    while b:
        if b & 1:
            r ^= a
        a = ((a << 1) ^ 0x11b) if a & 0x80 else a << 1
        b >>= 1
    return r


def make_sbox():
    s = []
    for x in range(256):
        inv = next((y for y in range(1, 256) if gmul(x, y) == 1), 0)
        v = inv
        for k in range(1, 5):
            v ^= ((inv << k) | (inv >> (8 - k))) & 255
        s.append(v ^ 0x63)
    return s


SBOX = make_sbox()


def expand(key):
    nk = len(key) // 4
    rounds = nk + 6
    w = [list(key[4 * i:4 * i + 4]) for i in range(nk)]
    rc = 1
    for i in range(nk, 4 * (rounds + 1)):
        t = list(w[i - 1])
        if i % nk == 0:
            t = [SBOX[b] for b in t[1:] + t[:1]]
            t[0] ^= rc
            rc = gmul(rc, 2)
        elif nk > 6 and i % nk == 4:
            t = [SBOX[b] for b in t]
        w.append([a ^ b for a, b in zip(w[i - nk], t)])
    return rounds, w


def encrypt_block(key, block):
    rounds, w = expand(key)
    s = [b ^ w[i // 4][i % 4] for i, b in enumerate(block)]
    for r in range(1, rounds + 1):
        s = [SBOX[b] for b in s]
        s = [s[(i + 4 * (i % 4)) % 16] for i in range(16)]   # ShiftRows
        if r < rounds:
            t = []
            for c in range(4):
                a = s[4 * c:4 * c + 4]
                t += [gmul(a[0], 2) ^ gmul(a[1], 3) ^ a[2] ^ a[3], a[0] ^ gmul(a[1], 2) ^ gmul(a[2], 3) ^ a[3],
                      a[0] ^ a[1] ^ gmul(a[2], 2) ^ gmul(a[3], 3), gmul(a[0], 3) ^ a[1] ^ a[2] ^ gmul(a[3], 2)]
            s = t
        s = [b ^ w[4 * r + i // 4][i % 4] for i, b in enumerate(s)]
    return bytes(s)


def ctr(key, iv, c0, data):
    out = bytearray()
    for i in range(0, len(data), 16):
        ks = encrypt_block(key, iv + struct.pack('>I', (c0 + i // 16) & 0xffffffff))
        out += bytes(a ^ b for a, b in zip(data[i:i + 16], ks))
    return bytes(out)


def ghash(hk, data):
    R = 0xe1 << 120
    hh = int.from_bytes(hk, 'big')
    y = 0
    for i in range(0, len(data), 16):
        y ^= int.from_bytes(data[i:i + 16].ljust(16, b'\0'), 'big')
        z, v = 0, hh
        for bit in range(127, -1, -1):
            if (y >> bit) & 1:
                z ^= v
            v = (v >> 1) ^ R if v & 1 else v >> 1
        y = z
    return y.to_bytes(16, 'big')


def gcm(key, iv, aad, p):
    hk = encrypt_block(key, bytes(16))
    c = ctr(key, iv, 2, p)
    pad = lambda b: b + bytes(-len(b) % 16)
    s = ghash(hk, pad(aad) + pad(c) + struct.pack('>QQ', len(aad) * 8, len(c) * 8))
    return c, bytes(a ^ b for a, b in zip(s, encrypt_block(key, iv + b'\0\0\0\1')))


# the kernels of lib/aes.al are those that aes_gen.py writes from its model
gen = subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'aes_gen.py'), '--check'],
                     capture_output=True, text=True)
check('the kernels are those of aes_gen.py', gen.returncode == 0, gen.stdout + gen.stderr)


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[:-1]


# the reference against the published vectors first
check('reference: FIPS 197 C.1', encrypt_block(bytes(range(16)), bytes.fromhex('00112233445566778899aabbccddeeff')).hex() == '69c4e0d86a7b0430d8cdb78070b4c55a')
check('reference: FIPS 197 C.3', encrypt_block(bytes(range(32)), bytes.fromhex('00112233445566778899aabbccddeeff')).hex() == '8ea2b7ca516745bfeafc49904b496089')
K4 = bytes.fromhex('feffe9928665731c6d6a8f9467308308')
IV4 = bytes.fromhex('cafebabefacedbaddecaf888')
P4 = bytes.fromhex('d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39')
A4 = bytes.fromhex('feedfacedeadbeeffeedfacedeadbeefabaddad2')
VECTORS = [
    # key, iv, aad, plain text, cipher text, tag: the test cases 1 to 4 and
    # 13 to 16 of the specification of GCM (McGrew and Viega)
    (bytes(16), bytes(12), b'', b'', b'', '58e2fccefa7e3061367f1d57a4e7455a'),
    (bytes(16), bytes(12), b'', bytes(16), bytes.fromhex('0388dace60b6a392f328c2b971b2fe78'), 'ab6e47d42cec13bdf53a67b21257bddf'),
    (K4, IV4, b'', P4 + bytes.fromhex('1aafd255'), bytes.fromhex('42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091473f5985'), '4d5c2af327cd64a62cf35abd2ba6fab4'),
    (K4, IV4, A4, P4, bytes.fromhex('42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091'), '5bc94fbc3221a5db94fae95ae7121a47'),
    (bytes(32), bytes(12), b'', b'', b'', '530f8afbc74536b9a963b4f1c4cb738b'),
    (bytes(32), bytes(12), b'', bytes(16), bytes.fromhex('cea7403d4d606b6e074ec5d3baf39d18'), 'd0d1c8a799996bf0265b98b5d48ab919'),
    (K4 + K4, IV4, A4, P4, bytes.fromhex('522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662'), '76fc6ece0f4e1768cddf8853bb2d551b'),
]
for k, iv, aad, p, c, tag in VECTORS:
    rc, rt = gcm(k, iv, aad, p)
    check(f'reference: GCM vector of a key of {len(k)} bytes, {len(p)} bytes', rc == c and rt.hex() == tag)

rnd = random.Random(int(os.environ.get('AES_SEED', '20261220')))
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))

# blocks: the vectors, random keys of each length
blocks = [(bytes(range(16)), bytes.fromhex('00112233445566778899aabbccddeeff')),
          (bytes(range(24)), bytes.fromhex('00112233445566778899aabbccddeeff')),
          (bytes(range(32)), bytes.fromhex('00112233445566778899aabbccddeeff'))]
blocks += [(rb(n), rb(16)) for n in (16, 24, 32) for _ in range(20)]
blocks += [(bytes(n), bytes(16)) for n in (16, 24, 32)] + [(b'\xff' * n, b'\xff' * 16) for n in (16, 24, 32)]
out = run([f'block {h(k)} {h(p)}' for k, p in blocks])
for i, (k, p) in enumerate(blocks):
    check(f'block {i} with a key of {len(k)} bytes', i < len(out) and out[i] == encrypt_block(k, p).hex(), out[i] if i < len(out) else '')
check('FIPS 197 C.1', out[0] == '69c4e0d86a7b0430d8cdb78070b4c55a')
check('FIPS 197 C.2', out[1] == 'dda97ca4864cdfe06eaf70a0ec0d7191')
check('FIPS 197 C.3', out[2] == '8ea2b7ca516745bfeafc49904b496089')

# the openssl command, where it is there: ECB and CTR of the same keys
tool = shutil.which('openssl')
if tool:
    for n in (16, 32):
        k = rb(n)
        data = rb(64)
        e = subprocess.run([tool, 'enc', f'-aes-{n * 8}-ecb', '-K', k.hex(), '-nopad'], input=data, capture_output=True).stdout
        got = run([f'block {h(k)} {h(data[i:i + 16])}' for i in range(0, 64, 16)])
        check(f'ECB of openssl, a key of {n} bytes', ''.join(got) == e.hex())
        iv = rb(12)
        data = rb(1000)
        e = subprocess.run([tool, 'enc', f'-aes-{n * 8}-ctr', '-K', k.hex(), '-iv', (iv + b'\0\0\0\2').hex()], input=data, capture_output=True).stdout
        got = run([f'seal {h(k)} {h(iv)} - {h(data)}'])
        check(f'CTR of openssl in GCM, a key of {n} bytes', len(got) == 2 and got[0] == e.hex())

# GCM: the vectors, then random ones of many lengths
cases = [(k, iv, aad, p) for k, iv, aad, p, c, t in VECTORS]
lengths = list(range(0, 70)) + [127, 128, 129, 255, 256, 257, 1000, 4096, 16383, 16384, 16385]
for n in lengths:
    cases.append((rb(rnd.choice((16, 24, 32))), rb(12), rb(rnd.randrange(0, 40)), rb(n)))
for n in (0, 1, 15, 16, 17, 31, 32, 33, 64, 65, 200):
    cases.append((rb(16), rb(12), rb(n), rb(rnd.randrange(0, 50))))
out = run([f'seal {h(k)} {h(iv)} {h(aad)} {h(p)}' for k, iv, aad, p in cases])
sealed = []
for i, (k, iv, aad, p) in enumerate(cases):
    c, t = gcm(k, iv, aad, p)
    got = out[2 * i:2 * i + 2]
    ok = got == [c.hex(), t.hex()]
    check(f'seal: key {len(k)}, aad {len(aad)}, text {len(p)}', ok, str(got)[:200])
    sealed.append((k, iv, aad, p, c, t))
for k, iv, aad, p, c, tag in VECTORS:
    i = [x[:4] for x in sealed].index((k, iv, aad, p))
    check(f'the vector of {len(k)} bytes, {len(p)} bytes', sealed[i][4] == c and sealed[i][5].hex() == tag)

# open: right ones, and ones that were changed
opens, want = [], []
for k, iv, aad, p, c, t in sealed:
    opens.append(f'open {h(k)} {h(iv)} {h(aad)} {h(c)} {h(t)}')
    want.append(p.hex())
    changed = []
    bad = bytearray(t)
    bad[rnd.randrange(16)] ^= 1 << rnd.randrange(8)
    changed.append((iv, aad, c, bytes(bad)))
    if c:
        bad = bytearray(c)
        bad[rnd.randrange(len(c))] ^= 1 << rnd.randrange(8)
        changed.append((iv, aad, bytes(bad), t))
    if aad:
        bad = bytearray(aad)
        bad[rnd.randrange(len(aad))] ^= 1 << rnd.randrange(8)
        changed.append((iv, bytes(bad), c, t))
        changed.append((iv, aad[:-1], c, t))
    bad = bytearray(iv)
    bad[rnd.randrange(12)] ^= 1 << rnd.randrange(8)
    changed.append((bytes(bad), aad, c, t))
    for iv2, aad2, c2, t2 in changed:
        opens.append(f'open {h(k)} {h(iv2)} {h(aad2)} {h(c2)} {h(t2)}')
        want.append('fail')
out = run(opens)
check('as many answers to open', len(out) == len(want), f'{len(out)} {len(want)}')
for i, (a, b) in enumerate(zip(out, want)):
    check(f'open {i}', a == b, f'{a[:60]} {b[:60]}')

if fails:
    print(f'{fails} of {count} checks of lib/aes.al failed')
    sys.exit(1)
print(f'aes: {count} checks passed')
