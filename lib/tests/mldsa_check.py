#!/usr/bin/env python3
"""Check lib/mldsa.al (ML-DSA-65, FIPS 204) against the ML-DSA of the
openssl command (3.5 or later), where it is there: the keys of seeds, the
deterministic signatures, and each one's signatures verified by the
other; and everywhere: answers of the keys and signatures of fixed seeds
that OpenSSL 3.6 gave, signatures with random rnd that verify, and changed
signatures, messages, contexts and hints that do not.

    mldsa_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, os, shutil, struct, subprocess, sys, tempfile

cmd = sys.argv[1:]
digest = lambda i: hashlib.sha256(struct.pack('<Q', i)).digest()
h = lambda b: b.hex() if b else '-'
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL mldsa: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[:-1]


# known answers (OpenSSL 3.6.5): the SHA-256 of the public key of seed
# 00 01 .. 1f, and of its deterministic signature of "hello" with no
# context
seed0 = bytes(range(32))
known_pk = 'd666806e11cee19a7c989f7445f90dd419cf4d2d51db8c0fdb4c0f0a542238c9'
known_sig = '1494cfed0b3c18c0b8534b86460e06cec9ae1b8f0ced906dc8b140241a1ac738'

tool = shutil.which('openssl')
ossl = False
if tool:
    algs = subprocess.run([tool, 'list', '-signature-algorithms'], capture_output=True, text=True).stdout
    ossl = 'ML-DSA-65' in algs
work = tempfile.mkdtemp()


def ossl_key(seed):
    path = os.path.join(work, seed.hex()[:16] + '.pem')
    subprocess.run([tool, 'genpkey', '-algorithm', 'ML-DSA-65', '-pkeyopt', f'hexseed:{seed.hex()}', '-out', path], check=True, capture_output=True)
    der = subprocess.run([tool, 'pkey', '-in', path, '-pubout', '-outform', 'DER'], check=True, capture_output=True).stdout
    return path, der[-1952:]


def ossl_sign(key, msg, ctx, det):
    m = os.path.join(work, 'msg')
    open(m, 'wb').write(msg)
    args = [tool, 'pkeyutl', '-sign', '-rawin', '-in', m, '-inkey', key]
    if det:
        args += ['-pkeyopt', 'deterministic:1']
    if ctx:
        args += ['-pkeyopt', f'context-string:{ctx.decode()}']
    return subprocess.run(args, check=True, capture_output=True).stdout


def ossl_verify(key, msg, ctx, sig):
    m, s = os.path.join(work, 'msg'), os.path.join(work, 'sig')
    open(m, 'wb').write(msg)
    open(s, 'wb').write(sig)
    args = [tool, 'pkeyutl', '-verify', '-rawin', '-in', m, '-inkey', key, '-sigfile', s]
    if ctx:
        args += ['-pkeyopt', f'context-string:{ctx.decode()}']
    return subprocess.run(args, capture_output=True).returncode == 0


seeds = [seed0] + [digest(10 + i) for i in range(5)]
msgs = [b'hello', b'', bytes(range(256)) * 3, b'TLS 1.3, server CertificateVerify']
out = run([f'keys {h(s)}' for s in seeds])
pks = [bytes.fromhex(out[2 * i]) for i in range(len(seeds))]
check('the public key of seed 00..1f', hashlib.sha256(pks[0]).hexdigest() == known_pk)
sig0 = run([f'sign {h(seed0)} {h(b"hello")} - {h(bytes(32))}'])[0]
check('the deterministic signature of "hello" with seed 00..1f', hashlib.sha256(bytes.fromhex(sig0)).hexdigest() == known_sig)
if ossl:
    for i, s in enumerate(seeds):
        key, pub = ossl_key(s)
        check(f'the public key of seed {i}', pks[i] == pub)
# deterministic signatures; random ones that verify, and changed ones that do not
lines, cases = [], []
for i, s in enumerate(seeds[:4]):
    for j, m in enumerate(msgs):
        ctx = b'' if j % 2 == 0 else b'ctx' * (j + i)
        lines.append(f'sign {h(s)} {h(m)} {h(ctx)} {h(bytes(32))}')
        lines.append(f'sign {h(s)} {h(m)} {h(ctx)} {h(digest(100 * i + j))}')
        cases.append((i, s, m, ctx))
out = run(lines)
sigs = []
for k, (i, s, m, ctx) in enumerate(cases):
    det, rnd = bytes.fromhex(out[2 * k]), bytes.fromhex(out[2 * k + 1])
    check(f'a signature has 3309 bytes ({i}, {k})', len(det) == 3309 and len(rnd) == 3309)
    check(f'rnd changes the signature ({i}, {k})', det != rnd)
    sigs.append((pks[i], m, ctx, det, rnd))
    # (the openssl command signs no empty message)
    if ossl and m:
        key, pub = ossl_key(s)
        check(f'the deterministic signature is that of OpenSSL ({i}, {k})', det == ossl_sign(key, m, ctx, True))
        check(f'OpenSSL verifies the hedged signature ({i}, {k})', ossl_verify(key, m, ctx, rnd))
        theirs = ossl_sign(key, m, ctx, False)
        sigs.append((pks[i], m, ctx, theirs, theirs))
lines, want = [], []
for pk, m, ctx, det, rnd in sigs:
    lines += [f'verify {h(pk)} {h(m)} {h(ctx)} {h(det)}', f'verify {h(pk)} {h(m)} {h(ctx)} {h(rnd)}']
    want += ['1', '1']
    bad = bytearray(rnd)
    bad[len(lines) * 37 % 3309] ^= 4
    lines.append(f'verify {h(pk)} {h(m)} {h(ctx)} {h(bytes(bad))}')
    want.append('0')
    lines.append(f'verify {h(pk)} {h(m + b"!")} {h(ctx)} {h(rnd)}')
    want.append('0')
    lines.append(f'verify {h(pk)} {h(m)} {h(ctx + b"x")} {h(rnd)}')
    want.append('0')
    # hints out of order, and a count past omega
    bad = bytearray(rnd)
    bad[48 + 3200 + 55] = 56
    lines.append(f'verify {h(pk)} {h(m)} {h(ctx)} {h(bytes(bad))}')
    want.append('0')
got = run(lines)
for k, (g, w) in enumerate(zip(got, want)):
    check(f'verify line {k}', g == w, f'got {g}, want {w}')
check('as many answers as questions', len(got) == len(want))
shutil.rmtree(work, ignore_errors=True)
if fails:
    print(f'{fails} of {count} checks of lib/mldsa.al failed')
    sys.exit(1)
print(f'mldsa: {count} checks passed' + ('' if ossl else ' (no openssl with ML-DSA: without its answers)'))
