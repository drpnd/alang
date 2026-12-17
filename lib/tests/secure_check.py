#!/usr/bin/env python3
"""Check lib/secure.al against lib/tests/noise.py, which is checked against
the vectors of RFC 7748, RFC 8439 and the Noise vectors of cacophony:
secure_check.py PROGRAM PORT"""
import hashlib, socket, struct, subprocess, sys, time
import noise

prog, port = sys.argv[1], int(sys.argv[2])
token = b'0123456789abcdef0123456789abcdef'
fails = 0
count = 0


def check(name, ok):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL secure: {name}')


wrong = noise.check_vectors()
check(f'noise.py itself: {wrong}', wrong is None)

# the pieces
data = bytes((i * 7 + i // 3 + i // 1000) & 255 for i in range(65536))
got = subprocess.run([prog, 'vectors'], capture_output=True, text=True).stdout.split()
digest = lambda i: hashlib.sha256(struct.pack('<Q', i)).digest()
for i in range(40):
    check(f'X25519 number {i}', got[i:i + 1] == [noise.x25519(digest(2 * i), digest(2 * i + 1)).hex()])
for k in range(330):
    n = k if k <= 320 else 65519 - (k - 321) * 1000
    want = hashlib.sha256(noise.seal(digest(k), k * 4294967297, data[:k % 40], data[:n])).hexdigest()
    check(f'a text of {n} bytes', got[40 + 2 * k:41 + 2 * k] == [want])
    check(f'reading a text of {n} bytes, and refusing changed ones', got[41 + 2 * k:42 + 2 * k] == ['1'])


def start(*args):
    return subprocess.Popen([prog, *map(str, args)], stdout=subprocess.PIPE, text=True)


def connect():
    for _ in range(200):
        try:
            return socket.create_connection(('127.0.0.1', port), timeout=20)
        except ConnectionRefusedError:
            time.sleep(0.02)
    raise SystemExit('FAIL secure: the test program does not listen')


# the echo server with this side
p = start('listen', port, token.decode())
link = noise.Link(connect(), 1, token)
text = data[:4464] + data[:5000] + data + b'x'
link.send(text)
back = b''
while len(back) < len(text):
    back += link.recv()
check('the echo server', back == text)
link.s.sendall(link.record(b''))
link.send(b'after a sign of life')
check('a record without text', link.recv() == b'after a sign of life')
# byte by byte
for b in link.record(b'slow'):
    link.s.sendall(bytes([b]))
    time.sleep(0.002)
check('a record in pieces', link.recv() == b'slow')
link.s.close()
check('the end', p.communicate(timeout=20)[0] == 'closed\n')


def refused(name, talk):
    """talk does something wrong: the server must end the connection, and
    must not answer anything after the handshake."""
    p = start('listen', port, token.decode())
    s = connect()
    try:
        talk(s)
        s.settimeout(20)
        rest = s.recv(100)
    except (ConnectionError, EOFError):
        rest = b''
    s.close()
    check(name, p.communicate(timeout=20)[0] == 'refused\n' and rest == b'')


def replayed(s):
    s.sendall(first)
    s.recv(48, socket.MSG_WAITALL)
    s.sendall(later)


def changed(i):
    def talk(s):
        link = noise.Link(s, 1, token)
        b = bytearray(link.record(b'an important text'))
        b[i] ^= 1
        s.sendall(b + bytes(300))
    return talk


def twice(s):
    link = noise.Link(s, 1, token)
    b = link.record(b'')
    s.sendall(b + b)


def swapped(s):
    link = noise.Link(s, 1, token)
    a, b = link.record(b''), link.record(b'two')
    s.sendall(b + a)


def short(s):
    noise.Link(s, 1, token)
    s.sendall(b'\0\3abc' + bytes(20))


class Tap:
    """A socket that keeps what is sent."""

    def __init__(self, s):
        self.s, self.out = s, []

    def sendall(self, b):
        self.out.append(bytes(b))
        self.s.sendall(b)

    def recv(self, n):
        return self.s.recv(n)


def greeting(token, hello=noise.HELLO):
    return hello + noise.Noise(1, noise.sha256(token), hello).write()


refused('another token', lambda s: s.sendall(greeting(token + b'x')))
refused('no greeting', lambda s: s.sendall(b'GET / HTTP/1.1\r\n\r\n' + bytes(60)))
refused('a greeting of another version', lambda s: s.sendall(greeting(token, b'dfvm-n2\n')))
refused('the key 0', lambda s: s.sendall(noise.HELLO + bytes(48)))
for i in (0, 1, 2, 10, 19, 34):
    refused(f'a record with byte {i} changed', changed(i))
refused('a record twice', twice)
refused('records in another order', swapped)
refused('a record of 3 bytes', short)
# what somebody has recorded is of no use in another connection
p = start('listen', port, token.decode())
tap = Tap(connect())
link = noise.Link(tap, 1, token)
link.send(b'transfer')
check('a connection that is recorded', link.recv() == b'transfer')
tap.s.close()
p.communicate(timeout=20)
first, later = tap.out[0], b''.join(tap.out[1:])
refused('a recorded connection', replayed)

# the side that connects, with this one
for name, mine in (('a client', token), ('a client and another token', token[::-1])):
    server = socket.create_server(('127.0.0.1', port))
    p = start('connect', port, token.decode(), 150000)
    s = server.accept()[0]
    s.settimeout(20)
    try:
        link = noise.Link(s, 0, mine)
        left = 150000
        while left:
            text = link.recv()
            if text:
                link.send(text)
                left -= len(text)
    except (ValueError, EOFError, ConnectionError):
        # an answer that another secret has made
        s.sendall(noise.Noise(1, noise.sha256(mine)).write())
    check(name, p.communicate(timeout=60)[0] == ('ok\n' if mine == token else 'refused\n'))
    s.close()
    server.close()

# both sides in alang, 64 MB there and back
p = start('listen', port, token.decode())
time.sleep(0.3)
q = start('connect', port, token.decode(), 64000000)
check('both sides in alang', q.communicate(timeout=120)[0] == 'ok\n')
check('the end of both sides', p.communicate(timeout=20)[0] == 'closed\n')

if fails:
    print(f'{fails} of {count} tests of lib/secure.al failed')
    sys.exit(1)
print(f'secure: {count} tests passed')
