#!/usr/bin/env python3
"""Check lib/ldap.al (lib/tests/ldap_test.al): its filters against an
encoder of RFC 4515 written here, its matching against an evaluator
written here, LDIF and passwords against Python's base64 and hashlib and
the Argon2id of argon2_ref.py; its server with a client of raw BER written
here (binds, searches with every kind of filter, scopes, attributes, size
limits, compares, changes by the administrator and refusals, the root
DSE, "Who am I?", StartTLS, messages that are wrong), with the clients
of OpenLDAP where they are installed (ldapsearch, ldapwhoami, ldapcompare,
ldapmodify, over StartTLS and ldaps too); its client against its server,
and against slapd where macOS has one (anonymous searches: Apple's slapd
takes no simple bind).

    ldap_check.py LDAP_TEST PORT       (PORT and the three above it)
"""
import atexit, base64, hashlib, os, random, re, shutil, socket, subprocess, sys, tempfile, time

prog, port = sys.argv[1], int(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
chain, key, ca = (os.path.join(here, 'tls', f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
fails = count = 0
rnd = random.Random(4511)
h = lambda b: (b.encode() if isinstance(b, str) else b).hex() or '-'
work = tempfile.mkdtemp(prefix='ldap-check-')
procs = []


@atexit.register
def stop_all():
    for p in procs:
        if p.poll() is None:
            p.kill()
    shutil.rmtree(work, ignore_errors=True)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL ldap: {name} {more}')


def local(*steps):
    r = subprocess.run([prog, 'local'], input=('\n'.join(steps) + '\n').encode(), capture_output=True, timeout=120)
    return r.stdout.decode().split('\n')[:-1]


def client(p, mode, *steps, roots='-'):
    r = subprocess.run([prog, 'client', '127.0.0.1', str(p), mode, roots], input=('\n'.join(steps) + '\n').encode(),
                       capture_output=True, timeout=120)
    return r.stdout.decode().split('\n')[:-1]


# === BER, written here ===

def tlv(tag, content):
    n = len(content)
    if n < 128:
        head = bytes([tag, n])
    else:
        k = (n.bit_length() + 7) // 8
        head = bytes([tag, 0x80 | k]) + n.to_bytes(k, 'big')
    return head + content


def ber_int(v, tag=0x02):
    k = 1
    while not (-(1 << (8 * k - 1)) <= v < (1 << (8 * k - 1))):
        k += 1
    return tlv(tag, v.to_bytes(k, 'big', signed=True))


def octets(v, tag=0x04):
    return tlv(tag, v.encode() if isinstance(v, str) else v)


def read_tlv(b, i):
    tag, n = b[i], b[i + 1]
    i += 2
    if n & 0x80:
        k = n & 0x7f
        n = int.from_bytes(b[i:i + k], 'big')
        i += k
    return tag, b[i:i + n], i + n


def children(b):
    out, i = [], 0
    while i < len(b):
        t, v, i = read_tlv(b, i)
        out.append((t, v))
    return out


def unesc(v):
    return re.sub(rb'\\([0-9a-fA-F]{2})', lambda m: bytes([int(m.group(1), 16)]), v.encode() if isinstance(v, str) else v)


def filter_ber(t):
    """RFC 4515, a second encoder."""
    t = t.strip()
    if not t.startswith('('):
        t = '(' + t + ')'
    f, i = _filter(t, 0)
    if i != len(t):
        raise ValueError('trailing')
    return f


def _filter(t, i):
    if t[i] != '(':
        raise ValueError('(')
    i += 1
    c = t[i]
    if c in '&|':
        parts = []
        i += 1
        while t[i] == '(':
            f, i = _filter(t, i)
            parts.append(f)
        if t[i] != ')':
            raise ValueError(')')
        return tlv(0xA0 if c == '&' else 0xA1, b''.join(parts)), i + 1
    if c == '!':
        f, i = _filter(t, i + 1)
        if t[i] != ')':
            raise ValueError(')')
        return tlv(0xA2, f), i + 1
    j = t.index(')', i)
    item = t[i:j]
    m = re.match(r'^([^=~<>:()*]*)(?::(dn))?(?::([^:=]+))?:=(.*)$', item)
    if m and ':' in item.split('=')[0]:
        attr, dn, rule, val = m.groups()
        body = (octets(rule, 0x81) if rule else b'') + (octets(attr, 0x82) if attr else b'') + octets(unesc(val), 0x83) + (b'\x84\x01\xff' if dn else b'')
        return tlv(0xA9, body), j + 1
    m = re.match(r'^([^=~<>()*]+)(~=|>=|<=|=)(.*)$', item)
    if not m:
        raise ValueError('item')
    attr, op, val = m.groups()
    if op == '=' and val == '*':
        return octets(attr, 0x87), j + 1
    if op == '=' and '*' in val:
        pieces = val.split('*')
        subs = b''
        if pieces[0]:
            subs += octets(unesc(pieces[0]), 0x80)
        for p in pieces[1:-1]:
            if p:
                subs += octets(unesc(p), 0x81)
        if pieces[-1]:
            subs += octets(unesc(pieces[-1]), 0x82)
        return tlv(0xA4, octets(attr) + tlv(0x30, subs)), j + 1
    tag = {'=': 0xA3, '~=': 0xA8, '>=': 0xA5, '<=': 0xA6}[op]
    return tlv(tag, octets(attr) + octets(unesc(val))), j + 1


# === Entries and their matching, written here ===

entries_ldif = '''version: 1

dn: dc=example,dc=org
objectClass: dcObject
objectClass: organization
o: Example
dc: example

dn: ou=people,dc=example,dc=org
objectClass: organizationalUnit
ou: people

dn: uid=ann,ou=people,dc=example,dc=org
objectClass: inetOrgPerson
uid: ann
cn: Ann Example
sn: Example
mail: ann@example.org
mail: a.example@example.org
uidNumber: 1001
description: Likes  lunch   at noon
userPassword: secret

dn: uid=bob,ou=people,dc=example,dc=org
objectClass: inetOrgPerson
uid: bob
cn: Bob Builder
sn: Builder
mail: bob@example.net
uidNumber: 999
userPassword: {SSHA256}''' + base64.b64encode(hashlib.sha256(b'pass word' + b'12345678').digest() + b'12345678').decode() + '''

dn: uid=cy,ou=people,dc=example,dc=org
objectClass: inetOrgPerson
uid: cy
cn:: ''' + base64.b64encode('Cyrille Ébert'.encode()).decode() + '''
sn: Ebert
mail: cy@example.net
uidNumber: 1500
userPassword: {SHA512}''' + base64.b64encode(hashlib.sha512(b'cy pass').digest()).decode() + '''

dn: ou=groups,dc=example,dc=org
objectClass: organizationalUnit
ou: groups

dn: cn=staff,ou=groups,dc=example,dc=org
objectClass: groupOfNames
cn: staff
member: uid=ann,ou=people,dc=example,dc=org
member: uid=bob,ou=people,dc=example,dc=org
'''


def parse_ldif(t):
    """A second reader of LDIF: (dn, [(name, value bytes)])."""
    out, cur = [], None
    lines = []
    for raw in t.split('\n'):
        if raw.startswith(' ') and lines:
            lines[-1] += raw[1:]
        else:
            lines.append(raw)
    for l in lines + ['']:
        if not l:
            if cur:
                out.append(cur)
            cur = None
            continue
        if l.startswith('#') or l.startswith('version:'):
            continue
        name, _, rest = l.partition(':')
        if rest.startswith(':'):
            val = base64.b64decode(rest[1:].strip())
        else:
            val = rest.lstrip(' ').encode()
        if name == 'dn':
            cur = (val.decode(), [])
        else:
            cur[1].append((name, val))
    return out


entries = parse_ldif(entries_ldif)


def prep(name, v):
    if name.lower() == 'userpassword':
        return v
    return b' '.join(v.split()).lower()


def vals(e, name):
    return [v for n, v in e[1] if n.lower() == name.lower()]


def order(a, b):
    if a.isdigit() and b.isdigit() and len(a) < 19 and len(b) < 19:
        a, b = int(a), int(b)
    return (a > b) - (a < b)


def evaluate(e, f):
    """True, False or None (undefined); an entry without the attribute
    gives False, as OpenLDAP has it for a type it knows."""
    tag, body, _ = read_tlv(f, 0)
    if tag in (0xA0, 0xA1):
        rs = [evaluate(e, tlv(t, v)) for t, v in children(body)]
        if tag == 0xA0:
            return False if False in rs else (None if None in rs else True)
        return True if True in rs else (None if None in rs else False)
    if tag == 0xA2:
        r = evaluate(e, body)
        return None if r is None else not r
    if tag == 0x87:
        return bool(vals(e, body.decode()))
    if tag in (0xA3, 0xA5, 0xA6, 0xA8):
        (_, a), (_, v) = children(body)
        vs = vals(e, a.decode())
        pv = prep(a.decode(), v)
        for x in vs:
            o = order(prep(a.decode(), x), pv)
            if (tag in (0xA3, 0xA8) and o == 0) or (tag == 0xA5 and o >= 0) or (tag == 0xA6 and o <= 0):
                return True
        return False
    if tag == 0xA4:
        (_, a), (_, sq) = children(body)
        vs = vals(e, a.decode())
        rx = ''
        for t, v in children(sq):
            p = re.escape(v.lower().decode('latin-1'))
            rx += ('^' + p if t == 0x80 else ('.*' + p if t == 0x81 else '.*' + p + '$'))
        return any(re.match(rx, prep(a.decode(), x).decode('latin-1'), re.S) for x in vs)
    if tag == 0xA9:
        d = dict(children(body))
        a, v = d.get(0x82, b'').decode(), d.get(0x83, b'')
        vs = vals(e, a)
        if a:
            r = any(prep(a, x) == prep(a, v) for x in vs)
        else:
            r = any(prep(n, x) == prep(n, v) for n, x in e[1])
        if r is not True and d.get(0x84) and a:
            rdns = [x.strip().lower() for x in e[0].split(',')]
            if f'{a.lower()}={prep(a, v).decode()}' in rdns:
                r = True
        return r
    raise ValueError(hex(tag))


def norm(dn):
    return ','.join('='.join(x.strip() for x in part.split('=')) for part in dn.split(',')).lower() if dn else ''


def in_scope(dn, base, scope):
    d, b = norm(dn), norm(base)
    if scope == 0:
        return d == b
    if scope == 1:
        return d.partition(',')[2] == b if b else (',' not in d and d != '')
    return d == b or not b or d.endswith(',' + b)


def expect(base, scope, f, attrs=None, types_only=False):
    """The entries (dn, sorted [(name lower, value)]) the server should give."""
    out = []
    fb = filter_ber(f)
    for e in entries:
        if in_scope(e[0], base, scope) and evaluate(e, fb) is True:
            want = [(n.lower(), v) for n, v in e[1] if n.lower() != 'userpassword'
                    and (not attrs or '*' in attrs or n.lower() in [a.lower() for a in attrs])]
            if attrs == ['1.1']:
                want = []
            out.append((e[0], sorted(want)))
    return out


# === Filters ===

filters = ['(uid=ann)', 'uid=ann', '(&(objectClass=inetOrgPerson)(|(uid=ann)(mail=bob@*)))', '(!(uid=ann))',
           '(mail=*)', '(mail=*example.net)', '(cn=A*Ex*le)', '(cn=*u*)', '(uidNumber>=1000)', '(uidNumber<=1000)',
           '(cn~=bob builder)', '(description=likes lunch at noon)', '(cn=\\2a)', '(cn=a\\28b\\29)', '(uid:=ann)',
           '(uid:dn:=people)', '(ou:dn:=people)', '(cn:caseExactMatch:=Bob Builder)', '(:dn:2.5.13.5:=x)',
           '(&(objectClass=*)(!(|(uid=ann)(uid=bob))))', '(nosuch=1)', '(!(nosuch=1))', '(|(nosuch=1)(uid=bob))',
           '(&(nosuch=1)(uid=bob))', '(objectClass=organizationalUnit)', '(member=uid=bob,ou=people,dc=example,dc=org)',
           '(cn=Cyrille \\c3\\89bert)', '(uidNumber=999)', '(&)', '(|)']
out = local(*[f'filter {h(f)}' for f in filters])
for f, o in zip(filters, out):
    try:
        want = filter_ber(f)
    except Exception:
        want = None
    if f in ('(&)', '(|)'):
        check(f'filter {f}', o != 'bad', o)
        continue
    got = bytes.fromhex(o.split(' ')[0]) if o != 'bad' else None
    check(f'filter {f}: BER', got == want, f'{o[:60]} {(want or b"").hex()}')
    if got:
        back = bytes.fromhex(o.split(' ')[1]).decode('latin-1')
        check(f'filter {f}: as text again', filter_ber(back) == want, back)
for bad in ['(uid=ann', 'uid=ann)', '(&(uid=ann)', '((uid=ann))', '(uid=a\\zz)', '(=x)', '(uid~x)', '(uid:x)', '']:
    check(f'a filter that is not right: {bad!r}', local(f'filter {h(bad)}') == ['bad'], local(f'filter {h(bad)}'))

# === Matching ===

steps, wants = [], []
ldif_of = {}
for e in entries:
    one = f'dn: {e[0]}\n' + ''.join(f'{n}:: {base64.b64encode(v).decode()}\n' for n, v in e[1])
    for f in filters:
        if f in ('(&)', '(|)'):
            continue
        steps.append(f'match {h(one)} {h(f)}')
        r = evaluate(e, filter_ber(f))
        wants.append({True: '1', False: '0', None: '-1'}[r])
out = local(*steps)
bad = [(s, o, w) for s, o, w in zip(steps, out, wants) if o != w]
check(f'ldap_match: {len(steps)} pairs of entries and filters', not bad and len(out) == len(steps), bad[:3])

# === LDIF ===

out = local(f'ldif {h(entries_ldif)}')
again = parse_ldif(bytes.fromhex(out[0]).decode())
check('LDIF read and written again', again == entries, (again[:1], entries[:1]))
folded = 'dn: uid=long,dc=example,dc=org\ndescription: ' + 'x' * 200 + '\nmail:: ' + base64.b64encode(b' starts with a blank').decode() + '\nbin:: ' + base64.b64encode(bytes(range(256))).decode() + '\n'
out = local(f'ldif {h(folded)}')
text = bytes.fromhex(out[0]).decode()
check('LDIF: long lines folded, unsafe values in base64', all(len(l) <= 76 for l in text.split('\n')) and parse_ldif(text) == parse_ldif(folded), text[:120])
check('LDIF: folded lines read', parse_ldif(text)[0][1][0][1] == b'x' * 200)
for bad in ['mail: x\n', 'dn: a\nnocolon\n', 'dn: a\nx:< file:///etc/passwd\n', 'dn: a\ndn: b\n']:
    check(f'LDIF that is not right: {bad!r}', local(f'ldif {h(bad)}') == ['bad'])
check('LDIF with a comment and CR LF', parse_ldif(bytes.fromhex(local('ldif ' + h('# a comment\r\ndn: o=x\r\no: x\r\n'))[0]).decode()) == [('o=x', [('o', b'x')])])

# === Passwords ===

salt = os.urandom(8)
cases = [('plain', 'secret', 'secret', '1'), ('plain', 'secret', 'Secret', '0'),
         ('{SHA256}' + base64.b64encode(hashlib.sha256(b'pw').digest()).decode(), 'pw', None, '1'),
         ('{SSHA256}' + base64.b64encode(hashlib.sha256(b'pw' + salt).digest() + salt).decode(), 'pw', None, '1'),
         ('{SSHA256}' + base64.b64encode(hashlib.sha256(b'pw' + salt).digest() + salt).decode(), 'px', None, '0'),
         ('{SHA512}' + base64.b64encode(hashlib.sha512(b'pw').digest()).decode(), 'pw', None, '1'),
         ('{SSHA512}' + base64.b64encode(hashlib.sha512(b'pw' + salt).digest() + salt).decode(), 'pw', None, '1'),
         ('{SSHA512}' + base64.b64encode(hashlib.sha512(b'pw' + salt).digest() + salt).decode(), '', None, '0'),
         ('{MD5}xxxx', 'pw', None, '0'), ('{SSHA256}not base64!', 'pw', None, '0')]
try:
    import argon2_ref
    a_salt = b'saltsaltsalt1234'
    tag = argon2_ref.argon2id(b'pw', a_salt, b'', b'', 64, 2, 1, 32) if hasattr(argon2_ref, 'argon2id') else None
except Exception:
    tag = None
if tag:
    enc = lambda b: base64.b64encode(b).decode().rstrip('=')
    stored = f'{{ARGON2}}$argon2id$v=19$m=64,t=2,p=1${enc(a_salt)}${enc(tag)}'
    cases += [(stored, 'pw', None, '1'), (stored, 'pX', None, '0')]
else:
    print('ldap: no Argon2id in argon2_ref.py, {ARGON2} left out')
out = local(*[f'pwcheck {h(s if s != "plain" else p)} {h(g if g is not None else p)}' for s, p, g, _ in cases])
for (s, p, g, want), o in zip(cases, out):
    check(f'password {s[:24]} / {g if g is not None else p}', o == want, o)
stored = local('pwhash ' + h('new password'))[0]
raw = base64.b64decode(stored[len('{SSHA256}'):])
check('ldap_password_hash: {SSHA256} of 8 bytes of salt', stored.startswith('{SSHA256}') and len(raw) == 40
      and hashlib.sha256(b'new password' + raw[32:]).digest() == raw[:32], stored)
check('ldap_password_hash: checked by ldap_password_check', local(f'pwcheck {h(stored)} {h("new password")}') == ['1'])

# === DNs ===

dns = [('UID=Ann , OU=People,dc=Example, DC=org', 'uid=ann,ou=people,dc=example,dc=org'),
       ('cn=Smith\\, John,dc=x', 'cn=smith\\2c john,dc=x'), ('cn=a\\2Cb,dc=x', 'cn=a\\2cb,dc=x'),
       ('cn=  two  words ,dc=x', 'cn=two  words,dc=x'), ('', '')]
out = local(*[f'dn {h(d)}' for d, _ in dns])
for (d, want), o in zip(dns, out):
    check(f'normalized DN of {d!r}', (bytes.fromhex(o).decode() if o != '-' else '') == want, o)
ins = [('uid=a,ou=p,dc=x', 'dc=x', 2, '1'), ('uid=a,ou=p,dc=x', 'dc=x', 1, '0'), ('ou=p,dc=x', 'dc=x', 1, '1'),
       ('dc=x', 'dc=x', 0, '1'), ('dc=xx', 'dc=x', 2, '0'), ('cn=a\\,dc=x', 'dc=x', 2, '0'), ('cn=a\\,dc=x,dc=x', 'dc=x', 1, '1')]
out = local(*[f'in {h(a)} {h(b)} {s}' for a, b, s, _ in ins])
for (a, b, s, want), o in zip(ins, out):
    check(f'{a} in {b} scope {s}', o == want, o)

# === The server, with a client of raw BER ===

ldif_path = os.path.join(work, 'dir.ldif')
open(ldif_path, 'w').write(entries_ldif)


def serve(mode, p):
    args = [prog, 'serve', mode, str(p), ldif_path] + ([chain, key] if mode != 'plain' else [])
    s = subprocess.Popen(args, stdout=subprocess.PIPE)
    procs.append(s)
    line = s.stdout.readline()
    check(f'{mode} server starts', line == b'listening\n', line)
    return s


class Raw:
    def __init__(self, p):
        self.sock = socket.create_connection(('127.0.0.1', p), timeout=20)
        self.buf = b''
        self.id = 0

    def recv_msg(self):
        while True:
            if len(self.buf) >= 2:
                n = self.buf[1]
                hl = 2
                if n & 0x80:
                    k = n & 0x7f
                    if len(self.buf) >= 2 + k:
                        n = int.from_bytes(self.buf[2:2 + k], 'big')
                        hl = 2 + k
                    else:
                        n = None
                if n is not None and len(self.buf) >= hl + n:
                    m, self.buf = self.buf[:hl + n], self.buf[hl + n:]
                    return m
            d = self.sock.recv(65536)
            if not d:
                raise EOFError
            self.buf += d

    def request(self, op, controls=b''):
        self.id += 1
        self.sock.sendall(tlv(0x30, ber_int(self.id) + op + controls))
        out = []
        while True:
            m = self.recv_msg()
            _, body, _ = read_tlv(m, 0)
            (_, mid), (tag, val), *rest = children(body)
            out.append((tag, val))
            if tag != 0x64 and tag != 0x73:
                return out

    def close(self):
        self.sock.close()


def result(resp):
    tag, val = resp[-1]
    parts = children(val)
    return int.from_bytes(parts[0][1], 'big'), parts[1][1], parts[2][1], parts[3:]


def bind(r, dn, pw):
    return result(r.request(tlv(0x60, ber_int(3) + octets(dn) + octets(pw, 0x80))))[0]


def search(r, base, scope, f, attrs=(), size=0, types_only=False, controls=b''):
    op = tlv(0x63, octets(base) + ber_int(scope, 0x0A) + ber_int(0, 0x0A) + ber_int(size) + ber_int(0)
             + tlv(0x01, b'\xff' if types_only else b'\x00') + filter_ber(f) + tlv(0x30, b''.join(octets(a) for a in attrs)))
    resp = r.request(op, controls)
    got = []
    for tag, val in resp[:-1]:
        if tag == 0x64:
            (_, dn), (_, al) = children(val)
            avs = []
            for _, a in children(al):
                (_, n), (_, vs) = children(a)
                vv = children(vs)
                if not vv:
                    avs.append((n.decode().lower(), None))
                for _, v in vv:
                    avs.append((n.decode().lower(), v))
            got.append((dn.decode(), sorted(avs, key=lambda x: (x[0], x[1] or b''))))
    return result(resp)[0], got


srv = serve('plain', port)
r = Raw(port)
check('anonymous bind', bind(r, '', '') == 0)
check('bind of ann', bind(r, 'uid=ann,ou=people,dc=example,dc=org', 'secret') == 0)
check('bind of bob ({SSHA256})', bind(r, 'UID=bob, ou=People,dc=example,dc=org', 'pass word') == 0)
check('bind of cy ({SHA512})', bind(r, 'uid=cy,ou=people,dc=example,dc=org', 'cy pass') == 0)
check('a wrong password', bind(r, 'uid=ann,ou=people,dc=example,dc=org', 'Secret') == 49)
check('no such name', bind(r, 'uid=dee,ou=people,dc=example,dc=org', 'secret') == 49)
check('a name without a password', bind(r, 'uid=ann,ou=people,dc=example,dc=org', '') == 53)
check('version 2 of the protocol', result(r.request(tlv(0x60, ber_int(2) + octets('') + octets('', 0x80))))[0] == 2)
check('a SASL bind', result(r.request(tlv(0x60, ber_int(3) + octets('') + tlv(0xA3, octets('PLAIN')))))[0] == 7)
# searches against the evaluator here
cases = [('dc=example,dc=org', 2, f) for f in filters if f not in ('(&)', '(|)')]
cases += [('ou=people,dc=example,dc=org', 1, '(objectClass=*)'), ('ou=people,dc=example,dc=org', 0, '(objectClass=*)'),
          ('dc=example,dc=org', 1, '(objectClass=*)'), ('uid=ann,ou=people,dc=example,dc=org', 0, '(uid=bob)')]
for base, scope, f in cases:
    code, got = search(r, base, scope, f)
    want = [(dn, [(n, v) for n, v in sorted(avs)]) for dn, avs in expect(base, scope, f)]
    check(f'search {base} {scope} {f}', code == 0 and sorted(got) == sorted(want), f'{code} {[g[0] for g in got]} {[w[0] for w in want]}')
code, got = search(r, 'dc=example,dc=org', 2, '(uid=ann)', ['mail', 'UID'])
check('search with attributes', code == 0 and got[0][1] == sorted(expect('dc=example,dc=org', 2, '(uid=ann)', ['mail', 'uid'])[0][1]), got)
code, got = search(r, 'dc=example,dc=org', 2, '(uid=ann)', ['1.1'])
check('search with 1.1', code == 0 and got == [('uid=ann,ou=people,dc=example,dc=org', [])], got)
code, got = search(r, 'dc=example,dc=org', 2, '(uid=ann)', ['userPassword', '*'])
check('userPassword never goes out', code == 0 and not any(n == 'userpassword' for n, _ in got[0][1]), got)
code, got = search(r, 'dc=example,dc=org', 2, '(uid=ann)', ['cn'], types_only=True)
check('typesOnly', code == 0 and got[0][1] == [('cn', None)], got)
code, got = search(r, 'dc=example,dc=org', 2, '(objectClass=*)', size=2)
check('a size limit', code == 4 and len(got) == 2, (code, len(got)))
code, got = search(r, 'ou=nowhere,dc=example,dc=org', 2, '(objectClass=*)')
check('a base that is not there', code == 32 and got == [], code)
resp = r.request(tlv(0x63, octets('uid=x,ou=nowhere,dc=example,dc=org') + ber_int(2, 0x0A) + ber_int(0, 0x0A) + ber_int(0) + ber_int(0) + tlv(0x01, b'\x00') + filter_ber('(objectClass=*)') + tlv(0x30, b'')))
check('the matched DN', result(resp)[1] == b'dc=example,dc=org', result(resp)[1])
# a filter in a filter in a filter ...: at most 100 deep.  The server read the
# filter of a search with a function that called itself for each one and
# had no bound, so a search of less than a megabyte ended the server.
def nested(depth):
    f = tlv(0x87, b'cn')
    for _ in range(depth):
        f = tlv(0xA2, f)
    return f


def search_raw(conn, f):
    op = tlv(0x63, octets('dc=example,dc=org') + ber_int(2, 0x0A) + ber_int(0, 0x0A) + ber_int(0) + ber_int(0) + tlv(0x01, b'\x00') + f + tlv(0x30, b''))
    return result(conn.request(op))[0]


check('a filter 100 deep', search_raw(r, nested(100)) == 0)
check('a filter 102 deep is refused', search_raw(r, nested(102)) == 2)
deep = Raw(port)
check('a filter 200000 deep is refused', search_raw(deep, nested(200000)) == 2)
deep.close()
check('and the server lives', srv.poll() is None and search(r, 'dc=example,dc=org', 2, '(uid=ann)', ['1.1'])[0] == 0)
code, got = search(r, '', 0, '(objectClass=*)', ['namingContexts', 'supportedLDAPVersion'])
check('the root DSE', code == 0 and dict(got[0][1]).get('namingcontexts') == b'dc=example,dc=org', got)
code, got = search(r, 'dc=example,dc=org', 2, '(uid=ann)', controls=tlv(0xA0, tlv(0x30, octets('1.2.3.4') + tlv(0x01, b'\xff'))))
check('a critical control that is not known', code == 12, code)
code, got = search(r, 'dc=example,dc=org', 2, '(uid=ann)', controls=tlv(0xA0, tlv(0x30, octets('1.2.3.4'))))
check('a control that is not critical', code == 0 and len(got) == 1, code)
# compare
cmp = lambda dn, a, v: result(r.request(tlv(0x6E, octets(dn) + tlv(0x30, octets(a) + octets(v)))))[0]
check('compare true', cmp('uid=ann,ou=people,dc=example,dc=org', 'mail', 'ANN@example.org') == 6)
check('compare false', cmp('uid=ann,ou=people,dc=example,dc=org', 'mail', 'bob@example.org') == 5)
check('compare of a password', cmp('uid=ann,ou=people,dc=example,dc=org', 'userPassword', 'secret') == 50)
check('compare of an entry that is not there', cmp('uid=nobody,ou=people,dc=example,dc=org', 'uid', 'x') == 32)
check('compare of an attribute that is not there', cmp('uid=ann,ou=people,dc=example,dc=org', 'title', 'x') == 16)
# who am I
bind(r, 'uid=bob,ou=people,dc=example,dc=org', 'pass word')
resp = r.request(tlv(0x77, octets('1.3.6.1.4.1.4203.1.11.3', 0x80)))
code, _, _, rest = result(resp)
check('who am I', code == 0 and dict(rest).get(0x8B) == b'dn:uid=bob,ou=people,dc=example,dc=org', rest)
# changes: refused for bob, made by the administrator
add = tlv(0x68, octets('uid=dee,ou=people,dc=example,dc=org') + tlv(0x30, tlv(0x30, octets('objectClass') + tlv(0x31, octets('inetOrgPerson'))) + tlv(0x30, octets('uid') + tlv(0x31, octets('dee'))) + tlv(0x30, octets('cn') + tlv(0x31, octets('Dee'))) + tlv(0x30, octets('mail') + tlv(0x31, octets('dee@example.org'))) + tlv(0x30, octets('userPassword') + tlv(0x31, octets('dee pw')))))
check('an add by bob is refused', result(r.request(add))[0] == 50)
check('bind of the administrator', bind(r, 'cn=admin,dc=example,dc=org', 'admin secret') == 0)
check('add', result(r.request(add))[0] == 0)
check('add again', result(r.request(add))[0] == 68)
check('add under a parent that is not there', result(r.request(tlv(0x68, octets('uid=x,ou=nowhere,dc=example,dc=org') + tlv(0x30, b''))))[0] == 32)
mod = lambda dn, ch: result(r.request(tlv(0x66, octets(dn) + tlv(0x30, b''.join(tlv(0x30, ber_int(op, 0x0A) + tlv(0x30, octets(a) + tlv(0x31, b''.join(octets(v) for v in vs)))) for op, a, vs in ch)))))[0]
dee = 'uid=dee,ou=people,dc=example,dc=org'
check('modify: add a value', mod(dee, [(0, 'mail', ['dee@example.net'])]) == 0)
check('modify: add a value that is there', mod(dee, [(0, 'mail', ['DEE@example.net'])]) == 20)
check('modify: delete a value', mod(dee, [(1, 'mail', ['dee@example.org'])]) == 0)
check('modify: delete a value that is not there', mod(dee, [(1, 'mail', ['nope'])]) == 16)
check('modify: replace', mod(dee, [(2, 'cn', ['Dee Dee', 'D. D.'])]) == 0)
check('modify of an entry that is not there', mod('uid=zz,ou=people,dc=example,dc=org', [(2, 'cn', ['x'])]) == 32)
code, got = search(r, dee, 0, '(objectClass=*)')
d = dict()
for n, v in got[0][1]:
    d.setdefault(n, []).append(v)
check('the changes are there', d.get('mail') == [b'dee@example.net'] and sorted(d.get('cn')) == [b'D. D.', b'Dee Dee'], d)
check('the new entry binds', bind(r, dee, 'dee pw') == 0)
bind(r, 'cn=admin,dc=example,dc=org', 'admin secret')
moddn = lambda dn, nr, dl, sup=None: result(r.request(tlv(0x6C, octets(dn) + octets(nr) + tlv(0x01, b'\xff' if dl else b'\x00') + (octets(sup, 0x80) if sup is not None else b''))))[0]
check('rename', moddn(dee, 'uid=dora', True) == 0)
code, got = search(r, 'uid=dora,ou=people,dc=example,dc=org', 0, '(objectClass=*)', ['uid'])
check('the renamed entry, with the new uid only', code == 0 and got[0][1] == [('uid', b'dora')], got)
check('rename to a new parent', moddn('uid=dora,ou=people,dc=example,dc=org', 'uid=dora', False, 'ou=groups,dc=example,dc=org') == 0)
check('rename of an entry with entries under it', moddn('ou=people,dc=example,dc=org', 'ou=folk', True) == 66)
check('delete of an entry with entries under it', result(r.request(octets('ou=people,dc=example,dc=org', 0x4A)))[0] == 66)
check('delete', result(r.request(octets('uid=dora,ou=groups,dc=example,dc=org', 0x4A)))[0] == 0)
check('delete again', result(r.request(octets('uid=dora,ou=groups,dc=example,dc=org', 0x4A)))[0] == 32)
# what is not right
r.sock.sendall(tlv(0x30, ber_int(99) + tlv(0x7F, b'x')))
m = r.recv_msg()
check('an operation that is not known', result([children(read_tlv(m, 0)[1])[1]])[0] == 2, m)
r.sock.sendall(b'\x04\x03abc')
try:
    m = r.recv_msg()
    _, body, _ = read_tlv(m, 0)
    parts = children(body)
    check('not LDAP: the notice of disconnection', parts[0][1] == b'\x00' and b'1.3.6.1.4.1.1466.20036' in parts[1][1], parts)
    r.recv_msg()
    check('and the end of the connection', False)
except (EOFError, ConnectionResetError):
    check('and the end of the connection', True)
r.close()
r = Raw(port)
r.sock.sendall(b'\x30\x84\x7f\xff\xff\xff')
try:
    m = r.recv_msg()
    check('a message too long: the notice', b'1.3.6.1.4.1.1466.20036' in m, m)
except EOFError:
    check('a message too long: the notice', False)
r.close()
# an unbind ends the connection without an answer
r = Raw(port)
r.sock.sendall(tlv(0x30, ber_int(1) + b'\x42\x00'))
try:
    r.recv_msg()
    check('unbind', False)
except (EOFError, ConnectionResetError):
    check('unbind', True)
r.close()

# === The client of the library against its server ===

dn_ann = 'uid=ann,ou=people,dc=example,dc=org'
out = client(port, 'plain', f'bind {h(dn_ann)} {h("secret")}', f'whoami',
             f'search {h("dc=example,dc=org")} 2 {h("(|(uid=ann)(uid=bob))")} {h("cn mail")}',
             f'search {h("dc=example,dc=org")} 2 {h("(uid=ann")} -', f'compare {h(dn_ann)} {h("uid")} {h("ann")}',
             f'bind {h(dn_ann)} {h("wrong")}', f'bind {h("cn=admin,dc=example,dc=org")} {h("admin secret")}',
             f'add {h("dn: uid=eve,ou=people,dc=example,dc=org" + chr(10) + "objectClass: inetOrgPerson" + chr(10) + "uid: eve" + chr(10) + "cn: Eve" + chr(10))}',
             f'modify {h("uid=eve,ou=people,dc=example,dc=org")} add {h("mail")} {h("eve@example.org")} replace {h("cn")} {h("Eve E.")}',
             f'rename {h("uid=eve,ou=people,dc=example,dc=org")} {h("uid=eva")} 1 -',
             f'search {h("ou=people,dc=example,dc=org")} 1 {h("(uid=ev*)")} -',
             f'delete {h("uid=eva,ou=people,dc=example,dc=org")}', 'unbind')
check('client: bind', out[0].startswith('0 '), out[:1])
check('client: whoami', out[1] == '0 ' + h('dn:' + dn_ann), out[1:2])
w = out[2].split(' ')
got = parse_ldif(bytes.fromhex(w[2]).decode()) if w[2] != '-' else []
check('client: search', w[:2] == ['0', '2'] and sorted((e[0], sorted(e[1])) for e in got) == sorted((d, sorted((n, v) for n, v in avs)) for d, avs in [(e[0], [(n, v) for n, v in e[1] if n in ('cn', 'mail')]) for e in entries if e[0].startswith(('uid=ann', 'uid=bob'))]), out[2][:100])
check('client: a filter that is not right', out[3].startswith('-2 '), out[3:4])
check('client: compare', out[4].startswith('6 '), out[4:5])
check('client: a wrong password', out[5].startswith('49 '), out[5:6])
check('client: the administrator', out[6].startswith('0 '), out[6:7])
check('client: add, modify, rename', [o.split(' ')[0] for o in out[7:10]] == ['0', '0', '0'], out[7:10])
w = out[10].split(' ')
got = parse_ldif(bytes.fromhex(w[2]).decode()) if w[2] != '-' else []
check('client: the changes', w[1] == '1' and got[0][0] == 'uid=eva,ou=people,dc=example,dc=org' and ('mail', b'eve@example.org') in got[0][1] and ('cn', b'Eve E.') in got[0][1] and ('uid', b'eve') not in got[0][1], got)
check('client: delete and unbind', out[11].startswith('0 ') and out[12] == 'closed 1', out[11:])
# the server's entries for 300 values, larger than a short length of BER
big = 'dn: cn=big,dc=example,dc=org\nobjectClass: groupOfNames\ncn: big\n' + ''.join(f'member: uid=m{k:04d},ou=people,dc=example,dc=org\n' for k in range(300))
out = client(port, 'plain', f'bind {h("cn=admin,dc=example,dc=org")} {h("admin secret")}', f'add {h(big)}',
             f'search {h("cn=big,dc=example,dc=org")} 0 {h("(objectClass=*)")} -')
w = out[2].split(' ')
check('client: a large entry both ways', out[1].startswith('0') and len(parse_ldif(bytes.fromhex(w[2]).decode())[0][1]) == 302, out[1:2])
srv.terminate()

# === TLS: StartTLS and ldaps ===

srv = serve('starttls', port + 1)
r = Raw(port + 1)
check('a password before TLS', bind(r, dn_ann, 'secret') == 13)
check('anonymous before TLS', bind(r, '', '') == 0)
r.close()
out = client(port + 1, 'starttls', f'bind {h(dn_ann)} {h("secret")}', 'whoami', roots=ca)
check('client: StartTLS and a bind', out[0].startswith('0 ') and out[1] == '0 ' + h('dn:' + dn_ann), out)
out = client(port + 1, 'starttls', f'bind {h(dn_ann)} {h("secret")}', roots=os.path.join(here, 'tls', 'mldsa-ca.pem'))
check('client: StartTLS with a server it does not trust', out[0].startswith('-3 '), out)
srv.terminate()
srv = serve('tls', port + 2)
out = client(port + 2, 'tls', f'bind {h(dn_ann)} {h("secret")}', f'search {h("dc=example,dc=org")} 2 {h("(uid=cy)")} {h("cn")}', roots=ca)
check('client: ldaps', out[0].startswith('0 ') and out[1].split(' ')[1] == '1', out)
srv.terminate()

# === The clients of OpenLDAP ===

tools = shutil.which('ldapsearch') and shutil.which('ldapwhoami') and shutil.which('ldapcompare') and shutil.which('ldapmodify')
# the clients that macOS has in /usr/bin speak TLS through SecureTransport,
# which has no TLS 1.3, the only TLS of lib/tls.al: with them the checks go
# in plain text to a server without a certificate
apple = tools and b'AppleInternal' in subprocess.run(['ldapsearch', '-VV'], capture_output=True).stderr
if tools:
    zz = [] if apple else ['-ZZ']
    srv = serve('plain' if apple else 'starttls', port + 1)
    env = dict(os.environ, LDAPTLS_CACERT=ca, LDAPTLS_REQCERT='demand')
    run = lambda *a, inp=None: subprocess.run(list(a), env=env, capture_output=True, timeout=60, input=inp)
    uri = f'ldap://127.0.0.1:{port + 1}'
    p = run('ldapsearch', '-LLL', *zz, '-x', '-H', uri, '-D', dn_ann, '-w', 'secret', '-b', 'dc=example,dc=org', '(|(uid=ann)(cn=*ert))', 'cn', 'mail', 'uid')
    got = parse_ldif(p.stdout.decode())
    want = [(dn, [(n, v) for n, v in avs]) for dn, avs in expect('dc=example,dc=org', 2, '(|(uid=ann)(cn=*ert))', ['cn', 'mail', 'uid'])]
    check('ldapsearch -ZZ', p.returncode == 0 and sorted((d, sorted((n.lower(), v) for n, v in a)) for d, a in got) == sorted(want), (p.returncode, p.stderr[:200], got))
    p = run('ldapwhoami', *zz, '-x', '-H', uri, '-D', dn_ann, '-w', 'secret')
    check('ldapwhoami -ZZ', p.stdout.strip() == ('dn:' + dn_ann).encode(), (p.stdout, p.stderr))
    if not apple:
        p = run('ldapwhoami', '-x', '-H', uri, '-D', dn_ann, '-w', 'secret')
        check('ldapwhoami without TLS: confidentiality required', p.returncode == 13, (p.returncode, p.stderr))
    p = run('ldapcompare', *zz, '-x', '-H', uri, dn_ann, 'cn:ann example')
    check('ldapcompare', p.returncode == 6 and b'TRUE' in p.stdout, (p.returncode, p.stdout))
    change = b'dn: uid=bob,ou=people,dc=example,dc=org\nchangetype: modify\nreplace: mail\nmail: builder@example.net\n'
    p = run('ldapmodify', *zz, '-x', '-H', uri, '-D', 'cn=admin,dc=example,dc=org', '-w', 'admin secret', inp=change)
    p2 = run('ldapsearch', '-LLL', *zz, '-x', '-H', uri, '-b', 'uid=bob,ou=people,dc=example,dc=org', '-s', 'base', '(objectClass=*)', 'mail')
    check('ldapmodify', p.returncode == 0 and b'mail: builder@example.net' in p2.stdout, (p.stderr, p2.stdout))
    p = run('ldapsearch', '-LLL', *zz, '-x', '-H', uri, '-b', '', '-s', 'base', '(objectClass=*)', 'supportedExtension')
    check('ldapsearch of the root DSE', b'1.3.6.1.4.1.1466.20037' in p.stdout, p.stdout)
    srv.terminate()
    if apple:
        print('ldap: the clients of OpenLDAP of macOS have no TLS 1.3: checked in plain text, ldaps left out')
    else:
        srv = serve('tls', port + 2)
        p = run('ldapsearch', '-LLL', '-x', '-H', f'ldaps://127.0.0.1:{port + 2}', '-b', 'dc=example,dc=org', '(uid=bob)', 'uid')
        check('ldapsearch over ldaps', p.returncode == 0 and b'uid: bob' in p.stdout, (p.returncode, p.stderr))
        srv.terminate()
else:
    print('ldap: no ldapsearch, the clients of OpenLDAP left out')

# === The client against slapd (macOS) ===

slapd, slapadd = '/usr/libexec/slapd', '/usr/sbin/slapadd'
schema = '/etc/openldap/schema'
if os.path.exists(slapd) and os.path.exists(slapadd) and os.path.exists(os.path.join(schema, 'inetorgperson.schema')):
    sd = os.path.join(work, 'slapd')
    os.makedirs(os.path.join(sd, 'db'))
    conf = os.path.join(sd, 'slapd.conf')
    open(conf, 'w').write(f'include {schema}/core.schema\ninclude {schema}/cosine.schema\ninclude {schema}/inetorgperson.schema\n'
                          f'pidfile {sd}/slapd.pid\ndatabase ldif\ndirectory {sd}/db\nsuffix "dc=example,dc=org"\n')
    # extensibleObject: uidNumber is no attribute of inetOrgPerson
    plain = '\n\n'.join('\n'.join([f'dn: {e[0]}'] + [f'{n}:: {base64.b64encode(v).decode()}' for n, v in e[1] if n.lower() != 'userpassword']
                                    + (['objectClass: extensibleObject'] if vals(e, 'uidNumber') else [])) for e in entries) + '\n'
    open(os.path.join(sd, 'data.ldif'), 'w').write(plain)
    a = subprocess.run([slapadd, '-f', conf, '-l', os.path.join(sd, 'data.ldif')], capture_output=True, timeout=60)
    s = subprocess.Popen([slapd, '-f', conf, '-h', f'ldap://127.0.0.1:{port + 3}/', '-d', '0'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    procs.append(s)
    up = False
    for _ in range(50):
        try:
            socket.create_connection(('127.0.0.1', port + 3), timeout=1).close()
            up = True
            break
        except OSError:
            time.sleep(0.1)
    if a.returncode == 0 and up:
        sf = ['(uid=ann)', '(&(objectClass=inetOrgPerson)(mail=*example.net))', '(cn=A*Ex*le)', '(!(uid=ann))', '(objectClass=organizationalUnit)',
              '(|(uid=bob)(ou=groups))', '(mail=*)', '(cn=Cyrille \\c3\\89bert)', '(member=uid=bob,ou=people,dc=example,dc=org)']
        out = client(port + 3, 'plain', f'bind - -', *[f'search {h("dc=example,dc=org")} 2 {h(f)} {h("cn mail uid ou")}' for f in sf],
                     f'search {h("ou=people,dc=example,dc=org")} 1 {h("(objectClass=*)")} {h("uid")}',
                     f'compare {h(dn_ann)} {h("mail")} {h("ann@example.org")}', 'unbind')
        check('slapd: anonymous bind', out[:1] and out[0].startswith('0'), out[:1])
        for k, f in enumerate(sf):
            w = out[1 + k].split(' ') if len(out) > 1 + k else ['?', '?', '-']
            got = parse_ldif(bytes.fromhex(w[2]).decode()) if len(w) > 2 and w[2] != '-' else []
            want = expect('dc=example,dc=org', 2, f, ['cn', 'mail', 'uid', 'ou'])
            check(f'slapd: search {f}', w[0] == '0' and sorted(g[0] for g in got) == sorted(x[0] for x in want)
                  and all(sorted((n.lower(), v) for n, v in g[1]) == dict(want)[g[0]] for g in got), (out[1 + k][:80] if len(out) > 1 + k else out, [x[0] for x in want]))
        w = out[1 + len(sf)].split(' ')
        check('slapd: search of one level', w[:2] == ['0', '3'], w[:2])
        check('slapd: compare', out[2 + len(sf)].startswith('6 '), out[2 + len(sf):])
    else:
        print(f'ldap: slapd did not start, left out ({a.returncode} {a.stderr[-200:]!r})')
    s.terminate()
else:
    print('ldap: no slapd, left out')

print(f'ldap: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
