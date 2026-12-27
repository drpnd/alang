#!/usr/bin/env python3
"""Check lib/httpc.al (lib/tests/httpc_test.al) against the HTTP server
of deno (hyper: HTTP/2 and HTTP/1.1, httpc_serve.js): requests and
answers with bodies of many sizes, many requests at once on one
connection of HTTP/2 and one after the other with keep-alive in
HTTP/1.1, uploads within the server's windows, many headers (HPACK with
the server's dynamic table), PING, RST_STREAM, chunks, 204, the server
going away and coming back (the client connects again), coroutines and
plain TCP.  With TLS_WORLD=1 also servers of the world, and with
APNS_KEY_FILE, APNS_KEY_ID, APNS_TEAM_ID, APNS_TOPIC (and APNS_DEVICE) a
push to Apple's sandbox (api.sandbox.push.apple.com) with a token of
ES256 made here.

    httpc_check.py PROGRAM PORT"""
import os, shutil, socket, subprocess, sys, time
import atexit

prog, port = sys.argv[1], int(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))
certs = os.path.join(here, 'tls')
ca = os.path.join(certs, 'ec-ca.pem')
fails = count = 0
deno = shutil.which('deno')


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL httpc: {name} {more}')


def fnv(b):
    h = 0xcbf29ce484222325
    for x in b:
        h = ((h ^ x) * 0x100000001b3) & 0xffffffffffffffff
    return f'{h:016x}'


def big(n):
    return bytes(((i * 7 + (i >> 8)) & 255) for i in range(n))


def serve(plain=None):
    args = [deno, 'run', '-A', os.path.join(here, 'httpc_serve.js'), str(port), os.path.join(certs, 'ec.pem'), os.path.join(certs, 'ec.key')]
    if plain:
        args.append(str(plain))
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    for _ in range(300):
        try:
            socket.create_connection(('127.0.0.1', port), timeout=1).close()
            return p
        except OSError:
            time.sleep(0.02)
    raise SystemExit('FAIL httpc: the server of deno does not listen')


def run(lines, timeout=120):
    r = subprocess.run([prog], input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=timeout)
    return r.stdout.split('\n')[:-1], r.returncode


def line(i, status, body, echo='-', length='-', error=0):
    return f'{i} {status} {error} {len(body)} {fnv(body)} {echo} {length}'


if not deno:
    print('httpc: no deno, its checks left out')
    sys.exit(0)

