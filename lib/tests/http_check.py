#!/usr/bin/env python3
"""Check lib/http.al: python3 lib/tests/http_check.py PROGRAM PORT

PROGRAM is lib/tests/http_test.al built for this machine; the script
starts it on PORT and sends it requests: whole, in pieces of one byte,
one after the other on a connection and pipelined, with Expect:
100-continue, too large, malformed, from many clients at once.
"""
import socket, subprocess, sys, threading, time

prog, port = sys.argv[1], int(sys.argv[2])
fails = []

def check(name, cond, info=''):
    if not cond:
        fails.append(name)
        print('FAIL', name, info)

def conn():
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    return s

def read_response(s, buf=b''):
    """One response from s: (status, headers, body, rest of the bytes)."""
    while b'\r\n\r\n' not in buf:
        d = s.recv(65536)
        if not d:
            return None, {}, b'', buf
        buf += d
    head, buf = buf.split(b'\r\n\r\n', 1)
    lines = head.decode().split('\r\n')
    status = int(lines[0].split()[1])
    hdr = {}
    for l in lines[1:]:
        k, v = l.split(':', 1)
        hdr[k.strip().lower()] = v.strip()
    if status == 100:
        return read_response(s, buf)
    if 'content-length' in hdr:
        n = int(hdr['content-length'])
        while len(buf) < n:
            d = s.recv(65536)
            if not d:
                break
            buf += d
        return status, hdr, buf[:n], buf[n:]
    if hdr.get('transfer-encoding') == 'chunked':
        body = b''
        while True:
            while b'\r\n' not in buf:
                buf += s.recv(65536)
            size, buf = buf.split(b'\r\n', 1)
            n = int(size, 16)
            while len(buf) < n + 2:
                buf += s.recv(65536)
            body += buf[:n]
            buf = buf[n + 2:]
            if n == 0:
                return status, hdr, body, buf
    return status, hdr, b'', buf

def req(method, path, body=b'', extra=''):
    h = '%s %s HTTP/1.1\r\nHost: x\r\n%s' % (method, path, extra)
    if body or method == 'POST':
        h += 'Content-Length: %d\r\n' % len(body)
    return h.encode() + b'\r\n' + body

srv = subprocess.Popen([prog, str(port)])
for _ in range(100):
    try:
        socket.create_connection(('127.0.0.1', port), timeout=1).close()
        break
    except OSError:
        time.sleep(0.05)
