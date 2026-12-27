#!/usr/bin/env python3
"""Check lib/x509.al with chains of certificates that the openssl command
makes: keys of RSA, P-256, P-384, Ed25519 and ML-DSA-65 (where openssl has
it), signatures of PKCS #1 v1.5, PSS and ECDSA with SHA-256, SHA-384 and
SHA-512; names and wildcards; the times of validity; CAs, key usage,
extended key usage, path lengths and name constraints; chains in any
order, with certificates too many or missing; signatures and DER that
were changed; and the roots of the system.

    x509_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import os, random, shutil, subprocess, sys, tempfile, time
import atexit

cmd = sys.argv[1:]
fails = count = 0
tool = shutil.which('openssl')
if not tool:
    print('x509: no openssl command, its checks left out')
    sys.exit(0)
work = tempfile.mkdtemp()
atexit.register(shutil.rmtree, work, ignore_errors=True)
serial = [100]
rnd = random.Random(int(os.environ.get('X509_SEED', '5280')))


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL x509: {name} {more}')


def ossl(*args):
    p = subprocess.run([tool, *args], capture_output=True, cwd=work)
    if p.returncode != 0:
        raise SystemExit(f'FAIL x509: openssl {" ".join(args)}: {p.stderr.decode()}')
    return p.stdout


def key(kind):
    path = os.path.join(work, f'k{serial[0]}-{kind}.pem')
    serial[0] += 1
    if kind.startswith('rsa'):
        ossl('genpkey', '-algorithm', 'RSA', '-pkeyopt', f'rsa_keygen_bits:{kind[3:]}', '-out', path)
    elif kind in ('P-256', 'P-384'):
        ossl('genpkey', '-algorithm', 'EC', '-pkeyopt', f'ec_paramgen_curve:{kind}', '-out', path)
    else:
        ossl('genpkey', '-algorithm', kind, '-out', path)
    return path


def ext(lines):
    path = os.path.join(work, f'e{serial[0]}.ext')
    serial[0] += 1
    open(path, 'w').write('\n'.join(lines) + '\n')
    return path


def der(pem):
    return ossl('x509', '-in', pem, '-outform', 'DER')


CA = ['basicConstraints=critical,CA:TRUE', 'keyUsage=critical,keyCertSign,cRLSign']


def root(k, name, days=3650, extra=(), digest='-sha256'):
    out = os.path.join(work, f'c{serial[0]}.pem')
    serial[0] += 1
    args = ['req', '-x509', '-new', '-key', k, '-subj', f'/CN={name}', '-days', str(days), '-out', out]
    for e in list(CA) + list(extra):
        args += ['-addext', e]
    if digest:
        args.append(digest)
    ossl(*args)
    return out


def issue(k, name, ca, cakey, lines, days=365, digest='-sha256', sigopt=(), start=None):
    csr = os.path.join(work, f'r{serial[0]}.csr')
    out = os.path.join(work, f'c{serial[0]}.pem')
    serial[0] += 1
    ossl('req', '-new', '-key', k, '-subj', f'/CN={name}', '-out', csr)
    args = ['x509', '-req', '-in', csr, '-CA', ca, '-CAkey', cakey, '-set_serial', str(serial[0]), '-days', str(days),
            '-extfile', ext(lines), '-out', out]
    if digest:
        args.append(digest)
    for o in sigopt:
        args += ['-sigopt', o]
    if start:
        args += ['-not_before', start]
    ossl(*args)
    return out


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[:-1], p.returncode


asks, want, names = [], [], []


def ask(line, answer, name):
    asks.append(line)
    want.append(answer)
    names.append(name)


def chain(*pems):
    return ' '.join(der(p).hex() for p in pems)


SERVER = ['basicConstraints=critical,CA:FALSE', 'keyUsage=critical,digitalSignature',
          'extendedKeyUsage=serverAuth']


def leaf_lines(san='DNS:test.example,DNS:*.wild.example,IP:127.0.0.1,IP:::1', extra=()):
    return SERVER + [f'subjectAltName={san}'] + list(extra)


ICA = CA


# 1. RSA 4096 root, an intermediate of P-384 (sha384WithRSA), a leaf of
#    P-256 (ecdsa-with-SHA384); names
rk = key('rsa4096')
r1 = root(rk, 'Root One')
ik = key('P-384')
i1 = issue(ik, 'Inter One', r1, rk, ICA, digest='-sha384')
lk = key('P-256')
l1 = issue(lk, 'leaf', i1, ik, leaf_lines(), digest='-sha384')
ask('roots ' + chain(r1), '1', 'one root')
for host, code in (('test.example', 0), ('TEST.Example.', 0), ('a.wild.example', 0), ('xn--n3h.wild.example', 0),
                   ('127.0.0.1', 0), ('::1', 0), ('0:0:0:0:0:0:0:1', 0),
                   ('other.example', 4), ('wild.example', 4), ('a.b.wild.example', 4), ('.wild.example', 4),
                   ('test.example.com', 4), ('127.0.0.2', 4), ('leaf', 4), ('', 4)):
    ask(f'check 0 {host or "-"} {chain(l1, i1)}', str(code), f'the name {host!r}')
ask(f'check 0 test.example {chain(i1, l1)}', '4', 'the chain must start with the server')
ask(f'check 0 test.example {chain(l1)}', '2', 'the intermediate missing')
ask(f'check 0 test.example {chain(l1, i1, r1)}', '0', 'the root sent too')
other = root(key('P-256'), 'Other Root')
ask(f'check 0 test.example {chain(l1, other, i1)}', '0', 'a certificate too many, out of order')

# 2. the times: a leaf of 30 days, an intermediate of 2
now = int(time.time())
ik2 = key('P-256')
i2 = issue(ik2, 'Inter Short', r1, rk, ICA, days=2)
l2 = issue(key('P-256'), 'leaf2', i2, ik2, leaf_lines(), days=30)
ask(f'check 0 test.example {chain(l2, i2)}', '0', 'valid now')
ask(f'check {now + 5 * 86400} test.example {chain(l2, i2)}', '2', 'the intermediate expired')
ask(f'check {now + 40 * 86400} test.example {chain(l2, i2)}', '3', 'the server\'s certificate expired')
ask(f'check {now - 5 * 86400} test.example {chain(l2, i2)}', '3', 'not valid yet')
ask(f'check {now + 20 * 365 * 86400} test.example {chain(l1, i1)}', '3', 'long after')

# 3. CAs that may not issue
nk = key('P-256')
nca = issue(nk, 'Not A CA', r1, rk, ['basicConstraints=critical,CA:FALSE', 'keyUsage=critical,keyCertSign'])
ln = issue(key('P-256'), 'leafn', nca, nk, leaf_lines())
ask(f'check 0 test.example {chain(ln, nca)}', '2', 'an issuer that is no CA')
uk = key('P-256')
uca = issue(uk, 'No Signing', r1, rk, ['basicConstraints=critical,CA:TRUE', 'keyUsage=critical,digitalSignature'])
lu = issue(key('P-256'), 'leafu', uca, uk, leaf_lines())
ask(f'check 0 test.example {chain(lu, uca)}', '2', 'a CA without keyCertSign')
ek = key('P-256')
eca = issue(ek, 'Client CAs', r1, rk, ICA + ['extendedKeyUsage=clientAuth'])
le = issue(key('P-256'), 'leafe', eca, ek, leaf_lines())
ask(f'check 0 test.example {chain(le, eca)}', '2', 'a CA for clients only')
sk = key('P-256')
sca = issue(sk, 'Server CAs', r1, rk, ICA + ['extendedKeyUsage=serverAuth'])
ls = issue(key('P-256'), 'leafs', sca, sk, leaf_lines())
ask(f'check 0 test.example {chain(ls, sca)}', '0', 'a CA for servers')
# path lengths: root, A (pathlen 0), B, leaf
ak = key('P-256')
a0 = issue(ak, 'Path Zero', r1, rk, ['basicConstraints=critical,CA:TRUE,pathlen:0', 'keyUsage=critical,keyCertSign'])
bk = key('P-256')
b0 = issue(bk, 'Below Zero', a0, ak, ICA)
lb = issue(key('P-256'), 'leafb', b0, bk, leaf_lines())
la = issue(key('P-256'), 'leafa', a0, ak, leaf_lines())
ask(f'check 0 test.example {chain(lb, b0, a0)}', '2', 'pathlen 0 with a CA below')
ask(f'check 0 test.example {chain(la, a0)}', '0', 'pathlen 0 with the server below')
a1k = key('P-256')
a1 = issue(a1k, 'Path One', r1, rk, ['basicConstraints=critical,CA:TRUE,pathlen:1', 'keyUsage=critical,keyCertSign'])
b1k = key('P-256')
b1 = issue(b1k, 'Below One', a1, a1k, ICA)
lb1 = issue(key('P-256'), 'leafb1', b1, b1k, leaf_lines())
ask(f'check 0 test.example {chain(lb1, b1, a1)}', '0', 'pathlen 1 with a CA below')

# 4. what the server's certificate may do
lc = issue(key('P-256'), 'client', i1, ik, ['basicConstraints=critical,CA:FALSE', 'keyUsage=critical,digitalSignature',
                                             'extendedKeyUsage=clientAuth', 'subjectAltName=DNS:test.example'])
ask(f'check 0 test.example {chain(lc, i1)}', '5', 'a certificate for clients')
lk2 = issue(key('P-256'), 'keyenc', i1, ik, ['basicConstraints=critical,CA:FALSE', 'keyUsage=critical,keyEncipherment',
                                             'subjectAltName=DNS:test.example'])
ask(f'check 0 test.example {chain(lk2, i1)}', '5', 'a key for encryption only')
lnone = issue(key('P-256'), 'plain', i1, ik, ['subjectAltName=DNS:test.example'])
ask(f'check 0 test.example {chain(lnone, i1)}', '0', 'no keyUsage and no extendedKeyUsage')
lcn = issue(key('P-256'), 'test.example', i1, ik, SERVER)
ask(f'check 0 test.example {chain(lcn, i1)}', '4', 'the common name does not count')
lcrit = issue(key('P-256'), 'crit', i1, ik, leaf_lines(extra=['1.2.3.4=critical,ASN1:NULL']))
ask(f'check 0 test.example {chain(lcrit, i1)}', '1', 'a critical extension that is not known')
lnc = issue(key('P-256'), 'noncrit', i1, ik, leaf_lines(extra=['1.2.3.4=ASN1:NULL']))
ask(f'check 0 test.example {chain(lnc, i1)}', '0', 'an extension that is not known, not critical')

# 5. name constraints
ck = key('P-256')
cca = issue(ck, 'Constrained', r1, rk, ICA + ['nameConstraints=critical,permitted;DNS:allowed.example,permitted;IP:10.0.0.0/255.0.0.0,excluded;DNS:bad.allowed.example'])
for san, host, code in (('DNS:allowed.example', 'allowed.example', 0), ('DNS:a.allowed.example', 'a.allowed.example', 0),
                        ('DNS:a.allowed.example,DNS:other.example', 'a.allowed.example', 2),
                        ('DNS:x.bad.allowed.example', 'x.bad.allowed.example', 2), ('DNS:notallowed.example', 'notallowed.example', 2),
                        ('IP:10.1.2.3', '10.1.2.3', 0), ('IP:11.1.2.3', '11.1.2.3', 2),
                        ('DNS:a.allowed.example,IP:10.0.0.1', 'a.allowed.example', 0)):
    lcon = issue(key('P-256'), 'con', cca, ck, SERVER + [f'subjectAltName={san}'])
    ask(f'check 0 {host} {chain(lcon, cca)}', str(code), f'name constraints, {san}')

# 6. keys and signatures of every kind
for ca_kind, leaf_kind, digest, opts in (
        ('rsa2048', 'rsa2048', '-sha256', ()), ('rsa2048', 'P-256', '-sha512', ()), ('rsa3072', 'P-384', '-sha384', ()),
        ('rsa2048', 'P-256', '-sha256', ('rsa_padding_mode:pss', 'rsa_pss_saltlen:32')),
        ('rsa2048', 'P-256', '-sha384', ('rsa_padding_mode:pss', 'rsa_pss_saltlen:48')),
        ('rsa2048', 'P-256', '-sha512', ('rsa_padding_mode:pss', 'rsa_pss_saltlen:20')),
        ('P-256', 'rsa2048', '-sha256', ()), ('P-384', 'P-256', '-sha512', ()), ('P-256', 'P-384', '-sha384', ()),
        ('ED25519', 'P-256', None, ()), ('P-256', 'ED25519', '-sha256', ()), ('ML-DSA-65', 'P-256', None, ()),
        ('P-256', 'ML-DSA-65', '-sha256', ())):
    if 'ML-DSA' in ca_kind + leaf_kind and b'ML-DSA-65' not in subprocess.run([tool, 'list', '-signature-algorithms'], capture_output=True).stdout:
        continue
    ck = key(ca_kind)
    ca = root(ck, f'Root {ca_kind}', digest=digest if ca_kind.startswith('rsa') or ca_kind.startswith('P') else None)
    lf = issue(key(leaf_kind), 'leafk', ca, ck, leaf_lines(), digest=digest, sigopt=opts)
    ask('roots ' + chain(ca, r1), '2', f'roots of {ca_kind}')
    ask(f'check 0 test.example {chain(lf)}', '0', f'{leaf_kind} signed by {ca_kind} {digest} {" ".join(opts)}')
    d = bytearray(der(lf))
    d[-5] ^= 1
    ask(f'check 0 test.example {d.hex()}', '2', f'a changed signature, {leaf_kind} by {ca_kind}')
    ask('roots ' + chain(r1), '1', 'one root again')

# 7. DER that is not right, and certificates that were changed: refused,
#    never a crash
base = bytearray(der(l1))
for i in range(300):
    d = bytearray(base)
    kind = i % 3
    if kind == 0:
        d[rnd.randrange(len(d))] ^= 1 << rnd.randrange(8)
    elif kind == 1:
        d = d[:rnd.randrange(len(d))]
    else:
        at = rnd.randrange(len(d))
        d = d[:at] + bytes(rnd.randrange(256) for _ in range(rnd.randrange(1, 5))) + d[at:]
    ask(f'check 0 test.example {d.hex() or "00"} {der(i1).hex()}', 'not 0', f'changed DER {i}')

out, code = run(asks)
check('the program ends well', code == 0, str(code))
check('as many answers', len(out) == len(want), f'{len(out)} {len(want)}')
for a, w, name in zip(out, want, names):
    if w == 'not 0':
        check(name, a != '0' and a != '', repr(a))
    else:
        check(name, a == w, f'{a!r}, not {w!r}')

# certificates that all issue each other: twelve of one name and one key,
# and a server's certificate of that issuer.  No path goes to a root, and
# the search for one tried them in every order: seven took 43 seconds,
# every one more seven times as long.  It checks 100 signatures at most.
mk = key('P-256')
many = [root(mk, 'many of one name') for _ in range(12)]
ml = issue(key('P-256'), 'test.example', many[0], mk, leaf_lines())
t0 = time.time()
try:
    p = subprocess.run(cmd, input=f'roots {der(r1).hex()}\ncheck 0 test.example {chain(ml, *many)}\n', capture_output=True, text=True, timeout=60)
    out, code = p.stdout.split('\n')[:-1], p.returncode
except subprocess.TimeoutExpired:
    out, code = ['no answer in a minute'], -1
took = time.time() - t0
check('twelve certificates that issue each other: no path, soon', code == 0 and out[-1:] == ['2'] and took < 20, f'{out[-1:]} {took:.1f} s')

# the roots of the system: they parse, and a chain of a public server goes
# up to one of them when the network lets openssl fetch it
out, code = run(['system'])
check('the roots of the system', code == 0 and len(out) == 1 and int(out[0]) > 50, str(out))

if fails:
    print(f'{fails} of {count} checks of lib/x509.al failed')
    sys.exit(1)
print(f'x509: {count} checks passed')
