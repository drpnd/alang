#!/usr/bin/env python3
"""Check lib/p256.al: the tests of RFC 6979 (A.2.5, P-256 with SHA-256),
and keys, signatures and ECDH of random secrets against p256_ref.py,
which also judges changed signatures, digests and keys.

    p256_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, os, struct, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import p256_ref as ref

commands, want = [], []


def ask(command, answer):
    commands.append(command)
    want.append(answer)


d = bytes.fromhex('c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721')
pk = bytes.fromhex('0460fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6'
                   '7903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299')
rfc = {
    b'sample': 'efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716'
               'f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8',
    b'test': 'f1abb023518351cd71d881567b1ea663ed3efcf6c5132b354f28d3b0b7d38367'
             '019f4113742a2b14bd25926b49c649155f267e60d3814b4c0cc84250e46f0083',
}
if ref.public(d) != pk:
    sys.exit('FAIL p256: p256_ref.py does not give the key of RFC 6979')
ask(f'public {d.hex()}', pk.hex())
for m, sig in rfc.items():
    h = hashlib.sha256(m).digest()
    if ref.sign(d, h).hex() != sig:
        sys.exit('FAIL p256: p256_ref.py does not give the signatures of RFC 6979')
    ask(f'sign {d.hex()} {h.hex()}', sig)
    ask(f'verify {pk.hex()} {h.hex()} {sig}', '1')

digest = lambda i: hashlib.sha256(struct.pack('<Q', i)).digest()
for i in range(16):
    d = digest(3 * i)
    if i == 0:
        d = (ref.n - 1).to_bytes(32, 'big')      # the largest key
    if i == 1:
        d = (1).to_bytes(32, 'big')
    h = digest(3 * i + 1)
    if i == 2:
        h = b'\xff' * 32                         # a digest above n
    pk, sig = ref.public(d), ref.sign(d, h)
    ask(f'public {d.hex()}', pk.hex())
    ask(f'sign {d.hex()} {h.hex()}', sig.hex())
    ask(f'verify {pk.hex()} {h.hex()} {sig.hex()}', '1')
    bad = bytearray(sig)
    bad[(i * 7) % 64] ^= 1 << (i % 8)
    ask(f'verify {pk.hex()} {h.hex()} {bytes(bad).hex()}', '1' if ref.verify(pk, h, bytes(bad)) else '0')
    h2 = bytearray(h)
    h2[i % 32] ^= 1
    ask(f'verify {pk.hex()} {bytes(h2).hex()} {sig.hex()}', '0')
    pk2 = bytearray(pk)
    pk2[1 + i % 64] ^= 1 << (i % 8)
    ask(f'verify {bytes(pk2).hex()} {h.hex()} {sig.hex()}', '1' if ref.verify(bytes(pk2), h, sig) else '0')
    # r or s 0, or n
    for r_, s_ in ((0, 1), (1, 0), (ref.n, 1), (1, ref.n)):
        z = r_.to_bytes(32, 'big') + s_.to_bytes(32, 'big')
        ask(f'verify {pk.hex()} {h.hex()} {z.hex()}', '0')

# ECDH: the x of [d] Q, and 0 for a key that is no point
for i in range(8):
    d, e = digest(100 + i), digest(200 + i)
    q = ref.public(e)
    x = ref.mul(int.from_bytes(d, 'big'), (int.from_bytes(q[1:33], 'big'), int.from_bytes(q[33:], 'big')))[0]
    ask(f'ecdh {d.hex()} {q.hex()}', x.to_bytes(32, 'big').hex())
    bad = bytearray(q)
    bad[64] ^= 1
    ask(f'ecdh {d.hex()} {bytes(bad).hex()}', '0')

cmd = sys.argv[1:]
got = subprocess.run(cmd, input='\n'.join(commands) + '\n', capture_output=True, text=True).stdout.split('\n')[:-1]
if got != want:
    bad = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
    print(f'FAIL p256: line {bad} is wrong ({len(got)} lines, {len(want)} wanted): {commands[bad][:80] if bad < len(commands) else ""}')
    print(f'  got  {got[bad] if bad < len(got) else None}\n  want {want[bad] if bad < len(want) else None}')
    sys.exit(1)
print(f'p256: {len(want)} checks passed')
