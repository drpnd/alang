#!/usr/bin/env python3
"""Check the encrypted connections between two daemons:

  python3 link_check.py DFVMD DFVM_AS GRAPH.dfasm PROG.dfasm PORT

Between the daemons, on PORT and PORT + 1, stands somebody who listens,
changes bytes, sends again what was sent before, or stops to pass
anything on.  Other checks talk to a daemon with the second implementation
of the handshake, lib/tests/noise.py.
"""
import json, random, signal, socket, struct, sys, threading, time, traceback

from daemons import *

class Between:
    """A listener on the way to the daemon d.  change(way, at, data) gets
    what is sent (way 0: to the daemon) from byte at on, and returns what
    is passed on; None: nothing from now on, but the connection stays."""
    def __init__(self, d, change=lambda way, at, data: data):
        self.d, self.change = d, change
        self.conns = []         # what went each way through every connection
        self.s = socket.create_server(('127.0.0.1', 0))
        self.place = dict(d.place, url='http://127.0.0.1:%d' % self.s.getsockname()[1])
        self.all = []
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                c, _ = self.s.accept()
            except OSError:
                return
            t = socket.create_connection(('127.0.0.1', self.d.port))
            self.all += [c, t]
            seen = [b'', b'']
            self.conns.append(seen)
            threading.Thread(target=self.pump, args=(0, c, t, seen), daemon=True).start()
            threading.Thread(target=self.pump, args=(1, t, c, seen), daemon=True).start()

    @property
    def seen(self):
        """What went each way through the last connection that began as an
        encrypted link (the last connection, when none did).  A daemon may
        open another connection to the same place while that one is in
        use, the link of a run for objects of the store: its bytes are its
        own, and it does not take the place of the link that is looked at."""
        for seen in reversed(self.conns):
            if seen[0][:8] == noise.HELLO:
                return seen
        return self.conns[-1] if self.conns else [b'', b'']

    def pump(self, way, a, b, seen):
        silent = False
        try:
            while data := a.recv(65536):
                at = len(seen[way])
                seen[way] += data
                if not silent:
                    data = self.change(way, at, data)
                    silent = data is None
                if not silent:
                    b.sendall(data)
        except OSError:
            pass
        if not silent:
            for s in (a, b):
                try:
                    s.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

    def close(self):
        for s in [self.s] + self.all:
            s.close()

class Call:
    """An encrypted connection to a daemon from this script."""
    def __init__(self, d, token=None):
        self.s = socket.create_connection(('127.0.0.1', d.port), timeout=30)
        self.link = noise.Link(self.s, 1, (token or d.token).encode())
        self.buf = b''

    def more(self):
        b = self.link.recv()
        self.buf += b
        return b

    def ask(self, method, path, body=b'', headers=''):
        self.link.send(f'{method} {path} HTTP/1.1\r\nHost: x\r\n{headers}Content-Length: {len(body)}\r\n\r\n'.encode() + body)
        while b'\r\n\r\n' not in self.buf:
            self.more()
        head, self.buf = self.buf.split(b'\r\n\r\n', 1)
        n = int((re.search(rb'(?i)content-length: (\d+)', head) or [0, 0])[1])
        while len(self.buf) < n:
            self.more()
        data, self.buf = self.buf[:n], self.buf[n:]
        return int(head.split()[1]), data

