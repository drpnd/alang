#!/usr/bin/env python3
"""The server of examples/passkey over HTTP, with an authenticator written
here (P-256 of lib/tests/p256_ref.py): accounts made with a passkey, a
name that is taken, signing in with any passkey and with the passkeys of
a name, the session, a passkey more for an account, a passkey of another
server, the answers once only, the accounts kept in a file and read again
by a new server, the file apple-app-site-association, and the page.

    check.py WORK PORT     (WORK has passkey_server and site/ of build.sh)"""
import base64, hashlib, json, os, subprocess, sys, time, urllib.request, urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', '..', '..', 'lib', 'tests'))
import p256_ref

work, port = sys.argv[1], int(sys.argv[2])
base = f'http://127.0.0.1:{port}'
origin = f'http://localhost:{port}'
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL examples/passkey: {name} {more}')


def b64u(b):
    return base64.urlsafe_b64encode(b).decode().rstrip('=')


def unb64u(t):
    return base64.urlsafe_b64decode(t + '=' * (-len(t) % 4))


def cb_head(major, n):
    if n < 24:
        return bytes([major << 5 | n])
    for info, size in ((24, 1), (25, 2), (26, 4), (27, 8)):
        if n < 1 << (8 * size):
            return bytes([major << 5 | info]) + n.to_bytes(size, 'big')


def cb(x):
    if isinstance(x, int):
        return cb_head(0, x) if x >= 0 else cb_head(1, -1 - x)
    if isinstance(x, bytes):
        return cb_head(2, len(x)) + x
    if isinstance(x, str):
        return cb_head(3, len(x.encode())) + x.encode()
    if isinstance(x, dict):
        return cb_head(5, len(x)) + b''.join(cb(k) + cb(v) for k, v in x.items())
    raise TypeError(x)


