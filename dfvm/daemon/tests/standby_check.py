#!/usr/bin/env python3
"""Tests of graphs with a standby: the daemon that started the graph, the
standby and all other daemons are killed or do not answer for a while,
processes end and connections break, and every value and every line of the
output still comes once (keep.al, lib/tests/group_test.al and spawns.al).

  python3 standby_check.py DFVMD DFVM_AS KEEP.dfasm GROUP_TEST.dfasm PORT SPAWNS.dfasm

The environment variable CHANCE is how long the random part takes (30),
and SEED what it starts from."""
from daemons import *

options = ('--silence', '3', '--wait', '8', '--runs', '64')
all_four = a, b, c, d = [Daemon(n, port + i, *options) for i, n in enumerate('abcd')]
keep, moving = a.load(graph), a.load(plain)
url = lambda x: x.place['url']

def lines_of(n, most=0):
    """what "here" prints in keep.al"""
    side = range(0, n * 3, 3)[:most or n]
    return ''.join('%d\n' % v for v in side) + '%d\n%d\n0\n' % (n, sum(v * v for v in range(n)))

def near(n):
    return ''.join('%d\n' % (-1 - v) for v in range(0, n, 8))

def moved(n):
    """what group_test.al prints"""
    return '%d\n%d\n0\n0\n' % (n, sum(v % 4 for v in range(n)))

class Kept:
    """a graph that goes on on another daemon, and its client"""
    def __init__(self, id, hosts, args, standby, at=a, seconds=60, **more):
        self.lines, self.partial, self.at = [], b'', at
        self.standby, self.told, self.moves, self.silence = None, 0, 0, 6
        body = {'hosts': hosts, 'args': [str(x) for x in args], 'seconds': seconds, 'standby': standby, **more}
        self.error = self.open(at, 'POST', f'/v1/programs/{id}/graph', json.dumps(body).encode())
        if not self.error:
            self.next()
            self.key = self.lines[0].get('key')

    def open(self, d, method, path, body=b'', wait=8):
        """a request, and its head: the error, or None"""
        self.s = None
        try:
            s = socket.create_connection(('127.0.0.1', d.port), timeout=wait)
            token = f'Authorization: Bearer {d.token}\r\n' if method == 'POST' else ''
            s.sendall(f'{method} {path} HTTP/1.1\r\nHost: x\r\n{token}Content-Length: {len(body)}\r\n\r\n'.encode() + body)
            f = s.makefile('rb')
            self.status = int((f.readline().split() or [0, 0])[1])
            size = 0
            while (l := f.readline()) not in (b'\r\n', b''):
                if l.lower().startswith(b'content-length:'):
                    size = int(l.split(b':')[1])
            if self.status != 200:
                return f.read(size).decode() or 'no answer'
        except OSError as e:
            self.status = 0
            return str(e) or 'no answer'
        self.s, self.f, self.partial = s, f, b''
        s.settimeout(self.silence)

    def lose(self):
        """break the connection"""
        try:
            self.s.shutdown(2)
        except OSError:
            pass

    def chunk(self):
        """the next bytes of the answer, or None when it breaks off"""
        try:
            l = self.f.readline()
            if not l.endswith(b'\n'):
                return None
            n = int(l, 16)
            data = self.f.read(n + 2)
            return data[:-2] if len(data) == n + 2 else None
        except (OSError, ValueError):
            return None

    def next(self):
        """the next line: None at the end"""
        while not (self.lines and 'ms' in self.lines[-1]):
            while b'\n' in self.partial:
                l, self.partial = self.partial.split(b'\n', 1)
                if l:
                    self.lines.append(json.loads(l))
                    if 'standby' in self.lines[-1]:
                        self.standby = self.lines[-1]['standby']
                        self.told += 1
                    if 'takeover' in self.lines[-1]:
                        self.standby = None
                    return self.lines[-1]
            x = self.chunk()
            if x is None:
                if not self.move():
                    return None
            else:
                self.partial += x
        return None

    def move(self, seconds=20):
        """go on at the same daemon, or at the standby"""
        self.s.close()
        self.moves += 1
        end = time.time() + seconds
        while time.time() < end:
            for d in [self.at] + [x for x in all_four if url(x) == self.standby]:
                e = self.open(d, 'GET', f'/v1/graphs/{self.key}/lines?from={len(self.lines)}', wait=2)
                if not e:
                    self.at = d
                    return True
                self.lost = e
            time.sleep(0.1)
        self.lines.append({'ms': 0, 'error': 'the client has lost the graph: ' + self.lost})
        return False

    def until(self, f):
        while (l := self.next()):
            if f(l):
                return l

    def follows(self):
        """wait until a standby follows"""
        return self.standby or self.until(lambda l: l.get('standby'))

    def all(self):
        while self.next():
            pass
        if self.s:
            self.s.close()
        self.end = self.lines[-1]
        self.good = self.end.get('status') == 0
        # near may be in the same process as here
        text = {}
        for l in self.lines:
            if 'out' in l:
                text[l['host']] = text.get(l['host'], '') + l['out']
        text = [l + '\n' for h in sorted(text) for l in text[h].split('\n')[:-1]]
        self.out, self.near = (''.join(l for l in text if (l[0] == '-') == below) for below in (False, True))
        return self

    def lost_hosts(self):
        return [l['host'] for l in self.lines if 'lost' in l and 'host' in l]

