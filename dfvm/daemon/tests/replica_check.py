#!/usr/bin/env python3
"""Check what a graph over daemons does with values that name objects of
the store when hosts are lost (DAEMON.md, "The store": who has an object,
copies, work near the data, and memo on a group of hosts).

  python3 replica_check.py DFVMD DFVM_AS REPLICAS.dfasm PROG.dfasm PORT

The hub on PORT and the daemons a, b and c on PORT + 1 to PORT + 3, each
with a store of its own; the graph is tests/replicas.al.

- The objects that a group of hosts makes are on two daemons before their
  results count: a host that is killed then loses no data, and with
  "replicas": 1 it does.  "replicas": 3 puts them on three.
- A host that is killed before another daemon has its objects did not do
  its values: another host does them again, and every result comes once.
- A daemon that reads an object asks the one that has it first, as the
  hub said.
- An object that a part of the hub makes has its copy on another daemon;
  a tree that a host of a group only passes on is copied with what it
  reaches, from the daemon that has it.
- Of the hosts of a group, the one whose daemon has the object of a value
  gets the value.
- A node on a group that says memo: the second run of the same graph
  runs it on no host, the hub has the records, and more rows run only the
  new ones.
- With a standby all of this goes on: the standby follows the copies and
  the lookups, and takes the graph over when the hub is killed.
"""
import json, os, re, signal, socket, sys, threading, time, traceback

from daemons import *


def store_of(d):
    return os.path.join(work, d.name + '-store')


def daemon(name, port):
    return Daemon(name, port, '--silence', '3', '--wait', '8', '--store', os.path.join(work, name + '-store'))


hub, a, b, c = daemon('hub', port), daemon('a', port + 1), daemon('b', port + 2), daemon('c', port + 3)
everyone = (hub, a, b, c)
ids = {}
workers = {'workers': [a.place, b.place], 'reader': c.place}


class Tap:
    """A listener on the way to the daemon d.  While hold is set, what a
    connection for objects sends (it begins with dfvm-o1) goes nowhere:
    whoever asks there gets no answer.  While late is set, every other
    connection that begins is passed on that many seconds later."""
    def __init__(self, d, hold=False):
        self.d, self.hold, self.late, self.conns, self.all = d, hold, 0, [], []
        self.s = socket.create_server(('127.0.0.1', 0))
        self.place = dict(d.place, url='http://127.0.0.1:%d' % self.s.getsockname()[1])
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                x, _ = self.s.accept()
                t = socket.create_connection(('127.0.0.1', self.d.port))
            except OSError:
                return
            self.all += [x, t]
            conn = {'bytes': 0}
            self.conns.append(conn)
            threading.Thread(target=self.pump, args=(conn, 0, x, t), daemon=True).start()
            threading.Thread(target=self.pump, args=(conn, 1, t, x), daemon=True).start()

    def pump(self, conn, way, x, y):
        try:
            while data := x.recv(65536):
                if way == 0:
                    if conn['bytes'] == 0 and data[:8] == b'dfvm-o1\n':
                        conn['objects'] = True
                    elif conn['bytes'] == 0 and self.late:
                        time.sleep(self.late)
                    conn['bytes'] += len(data)
                if conn.get('objects') and self.hold:
                    continue
                y.sendall(data)
        except OSError:
            pass
        for s in (x, y):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def objects(self):
        return [x for x in self.conns if x.get('objects')]

    def close(self):
        for s in [self.s] + self.all:
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            s.close()


def body(args, hosts, seconds=60, **more):
    return json.dumps({'hosts': hosts, 'args': [str(x) for x in args], 'seconds': seconds, **more}).encode()


def run(args, hosts, **more):
    return Graph(hub, ids['hub'], body=body(args, hosts, **more)).all()


def text(g, key):
    """what the hosts wrote, each host's bytes together"""
    by = {}
    for l in g.lines:
        if key in l:
            by[l.get('host', '')] = by.get(l.get('host', ''), '') + l[key]
    return '\n'.join(by.values())


def sums(g):
    """the sums that total wrote: for each row the list of them"""
    got = {}
    for row, s in re.findall(r'sum (\d+) (\S+)', text(g, 'out')):
        got.setdefault(int(row), []).append(float(s))
    return got


def first(rows, salt):
    """what total writes for the rows of the first chain"""
    return {r: [float(r + sum((r * 4096 + i + salt) * 0.5 for i in range(4096)))] for r in range(rows)}


