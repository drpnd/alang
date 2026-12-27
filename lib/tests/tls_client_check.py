#!/usr/bin/env python3
"""Check the client side of lib/tls.al (lib/tests/tls_client_test.al)
against servers that share no code with it: openssl s_server with every
group (also through HelloRetryRequest), every cipher suite and keys of
P-256, P-384, RSA (PSS with SHA-256, SHA-384, SHA-512), Ed25519 and
ML-DSA-65, with KeyUpdate and a request for a certificate of the client;
the server of lib/tls.al; Python's ssl after STARTTLS; and servers that
are wrong: an unknown CA, another name, an expired certificate, TLS 1.2
only, and answers that are broken.  With TLS_WORLD=1 also the mail
servers of Gmail, Outlook, Yahoo, Fastmail and iCloud, with the system's
roots.

    tls_client_check.py CLIENT SERVER PORT

CLIENT is tls_client_test, SERVER tls_test (the server of lib/tls.al)."""
import os, random, shutil, socket, ssl, subprocess, sys, tempfile, threading, time
import atexit

client, server, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
here = os.path.dirname(os.path.abspath(__file__))
fails = count = 0
tool = shutil.which('openssl')
if not tool or 'X25519MLKEM768' not in subprocess.run([tool, 'list', '-tls-groups'], capture_output=True, text=True).stdout:
    print('tls_client: no openssl with post-quantum groups, its checks left out')
    tool = None
work = tempfile.mkdtemp()
atexit.register(shutil.rmtree, work, ignore_errors=True)
n_serial = [10]


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL tls_client: {name} {more}')


def ossl(*args, data=None):
    p = subprocess.run([tool, *args], capture_output=True, cwd=work, input=data)
    if p.returncode != 0:
        raise SystemExit(f'FAIL tls_client: openssl {" ".join(args)}: {p.stderr.decode()}')
    return p.stdout


def path(name):
    return os.path.join(work, name)


def key(kind):
    k = path(f'{kind}-{n_serial[0]}.key')
    n_serial[0] += 1
    if kind.startswith('rsa'):
        ossl('genpkey', '-algorithm', 'RSA', '-pkeyopt', f'rsa_keygen_bits:{kind[3:]}', '-out', k)
    elif kind in ('P-256', 'P-384'):
        ossl('genpkey', '-algorithm', 'EC', '-pkeyopt', f'ec_paramgen_curve:{kind}', '-out', k)
    else:
        ossl('genpkey', '-algorithm', kind, '-out', k)
    return k


def ca(name, days=3650):
    k = key('P-256')
    c = path(f'{name}.pem')
    ossl('req', '-x509', '-new', '-key', k, '-subj', f'/CN={name}', '-days', str(days), '-out', c,
         '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign')
    return c, k


def leaf(kind, cac, cak, san='DNS:localhost,IP:127.0.0.1', days=365):
    k = key(kind)
    csr = path(f'leaf{n_serial[0]}.csr')
    c = path(f'leaf{n_serial[0]}.pem')
    n_serial[0] += 1
    ext = path(f'leaf{n_serial[0]}.ext')
    open(ext, 'w').write(f'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n'
                         f'extendedKeyUsage=serverAuth\nsubjectAltName={san}\n')
    ossl('req', '-new', '-key', k, '-subj', '/CN=leaf', '-out', csr)
    ossl('x509', '-req', '-in', csr, '-CA', cac, '-CAkey', cak, '-set_serial', str(n_serial[0]), '-days', str(days),
         '-extfile', ext, '-out', c)
    return c, k


def wait_port(p, proc=None):
    for _ in range(300):
        try:
            socket.create_connection(('127.0.0.1', p), timeout=1).close()
            return True
        except OSError:
            if proc is not None and proc.poll() is not None:
                return False
            time.sleep(0.02)
    return False


