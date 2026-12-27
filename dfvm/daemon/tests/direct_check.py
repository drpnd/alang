#!/usr/bin/env python3
"""Check the edges that go directly between two daemons (DAEMON.md, "Edges
between daemons"):

  python3 direct_check.py DFVMD DFVM_AS DIRECT.dfasm PROG.dfasm PORT

The hub on PORT, the hosts src and dst on PORT + 1 and PORT + 2; the graph
is tests/direct.al.  Between the hub and dst, and between the two daemons,
stands somebody who listens, changes bytes or stops to pass anything on.
"""
import json, os, queue, signal, socket, struct, sys, threading, time, traceback

from daemons import *

class Tap:
    """A listener on the way to the daemon d, for every connection to it:
    change(conn, way, at, data) gets what is sent (way 0: to the daemon)
    from byte at on, and returns what is passed on; None: nothing from now
    on, but the connection stays.  With late, the end of a connection is
    passed on that many seconds later, but that of a link between two
    daemons, which is reset at once: the daemon at the other end of the
    link knows before the hub that something is wrong.  With slow, what
    the daemon sends on a connection that is no link is passed on that
    many seconds later: the hub hears it later than the other daemon."""
    def __init__(self, d, change=lambda conn, way, at, data: data, late=0, slow=0):
        self.d, self.change, self.late, self.slow = d, change, late, slow
        self.conns = []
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
            try:
                t = socket.create_connection(('127.0.0.1', self.d.port))
            except OSError:
                c.close()
                continue
            self.all += [c, t]
            conn = {'seen': [b'', b''], 'dialed': c}
            self.conns.append(conn)
            threading.Thread(target=self.pump, args=(conn, 0, c, t), daemon=True).start()
            threading.Thread(target=self.pump, args=(conn, 1, t, c), daemon=True).start()

    def pump(self, conn, way, a, b):
        silent, out = False, None
        try:
            while data := a.recv(65536):
                at = len(conn['seen'][way])
                conn['seen'][way] += data
                if at == 0 and way == 1 and self.slow and conn['seen'][0][:8] != b'dfvm-l1\n':
                    # the daemon answers what came: seen[0] has its start
                    out = Later(b, self.slow)
                if not silent:
                    data = self.change(conn, way, at, data)
                    silent = data is None
                if not silent:
                    if out:
                        out.put(data)
                    else:
                        b.sendall(data)
        except OSError:
            pass
        if out:
            out.end()
        if self.late:
            first = not conn.get('ended')
            conn['ended'] = True
            if not first:
                return
            if conn['seen'][0][:8] == b'dfvm-l1\n':
                c = conn['dialed']
                try:
                    c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
                    c.shutdown(socket.SHUT_RD)
                except OSError:
                    pass
                c.close()
                return
            time.sleep(self.late)
        if not silent:
            for s in (a, b):
                try:
                    s.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

    def links(self):
        return [c for c in self.conns if c['seen'][0][:8] == b'dfvm-l1\n']

    def others(self):
        return [c for c in self.conns if c['seen'][0][:8] != b'dfvm-l1\n']

    def close(self):
        for s in [self.s] + self.all:
            s.close()

class Later:
    """passes bytes on to the socket s delay seconds after they came"""
    def __init__(self, s, delay):
        self.s, self.delay, self.q = s, delay, queue.Queue()
        self.t = threading.Thread(target=self.run, daemon=True)
        self.t.start()

    def put(self, data):
        self.q.put((time.time() + self.delay, data))

    def run(self):
        while (item := self.q.get()) is not None:
            time.sleep(max(0, item[0] - time.time()))
            try:
                self.s.sendall(item[1])
            except OSError:
                pass

    def end(self):
        self.q.put(None)
        self.t.join()

def is_link(conn, way):
    return way == 0 and conn['seen'][0][:8] == b'dfvm-l1\n'

hub = Daemon('hub', port, '--silence', '3')
a = Daemon('a', port + 1, '--silence', '3')
b = Daemon('b', port + 2, '--silence', '3')

def run(hosts, args, direct=True, seconds=30):
    body = json.dumps({'hosts': hosts, 'args': [str(x) for x in args], 'seconds': seconds, 'direct': direct}).encode()
    return Graph(hub, id, body=body).all()