def der_sig(rs):
    def i(v):
        b = v.to_bytes((v.bit_length() + 8) // 8, 'big')
        return bytes([2, len(b)]) + b
    body = i(int.from_bytes(rs[:32], 'big')) + i(int.from_bytes(rs[32:], 'big'))
    return bytes([0x30, len(body)]) + body


def ask(path, body=b'', token='', method='POST'):
    """(status, JSON or text) of a request."""
    headers = {'Authorization': 'Bearer ' + token} if token else {}
    r = urllib.request.Request(base + path, data=body if method == 'POST' else None, headers=headers, method=method)
    try:
        with urllib.request.urlopen(r, timeout=10) as a:
            status, data = a.status, a.read()
    except urllib.error.HTTPError as e:
        status, data = e.code, e.read()
    try:
        return status, json.loads(data)
    except ValueError:
        return status, data


class Authenticator:
    """Passkeys of ES256, kept by RP ID; signs with the origin given."""

    def __init__(self, rp='localhost'):
        self.rp = rp
        self.keys = {}          # credential ID -> (secret, user handle, count)
        self.n = 0

    def create(self, o, origin=origin):
        self.n += 1
        d = hashlib.sha256(b'key %d' % self.n).digest()
        cred = hashlib.sha256(b'cred %d' % self.n).digest()[:16]
        pk = p256_ref.public(d)
        user = unb64u(o['user']['id'])
        self.keys[cred] = [d, user, 0]
        cdj = json.dumps({'type': 'webauthn.create', 'challenge': o['challenge'], 'origin': origin}).encode()
        cose = cb({1: 2, 3: -7, -1: 1, -2: pk[1:33], -3: pk[33:]})
        ad = (hashlib.sha256(self.rp.encode()).digest() + bytes([0x45]) + b'\0\0\0\0' + b'\0' * 16
              + len(cred).to_bytes(2, 'big') + cred + cose)
        ao = cb({'fmt': 'none', 'attStmt': {}, 'authData': ad})
        return json.dumps({'id': b64u(cred), 'rawId': b64u(cred), 'type': 'public-key',
                           'response': {'clientDataJSON': b64u(cdj), 'attestationObject': b64u(ao),
                                        'transports': ['internal']}}).encode(), cred

    def get(self, o, cred=None, origin=origin):
        allow = [unb64u(c['id']) for c in o['allowCredentials']]
        if cred is None:
            cred = allow[0] if allow else next(iter(self.keys))
        d, user, count = self.keys[cred]
        cdj = json.dumps({'type': 'webauthn.get', 'challenge': o['challenge'], 'origin': origin}).encode()
        ad = hashlib.sha256(self.rp.encode()).digest() + bytes([0x05]) + b'\0\0\0\0'
        sig = der_sig(p256_ref.sign(d, hashlib.sha256(ad + hashlib.sha256(cdj).digest()).digest()))
        return json.dumps({'id': b64u(cred), 'rawId': b64u(cred), 'type': 'public-key',
                           'response': {'clientDataJSON': b64u(cdj), 'authenticatorData': b64u(ad),
                                        'signature': b64u(sig), 'userHandle': b64u(user)}}).encode()


def start(*more):
    p = subprocess.Popen([os.path.join(work, 'passkey_server'), str(port), '--site', os.path.join(work, 'site'),
                          '--keep', os.path.join(work, 'accounts'), '--app', 'ABCDE12345.org.alang.passkey', *more],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for _ in range(100):
        try:
            urllib.request.urlopen(base + '/me', timeout=1)
        except urllib.error.HTTPError:
            return p
        except OSError:
            time.sleep(0.05)
    sys.exit('FAIL examples/passkey: the server does not answer')


server = start()
try:
    a = Authenticator()
    # a new account
    st, o = ask('/register/options', b'ann')
    check('options of a new account', st == 200 and o['user']['name'] == 'ann' and o['rp']['id'] == 'localhost', str(o))
    js, cred = a.create(o)
    st, r = ask('/register', js)
    check('the account is made', st == 200 and r['user'] == 'ann' and r['passkeys'] == 1, str(r))
    token = r.get('token', '')
    st, r2 = ask('/register', js)
    check('the same answer again', st == 400 and 'challenge' in r2.get('error', ''), str(r2))
    st, r = ask('/register/options', b'ann')
    check('the name is taken', st == 409, str(r))
    for bad in (b'', b'x' * 65, b'a\nb'):
        st, r = ask('/register/options', bad)
        check(f'a name that is not right: {bad[:8]!r}', st == 400, str(r))
    # the session
    st, r = ask('/me', token=token, method='GET')
    check('the session', st == 200 and r == {'user': 'ann', 'passkeys': 1}, str(r))
    st, r = ask('/me', token='nothing', method='GET')
    check('no session', st == 401, str(r))
    # signing in with any passkey, then with the passkeys of a name
    st, o = ask('/login/options')
    check('options of a sign-in', st == 200 and o['allowCredentials'] == [], str(o))
    st, r = ask('/login', a.get(o, cred))
    check('signed in with any passkey', st == 200 and r['user'] == 'ann', str(r))
    st, o = ask('/login/options', b'ann')
    check('options of a sign-in of ann', st == 200 and [c['id'] for c in o['allowCredentials']] == [b64u(cred)], str(o))
    st, r = ask('/login', a.get(o))
    check('signed in as ann', st == 200 and r['user'] == 'ann', str(r))
    token = r.get('token', '')
    st, r = ask('/login/options', b'bob')
    check('no account bob', st == 404, str(r))
    # a passkey more for ann, with her session; a second authenticator
    b = Authenticator()
    b.n = 100
    st, o = ask('/register/options', b'', token=token)
    check('options of a passkey more', st == 200 and o['user']['name'] == 'ann'
          and [c['id'] for c in o['excludeCredentials']] == [b64u(cred)], str(o))
    js, cred2 = b.create(o)
    st, r = ask('/register', js)
    check('a passkey more', st == 200 and r['user'] == 'ann' and r['passkeys'] == 2, str(r))
    st, o = ask('/login/options')
    st, r = ask('/login', b.get(o, cred2))
    check('signed in with the second passkey', st == 200 and r['user'] == 'ann', str(r))
    # bob, and a passkey of another server
    st, o = ask('/register/options', b'bob')
    js, cred3 = a.create(o)
    st, r = ask('/register', js)
    check('the account bob', st == 200 and r['user'] == 'bob', str(r))
    st, o = ask('/login/options', b'ann')
    st, r = ask('/login', a.get(o, cred3))
    check('a passkey of bob for ann', st == 401, str(r))
    c = Authenticator('evil.example')
    st, o = ask('/register/options', b'eve')
    js, _ = c.create(o)
    st, r = ask('/register', js)
    check('a passkey for another RP ID', st == 400 and 'RP ID' in r.get('error', ''), str(r))
    st, o = ask('/register/options', b'eve')
    js, _ = a.create(o, origin='https://evil.example')
    st, r = ask('/register', js)
    check('a page of another origin', st == 400 and 'origin' in r.get('error', ''), str(r))
    st, o = ask('/login/options')
    st, r = ask('/login', a.get(o, cred, origin='https://evil.example'))
    check('a sign-in from another origin', st == 400, str(r))
    # the file of apple-app-site-association, the page, no CORS
    st, r = ask('/.well-known/apple-app-site-association', method='GET')
    check('apple-app-site-association', st == 200 and r == {'webcredentials': {'apps': ['ABCDE12345.org.alang.passkey']}}, str(r))
    with urllib.request.urlopen(base + '/', timeout=5) as page:
        html = page.read()
        check('the page', b'web.wasm' in html and page.headers.get('Access-Control-Allow-Origin') is None)
    with urllib.request.urlopen(base + '/web.wasm', timeout=5) as w:
        check('the program of the page', w.read()[:4] == b'\0asm' and w.headers['Content-Type'] == 'application/wasm')
finally:
    server.terminate()
    server.wait()

# a new server reads the accounts that the first kept
server = start()
try:
    st, o = ask('/login/options', b'ann')
    check('the accounts are kept', st == 200 and len(o['allowCredentials']) == 2, str(o))
    st, r = ask('/login', a.get(o))
    check('signed in after a new start', st == 200 and r['user'] == 'ann' and r['passkeys'] == 2, str(r))
finally:
    server.terminate()
    server.wait()

print(f'examples/passkey: {count} checks, {fails} failed' if fails else f'examples/passkey: {count} checks passed')
sys.exit(1 if fails else 0)
