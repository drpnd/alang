#!/usr/bin/env python3
"""Check the programs of examples/net against each other on this machine:
udp_echo, quic_echo and smtp_mail as server and client, and notes_server
with http_get, with Python's own client of HTTP, and with a WebSocket.

    check.py FOLDER PORT TLS        FOLDER: the programs; PORT and the four
                                    above it; TLS: lib/tests/tls
"""
import base64, http.client, json, os, socket, struct, subprocess, sys, tempfile
import atexit, shutil

folder, port, tls = sys.argv[1], int(sys.argv[2]), sys.argv[3]
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL examples/net: {name} {more}')


def program(name, *args):
    return [os.path.join(folder, name), *[str(a) for a in args]]


def serve(name, *args):
    """A server of the examples: it runs once it has said so."""
    p = subprocess.Popen(program(name, *args), stdout=subprocess.PIPE)
    line = p.stdout.readline().decode()
    check(f'{name} starts', line.startswith(('listening', 'notes at ')), line)
    return p


def run(name, *args, stdin=b''):
    try:
        r = subprocess.run(program(name, *args), input=stdin, capture_output=True, timeout=60)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return -1, '(no end)', ''


def stop(p):
    p.terminate()
    return p.communicate(timeout=10)[0].decode()


# --- datagrams ---

p = serve('udp_echo', 'serve', port)
rc, out, err = run('udp_echo', 'send', 'localhost', port, 'hello there')
check('udp_echo: the answer', rc == 0 and out == f'hello there (11 bytes from 127.0.0.1 port {port})\n', f'{rc} {out!r} {err}')
out = stop(p)
check('udp_echo: what the server saw', out.startswith('11 bytes from 127.0.0.1 port '), repr(out))
rc, out, err = run('udp_echo', 'send', 'localhost', port, 'nobody home')
check('udp_echo: no server', rc == 1 and out == '' and err != '', f'{rc} {out!r} {err!r}')

# --- QUIC ---

