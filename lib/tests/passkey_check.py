#!/usr/bin/env python3
"""Check lib/passkey.al (passkey_test.al): the test vectors of WebAuthn
Level 3 (passkey_vectors.json: none, packed self and with certificates up
to their root, fido-u2f, the formats this file does not read, ES256,
ES384, RS256, Ed25519, and what it refuses: ES512, Ed448, crossOrigin);
and a second authenticator and client written here (its own CBOR, P-256
of p256_ref.py, Ed25519 of ed25519_ref.py, RSA of Python's numbers),
whose passkeys must be taken, and whose answers with one thing wrong must
be refused with the right reason.

    passkey_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import base64, hashlib, json, os, random, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import p256_ref, ed25519_ref

cmd = sys.argv[1:]
fails = count = 0
rnd = random.Random(int(os.environ.get('PASSKEY_SEED', '7')))
HERE = os.path.dirname(os.path.abspath(__file__))

OK, BAD, CHALLENGE, TYPE, ORIGIN, RP, USER, KEY, SIGNATURE, ATTESTATION, COUNTER, CREDENTIAL = range(12)
ES256, EDDSA, ES384, PS256, RS256 = -7, -8, -35, -37, -257


def b64u(b):
    return base64.urlsafe_b64encode(b).decode().rstrip('=')


def unb64u(t):
    return base64.urlsafe_b64decode(t + '=' * (-len(t) % 4))


def h(b):
    return b.hex() if b else '-'


class Session:
    """The test program, fed one command at a time."""

    def __init__(self):
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)

    def ask(self, line):
        self.p.stdin.write(line + '\n')
        self.p.stdin.flush()
        return self.p.stdout.readline().rstrip('\n')

    def close(self):
        self.p.stdin.close()
        self.p.wait()


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL passkey: {name} {more}')


def result(line):
    """(code, rest) of an answer: 0 for ok."""
    w = line.split(' ', 2)
    if w[0] == 'ok':
        return OK, w[1:]
    if w[0] == 'fail':
        return int(w[1]), w[2:] if len(w) > 2 else []
    return -1, [line]


# --- CBOR, written here ---

def cb_head(major, n):
    m = major << 5
    if n < 24:
        return bytes([m | n])
    for info, size in ((24, 1), (25, 2), (26, 4), (27, 8)):
        if n < 1 << (8 * size):
            return bytes([m | info]) + n.to_bytes(size, 'big')


def cb(x):
    if isinstance(x, bool):
        return bytes([0xf5 if x else 0xf4])
    if isinstance(x, int):
        return cb_head(0, x) if x >= 0 else cb_head(1, -1 - x)
    if isinstance(x, bytes):
        return cb_head(2, len(x)) + x
    if isinstance(x, str):
        return cb_head(3, len(x.encode())) + x.encode()
    if isinstance(x, list):
        return cb_head(4, len(x)) + b''.join(cb(i) for i in x)
    if isinstance(x, dict):
        return cb_head(5, len(x)) + b''.join(cb(k) + cb(v) for k, v in x.items())
    raise TypeError(x)


def der_int(v):
    b = v.to_bytes((v.bit_length() + 8) // 8, 'big')
    return bytes([2, len(b)]) + b


def der_sig(rs):
    r, s = int.from_bytes(rs[:32], 'big'), int.from_bytes(rs[32:], 'big')
    body = der_int(r) + der_int(s)
    return bytes([0x30, len(body)]) + body


# --- RSA: the key of the test vectors (two Mersenne primes) ---

RSA_P, RSA_Q = 2 ** 1279 - 1, 2 ** 2203 - 1
RSA_N, RSA_E = RSA_P * RSA_Q, 65537
RSA_D = pow(RSA_E, -1, (RSA_P - 1) * (RSA_Q - 1))
RSA_K = (RSA_N.bit_length() + 7) // 8


def rsa_pkcs1(m):
    info = bytes.fromhex('3031300d060960864801650304020105000420') + hashlib.sha256(m).digest()
    em = b'\x00\x01' + b'\xff' * (RSA_K - 3 - len(info)) + b'\x00' + info
    return pow(int.from_bytes(em, 'big'), RSA_D, RSA_N).to_bytes(RSA_K, 'big')


def mgf1(seed, n):
    out = b''
    c = 0
    while len(out) < n:
        out += hashlib.sha256(seed + c.to_bytes(4, 'big')).digest()
        c += 1
    return out[:n]


def rsa_pss(m):
    bits = RSA_N.bit_length() - 1
    k = (bits + 7) // 8
    mh = hashlib.sha256(m).digest()
    salt = bytes(rnd.randrange(256) for _ in range(32))
    hh = hashlib.sha256(b'\x00' * 8 + mh + salt).digest()
    db = b'\x00' * (k - 32 - 32 - 2) + b'\x01' + salt
    masked = bytes(x ^ y for x, y in zip(db, mgf1(hh, k - 33)))
    masked = bytes([masked[0] & (0xff >> (8 * k - bits))]) + masked[1:]
    em = masked + hh + b'\xbc'
    return pow(int.from_bytes(em, 'big'), RSA_D, RSA_N).to_bytes(RSA_K, 'big')


# --- an authenticator ---

class Key:
    def __init__(self, alg):
        self.alg = alg
        if alg == ES256:
            self.d = bytes(rnd.randrange(256) for _ in range(31)) + b'\x01'
            pk = p256_ref.public(self.d)
            self.cose = cb({1: 2, 3: ES256, -1: 1, -2: pk[1:33], -3: pk[33:]})
        elif alg == EDDSA:
            self.d = bytes(rnd.randrange(256) for _ in range(32))
            self.cose = cb({1: 1, 3: EDDSA, -1: 6, -2: ed25519_ref.public(self.d)})
        else:
            nb = RSA_N.to_bytes(RSA_K, 'big')
            self.cose = cb({1: 3, 3: alg, -1: nb, -2: RSA_E.to_bytes(3, 'big')})

    def sign(self, m):
        if self.alg == ES256:
            return der_sig(p256_ref.sign(self.d, hashlib.sha256(m).digest()))
        if self.alg == EDDSA:
            return ed25519_ref.sign(self.d, m)
        if self.alg == RS256:
            return rsa_pkcs1(m)
        return rsa_pss(m)


def client_data(kind, challenge, origin='https://example.org', extra=''):
    return ('{"type":"%s","challenge":"%s","origin":"%s","crossOrigin":false%s}'
            % (kind, b64u(challenge), origin, extra)).encode()


def auth_data(rp='example.org', flags=0x1d, count=0, cred=None, key=None, ext=None, aaguid=b'\x00' * 16):
    d = hashlib.sha256(rp.encode()).digest() + bytes([flags]) + count.to_bytes(4, 'big')
    if cred is not None:
        d += aaguid + len(cred).to_bytes(2, 'big') + cred + key
    if ext is not None:
        d += ext
    return d


def reg_json(cred, cdj, ao, transports=None, raw=None, typ='public-key'):
    r = {'clientDataJSON': b64u(cdj), 'attestationObject': b64u(ao)}
    if transports is not None:
        r['transports'] = transports
    return json.dumps({'id': b64u(cred), 'rawId': b64u(raw if raw is not None else cred), 'type': typ,
                       'response': r, 'clientExtensionResults': {}}).encode()


def login_json(cred, cdj, ad, sig, user, raw=None):
    r = {'clientDataJSON': b64u(cdj), 'authenticatorData': b64u(ad), 'signature': b64u(sig)}
    if user == 'null':
        r['userHandle'] = None
    elif user is not None:
        r['userHandle'] = b64u(user)
    return json.dumps({'id': b64u(cred), 'rawId': b64u(raw if raw is not None else cred), 'type': 'public-key',
                       'response': r, 'clientExtensionResults': {}}).encode()


# === The test vectors of WebAuthn ===

vectors = json.load(open(os.path.join(HERE, 'passkey_vectors.json')))['vectors']
root = vectors[0]['root']['attestation_ca_cert']
pem = ('-----BEGIN CERTIFICATE-----\n' + base64.encodebytes(bytes.fromhex(root)).decode()
       + '-----END CERTIFICATE-----\n').encode()
VUSER = bytes.fromhex('0102030405')

# what each must give: (the result of registration, its attestation)
want = {
    'sctn-test-vectors-none-es256': (OK, 0),
    'sctn-test-vectors-packed-self-es256': (OK, 1),
    'sctn-test-vectors-none-es256-crossOrigin': (ORIGIN, None),
    'sctn-test-vectors-none-es256-topOrigin': (ORIGIN, None),
    'sctn-test-vectors-none-es256-long-credential-id': (OK, 0),
    'sctn-test-vectors-packed-es256': (OK, 2),
    'sctn-test-vectors-packed-es384': (OK, 2),
    'sctn-test-vectors-packed-es512': (KEY, None),
    'sctn-test-vectors-packed-rs256': (OK, 2),
    'sctn-test-vectors-packed-eddsa': (OK, 2),
    'sctn-test-vectors-packed-ed448': (KEY, None),
    'sctn-test-vectors-tpm-es256': (OK, 4),
    'sctn-test-vectors-android-key-es256': (OK, 4),
    'sctn-test-vectors-apple-es256': (OK, 4),
    'sctn-test-vectors-fido-u2f-es256': (OK, 2),
}

for direct in (False, True):
    s = Session()
    check('the vectors: rp', s.ask(f'rp example.org https://example.org 1 {int(direct)}') == 'ok')
    s.ask('algs -8 -7 -35 -257 -37')
    if direct:
        check('the vectors: the root', s.ask(f'roots {pem.hex()}') == '1')
    for v in vectors[1:]:
        name, reg, auth = v['anchor'], v['registration'], v['authentication']
        if name not in want:
            check(f'the vector {name} has a result', False)
            continue
        code, att = want[name]
        if direct and code == OK:
            # with roots: the certificates go up to them; the others fail
            if att == 2:
                att = 3
            else:
                code, att = ATTESTATION, None
        cred = bytes.fromhex(reg['credential_id'])
        s.ask(f'challenge register {reg["challenge"]} {VUSER.hex()}')
        js = reg_json(cred, bytes.fromhex(reg['clientDataJSON']), bytes.fromhex(reg['attestationObject']))
        got = s.ask(f'register {js.hex()}')
        c, rest = result(got)
        label = f'{name}{" (direct)" if direct else ""}'
        check(f'{label}: registration', c == code, f'gives {got[:120]}, wants {code}')
        if c != OK or code != OK:
            continue
        i, alg, cnt, flags, a, aaguid, user, tr = got.split(' ')[1:]
        check(f'{label}: its attestation', int(a) == att, got)
        check(f'{label}: its AAGUID', aaguid == reg['aaguid'], got)
        check(f'{label}: its user', user == VUSER.hex(), got)
        s.ask(f'challenge login {auth["challenge"]} {VUSER.hex()}')
        js = login_json(cred, bytes.fromhex(auth['clientDataJSON']), bytes.fromhex(auth['authenticatorData']),
                        bytes.fromhex(auth['signature']), None)
        got = s.ask(f'login {js.hex()}')
        check(f'{label}: sign-in', got.startswith(f'ok {i} '), got)
        # the same answer again: its challenge is gone
        got = s.ask(f'login {js.hex()}')
        check(f'{label}: sign-in twice', result(got)[0] == CHALLENGE, got)
        # a signature changed
        sig = bytearray.fromhex(auth['signature'])
        sig[len(sig) // 2] ^= 4
        s.ask(f'challenge login {auth["challenge"]} {VUSER.hex()}')
        js = login_json(cred, bytes.fromhex(auth['clientDataJSON']), bytes.fromhex(auth['authenticatorData']),
                        bytes(sig), None)
        got = s.ask(f'login {js.hex()}')
        check(f'{label}: a changed signature', result(got)[0] in (SIGNATURE, BAD), got)
        got = s.ask(f'keep {i}')
        check(f'{label}: kept and read back', got.startswith('same {'), got)
    s.close()

# --- certificates, made here ---

def tlv(tag, body):
    n = len(body)
    if n < 128:
        return bytes([tag, n]) + body
    k = (n.bit_length() + 7) // 8
    return bytes([tag, 0x80 | k]) + n.to_bytes(k, 'big') + body


def seq(*xs):
    return tlv(0x30, b''.join(xs))


def oid(x):
    return tlv(6, bytes.fromhex(x))


def x509_name(cn, ou='Authenticator Attestation'):
    rdn = lambda o, tag, v: tlv(0x31, seq(oid(o), tlv(tag, v.encode())))
    return seq(rdn('550406', 0x13, 'AA'), rdn('55040a', 0x0c, 'alang tests'), rdn('55040b', 0x0c, ou),
               rdn('550403', 0x0c, cn))


def x509_cert(serial, issuer, subject, pub, issuer_d, exts):
    spki = seq(seq(oid('2a8648ce3d0201'), oid('2a8648ce3d030107')), tlv(3, b'\x00' + pub))
    alg = seq(oid('2a8648ce3d040302'))
    validity = seq(tlv(0x18, b'20240101000000Z'), tlv(0x18, b'30240101000000Z'))
    tbs = seq(tlv(0xa0, der_int(2)), der_int(serial), alg, issuer, validity, subject, spki,
              tlv(0xa3, seq(*exts)))
    sig = der_sig(p256_ref.sign(issuer_d, hashlib.sha256(tbs).digest()))
    return seq(tbs, alg, tlv(3, b'\x00' + sig))


def ext_ca(ca):
    body = seq(tlv(1, b'\xff')) if ca else seq()
    return seq(oid('551d13'), tlv(1, b'\xff'), tlv(4, body))


def ext_aaguid(aaguid, critical=False):
    return seq(oid('2b0601040182e51c010104'), *([tlv(1, b'\xff')] if critical else []), tlv(4, tlv(4, aaguid)))


def cb_get_point(cose):
    # the x and y of an EC2 key that cb() wrote: {1: 2, 3: -7, -1: 1, -2: x, -3: y}
    i = cose.index(bytes([0x21, 0x58, 32]))
    j = cose.index(bytes([0x22, 0x58, 32]))
    return b'\x04' + cose[i + 3:i + 35] + cose[j + 3:j + 35]


ROOT_D = bytes.fromhex('11' * 31 + '01')
INTER_D = bytes.fromhex('22' * 31 + '02')
LEAF_D = bytes.fromhex('33' * 31 + '03')
ROOT_NAME = x509_name('alang test root', 'Authenticator Attestation CA')
INTER_NAME = x509_name('alang test CA', 'Authenticator Attestation CA')
ku_ca = seq(oid('551d0f'), tlv(1, b'\xff'), tlv(4, tlv(3, b'\x01\x06')))
ROOT = x509_cert(1, ROOT_NAME, ROOT_NAME, p256_ref.public(ROOT_D), ROOT_D, [ext_ca(True), ku_ca])
INTER = x509_cert(2, ROOT_NAME, INTER_NAME, p256_ref.public(INTER_D), ROOT_D, [ext_ca(True), ku_ca])


def leaf(aaguid=b'\x00' * 16, ou='Authenticator Attestation', ca=False, critical=False, with_aaguid=True, issuer=INTER):
    exts = [ext_ca(ca)] + ([ext_aaguid(aaguid, critical)] if with_aaguid else [])
    name, d = (INTER_NAME, INTER_D) if issuer is INTER else (ROOT_NAME, ROOT_D)
    return x509_cert(3, name, x509_name('alang test authenticator', ou), p256_ref.public(LEAF_D), d, exts)


def pem_of(der):
    return ('-----BEGIN CERTIFICATE-----\n' + base64.encodebytes(der).decode() + '-----END CERTIFICATE-----\n').encode()


# === A second authenticator ===

s = Session()
s.ask('rp example.org https://example.org 1 0')
s.ask('algs -8 -7 -257 -37')


def options(kind, user=b'', allow=b''):
    if kind == 'register':
        line = s.ask(f'options register {h(user)} {"ann".encode().hex()}')
    else:
        line = s.ask(f'options login {h(user)} {h(allow)}')
    o = json.loads(line)
    return o, unb64u(o['challenge'])


def make(alg=ES256, user=None, flags=0x45, transports=None, fmt='none', change=None):
    """A new passkey through options and register: (key, cred, user, the
    answer), changed by change(dict of the parts) when given."""
    user = user or bytes(rnd.randrange(256) for _ in range(16))
    o, ch = options('register', user)
    key = Key(alg)
    cred = bytes(rnd.randrange(256) for _ in range(rnd.choice([16, 32, 64])))
    p = {'cdj': client_data('webauthn.create', ch), 'flags': flags, 'rp': 'example.org', 'cred': cred,
         'raw': cred, 'fmt': fmt, 'stmt': {}, 'count': 0, 'ext': None, 'key': key.cose, 'typ': 'public-key'}
    if change:
        change(p)
    ad = auth_data(p['rp'], p['flags'], p['count'], p['cred'], p['key'], p['ext'])
    if p['fmt'] == 'packed' and not p['stmt']:
        p['stmt'] = {'alg': alg, 'sig': key.sign(ad + hashlib.sha256(p['cdj']).digest())}
    if 'att' in p:
        d, x5c = p['att']
        sig = der_sig(p256_ref.sign(d, hashlib.sha256(ad + hashlib.sha256(p['cdj']).digest()).digest()))
        if p['fmt'] == 'fido-u2f':
            pk = cb_get_point(p['key'])
            m = b'\x00' + ad[:32] + hashlib.sha256(p['cdj']).digest() + p['cred'] + pk
            sig = der_sig(p256_ref.sign(d, hashlib.sha256(m).digest()))
            p['stmt'] = {'sig': sig, 'x5c': x5c}
        else:
            p['stmt'] = {'alg': ES256, 'sig': sig, 'x5c': x5c}
    ao = cb({'fmt': p['fmt'], 'attStmt': p['stmt'], 'authData': ad})
    if 'ao' in p:
        ao = p['ao'](ao)
    got = s.ask(f'register {reg_json(cred, p["cdj"], ao, transports, p["raw"], p["typ"]).hex()}')
    return key, cred, user, got, o


def sign_in(key, cred, user, count=0, flags=0x05, want_user=b'', allow=b'', change=None):
    o, ch = options('login', want_user, allow)
    p = {'cdj': client_data('webauthn.get', ch), 'flags': flags, 'rp': 'example.org', 'count': count,
         'user': user, 'cred': cred, 'raw': cred, 'ext': None}
    if change:
        change(p)
    ad = auth_data(p['rp'], p['flags'], p['count'], ext=p['ext'])
    sig = key.sign(ad + hashlib.sha256(p['cdj']).digest())
    if 'sig' in p:
        sig = p['sig'](sig)
    return s.ask(f'login {login_json(p["cred"], p["cdj"], ad, sig, p["user"], p["raw"]).hex()}')


# the options
o, ch = options('register', b'\x07\x08')
check('options: rp', o['rp'] == {'id': 'example.org', 'name': 'Example'}, str(o))
check('options: user', o['user'] == {'id': b64u(b'\x07\x08'), 'name': 'ann', 'displayName': 'Ann Example'}, str(o))
check('options: algorithms', [p['alg'] for p in o['pubKeyCredParams']] == [-8, -7, -257, -37], str(o))
check('options: a challenge of 32 bytes', len(ch) == 32)
check('options: a passkey', o['authenticatorSelection']['residentKey'] == 'required', str(o))
check('options: attestation none', o['attestation'] == 'none', str(o))
o2, ch2 = options('register', b'\x07\x08')
check('options: a new challenge each time', ch != ch2)
o, ch = options('login')
check('options of sign-in', o['rpId'] == 'example.org' and o['allowCredentials'] == []
      and o['userVerification'] == 'preferred' and len(ch) == 32, str(o))
check('passkey_apple_site', s.ask('apple ABCDE12345.org.alang.passkey') ==
      '{"webcredentials":{"apps":["ABCDE12345.org.alang.passkey"]}}')

for alg in (ES256, EDDSA, RS256, PS256):
    for fmt in ('none', 'packed'):
        key, cred, user, got, o = make(alg, fmt=fmt, transports=['internal', 'hybrid'])
        c, rest = result(got)
        check(f'{alg} {fmt}: registration', c == OK, got)
        if c != OK:
            continue
        w = got.split(' ')
        i = w[1]
        check(f'{alg} {fmt}: what it keeps', w[2] == str(alg) and w[3] == '0' and w[4] == str(0x45)
              and w[5] == ('1' if fmt == 'packed' else '0') and w[7] == user.hex() and w[8] == 'internal,hybrid', got)
        got = sign_in(key, cred, user)
        check(f'{alg} {fmt}: sign-in with any passkey', got == f'ok {i} 0 5', got)
        got = sign_in(key, cred, user, want_user=user, allow=cred)
        check(f'{alg} {fmt}: sign-in of the user', got == f'ok {i} 0 5', got)
        got = sign_in(key, cred, None, want_user=user)
        check(f'{alg} {fmt}: sign-in of the user without userHandle', got == f'ok {i} 0 5', got)
        got = sign_in(key, cred, user, change=lambda p: p.update(sig=lambda x: x[:-1] + bytes([x[-1] ^ 1])))
        check(f'{alg} {fmt}: a changed signature', result(got)[0] in (SIGNATURE, BAD), got)

# registrations with one thing wrong
cases = [
    ('another origin', lambda p: p.update(cdj=p['cdj'].replace(b'example.org', b'example.com')), ORIGIN),
    ('another port', lambda p: p.update(cdj=p['cdj'].replace(b'example.org', b'example.org:8443')), ORIGIN),
    ('http', lambda p: p.update(cdj=p['cdj'].replace(b'https:', b'http:')), ORIGIN),
    ('crossOrigin', lambda p: p.update(cdj=p['cdj'].replace(b'"crossOrigin":false', b'"crossOrigin":true')), ORIGIN),
    ('the type of sign-in', lambda p: p.update(cdj=p['cdj'].replace(b'webauthn.create', b'webauthn.get')), TYPE),
    ('another challenge', lambda p: p.update(cdj=client_data('webauthn.create', b'\x01' * 32)), CHALLENGE),
    ('another RP ID', lambda p: p.update(rp='example.com'), RP),
    ('not present', lambda p: p.update(flags=0x44), USER),
    ('BS without BE', lambda p: p.update(flags=0x55), BAD),
    ('no credential (AT)', lambda p: p.update(flags=0x05), BAD),
    ('rawId not id', lambda p: p.update(raw=b'\x00' + p['raw']), BAD),
    ('another credential ID', lambda p: p.update(cred=b'\x01' + p['cred'][1:]), CREDENTIAL),
    ('not public-key', lambda p: p.update(typ='password'), BAD),
    ('a byte behind the authenticator data', lambda p: p.update(ext=b'\x00'), BAD),
    ('extensions without ED', lambda p: p.update(ext=cb({'credProtect': 1})), BAD),
    ('extensions with ED', lambda p: p.update(ext=cb({'credProtect': 1}), flags=0xc5), OK),
    ('a key of an algorithm not offered', lambda p: p.update(key=cb({1: 2, 3: ES384, -1: 2, -2: b'\x01' * 48, -3: b'\x01' * 48})), KEY),
    ('a key of P-384 as ES256', lambda p: p.update(key=cb({1: 2, 3: ES256, -1: 2, -2: b'\x01' * 48, -3: b'\x01' * 48})), KEY),
    ('a key without alg', lambda p: p.update(key=cb({1: 2, -1: 1, -2: b'\x01' * 32, -3: b'\x01' * 32})), KEY),
    ('a key with alg twice', lambda p: p.update(key=p['key'][:1].replace(b'\xa5', b'\xa6') + p['key'][1:] + cb(3) + cb(-8)), KEY),
    ('a short RSA key', lambda p: p.update(key=cb({1: 3, 3: RS256, -1: b'\xc1' * 128, -2: b'\x01\x00\x01'})), KEY),
    ('a statement in none', lambda p: p.update(stmt={'x': 1}), ATTESTATION),
    ('a self attestation of another alg', lambda p: p.update(fmt='packed', stmt={'alg': EDDSA, 'sig': b'\x00' * 64}), ATTESTATION),
    ('a self attestation that does not hold', lambda p: p.update(fmt='packed', stmt={'alg': ES256, 'sig': der_sig(b'\x01' * 64)}), ATTESTATION),
    ('fido-u2f without x5c', lambda p: p.update(fmt='fido-u2f', stmt={'sig': b'\x00'}), ATTESTATION),
    ('a format not read here', lambda p: p.update(fmt='tpm', stmt={'ver': '2.0'}), OK),
    ('an attestation object cut', lambda p: p.update(ao=lambda a: a[:-1]), BAD),
    ('an attestation object with more', lambda p: p.update(ao=lambda a: a + b'\x00'), BAD),
]
for name, change, code in cases:
    key, cred, user, got, o = make(ES256, change=change)
    c, rest = result(got)
    check(f'registration, {name}', c == code, got)

# a challenge is answered once, and not after its time
key = Key(ES256)
o, ch = options('register', b'\x42')
cred = b'\x33' * 16
ad = auth_data(flags=0x45, cred=cred, key=key.cose)
cdj = client_data('webauthn.create', ch)
js = reg_json(cred, cdj, cb({'fmt': 'none', 'attStmt': {}, 'authData': ad}))
check('registration once', result(s.ask(f'register {js.hex()}'))[0] == OK)
check('registration twice', result(s.ask(f'register {js.hex()}'))[0] == CHALLENGE)
o, ch = options('register', b'\x42')
cdj = client_data('webauthn.create', ch)
js = reg_json(b'\x34' * 16, cdj, cb({'fmt': 'none', 'attStmt': {}, 'authData': auth_data(flags=0x45, cred=b'\x34' * 16, key=key.cose)}))
s.ask('expire')
check('registration after the time', result(s.ask(f'register {js.hex()}'))[0] == CHALLENGE)
o, ch = options('login')
cdj = client_data('webauthn.create', ch)
js = reg_json(b'\x35' * 16, cdj, cb({'fmt': 'none', 'attStmt': {}, 'authData': auth_data(flags=0x45, cred=b'\x35' * 16, key=key.cose)}))
check('registration with a challenge of sign-in', result(s.ask(f'register {js.hex()}'))[0] == CHALLENGE)
# escapes in the client data
o, ch = options('register', b'\x42')
cdj = ('{"type":"webauthn.create","challenge":"%s","origin":"https:\\/\\/example\\u002eorg"}' % b64u(ch)).encode()
js = reg_json(b'\x36' * 16, cdj, cb({'fmt': 'none', 'attStmt': {}, 'authData': auth_data(flags=0x45, cred=b'\x36' * 16, key=key.cose)}))
check('registration with escapes in the client data', result(s.ask(f'register {js.hex()}'))[0] == OK)
# the challenge in base64 (+ and / for - and _) is no text of base64url.
# About one challenge in four has neither - nor _ in base64url, which
# would leave nothing to change: new options until one has.
for _ in range(64):
    o, ch = options('register', b'\x42')
    if '-' in b64u(ch) or '_' in b64u(ch):
        break
check('a challenge with - or _ in base64url', '-' in b64u(ch) or '_' in b64u(ch), b64u(ch))
ad = auth_data(flags=0x45, cred=b'\x37' * 16, key=key.cose)
cdj = client_data('webauthn.create', ch)
bad = cdj.replace(b'_', b'/').replace(b'-', b'+')
js = reg_json(b'\x37' * 16, bad, cb({'fmt': 'none', 'attStmt': {}, 'authData': ad}))
got = s.ask(f'register {js.hex()}')
check('registration with the challenge in base64', result(got)[0] == BAD, got)
# which did not use the challenge up
js = reg_json(b'\x37' * 16, cdj, cb({'fmt': 'none', 'attStmt': {}, 'authData': ad}))
got = s.ask(f'register {js.hex()}')
check('registration with the challenge in base64url after it', result(got)[0] == OK, got)
for bad in (b'', b'{', b'[]', b'{"id":1}', b'{"id":"AA","rawId":"AA","type":"public-key","response":{}}', b'\xff\xfe'):
    check(f'registration of {bad!r}', result(s.ask(f'register {h(bad)}'))[0] == BAD)

# sign-in with one thing wrong
key, cred, user, got, o = make(ES256)
i = got.split(' ')[1]
key2, cred2, user2, got2, o2 = make(EDDSA)
i2 = got2.split(' ')[1]
signin_cases = [
    ('another origin', lambda p: p.update(cdj=p['cdj'].replace(b'example.org', b'evil.example')), ORIGIN),
    ('the type of registration', lambda p: p.update(cdj=p['cdj'].replace(b'webauthn.get', b'webauthn.create')), TYPE),
    ('another challenge', lambda p: p.update(cdj=client_data('webauthn.get', b'\x02' * 32)), CHALLENGE),
    ('another RP ID', lambda p: p.update(rp='example.net'), RP),
    ('not present', lambda p: p.update(flags=0x04), USER),
    ('BE now', lambda p: p.update(flags=0x0d), BAD),
    ('attested data', lambda p: p.update(flags=0x45), BAD),
    ('another user', lambda p: p.update(user=user2), CREDENTIAL),
    ('no user', lambda p: p.update(user=None), CREDENTIAL),
    ('a null user', lambda p: p.update(user='null'), CREDENTIAL),
    ('rawId not id', lambda p: p.update(raw=cred2), BAD),
    ('a passkey not here', lambda p: p.update(cred=b'\x99' * 16, raw=b'\x99' * 16), 'unknown'),
]
for name, change, code in signin_cases:
    got = sign_in(key, cred, user, change=change)
    if code == 'unknown':
        check(f'sign-in, {name}', got == 'unknown', got)
    else:
        check(f'sign-in, {name}', result(got)[0] == code, got)
# the options were for another user
got = sign_in(key, cred, user, want_user=user2)
check('sign-in, the options were for another user', result(got)[0] == CREDENTIAL, got)
got = sign_in(key2, cred2, user2, want_user=user2)
check('sign-in, the options were for this user', got == f'ok {i2} 0 5', got)
# counters
got = sign_in(key, cred, user, count=5)
check('counter 5', got == f'ok {i} 5 5', got)
got = sign_in(key, cred, user, count=5)
check('counter 5 again', result(got)[0] == COUNTER, got)
got = sign_in(key, cred, user, count=4)
check('counter 4', result(got)[0] == COUNTER, got)
got = sign_in(key, cred, user, count=0)
check('counter 0 after 5', result(got)[0] == COUNTER, got)
got = sign_in(key, cred, user, count=6, flags=0x05)
check('counter 6', got == f'ok {i} 6 5', got)
got = s.ask(f'keep {i}')
check('kept with its counter', got.startswith('same {') and '"count":6' in got, got)
# the user verified, when the site wants it
s.ask('rp example.org https://example.org 2 0')
s.ask('origin http://localhost:8080')
key, cred, user, got, o = make(ES256, flags=0x41)
check('registration without UV, required', result(got)[0] == USER, got)
key, cred, user, got, o = make(ES256, flags=0x45)
check('registration with UV, required', result(got)[0] == OK, got)
i = got.split(' ')[1]
check('options: UV required', o['authenticatorSelection']['userVerification'] == 'required', str(o))
got = sign_in(key, cred, user, flags=0x01)
check('sign-in without UV, required', result(got)[0] == USER, got)
got = sign_in(key, cred, user, flags=0x05, change=lambda p: p.update(cdj=p['cdj'].replace(b'https://example.org', b'http://localhost:8080')))
check('sign-in from the second origin', got == f'ok {i} 0 5', got)
# attestation wanted: none is refused
s.ask('rp example.org https://example.org 1 1')
key, cred, user, got, o = make(ES256)
check('attestation wanted, none given', result(got)[0] == ATTESTATION, got)
check('options: attestation direct', o['attestation'] == 'direct', str(o))
key, cred, user, got, o = make(ES256, fmt='tpm', change=lambda p: p.update(stmt={'ver': '2.0'}))
check('attestation wanted, a format not read here', result(got)[0] == ATTESTATION, got)

# attestation by certificates made here: a leaf of an intermediate CA of
# a root, the AAGUID in the leaf (all zeros here, as in the authenticator
# data of make)
for direct, roots, chain, lf, code, att, name in [
    (0, None, 'leaf', leaf(), OK, 2, 'packed, a certificate'),
    (0, None, 'leaf+ca', leaf(), OK, 2, 'packed, a chain'),
    (0, ROOT, 'leaf+ca', leaf(), OK, 3, 'packed, a chain up to the root'),
    (0, ROOT, 'leaf', leaf(), OK, 2, 'packed, a chain without its CA'),
    (1, ROOT, 'leaf+ca', leaf(), OK, 3, 'packed, direct, a chain up to the root'),
    (1, ROOT, 'leaf', leaf(), ATTESTATION, None, 'packed, direct, a chain without its CA'),
    (1, None, 'leaf', leaf(), OK, 2, 'packed, direct, without roots'),
    (1, ROOT, 'leaf', leaf(issuer=ROOT), OK, 3, 'packed, direct, a leaf of the root'),
    (0, None, 'leaf', leaf(aaguid=b'\x01' * 16), ATTESTATION, None, 'packed, another AAGUID'),
    (0, None, 'leaf', leaf(with_aaguid=False), OK, 2, 'packed, no AAGUID in the certificate'),
    (0, None, 'leaf', leaf(critical=True), ATTESTATION, None, 'packed, a critical AAGUID'),
    (0, None, 'leaf', leaf(ou='Authenticator'), ATTESTATION, None, 'packed, another unit'),
    (0, None, 'leaf', leaf(ca=True), ATTESTATION, None, 'packed, a CA'),
    (0, None, 'leaf', leaf()[:-1], ATTESTATION, None, 'packed, a certificate cut short'),
    (0, None, 'leaf', leaf()[:-1] + b'\x00', OK, 2, 'packed, the signature of the certificate changed, no roots'),
    (1, ROOT, 'leaf+ca', leaf()[:-1] + b'\x00', ATTESTATION, None, 'packed, the signature of the certificate changed'),
    (0, None, 'leaf', leaf(), OK, 2, 'fido-u2f'),
    (0, None, 'leaf+ca', leaf(), ATTESTATION, None, 'fido-u2f, two certificates'),
    (1, ROOT, 'leaf', leaf(issuer=ROOT), OK, 3, 'fido-u2f, direct, a leaf of the root'),
]:
    s.ask(f'rp example.org https://example.org 1 {direct}')
    if roots is not None:
        s.ask(f'roots {pem_of(roots).hex()}')
    x5c = [lf] + ([INTER] if chain == 'leaf+ca' else [])
    fmt = 'fido-u2f' if name.startswith('fido-u2f') else 'packed'
    key, cred, user, got, o = make(ES256, fmt=fmt, change=lambda p: p.update(att=(LEAF_D, x5c)))
    c, rest = result(got)
    check(f'attestation, {name}', c == code and (att is None or got.split(' ')[5] == str(att)), got)
# the signature of the attestation changed
s.ask('rp example.org https://example.org 1 0')
key, cred, user, got, o = make(ES256, fmt='packed', change=lambda p: p.update(att=(INTER_D, [leaf()])))
check('attestation, signed by another key', result(got)[0] == ATTESTATION, got)
s.close()

print(f'passkey: {count} checks, {fails} failed' if fails else f'passkey: {count} checks passed')
sys.exit(1 if fails else 0)