def right(g, n, trips=100):
    return sorted(g.out.split('\n')) == ['', 'eat %d %d 0' % (n, n * (n - 1) // 2), 'ping %d' % trips]

def left():
    """nothing of a graph is left on the daemons"""
    return wait_for(lambda: not parts() and not hub.runs() and not a.runs() and not b.runs(), 12)

try:
    id = hub.load(graph)
    both = {'src': a.place, 'dst': b.place}

    # the edges go directly: the hub's last line has no values of them
    g = run(both, [1000, 64])
    check('direct', right(g, 1000) and g.end.get('status') == 0 and g.end.get('edges') == [], (g.out, g.end))
    g = run(both, [1000, 64], direct=False)
    check('through_hub', right(g, 1000) and len(g.end.get('edges', [])) == 3, (g.out, g.end))
    # a part on the hub: its edges go through the hub, also with "direct"
    g = run({'dst': b.place}, [1000, 64])
    check('part_on_hub', right(g, 1000) and len(g.end.get('edges', [])) == 3, (g.out, g.end))
    # one after the other, also with graphs through the hub between them
    ok = []
    for k in range(8):
        g = run(both, [3000, 64, 30], direct=k % 3 != 1)
        ok.append(right(g, 3000, 30))
    check('again', all(ok), ok)
    # large messages, and a reader that is slow
    g = run(both, [200, 65536, 5])
    check('large', right(g, 200, 5), (g.out, g.end))
    t0 = time.time()
    g = run(both, [300, 64, 5, 0, 2])
    check('slow_reader', right(g, 300, 5) and time.time() - t0 > 0.6, (g.out, g.end, time.time() - t0))
    check('left', left(), (parts(), a.runs(), b.runs()))

    # what passes between the daemons: the values go over the link, which
    # is encrypted, and the hub sees no more than the program and the ends
    m = Tap(b)
    g = run({'src': a.place, 'dst': m.place}, [2000, 4096, 10])
    links, others = m.links(), m.others()
    sizes = [len(c['seen'][0]) + len(c['seen'][1]) for c in others]
    check('tapped', right(g, 2000, 10) and g.end.get('edges') == [], (g.out, g.end))
    check('one_link', len(links) == 1 and len(links[0]['seen'][0]) > 2000 * 4096, [len(c['seen'][0]) for c in links])
    check('hub_little', sum(sizes) < 2000 * 4096 / 4, sizes)
    seen = b''.join(c['seen'][0] + c['seen'][1] for c in links)
    check('no_values', struct.pack('<q', 1777) + bytes(4096 - 16) + struct.pack('<q', 1777 * 3) not in seen)
    check('no_secrets', all(t.encode() not in seen and bytes.fromhex(t) not in seen for t in (a.token, b.token, hub.token)))
    old = links[0]['seen'][0][:40] if links else b''
    m.close()
    check('left_tapped', left(), (parts(), a.runs(), b.runs()))

    # a link that nobody waits for, or not any more
    for name, hello in (('unknown_link', b'dfvm-l1\n' + b'0123456789abcdef' * 2), ('old_link', old)):
        s = socket.create_connection(('127.0.0.1', b.port), timeout=10)
        s.sendall(hello + bytes(1300))
        try:
            d = s.makefile('rb').read()
        except OSError:
            d = b''
        check(name, len(hello) == 40 and b'200' not in d[:20] and b'101' not in d[:20], d[:100])
        s.close()
    check('still_there', b.ask('GET', '/v1/runs')[0] == 200)

    # bytes that change on the way: in the handshake, and later
    for name, at, want in (('changed_hello', 50, 'cannot reach the other daemon'),
                           ('changed_later', 300000, 'a direct edge')):
        def change(conn, way, p, data, at=at):
            if is_link(conn, way) and p <= at < p + len(data):
                data = bytearray(data)
                data[at - p] ^= 4
                return bytes(data)
            return data
        m = Tap(b, change)
        t0 = time.time()
        g = run({'src': a.place, 'dst': m.place}, [2000, 4096, 10], seconds=20)
        check(name, want in g.end.get('error', '') + g.err and time.time() - t0 < 10, (g.end, g.err[-300:], time.time() - t0))
        m.close()
        check(name + '_left', left(), (parts(), a.runs(), b.runs()))
    # a link that says nothing any more, while the daemons still answer the
    # hub: after --silence seconds it is lost, and the daemon says so four
    # seconds later (DIRECT_GRACE_SILENT)
    m = Tap(b, lambda conn, way, p, data: None if conn['seen'][0][:8] == b'dfvm-l1\n' and p > 100000 else data)
    t0 = time.time()
    g = run({'src': a.place, 'dst': m.place}, [3000, 4096, 10], seconds=30)
    check('silent_link', 'a direct edge: no sign of life from the other daemon' in g.end.get('error', '') and 6.5 < time.time() - t0 < 12,
          (g.end, time.time() - t0))
    check('silent_link_left', left(), (parts(), a.runs(), b.runs()))
    m.close()

    # a graph that sends nothing for longer than --silence is not silent
    g = run(both, [300, 64, 5, 0, 15])
    check('quiet', right(g, 300, 5) and g.end.get('ms', 0) > 4000, (g.out, g.end))

    # a part that fails, or ends too early
    g = run(both, [2000, 64, 10, 16 * 50 + 4])
    check('fails', 'this message is not wanted' in g.end.get('error', '') + g.err, (g.end, g.err[-300:]))
    check('fails_left', left(), (parts(), a.runs(), b.runs()))
    g = run(both, [2000, 64, 10, 16 * 50 + 1])
    check('exits', 'error' in g.end and g.end.get('host') == 'dst', g.end)
    check('exits_left', left(), (parts(), a.runs(), b.runs()))

    # a daemon that is killed, or stops, while the values go
    for name, sig in (('killed', signal.SIGKILL), ('stopped', signal.SIGSTOP)):
        g = Graph(hub, id, body=json.dumps({'hosts': both, 'args': ['3000', '64', '5', '0', '2'], 'seconds': 30, 'direct': True}).encode())
        while not g.lines[-1].get('started'):
            g.next()
        time.sleep(0.5)
        t0 = time.time()
        b.p.send_signal(sig)
        g.all()
        check(name, 'error' in g.end and g.end.get('host') == 'dst' and time.time() - t0 < 8, (g.end, time.time() - t0))
        # the part on the other daemon ends too
        check(name + '_src_left', wait_for(lambda: not processes('src') and not a.runs(), 10), (processes('src'), a.runs()))
        if sig == signal.SIGSTOP:
            b.p.send_signal(signal.SIGCONT)
        b.p.kill()
        b.p.wait()
        b.start()
        both = {'src': a.place, 'dst': b.place}
        check(name + '_left', left(), (parts(), a.runs(), b.runs()))
    # the same when the other daemon knows it before the hub does: all it
    # sees is that its link broke, so it waits for the hub, which names
    # the daemon that is gone
    m = Tap(b, late=0.3)
    g = Graph(hub, id, body=json.dumps({'hosts': {'src': a.place, 'dst': m.place}, 'args': ['3000', '64', '5', '0', '2'], 'seconds': 30, 'direct': True}).encode())
    while not g.lines[-1].get('started'):
        g.next()
    time.sleep(0.5)
    t0 = time.time()
    b.p.kill()
    g.all()
    check('killed_hub_late', 'is gone' in g.end.get('error', '') and g.end.get('host') == 'dst' and time.time() - t0 < 8, (g.end, time.time() - t0))
    check('killed_hub_late_src_left', wait_for(lambda: not processes('src') and not a.runs(), 10), (processes('src'), a.runs()))
    b.p.wait()
    m.close()
    b.start()
    both = {'src': a.place, 'dst': b.place}
    check('killed_hub_late_left', left(), (parts(), a.runs(), b.runs()))
    # a daemon that stops, when the hub hears it later than the other
    # daemon does: both see the same silence, the other daemon first, and
    # the hub names the daemon that stopped
    m = Tap(b, slow=1.5)
    g = Graph(hub, id, body=json.dumps({'hosts': {'src': a.place, 'dst': m.place}, 'args': ['3000', '64', '5', '0', '2'], 'seconds': 30, 'direct': True}).encode())
    while not g.lines[-1].get('started'):
        g.next()
    time.sleep(0.5)
    t0 = time.time()
    b.p.send_signal(signal.SIGSTOP)
    g.all()
    check('stopped_hub_late', 'no sign of life from' in g.end.get('error', '') and g.end.get('host') == 'dst' and time.time() - t0 < 8, (g.end, time.time() - t0))
    check('stopped_hub_late_src_left', wait_for(lambda: not processes('src') and not a.runs(), 10), (processes('src'), a.runs()))
    b.p.send_signal(signal.SIGCONT)
    b.p.kill()
    b.p.wait()
    m.close()
    b.start()
    both = {'src': a.place, 'dst': b.place}
    check('stopped_hub_late_left', left(), (parts(), a.runs(), b.runs()))
    g = run(both, [1000, 64])
    check('after', right(g, 1000) and g.end.get('edges') == [], (g.out, g.end))

    # nothing is left behind
    def rounds(n):
        for i in range(n):
            run(both, [200, 64, 5], direct=i % 4 != 3)
        time.sleep(0.3)
        return [f(d.p.pid) for d in (hub, a, b) for f in (descriptors, memory)]
    m0, m1 = rounds(20), rounds(80)
    check('descriptors', all(m1[k] <= m0[k] + 1 for k in (0, 2, 4)), (m0, m1))
    check('memory', all(m1[k] - m0[k] < 2048 for k in (1, 3, 5)), (m0, m1))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('direct edges', (hub, a, b))
