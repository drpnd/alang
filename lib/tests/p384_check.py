#!/usr/bin/env python3
"""Check the keys and signatures of lib/p384.al: the tests of RFC 6979
(A.2.6, P-384 with SHA-384), and keys and signatures of random secrets
against p384_ref.py, which also judges changed signatures, digests and
keys; keys that are not from 1 to n - 1 are refused.

    p384_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, os, struct, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import p384_ref as ref

commands, want = [], []


def ask(command, answer):
    commands.append(command)
    want.append(answer)


d = bytes.fromhex('6b9d3dad2e1b8c1c05b19875b6659f4de23c3b667bf297ba9aa47740787137d8'
                  '96d5724e4c70a825f872c9ea60d2edf5')
pk = bytes.fromhex('04ec3a4e415b4e19a4568618029f427fa5da9a8bc4ae92e02e06aae5286b300c64'
                   'def8f0ea9055866064a254515480bc138015d9b72d7d57244ea8ef9ac0c621896708'
                   'a59367f9dfb9f54ca84b3f1c9db1288b231c3ae0d4fe7344fd2533264720')
rfc = {
    b'sample': '94edbb92a5ecb8aad4736e56c691916b3f88140666ce9fa73d64c4ea95ad133c'
               '81a648152e44acf96e36dd1e80fabe46'
               '99ef4aeb15f178cea1fe40db2603138f130e740a19624526203b6351d0a3a94f'
               'a329c145786e679e7b82c71a38628ac8',
    b'test': '8203b63d3c853e8d77227fb377bcf7b7b772e97892a80f36ab775d509d7a5feb'
             '0542a7f0812998da8f1dd3ca3cf023db'
             'ddd0760448d42d8a43af45af836fce4de8be06b485e9b61b827c2f13173923e0'
             '6a739f040649a667bf3b828246baa5a5',
}
if ref.public(d) != pk:
    sys.exit('FAIL p384: p384_ref.py does not give the key of RFC 6979')
ask(f'public {d.hex()}', pk.hex())
for m, sig in rfc.items():
    h = hashlib.sha384(m).digest()
    if ref.sign(d, h).hex() != sig:
        sys.exit('FAIL p384: p384_ref.py does not give the signatures of RFC 6979')
    ask(f'sign {d.hex()} {h.hex()}', sig)
    ask(f'verify {pk.hex()} {h.hex()} {sig}', '1')

digest = lambda i: hashlib.sha384(struct.pack('<Q', i)).digest()
for i in range(16):
    d = digest(3 * i)
    if i == 0:
        d = (ref.n - 1).to_bytes(48, 'big')      # the largest key
    if i == 1:
        d = (1).to_bytes(48, 'big')
    if i == 3:
        d = (2**192 + 1).to_bytes(48, 'big')     # a key with many 0 bits
    h = digest(3 * i + 1)
    if i == 2:
        h = b'\xff' * 48                         # a digest above n
    if i == 4:
        h = bytes(48)
    pk, sig = ref.public(d), ref.sign(d, h)
    ask(f'public {d.hex()}', pk.hex())
    ask(f'sign {d.hex()} {h.hex()}', sig.hex())
    ask(f'verify {pk.hex()} {h.hex()} {sig.hex()}', '1')
    bad = bytearray(sig)
    bad[(i * 7) % 96] ^= 1 << (i % 8)
    ask(f'verify {pk.hex()} {h.hex()} {bytes(bad).hex()}', '1' if ref.verify(pk, h, bytes(bad)) else '0')
    h2 = bytearray(h)
    h2[i % 48] ^= 1
    ask(f'verify {pk.hex()} {bytes(h2).hex()} {sig.hex()}', '0')

# keys that are not from 1 to n - 1, and slices of other lengths
h = digest(1000)
for bad in (bytes(48), ref.n.to_bytes(48, 'big'), (ref.n + 1).to_bytes(48, 'big'), b'\xff' * 48):
    ask(f'public {bad.hex()}', '-1')
    ask(f'sign {bad.hex()} {h.hex()}', '-1')
ask(f'public {digest(5)[:47].hex()}', '-1')
ask(f'sign {digest(5).hex()} {h[:32].hex()}', '-1')

cmd = sys.argv[1:]
got = subprocess.run(cmd, input='\n'.join(commands) + '\n', capture_output=True, text=True).stdout.split('\n')[:-1]
if got != want:
    bad = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
    print(f'FAIL p384: line {bad} is wrong ({len(got)} lines, {len(want)} wanted): {commands[bad][:80] if bad < len(commands) else ""}')
    print(f'  got  {got[bad] if bad < len(got) else None}\n  want {want[bad] if bad < len(want) else None}')
    sys.exit(1)
print(f'p384: {len(want)} checks passed')