def run_client(roots, name='localhost', now=0, data=b'', mode=None, at='127.0.0.1', p=None):
    args = [client, at, str(p or port), name, roots, str(now)]
    if mode:
        args.append(mode)
    r = subprocess.run(args, input=data, capture_output=True, timeout=90)
    global raw
    raw = r.stdout
    return r.stdout.decode(errors='replace'), r.returncode


raw = b''


def s_server(cert, k, *args, chain=None, www=True):
    cmd = [tool, 's_server', '-accept', str(port), '-cert', cert, '-key', k, '-naccept', '1', '-quiet']
    if chain:
        cmd += ['-cert_chain', chain]
    if www:
        cmd.append('-www')
    cmd += list(args)
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=work)
    if not wait_port(port, p):
        raise SystemExit('FAIL tls_client: openssl s_server does not listen: ' + p.stdout.read().decode(errors='replace'))
    # the probe of wait_port took the one connection; another server
    p.kill()
    p.wait()
    cmd[cmd.index('-naccept') + 1] = '1'
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=work)
    time.sleep(0.3)
    return p


def stop(p):
    try:
        p.kill()
    except OSError:
        pass
    p.wait()


def first_line(out):
    return out.split('\n')[0]


if tool:
    cac, cak = ca('Client Test CA')
    other_ca, _ = ca('Another CA')
    certs = {kind: leaf(kind, cac, cak) for kind in ('P-256', 'P-384', 'rsa2048', 'ED25519')}
    if b'ML-DSA-65' in subprocess.run([tool, 'list', '-signature-algorithms'], capture_output=True).stdout:
        certs['ML-DSA-65'] = leaf('ML-DSA-65', cac, cak)
    GET = b'GET / HTTP/1.0\r\n\r\n'

    # groups, also through HelloRetryRequest
    for group, want in (('X25519MLKEM768', '11ec'), ('x25519', '001d'), ('secp256r1', '0017'),
                        ('MLKEM768', '0201'), ('SecP256r1MLKEM768', '11eb'), ('secp384r1:x25519', '001d')):
        c, k = certs['P-256']
        p = s_server(c, k, '-groups', group)
        out, code = run_client(cac, data=GET)
        stop(p)
        check(f'the group {group}', first_line(out) == f'ready {want} 0403 1303' and 'HTTP/1.0 200 ok' in out, out[:200])
    p = s_server(*certs['P-256'], '-groups', 'secp384r1')
    out, code = run_client(cac)
    stop(p)
    check('a server without a group of the client', first_line(out).startswith('fail'), out[:200])

    # cipher suites
    for suites, want in (('TLS_AES_128_GCM_SHA256', '1301'), ('TLS_AES_256_GCM_SHA384', '1302'),
                         ('TLS_CHACHA20_POLY1305_SHA256', '1303')):
        p = s_server(*certs['P-256'], '-ciphersuites', suites)
        out, code = run_client(cac, data=GET)
        stop(p)
        check(f'the suite {suites}', first_line(out) == f'ready 11ec 0403 {want}' and 'HTTP/1.0 200 ok' in out, out[:200])

    # keys of every kind, and their signature schemes
    schemes = [('P-384', (), '0503'), ('rsa2048', (), '0804'), ('rsa2048', ('-sigalgs', 'rsa_pss_rsae_sha384'), '0805'),
               ('rsa2048', ('-sigalgs', 'rsa_pss_rsae_sha512'), '0806'), ('ED25519', (), '0807')]
    if 'ML-DSA-65' in certs:
        schemes.append(('ML-DSA-65', (), '0905'))
    for kind, extra, want in schemes:
        p = s_server(*certs[kind], *extra)
        out, code = run_client(cac, data=GET)
        stop(p)
        check(f'a key of {kind} {" ".join(extra)}', first_line(out) == f'ready 11ec {want} 1303' and 'HTTP/1.0 200 ok' in out, out[:200])

    # what the client must refuse
    c, k = certs['P-256']
    for name, roots, now, want in (('another name', cac, 0, 'fail 42 '), ('an unknown CA', other_ca, 0, 'fail 48 '),
                                   ('expired', cac, int(time.time()) + 400 * 86400, 'fail 45 '),
                                   ('not valid yet', cac, int(time.time()) - 10 * 86400, 'fail 45 ')):
        p = s_server(c, k)
        out, code = run_client(roots, name='otherhost' if name == 'another name' else 'localhost', now=now)
        stop(p)
        check(f'refused: {name}', first_line(out).startswith(want), out[:200])
    p = s_server(c, k, '-tls1_2')
    out, code = run_client(cac)
    stop(p)
    check('refused: a server of TLS 1.2 only', first_line(out).startswith('fail'), out[:200])
    # an intermediate that the server does not send
    ic, ik = ca('Intermediate')
    csr = path('inter.csr')
    ossl('req', '-new', '-key', ik, '-subj', '/CN=Intermediate', '-out', csr)
    open(path('ca.ext'), 'w').write('basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n')
    ossl('x509', '-req', '-in', csr, '-CA', cac, '-CAkey', cak, '-set_serial', '78', '-days', '365', '-extfile', path('ca.ext'), '-out', path('inter.pem'))
    lc, lk = leaf('P-256', path('inter.pem'), ik)
    p = s_server(lc, lk)
    out, code = run_client(cac)
    stop(p)
    check('refused: the intermediate missing', first_line(out).startswith('fail 48 '), out[:200])
    p = s_server(lc, lk, chain=path('inter.pem'))
    out, code = run_client(cac, data=GET)
    stop(p)
    check('an intermediate that the server sends', first_line(out).startswith('ready') and 'HTTP/1.0 200 ok' in out, out[:200])

    # a request for a certificate of the client: it has none to give
    p = s_server(c, k, '-verify', '1')
    out, code = run_client(cac, data=GET)
    stop(p)
    check('a server that asks for a certificate', first_line(out).startswith('ready') and 'HTTP/1.0 200 ok' in out, out[:200])

    # KeyUpdate of the server, with and without update_requested; then
    # the server's words still come
    for cmd in (b'k\n', b'K\n'):
        p = s_server(c, k, www=False)
        cl = subprocess.Popen([client, '127.0.0.1', str(port), 'localhost', cac, '0'], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        cl.stdin.close()
        time.sleep(0.8)
        p.stdin.write(cmd)
        p.stdin.flush()
        time.sleep(0.3)
        p.stdin.write(b'after the update\n')
        p.stdin.flush()
        out = cl.stdout.read().decode(errors='replace')
        cl.wait(timeout=30)
        stop(p)
        check(f'KeyUpdate of the server ({cmd[:1].decode()})', 'after the update' in out, out[:200])

# the server of lib/tls.al, with certificates of ECDSA and ML-DSA-65
certs_dir = os.path.join(here, 'tls')
sp = subprocess.Popen([server, str(port + 1), os.path.join(certs_dir, 'ec-chain.pem'), os.path.join(certs_dir, 'ec.key'),
                       os.path.join(certs_dir, 'mldsa-chain.pem'), os.path.join(certs_dir, 'mldsa.key')],
                      stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
if wait_port(port + 1, sp):
    out, code = run_client(os.path.join(certs_dir, 'mldsa-ca.pem'), data=b'GET /hello HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n', p=port + 1)
    check('the server of lib/tls.al, ML-DSA-65', first_line(out) == 'ready 11ec 0905 1303' and 'hello over TLS' in out, out[:200])
    out, code = run_client(os.path.join(certs_dir, 'ec-ca.pem'), p=port + 1)
    check('the server of lib/tls.al: the roots of ECDSA do not take ML-DSA', first_line(out).startswith('fail 48 '), out[:200])
    body = bytes(range(256)) * 400
    out, code = run_client(os.path.join(certs_dir, 'mldsa-ca.pem'),
                           data=b'POST /echo HTTP/1.1\r\nHost: x\r\nConnection: close\r\nContent-Length: %d\r\n\r\n' % len(body) + body, p=port + 1)
    check('the server of lib/tls.al: 102400 bytes there and back', raw.endswith(b'\r\n\r\n' + body), str(len(raw)))
    out, code = run_client(os.path.join(certs_dir, 'mldsa-ca.pem'), data=b'GET /quit HTTP/1.1\r\nHost: x\r\n\r\n', p=port + 1)
else:
    check('the server of lib/tls.al starts', False)
try:
    sp.wait(timeout=20)
except subprocess.TimeoutExpired:
    sp.kill()

# STARTTLS with Python's ssl
if tool:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    ctx.load_cert_chain(*certs['P-256'])
    ls = socket.socket()
    ls.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    ls.bind(('127.0.0.1', port + 2))
    ls.listen(1)
    got = []

    def starttls_server():
        c, _ = ls.accept()
        c.sendall(b'* OK plain text first\r\n')
        line = b''
        while not line.endswith(b'\n'):
            line += c.recv(1)
        got.append(line)
        c.sendall(b'OK begin TLS\r\n')
        t = ctx.wrap_socket(c, server_side=True)
        data = t.recv(100)
        t.sendall(b'got: ' + data)
        t.close()

    th = threading.Thread(target=starttls_server, daemon=True)
    th.start()
    out, code = run_client(cac, data=b'hello\r\n', mode='starttls', p=port + 2)
    th.join(timeout=10)
    check('STARTTLS', got == [b'STARTTLS\r\n'] and first_line(out).startswith('ready') and 'got: hello' in out, repr(got) + out[:200])
    ls.close()

# servers that answer what is not TLS: the client fails and ends
rnd = random.Random(8446)
for i, answer in enumerate([b'garbage that is not TLS\r\n', b'\x16\x03\x03\x00\x04\x02\x00\x00\x00',
                            b'\x15\x03\x03\x00\x02\x02\x28', bytes(rnd.randrange(256) for _ in range(300)), b'']):
    ls = socket.socket()
    ls.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    ls.bind(('127.0.0.1', port + 3))
    ls.listen(1)

    def bad_server():
        c, _ = ls.accept()
        c.recv(4096)
        if answer:
            c.sendall(answer)
        time.sleep(0.2)
        c.close()

    th = threading.Thread(target=bad_server, daemon=True)
    th.start()
    out, code = run_client(os.path.join(certs_dir, 'ec-ca.pem'), p=port + 3)
    th.join(timeout=10)
    ls.close()
    check(f'a server that answers what is not TLS ({i})', first_line(out).startswith('fail') and code == 2, out[:200])

# the world, when asked
if os.environ.get('TLS_WORLD') == '1':
    for host, p, line in (('imap.gmail.com', 993, b'a1 LOGOUT\r\n'), ('smtp.gmail.com', 465, b'QUIT\r\n'),
                          ('outlook.office365.com', 993, b'a1 LOGOUT\r\n'), ('imap.mail.yahoo.com', 993, b'a1 LOGOUT\r\n'),
                          ('imap.fastmail.com', 993, b'a1 LOGOUT\r\n'), ('imap.mail.me.com', 993, b'a1 LOGOUT\r\n')):
        r = subprocess.run([client, host, str(p), host, 'system'], input=line, capture_output=True, timeout=90)
        out = r.stdout.decode(errors='replace')
        check(f'{host}:{p}', first_line(out).startswith('ready') and ('OK' in out or '220' in out or 'BYE' in out), out[:120])
        print(f'tls_client: {host}:{p}: {first_line(out)}')

if fails:
    print(f'{fails} of {count} checks of the client of lib/tls.al failed')
    sys.exit(1)
print(f'tls_client: {count} checks passed')
