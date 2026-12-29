#!/usr/bin/env python3
"""Check lib/sha512.al and lib/ed25519.al: SHA-512, SHA-384 and
HMAC-SHA384 against hashlib and hmac, Ed25519
against the tests 1 to 3 of RFC 8032 and ed25519_ref.py (RFC 8032, section
6): keys and signatures made in alang are those of the reference, and both
refuse the same changed signatures, keys and messages.

    ed25519_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, hmac, os, struct, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ed25519_ref as ref

h = lambda b: b.hex() if b else '-'
digest = lambda i: hashlib.sha256(struct.pack('<Q', i)).digest()
data = bytes((i * 7 + i // 3) & 255 for i in range(5000))
commands, want = [], []


def ask(command, answer):
    commands.append(command)
    want.append(answer)


for n in (0, 1, 3, 111, 112, 127, 128, 129, 239, 240, 1000, 5000):
    ask(f'sha512 {h(data[:n])}', hashlib.sha512(data[:n]).hexdigest())
    ask(f'sha384 {h(data[:n])}', hashlib.sha384(data[:n]).hexdigest())
for kn in (0, 1, 48, 127, 128, 129, 300):
    for n in (0, 5, 200):
        ask(f'hmac384 {h(data[1000:1000 + kn])} {h(data[:n])}', hmac.new(data[1000:1000 + kn], data[:n], 'sha384').hexdigest())

rfc = [
    ('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60', '',
     'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
     'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b'),
    ('4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb', '72',
     '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c',
     '92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00'),
    ('c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7', 'af82',
     'fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025',
     '6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a'),
]
for secret, m, pk, sig in rfc:
    s, mb = bytes.fromhex(secret), bytes.fromhex(m)
    if ref.public(s).hex() != pk or ref.sign(s, mb).hex() != sig:
        sys.exit('FAIL ed25519: ed25519_ref.py does not give the vectors of RFC 8032')
    ask(f'public {secret}', pk)
    ask(f'sign {secret} {m or "-"}', sig)
    ask(f'verify {pk} {m or "-"} {sig}', '1')

L = ref.L
for i in range(24):
    s = digest(2 * i)
    m = data[:(i * 37) % 300]
    pk, sig = ref.public(s), ref.sign(s, m)
    ask(f'public {h(s)}', pk.hex())
    ask(f'sign {h(s)} {h(m)}', sig.hex())
    ask(f'verify {h(pk)} {h(m)} {h(sig)}', '1')
    # a bit of the signature, the message and the key changed
    bad = bytearray(sig)
    bad[(i * 5) % 64] ^= 1 << (i % 8)
    ask(f'verify {h(pk)} {h(m)} {h(bytes(bad))}', '1' if ref.verify(pk, m, bytes(bad)) else '0')
    if m:
        m2 = bytearray(m)
        m2[i % len(m)] ^= 1
        ask(f'verify {h(pk)} {h(bytes(m2))} {h(sig)}', '0')
    pk2 = bytearray(pk)
    pk2[i % 32] ^= 1 << (i % 7)
    ask(f'verify {h(bytes(pk2))} {h(m)} {h(sig)}', '1' if ref.verify(bytes(pk2), m, sig) else '0')
    # S + L is the same point but no signature
    big = int.from_bytes(sig[32:], 'little') + L
    if big < 2**256:
        ask(f'verify {h(pk)} {h(m)} {h(sig[:32] + big.to_bytes(32, "little"))}', '0')
    # a label in front of the message
    a = b'app/statement/' + bytes([48 + i % 10])
    sig2 = ref.sign(s, a + m)
    ask(f'sign2 {h(s)} {h(a)} {h(m)}', sig2.hex())
    # the signature that gives its public key: the same signature, and the
    # key of ed25519_public
    ask(f'signpk {h(s)} {h(a)} {h(m)}', sig2.hex() + pk.hex())
    ask(f'verify2 {h(pk)} {h(a)} {h(m)} {h(sig2)}', '1')
    ask(f'verify {h(pk)} {h(a + m)} {h(sig2)}', '1')
    ask(f'verify2 {h(pk)} {h(a[:-1])} {h(m)} {h(sig2)}', '0')
# a key whose y is not below p, and one that is no point
ask(f'verify {"ff" * 31 + "7f"} - {"00" * 64}', '0')
ask(f'verify {"02" + "00" * 31} - {rfc[0][3]}', '1' if ref.verify(bytes.fromhex('02' + '00' * 31), b'', bytes.fromhex(rfc[0][3])) else '0')

cmd = sys.argv[1:]
got = subprocess.run(cmd, input='\n'.join(commands) + '\n', capture_output=True, text=True).stdout.split('\n')[:-1]
if got != want:
    bad = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
    print(f'FAIL ed25519: line {bad} is wrong ({len(got)} lines, {len(want)} wanted): {commands[bad] if bad < len(commands) else ""}')
    print(f'  got  {got[bad] if bad < len(got) else None}\n  want {want[bad] if bad < len(want) else None}')
    sys.exit(1)
print(f'ed25519: {len(want)} checks passed')