srv = serve(plain=port + 1)
try:
    for want, name in ((2, 'HTTP/2'), (1, 'HTTP/1.1')):
        asks, want_out = [f'new {port} {want} {ca}'], []
        n = 0
        cases = [('GET', '/hello', b'', b'hello'), ('GET', '/status?code=204', b'', b''),
                 ('GET', '/big?n=0', b'', b''), ('GET', '/big?n=1', b'', big(1)), ('GET', '/big?n=16384', b'', big(16384)),
                 ('GET', '/big?n=16385', b'', big(16385)), ('GET', '/big?n=1000000', b'', big(1000000)),
                 ('GET', '/stream?n=70', b'', b''.join(bytes([65 + i % 26]) * 1000 for i in range(70))),
                 ('POST', '/echo', b'', b''), ('POST', '/echo', b'x', b'x'), ('POST', '/echo', big(70000), big(70000)),
                 ('POST', '/echo', big(2000000), big(2000000)), ('GET', '/many-headers?n=60', b'', b'headers'),
                 ('GET', '/many-headers?n=60', b'', b'headers'), ('GET', '/nothing', b'', b'not found')]
        for method, path, body, answer in cases:
            asks.append(f'req {method} {path} {body.hex() or "-"} x-echo e{n}')
            status = 200
            if '204' in path:
                status = 204
            if path == '/nothing':
                status = 404
            echo = f'e{n}' if path == '/echo' else '-'
            length = str(len(body)) if path == '/echo' else '-'
            want_out.append(line(n, status, answer, echo, length))
            n += 1
        asks.append('wait')
        asks.append('proto')
        want_out.append(str(want))
        # many at once: 40 slow answers of 300 ms
        t_asks = [f'req GET /slow?ms=300&id={i} -' for i in range(40)]
        asks += t_asks + ['wait']
        for i in range(40):
            want_out.append(line(n + i, 200, f'slow {i}'.encode()))
        n += 40
        # in a coroutine
        asks += [f'req GET /big?n={k} -' for k in (5, 50000, 300000)] + ['cowait']
        for k in (5, 50000, 300000):
            want_out.append(line(n, 200, big(k)))
            n += 1
        start = time.time()
        out, code = run(asks)
        took = time.time() - start
        check(f'{name}: the program ends well', code == 0, str(code))
        check(f'{name}: as many answers', len(out) == len(want_out), f'{len(out)} {len(want_out)}')
        for a, w in zip(out, want_out):
            check(f'{name}: {w[:40]}', a == w, f'{a!r} not {w!r}')
        if want == 2:
            check('HTTP/2: 40 slow answers at once', took < 6, f'{took:.1f} s')
        # PING, RST_STREAM
        if want == 2:
            out, code = run([f'new {port} 2 {ca}', 'req GET /hello -', 'wait', 'ping', 'ping', 'req GET /reset -', 'req GET /hello -', 'wait'])
            check('HTTP/2: PING', out[1:3] == ['pong 1', 'pong 1'], str(out))
            check('HTTP/2: RST_STREAM ends one request', len(out) > 4 and out[3].split(' ')[2] == '2', str(out))
            check('HTTP/2: the next request still goes', len(out) > 4 and out[4] == line(2, 200, b'hello'), str(out))

    # plain TCP, HTTP/1.1
    out, code = run([f'plain {port + 1} 1', 'req GET /hello -', 'req POST /echo 616263 x-echo p', 'req GET /stream?n=3 -', 'wait', 'proto'])
    check('plain HTTP/1.1', out == [line(0, 200, b'hello'), line(1, 200, b'abc', 'p', '3'),
                                    line(2, 200, b'A' * 1000 + b'B' * 1000 + b'C' * 1000), '1'], str(out))
    # a path or a field with a line break in it would be more lines of the
    # request, or a second request, as a server of HTTP/1.1 reads it: such
    # a request is not sent (error -5), and what follows goes on
    evil_path = b'/hello HTTP/1.1\r\nx-echo: smuggled\r\n\r\nGET /echo'
    hx = lambda t: t.hex()
    out, code = run([f'plain {port + 1} 1', f'reqx GET {hx(evil_path)} - -', 'reqx GET ' + hx(b'/hello') + ' ' + hx(b'x-echo') + ' ' + hx(b'a\r\nx-length: 9'),
                     'reqx GET ' + hx(b'/he llo') + ' - -', 'reqx GET ' + hx(b'/hello') + ' ' + hx(b'x echo') + ' ' + hx(b'v'),
                     'reqx GET ' + hx(b'/hello') + ' ' + hx(b'x-echo') + ' ' + hx(b'two words'), 'wait'])
    refused = [l.split(' ')[1:3] for l in out[:4]]
    check('HTTP/1.1: a path with a line break in it is not sent', refused[:1] == [['0', '-5']], str(out[:1]))
    check('HTTP/1.1: nor a field whose value has one', refused[1:2] == [['0', '-5']], str(out[1:2]))
    check('HTTP/1.1: nor a path with a space, nor a name with one', refused[2:4] == [['0', '-5'], ['0', '-5']], str(out[2:4]))
    check('HTTP/1.1: a value of two words goes', out[4:5] == [line(4, 200, b'hello')], str(out[4:5]))
    for want in (2,):
        out, code = run([f'new {port} {want} {ca}', f'reqx GET {evil_path.hex()} - -', 'req GET /hello -', 'wait'])
        check('HTTP/2: the same', len(out) == 2 and out[0].split(' ')[1:3] == ['0', '-5'] and out[1] == line(1, 200, b'hello'), str(out))
finally:
    pass