def keeping(n=100, size=4, ms=0, more=0, how=0, which=0, copies=1, most=0, hosts=None, standby=None, **k):
    if hosts is None:
        hosts = {'near': 'here', 'far': b.place, 'workers': [c.place, 'here']}
    g = Kept(keep, hosts, (n, size, ms, more, how, which, copies, most), standby or [b.place], **k)
    g.n, g.most = n, most
    return g

def is_right(g, what, info=''):
    g.all()
    ok = g.good and g.out == lines_of(g.n, g.most) and g.near == near(g.n)
    check(what, ok, (info, g.end, g.out[-200:], g.near[-100:], g.lines[1:][-12:]))
    return ok

def quiet(what, seconds=12):
    """nothing is left of a graph"""
    check(what + ': no part is left', wait_for(lambda: not parts(), seconds), parts())
    for x in all_four:
        if x.p.poll() is None:
            check(what + ': no run is left on ' + x.name, wait_for(lambda: not x.runs(), seconds), x.runs())

try:
    # --- nothing is lost ---
    for args in ({}, {'n': 0}, {'size': 1, 'n': 30}, {'n': 400, 'more': 3, 'copies': 3}, {'most': 7}, {'n': 300, 'size': 2, 'most': 1, 'copies': 2}):
        for standby in (b.place, [d.place], [c.place, b.place]):
            g = keeping(**args, standby=standby)
            is_right(g, 'with a standby', args)
            check('with a standby: nothing is lost', not g.lost_hosts(), g.lines)
    g = keeping(300, ms=4)
    g.follows()
    check('the standby follows', g.standby == url(b) and len(b.runs()) >= 1, (g.lines, b.runs()))
    is_right(g, 'while a standby follows')
    quiet('without a loss')

    # --- requests that are wrong ---
    for standby, text in ((3, 'a daemon is'), ('nowhere', 'a daemon is'), ([b.place] * 9, 'more than 8'), ({'url': url(b)}, 'a daemon is'),
                          ({'url': 'http://here:1', 'token': 'x'}, 'not an address')):
        g = Kept(keep, {'near': 'here', 'far': 'here', 'workers': 'here'}, (), standby)
        check('a wrong standby', g.status == 400 and text in g.error, (standby, g.status, g.error))
    key = '0' * 32
    check('an unknown graph', a.ask('GET', f'/v1/graphs/{key}/lines', token='')[0] == 404 and a.ask('DELETE', f'/v1/graphs/{key}', token='')[0] == 404)
    check('a standby needs encryption', a.ask('POST', f'/v1/programs/{keep}/standby?key={key}', headers='Connection: Upgrade\r\nUpgrade: dfvm-standby\r\n')[0] == 403)

    # --- a standby that is not there ---
    g = keeping(200, ms=5, standby=[{'url': f'http://127.0.0.1:{port + 9}', 'token': 'x'}])
    l = g.until(lambda l: 'standby' in l)
    check('no standby', l and l['standby'] is None and 'lost' in l, g.lines[1:])
    is_right(g, 'without the standby')
    g = keeping(200, ms=5, standby=[{'url': url(b), 'token': 'x'}, c.place])
    g.follows()
    check('the second of the list', g.standby == url(c), g.lines[1:])
    is_right(g, 'with the second of the list')
    quiet('without a standby')

    # --- the daemon that started the graph is killed ---
    for i, (args, wait) in enumerate((({'n': 400, 'ms': 3}, 0.3), ({'n': 400, 'ms': 3, 'copies': 3, 'size': 1}, 0.5), ({'n': 300, 'ms': 3, 'most': 5}, 0.4),
                                      ({'n': 600, 'ms': 2, 'more': 40, 'most': 200, 'copies': 2, 'size': 16}, 0.2), ({'n': 200, 'ms': 4}, 0))):
        hosts = [None, {'near': c.place, 'far': b.place, 'workers': [c.place, b.place]}, {'near': 'here', 'far': 'here', 'workers': ['here'] * 3}][i % 3]
        g = keeping(**args, hosts=hosts)
        g.follows()
        time.sleep(wait)
        a.stop(signal.SIGKILL)
        is_right(g, 'the first daemon is killed', (args, hosts))
        check('the standby takes over', g.at is b and {'takeover'} < {k for l in g.lines for k in l}, g.lines[1:])
        a.start()
    quiet('after the first daemon was killed')

    # the standby takes over while the first one still sends: what comes
    # then must not count any more
    good = 0
    for i in range(25):
        g = keeping(2000, ms=i % 3, copies=1 + i % 2, standby=[a.place, b.place])
        g.follows()
        g.until(lambda l: 'out' in l)
        if i % 5 == 4:
            # it was behind
            b.p.send_signal(signal.SIGSTOP)
            time.sleep(0.2)
            a.stop(signal.SIGKILL)
            b.p.send_signal(signal.SIGCONT)
        g.lose()
        if not g.open(b, 'GET', f'/v1/graphs/{g.key}/lines?from={len(g.lines)}'):
            g.at = b
            time.sleep(0.02 * (i % 4))
            g.lose()
            g.all()
            if g.good and g.out == lines_of(2000) and g.near == near(2000) and g.at is b:
                good += 1
            else:
                print(i, g.end, g.lines[1:][-6:])
        if a.p.poll() is not None:
            a.start()
    check('taken over while the first daemon runs', good == 25, good)
    quiet('after the first daemon was left')

    # two groups, whose messages carry their numbers
    for i in range(2):
        g = Kept(moving, {'workers': [c.place, b.place], 'more': ['here', c.place]}, (1200, 8, 2, 5), [b.place])
        g.follows()
        time.sleep(0.3 + i * 0.5)
        a.stop(signal.SIGKILL)
        g.all()
        check('two groups', g.good and g.out == moved(1200) and g.at is b, (g.end, g.out, g.lines[1:][-12:]))
        a.start()

    # spawn on a host outside a group starts again, and its copies may
    # send in another order; on a group the values of a lost host move
    spawning = a.load(os.path.abspath(sys.argv[6]))
    def spawns(n):
        T = 10 ** 15
        square = sum(x * v for v in range(n) for x in range(v % 5 + 1))
        return sorted([T + square, 2 * T + square,
                       3 * T + sum(v for v in range(n) if v % 2 == 0),
                       4 * T + sum(v * v + v for v in range(n) if v % 2 == 1),
                       5 * T + sum(x + 1 for v in range(n) for x in range(v % 3 + 1)),
                       6 * T + sum(x + 1 for v in range(n) for x in range(v % 4))])
    for what in ('the first daemon', 'the host of spawn'):
        g = Kept(spawning, {'far': c.place, 'workers': [c.place, 'here']}, (800, 4, 3, 2), [b.place])
        g.follows()
        time.sleep(0.6)
        if what == 'the first daemon':
            a.stop(signal.SIGKILL)
        else:
            kill(processes('left')[0])
        g.all()
        got = sorted(int(x) for x in g.out.split()) if g.out.replace('\n', '').isdigit() else g.out
        check('spawn: ' + what + ' is lost', g.good and got == spawns(800) and (g.at is b) == (what == 'the first daemon'),
              (g.end, g.out, g.lines[1:][-12:]))
        if a.p.poll() is not None:
            a.start()
    quiet('after spawn')

    # the standby is killed, then the first daemon, then the next one
    g = keeping(1500, ms=3, standby=[b.place, c.place, d.place])
    g.follows()
    # b is the host far too: a host that is lost before the graph runs
    # ends it
    g.until(lambda l: 'out' in l)
    b.stop(signal.SIGKILL)
    l = g.until(lambda l: 'standby' in l)
    check('the standby is killed', l and l['standby'] is None, g.lines[-3:])
    l = g.until(lambda l: 'standby' in l)
    check('the next standby', l and l['standby'] == url(c), g.lines[-3:])
    b.start()
    a.stop(signal.SIGKILL)
    g.until(lambda l: l.get('takeover'))
    check('the next standby takes over', g.at is c, g.lines[-3:])
    g.follows()
    check('a standby of the standby', g.standby in (url(b), url(d)), g.lines[-3:])
    a.start()
    c.stop(signal.SIGKILL)
    is_right(g, 'three daemons one after the other')
    check('three daemons', g.at in (b, d) and len([l for l in g.lines if 'takeover' in l]) == 2, g.lines[-9:])
    c.start()
    quiet('after three daemons')

    # the first daemon does not answer for a while, and then does again
    g = keeping(1200, ms=4, hosts={'near': 'here', 'far': d.place, 'workers': [c.place, 'here']})
    g.follows()
    a.p.send_signal(signal.SIGSTOP)
    g.until(lambda l: l.get('takeover'))
    check('a silent daemon', g.at is b, g.lines[-3:])
    a.p.send_signal(signal.SIGCONT)
    check('it hears that it is not the hub any more', wait_for(lambda: not a.runs(), 6), a.runs())
    check('and does not know the graph', a.ask('GET', f'/v1/graphs/{g.key}/lines?from=0', token='')[0] == 404)
    is_right(g, 'after a silent daemon')
    quiet('after a silent daemon')

    # the same, and the daemon that took over calls the silent one as its
    # standby: the one that took the graph over goes on with it
    g = keeping(3000, ms=4, hosts={'near': 'here', 'far': d.place, 'workers': [c.place, 'here']}, standby=[b.place, a.place])
    g.follows()
    a.p.send_signal(signal.SIGSTOP)
    g.until(lambda l: l.get('takeover'))
    time.sleep(1)
    a.p.send_signal(signal.SIGCONT)
    l = g.until(lambda l: l.get('standby'))
    check('the silent daemon follows the one that took over', l and l['standby'] == url(a) and g.at is b, g.lines[-4:])
    is_right(g, 'after a silent daemon that was called')
    quiet('after a silent daemon that was called')

    # --- the client ---
    g = keeping(900, ms=4)
    for i in range(8):
        g.until(lambda l: 'out' in l)
        g.lose()
    is_right(g, 'the client loses its connection')
    check('it stays at the first daemon', g.at is a and g.moves >= 4 and not g.lost_hosts(), (g.moves, g.lines[-4:]))
    st, _ = a.ask('GET', f'/v1/graphs/{g.key}/lines?from={len(g.lines)}', token='')
    check('a graph that is over', st == 404, st)
    g = keeping(3000, ms=4, standby=[a.place, b.place])
    g.follows()
    st, e = a.ask('GET', f'/v1/graphs/{g.key}/lines?from=100000', token='')
    check('lines that are not there yet', st == 409, (st, e))
    st, e = b.ask('GET', f'/v1/graphs/{g.key}/lines?from=100000', token='')
    check('lines that the standby does not have', st == 409 and g.until(lambda l: 'out' in l) and g.at is a, (st, e))
    # the client goes to the standby although the first daemon is well
    g.lose()
    e = g.open(b, 'GET', f'/v1/graphs/{g.key}/lines?from={len(g.lines)}')
    g.at = b
    check('the client decides', e is None and g.until(lambda l: l.get('takeover')), e)
    # its run ends; another one may be there, as it follows the graph now
    first = g.lines[0]['run']
    check('the first daemon stops', wait_for(lambda: first not in [x['run'] for x in a.runs()], 5), (first, a.runs()))
    g.follows()
    st, _ = b.ask('DELETE', f'/v1/graphs/{g.key}', token='')
    g.all()
    check('stopped by its key', st == 200 and g.end.get('reason') == 'stopped', (st, g.end))
    quiet('after the client decided')
    g = keeping(5000, ms=4)
    g.follows()
    g.lose()
    time.sleep(3)
    check('the client is away', len(a.runs()) == 1 and len(b.runs()) >= 1, a.runs())
    check('the client does not come back', wait_for(lambda: not a.runs() and not b.runs(), 12), (a.runs(), b.runs()))
    quiet('without the client')
    # the last lines are there for a while
    g = keeping(200, ms=4)
    g.follows()
    n = len(g.lines)
    g.lose()
    time.sleep(3)
    is_right(g, 'the client comes for the end')
    g = keeping(200, ms=4)
    g.follows()
    g.lose()
    time.sleep(3)
    a.stop(signal.SIGKILL)
    is_right(g, 'the end is there on the standby')
    a.start()
    quiet('after the end')

    # --- hosts outside groups ---
    for host, wait in (('near', 0.3), ('here', 0.3), ('far', 0.2), ('near', 0.6)):
        g = keeping(400, ms=3, copies=2)
        g.follows()
        time.sleep(wait)
        ps = processes(host)
        check('its process', len(ps) >= 1, ps)
        for p in ps: kill(p)
        is_right(g, 'the process of ' + host + ' is killed')
        check('it was lost', len(g.lost_hosts()) == 1 and host in g.lost_hosts()[0].split('+'), g.lines[1:])
    g = keeping(900, ms=3, hosts={'near': d.place, 'far': c.place, 'workers': [c.place, 'here']})
    g.until(lambda l: l.get('started'))
    d.stop(signal.SIGKILL)
    time.sleep(2)
    d.start()
    is_right(g, 'the daemon of near is killed')
    g = keeping(5000, ms=3, hosts={'near': d.place, 'far': c.place, 'workers': [c.place, 'here']})
    g.until(lambda l: l.get('started'))
    d.stop(signal.SIGKILL)
    t = time.time()
    g.all()
    check('the daemon of near does not come back', not g.good and g.end.get('host') == 'near' and 7 < time.time() - t < 14, (time.time() - t, g.lines[-4:]))
    d.start()
    quiet('after hosts outside groups')

    # --- a page outside a group, by hand ---
    def page_graph():
        """a graph whose page has joined and lost its connection: the
        graph, the key of the page, and how many bytes the page has sent"""
        g = keeping(100, hosts={'near': 'here', 'far': 'join', 'workers': 'here'}, standby=[b.place])
        join = g.lines[0]['join']['far']
        p = Page(a, join)
        p.send(at(0, 0))
        hello = [frame('G', payload=json.dumps(g.lines[0]['graph'], separators=(',', ':')).encode()),
                 frame('R', payload=bytes(8 * len(g.lines[0]['graph']['edges'])))]
        for x in hello: p.send(x)
        g.until(lambda l: l.get('host') == 'far' and 'ready' in l)
        p.s.close()
        check('the page is away', g.until(lambda l: l.get('away') == 1), g.lines[-3:])
        return g, join, sum(len(x) for x in hello)
    at = lambda seen, sent: frame('A', payload=struct.pack('<2q', seen, sent))
    g, join, sent = page_graph()
    p = Page(a, join)
    p.send(at(0, sent))
    said = next(p.frames(), None)
    check('the page is back', said and said[0] == 'A' and said[3] == struct.pack('<q', sent) and g.until(lambda l: l.get('away') == 0), (said, g.lines[-3:]))
    p.s.close()
    t = time.time()
    g.all()
    check('the page does not come back', not g.good and g.end.get('host') == 'far' and 7 < time.time() - t < 12, (time.time() - t, g.end))
    # what the page has seen or sent does not fit, or it is another page
    for seen, less in ((0, 1), (1 << 40, 0), (-1, 0), (0, 1 << 40), (None, 0)):
        g, join, sent = page_graph()
        p = Page(a, join)
        p.send(frame('R', payload=bytes(48)) if seen is None else at(seen, sent - less))
        list(p.frames())
        g.all()
        check('a page with another state', p.bye and p.bye[0] == 4000 and 'another state' in p.bye[1] and not g.good and g.end.get('host') == 'far',
              ((seen, less), p.bye, g.end))
    quiet('after a page by hand')

    # nodes that are not the same the second time
    for how in (5, 6):
        g = keeping(600, ms=3, how=how, which=3)
        g.follows()
        time.sleep(0.5)
        for p in processes('near'): kill(p)
        g.all()
        check('a node that does not do the same again', 'did not do the same' in g.end.get('error', '') and 'near' in g.end['host'].split('+'), (how, g.end, g.lines[-4:]))
        g = keeping(600, ms=3, how=how, which=3)
        g.follows()
        time.sleep(0.5)
        a.stop(signal.SIGKILL)
        g.all()
        check('the same on the standby', 'did not do the same' in g.end.get('error', '') and 'near' in g.end['host'].split('+'), (how, g.end, g.lines[-4:]))
        a.start()
    # a program that fails ends the graph, as ever
    for how, text in ((1, 'ended with status 3'), (2, 'ended by signal 1'), (4, 'ended with status 1')):
        g = keeping(600, ms=1, how=how, which=200)
        g.all()
        check('a program that fails', text in g.end.get('error', '') and 'near' in g.end['host'].split('+'), (how, g.end, g.lines[-4:]))
    g = keeping(100, how=7, which=50)
    g.all()
    check('much output', g.good and g.near == near(50) + ''.join('%d\n' % (-1 - i) for i in range(20000)) + near(100)[len(near(50)):], (len(g.near), g.end))
    # the time of the graph goes on on the standby
    t = time.time()
    g = keeping(100000, ms=5, seconds=5)
    g.follows()
    time.sleep(2)
    a.stop(signal.SIGKILL)
    g.all()
    check('the time is over', g.end.get('reason') == 'time' and 4 < time.time() - t < 8, (time.time() - t, g.end))
    a.start()
    quiet('after programs that fail')

    # a record that is too long
    a.stop()
    a.options = options + ('--record', '0')
    a.start()
    g = keeping(1200, ms=3, hosts={'near': 'here', 'far': d.place, 'workers': 'here'})
    l = g.until(lambda l: 'unprotected' in l)
    check('a record that is too long', l, g.lines[1:])
    is_right(g, 'without a record')
    g = keeping(3000, ms=3)
    g.follows()
    time.sleep(0.3)
    a.stop(signal.SIGKILL)
    g.all()
    check('a host without a record', not g.good and '--record' in g.end.get('error', ''), g.end)
    a.options = options
    a.start()
    quiet('without a record')

    # a record of more than 256 MiB: all but its last values are in the
    # stores of the hub and of the standby, not in their memory, and the
    # standby takes the graph over with it.  near gets 3000 messages of
    # 128 KiB; the hub is killed when 280 MiB of them are parts of its
    # record in the store (the file of their ids has 32 bytes for each
    # part of 4 MiB), which leaves a quarter of the graph for the standby
    # on a fast machine too
    def parts_of(x):
        folder = os.path.join(work, x.name, 'records')
        return sum(os.path.getsize(os.path.join(folder, f)) for f in os.listdir(folder)) // 32 if os.path.isdir(folder) else 0
    def stored():
        return sum(os.path.getsize(os.path.join(folder, f)) for folder, _, files in os.walk(os.path.join(work, 'store', 'objects')) for f in files)
    g = keeping(3000, size=8, more=16384, hosts={'near': c.place, 'far': 'here', 'workers': ['here']}, standby=[b.place], seconds=120)
    g.follows()
    threading.Thread(target=g.all, daemon=True).start()
    check('a long record: 280 MiB of it in the store of the hub', wait_for(lambda: parts_of(a) >= 70, 60), parts_of(a))
    check('a long record: the standby has it too', wait_for(lambda: parts_of(b) >= 70, 30), parts_of(b))
    kept, held = memory(a.p.pid), stored()
    check('a long record: it is on the disk', held >= 2 * 280 * 1048576, held)
    check('a long record: and not in the memory of the hub', kept < 200 * 1024, kept)
    a.stop(signal.SIGKILL)
    check('a long record: the graph ends', wait_for(lambda: g.lines and 'ms' in g.lines[-1], 90), g.lines[-3:])
    g.all()
    ok = g.good and g.out == lines_of(g.n, g.most) and g.near == near(g.n)
    check('a long record: the standby went on with it', ok and g.at is b, (g.end, g.out[-100:], g.near[-60:], g.lines[1:][-8:]))
    a.start()
    quiet('after a long record')
    check('a long record: its parts are gone from the stores', wait_for(lambda: stored() < 1048576, 10), stored())

    # a standby that comes later, with a store of its own: the parts of
    # the record that the hub has by then come to it from the store of
    # the hub, and it takes the graph over with them.  The graph takes 20
    # seconds (a message every 8 ms), so that a slow machine can copy
    # 120 MiB and more before it ends: a standby that is not ready by then
    # does not follow, which is right and is not what this checks
    d.stop()
    d.options = options + ('--store', os.path.join(work, 'd-store'))
    d.start()
    def in_store_of_d():
        return sum(os.path.getsize(os.path.join(folder, f)) for folder, _, files in os.walk(os.path.join(work, 'd-store', 'objects')) for f in files)
    g = keeping(2600, size=8, ms=8, more=16384, hosts={'near': c.place, 'far': 'here', 'workers': ['here']}, standby=[b.place, d.place], seconds=120)
    g.follows()
    threading.Thread(target=g.all, daemon=True).start()
    check('a late standby: 120 MiB of the record in the store of the hub', wait_for(lambda: parts_of(a) >= 30, 60), parts_of(a))
    b.stop(signal.SIGKILL)
    check('a late standby: the next of the list follows', wait_for(lambda: g.standby == url(d), 30), (g.standby, g.lines[-4:]))
    had = parts_of(d)
    check('a late standby: it has the parts of the record that were there', had >= 30 and in_store_of_d() >= had * 4194304, (had, in_store_of_d()))
    check('a late standby: more of it comes', wait_for(lambda: parts_of(d) >= had + 4, 60), (had, parts_of(a), parts_of(d)))
    a.stop(signal.SIGKILL)
    check('a late standby: the graph ends', wait_for(lambda: g.lines and 'ms' in g.lines[-1], 90), g.lines[-3:])
    g.all()
    ok = g.good and g.out == lines_of(g.n, g.most) and g.near == near(g.n)
    check('a late standby: it went on with the record', ok and g.at is d, (g.end, g.out[-100:], g.near[-60:], g.lines[1:][-8:]))
    a.start()
    b.start()
    quiet('after a late standby')
    check('a late standby: the parts are gone from the stores', wait_for(lambda: stored() + in_store_of_d() < 1048576, 10), (stored(), in_store_of_d()))
    d.stop()
    d.options = options
    d.start()

    # --- by chance ---
    seed = int(os.environ.get('SEED', time.time()))
    rnd = random.Random(seed)
    print('seed', seed)
    for x in all_four:
        # a host may be lost again while it comes back
        x.stop()
        x.options = options + ('--wait', '25')
        x.start()
        x.load(graph)
    end, runs, what = time.time() + float(os.environ.get('CHANCE', 30)), 0, {}
    while time.time() < end and len(fails) < 5:
        place = lambda: rnd.choice(('here', a.place, b.place, c.place, d.place))
        args = dict(n=rnd.choice((200, 500, 1500)), size=rnd.choice((1, 3, 20, 100)), ms=rnd.choice((1, 2, 4)), more=rnd.choice((0, 2, 500)), copies=rnd.choice((1, 1, 2, 4)), most=rnd.choice((0, 0, 1, 50)))
        hosts = {'near': place(), 'far': place(), 'workers': [place() for _ in range(rnd.randrange(1, 5))]}
        at = rnd.choice(all_four)
        others = [x for x in all_four if x is not at]
        rnd.shuffle(others)
        g = keeping(**args, hosts=hosts, at=at, standby=[x.place for x in others[:rnd.randrange(2, 4)]])
        if g.error:
            check('by chance: it starts', False, (g.status, g.error))
            continue
        stop, did = threading.Event(), []
        def harm(rnd=random.Random(rnd.random())):
            # after the start: a group whose hosts are all lost before it
            # ends the graph ("The graph stops" in DAEMON.md), and when that
            # happens depends on how long a new program takes to start
            while not stop.wait(0.02) and not any(l.get('started') for l in g.lines):
                pass
            # not without end: the graph has 60 seconds
            while len(did) < 12 and not stop.wait(rnd.random() * 0.8):
                k = rnd.random()
                if k < 0.35:
                    ps = [p for h in ('here', 'near', 'far', 'workers') for p in processes(h)]
                    if ps:
                        did.append('process')
                        kill(rnd.choice(ps))
                elif k < 0.5:
                    did.append('client')
                    g.lose()
                elif g.standby:
                    # one daemon at a time, and the next one when there is a
                    # standby again
                    at, told = g.at, g.told
                    x = rnd.choice([at, at] + [x for x in all_four if url(x) == g.standby] + list(all_four))
                    matters = x is at or url(x) == g.standby
                    did.append(('first ' if x is at else 'standby ' if matters else 'other ') + x.name)
                    if rnd.random() < 0.8:
                        x.stop(signal.SIGKILL)
                        stop.wait(rnd.random() * 2)
                        x.start()
                    else:
                        x.p.send_signal(signal.SIGSTOP)
                        stop.wait(rnd.random() * 8)
                        x.p.send_signal(signal.SIGCONT)
                        did[-1] += ' is silent'
                    t = time.time()
                    while matters and not stop.wait(0.05) and not (g.standby and g.told > told):
                        # nobody may have noticed a short silence
                        if did[-1].endswith('silent') and time.time() > t + 2.5 and g.at is at and g.standby:
                            break
        t = threading.Thread(target=harm)
        t.start()
        ok = is_right(g, 'by chance', (hosts, args, did))
        stop.set()
        t.join()
        runs += ok
        for x in did: what[x.split()[0]] = what.get(x.split()[0], 0) + 1
        if not ok:
            print(did, at.name)
    print(f'by chance: {runs} graphs were done while these were lost: {what}')
    check('by chance: graphs were done', runs > 0)
    # a daemon that was left waits 25 seconds for its client
    quiet('by chance', 40)
finally:
    finish('graphs with a standby', all_four)