try:
    # simple and keep-alive
    s = conn()
    s.sendall(req('GET', '/hello'))
    st, h, b, rest = read_response(s)
    check('hello', st == 200 and b == b'hello\n' and h.get('connection') == 'keep-alive', (st, h, b))
    s.sendall(req('POST', '/echo', b'abc' * 1000))
    st, h, b, rest = read_response(s, rest)
    check('echo', st == 200 and b == b'abc' * 1000, (st, len(b)))
    s.sendall(req('GET', '/nope?x=1'))
    st, h, b, rest = read_response(s, rest)
    check('404', st == 404, st)
    # pipelined
    s.sendall(req('GET', '/hello') + req('POST', '/echo', b'xyz') + req('GET', '/hello'))
    out = []
    for _ in range(3):
        st, h, b, rest = read_response(s, rest)
        out.append((st, b))
    check('pipelined', out == [(200, b'hello\n'), (200, b'xyz'), (200, b'hello\n')], out)
    # one byte at a time
    for ch in req('POST', '/echo', b'piece by piece'):
        s.send(bytes([ch]))
        time.sleep(0.001)
    st, h, b, rest = read_response(s, rest)
    check('bytes', st == 200 and b == b'piece by piece', (st, b))
    # what an answer says to pages: any origin unless http_cors says
    # otherwise, nothing, or the origin of the request
    want = {'0': '*', '1': None, '2': 'http://a.example:8000'}
    for k in '0120':
        s.sendall(req('GET', '/cors/' + k, b'', 'Origin: http://a.example:8000\r\n'))
        st, h, b, rest = read_response(s, rest)
        check('cors ' + k, st == 200 and h.get('access-control-allow-origin') == want[k]
              and (h.get('vary') == 'Origin') == (k == '2'), (st, h))
    s.sendall(req('GET', '/hello'))
    st, h, b, rest = read_response(s, rest)
    check('cors after', st == 200 and h.get('access-control-allow-origin') == '*', h)
    # chunked response
    s.sendall(req('GET', '/stream'))
    st, h, b, rest = read_response(s, rest)
    check('stream', st == 200 and b == b''.join(b'data: chunk %d\n\n' % i for i in range(5)), (st, b))
    s.close()

    # Expect: 100-continue: the body only after the interim response
    s = conn()
    s.sendall(req('POST', '/echo', b'', 'Expect: 100-continue\r\n').replace(b'Content-Length: 0', b'Content-Length: 5'))
    d = s.recv(100)
    check('continue', d.startswith(b'HTTP/1.1 100 Continue\r\n\r\n'), d)
    s.sendall(b'12345')
    st, h, b, rest = read_response(s)
    check('continue body', st == 200 and b == b'12345', (st, b))
    s.close()

    # HTTP/1.0 closes, Connection: close closes
    for name, data in [('1.0', b'GET /hello HTTP/1.0\r\n\r\n'),
                       ('close', b'GET /hello HTTP/1.1\r\nConnection: close\r\n\r\n')]:
        s = conn()
        s.sendall(data)
        st, h, b, rest = read_response(s)
        tail = s.recv(10)
        check(name, st == 200 and h.get('connection') == 'close' and tail == b'', (st, h, tail))
        s.close()

    # errors
    for name, data, want in [
            ('malformed', b'GARBAGE\r\n\r\n', 400),
            ('version', b'GET / HTTP/2.0\r\n\r\n', 505),
            ('chunked', b'POST /echo HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n', 411),
            ('too large', req('POST', '/echo', b'x' * 70000), 413),
            ('bad length', b'POST /echo HTTP/1.1\r\nContent-Length: 1x\r\n\r\n', 400),
            ('head too large', b'GET / HTTP/1.1\r\n' + b'X: ' + b'y' * 70000 + b'\r\n\r\n', 431),
            # two lengths that differ: where the body ends is not clear
            ('two lengths', b'POST /echo HTTP/1.1\r\nContent-Length: 3\r\ncontent-length: 4\r\n\r\nabcd', 400),
            ('two lengths, one empty', b'POST /echo HTTP/1.1\r\nContent-Length: 3\r\nContent-Length:\r\n\r\nabc', 400),
            # control characters in a value
            ('lone CR', b'GET /hello HTTP/1.1\r\nX: a\rb\r\n\r\n', 400),
            ('zero byte', b'GET /hello HTTP/1.1\r\nX: a\x00b\r\n\r\n', 400),
            # a method of 60000 bytes is compared with "GET" by its first
            # bytes only
            ('long method', b'G' * 60000 + b' /hello HTTP/1.1\r\n\r\n', 404),
            ('same two lengths', b'POST /echo HTTP/1.1\r\nContent-Length: 3\r\nContent-Length: 3\r\nX: a\tb\r\n\r\nabc', 200)]:
        s = conn()
        try:
            s.sendall(data)
        except OSError:
            pass
        st, h, b, rest = read_response(s)
        check(name, st == want, (st, want))
        s.close()

    # many clients at once
    errs = []
    def client(i):
        try:
            c = conn()
            rest = b''
            for k in range(10):
                body = (b'%d-%d-' % (i, k)) * (1 + (i * 37 + k * 101) % 2000)
                c.sendall(req('POST', '/echo', body))
                st, h, b, rest = read_response(c, rest)
                if st != 200 or b != body:
                    errs.append((i, k, st))
            c.close()
        except Exception as e:
            errs.append((i, repr(e)))
    t0 = time.time()
    ts = [threading.Thread(target=client, args=(i,)) for i in range(100)]
    for t in ts: t.start()
    for t in ts: t.join()
    check('clients', not errs, errs[:3])
    print('100 clients x 10 requests in %.2f s' % (time.time() - t0))

    # a client that goes away in the middle of a request
    s = conn()
    s.sendall(b'POST /echo HTTP/1.1\r\nContent-Length: 100\r\n\r\nabc')
    s.close()
    s = conn()
    s.sendall(req('GET', '/quit'))
    st, h, b, rest = read_response(s)
    check('quit', st == 200, st)
    s.close()
    srv.wait(timeout=10)
    check('exit', srv.returncode == 0, srv.returncode)
finally:
    if srv.poll() is None:
        srv.kill()
        fails.append('still running')
print('http: %d failures' % len(fails))
sys.exit(1 if fails else 0)
