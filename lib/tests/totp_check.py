#!/usr/bin/env python3
"""Check lib/totp.al, lib/base32.al, lib/sha1.al and the HMAC-SHA512 of
lib/sha512.al (through lib/tests/totp_test.al) against the vectors of RFC
4226 (appendix D: the HMAC-SHA1 values, the truncated numbers and the
codes) and RFC 6238 (appendix B: SHA-1, SHA-256 and SHA-512, 8 digits),
as written there, and against a second implementation here on Python's
hmac and hashlib: SHA-1 of every length to 1,024 bytes, HMAC of keys
shorter and longer than a block, codes of random keys, counters, times,
digits and hashes, the search in a window and what verify takes (the
steps before and after, a code that is taken twice, HOTP ahead of its
counter), base32 against base64.b32encode and b32decode, the codes as
people type them, and otpauth:// URIs against urllib.parse (the examples
of the Key Uri Format, URIs that are not right, and URIs written and read
back).

    totp_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import base64, hashlib, hmac, random, struct, subprocess, sys
from urllib.parse import urlsplit, parse_qs, unquote

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'
ALGS = {1: hashlib.sha1, 2: hashlib.sha256, 3: hashlib.sha512}
NAMES = {1: 'SHA1', 2: 'SHA256', 3: 'SHA512'}


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL totp: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    if p.returncode != 0:
        print(p.stderr)
    return p.stdout.split('\n')[:-1]


def ref_hotp(key, c, digits, alg):
    if not (6 <= digits <= 10) or alg not in ALGS or c < 0:
        return -1
    mac = hmac.new(key, struct.pack('>Q', c), ALGS[alg]).digest()
    off = mac[-1] & 15
    return (int.from_bytes(mac[off:off + 4], 'big') & 0x7fffffff) % 10 ** digits


def ref_step(t, t0, period):
    return (t - t0) // period if period > 0 and t >= t0 else -1


asks, want, names = [], [], []


def ask(line, w, name):
    asks.append(line)
    want.append(w)
    names.append(name)


# --- RFC 4226, appendix D ---
SECRET = b'12345678901234567890'
RFC4226_HMAC = ['cc93cf18508d94934c64b65d8ba7667fb7cde4b0', '75a48a19d4cbe100644e8ac1397eea747a2d33ab',
                '0bacb7fa082fef30782211938bc1c5e70416ff44', '66c28227d03a2d5529262ff016a1e6ef76557ece',
                'a904c900a64b35909874b33e61c5938a8e15ed1c', 'a37e783d7b7233c083d4f62926c7a25f238d0316',
                'bc9cd28561042c83f219324d3c607256c03272ae', 'a4fb960c0bc06e1eabb804e5b397cdc4b45596fa',
                '1b3c89f65e6c9e883012052823443f048b4332db', '1637409809a679dc698207310c8c7fc07290d9e5']
RFC4226_BIN = [1284755224, 1094287082, 137359152, 1726969429, 1640338314,
               868254676, 1918287922, 82162583, 673399871, 645520489]
RFC4226_HOTP = [755224, 287082, 359152, 969429, 338314, 254676, 287922, 162583, 399871, 520489]
for c in range(10):
    assert hmac.new(SECRET, struct.pack('>Q', c), hashlib.sha1).hexdigest() == RFC4226_HMAC[c]
    assert ref_hotp(SECRET, c, 6, 1) == RFC4226_HOTP[c] == RFC4226_BIN[c] % 10 ** 6
    ask(f'hmac 1 {h(SECRET)} {h(struct.pack(">Q", c))}', RFC4226_HMAC[c], f'RFC 4226, appendix D, the HMAC of {c}')
    ask(f'hotp 1 6 {h(SECRET)} {c}', str(RFC4226_HOTP[c]), f'RFC 4226, appendix D, the HOTP of {c}')
    # the number before the modulo: 10 digits are the whole of it
    ask(f'hotp 1 10 {h(SECRET)} {c}', str(RFC4226_BIN[c]), f'RFC 4226, appendix D, the truncated value of {c}')

# --- RFC 6238, appendix B ---
SEEDS = {1: b'12345678901234567890', 2: b'12345678901234567890123456789012',
         3: b'1234567890123456789012345678901234567890123456789012345678901234'}
RFC6238 = [(59, '0000000000000001', ['94287082', '46119246', '90693936']),
           (1111111109, '00000000023523EC', ['07081804', '68084774', '25091201']),
           (1111111111, '00000000023523ED', ['14050471', '67062674', '99943326']),
           (1234567890, '000000000273EF07', ['89005924', '91819424', '93441116']),
           (2000000000, '0000000003F940AA', ['69279037', '90698825', '38618901']),
           (20000000000, '0000000027BC86AA', ['65353130', '77737706', '47863826'])]
for t, step, codes in RFC6238:
    assert ref_step(t, 0, 30) == int(step, 16)
    for alg in (1, 2, 3):
        code = codes[alg - 1]
        assert ref_hotp(SEEDS[alg], int(step, 16), 8, alg) == int(code)
        left = 30 - t % 30
        ask(f'totp {alg} 8 30 0 {h(SEEDS[alg])} {t}', f'{int(code)} {code} {left}',
            f'RFC 6238, appendix B, {NAMES[alg]} at {t}')

# --- SHA-1 and HMAC against hashlib and hmac ---
assert hashlib.sha1(b'abc').hexdigest() == 'a9993e364706816aba3e25717850c26c9cd0d89d'
ask(f'sha1 {h(b"abc")}', 'a9993e364706816aba3e25717850c26c9cd0d89d', 'SHA-1 of abc, FIPS 180-2')
rnd = random.Random(6238)
data = bytes(rnd.randrange(256) for _ in range(1100))
for n in range(1025):
    ask(f'sha1 {h(data[:n])}', hashlib.sha1(data[:n]).hexdigest(), f'SHA-1 of {n} bytes')
big = bytes((i * 7 + i // 3) & 255 for i in range(100000))
ask(f'sha1 {h(big)}', hashlib.sha1(big).hexdigest(), 'SHA-1 of 100000 bytes')
for alg in (1, 2, 3):
    for kn in list(range(0, 140, 7)) + [63, 64, 65, 127, 128, 129, 200]:
        key = data[100:100 + kn]
        for mn in (0, 1, 55, 56, 64, 111, 112, 128, 300):
            m = data[500:500 + mn]
            ask(f'hmac {alg} {h(key)} {h(m)}', hmac.new(key, m, ALGS[alg]).hexdigest(),
                f'HMAC-{NAMES[alg]}, a key of {kn} bytes, a message of {mn}')
# RFC 4231, test case 2 (HMAC-SHA512)
ask(f'hmac 3 {h(b"Jefe")} {h(b"what do ya want for nothing?")}',
    '164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737',
    'RFC 4231, test case 2, HMAC-SHA-512')

# --- codes of random keys, counters, digits and hashes ---
for i in range(600):
    alg = rnd.choice((1, 2, 3))
    digits = rnd.randrange(6, 11)
    key = bytes(rnd.randrange(256) for _ in range(rnd.choice((10, 16, 20, 32, 64, 100, 150))))
    c = rnd.choice((rnd.randrange(100), rnd.randrange(1 << 32), rnd.randrange(1 << 63)))
    ask(f'hotp {alg} {digits} {h(key)} {c}', str(ref_hotp(key, c, digits, alg)),
        f'hotp {NAMES[alg]}, {digits} digits, a key of {len(key)} bytes, counter {c}')
# what is not right: digits, hash, counter
for alg, digits, c in ((1, 5, 0), (1, 11, 0), (0, 6, 0), (4, 6, 0), (1, 6, -1), (1, 0, 3)):
    ask(f'hotp {alg} {digits} {h(SECRET)} {c}', '-1', f'hotp of digits {digits}, alg {alg}, counter {c}')
for i in range(300):
    alg = rnd.choice((1, 2, 3))
    digits = rnd.choice((6, 7, 8, 9, 10))
    period = rnd.choice((30, 60, 15, 1, 90))
    t0 = rnd.choice((0, 0, 1000, 1234567))
    t = t0 + rnd.randrange(1 << 36)
    key = bytes(rnd.randrange(256) for _ in range(20))
    code = ref_hotp(key, ref_step(t, t0, period), digits, alg)
    left = period - (t - t0) % period
    ask(f'totp {alg} {digits} {period} {t0} {h(key)} {t}', f'{code} {code:0{digits}d} {left}',
        f'totp {NAMES[alg]}, {digits} digits, period {period}, t0 {t0}, t {t}')
# before t0: no code
ask(f'totp 1 6 30 100 {h(SECRET)} 99', '-1  0', 'totp before t0')

# --- the search in a window ---
for i in range(150):
    alg = rnd.choice((1, 2, 3))
    digits = rnd.choice((6, 8))
    key = bytes(rnd.randrange(256) for _ in range(20))
    base = rnd.randrange(1 << 40)
    at = base + rnd.randrange(-3, 12)
    code = ref_hotp(key, max(at, 0), digits, alg)
    lo, hi = base, base + 8
    found = next((c for c in range(lo, hi + 1) if ref_hotp(key, c, digits, alg) == code), -1)
    ask(f'find {alg} {digits} {h(key)} {code} {lo} {hi}', str(found), f'find {code} in {lo}..{hi} (it is at {at})')
ask(f'find 1 6 {h(SECRET)} 287082 2 1', '-1', 'find in an empty range')
ask(f'find 1 6 {h(SECRET)} -1 0 9', '-1', 'find of no code')
ask(f'find 1 6 {h(SECRET)} 287082 0 9', '1', 'find in RFC 4226')
ask(f'find 1 6 {h(SECRET)} 520489 0 9', '9', 'find of the last in RFC 4226')


# --- verify: TOTP and HOTP, windows, codes taken twice ---
def ref_verify(hotp, alg, digits, period, key, counter, text, t, window):
    code = -1
    s = text.replace(' ', '')
    if len(s) == digits and s.isdigit() and all(ch in '0123456789 ' for ch in text):
        code = int(s)
    w = max(0, min(window, 1000))
    if hotp:
        lo, hi = counter, counter + w
    else:
        st = ref_step(t, 0, period)
        lo, hi = max(counter, st - w), st + w
        if st < 0:
            hi = -1
    if code < 0 or lo > hi:
        return -1, counter
    for c in range(lo, hi + 1):
        if ref_hotp(key, c, digits, alg) == code:
            return c, c + 1
    return -1, counter


def ask_verify(hotp, alg, digits, period, key, counter, text, t, window, name):
    c, after = ref_verify(hotp, alg, digits, period, key, counter, text, t, window)
    ask(f'verify {int(hotp)} {alg} {digits} {period} {h(key)} {counter} {h(text.encode())} {t} {window}',
        f'{c} {after}', name)


T = 1111111109
for d in range(-3, 4):
    # the code of a step d away from that of T, with a window of 1
    code = f'{ref_hotp(SECRET, T // 30 + d, 6, 1):06d}'
    ask_verify(False, 1, 6, 30, SECRET, 0, code, T, 1, f'verify TOTP, a code {d} steps away, window 1')
    ask_verify(False, 1, 6, 30, SECRET, 0, code, T, 2, f'verify TOTP, a code {d} steps away, window 2')
    ask_verify(False, 1, 6, 30, SECRET, 0, code, T, 0, f'verify TOTP, a code {d} steps away, window 0')
code = f'{ref_hotp(SECRET, T // 30, 6, 1):06d}'
# taken once: the counter is past the step
ask_verify(False, 1, 6, 30, SECRET, T // 30 + 1, code, T, 1, 'verify TOTP, a code taken before')
ask_verify(False, 1, 6, 30, SECRET, T // 30, code, T, 1, 'verify TOTP, a code not taken before')
ask_verify(False, 1, 6, 30, SECRET, 0, code[:3] + ' ' + code[3:], T, 1, 'verify TOTP, a code typed in two groups')
ask_verify(False, 1, 6, 30, SECRET, 0, code[:5], T, 1, 'verify TOTP, a code of 5 digits')
ask_verify(False, 1, 6, 30, SECRET, 0, code + '0', T, 1, 'verify TOTP, a code of 7 digits')
ask_verify(False, 1, 6, 30, SECRET, 0, code[:5] + 'x', T, 1, 'verify TOTP, a code with a letter')
ask_verify(False, 1, 6, 30, SECRET, 0, '', T, 1, 'verify TOTP, no code')
for c0 in (0, 3, 5):
    for k in range(10):
        ask_verify(True, 1, 6, 30, SECRET, c0, f'{RFC4226_HOTP[k]:06d}', 0, 3,
                   f'verify HOTP at counter {c0}, the code of {k}, 3 ahead')
for i in range(100):
    alg = rnd.choice((1, 2, 3))
    digits = rnd.choice((6, 8))
    period = rnd.choice((30, 60))
    key = bytes(rnd.randrange(256) for _ in range(20))
    t = rnd.randrange(1 << 33)
    st = t // period
    counter = rnd.choice((0, st - 1, st, st + 1))
    d = rnd.randrange(-3, 4)
    code = f'{ref_hotp(key, st + d, digits, alg):0{digits}d}'
    window = rnd.choice((0, 1, 2))
    ask_verify(False, alg, digits, period, key, counter, code, t, window,
               f'verify TOTP {NAMES[alg]} at {t}, {d} steps away, window {window}, counter {counter}')

# --- the codes as people type them ---
for text, digits, w in (('123456', 6, 123456), ('012345', 6, 12345), ('123 456', 6, 123456), (' 12345 6 ', 6, 123456),
                        ('12345', 6, -1), ('1234567', 6, -1), ('12a456', 6, -1), ('', 6, -1), ('-12345', 6, -1),
                        ('12345678', 8, 12345678), ('9999999999', 10, 9999999999), ('123456', 8, -1),
                        ('x' + '1' * 106, 6, -1), ('1' * 30, 6, -1)):
    ask(f'code {h(text.encode())} {digits}', str(w), f'the code {text!r} of {digits} digits')

# --- base32 ---
for n in range(70):
    b = data[200:200 + n]
    padded = base64.b32encode(b).decode()
    ask(f'b32 1 {h(b)}', padded or '-', f'base32 of {n} bytes, with =')
    ask(f'b32 0 {h(b)}', padded.rstrip('=') or '-', f'base32 of {n} bytes, without =')
    ask(f'unb32 {h(padded.encode())}', h(b), f'base32 back, {n} bytes, with =')
    ask(f'unb32 {h(padded.rstrip("=").encode())}', h(b), f'base32 back, {n} bytes, without =')
    ask(f'unb32 {h(padded.rstrip("=").lower().encode())}', h(b), f'base32 back, {n} bytes, small letters')
    spaced = ' '.join(padded.rstrip('=')[i:i + 4] for i in range(0, len(padded.rstrip('=')), 4))
    ask(f'unb32 {h(spaced.encode())}', h(b), f'base32 back, {n} bytes, in groups of 4')
ask(f'unb32 {h(b"JBSW-Y3DP-EHPK-3PXP")}', h(base64.b32decode('JBSWY3DPEHPK3PXP')), 'base32 with -')
for text, why in (('JBSWY3D1', 'a 1'), ('JBSWY3D8', 'an 8'), ('JBSWY3D=P', 'a digit after ='), ('A', '1 digit'),
                  ('ABC', '3 digits'), ('ABCDEF', '6 digits'), ('ABCDEFGHI', '9 digits'), ('JBSWY3DP!', 'a !'),
                  ('MZXW6===', 'right, with ='), ('MZXW6==', '= that do not fill 8'), ('MY======', 'right, 6 ='),
                  ('MY=====', '5 =')):
    try:
        w = h(base64.b32decode(text))
    except Exception:
        w = '-1'
    ask(f'unb32 {h(text.encode())}', w, f'base32 {text!r}: {why}')
ask('unb32 -', '-', 'base32 of nothing')


# --- otpauth:// URIs ---
def ref_parse(uri):
    """What lib/totp.al gives for a URI, by urllib."""
    sp = urlsplit(uri)
    if sp.scheme.lower() != 'otpauth':
        return 'err not an otpauth:// URI'
    if sp.netloc.lower() not in ('totp', 'hotp'):
        return 'err neither totp nor hotp'
    q = {}
    for part in sp.query.split('&') if sp.query else []:
        k, _, v = part.partition('=')
        q[k.lower()] = v
    alg = {'sha1': 1, 'sha256': 2, 'sha512': 3}.get(q.get('algorithm', 'SHA1').lower())
    if alg is None:
        return 'err algorithm is not SHA1, SHA256 or SHA512'
    digits = int(q.get('digits', '6')) if q.get('digits', '6').isdigit() else -1
    if not 6 <= digits <= 10:
        return 'err digits is not 6 to 10'
    period = int(q.get('period', '30')) if q.get('period', '30').isdigit() else -1
    if period <= 0:
        return 'err period is not a number above 0'
    counter = int(q['counter']) if q.get('counter', '').isdigit() else (-1 if 'counter' in q else -1)
    if 'counter' in q and counter < 0:
        return 'err counter is not a number'
    if 'secret' not in q:
        return 'err no secret'
    hotp = sp.netloc.lower() == 'hotp'
    if hotp and counter < 0:
        return 'err hotp without counter'
    s = unquote(q['secret']).replace(' ', '').upper()
    try:
        key = base64.b32decode(s + '=' * (-len(s) % 8))
    except Exception:
        key = b''
    if not key:
        return 'err the secret is not base32'
    label = sp.path[1:]
    i = min([j for j in (label.find(':'), label.upper().find('%3A')) if j >= 0], default=-1)
    if i >= 0:
        skip = 1 if label[i] == ':' else 3
        issuer, account = unquote(label[:i]), unquote(label[i + skip:]).lstrip(' ')
    else:
        issuer, account = '', unquote(label).lstrip(' ')
    if 'issuer' in q:
        issuer = unquote(q['issuer'])
    kind = 'hotp' if hotp else 'totp'
    return (f'{kind} {alg} {digits} {period} {counter if hotp else 0} '
            f'{h(issuer.encode())} {h(account.encode())} {h(key)}')


def ref_uri(hotp, alg, digits, period, counter, issuer, account, key):
    q = lambda s: ''.join(chr(b) if chr(b).isalnum() and b < 128 or chr(b) in '-._~' else f'%{b:02X}'
                          for b in s.encode())
    u = f'otpauth://{"hotp" if hotp else "totp"}/'
    if issuer:
        u += q(issuer) + ':'
    u += q(account) + '?secret=' + base64.b32encode(key).decode().rstrip('=')
    if issuer:
        u += '&issuer=' + q(issuer)
    if alg != 1:
        u += '&algorithm=' + NAMES[alg]
    if digits != 6:
        u += f'&digits={digits}'
    if hotp:
        u += f'&counter={counter}'
    elif period != 30:
        u += f'&period={period}'
    return u


URIS = ['otpauth://totp/Example:alice@google.com?secret=JBSWY3DPEHPK3PXP&issuer=Example',
        'otpauth://totp/ACME%20Co:john.doe@email.com?secret=HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ&issuer=ACME%20Co&algorithm=SHA1&digits=6&period=30',
        'otpauth://totp/ACME%20Co:john@example.com?secret=HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ&issuer=ACME%20Co&algorithm=SHA256&digits=8&period=60',
        'otpauth://hotp/Big%20Corporation%3A%20alice@bigco.com?secret=JBSWY3DPEHPK3PXP&counter=42',
        'otpauth://totp/alice@example.com?secret=jbswy3dpehpk3pxp',
        'otpauth://totp/Provider1:Alice%20Smith?secret=JBSWY3DPEHPK3PXP&issuer=Provider1&image=https%3A%2F%2Fexample.com%2Fp.png',
        'OTPAUTH://TOTP/Ex:a?SECRET=JBSWY3DPEHPK3PXP&ALGORITHM=sha512&Digits=10',
        'otpauth://totp/Label:acct?issuer=Other&secret=GEZDGNBVGY3TQOJQ',
        'otpauth://totp/:x?secret=GEZDGNBVGY3TQOJQ',
        'otpauth://totp/?secret=GEZDGNBVGY3TQOJQ',
        'otpauth://totp/a?secret=GEZDGNBV%3D%3D%3D%3D',
        # not right
        'https://example.com/totp/a?secret=JBSWY3DPEHPK3PXP',
        'otpauth://motp/a?secret=JBSWY3DPEHPK3PXP',
        'otpauth://totp/a?issuer=X',
        'otpauth://totp/a?secret=JBSWY3D1',
        'otpauth://totp/a?secret=',
        'otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&algorithm=MD5',
        'otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&digits=5',
        'otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&digits=11',
        'otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&digits=six',
        'otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&period=0',
        'otpauth://hotp/a?secret=JBSWY3DPEHPK3PXP',
        'otpauth://hotp/a?secret=JBSWY3DPEHPK3PXP&counter=-1']
for u in URIS:
    r = ref_parse(u)
    if not r.startswith('err'):
        f = r.split(' ')
        iss = bytes.fromhex(f[5]).decode() if f[5] != '-' else ''
        acc = bytes.fromhex(f[6]).decode() if f[6] != '-' else ''
        r += ' ' + ref_uri(f[0] == 'hotp', int(f[1]), int(f[2]), int(f[3]), int(f[4]), iss, acc, bytes.fromhex(f[7]))
    ask(f'uri {h(u.encode())}', r, f'the URI {u}')
for i in range(150):
    hotp = rnd.random() < 0.3
    alg = rnd.choice((1, 2, 3))
    digits = rnd.choice((6, 6, 8, 7, 10))
    period = rnd.choice((30, 30, 60, 15))
    counter = rnd.randrange(1 << 40) if hotp else 0
    pool = 'abcXYZ019 .-_~@:+/%&=?#é日'
    issuer = ''.join(rnd.choice(pool) for _ in range(rnd.randrange(0, 12))).replace(':', '').strip(' ')
    account = ''.join(rnd.choice(pool) for _ in range(rnd.randrange(1, 20))).replace(':', '').lstrip(' ')
    if not account:
        account = 'a'
    key = bytes(rnd.randrange(256) for _ in range(rnd.choice((10, 16, 20, 32, 64))))
    u = ref_uri(hotp, alg, digits, period, counter, issuer, account, key)
    ask(f'make {int(hotp)} {alg} {digits} {period} {counter} {h(issuer.encode())} {h(account.encode())} {h(key)}',
        u, f'a URI written, {u}')
    ask(f'uri {h(u.encode())}', ref_parse(u) + ' ' + u, f'a URI read back, {u}')

out = run(asks)
check('as many answers', len(out) == len(want), f'{len(out)} {len(want)}')
for a, w, name in zip(out, want, names):
    check(name, a == w, f'\n    got  {a[:200]}\n    want {w[:200]}')

# --- Otp::create: a new key of 20 bytes, its URI and its base32 ---
out = run([f'create {h(b"Example")} {h(b"alice@example.com")}' for _ in range(5)])
check('create: five answers', len(out) == 5, str(out))
keys = set()
for line in out:
    uri, text, key = line.split(' ')
    key = bytes.fromhex(key)
    keys.add(key)
    check('create: 20 bytes', len(key) == 20, line)
    check('create: the base32 of the key', base64.b32decode(text + '=' * (-len(text) % 8)) == key, line)
    check('create: the URI', ref_parse(uri) == f'totp 1 6 30 0 {h(b"Example")} {h(b"alice@example.com")} {h(key)}', line)
check('create: five keys that differ', len(keys) == 5)

if fails:
    print(f'{fails} of {count} checks of lib/totp.al failed')
    sys.exit(1)
print(f'totp: {count} checks passed')
