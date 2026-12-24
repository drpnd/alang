#!/usr/bin/env python3
"""Check lib/cert.al (the certificates and documents of an overlay
network) with lib/tests/cert_test.al: chains that hold and every way in
which one does not, keys saved and loaded, documents, the deny list, the
format read by a second reader in Python with the Ed25519 signatures
checked by lib/tests/ed25519_ref.py and the ML-DSA-65 ones by the openssl
command (3.5 or later, where it is there), and changed bytes, which are
refused.

    cert_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import os, random, shutil, struct, subprocess, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ed25519_ref

cmd = sys.argv[1:]
fails = count = 0
T0 = 1798000000          # a time in 2026
DAY = 86400


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL cert: {name} {more}')


def run(lines, prefix=True):
    """The answers to lines, in a process that has loaded the six keys
    first (a process knows the keys it has made or loaded)."""
    pre = [f'load {k.hex()}' for k in saved] if prefix else []
    p = subprocess.run(cmd, input='\n'.join(pre + lines) + '\n', capture_output=True, text=True)
    if p.returncode != 0:
        print(p.stderr[-2000:])
    return p.stdout.split('\n')[len(pre):-1]


# --- keys and a chain that holds ---
saved = [b'dfvm-k1\n' + os.urandom(64) for _ in range(6)]
keys = run([f'load {k.hex()}' for k in saved], False)
check('six keys', len(keys) == 6, keys)
ids = [k.split()[1] for k in keys]
eds = [bytes.fromhex(k.split()[2]) for k in keys]
mls = [bytes.fromhex(k.split()[3]) for k in keys]
check('the keys differ', len(set(ids)) == 6)
check('the sizes of the keys', all(len(e) == 32 for e in eds) and all(len(m) == 1952 for m in mls))
ROOT, ISSUER, NODE, OTHER, NODE2, HUB = range(6)


def issue(kind, signer, subject, name, roles, groups='-', frm=T0, until=T0 + DAY, life=0, may_roles='-', may_groups='-', network='lab'):
    return f'issue {kind} {signer} {subject} {network} {name} {roles} {groups} {frm} {until} {life} {may_roles} {may_groups}'


ALL = 'hub,worker,relay,admin,ca,control'
reqs = {
    'root': issue('root', ROOT, ROOT, 'root', 'ca,control', '-', T0 - DAY, T0 + 3650 * DAY, 400 * DAY, ALL, '*'),
    'issuer': issue('issuer', ROOT, ISSUER, 'control', 'ca,control', '-', T0 - DAY, T0 + 365 * DAY, 2 * DAY, 'hub,worker,relay,admin', 'gpu,lab,cpu'),
    'node': issue('node', ISSUER, NODE, 'gpu1', 'worker', 'gpu,lab'),
    'hub': issue('node', ISSUER, HUB, 'laptop', 'hub,admin', 'lab'),
    # every way in which one does not hold
    'by_other': issue('node', OTHER, NODE, 'gpu1', 'worker', 'gpu,lab'),
    'role_ca': issue('node', ISSUER, NODE, 'gpu1', 'worker,ca', 'gpu'),
    'group_x': issue('node', ISSUER, NODE, 'gpu1', 'worker', 'gpu,secret'),
    'long': issue('node', ISSUER, NODE, 'gpu1', 'worker', 'gpu', T0, T0 + 3 * DAY),
    'outlives': issue('node', ISSUER, NODE, 'gpu1', 'worker', 'gpu', T0 + 364 * DAY, T0 + 366 * DAY),
    'net2': issue('node', ISSUER, NODE, 'gpu1', 'worker', 'gpu', network='lab2'),
    'by_root': issue('node', ROOT, NODE, 'gpu1', 'worker', 'gpu'),
    'root_other': issue('root', OTHER, ROOT, 'root', 'ca,control', '-', T0 - DAY, T0 + 3650 * DAY, 400 * DAY, ALL, '*'),
    'issuer_noca': issue('issuer', ROOT, ISSUER, 'control', 'control', '-', T0 - DAY, T0 + 365 * DAY, 2 * DAY, 'hub,worker', '*'),
    'issuer_by_issuer': issue('issuer', ISSUER, OTHER, 'sub', 'ca', '-', T0 - DAY, T0 + 30 * DAY, 2 * DAY, 'hub,worker', '*'),
}
names = list(reqs)
out = run([reqs[n] for n in names])
c = {}
for n, line in zip(names, out):
    check(f'issue {n}', not line.startswith('no'), line[:80])
    c[n] = line
bad_issue = run([
    issue('node', ISSUER, NODE, 'GPU1', 'worker'),
    issue('node', ISSUER, NODE, '-gpu', 'worker'),
    issue('node', ISSUER, NODE, 'gpu1', 'worker', 'gpu,,lab'),
    issue('node', ISSUER, NODE, 'gpu1', 'worker', '-', T0, T0),
    issue('node', ISSUER, NODE, 'gpu1', 'worker', '-', network='Lab'),
    issue('bad', ISSUER, NODE, 'gpu1', 'worker'),
    issue('node', ISSUER, NODE, 'x' * 64, 'worker'),
])
for i, line in enumerate(bad_issue):
    check(f'a certificate that is not right is not issued ({i})', line.startswith('no '), line[:80])

now = T0 + 3600


def chk(node, issuer='issuer', root='root', network='lab', t=now):
    return f'check {c.get(node, node)} {c.get(issuer, issuer)} {c.get(root, root)} {network} {t}'


cases = [
    ('the chain holds', chk('node'), 'ok'),
    ('a hub holds', chk('hub'), 'ok'),
    ('at its first second', chk('node', t=T0), 'ok'),
    ('not yet', chk('node', t=T0 - 1), 'no a certificate that is not valid yet'),
    ('at its end', chk('node', t=T0 + DAY), 'no a certificate that has expired'),
    ('another network', chk('node', network='lab2'), 'no a root of another network'),
    ('signed by another key', chk('by_other'), 'no another key signed it'),
    ('a role the issuer may not give', chk('role_ca'), 'no a role that its issuer may not give'),
    ('a group the issuer may not give', chk('group_x'), 'no a group that its issuer may not give'),
    ('a life too long', chk('long'), 'no a life longer than its issuer may give'),
    ('longer than its issuer', chk('outlives', t=T0 + 364 * DAY + 10), 'no a certificate that outlives its issuer'),
    ('a node of another network', chk('net2'), 'no a certificate of another network'),
    ('a node signed by the root', chk('by_root'), 'no another key signed it'),
    ('a node as its issuer', chk('node', issuer='hub'), 'no the issuer is no issuer'),
    ('a root that another key signed', chk('node', root='root_other'), 'no another key signed it'),
    ('the issuer as the root', chk('node', root='issuer'), 'no the root is no root'),
    ('an issuer without the role ca', chk('node', issuer='issuer_noca'), 'no the issuer has no role ca'),
    ('an issuer signed by an issuer', chk('node', issuer='issuer_by_issuer'), 'no another key signed it'),
    ('a root as a node', chk('root'), 'no no certificate of a node'),
    ('the issuer alone', f'issuerck {c["issuer"]} {c["root"]} lab {now}', 'ok'),
    ('the issuer after its end', f'issuerck {c["issuer"]} {c["root"]} lab {T0 + 366 * DAY}', 'no a certificate that has expired'),
]
out = run([q for _, q, _ in cases])
for (name, _, want), got in zip(cases, out):
    check(name, got == want, f'got {got!r}, want {want!r}')
check('an answer for every case', len(out) == len(cases))

# --- the fields, as lib/cert.al reads them and as a second reader does ---
p = run([f'parse {c["node"]}', f'parse {c["issuer"]}', f'parse {c["root"]}', f'parse {c["hub"]}'])
check('parse a node', p[0].startswith('ok 3 gpu1 lab worker [gpu,lab] ' + ids[NODE]), p[0])
check('parse an issuer', p[1].startswith('ok 2 control lab ca,control [] ' + ids[ISSUER]), p[1])
check('parse a root', p[2].startswith('ok 1 root lab ca,control [] ' + ids[ROOT]), p[2])
check('parse a hub', p[3].startswith('ok 3 laptop lab hub,admin [lab] ' + ids[HUB]), p[3])
serials = [x.split()[7] for x in p]
check('serials differ', len(set(serials)) == 4)


def read(raw):
    """The fields of a certificate or a document: tag, bytes; and where
    the signatures begin."""
    assert raw[:8] in (b'dfvm-c1\n', b'dfvm-d1\n')
    at, fields, body = 8, [], None
    while at < len(raw):
        tag, n = raw[at], struct.unpack('>H', raw[at + 1:at + 3])[0]
        if tag == 241:
            body = at
        fields.append((tag, raw[at + 3:at + 3 + n]))
        at += 3 + n
    assert at == len(raw)
    return fields, body


tool = shutil.which('openssl')
ossl = False
work = tempfile.mkdtemp()
spki = None
if tool:
    algs = subprocess.run([tool, 'list', '-signature-algorithms'], capture_output=True, text=True).stdout
    ossl = 'ML-DSA-65' in algs
    if ossl:
        path = os.path.join(work, 'k.pem')
        subprocess.run([tool, 'genpkey', '-algorithm', 'ML-DSA-65', '-out', path], check=True, capture_output=True)
        der = subprocess.run([tool, 'pkey', '-in', path, '-pubout', '-outform', 'DER'], check=True, capture_output=True).stdout
        spki = der[:-1952]


def ml_verify(pk, msg, ctx, sig):
    k, m, s = os.path.join(work, 'pk.der'), os.path.join(work, 'msg'), os.path.join(work, 'sig')
    open(k, 'wb').write(spki + pk)
    open(m, 'wb').write(msg)
    open(s, 'wb').write(sig)
    r = subprocess.run([tool, 'pkeyutl', '-verify', '-rawin', '-pubin', '-keyform', 'DER', '-inkey', k, '-in', m,
                        '-sigfile', s, '-pkeyopt', f'context-string:{ctx}'], capture_output=True)
    return r.returncode == 0


for name, signer in [('node', ISSUER), ('issuer', ROOT), ('root', ROOT), ('hub', ISSUER)]:
    raw = bytes.fromhex(c[name])
    fields, body = read(raw)
    tags = [t for t, _ in fields]
    check(f'the tags of {name} in order', tags == sorted(tags) and len(set(tags)) == len(tags), tags)
    f = dict(fields)
    check(f'the issuer of {name} is the id of its signer', f[11].hex() == ids[signer])
    check(f'the keys of {name}', f[5] in eds and f[6] in mls)
    check(f'{name}: Ed25519 holds for a second implementation',
          ed25519_ref.verify(eds[signer], b'dfvm-c1/cert' + raw[:body], f[241]))
    if ossl:
        check(f'{name}: ML-DSA-65 holds for OpenSSL', ml_verify(mls[signer], raw[:body], 'dfvm-c1/cert', f[242]))

# --- keys saved and loaded ---
s = run(['key', 'save 6', 'load ' + 'x' * 144])
check('a new key', len(s[0].split()) == 4 and s[0].split()[0] == '6', s[:1])
check('a key is saved in 72 bytes', len(s) == 3 and len(s[1]) == 144 and s[1].startswith(b'dfvm-k1\n'.hex()), s[1:2])
check('a key that is no key', s[2] == 'no', s[2:])
k6 = s[0].split()[1]
s2 = run([f'load {s[1]}', f'load {s[1][:-2]}'])
check('the loaded key has the same id and keys', s2[0].split()[1:] == s[0].split()[1:], s2[:1])
check('a short key is refused', s2[1] == 'no')

# --- documents ---
text = b'run from role:hub on group:gpu\n'
d = run([f'doc 1 lab 7 {T0} {T0 + DAY} {text.hex()} {ISSUER}', f'doc 3 lab 8 {T0} {T0 + DAY} - {ISSUER}',
         f'doc 2 lab 9 {T0} {T0 + DAY} {(b"x" * 200000).hex()} {ISSUER}'])
check('three documents', len(d) == 3 and not any(x.startswith('no') for x in d), [x[:40] for x in d])
dk = [
    ('a document holds', f'docck {d[0]} {c["issuer"]} lab {now}', f'ok 1 7 {text.hex()}'),
    ('an empty document holds', f'docck {d[1]} {c["issuer"]} lab {now}', 'ok 3 8 -'),
    ('a long document holds', f'docck {d[2]} {c["issuer"]} lab {now}', f'ok 2 9 {(b"x" * 200000).hex()}'),
    ('a document of another key', f'docck {d[0]} {c["node"]} lab {now}', 'no another key signed the document'),
    ('a document of another network', f'docck {d[0]} {c["issuer"]} lab2 {now}', 'no a document of another network'),
    ('a document that has expired', f'docck {d[0]} {c["issuer"]} lab {T0 + DAY}', 'no a document that has expired'),
]
raw = bytearray(bytes.fromhex(d[0]))
fields, body = read(bytes(raw))
check('a document: Ed25519 holds for a second implementation',
      ed25519_ref.verify(eds[ISSUER], b'dfvm-d1/doc' + bytes(raw[:body]), dict(fields)[241]))
if ossl:
    check('a document: ML-DSA-65 holds for OpenSSL', ml_verify(mls[ISSUER], bytes(raw[:body]), 'dfvm-d1/doc', dict(fields)[242]))
raw[body - 3] ^= 1
dk.append(('a document with a changed text', f'docck {raw.hex()} {c["issuer"]} lab {now}', 'no the signature of the document does not hold'))
out = run([q for _, q, _ in dk])
for (name, _, want), got in zip(dk, out):
    check(name, got == want, f'got {got[:90]!r}, want {want[:90]!r}')

# --- the deny list ---
serial = p[0].split()[7]
lists = [
    ('a key on the list', f'key {ids[NODE]} {now + 10}\n', '1'),
    ('a serial on the list', f'serial {serial} {now + 10}\n', '1'),
    ('an entry that has ended', f'key {ids[NODE]} {now}\n', '0'),
    ('another key', f'key {ids[HUB]} {now + 10}\nserial {"0" * 32} {now + 10}\n', '0'),
    ('among others, without a last line end', f'key {ids[HUB]} {now + 10}\nkey {ids[NODE]} {now + 10}', '1'),
    ('an empty list', '', '0'),
]
out = run([f'deny {t.encode().hex() or "-"} {c["node"]} {now}' for _, t, _ in lists])
for (name, _, want), got in zip(lists, out):
    check(name, got == want, f'got {got!r}, want {want!r}')

# --- changed bytes: never a chain that holds, and an answer for each ---
rng = random.Random(int(os.environ.get('CERT_SEED', '1')))
orig = bytes.fromhex(c['node'])
muts, lines = [], []
for i in range(int(os.environ.get('CERT_FUZZ', '300'))):
    m = bytearray(orig)
    how = i % 5
    if how == 0:
        m[rng.randrange(len(m))] ^= 1 << rng.randrange(8)
    elif how == 1:
        del m[rng.randrange(8, len(m)):]
    elif how == 2:
        at = rng.randrange(len(m))
        m[at:at] = bytes([rng.randrange(256)])
    elif how == 3:
        # a length that is not right
        at = 8
        for _ in range(rng.randrange(1, 12)):
            n = struct.unpack('>H', m[at + 1:at + 3])[0]
            at += 3 + n
        if at + 3 < len(m):
            m[at + 1 + rng.randrange(2)] ^= 1 << rng.randrange(8)
    else:
        for _ in range(rng.randrange(1, 20)):
            m[rng.randrange(len(m))] = rng.randrange(256)
    if bytes(m) == orig:
        continue
    muts.append(bytes(m))
    lines.append(chk(bytes(m).hex() or '-'))
# (in parts: a line has three certificates, and the program reads 16 MiB)
out = []
for i in range(0, len(lines), 300):
    out += run(lines[i:i + 300])
check('an answer for each changed certificate', len(out) == len(lines), f'{len(out)} of {len(lines)}')
for m, got in zip(muts, out):
    if got == 'ok':
        check('a changed certificate does not hold', False, m.hex()[:200])
        break
shutil.rmtree(work, ignore_errors=True)
if fails:
    print(f'{fails} of {count} checks of lib/cert.al failed')
    sys.exit(1)
print(f'cert: {count} checks passed' + ('' if ossl else ' (no openssl with ML-DSA: its signatures checked by lib/cert.al alone)'))
