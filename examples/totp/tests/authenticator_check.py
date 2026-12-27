#!/usr/bin/env python3
"""Check examples/totp: vectors prints the tables of RFC 4226 (appendix D)
and RFC 6238 (appendix B) with the values written there, and
authenticator agrees with a second implementation of HOTP and TOTP here
(Python's hmac): new secrets (their URI read with urllib, their base32,
their code), the codes of keys in base32 and of otpauth:// URIs with
every option, verify with windows before and after, HOTP ahead of its
counter, the file of the counter that takes a code once, and what is not
right (status 2).

    authenticator_check.py VECTORS AUTHENTICATOR WORKDIR"""
import base64, hashlib, hmac, os, random, struct, subprocess, sys
from urllib.parse import urlsplit, parse_qs

vectors, auth, work = sys.argv[1:4]
fails = count = 0
ALGS = {'SHA1': hashlib.sha1, 'SHA256': hashlib.sha256, 'SHA512': hashlib.sha512}


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL authenticator: {name} {more}')


def run(*args):
    p = subprocess.run([auth, *map(str, args)], capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def ref(key, c, digits=6, alg='SHA1'):
    mac = hmac.new(key, struct.pack('>Q', c), ALGS[alg]).digest()
    off = mac[-1] & 15
    return f'{(int.from_bytes(mac[off:off + 4], "big") & 0x7fffffff) % 10 ** digits:0{digits}d}'


def b32(key):
    return base64.b32encode(key).decode().rstrip('=')


# --- the tables of the RFCs ---
out = subprocess.run([vectors], capture_output=True, text=True).stdout
for code in ['755224', '287082', '359152', '969429', '338314', '254676', '287922', '162583', '399871', '520489']:
    check(f'RFC 4226 table: {code}', f' {code}\n' in out)
for value in ['cc93cf18508d94934c64b65d8ba7667fb7cde4b0  1284755224', '1637409809a679dc698207310c8c7fc07290d9e5  645520489']:
    check(f'RFC 4226 table: {value}', value in out)
for row in ['|     59      | 1970-01-01 00:00:59 | 0000000000000001 | 94287082 |  SHA1  |',
            '| 1111111109  | 2005-03-18 01:58:29 | 00000000023523EC | 68084774 | SHA256 |',
            '| 1234567890  | 2009-02-13 23:31:30 | 000000000273EF07 | 93441116 | SHA512 |',
            '| 2000000000  | 2033-05-18 03:33:20 | 0000000003F940AA | 69279037 |  SHA1  |',
            '| 20000000000 | 2603-10-11 11:33:20 | 0000000027BC86AA | 47863826 | SHA512 |']:
    check(f'RFC 6238 table: {row}', row in out)
check('RFC 6238 table: 18 rows', out.count(' | 0000') == 18)

# --- new: a secret, its URI, its base32 and its code ---
for i, extra in enumerate(([], ['--sha256', '--digits', '8'], ['--sha512', '--period', '60'], ['--hotp', '5'])):
    st, o, e = run('new', 'Example Co', 'alice@example.com', '--at', 1700000000, *extra)
    lines = o.split('\n')
    check(f'new {extra}: status 0', st == 0, e)
    if st != 0 or len(lines) < 3:
        continue
    u = urlsplit(lines[0])
    q = {k: v[0] for k, v in parse_qs(u.query).items()}
    key = base64.b32decode(q['secret'] + '=' * (-len(q['secret']) % 8))
    check(f'new {extra}: 20 bytes', len(key) == 20)
    check(f'new {extra}: the label', u.path == '/Example%20Co:alice%40example.com', u.path)
    check(f'new {extra}: issuer', q.get('issuer') == 'Example Co')
    check(f'new {extra}: the secret in groups', lines[1] == 'secret: ' + ' '.join(q['secret'][j:j + 4] for j in range(0, 32, 4)), lines[1])
    alg = q.get('algorithm', 'SHA1')
    digits = int(q.get('digits', '6'))
    period = int(q.get('period', '30'))
    c = int(q['counter']) if u.netloc == 'hotp' else 1700000000 // period
    check(f'new {extra}: the code', lines[2] == f'code:   {ref(key, c, digits, alg)}', lines[2])
    # the URI gives the same code back
    st, o, e = run('code', lines[0], '--at', 1700000000)
    check(f'new {extra}: the code of its URI', o.split(' ')[0].strip() == ref(key, c, digits, alg), o)

# --- code: keys in base32 and URIs ---
rnd = random.Random(4226)
for i in range(60):
    key = bytes(rnd.randrange(256) for _ in range(rnd.choice((10, 20, 32))))
    alg = rnd.choice(('SHA1', 'SHA256', 'SHA512'))
    digits = rnd.choice((6, 7, 8, 10))
    period = rnd.choice((30, 60, 10))
    t = rnd.randrange(1 << 34)
    opts = ['--digits', digits, '--period', period, '--at', t] + ({'SHA1': [], 'SHA256': ['--sha256'], 'SHA512': ['--sha512']}[alg])
    want = f'{ref(key, t // period, digits, alg)} ({period - t % period} s left)\n'
    st, o, e = run('code', b32(key), *opts)
    check(f'code of a key, {alg} {digits} {period} {t}', st == 0 and o == want, f'{o!r} {want!r}')
    text = b32(key).lower()
    st, o, e = run('code', ' '.join(text[j:j + 4] for j in range(0, len(text), 4)), *opts)
    check(f'code of a key in small letters and groups, {alg} {digits} {period} {t}', st == 0 and o == want, f'{o!r} {want!r}')
    uri = f'otpauth://totp/Ex:a?secret={b32(key)}&algorithm={alg}&digits={digits}&period={period}'
    st, o, e = run('code', uri, '--at', t)
    check(f'code of a URI, {alg} {digits} {period} {t}', st == 0 and o == want, f'{o!r} {want!r}')
    c = rnd.randrange(1 << 40)
    st, o, e = run('code', f'otpauth://hotp/Ex:a?secret={b32(key)}&algorithm={alg}&digits={digits}&counter={c}')
    check(f'code of an HOTP URI, {alg} {digits} {c}', st == 0 and o == ref(key, c, digits, alg) + '\n', o)

# --- verify ---
KEY = b'12345678901234567890'
T = 1111111109
for d in range(-3, 4):
    code = ref(KEY, T // 30 + d)
    for w in (0, 1, 2):
        st, o, e = run('verify', b32(KEY), code, '--at', T, '--window', w)
        ok = abs(d) <= w
        check(f'verify, {d} steps away, window {w}', (st, o) == ((0, f'ok {T // 30 + d}\n') if ok else (1, 'wrong\n')), f'{st} {o!r}')
state = os.path.join(work, 'counter')
code = ref(KEY, T // 30)
st, o, e = run('verify', b32(KEY), code, '--at', T, '--state', state)
check('verify with a file: taken', (st, o) == (0, f'ok {T // 30}\n'), o)
check('verify with a file: the counter after it', open(state).read() == str(T // 30 + 1))
st, o, e = run('verify', b32(KEY), code, '--at', T, '--state', state)
check('verify with a file: the same code again', (st, o) == (1, 'wrong\n'), o)
st, o, e = run('verify', b32(KEY), ref(KEY, T // 30 - 1), '--at', T, '--state', state)
check('verify with a file: the code of the step before', (st, o) == (1, 'wrong\n'), o)
st, o, e = run('verify', b32(KEY), ref(KEY, T // 30 + 1), '--at', T + 30, '--state', state)
check('verify with a file: the next step', (st, o) == (0, f'ok {T // 30 + 1}\n'), o)
check('verify with a file: the counter moved', open(state).read() == str(T // 30 + 2))
# HOTP: the counters of RFC 4226 from the file, 3 ahead
os.remove(state)
HOTP = ['755224', '287082', '359152', '969429', '338314', '254676', '287922', '162583', '399871', '520489']
for k, want in ((1, 'ok 1'), (1, 'wrong'), (0, 'wrong'), (4, 'ok 4'), (9, 'wrong'), (8, 'ok 8'), (9, 'ok 9')):
    st, o, e = run('verify', b32(KEY), HOTP[k], '--hotp', 0, '--window', 3, '--state', state)
    check(f'verify HOTP from a file: the code of {k}', o == want + '\n', o)
check('verify HOTP from a file: the counter at the end', open(state).read() == '10')
st, o, e = run('verify', b32(KEY), '287 082', '--hotp', 0)
check('verify a code typed in two groups', (st, o) == (0, 'ok 1\n'), o)
st, o, e = run('verify', b32(KEY), '28708', '--hotp', 0)
check('verify a code of 5 digits', (st, o) == (1, 'wrong\n'), o)

# --- what is not right ---
for args, name in ((['code', 'JBSWY3D1'], 'a secret that is not base32'),
                   (['code', 'otpauth://totp/a?secret=JBSWY3DP&digits=5'], 'a URI with 5 digits'),
                   (['code', 'JBSWY3DP', '--digits', '11'], '--digits 11'),
                   (['code', 'JBSWY3DP', '--period', '0'], '--period 0'),
                   (['code', 'JBSWY3DP', '--at'], '--at without a value'),
                   (['code', 'JBSWY3DP', '--at', 'x'], '--at x'),
                   (['code', 'JBSWY3DP', '--nope'], 'an option that is not one'),
                   (['code'], 'no secret'), (['verify', 'JBSWY3DP'], 'no code'), (['new', 'X'], 'no account'),
                   (['what'], 'a command that is not one'), ([], 'nothing')):
    st, o, e = run(*args)
    check(f'status 2: {name}', st == 2, f'{st} {o!r} {e!r}')

if fails:
    print(f'{fails} of {count} checks of examples/totp failed')
    sys.exit(1)
print(f'examples/totp: {count} checks passed')