def third(rows):
    return {r: [float(r + sum((r * 4096 + i) * 0.25 for i in range(4096)))] for r in range(rows)}


def both(x, y):
    return {r: sorted(x.get(r, []) + y.get(r, [])) for r in set(x) | set(y)}


def rendered(g, word='render'):
    """(row, place) for each line of render"""
    return [(int(r), int(p)) for r, p in re.findall(word + r' (\d+) (\d+)', text(g, 'err'))]


def shaded(g):
    return sorted(int(r) for r in re.findall(r'shade (\d+)', text(g, 'err')))


def blobs(d, suffix=''):
    """the ids of the blobs that are whole in the store of a daemon (with
    the suffix .tree: of its trees)"""
    out = set()
    top = os.path.join(store_of(d), 'objects')
    for folder, _, files in os.walk(top):
        if suffix:
            out |= {os.path.basename(folder) + f[:-len(suffix)] for f in files if f.endswith(suffix)}
        else:
            out |= {os.path.basename(folder) + f for f in files if '.' not in f}
    return out


def records(d):
    n = 0
    for _, _, files in os.walk(os.path.join(store_of(d), 'memo')):
        n += len(files)
    return n


def quiet():
    return wait_for(lambda: not parts() and not any(d.runs() for d in everyone), 15)


def kill_daemon(d, *hosts):
    """the daemon is gone at once, and its parts of these hosts with it"""
    d.stop(signal.SIGKILL)
    for h in hosts:
        for pid in processes(h):
            kill(pid)


class Kept:
    """the client of a graph with a standby: when its connection ends, it
    goes on at the daemon that follows"""
    def __init__(self, args, hosts, standby, **more):
        self.lines, self.partial, self.at, self.standby, self.moves = [], b'', hub, None, 0
        self.end_at = time.time() + 90
        self.error = self.open(hub, 'POST', '/v1/programs/%s/graph' % ids['hub'], body(args, hosts, standby=standby, **more))
        if not self.error:
            self.next()
            self.key = self.lines[0].get('key')

    def open(self, d, method, path, data=b''):
        self.s = None
        try:
            s = socket.create_connection(('127.0.0.1', d.port), timeout=3)
            token = f'Authorization: Bearer {d.token}\r\n' if method == 'POST' else ''
            s.sendall(f'{method} {path} HTTP/1.1\r\nHost: x\r\n{token}Content-Length: {len(data)}\r\n\r\n'.encode() + data)
            f = s.makefile('rb')
            status = int((f.readline().split() or [0, 0])[1])
            size = 0
            while (l := f.readline()) not in (b'\r\n', b''):
                if l.lower().startswith(b'content-length:'):
                    size = int(l.split(b':')[1])
            if status != 200:
                return f.read(size).decode() or 'no answer'
        except OSError as e:
            return str(e) or 'no answer'
        self.s, self.f, self.partial = s, f, b''
        s.settimeout(8)

    def chunk(self):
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
        while not (self.lines and 'ms' in self.lines[-1]):
            while b'\n' in self.partial:
                l, self.partial = self.partial.split(b'\n', 1)
                if l:
                    self.lines.append(json.loads(l))
                    if 'standby' in self.lines[-1]:
                        self.standby = self.lines[-1]['standby']
                    return self.lines[-1]
            x = self.chunk()
            if time.time() > self.end_at:
                self.lines.append({'ms': 0, 'error': 'the client waited too long for the end of the graph'})
            elif x is None:
                if not self.move():
                    return None
            else:
                self.partial += x
        return None

    def move(self):
        self.s.close()
        self.moves += 1
        end = time.time() + 20
        why = ''
        while time.time() < end:
            for d in [self.at] + [x for x in everyone if x.place['url'] == self.standby]:
                why = self.open(d, 'GET', '/v1/graphs/%s/lines?from=%d' % (self.key, len(self.lines)))
                if not why:
                    self.at = d
                    return True
            time.sleep(0.1)
        self.lines.append({'ms': 0, 'error': 'the client has lost the graph: ' + why})
        return False

    def until(self, f):
        while (l := self.next()):
            if f(l):
                return l

    def all(self):
        while self.next():
            pass
        if self.s:
            self.s.close()
        self.end = self.lines[-1]
        return self



