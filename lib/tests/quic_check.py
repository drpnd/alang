#!/usr/bin/env python3
"""Check lib/quic.al (lib/tests/quic_test.al): its client against its server,
directly and through a relay that loses, repeats and reorders datagrams;
both against the QUIC of deno (quinn; lib/tests/quic_peer.js) when deno is
there, and its server against the client of OpenSSL when that speaks QUIC;
what a server answers to another version and to datagrams that are no
packets; and handshakes that must fail.

    quic_check.py QUIC_TEST PORT        (PORT and the three above it)
"""
import os, random, select, shutil, socket, subprocess, sys, threading, time

prog, port = sys.argv[1], int(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))
chain, key, ca = (os.path.join(here, 'tls', f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
other_ca = os.path.join(here, 'tls', 'mldsa-ca.pem')
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL quic: {name} {more}')


def text_sum(n, text=b'abcdefghijklmnopqrstuvwxyz'):
    """The sum of the bytes of the answer to n bytes of the text."""
    data = (text * (n // len(text) + 1))[:n].upper()
    return sum(data)


def server(conns, addr=None, keys=False, now=False):
    """The echo server of quic_test, which ends after conns connections;
    with keys it takes new keys whenever it can, with now it answers
    before a stream has ended."""
    cmd = [prog, 'server', str(port), chain, key, str(conns)]
    if addr or keys or now:
        cmd.append(addr or '127.0.0.1')
    if keys or now:
        cmd.append('keys' if keys else 'now')
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    return p, p.stdout.readline().strip() == b'listening'


def client(host, to, streams, size, *more, roots=ca, timeout=120):
    """quic_test client: its exit status, its lines, and its seconds."""
    start = time.time()
    try:
        r = subprocess.run([prog, 'client', host, str(to), roots, str(streams), str(size), *more],
                           capture_output=True, timeout=timeout)
        return r.returncode, r.stdout.decode().split('\n')[:-1], time.time() - start
    except subprocess.TimeoutExpired:
        return -1, ['(no end)'], time.time() - start


def good(lines, streams, size, text=b'abcdefghijklmnopqrstuvwxyz'):
    """The lines of a client whose streams all came back."""
    want = ['ready echo'] + [f'stream {4 * k} {size} {text_sum(size, text)}' for k in range(streams)] + ['closed 0']
    return lines == want


def end(p, name, lines, wait=20):
    """The server ends, having seen its connections close: its lines."""
    try:
        out = p.communicate(timeout=wait)[0].decode().split('\n')[:-1]
        check(f'{name}: the server ends', p.returncode == 0 and (lines is None or out == lines), f'{p.returncode} {out}')
        return out
    except subprocess.TimeoutExpired:
        p.kill()
        check(f'{name}: the server ends', False, 'it runs on')
        return []


def updates(line, word=1):
    """How often keys were taken anew, of a line "... keys N"."""
    parts = line.split()
    return int(parts[-1]) if len(parts) > 1 and parts[-2] == 'keys' else -1


class Relay:
    """Datagrams between a client and the server at `to`, through the port
    `at`: rule(way, k) says what happens to the k-th datagram of a way
    ('up' from the client, 'down' to it): 'pass', 'drop', 'twice', or
    'late' (it goes behind the next one)."""

    def __init__(self, at, to, rule):
        self.rule = rule
        self.front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.front.bind(('127.0.0.1', at))
        self.back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.back.connect(('127.0.0.1', to))
        self.client = None
        self.stop = False
        self.seen = {'up': 0, 'down': 0}
        self.dropped = 0
        self.held = {'up': None, 'down': None}
        for s in (self.front, self.back):
            s.settimeout(0.2)
        self.threads = [threading.Thread(target=self.run, args=(w,)) for w in ('up', 'down')]
        for t in self.threads:
            t.start()

    def send(self, way, d):
        try:
            if way == 'up':
                self.back.send(d)
            elif self.client:
                self.front.sendto(d, self.client)
        except OSError:
            pass

    def run(self, way):
        while not self.stop:
            try:
                if way == 'up':
                    d, self.client = self.front.recvfrom(4096)
                else:
                    d = self.back.recv(4096)
            except socket.timeout:
                # nothing follows: what waits goes now
                if self.held[way] is not None:
                    self.send(way, self.held[way])
                    self.held[way] = None
                continue
            except OSError:
                continue
            what = self.rule(way, self.seen[way])
            self.seen[way] += 1
            if what == 'drop':
                self.dropped += 1
                continue
            if what == 'late' and self.held[way] is None:
                self.held[way] = d
                continue
            self.send(way, d)
            if what == 'twice':
                self.send(way, d)
            if self.held[way] is not None:
                self.send(way, self.held[way])
                self.held[way] = None

    def close(self):
        self.stop = True
        for t in self.threads:
            t.join()
        self.front.close()
        self.back.close()


# --- its client against its server ---

cases = [(1, 10), (1, 0), (5, 100000), (1, 3000000), (150, 100)]
p, ok = server(len(cases) + 2)
check('the server listens', ok)
for streams, size in cases:
    rc, lines, secs = client('127.0.0.1', port, streams, size)
    check(f'{streams} streams of {size} bytes come back', rc == 0 and good(lines, streams, size), f'{rc} {lines[:3]} {lines[-2:]}')
rc, lines, secs = client('localhost', port, 2, 1000, 'Hello, QUIC. ')
check('by name, with a text', rc == 0 and good(lines, 2, 1000, b'Hello, QUIC. '), f'{rc} {lines}')
# an address that the program found, and the name of the certificate
rc, lines, secs = client('localhost@127.0.0.1', port, 1, 1000)
check('quic_connect_to: an address and a name', rc == 0 and good(lines, 1, 1000), f'{rc} {lines}')
end(p, 'direct', ['closed 0'] * (len(cases) + 2))

# --- new keys during a connection ---

abc = 'abcdefghijklmnopqrstuvwxyz'
# the client takes new keys whenever it can, and the server follows
p, ok = server(1)
rc, lines, secs = client('127.0.0.1', port, 2, 300000, abc, 'echo', 'keys')
n = updates(lines[-2]) if len(lines) > 2 else -1
check('the client takes new keys', rc == 0 and good(lines[:-2] + lines[-1:], 2, 300000) and n >= 2, f'{rc} {lines}')
end(p, 'new keys of the client', ['closed 0'])
# the server does, and the client follows; then both do
p, ok = server(2, keys=True)
rc, lines, secs = client('127.0.0.1', port, 2, 300000)
check('the server takes new keys', rc == 0 and good(lines, 2, 300000), f'{rc} {lines}')
rc, lines, secs = client('127.0.0.1', port, 2, 300000, abc, 'echo', 'keys')
check('both sides take new keys', rc == 0 and good(lines[:-2] + lines[-1:], 2, 300000) and updates(lines[-2]) >= 1, f'{rc} {lines}')
out = end(p, 'new keys of the server', None)
check('... as the server says', len(out) == 2 and all(l.startswith('closed 0 keys ') and updates(l) >= 1 for l in out), f'{out}')
# ... and over a line that loses datagrams and brings some late
p, ok = server(1, keys=True)
rnd = random.Random(5)
relay = Relay(port + 1, port, lambda way, k: 'drop' if rnd.random() < 0.04 else 'late' if rnd.random() < 0.1 else 'pass')
rc, lines, secs = client('127.0.0.1', port + 1, 2, 300000, abc, 'echo', 'keys')
check('new keys on both sides over a line that loses datagrams', rc == 0 and good(lines[:-2] + lines[-1:], 2, 300000) and updates(lines[-2]) >= 1, f'{rc} {lines}')
relay.close()
# (when the line loses the one datagram that closes a connection, the
# server learns of it by its idle timeout, 30 seconds)
end(p, 'new keys over a bad line', None, 45)

# --- through a relay that loses datagrams ---

# the first datagram of each way is lost: the handshake starts again by
# the clock
p, ok = server(4)
relay = Relay(port + 1, port, lambda way, k: 'drop' if k == 0 else 'pass')
rc, lines, secs = client('127.0.0.1', port + 1, 1, 1000)
check('the first datagrams are lost', rc == 0 and good(lines, 1, 1000) and relay.dropped == 2, f'{rc} {lines} {relay.dropped}')
check('... and sent again within seconds', 0.5 < secs < 8, f'{secs:.2f} s')
relay.close()

# every datagram of the handshake comes twice, and the second one late
relay = Relay(port + 1, port, lambda way, k: ('twice', 'late')[k % 2] if k < 12 else 'pass')
rc, lines, secs = client('127.0.0.1', port + 1, 2, 5000)
check('datagrams twice and out of order', rc == 0 and good(lines, 2, 5000), f'{rc} {lines}')
relay.close()

# one in fifteen is lost, one in twenty late, one in thirty twice, for
# 600 kB each way on three streams
rnd = random.Random(7)


def rough(way, k):
    x = rnd.random()
    if x < 1 / 15:
        return 'drop'
    if x < 1 / 15 + 1 / 20:
        return 'late'
    if x < 1 / 15 + 1 / 20 + 1 / 30:
        return 'twice'
    return 'pass'


relay = Relay(port + 1, port, rough)
rc, lines, secs = client('127.0.0.1', port + 1, 3, 200000)
check('3 streams of 200000 bytes over a line that loses one datagram in fifteen',
      rc == 0 and good(lines, 3, 200000) and relay.dropped > 20, f'{rc} {lines} {relay.dropped}')
check('... in less than a minute', secs < 60, f'{secs:.1f} s')
relay.close()

# a burst: forty datagrams in a row are lost in the middle of a transfer
relay = Relay(port + 1, port, lambda way, k: 'drop' if way == 'up' and 60 <= k < 100 else 'pass')
rc, lines, secs = client('127.0.0.1', port + 1, 1, 400000)
check('forty datagrams in a row are lost', rc == 0 and good(lines, 1, 400000) and relay.dropped == 40, f'{rc} {lines} {relay.dropped}')
relay.close()
end(p, 'relay', ['closed 0'] * 4, 45)

# --- what a server answers to what is not for it ---

p, ok = server(1)
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
mine, theirs = bytes(range(1, 9)), bytes(range(101, 109))
# a first packet of another version: the server names its own
d = bytes([0xc0]) + bytes.fromhex('0a0a0a0a') + bytes([8]) + theirs + bytes([8]) + mine
s.sendto(d + bytes(1200 - len(d)), ('127.0.0.1', port))
try:
    got = s.recv(4096)
except socket.timeout:
    got = b''
check('another version: the server names version 1',
      got[:1] != b'' and got[0] & 0x80 and got[1:5] == bytes(4) and got[5:6] == bytes([8]) and got[6:14] == mine
      and got[14:15] == bytes([8]) and got[15:23] == theirs and bytes.fromhex('00000001') in
      [got[i:i + 4] for i in range(23, len(got), 4)], got.hex())
# ... but not to a short datagram (it would answer with more than came)
s.sendto(d + bytes(100), ('127.0.0.1', port))
s.settimeout(0.5)
try:
    got = s.recv(4096)
except socket.timeout:
    got = b''
check('... but not to a short datagram', got == b'', got.hex())
# datagrams that are no packets: noise with a short header, short ones,
# and 300 first packets that the keys of their ids do not open
rnd = random.Random(11)
for size in (1200, 1200, 1350, 40, 5, 0):
    s.sendto(bytes(rnd.randrange(256) & (127 if k == 0 else 255) for k in range(size)), ('127.0.0.1', port))
for _ in range(300):
    theirs = bytes(rnd.randrange(256) for _ in range(8))
    d = bytes([0xc3]) + bytes.fromhex('00000001') + bytes([8]) + theirs + bytes([8]) + mine + bytes([0, 0x44, 0x9e])
    s.sendto(d + bytes(rnd.randrange(256) for _ in range(1200 - len(d))), ('127.0.0.1', port))
s.settimeout(0.5)
try:
    got = s.recv(4096)
except socket.timeout:
    got = b''
check('noise gets no answer', got == b'', got.hex())
s.close()
rc, lines, secs = client('127.0.0.1', port, 1, 100)
check('after the noise a client is served', rc == 0 and good(lines, 1, 100) and secs < 5, f'{rc} {lines} {secs:.1f}')
end(p, 'noise', ['closed 0'])

# --- handshakes that must fail ---

p, ok = server(1)
rc, lines, secs = client('127.0.0.1', port, 1, 10, 'abc', 'other')
# 376: the error of the handshake (256) with the alert no_application_protocol (120)
check('a protocol that the server does not speak', rc == 1 and len(lines) == 1 and lines[0].startswith('error no handshake') and lines[0].endswith(' 376'), f'{rc} {lines}')
rc, lines, secs = client('127.0.0.1', port, 1, 10, roots=other_ca)
check('a certificate of an authority that the client does not trust', rc == 1 and len(lines) == 1 and lines[0].startswith('error no handshake'), f'{rc} {lines}')
rc, lines, secs = client('127.0.0.1', port + 3, 1, 10)
check('a port where nothing listens', rc == 1 and len(lines) == 1 and lines[0].startswith('error no handshake') and secs < 20, f'{rc} {lines} {secs:.1f}')
rc, lines, secs = client('no-such-host.invalid', port, 1, 10)
check('a name without an address', rc == 1 and len(lines) == 1 and lines[0].startswith('error'), f'{rc} {lines}')
rc, lines, secs = client('127.0.0.1', port, 1, 10)
check('the server is there after them', rc == 0 and good(lines, 1, 10), f'{rc} {lines}')
end(p, 'failures', ['closed 0'])


def has_ipv6():
    try:
        s6 = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        s6.bind(('::1', 0))
        s6.close()
        return True
    except OSError:
        return False


# a name with two addresses, and the server at the second one only
if has_ipv6():
    p, ok = server(1, '::1')
    rc, lines, secs = client('localhost', port, 1, 100)
    check('the second address of a name', rc == 0 and good(lines, 1, 100) and secs < 10, f'{rc} {lines} {secs:.1f}')
    end(p, 'IPv6', ['closed 0'])
else:
    print('quic: no IPv6 here, its check left out')

# --- with the QUIC of deno (quinn) ---

peer = os.path.join(here, 'quic_peer.js')
deno = shutil.which('deno')
if deno and subprocess.run([deno, 'eval', '--unstable-net', 'Deno.exit(typeof Deno.QuicEndpoint === "function" ? 0 : 1)'],
                           capture_output=True).returncode != 0:
    deno = None
why_not = 'no deno with QUIC here'
if deno and not has_ipv6():
    # deno's client opens a socket of IPv6 also for an address of IPv4
    # ("Address family not supported by protocol" in a container without)
    why_not = 'no IPv6 here, which the QUIC of deno needs'
    deno = None
if deno:
    # deno's client, this server
    p, ok = server(3)
    for streams, size in ((1, 10), (3, 50000), (120, 300)):
        try:
            r = subprocess.run([deno, 'run', '-A', '--unstable-net', peer, 'client', str(port), ca, str(streams), str(size)],
                               capture_output=True, timeout=120)
            lines = sorted(r.stdout.decode().split('\n')[:-1])
        except subprocess.TimeoutExpired:
            lines = ['(no end)']
        want = sorted(f'stream {k} {size} {text_sum(size)}' for k in range(streams))
        check(f"deno's client, {streams} streams of {size} bytes", lines == want, f'{lines[:3]} {r.stderr[-300:]}')
    end(p, 'deno', ['closed 0'] * 3)
    p, ok = server(1, keys=True)
    try:
        r = subprocess.run([deno, 'run', '-A', '--unstable-net', peer, 'client', str(port), ca, '3', '200000'], capture_output=True, timeout=120)
        lines = sorted(r.stdout.decode().split('\n')[:-1])
    except subprocess.TimeoutExpired:
        lines = ['(no end)']
    check("deno's client, and this server takes new keys", lines == sorted(f'stream {k} 200000 {text_sum(200000)}' for k in range(3)), f'{lines[:3]}')
    out = end(p, 'deno, new keys', None)
    check('... as the server says', len(out) == 1 and updates(out[0]) >= 1, f'{out}')
    # this client, deno's server
    d = subprocess.Popen([deno, 'run', '-A', '--unstable-net', peer, 'server', str(port + 2), chain, key], stdout=subprocess.PIPE)
    check("deno's server listens", d.stdout.readline().strip() == b'listening')
    for streams, size in ((1, 10), (4, 100000), (1, 2000000), (130, 200)):
        rc, lines, secs = client('localhost', port + 2, streams, size)
        check(f"deno's server, {streams} streams of {size} bytes", rc == 0 and good(lines, streams, size), f'{rc} {lines[:3]} {lines[-2:]}')
    # new keys of this side, which deno follows (and deno takes new ones
    # by itself after some hundred packets)
    rc, lines, secs = client('localhost', port + 2, 2, 400000, abc, 'echo', 'keys')
    check("deno's server, new keys", rc == 0 and good(lines[:-2] + lines[-1:], 2, 400000) and updates(lines[-2]) >= 1, f'{rc} {lines}')
    # ... and over the line that loses datagrams
    rnd = random.Random(3)
    relay = Relay(port + 1, port + 2, rough)
    rc, lines, secs = client('localhost', port + 1, 2, 150000)
    check("deno's server over a line that loses one datagram in fifteen", rc == 0 and good(lines, 2, 150000) and relay.dropped > 10, f'{rc} {lines} {relay.dropped}')
    relay.close()
    d.kill()
    d.wait()
else:
    print('quic: %s, its checks left out' % why_not)

# --- with the client of OpenSSL ---

openssl = shutil.which('openssl')
if openssl and b'-quic' not in subprocess.run([openssl, 's_client', '-help'], capture_output=True).stderr:
    openssl = None
if openssl:
    # s_client sends what it reads on a stream and never ends the stream:
    # the server answers as the bytes come
    p, ok = server(1, now=True)
    o = subprocess.Popen([openssl, 's_client', '-quic', '-alpn', 'echo', '-connect', f'127.0.0.1:{port}', '-servername', 'localhost',
                          '-CAfile', ca, '-verify_return_error'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    got = b''
    os.set_blocking(o.stdout.fileno(), False)
    sent = False
    stop = time.time() + 20
    while time.time() < stop and b'HELLO FROM OPENSSL' not in got:
        select.select([o.stdout], [], [], 0.2)
        got += o.stdout.read() or b''
        if not sent and b'Verify return code' in got:
            o.stdin.write(b'hello from openssl\n')
            o.stdin.flush()
            sent = True
    check("OpenSSL's client: the handshake", b'Verification: OK' in got and b'ALPN protocol: echo' in got and b'Protocol: QUICv1' in got, f'{got[-300:]}')
    check("OpenSSL's client: a stream comes back", b'HELLO FROM OPENSSL' in got, f'{got[-200:]}')
    o.stdin.close()
    try:
        o.wait(timeout=10)
    except subprocess.TimeoutExpired:
        o.kill()
    end(p, 'OpenSSL', ['closed 0'])
else:
    print('quic: no openssl with QUIC here, its check left out')

print(f'quic: {count - fails} checks passed, {fails} failed')
sys.exit(1 if fails else 0)
