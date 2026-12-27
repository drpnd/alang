#!/usr/bin/env python3
"""Check lib/bigint.al, lib/rsa.al and lib/p384.al: powers modulo numbers
of many sizes against Python's pow; signatures of RSA (PKCS #1 v1.5 and
PSS, SHA-256, SHA-384 and SHA-512, keys of 2048, 3072 and 4096 bits) and of
ECDSA on P-384 that the openssl command made, and the same signatures,
digests and keys changed, which must fail.

    pubkey_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, os, random, shutil, subprocess, sys, tempfile
import atexit

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'
rnd = random.Random(int(os.environ.get('PUBKEY_SEED', '14')))
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL pubkey: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[:-1]


def der(b, at=0):
    """(tag, start of the value, its end) of the DER element at at."""
    tag, n = b[at], b[at + 1]
    at += 2
    if n & 0x80:
        k = n & 0x7f
        n = int.from_bytes(b[at:at + k], 'big')
        at += k
    return tag, at, at + n


def items(b, start, end):
    out = []
    while start < end:
        t, s, e = der(b, start)
        out.append((t, s, e))
        start = e
    return out


# powers modulo odd numbers of 1 to 130 digits
asks, want = [], []
for bits in (32, 33, 64, 65, 127, 256, 384, 521, 1024, 2048, 3072, 4096):
    for _ in range(3):
        m = rnd.getrandbits(bits) | (1 << (bits - 1)) | 1
        x = rnd.randrange(m)
        e = rnd.choice([3, 65537, rnd.getrandbits(64) | 1, rnd.getrandbits(bits)])
        nb = (bits + 7) // 8
        asks.append(f'modexp {h(m.to_bytes(nb, "big"))} {h(x.to_bytes(nb, "big"))} {h(e.to_bytes((e.bit_length() + 7) // 8 or 1, "big"))}')
        want.append(pow(x, e, m).to_bytes(nb, 'big').hex())
out = run(asks)
for i, (a, w) in enumerate(zip(asks, want)):
    check(f'modexp {i}', i < len(out) and out[i] == w, a[:60])

tool = shutil.which('openssl')
if not tool:
    print('pubkey: no openssl command, the signatures left out')
else:
    work = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, work, ignore_errors=True)
    asks, want, names = [], [], []

    def ask(line, answer, name):
        asks.append(line)
        want.append(answer)
        names.append(name)

    def ossl(*args, data=None):
        return subprocess.run([tool, *args], input=data, capture_output=True, check=True).stdout

    for bits in (2048, 3072, 4096):
        key = os.path.join(work, f'rsa{bits}.pem')
        ossl('genpkey', '-algorithm', 'RSA', '-pkeyopt', f'rsa_keygen_bits:{bits}', '-out', key)
        spki = ossl('pkey', '-in', key, '-pubout', '-outform', 'DER')
        t, s, e = der(spki)
        alg, bit = items(spki, s, e)
        rsakey = spki[bit[1] + 1:bit[2]]
        t, s, e = der(rsakey)
        (tn, sn, en), (te, se, ee) = items(rsakey, s, e)
        n, ex = rsakey[sn:en], rsakey[se:ee]
        for hb in (256, 384, 512):
            msg = rb(100)
            dg = hashlib.new(f'sha{hb}', msg).digest()
            sig = ossl('pkeyutl', '-sign', '-inkey', key, '-pkeyopt', f'digest:sha{hb}', '-in', '/dev/stdin', data=dg)
            ask(f'pkcs1 {hb} {h(n)} {h(ex)} {h(dg)} {h(sig)}', '1', f'PKCS #1 v1.5, RSA-{bits}, SHA-{hb}')
            bad = bytearray(sig)
            bad[rnd.randrange(len(bad))] ^= 1 << rnd.randrange(8)
            ask(f'pkcs1 {hb} {h(n)} {h(ex)} {h(dg)} {h(bytes(bad))}', '0', f'PKCS #1 v1.5, a changed signature, RSA-{bits}, SHA-{hb}')
            bad = bytearray(dg)
            bad[0] ^= 1
            ask(f'pkcs1 {hb} {h(n)} {h(ex)} {h(bytes(bad))} {h(sig)}', '0', f'PKCS #1 v1.5, another digest, RSA-{bits}, SHA-{hb}')
            other = 256 if hb != 256 else 384
            odg = hashlib.new(f'sha{other}', msg).digest()
            ask(f'pkcs1 {other} {h(n)} {h(ex)} {h(odg)} {h(sig)}', '0', f'PKCS #1 v1.5, another hash, RSA-{bits}')
            for salt in (hb // 8, 0, 20):
                sig = ossl('pkeyutl', '-sign', '-inkey', key, '-pkeyopt', f'digest:sha{hb}', '-pkeyopt', 'rsa_padding_mode:pss',
                           '-pkeyopt', f'rsa_pss_saltlen:{salt}', '-in', '/dev/stdin', data=dg)
                ask(f'pss {hb} {salt} {h(n)} {h(ex)} {h(dg)} {h(sig)}', '1', f'PSS, RSA-{bits}, SHA-{hb}, salt {salt}')
                ask(f'pss {hb} -1 {h(n)} {h(ex)} {h(dg)} {h(sig)}', '1', f'PSS with any salt, RSA-{bits}, SHA-{hb}, salt {salt}')
                ask(f'pss {hb} {salt + 1} {h(n)} {h(ex)} {h(dg)} {h(sig)}', '0', f'PSS, the salt of another length, RSA-{bits}')
                bad = bytearray(sig)
                bad[rnd.randrange(len(bad))] ^= 1 << rnd.randrange(8)
                ask(f'pss {hb} {salt} {h(n)} {h(ex)} {h(dg)} {h(bytes(bad))}', '0', f'PSS, a changed signature, RSA-{bits}')
                bad = bytearray(dg)
                bad[-1] ^= 0x80
                ask(f'pss {hb} {salt} {h(n)} {h(ex)} {h(bytes(bad))} {h(sig)}', '0', f'PSS, another digest, RSA-{bits}')
            # a PKCS #1 signature is no PSS one, and the other way
            sig = ossl('pkeyutl', '-sign', '-inkey', key, '-pkeyopt', f'digest:sha{hb}', '-in', '/dev/stdin', data=dg)
            ask(f'pss {hb} -1 {h(n)} {h(ex)} {h(dg)} {h(sig)}', '0', f'a PKCS #1 signature as PSS, RSA-{bits}')
        # a signature as long as the key, but above it, and one byte short
        k = len(n.lstrip(bytes(1)))
        ask(f'pkcs1 256 {h(n)} {h(ex)} {h(bytes(32))} {h(bytes([255]) * k)}', '0', f'a signature above n, RSA-{bits}')
        ask(f'pkcs1 256 {h(n)} {h(ex)} {h(bytes(32))} {h(bytes(k - 1))}', '0', f'a short signature, RSA-{bits}')

    # ECDSA on P-384
    key = os.path.join(work, 'p384.pem')
    ossl('genpkey', '-algorithm', 'EC', '-pkeyopt', 'ec_paramgen_curve:P-384', '-out', key)
    spki = ossl('pkey', '-in', key, '-pubout', '-outform', 'DER')
    t, s, e = der(spki)
    alg, bit = items(spki, s, e)
    pk = spki[bit[1] + 1:bit[2]]
    for hb in (256, 384, 512):
        for _ in range(4):
            msg = rb(64)
            dg = hashlib.new(f'sha{hb}', msg).digest()
            dsig = ossl('pkeyutl', '-sign', '-inkey', key, '-in', '/dev/stdin', data=dg)
            t, s, e = der(dsig)
            (tr, sr, er), (ts, ss, es) = items(dsig, s, e)
            rr = int.from_bytes(dsig[sr:er], 'big').to_bytes(48, 'big')
            sv = int.from_bytes(dsig[ss:es], 'big').to_bytes(48, 'big')
            sig = rr + sv
            ask(f'p384 {h(pk)} {h(dg)} {h(sig)}', '1', f'P-384, SHA-{hb}')
            bad = bytearray(sig)
            bad[rnd.randrange(96)] ^= 1 << rnd.randrange(8)
            ask(f'p384 {h(pk)} {h(dg)} {h(bytes(bad))}', '0', f'P-384, a changed signature, SHA-{hb}')
            bad = bytearray(dg)
            bad[rnd.randrange(min(48, len(dg)))] ^= 1
            ask(f'p384 {h(pk)} {h(bytes(bad))} {h(sig)}', '0', f'P-384, another digest, SHA-{hb}')
            bad = bytearray(pk)
            bad[1 + rnd.randrange(96)] ^= 1
            ask(f'p384 {h(bytes(bad))} {h(dg)} {h(sig)}', '0', f'P-384, a key that is no point')
    n384 = 0xffffffffffffffffffffffffffffffffffffffffffffffffc7634d81f4372ddf581a0db248b0a77aecec196accc52973
    ask(f'p384 {h(pk)} {h(dg)} {h(bytes(96))}', '0', 'P-384, r = s = 0')
    ask(f'p384 {h(pk)} {h(dg)} {h(n384.to_bytes(48, "big") + sig[48:])}', '0', 'P-384, r = n')
    ask(f'p384 {h(pk[:-1])} {h(dg)} {h(sig)}', '0', 'P-384, a short key')
    out = run(asks)
    check('as many answers', len(out) == len(want), f'{len(out)} {len(want)}')
    for i, (a, w, name) in enumerate(zip(out, want, names)):
        check(name, a == w, f'{a!r} {w!r}')

if fails:
    print(f'{fails} of {count} checks of lib/bigint.al, lib/rsa.al and lib/p384.al failed')
    sys.exit(1)
print(f'pubkey: {count} checks passed')
