#!/usr/bin/env python3
"""Check lib/sha256.al against hashlib and hmac: SHA-256 at once and in
pieces, HMAC-SHA256 and HKDF-SHA256 (with the tests of RFC 5869):
sha256_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, hmac, subprocess, sys

data = bytes((i * 7 + i // 3) & 255 for i in range(100000))


def hkdf(salt, ikm, info, n):
    prk = hmac.new(salt or bytes(32), ikm, hashlib.sha256).digest()
    out, t, i = b'', b'', 1
    while len(out) < n:
        t = hmac.new(prk, t + info + bytes([i]), hashlib.sha256).digest()
        out += t
        i += 1
    return out[:n]


def line(b):
    return b.hex() if b else '-'


want = [hashlib.sha256(data[:k]).hexdigest() for k in (*range(300), len(data))]
for n in (0, 1, 55, 56, 63, 64, 65, 127, 128, 1000, 5000):
    want += [hashlib.sha256(data[:n]).hexdigest()] * 6
for k in (0, 1, 32, 63, 64, 65, 131, 200):
    for m in (0, 1, 64, 1000):
        want.append(hmac.new(data[100:100 + k], data[300:300 + m], hashlib.sha256).hexdigest())
count = lambda a, n: bytes(range(a, a + n))
rfc = [
    (count(0, 13), b'\x0b' * 22, count(240, 10), 42,
     '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865'),
    (count(96, 80), count(0, 80), count(176, 80), 82,
     'b11e398dc80327a1c8e7f78c596a49344f012eda2d4efad8a050cc4c19afa97c59045a99cac7827271cb41c65e590e09da3275600c2f09b8367793a9aca3db71cc30c58179ec3e87c14c01d5c1f3434f1d87'),
    (b'', b'\x0b' * 22, b'', 42,
     '8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8'),
]
for salt, ikm, info, n, okm in rfc:
    if hkdf(salt, ikm, info, n).hex() != okm:
        sys.exit('FAIL sha256: the HKDF of this check is not that of RFC 5869')
    want.append(okm)
for n in (0, 1, 32, 33, 8160):
    want.append(line(hkdf(data[0:5], data[5:69], data[69:80], n)))
want.append('-1')

cmd = sys.argv[1:]
got = subprocess.run(cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout.split()
if got != want:
    bad = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
    print(f'FAIL sha256: line {bad} is wrong ({len(got)} lines, {len(want)} wanted)')
    sys.exit(1)
print(f'sha256: {len(want)} digests and codes passed')