# the server goes away and comes back: the client connects again
for want in (2, 1):
    srv2 = srv
    p = subprocess.Popen([prog], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(f'new {port} {want} {ca}\nreq GET /hello -\nwait\nreq GET /quit -\nwait\n')
    p.stdin.flush()
    time.sleep(1.5)
    try:
        srv.wait(timeout=10)
    except subprocess.TimeoutExpired:
        srv.kill()
    srv = serve(plain=port + 1)
    p.stdin.write('req GET /hello -\nreq GET /big?n=100000 -\nwait\nproto\n')
    p.stdin.close()
    out = p.stdout.read().split('\n')[:-1]
    p.wait(timeout=60)
    check(f'{want}: a new connection after the server went away', out[2:] == [line(2, 200, b'hello'), line(3, 200, big(100000)), str(want)], str(out))
srv.kill()
srv.wait()

# no server
out, code = run([f'new {port} 3 {ca}', 'req GET /hello -', 'wait'])
check('no server: the request fails', out == [f'0 0 -2 0 {fnv(b"")} - -'], str(out))

# the token of ES256 (RFC 7519) that the push of the sandbox sends,
# checked by openssl
openssl = shutil.which('openssl')
if openssl:
    import base64, json, tempfile
    work = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, work, ignore_errors=True)
    key, pub, sig, msg = (os.path.join(work, x) for x in ('k.p8', 'pub.pem', 'sig.der', 'msg'))
    subprocess.run([openssl, 'genpkey', '-algorithm', 'EC', '-pkeyopt', 'ec_paramgen_curve:P-256', '-out', key], check=True)
    subprocess.run([openssl, 'pkey', '-in', key, '-pubout', '-out', pub], check=True)
    out, code = run([f'token {key} ABC123DEFG TEAM456789'])
    parts = out[0].split('.') if out else []
    if len(parts) == 3:
        pad = lambda s: s + '=' * (-len(s) % 4)
        head = json.loads(base64.urlsafe_b64decode(pad(parts[0])))
        claims = json.loads(base64.urlsafe_b64decode(pad(parts[1])))
        rs = base64.urlsafe_b64decode(pad(parts[2]))
        check('the token: header and claims', head == {'alg': 'ES256', 'kid': 'ABC123DEFG'} and claims['iss'] == 'TEAM456789'
              and abs(claims['iat'] - time.time()) < 60, str((head, claims)))

        def der_int(b):
            b = b.lstrip(bytes(1)) or bytes(1)
            if b[0] & 0x80:
                b = bytes(1) + b
            return bytes([2, len(b)]) + b
        body = der_int(rs[:32]) + der_int(rs[32:])
        open(sig, 'wb').write(bytes([0x30, len(body)]) + body)
        open(msg, 'wb').write((parts[0] + '.' + parts[1]).encode())
        r = subprocess.run([openssl, 'dgst', '-sha256', '-verify', pub, '-signature', sig, msg], capture_output=True, text=True)
        check('the token: its signature, checked by openssl', len(rs) == 64 and 'Verified OK' in r.stdout, r.stdout + r.stderr)
    else:
        check('the token has three parts', False, str(out))

# the world
if os.environ.get('TLS_WORLD') == '1':
    for host, path in (('www.google.com', '/'), ('www.cloudflare.com', '/cdn-cgi/trace'), ('api.sandbox.push.apple.com', '/')):
        r = subprocess.run([prog], input=f'world {host} {path}\n', capture_output=True, text=True, timeout=60)
        out = r.stdout.strip()
        check(f'{host} over HTTP/2', out.startswith('2 ') and int(out.split(' ')[1]) > 0, out)
        print(f'httpc: {host}: {out[:80]}')
    # APNs without a token: its answer of HTTP/2 says so
    r = subprocess.run([prog], input='apns ' + '00' * 32 + '\n', capture_output=True, text=True, timeout=60,
                       env={k: v for k, v in os.environ.items() if not k.startswith('APNS_')})
    out = r.stdout.strip()
    check('APNs without a token', out.startswith('403 ') and 'MissingProviderToken' in out, out)

# Apple's sandbox, with a key: a token of ES256, then a push
if os.environ.get('APNS_KEY_FILE'):
    keys = ['APNS_KEY_FILE', 'APNS_KEY_ID', 'APNS_TEAM_ID', 'APNS_TOPIC']
    if all(os.environ.get(k) for k in keys):
        device = os.environ.get('APNS_DEVICE', '00' * 32)
        r = subprocess.run([prog], input=f'apns {device}\n', capture_output=True, text=True, timeout=60)
        out = r.stdout.strip()
        print(f'httpc: APNs sandbox: {out[:200]}')
        if os.environ.get('APNS_DEVICE'):
            check('APNs: the push is taken', out.startswith('200 '), out)
        else:
            check('APNs: the token is taken, the device is not', out.startswith('400 ') and 'BadDeviceToken' in out, out)
    else:
        print('httpc: APNs needs ' + ', '.join(keys))

if fails:
    print(f'{fails} of {count} checks of lib/httpc.al failed')
    sys.exit(1)
print(f'httpc: {count} checks passed')