chain, key, ca = (os.path.join(tls, f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
p = serve('quic_echo', 'serve', port + 1, chain, key)
for text in ('hello over quic', 'a second connection', 'x' * 20000):
    rc, out, err = run('quic_echo', 'send', 'localhost', port + 1, text, ca)
    check(f'quic_echo: {len(text)} bytes come back in capitals', rc == 0 and out == text.upper() + '\n', f'{rc} {out[:60]!r} {err}')
rc, out, err = run('quic_echo', 'send', 'localhost', port + 1, 'whom do I trust', os.path.join(tls, 'mldsa-ca.pem'))
check('quic_echo: a server that is not trusted', rc == 1 and 'root' in err, f'{rc} {out!r} {err!r}')
stop(p)

# --- mail ---

p = serve('smtp_mail', 'serve', port + 2)
rc, out, err = run('smtp_mail', 'send', '127.0.0.1', port + 2, 'plain', 'ann@example.org', 'bob@example.net,cy@example.net', 'Lunch',
                   stdin=b'At one?\n.A line that starts with a dot.\n')
check('smtp_mail: sent', rc == 0 and out.startswith('sent: 250'), f'{rc} {out!r} {err}')
out = stop(p)
want = ('--- from ann@example.org to bob@example.net to cy@example.net\n'
        'From: ann@example.org\r\nTo: bob@example.net,cy@example.net\r\nSubject: Lunch\r\n\r\n'
        'At one?\r\n.A line that starts with a dot.\r\n---\n')
check('smtp_mail: what the server took', out == want, repr(out))
p = serve('smtp_mail', 'serve', port + 2, chain, key)
out = stop(p)
rc, out, err = run('smtp_mail', 'send', '127.0.0.1', port + 2, 'plain', 'a@example.org', 'b@example.net', 'Nobody', stdin=b'x\n')
check('smtp_mail: no server', rc == 1 and out.startswith('not sent: '), f'{rc} {out!r}')

# --- the notes server ---

site = tempfile.mkdtemp()
atexit.register(shutil.rmtree, site, ignore_errors=True)
with open(os.path.join(site, 'index.html'), 'w') as f:
    f.write('<p>the page</p>\n')
with open(os.path.join(site, 'app.wasm'), 'wb') as f:
    f.write(b'\0asm')
p = serve('notes_server', port + 3, '127.0.0.1', site)
base = f'http://127.0.0.1:{port + 3}'


def ws_open(path):
    """A WebSocket to the notes server: the socket after the handshake."""
    s = socket.create_connection(('127.0.0.1', port + 3), timeout=5)
    s.sendall((f'GET {path} HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
               f'Sec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\nSec-WebSocket-Version: 13\r\n\r\n').encode())
    head = b''
    while b'\r\n\r\n' not in head:
        head += s.recv(1)
    return s, head


def ws_text(s):
    """The next message of text of the WebSocket (a server does not mask)."""
    def take(n):
        d = b''
        while len(d) < n:
            more = s.recv(n - len(d))
            if not more:
                raise OSError('closed')
            d += more
        return d
    first, size = take(2)
    size &= 127
    if size == 126:
        size = struct.unpack('>H', take(2))[0]
    elif size == 127:
        size = struct.unpack('>Q', take(8))[0]
    return first & 15, take(size).decode()


try:
    a, head = ws_open('/live')
    check('notes: a WebSocket opens', head.startswith(b'HTTP/1.1 101'), head[:40])
    check('notes: it gets the list at once', ws_text(a) == (1, '[]'))
    rc, out, err = run('http_get', base + '/notes', 'POST', 'Buy milk')
    check('notes: http_get adds a note', rc == 0 and out == '{"id":1,"text":"Buy milk"}' and err.startswith('HTTP/1.1 201\n'), f'{rc} {out!r} {err!r}')
    check('notes: the WebSocket hears of it', ws_text(a) == (1, '[{"id":1,"text":"Buy milk"}]'))
    b, head = ws_open('/live')
    check('notes: a second WebSocket gets the list', ws_text(b) == (1, '[{"id":1,"text":"Buy milk"}]'))
    # Python's client, many requests on one connection
    c = http.client.HTTPConnection('127.0.0.1', port + 3, timeout=5)
    c.request('POST', '/notes', body='Call "Ann"\ntomorrow: süß'.encode())
    r = c.getresponse()
    check('notes: text that JSON escapes', r.status == 201 and json.loads(r.read()) == {'id': 2, 'text': 'Call "Ann"\ntomorrow: süß'})
    for s in (a, b):
        kind, text = ws_text(s)
        check('notes: both WebSockets hear of it', kind == 1 and [n['id'] for n in json.loads(text)] == [1, 2], text)
    c.request('GET', '/notes')
    r = c.getresponse()
    check('notes: the list', r.status == 200 and r.getheader('Content-Type') == 'application/json' and len(json.loads(r.read())) == 2)
    for body, why in ((b'', 'an empty note'), (b'x' * 501, 'a note that is too long')):
        c.request('POST', '/notes', body=body)
        r = c.getresponse()
        r.read()
        check(f'notes: {why} is refused', r.status == 400)
    c.request('DELETE', '/notes/1')
    r = c.getresponse()
    r.read()
    check('notes: a note goes', r.status == 204)
    check('notes: the WebSocket hears of that too', [n['id'] for n in json.loads(ws_text(a)[1])] == [2])
    for path, status in (('/notes/1', 404), ('/notes/x', 404), ('/notes/', 404)):
        c.request('DELETE', path)
        r = c.getresponse()
        r.read()
        check(f'notes: DELETE {path}', r.status == status, r.status)
    # the files of the web app, and nothing else
    for path, status, kind, body in (('/', 200, 'text/html; charset=utf-8', b'<p>the page</p>\n'), ('/index.html', 200, 'text/html; charset=utf-8', b'<p>the page</p>\n'),
                                     ('/app.wasm', 200, 'application/wasm', b'\0asm'), ('/none.js', 404, None, None),
                                     ('/../check.py', 404, None, None), ('/.hidden', 404, None, None), ('/a/b', 404, None, None)):
        c.request('GET', path)
        r = c.getresponse()
        got = r.read()
        check(f'notes: GET {path}', r.status == status and (body is None or (got == body and r.getheader('Content-Type') == kind)), f'{r.status} {got[:40]}')
    c.close()
    rc, out, err = run('http_get', base + '/notes/2', 'DELETE')
    check('notes: http_get takes a note out', rc == 0 and err.startswith('HTTP/1.1 204\n'), f'{rc} {err!r}')
    rc, out, err = run('http_get', base + '/notes')
    check('notes: http_get reads the list', rc == 0 and out == '[]', f'{rc} {out!r}')
    rc, out, err = run('http_get', base + '/nothing')
    check('notes: http_get and a page that is not there', rc == 1 and err.startswith('HTTP/1.1 404\n') and out == 'not found\n', f'{rc} {out!r}')
    a.close()
    b.close()
    # the server is still there after its WebSockets have gone
    rc, out, err = run('http_get', base + '/notes')
    check('notes: the server goes on', rc == 0 and out == '[]', f'{rc} {out!r}')
except (OSError, ValueError) as e:
    check('notes: the server answers', False, repr(e))
stop(p)
rc, out, err = run('http_get', base + '/notes')
check('http_get: no server', rc == 1 and out == '', f'{rc} {out!r}')

print(f'examples/net: {count - fails} checks passed, {fails} failed')
sys.exit(1 if fails else 0)