a = Daemon('a', port, '--silence', '3')
b = Daemon('b', port + 1, '--silence', '3')
c = Daemon('c', port + 2, '--deny', '127.0.0.0/8')
try:
    id = a.load(graph)
    text = open(graph, 'rb').read()

    # what a listener sees: neither the token, nor the program, nor a request
    m = Between(b)
    g = Graph(a, id, {'far': m.place}, [3000, 8]).all()
    check('through', g.out == want(3000), g.lines[1:])
    both = m.seen[0] + m.seen[1]
    check('greeting', m.seen[0][:8] == noise.HELLO and len(both) > 100000, m.seen[0][:20])
    check('no_token', b.token.encode() not in both and bytes.fromhex(b.token) not in both)
    check('no_text', not any(w in both for w in (b'HTTP', b'dfvm-part', b'squares', id.encode(), text[:40], text[1000:1020])))
    check('no_values', struct.pack('<2q', 1999, 1999 * 1999) not in both)
    first = m.seen[0]
    g = Graph(a, id, {'far': m.place}, [3000, 8]).all()
    check('other_keys', m.seen[0][8:40] != first[8:40] and g.out == want(3000))

    # the same bytes once more: the daemon has other keys now
    n = len(b.ask('GET', '/v1/runs')[1])
    for cut in (1256, 1256 + 400, len(first)):
        s = socket.create_connection(('127.0.0.1', b.port), timeout=20)
        try:
            s.sendall(first[:cut])
            if cut > 1256:
                s.recv(1152, socket.MSG_WAITALL)
                end = b'x'
                while end:
                    end = s.recv(65536)
        except OSError:
            pass
        check(f'again_{cut}', not b.runs(), b.runs())
        s.close()

    # a byte that is changed on the way.  Every copy of the node takes a
    # millisecond for a number here (how 8), so that the far host gets its
    # share of them, and both ways have more bytes than the places below:
    # of the last bytes to a host that has done its work, a changed one
    # hurts nobody.
    rnd = random.Random(5)
    slow, most = [600, 8, 2, 1, 0, 8], 1200
    m.close()
    m = Between(b)
    g = Graph(a, id, {'far': m.place}, slow).all()
    sizes = [len(x) for x in m.seen]
    check('long_enough', g.out == want(600) and sizes[0] > 1256 + 2 * most and sizes[1] > 1152 + 2 * most, (sizes, g.end))
    m.close()
    changed = []
    for way in (0, 1):
        hand = (1256, 1152)[way]
        for at in [8 * (1 - way), hand - 1, hand, hand + 1, hand + 2, hand + 30] + [rnd.randrange(hand, hand + most) for _ in range(12)]:
            def change(w, p, data):
                if w == way and p <= at < p + len(data):
                    data = bytearray(data)
                    data[at - p] ^= 1 << rnd.randrange(8)
                    changed.append((way, at))
                return bytes(data)
            m = Between(b, change)
            t0 = time.time()
            g = Graph(a, id, {'far': m.place}, slow, seconds=20).all()
            # the length of a record that has become larger: it never
            # comes to its end, so the silence ends the connection
            if (way, at) in changed:
                check(f'changed_{way}_{at}', 'error' in g.end and g.end.get('host') == 'far' and time.time() - t0 < 12,
                      (g.end, time.time() - t0, [len(x) for x in m.seen]))
            else:
                check(f'unchanged_{way}_{at}', g.out == want(600), g.end)
            m.close()
    check('changed', len(changed) >= 36, changed)
    # a record that is lost, two that are turned around
    def lose(way, at, data):
        return data[:0] if way == 0 and at > 4000 and not done.append(1) and len(done) == 1 else data
    done = []
    m = Between(b, lose)
    g = Graph(a, id, {'far': m.place}, [30000, 8]).all()
    check('lost_bytes', 'error' in g.end and g.end.get('host') == 'far', g.end)
    m.close()
    check('nothing_left', wait_for(lambda: not parts() and not a.runs() and not b.runs(), 10), (parts(), a.runs(), b.runs()))

    # silence: nothing comes any more, but the connection stays
    for way in (0, 1, 2):
        m = Between(b, lambda w, p, data: None if stop and way in (w, 2) else data)
        stop = False
        g = Graph(a, id, {'far': m.place}, [100, 1, 1, 1, 0, 3], seconds=30)
        while not g.lines[-1].get('started'):
            g.next()
        stop, t0 = True, time.time()
        g.all()
        t = time.time() - t0
        check(f'silence_{way}', ('no sign of life from ' + m.place['url'] if way else 'is gone') in g.end.get('error', '')
              and 2 < t < 6, (g.end, t))
        check(f'silence_{way}_left', wait_for(lambda: not parts() and not b.runs(), 8), (parts(), b.runs()))
        m.close()
    # a graph that has nothing to say for a long time is not silent
    m = Between(b)
    g = Graph(a, id, {'far': m.place}, [100, 1, 1, 1, 0, 3], seconds=8).all()
    check('quiet', g.end['reason'] == 'time' and g.end['ms'] > 7900, g.end)
    sent = [len(x) for x in m.seen]
    m.close()
    # a daemon that stops for a while, as a machine that sleeps does
    g = Graph(a, id, {'far': b.place}, [100, 1, 1, 1, 0, 3], seconds=12)
    while not g.lines[-1].get('started'):
        g.next()
    a.p.send_signal(signal.SIGSTOP)
    time.sleep(2)
    a.p.send_signal(signal.SIGCONT)
    g.all()
    check('short_sleep', g.end.get('reason') == 'time', g.end)
    g = Graph(a, id, {'far': b.place}, [100, 1, 1, 1, 0, 3], seconds=20)
    while not g.lines[-1].get('started'):
        g.next()
    b.p.send_signal(signal.SIGSTOP)
    t0 = time.time()
    g.all()
    b.p.send_signal(signal.SIGCONT)
    check('stopped_daemon', 'no sign of life' in g.end.get('error', '') and 2 < time.time() - t0 < 6, g.end)
    # a place that takes the connection and says nothing
    s = socket.create_server(('127.0.0.1', 0))
    t0 = time.time()
    g = Graph(a, id, {'far': {'url': 'http://127.0.0.1:%d' % s.getsockname()[1], 'token': 'x'}}, seconds=30).all()
    check('no_answer', 'no daemon answers at' in g.end.get('error', '') and 9 < time.time() - t0 < 13, g.end)
    s.close()

    # requests over an encrypted connection
    call = Call(b)
    st, d = call.ask('GET', '/v1')
    check('about', st == 200 and json.loads(d)['name'] == 'dfvmd', (st, d))
    st, d = call.ask('POST', '/v1/programs', text)
    check('load', st in (200, 201) and json.loads(d)['id'] == id, (st, d))
    for i in range(50):
        st, d = call.ask('GET', '/v1/programs/' + id)
        if st != 200:
            check('many', False, (i, st, d))
            break
    for path, body in ((f'/v1/programs/{id}/run', b'{}'), (f'/v1/programs/{id}/graph', b'{}')):
        st, d = Call(b).ask('POST', path, body)
        check('only_parts', st == 400 and b'encrypted' in d, (path, st, d))
    s = b.open('POST', f'/v1/programs/{id}/part?hosts=far', headers='Upgrade: dfvm-part\r\n')
    check('part_in_clear', b'403' in s.recv(1000)[:13])
    s.close()
    big = b'; ' + b'x' * 3000000 + b'\n'
    st, d = Call(b).ask('POST', '/v1/programs', big + text)
    check('large', st in (200, 201), (st, d[:200]))

    # another token: an answer that everybody can read
    s = socket.create_connection(('127.0.0.1', b.port), timeout=20)
    s.sendall(noise.HELLO + noise.Noise(1, noise.sha256(b'f' * 64)).write())
    d = s.makefile('rb').read()
    check('refused', d.startswith(b'HTTP/1.1 401') and b'token' in d, d)
    s.close()
    # slow, in pieces, and nothing at all
    s = socket.create_connection(('127.0.0.1', b.port), timeout=20)
    n = noise.Noise(1, noise.sha256(b.token.encode()))
    for piece in (lambda m: [m[:3], m[3:8], m[8:20], m[20:1200], m[1200:]])(noise.HELLO + n.write()):
        s.sendall(piece)
        time.sleep(0.05)
    n.read(s.recv(1152, socket.MSG_WAITALL))
    check('pieces', True)
    s.close()
    s = socket.create_connection(('127.0.0.1', b.port), timeout=20)
    s.sendall(noise.HELLO + b'abc')
    t0 = time.time()
    s.recv(100)
    check('never_ends', 9 < time.time() - t0 < 13, time.time() - t0)
    s.close()
    for k in range(40):
        s = socket.create_connection(('127.0.0.1', b.port), timeout=20)
        s.sendall(noise.HELLO + rnd.randbytes(rnd.choice((1248, 1248, 2000, 5000))))
        try:
            d = s.makefile('rb').read()
        except OSError:
            d = b'HTTP/1.1 401'
        if not d.startswith(b'HTTP/1.1 401'):
            check('random', False, d)
        s.close()

    # who may not come in cannot begin either
    s = socket.create_connection(('127.0.0.1', c.port), timeout=20)
    s.sendall(noise.HELLO + noise.Noise(1, noise.sha256(c.token.encode())).write())
    d = s.makefile('rb').read()
    check('denied', d.startswith(b'HTTP/1.1 403'), d)

    # nothing is left behind
    def rounds(n):
        for i in range(n):
            Graph(a, id, {'far': b.place if i % 3 else dict(b.place, token='x')}, [20, 4]).all()
            if i % 2:
                Call(b).s.close()
        time.sleep(0.3)
        return [f(d.p.pid) for d in (a, b) for f in (descriptors, memory)]
    m0, m1 = rounds(40), rounds(120)
    check('descriptors', m1[0] <= m0[0] + 1 and m1[2] <= m0[2] + 1, (m0, m1))
    check('memory', m1[1] - m0[1] < 2048 and m1[3] - m0[3] < 2048, (m0, m1))
    check('no_ticker', wait_for(lambda: not any(subprocess.run(['pgrep', '-P', str(d.p.pid)], capture_output=True).stdout for d in (a, b)), 3))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('links', (a, b, c))