# a group makes objects and another host reads them: every object
# has a copy on the hub before its result counts
def t_copies():
    g = run([16, 0, 0, 0, 0, 0, 1], workers)
    check('copies status', g.end.get('status') == 0, g.lines[-3:])
    check('copies sums', sums(g) == first(16, 1), sums(g))
    check('copies rendered once', sorted(r for r, p in rendered(g)) == list(range(16)), rendered(g))
    made = blobs(a) | blobs(b)
    check('copies made', len(made) == 16, len(made))
    check('copies on the hub', made <= blobs(hub), (len(made), len(blobs(hub))))
    check('copies read', made <= blobs(c), len(blobs(c)))
    check('copies quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# the request says how many: not a number, and three
def t_three():
    g = Graph(hub, ids['hub'], body=body([4], workers, replicas=0))
    check('replicas 0', g.status == 400 and 'replicas' in g.error, (g.status, getattr(g, 'error', '')))
    g = Graph(hub, ids['hub'], body=body([4], workers, replicas='two'))
    check('replicas text', g.status == 400 and 'replicas' in g.error, (g.status, getattr(g, 'error', '')))
    before = blobs(a) | blobs(b)
    g = run([12, 0, 0, 0, 0, 0, 9], {'workers': [a.place, b.place]}, replicas=3)
    check('three status', g.end.get('status') == 0, g.lines[-3:])
    check('three sums', sums(g) == first(12, 9), sums(g))
    made = (blobs(a) | blobs(b)) - before
    check('three made', len(made) == 12, len(made))
    check('three on every daemon', made <= blobs(hub) and made <= blobs(a) and made <= blobs(b),
          (len(made & blobs(hub)), len(made & blobs(a)), len(made & blobs(b))))
    check('three quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# a host is killed when its results count: nothing is lost
def t_killed():
    before = blobs(hub)
    g = Graph(hub, ids['hub'], body=body([16, 4000, 0, 0, 0, 0, 2], workers))
    t = threading.Thread(target=g.all)
    t.start()
    ok = wait_for(lambda: len(blobs(hub) - before) == 16, 10)
    check('killed: the copies are there before the reader reads', ok, len(blobs(hub) - before))
    kill_daemon(a, r'workers\[0\]')
    t.join(60)
    check('killed status', not t.is_alive() and g.end.get('status') == 0, g.lines[-3:])
    check('killed sums', sums(g) == first(16, 2), sums(g))
    check('killed: a had rows', any(p == 0 for r, p in rendered(g)), rendered(g))
    a.start()
    check('killed quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# with one copy the same loses the objects of that host
def t_one_copy():
    before = blobs(a) | blobs(b)
    g = Graph(hub, ids['hub'], body=body([16, 4000, 0, 0, 0, 0, 3], workers, replicas=1))
    t = threading.Thread(target=g.all)
    t.start()
    ok = wait_for(lambda: len((blobs(a) | blobs(b)) - before) == 16, 10)
    check('one copy: all rows made', ok, len((blobs(a) | blobs(b)) - before))
    time.sleep(0.3)
    check('one copy: none on the hub', not ((blobs(a) | blobs(b)) - before) & blobs(hub))
    kill_daemon(a, r'workers\[0\]')
    t.join(60)
    said = json.dumps(g.lines)
    check('one copy: a had rows', any(p == 0 for r, p in rendered(g)), rendered(g))
    check('one copy: the graph fails', not t.is_alive() and g.end.get('status') != 0
          and 'no daemon of the graph has the object' in said, g.lines[-3:])
    a.start()
    check('one copy quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# a host is killed before another daemon has its objects: its
# values are done again, and every result comes once
def t_again():
    tap = Tap(a, hold=True)
    before = blobs(a)
    g = Graph(hub, ids['hub'], body=body([24, 0, 0, 0, 0, 0, 4], {'workers': [tap.place, b.place], 'reader': c.place}))
    t = threading.Thread(target=g.all)
    t.start()
    ok = wait_for(lambda: len(blobs(a) - before) > 0 and len(tap.objects()) > 0, 10)
    check('again: a made objects that nobody could copy', ok, (len(blobs(a) - before), len(tap.objects())))
    time.sleep(0.7)
    held = len(blobs(a) - before)
    kill_daemon(a, r'workers\[0\]')
    tap.close()
    t.join(60)
    check('again status', not t.is_alive() and g.end.get('status') == 0, g.lines[-3:])
    check('again sums', sums(g) == first(24, 4), sums(g))
    by = rendered(g)
    at_a, at_b = {r for r, p in by if p == 0}, {r for r, p in by if p == 1}
    check('again: every row of the lost host was done again', len(at_a) > 0 and at_a <= at_b and at_b == set(range(24)), (at_a, at_b))
    lost = [l for l in g.lines if l.get('host') == 'workers[0]' and 'lost' in l]
    check('again: its values moved', lost and lost[0].get('moved', 0) >= held > 0, (lost[:1], held))
    a.start()
    check('again quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# the daemon that reads asks the one that has the object first:
# b, which stands before a in the list of c, hears nothing
def t_first():
    tap = Tap(b)
    g = run([0, 0, 0, 8, 0, 0, 6], {'workers': [tap.place], 'maker': a.place, 'users': [c.place]})
    uses = sorted((int(v), int(p), int(h)) for v, p, h in re.findall(r'use (\d+) (\d+) (\d+)', text(g, 'err')))
    check('first status', g.end.get('status') == 0 and 'used 8' in text(g, 'out'), g.lines[-3:])
    check('first: c fetched them', uses == [(v, 0, 0) for v in range(8)], uses)
    check('first: nobody asked b', tap.objects() == [], len(tap.objects()))
    tap.close()
    check('first quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# an object that a part of the hub makes has its copy on another
# daemon, which the hub asks to take it
def t_here():
    before = blobs(hub) | blobs(a)
    g = run([24, 0, 40, 0, 0, 0, 10], {'workers': ['here', a.place]})
    check('here status', g.end.get('status') == 0, g.lines[-3:])
    check('here sums', sums(g) == first(24, 10), sums(g))
    by = rendered(g)
    check('here: both hosts had rows', {p for r, p in by} == {0, 1}, by)
    made = (blobs(hub) | blobs(a)) - before
    # (the rows that the hub made before the other daemon was ready have
    # the one copy, and the answer says so)
    check('here: on both daemons', len(made) == 24 and made <= blobs(hub) and len(made & blobs(a)) >= 20,
          (len(made), len(made & blobs(hub)), len(made & blobs(a))))
    if len(made & blobs(a)) < 24:
        check('here: fewer copies are said', any('unprotected' in l for l in g.lines), g.lines[:8])
    check('here quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# a tree that a host of a group passes on without having it: the hub
# takes its copy, with the blobs that it reaches, from the daemon that
# has it
def t_trees():
    before, trees = blobs(a), blobs(a, '.tree')
    g = run([0, 0, 0, 0, 0, 0, 11, 6], {'maker': a.place, 'users': [b.place], 'reader': c.place})
    check('trees status', g.end.get('status') == 0, g.lines[-3:])
    got = {int(v): float(x) for v, x in re.findall(r'pack (\d+) (\S+)', text(g, 'out'))}
    check('trees sums', got == {v: float(v + 6 * sum(v * 4096 + i + 11 for i in range(4096))) for v in range(6)}, got)
    made, dirs = blobs(a) - before, blobs(a, '.tree') - trees
    check('trees made', (len(made), len(dirs)) == (12, 6), (len(made), len(dirs)))
    check('trees: the hub has them, with their blobs', dirs <= blobs(hub, '.tree') and made <= blobs(hub),
          (len(dirs & blobs(hub, '.tree')), len(made & blobs(hub))))
    check('trees: the host that passed them on has none', not (dirs & blobs(b, '.tree')) and not (made & blobs(b)))
    check('trees quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# work near the data: the host of the group whose daemon has the
# object gets the value
def t_near():
    g = run([0, 0, 0, 40, 10, 0, 5], {'maker': a.place, 'users': [a.place, b.place]})
    uses = [(int(v), int(p), int(h)) for v, p, h in re.findall(r'use (\d+) (\d+) (\d+)', text(g, 'err'))]
    check('near status', g.end.get('status') == 0 and 'used 40' in text(g, 'out'), g.lines[-3:])
    check('near: each value once', sorted(v for v, p, h in uses) == list(range(40)), uses)
    here = [u for u in uses if u[1] == 0]
    check('near: the host that has them got them', len(here) >= 32 and all(h == 1 for v, p, h in here), (len(here), uses))
    check('near quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# memo on a group: the hub keeps the calls
def t_memo():
    g = run([0, 0, 0, 0, 0, 12], workers)
    check('memo first status', g.end.get('status') == 0, g.lines[-3:])
    check('memo first shaded', shaded(g) == list(range(12)), shaded(g))
    check('memo first sums', sums(g) == third(12), sums(g))
    check('memo first counts', g.end.get('memo') == [{'node': 'shade', 'hits': 0, 'misses': 12}], g.end)
    check('memo first records', (records(hub), records(a), records(b)) == (12, 0, 0), (records(hub), records(a), records(b)))
    # the second run, with the reader on another daemon: no host runs it
    g = run([0, 0, 0, 0, 0, 12], {'workers': [a.place, b.place], 'reader': b.place})
    check('memo second status', g.end.get('status') == 0, g.lines[-3:])
    check('memo second runs none', shaded(g) == [], shaded(g))
    check('memo second sums', sums(g) == third(12), sums(g))
    check('memo second counts', g.end.get('memo') == [{'node': 'shade', 'hits': 12, 'misses': 0}], g.end)
    # more rows: only the new ones
    g = run([0, 0, 0, 0, 0, 15], workers)
    check('memo more status', g.end.get('status') == 0, g.lines[-3:])
    check('memo more shaded', shaded(g) == [12, 13, 14], shaded(g))
    check('memo more sums', sums(g) == third(15), sums(g))
    check('memo more counts', g.end.get('memo') == [{'node': 'shade', 'hits': 12, 'misses': 3}], g.end)
    check('memo quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# a standby follows the copies and the lookups
def t_follow():
    k = Kept([12, 0, 0, 0, 0, 18, 7], {'workers': [a.place, b.place]}, [c.place]).all()
    check('follow status', k.end.get('status') == 0, k.lines[-3:])
    told = [l['standby'] for l in k.lines if 'standby' in l]
    check('follow: the standby followed to the end', told == [c.place['url']], told)
    check('follow sums', sums(k) == both(first(12, 7), third(18)), sums(k))
    check('follow shaded', shaded(k) == [15, 16, 17], shaded(k))
    check('follow quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# the hub is killed while a group makes objects: the standby goes
# on, and every row has its sum once
def t_takeover():
    k = Kept([40, 0, 100, 0, 0, 0, 8], {'workers': [a.place, b.place]}, [c.place])
    check('takeover: a standby', k.until(lambda l: l.get('standby')), k.lines[-3:])
    seen = lambda: len(re.findall(r'sum \d+', ''.join(l.get('out', '') for l in k.lines)))
    k.until(lambda l: seen() >= 8)
    kill_daemon(hub, r'here', r'users')
    k.all()
    check('takeover status', k.end.get('status') == 0 and k.moves > 0, k.lines[-3:])
    check('takeover: the standby took it', any(l.get('takeover') for l in k.lines), k.lines[-6:])
    check('takeover sums', sums(k) == first(40, 8), sums(k))
    hub.start()
    ids['hub'] = hub.load(graph)
    check('takeover quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# the same, and the daemons of the group hear of the daemon that took the
# graph over only after a while: the reader, which starts again there at
# once, asks for the objects of before, and the new hub waits until the
# daemons that have them have taken their parts, and with them the link
def t_takeover_late():
    ta, tb = Tap(a), Tap(b)
    k = Kept([24, 0, 100, 0, 0, 0, 9], {'workers': [ta.place, tb.place]}, [c.place])
    check('takeover late: a standby', k.until(lambda l: l.get('standby')), k.lines[-3:])
    seen = lambda: len(re.findall(r'sum \d+', ''.join(l.get('out', '') for l in k.lines)))
    k.until(lambda l: seen() >= 8)
    ta.late = tb.late = 1.5
    kill_daemon(hub, r'here', r'users')
    k.all()
    ta.late = tb.late = 0
    check('takeover late status', k.end.get('status') == 0 and k.moves > 0, k.lines[-3:])
    check('takeover late sums', sums(k) == first(24, 9), sums(k))
    ta.close()
    tb.close()
    hub.start()
    ids['hub'] = hub.load(graph)
    check('takeover late quiet', quiet(), (parts(), [d.runs() for d in everyone]))


# ONLY=NAME,NAME runs these alone (copies, three, killed, one_copy, again,
# first, here, trees, near, memo, follow, takeover, takeover_late)
only = [x for x in os.environ.get('ONLY', '').split(',') if x]
try:
    for d in everyone:
        ids[d.name] = d.load(graph)
    for t in (t_copies, t_three, t_killed, t_one_copy, t_again, t_first, t_here, t_trees, t_near, t_memo, t_follow, t_takeover, t_takeover_late):
        if not only or t.__name__[2:] in only:
            t()
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('objects of a graph when hosts are lost', everyone)
