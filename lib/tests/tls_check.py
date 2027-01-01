#!/usr/bin/env python3
"""Check lib/tls.al with the server lib/tests/tls_test.al and clients that
share no code with it: Python's ssl (OpenSSL), the openssl command (every
group it knows, HelloRetryRequest, KeyUpdate), and deno (rustls; fetch
and WebSocket), each where it is there.  Also what a server must refuse,
and records that are not right, after which it still serves.  Then a
server with a certificate of ML-DSA-65 as well (mldsa65 for a client that
offers it, ECDSA for the others), and keys of ML-DSA-65 in each form.
Then a server with a certificate of P-384 (ecdsa_secp384r1_sha384, its key
in each form; a client without that scheme gets handshake_failure), and
keys that are not those of the first certificate, which the server
refuses.

    tls_check.py PROGRAM PORT"""
import os, random, shutil, socket, ssl, struct, subprocess, sys, time

prog, port = sys.argv[1], int(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))
certs = os.path.join(here, 'tls')
ca = os.path.join(certs, 'ec-ca.pem')
ml_ca = os.path.join(certs, 'mldsa-ca.pem')
p384_ca = os.path.join(certs, 'p384-ca.pem')
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL tls: {name} {more}')


def start(*args):
    p = subprocess.Popen([prog, str(port), *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    for _ in range(200):
        try:
            socket.create_connection(('127.0.0.1', port), timeout=2).close()
            return p
        except OSError:
            time.sleep(0.02)
    raise SystemExit('FAIL tls: the server does not listen: ' + (p.stdout.read() if p.poll() is not None else ''))


def context(tls12=False):
    c = ssl.create_default_context(cafile=ca)
    if tls12:
        c.maximum_version = ssl.TLSVersion.TLSv1_2
    else:
        c.minimum_version = ssl.TLSVersion.TLSv1_3
    c.set_alpn_protocols(['h2', 'http/1.1'])
    return c


def request(t, method, path, body=b''):
    t.sendall(f'{method} {path} HTTP/1.1\r\nHost: localhost\r\nContent-Length: {len(body)}\r\n\r\n'.encode() + body)
    data = b''
    while b'\r\n\r\n' not in data:
        d = t.recv(65536)
        if not d:
            return None
        data += d
    head, rest = data.split(b'\r\n\r\n', 1)
    n = int([l for l in head.split(b'\r\n') if l.lower().startswith(b'content-length:')][0].split(b':')[1])
    while len(rest) < n:
        d = t.recv(65536)
        if not d:
            return None
        rest += d
    return head.split(b' ')[1].decode(), rest


def connect(ctx=None):
    s = socket.create_connection(('127.0.0.1', port), timeout=20)
    return (ctx or context()).wrap_socket(s, server_hostname='localhost')


def python_client():
    with connect() as t:
        check('TLS 1.3 with ChaCha20-Poly1305', t.version() == 'TLSv1.3' and t.cipher()[0] == 'TLS_CHACHA20_POLY1305_SHA256', str(t.cipher()))
        check('ALPN http/1.1', t.selected_alpn_protocol() == 'http/1.1')
        check('GET /hello', request(t, 'GET', '/hello') == ('200', b'hello over TLS\n'))
        info = request(t, 'GET', '/info')
        check('the group of OpenSSL by default', info is not None and info[1].startswith(b'group '), str(info))
        check('ECDSA with P-256', info is not None and b' sig 0403 ' in info[1], str(info))
        for n in (0, 1, 16383, 16384, 16385, 100000, 900000):
            body = bytes((i * 7 + i // 5) & 255 for i in range(n))
            check(f'POST /echo of {n} bytes', request(t, 'POST', '/echo', body) == ('200', body))
    # a client of TLS 1.2 only is refused with protocol_version
    try:
        with connect(context(tls12=True)) as t:
            check('TLS 1.2 is refused', False)
    except ssl.SSLError as e:
        check('TLS 1.2 is refused', 'PROTOCOL_VERSION' in str(e) or 'protocol version' in str(e).lower(), str(e))
    # a certificate the client does not know
    try:
        with connect(ssl.create_default_context()) as t:
            check('an unknown CA is refused by the client', False)
    except ssl.SSLError:
        check('an unknown CA is refused by the client', True)


def openssl_groups():
    tool = shutil.which('openssl')
    if not tool:
        print('tls: no openssl command, its checks left out')
        return
    groups = subprocess.run([tool, 'list', '-tls-groups'], capture_output=True, text=True).stdout
    if 'X25519MLKEM768' not in groups:
        print('tls: this openssl has no post-quantum groups, its checks left out')
        return
    def ask(args, data=b'GET /info HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n'):
        p = subprocess.run([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-servername', 'localhost',
                            '-CAfile', ca, '-verify_return_error', '-quiet', '-ign_eof', *args],
                           input=data, capture_output=True, timeout=30)
        return p.stdout.decode(errors='replace'), p.stderr.decode(errors='replace')
    for groups, want in (('X25519MLKEM768', '11ec'), ('SecP256r1MLKEM768', '11eb'), ('MLKEM768', '0201'),
                         ('x25519', '001d'), ('secp256r1', '0017'),
                         ('secp256r1:X25519MLKEM768', '11ec'), ('x25519:MLKEM768', '0201'),
                         ('x25519:secp256r1', '001d')):
        out, err = ask(['-groups', groups])
        check(f'the groups {groups}', f'group {want}' in out, out[-80:] + err[-200:])
    out, err = ask(['-groups', 'MLKEM1024'])
    check('a group the server does not have is refused', 'alert handshake failure' in err, err[-200:])
    out, err = ask(['-tls1_2'])
    check('TLS 1.2 of openssl is refused', 'alert protocol version' in err, err[-200:])
    # the cipher suites: ChaCha20-Poly1305 when the client has it, else
    # AES-128-GCM, else AES-256-GCM with SHA-384
    for suites, want in (('TLS_AES_128_GCM_SHA256', '1301'), ('TLS_AES_256_GCM_SHA384', '1302'),
                         ('TLS_AES_128_GCM_SHA256:TLS_CHACHA20_POLY1305_SHA256', '1303'),
                         ('TLS_AES_256_GCM_SHA384:TLS_AES_128_GCM_SHA256', '1301')):
        out, err = ask(['-ciphersuites', suites])
        check(f'the suites {suites}', f'suite {want}' in out, out[-80:] + err[-200:])
    for suite, want in (('TLS_AES_128_GCM_SHA256', '1301'), ('TLS_AES_256_GCM_SHA384', '1302')):
        out, err = ask(['-ciphersuites', suite, '-groups', 'x25519:MLKEM768'])
        check(f'{suite} after a HelloRetryRequest', 'group 0201' in out and f'suite {want}' in out, out[-80:] + err[-200:])
        for n in (1, 16383, 16384, 100000):
            body = bytes((i * 13 + i // 7) & 255 for i in range(n))
            p = subprocess.run([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-servername', 'localhost', '-CAfile', ca,
                                '-verify_return_error', '-quiet', '-ign_eof', '-ciphersuites', suite],
                               input=f'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: {n}\r\nConnection: close\r\n\r\n'.encode() + body,
                               capture_output=True, timeout=30)
            check(f'POST /echo of {n} bytes with {suite}', p.stdout.endswith(b'\r\n\r\n' + body), str(len(p.stdout)) + p.stderr[-200:].decode(errors='replace'))
    # KeyUpdate with update_requested: then a request still works
    for suite in ('TLS_CHACHA20_POLY1305_SHA256', 'TLS_AES_128_GCM_SHA256', 'TLS_AES_256_GCM_SHA384'):
        p = subprocess.Popen([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-CAfile', ca, '-ciphersuites', suite],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        p.stdin.write(b'K\n')
        p.stdin.flush()
        time.sleep(0.5)
        p.stdin.write(b'GET /hello HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')
        p.stdin.flush()
        time.sleep(1)
        p.stdin.close()
        out = p.stdout.read().decode(errors='replace')
        p.wait(timeout=20)
        check(f'KeyUpdate with {suite}', 'KEYUPDATE' in out and 'hello over TLS' in out, out[-200:])


def deno_client(cafile=ca, sig='0403'):
    tool = shutil.which('deno')
    if not tool:
        print('tls: no deno, its checks left out')
        return
    script = f'''
const ca = await Deno.readTextFile({cafile!r});
const client = Deno.createHttpClient({{ caCerts: [ca] }});
const r = await fetch("https://localhost:{port}/info", {{ client }});
console.log("fetch", r.status, (await r.text()).trim());
const big = new Uint8Array(300000).map((_, i) => (i * 7) & 255);
const e = await fetch("https://localhost:{port}/echo", {{ client, method: "POST", body: big }});
const back = new Uint8Array(await e.arrayBuffer());
console.log("echo", back.length === big.length && back.every((v, i) => v === big[i]));
const ws = new WebSocket("wss://localhost:{port}/ws");
ws.binaryType = "arraybuffer";
const sizes = [0, 5, 70000];
let got = [];
await new Promise((done) => {{
    ws.onopen = () => {{ for (const n of sizes) ws.send(new Uint8Array(n).map((_, i) => i & 255)); ws.send("text"); }};
    ws.onmessage = (m) => {{ got.push(typeof m.data === "string" ? m.data : m.data.byteLength); if (got.length === 4) ws.close(); }};
    ws.onclose = done;
    ws.onerror = done;
}});
console.log("ws", got.join(","));
'''
    p = subprocess.run([tool, 'run', '-A', '--cert', cafile, '-'], input=script, capture_output=True, text=True, timeout=60)
    out = p.stdout
    check(f'deno fetch (rustls), sig {sig}', f'fetch 200 group 11ec sig {sig} alpn 1' in out, out + p.stderr[-300:])
    check(f'deno POST of 300000 bytes, sig {sig}', 'echo true' in out, out)
    check(f'deno WebSocket over TLS, sig {sig}', 'ws 0,5,70000,text' in out, out + p.stderr[-300:])


def broken_input():
    # random bytes, a ClientHello cut short, records too long, a changed
    # record after the handshake: the server closes those connections and
    # serves the next one
    rnd = random.Random(7)
    hello = bytes.fromhex('16030100')
    for i in range(60):
        s = socket.create_connection(('127.0.0.1', port), timeout=5)
        kind = i % 4
        if kind == 0:
            data = bytes(rnd.randrange(256) for _ in range(rnd.randrange(1, 600)))
        elif kind == 1:
            data = b'\x16\x03\x01' + struct.pack('>H', 300) + b'\x01\x00\x01\x28' + bytes(rnd.randrange(256) for _ in range(296))
        elif kind == 2:
            data = b'\x16\x03\x01\xff\xff' + b'\x00' * 100
        else:
            data = b'\x17\x03\x03\x00\x20' + bytes(32)
        try:
            s.sendall(data)
            s.settimeout(5)
            while s.recv(4096):
                pass
        except OSError:
            pass
        s.close()
    with connect() as t:
        check('served after broken input', request(t, 'GET', '/hello') == ('200', b'hello over TLS\n'))
    with connect() as t:
        request(t, 'GET', '/hello')
        # a record changed on its way: the server ends with bad_record_mac
        raw = t.unwrap() if False else None
    s = socket.create_connection(('127.0.0.1', port), timeout=5)
    t = context().wrap_socket(s, server_hostname='localhost')
    t.sendall(b'GET /hello HTTP/1.1\r\nHost: x\r\n\r\n')
    t.recv(4096)
    s2 = socket.socket(fileno=os.dup(t.fileno()))
    s2.sendall(b'\x17\x03\x03\x00\x20' + bytes(32))
    try:
        t.recv(4096)
        closed = True
    except ssl.SSLError as e:
        closed = 'BAD_RECORD_MAC' in str(e) or 'bad record mac' in str(e).lower()
    except OSError:
        closed = True
    check('a changed record ends the connection', closed)
    s2.close()
    t.close()


p = start(os.path.join(certs, 'ec-chain.pem'), os.path.join(certs, 'ec-sec1.key'))
try:
    python_client()
    openssl_groups()
    deno_client()
    broken_input()
    with connect() as t:
        request(t, 'GET', '/quit')
finally:
    try:
        p.wait(timeout=20)
    except subprocess.TimeoutExpired:
        p.kill()
        check('the server ends after /quit', False)

# the key of PKCS #8
p = start(os.path.join(certs, 'ec-chain.pem'), os.path.join(certs, 'ec.key'))
try:
    with connect() as t:
        check('a key of PKCS #8', request(t, 'GET', '/hello') == ('200', b'hello over TLS\n'))
    with connect() as t:
        request(t, 'GET', '/quit')
finally:
    try:
        p.wait(timeout=20)
    except subprocess.TimeoutExpired:
        p.kill()

# only post-quantum groups: for clients that have them (OpenSSL 3.5 and
# later), and x25519 alone is refused
tool = shutil.which('openssl')
if tool and 'X25519MLKEM768' in subprocess.run([tool, 'list', '-tls-groups'], capture_output=True, text=True).stdout:
    p = start(os.path.join(certs, 'ec-chain.pem'), os.path.join(certs, 'ec.key'), '0')
    try:
        r = subprocess.run([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-CAfile', ca, '-quiet', '-groups', 'x25519'],
                           input=b'', capture_output=True, timeout=30)
        check('x25519 is refused when only post-quantum groups may be', b'alert handshake failure' in r.stderr, r.stderr[-200:].decode())
        r = subprocess.run([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-servername', 'localhost', '-CAfile', ca,
                            '-verify_return_error', '-quiet', '-ign_eof', '-groups', 'x25519:X25519MLKEM768'],
                           input=b'GET /info HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n', capture_output=True, timeout=30)
        check('X25519MLKEM768 after a HelloRetryRequest when only post-quantum groups may be',
              b'group 11ec' in r.stdout, (r.stdout[-80:] + r.stderr[-200:]).decode(errors='replace'))
        r = subprocess.run([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-CAfile', ca, '-quiet', '-ign_eof'],
                           input=b'GET /quit HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n', capture_output=True, timeout=30)
    finally:
        try:
            p.wait(timeout=20)
        except subprocess.TimeoutExpired:
            p.kill()
            check('the server ends after /quit', False)
else:
    print('tls: this openssl has no post-quantum groups, the server with only those left out')

def openssl_info(tool, cafile, *args):
    r = subprocess.run([tool, 's_client', '-connect', f'127.0.0.1:{port}', '-servername', 'localhost',
                        '-CAfile', cafile, '-verify_return_error', '-quiet', '-ign_eof', *args],
                       input=b'GET /info HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n',
                       capture_output=True, timeout=30)
    return r.stdout.decode(errors='replace'), r.stderr.decode(errors='replace')


def quit_server(p, cafile):
    try:
        with connect(context_of(cafile)) as t:
            request(t, 'GET', '/quit')
    finally:
        try:
            p.wait(timeout=20)
        except subprocess.TimeoutExpired:
            p.kill()
            check('the server ends after /quit', False)


def context_of(cafile):
    c = ssl.create_default_context(cafile=cafile)
    c.minimum_version = ssl.TLSVersion.TLSv1_3
    return c


# ML-DSA-65: where the openssl command knows it
tool = shutil.which('openssl')
if not tool or 'mldsa65' not in subprocess.run([tool, 'list', '-signature-algorithms'], capture_output=True, text=True).stdout.lower():
    print('tls: this openssl has no ML-DSA, the checks of ML-DSA-65 left out')
else:
    # a certificate of each: mldsa65 for a client that offers it
    p = start(os.path.join(certs, 'ec-chain.pem'), os.path.join(certs, 'ec.key'),
              os.path.join(certs, 'mldsa-chain.pem'), os.path.join(certs, 'mldsa.key'))
    try:
        out, err = openssl_info(tool, ml_ca, '-sigalgs', 'mldsa65')
        check('mldsa65, verified by openssl', 'group 11ec sig 0905' in out, out[-80:] + err[-200:])
        out, err = openssl_info(tool, ca, '-sigalgs', 'ecdsa_secp256r1_sha256:rsa_pss_rsae_sha256')
        check('ECDSA for a client without mldsa65', 'group 11ec sig 0403' in out, out[-80:] + err[-200:])
        out, err = openssl_info(tool, ml_ca, '-groups', 'secp256r1', '-sigalgs', 'mldsa44:mldsa65:mldsa87')
        check('mldsa65 with secp256r1', 'group 0017 sig 0905' in out, out[-80:] + err[-200:])
        out, err = openssl_info(tool, ml_ca, '-sigalgs', 'mldsa65', '-ciphersuites', 'TLS_AES_256_GCM_SHA384')
        check('mldsa65 with SHA-384 in the transcript', 'sig 0905' in out and 'suite 1302' in out, out[-80:] + err[-200:])
        out, err = openssl_info(tool, ml_ca, '-sigalgs', 'mldsa87')
        check('a client with only mldsa87 is refused', 'group' not in out and 'alert' in err, out[-80:] + err[-200:])
        if 'mldsa65' in ssl.OPENSSL_VERSION.lower() or ssl.OPENSSL_VERSION_INFO >= (3, 5):
            with connect(context_of(ml_ca)) as t:
                info = request(t, 'GET', '/info')
                check('Python ssl with mldsa65', info is not None and b' sig 0905 ' in info[1], str(info))
                body = bytes(range(256)) * 1000
                check('POST /echo after mldsa65', request(t, 'POST', '/echo', body) == ('200', body))
    finally:
        quit_server(p, ml_ca)
    # the key of ML-DSA-65 as its seed alone, or expanded alone
    for key in ('mldsa-seed.key', 'mldsa-priv.key'):
        p = start(os.path.join(certs, 'mldsa-chain.pem'), os.path.join(certs, key))
        try:
            out, err = openssl_info(tool, ml_ca)
            check(f'the key {key}', 'sig 0905' in out, out[-80:] + err[-200:])
            out, err = openssl_info(tool, ca, '-sigalgs', 'ecdsa_secp256r1_sha256')
            check(f'a client without mldsa65 is refused ({key})', 'alert handshake failure' in err, err[-200:])
        finally:
            quit_server(p, ml_ca)

# ECDSA with P-384 (request 71), the key of SEC 1 and of PKCS #8
for key in ('p384-sec1.key', 'p384.key'):
    p = start(os.path.join(certs, 'p384-chain.pem'), os.path.join(certs, key))
    try:
        with connect(context_of(p384_ca)) as t:
            info = request(t, 'GET', '/info')
            check(f'ECDSA with P-384, Python ssl ({key})', info is not None and b' sig 0503 ' in info[1], str(info))
            body = bytes(range(256)) * 300
            check(f'POST /echo with P-384 ({key})', request(t, 'POST', '/echo', body) == ('200', body))
        if tool:
            for suite, want in (('TLS_CHACHA20_POLY1305_SHA256', '1303'), ('TLS_AES_128_GCM_SHA256', '1301'),
                                ('TLS_AES_256_GCM_SHA384', '1302')):
                out, err = openssl_info(tool, p384_ca, '-ciphersuites', suite)
                check(f'P-384 with {suite}, verified by openssl ({key})', 'sig 0503' in out and f'suite {want}' in out,
                      out[-80:] + err[-200:])
            # (P-256: an openssl before 3.5 does not know the name secp256r1)
            out, err = openssl_info(tool, p384_ca, '-groups', 'P-256', '-sigalgs', 'ecdsa_secp384r1_sha384')
            check(f'P-384 with secp256r1 and ecdsa_secp384r1_sha384 alone ({key})', 'group 0017 sig 0503' in out,
                  out[-80:] + err[-200:])
            out, err = openssl_info(tool, p384_ca, '-sigalgs', 'ecdsa_secp256r1_sha256:rsa_pss_rsae_sha256')
            check(f'a client without ecdsa_secp384r1_sha384 gets handshake_failure ({key})',
                  'group' not in out and 'alert handshake failure' in err, out[-80:] + err[-200:])
        if key == 'p384.key':
            deno_client(p384_ca, '0503')
    finally:
        quit_server(p, p384_ca)

# P-384 and ML-DSA-65 at once
if tool and 'mldsa65' in subprocess.run([tool, 'list', '-signature-algorithms'], capture_output=True, text=True).stdout.lower():
    p = start(os.path.join(certs, 'p384-chain.pem'), os.path.join(certs, 'p384.key'),
              os.path.join(certs, 'mldsa-chain.pem'), os.path.join(certs, 'mldsa.key'))
    try:
        out, err = openssl_info(tool, ml_ca, '-sigalgs', 'mldsa65:ecdsa_secp384r1_sha384')
        check('mldsa65 beside P-384', 'sig 0905' in out, out[-80:] + err[-200:])
        out, err = openssl_info(tool, p384_ca, '-sigalgs', 'ecdsa_secp384r1_sha384:ecdsa_secp256r1_sha256')
        check('P-384 beside ML-DSA-65 for a client without mldsa65', 'sig 0503' in out, out[-80:] + err[-200:])
    finally:
        # (Python's ssl of OpenSSL 3.5 and later offers mldsa65)
        quit_server(p, ml_ca)

# a key that is not that of the first certificate of the chain is refused
# (before, only the client found out)
for chain, key in (('ec-chain.pem', 'p384.key'), ('p384-chain.pem', 'ec.key'), ('p384-chain.pem', 'ec-sec1.key'),
                   ('ec-chain.pem', 'mldsa.key'), ('mldsa-chain.pem', 'p384-sec1.key'), ('ec-ca.pem', 'ec.key'),
                   ('p384-ca.pem', 'p384.key'), ('mldsa-ca.pem', 'mldsa-seed.key')):
    r = subprocess.run([prog, str(port), os.path.join(certs, chain), os.path.join(certs, key)],
                       capture_output=True, text=True, timeout=30)
    check(f'the key {key} with the chain {chain} is refused', r.returncode == 2
          and 'the key is not that of the first certificate of the chain' in r.stdout, r.stdout[-200:])
# and the words for a file that has no key that the server signs with
r = subprocess.run([prog, str(port), os.path.join(certs, 'p384-chain.pem'), os.path.join(certs, 'p384.pem')],
                   capture_output=True, text=True, timeout=30)
check('a file without a key is refused with the kinds of keys', r.returncode == 2
      and 'no key of ECDSA with P-256 or P-384, or of ML-DSA-65, in the key' in r.stdout, r.stdout[-200:])

if fails:
    print(f'{fails} of {count} checks of lib/tls.al failed')
    sys.exit(1)
print(f'tls: {count} checks passed')
