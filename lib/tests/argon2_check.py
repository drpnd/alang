#!/usr/bin/env python3
"""Check lib/argon2.al (Argon2id of RFC 9106): the vector of section 5.3;
a second implementation in Python on hashlib.blake2b (argon2_ref.py) over
many sets: 1 to 4 lanes and more, 1 to 4 passes, tags of 4 to 200 bytes,
memories that are no multiple of 4 p KiB, with and without a secret and
associated data, passwords of 0 to 300 bytes; where the openssl command
has Argon2 (3.2 and later), larger memories against it (64 MiB with 3
passes natively); parameters outside the bounds; and that work is wiped
and nothing is written behind it.

    argon2_check.py PROGRAM [ARGUMENTS OF A RUNNER...]

ARGON2_TIMES=1 also prints the times of 64 MiB and 256 MiB."""
import os, random, shutil, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import argon2_ref as ref

cmd = sys.argv[1:]
web = len(cmd) > 1
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL argon2: {name} {more}')


def run(lines, timeout=600):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=timeout)
    return p.stdout.split('\n')[:-1]


def ask_line(taglen, m, t, p, pw, salt, secret, ad, short=0):
    return f'argon2 {taglen} {m} {t} {p} {h(pw)} {h(salt)} {h(secret)} {h(ad)} {short}'


# RFC 9106, section 5.3
RFC = (32, 32, 3, 4, bytes([1]) * 32, bytes([2]) * 16, bytes([3]) * 8, bytes([4]) * 12)
RFC_TAG = '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659'
if ref.argon2id(RFC[4], RFC[5], RFC[6], RFC[7], RFC[1], RFC[2], RFC[3], RFC[0]).hex() != RFC_TAG:
    sys.exit('FAIL argon2: argon2_ref.py does not give the vector of RFC 9106')

rnd = random.Random(9106)
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))
cases = [RFC]
for p in (1, 2, 3, 4):
    for taglen in (4, 32, 64):
        for m in (8 * p, 8 * p + 3, 37 * p + 1, 64 * p, 150):
            if m < 8 * p:
                continue
            t = rnd.choice((1, 2, 3))
            secret = rb(rnd.choice((0, 0, 8, 32)))
            ad = rb(rnd.choice((0, 0, 12, 100)))
            cases.append((taglen, m, t, p, rb(rnd.choice((0, 1, 8, 32, 300))), rb(rnd.choice((8, 16, 64))), secret, ad))
# more lanes, more passes, other lengths of the tag, a memory of 1 MiB
cases += [(32, 8 * 7, 2, 7, b'password', rb(16), b'', b''), (32, 200, 4, 5, b'password', rb(16), b'', b''),
          (65, 64, 2, 2, b'password', rb(16), b'', b''), (5, 64, 1, 1, b'password', rb(8), b'', b''),
          (96, 64, 1, 1, b'password', rb(16), b'k', b'x'), (97, 64, 1, 1, b'', rb(16), b'', b''),
          (200, 64, 1, 2, b'password', rb(16), b'', b''), (32, 1024, 3, 1, b'password', rb(16), b'', b''),
          (32, 1027, 2, 4, b'password', rb(16), rb(16), rb(16)), (32, 600, 1, 3, b'password', rb(16), b'', b''),
          (32, 700, 5, 2, b'password', rb(16), b'', b'')]
out = run([ask_line(*c) for c in cases])
check('as many answers', len(out) == len(cases), f'{len(out)} {len(cases)}')
for c, a in zip(cases, out):
    taglen, m, t, p, pw, salt, secret, ad = c
    w = ref.argon2id(pw, salt, secret, ad, m, t, p, taglen).hex()
    check(f'm {m}, t {t}, p {p}, a tag of {taglen}, a password of {len(pw)}, secret {len(secret)}, ad {len(ad)}', a == w, f'{a[:40]} not {w[:40]}')
check('RFC 9106, section 5.3, as written there', out[0] == RFC_TAG, out[0])

# the size of work, and parameters outside the bounds
out = run(['work 32 4', 'work 37 2', 'work 65536 1', 'work 7 1', 'work 31 4', 'work 8 0', 'work 4294967296 1', 'work 4294967295 1',
           ask_line(3, 32, 1, 1, b'p', bytes(8), b'', b''), ask_line(32, 32, 1, 1, b'p', bytes(7), b'', b''),
           ask_line(32, 32, 1, 0, b'p', bytes(8), b'', b''), ask_line(32, 7, 1, 1, b'p', bytes(8), b'', b''),
           ask_line(32, 31, 1, 4, b'p', bytes(8), b'', b''), ask_line(32, 32, 0, 1, b'p', bytes(8), b'', b''),
           ask_line(32, 32, 1, 1, b'p', bytes(8), b'', b'', short=1), ask_line(4, 8, 1, 1, b'', bytes(8), b'', b'')])
check('argon2_work', out[:8] == ['32768', '32768', str(65536 * 1024), '0', '0', '0', '0', str(4294967292 * 1024)], str(out[:8]))
check('a tag below 4 bytes, a salt below 8, p 0, m below 8 p (twice), t 0, work too short',
      out[8:15] == ['-1', '-2', '-3', '-4', '-4', '-5', '-6'], str(out[8:15]))
check('the smallest of everything', out[15] == ref.argon2id(b'', bytes(8), b'', b'', 8, 1, 1, 4).hex(), out[15])

# openssl, where it has Argon2: larger memories
tool = shutil.which('openssl')
if tool and 'ARGON2ID' in subprocess.run([tool, 'list', '-kdf-algorithms'], capture_output=True, text=True).stdout:
    sets = [(32, 4096, 3, 1), (32, 8192, 2, 4), (64, 16384, 1, 3)]
    if not web:
        sets += [(32, 65536, 3, 1), (32, 65536, 1, 4)]
    asks, want = [], []
    for taglen, m, t, p in sets:
        pw, salt, secret, ad = rb(12), rb(16), rb(rnd.choice((0, 16))), rb(rnd.choice((0, 20)))
        args = [tool, 'kdf', '-keylen', str(taglen), '-kdfopt', f'hexpass:{pw.hex()}', '-kdfopt', f'hexsalt:{salt.hex()}',
                '-kdfopt', f'iter:{t}', '-kdfopt', f'memcost:{m}', '-kdfopt', f'lanes:{p}']
        if secret:
            args += ['-kdfopt', f'hexsecret:{secret.hex()}']
        if ad:
            args += ['-kdfopt', f'hexad:{ad.hex()}']
        r = subprocess.run(args + ['ARGON2ID'], capture_output=True, text=True)
        want.append(r.stdout.strip().replace(':', '').lower())
        asks.append(ask_line(taglen, m, t, p, pw, salt, secret, ad))
    out = run(asks)
    for (taglen, m, t, p), a, w in zip(sets, out, want):
        check(f'as openssl: {m} KiB, t {t}, p {p}', a == w and len(w) == 2 * taglen, f'{a[:40]} not {w[:40]}')
else:
    print('argon2: this openssl has no Argon2, the larger memories left out')

if os.environ.get('ARGON2_TIMES') == '1':
    out = run(['time 65536 3 1', 'time 65536 3 4', 'time 262144 3 1', 'time 262144 1 1'])
    print('argon2: 64 MiB, 3 passes, 1 lane: %s ms; 4 lanes: %s ms; 256 MiB, 3 passes: %s ms; 256 MiB, 1 pass: %s ms' % tuple(out))

if fails:
    print(f'{fails} of {count} checks of lib/argon2.al failed')
    sys.exit(1)
print(f'argon2: {count} checks passed')
