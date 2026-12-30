#!/usr/bin/env python3
"""Tests of graphs whose nodes run on groups of hosts (lib/tests/group_test.al),
while hosts of the groups are killed, stopped, unreachable and back again:
every value is worked on, and every result comes once.  The same for the
copies that spawn starts on a group (dfvm/daemon/tests/spawns.al).

  python3 move_check.py DFVMD DFVM_AS GROUP_TEST.dfasm PROG.dfasm PORT SPAWNS.dfasm

The environment variable CHANCE is how long the random part takes (20),
and SEED what it starts from."""
from daemons import *

a = Daemon('a', port, '--silence', '3', '--wait', '4', '--runs', '64')
b = Daemon('b', port + 1, '--silence', '3', '--runs', '64')
c = Daemon('c', port + 2, '--silence', '3', '--runs', '64')
moving = a.load(graph)

def right(n):
    return '%d\n%d\n0\n0\n' % (n, sum(v % 4 for v in range(n)))

class Moving(Graph):
    """the graph on the hosts of two groups; see group_test.al for args"""
    def __init__(self, workers='here', more='here', args=(100,), seconds=30):
        super().__init__(a, moving, {'workers': workers, 'more': more}, [str(x) for x in args], seconds)

    def until(self, f):
        """read lines until f is true for one: that line, or None"""
        while (l := self.next()):
            if f(l):
                return l

    def lost(self, host=None):
        return [l for l in self.lines if 'lost' in l and host in (None, l['host'])]

    def ready(self, host):
        return sum(1 for l in self.lines if l.get('ready') and l['host'] == host)

def quiet(what):
    """nothing is left of a graph"""
    check(what + ': no part is left', wait_for(lambda: not parts(), 8), parts())
    for d in (a, b, c):
        if d.p.poll() is None:
            check(what + ': no run is left on ' + d.name, wait_for(lambda: not d.runs(), 8), d.runs())

try:
    # --- nothing is lost ---
    for hosts in (('here', 'here'), (['here'], ['here']), (['here'] * 3, ['here'] * 2),
                  ([b.place], [c.place]), ([b.place, 'here', b.place, c.place], ['here', c.place])):
        for args in ((100,), (0,), (1, 1, 1), (300, 1, 1), (300, 3, 5), (40, 2, 3, 5), (50, 4, 2, 0, 20000)):
            g = Moving(*hosts, args).all()
            check('moving', g.out == right(args[0]) and g.end.get('status') == 0, (hosts, args, g.lines[1:]))
            check('moving: nothing is lost', not g.lost(), g.lost())
    g = Graph(a, moving).all()
    check('without hosts', g.out == right(100), g.lines)
    check('names of the hosts', {l['host'] for l in g.lines if 'ready' in l} == {'here', 'workers[0]', 'more[0]'}, g.lines)
    # both nodes of the group have a part of their work
    g = Moving(['here'] * 2, args=(200, 2, 2, 2, 0, 9, 7)).all()
    check('copies count within a host', g.out.splitlines()[0] in ('0', '1') and g.out.splitlines()[1] in ('0', '1'), g.out)
    g = Moving([c.place, 'here', b.place], args=(40, 1, 1, 5, 0, 9, 7)).all()
    check('the number of a host', int(g.out.splitlines()[1]) == int([l['host'] for l in g.lines if 'out' in l][0][8:-1]), g.lines)
    g = Moving([b.place, c.place], args=(400, 2, 2, 2)).all()
    check('both hosts work', g.out == right(400) and g.ready('workers[0]') == g.ready('workers[1]') == 1, g.lines)

    # copies that finish early: 2 hosts, 2 copies, 10 numbers each.  The
    # graph starts when one host of the group is ready, and a host that is
    # not ready yet when the other has finished early gets no work (DAEMON.md,
    # "Groups of hosts"): 100 ms a number leaves it a second to come.  Each
    # copy that finishes prints the number of its host (11), so the count
    # is checked against the copies that did their 10 numbers.
    g = Moving(['here', b.place], args=(1000, 4, 2, 100, 0, 11, 0, 10)).all()
    places = ''.join(l['out'] for l in g.lines if 'out' in l and l['host'].startswith('workers[')).split()
    total = ''.join(l['out'] for l in g.lines if 'out' in l and l['host'] == 'here').splitlines()
    check('hosts that finish early', g.end.get('status') == 0 and total[:1] == [str(10 * len(places))] and total[2:] == ['0', '0']
          and sorted(places) in (['0', '0'], ['1', '1'], ['0', '0', '1', '1']), (g.out, g.lines[1:]))
    if sorted(places) != ['0', '0', '1', '1']:
        print('  (hosts that finish early: one host was not ready in time: %s)' % places)

    # --- requests that are wrong ---
    for hosts, text in (({'here': ['here']}, 'a host is'), ({'workers': []}, 'list of places is empty: workers'),
                        ({'workers': ['here', 3]}, 'a host is'), ({'workers': ['here', 'nowhere']}, 'a host is'),
                        ({'workers': [['here']]}, 'a host is'), ({'workers': ['here'] * 40}, 'more than 32'),
                        ({'others': ['here']}, 'no node of the graph'), ({'workers': {}}, 'a host is'),
                        ({'workers': [{'url': 'http://here:1', 'token': 'x'}]}, 'not an address')):
        g = Graph(a, moving, hosts)
        check('wrong places', g.status == 400 and text in g.error, (hosts, g.status, getattr(g, 'error', g.lines)))
    g = Graph(a, a.load(plain), {'workers': ['here']})
    check('a program without a graph', g.status == 400, g.status)

    # --- a program that fails stops the graph, as ever ---
    for how, text in ((1, 'ended with status 3'), (2, 'ended by signal 1'), (4, 'this number is not wanted'), (5, 'ended with status 0'),
                      (7, 'may send only while'), (8, 'may send only while')):
        g = Moving(['here', b.place], args=(60, 2, 2, 1, 0, how, 20)).all()
        check('a program that fails', text in g.end.get('error', '') + g.err and 'error' in g.end and g.end['host'].startswith('workers['),
              (how, g.lines[1:]))
        check('a program that fails is not a lost host', not g.lost(), g.lost())
    g = Moving(['here', b.place], args=(60, 2, 2, 1, 0, 6, 20)).all()
    check('a line of a worker', g.out.count('a line of a worker\n') == 1 and g.end.get('status') == 0, g.out)
    g = Moving(args=(60, 2, 2, 1, 0, 3, 20), seconds=2).all()
    check('the time limit', g.end.get('reason') == 'time', g.end)
    quiet('after programs that fail')

    # --- processes that are killed ---
    for host in ('workers', 'more'):
        g = Moving(['here'] * 2, ['here'] * 2, (600, 3, 2, 10))
        g.until(lambda l: l.get('started'))
        time.sleep(0.5)
        kill(processes(host)[0])
        l = g.until(lambda l: 'lost' in l)
        check('a killed process', l and l['lost'] == 'ended by signal 9' and l['host'].startswith(host + '[') and l['moved'] >= 0, g.lines[1:])
        g.until(lambda x: x.get('ready') and x['host'] == l['host'])
        g.all()
        check('work of a killed process', g.out == right(600) and g.end.get('status') == 0, (g.out, g.lines[1:]))
        check('it comes back', g.ready(l['host']) == 2, g.lines[1:])
    # a process that is asked to end
    g = Moving(['here'] * 2, args=(300, 3, 2, 10))
    g.until(lambda l: l.get('started'))
    time.sleep(0.3)
    kill(processes('workers')[0], signal.SIGTERM)
    g.all()
    check('a process that is asked to end', g.out == right(300) and g.lost()[0]['lost'] == 'ended by signal 15', g.lines[1:])
    # the part that has no group
    g = Moving(args=(600, 3, 2, 10))
    g.until(lambda l: l.get('started'))
    kill(processes('here')[0])
    g.all()
    check('a killed process outside a group', g.end.get('error') == 'ended by signal 9' and g.end['host'] == 'here', g.lines[1:])
    quiet('after killed processes')

    # a number that kills every host
    t = time.time()
    g = Moving(['here'] * 3, args=(100, 2, 1, 0, 0, 10, 30)).all()
    check('a value that kills its hosts', 'one value was on 5 hosts' in g.end.get('error', ''), g.lines[1:])
    check('a value that kills its hosts: how often', len(g.lost()) == 5 and time.time() - t < 10, (len(g.lost()), time.time() - t))

    # --- daemons that go away ---
    g = Moving([b.place, c.place, 'here'], [b.place, c.place], (1200, 4, 2, 10))
    g.until(lambda l: l.get('started'))
    time.sleep(1)
    b.stop(signal.SIGKILL)
    l = g.until(lambda l: 'lost' in l)
    check('a killed daemon', l and b.place['url'] in l['lost'], g.lines[1:])
    g.until(lambda l: 'lost' in l and 'cannot connect' in l['lost'])
    b.start()
    l = g.until(lambda l: l.get('ready'))
    check('a daemon that comes back', l and l['host'] in ('workers[0]', 'more[0]'), g.lines[1:])
    g.all()
    check('work of a killed daemon', g.out == right(1200) and g.end.get('status') == 0, (g.out, g.lines[1:]))
    quiet('after a killed daemon')

    # one that is silent
    g = Moving([b.place, 'here'], args=(900, 2, 2, 20))
    g.until(lambda l: l.get('started'))
    time.sleep(0.5)
    b.p.send_signal(signal.SIGSTOP)
    t = time.time()
    l = g.until(lambda l: 'lost' in l)
    check('a silent daemon', l and 'no sign of life' in l['lost'] and time.time() - t < 6, (time.time() - t, g.lines[1:]))
    b.p.send_signal(signal.SIGCONT)
    l = g.until(lambda l: l.get('ready'))
    check('a silent daemon comes back', l and l['host'] == 'workers[0]', g.lines[1:])
    g.all()
    check('work of a silent daemon', g.out == right(900), (g.out, g.lines[1:]))
    quiet('after a silent daemon')

    # all hosts of a group: the graph waits for one
    g = Moving([b.place], args=(300, 4, 2, 10))
    g.until(lambda l: l.get('started'))
    time.sleep(0.3)
    b.stop(signal.SIGKILL)
    g.until(lambda l: 'lost' in l)
    b.start()
    g.all()
    check('the only host of a group is back', g.out == right(300) and g.ready('workers[0]') == 2, g.lines[1:])
    g = Moving([b.place], args=(300, 4, 2, 10))
    g.until(lambda l: l.get('started'))
    b.stop(signal.SIGKILL)
    t = time.time()
    g.all()
    check('no host of a group is left', 'no host of this group is left: cannot connect' in g.end.get('error', '') and g.end['host'] == 'workers'
          and 3 < time.time() - t < 8, (time.time() - t, g.lines[1:]))
    quiet('no host of a group is left')

    # --- hosts that are not there at the start ---
    # The graph starts when one host of each group is ready: it does not
    # wait to hear that the other one cannot be reached.  The line that
    # says so mostly comes first on one machine, where the connection is
    # refused at once, but it may come after 'started' as well (a refusal
    # that is late on a busy machine; a machine that does not answer).
    g = Moving([b.place, 'here'], args=(200, 2, 1, 20))
    l = g.until(lambda l: g.lost('workers[0]') and any(x.get('started') for x in g.lines))
    check('a host that is not there at first', l, g.lines[1:])
    b.start()
    g.all()
    check('it is there later', g.out == right(200) and g.ready('workers[0]') == 1, g.lines[1:])
    wrong = dict(c.place, token='x' * 32)
    g = Moving([wrong, 'here']).all()
    check('a host with another token', g.out == right(100) and 'another token' in g.lost()[0]['lost'] and len(g.lost()) == 1, g.lines[1:])
    g = Moving([wrong, wrong]).all()
    check('only hosts with another token', 'no host of this group is left' in g.end.get('error', '') and 'another token' in g.end['error'], g.lines[1:])

    # --- the client goes away while a host is lost ---
    g = Moving([b.place, 'here'], args=(5000, 2, 2, 20))
    g.until(lambda l: l.get('started'))
    b.stop(signal.SIGKILL)
    g.until(lambda l: 'lost' in l)
    g.s.shutdown(socket.SHUT_RDWR)
    g.s.close()
    g.f.close()
    check('the client goes away', wait_for(lambda: not a.runs() and not parts(), 8), (a.runs(), parts()))
    b.start()

    # --- pages ---
    class Worker(Page):
        """play a host of the group workers"""
        def __init__(self, g, key, copies=2):
            super().__init__(a, key)
            self.edges, self.copies = len(g.lines[0]['graph']['edges']), copies
            self.ready(g, (copies,) + (0,) * (self.edges - 1))
            self.id, self.done = 0, 0

        def result(self, v, id):
            out = b''
            n = 1 + v % 4
            for j in range(v % 4):
                out += struct.pack('<qqqq', 1 if j < v % 3 else 2, 16, v, j)
            return frame('V', 0, n, struct.pack('<q', id) + out + struct.pack('<qq', 3, v))

        def work(self, most=0, pause=0):
            """work on values until the end, or until most of them are done"""
            for kind, edge, cnt, data in self.frames():
                if kind == 'D':
                    for v in struct.unpack('<%dq' % cnt, data):
                        if most and self.done == most:
                            return
                        time.sleep(pause)
                        self.send(self.result(v, self.id))
                        self.id += 1
                        self.done += 1
                if kind == 'E':
                    for e in (1, 2, 3):
                        self.send(frame('E', e))
                    self.send(frame('Z'))

    g = Moving(['join', 'join', 'here'], args=(400, 4, 2, 2))
    keys = g.join['workers']
    check('a key for each place', isinstance(keys, list) and len(set(keys)) == 2 and list(g.join) == ['workers'], g.join)
    p = Worker(g, keys[0])
    check('a page joins', p.status == 101 and p.about['host'] == 'workers[0]' and p.about['group'] is True, p.about)
    check('its key is taken', a.ask('GET', '/v1/graphs/' + keys[0], token='')[0] == 409)
    p.work(30)
    p.send(struct.pack('>H', 3001), 8)
    l = g.until(lambda l: 'lost' in l)
    list(p.frames())
    check('a page may come again', p.bye == (4001, 'the page went away'), p.bye)
    check('a page goes away', l and l['host'] == 'workers[0]' and l['lost'] == 'the page went away', g.lines[1:])
    check('its key is good again', wait_for(lambda: a.ask('GET', '/v1/graphs/' + keys[0], token='')[0] == 200))
    p = Worker(g, keys[0])
    p.work()
    g.all()
    check('pages and processes', g.out == right(400) and p.done > 0 and p.bye and p.bye[0] == 1000, (g.out, p.bye, p.done, g.lines[1:]))
    check('its key is over', a.ask('GET', '/v1/graphs/' + keys[0], token='')[0] == 404)

    # only pages: the graph waits for the first one
    g = Moving(['join'], args=(50, 4))
    time.sleep(1)
    check('waits for a page', a.runs() and not any('started' in l for l in g.lines))
    p = Worker(g, g.join['workers'][0])
    p.work()
    g.all()
    check('a page alone', g.out == right(50), g.lines[1:])
    # a page that says nothing any more (it does not answer a ping)
    g = Moving(['join', 'here'], args=(400, 4, 2, 10))
    p = Worker(g, g.join['workers'][0])
    l = g.until(lambda l: 'lost' in l)
    check('a silent page', l and l['lost'] == 'no sign of life from the page', g.lines[1:])
    list(p.frames())
    check('the connection of a silent page ends', p.bye is None, p.bye)
    g.all()
    check('work of a silent page', g.out == right(400), (g.out, g.lines[1:]))

    # what a page may not send
    first = lambda p: next((struct.unpack('<%dq' % n, d) for k, e, n, d in p.frames() if k == 'D'), ())
    bad = {
        'a value that it does not have': lambda p, v: p.result(v, 77),
        'a value of the past': lambda p, v: p.result(v, 0) + p.result(v, 0),
        'results on an edge that it does not write': lambda p, v: frame('V', 0, 1, struct.pack('<qqq', 0, 0, 5)),
        'results on no edge': lambda p, v: frame('V', 0, 1, struct.pack('<qqq', 0, 99, 5)),
        'results on an edge below zero': lambda p, v: frame('V', 0, 1, struct.pack('<qqq', 0, -1, 5)),
        'fewer results than it says': lambda p, v: frame('V', 0, 3, struct.pack('<qqq', 0, 3, 5)),
        'more results than it says': lambda p, v: frame('V', 0, 0, struct.pack('<qqq', 0, 3, 5)),
        'a message that is too long': lambda p, v: frame('V', 0, 1, struct.pack('<qqq', 0, 1, 1 << 30)),
        'a message of -1 bytes': lambda p, v: frame('V', 0, 1, struct.pack('<qqq', 0, 1, -1)),
        'no number': lambda p, v: frame('V', 0, 0, b''),
        'the work on another edge': lambda p, v: frame('V', 1, 0, struct.pack('<q', 0)),
        'the work on no edge': lambda p, v: frame('V', 88, 0, struct.pack('<q', 0)),
        'values of their own': lambda p, v: frame('D', 3, 1, struct.pack('<q', 5)),
        'room for more': lambda p, v: frame('C', 0, 1),
        'values that come back': lambda p, v: frame('B', 0, 1, struct.pack('<q', 5)),
        'the end too early': lambda p, v: frame('Z'),
    }
    for what, f in bad.items():
        g = Moving(['join', 'here'], args=(400, 4, 2, 10))
        p = Worker(g, g.join['workers'][0])
        v = first(p)
        p.send(f(p, v[0]))
        g.all()
        check('a page sends ' + what, 'does not fit the graph' in g.end.get('error', '') and g.end['host'] == 'workers[0]', g.lines[1:])
    quiet('after pages')

    # --- spawn on a group: the copies of a host that is lost start again ---
    spawning = a.load(os.path.abspath(sys.argv[6]))
    class Spawning(Moving):
        """the graph of spawns.al, with the group workers on places"""
        def __init__(self, places, args):
            Graph.__init__(self, a, spawning, {'workers': places}, [str(x) for x in args], 60)
    def spawns(n):
        T = 10 ** 15
        square = sum(x * v for v in range(n) for x in range(v % 5 + 1))
        return sorted([T + square, 2 * T + square,
                       3 * T + sum(v for v in range(n) if v % 2 == 0),
                       4 * T + sum(v * v + v for v in range(n) if v % 2 == 1),
                       5 * T + sum(x + 1 for v in range(n) for x in range(v % 3 + 1)),
                       6 * T + sum(x + 1 for v in range(n) for x in range(v % 4))])
    def spawned(g):
        return sorted(int(x) for x in g.out.split()) if g.out.replace('\n', '').isdigit() else g.out
    for host in ('workers', 'left'):
        g = Spawning(['here', 'here', b.place], (1500, 4, 2, 4))
        g.until(lambda l: l.get('started'))
        time.sleep(0.5)
        kill(processes(host)[0])
        if host == 'workers':
            l = g.until(lambda l: 'lost' in l)
            check('spawn: a killed process', l and l['lost'] == 'ended by signal 9' and l['host'].startswith('workers['), g.lines[1:])
            g.all()
            check('spawn: work of a killed process', spawned(g) == spawns(1500) and g.end.get('status') == 0, (g.out, g.lines[1:]))
            check('spawn: it comes back', g.ready(l['host']) == 2, g.lines[1:])
        else:
            # outside a group the graph ends, as for any node
            g.all()
            check('spawn: a killed process outside a group', g.end.get('error') == 'ended by signal 9', g.lines[1:])
    # A daemon that is killed: the values of its host go to the others.
    # At some moments the host has none (it has answered all that it had,
    # and the next are on their way to it: two times in ten on a machine
    # with two processors), and then there is nothing to move.  The step
    # is done again then, up to five times, until values moved; the work
    # must be right every time.
    tries = []
    for _ in range(5):
        g = Spawning([b.place, c.place, 'here'], (1500, 8, 3, 2))
        g.until(lambda l: l.get('started'))
        time.sleep(0.7)
        b.stop(signal.SIGKILL)
        l = g.until(lambda l: 'lost' in l)
        b.start()
        g.all()
        tries.append((l, g))
        if not (l and b.place['url'] in l['lost'] and l['moved'] == 0):
            break
        wait_for(lambda: not parts() and not any(d.runs() for d in (a, b, c)), 8)
    check('spawn: a killed daemon', l and b.place['url'] in l['lost'] and l['moved'] > 0, (len(tries), g.lines[1:]))
    check('spawn: work of a killed daemon', all(spawned(g) == spawns(1500) and g.end.get('status') == 0 for _, g in tries),
          [(g.out, g.lines[1:]) for _, g in tries if spawned(g) != spawns(1500) or g.end.get('status') != 0][:1])
    quiet('after spawn on a group')

    # --- by chance ---
    seed = int(os.environ.get('SEED', time.time()))
    rnd = random.Random(seed)
    print('seed', seed)
    Moving([b.place, c.place, 'here'], [b.place, 'here'], (200, 3, 2, 1)).all()
    quiet('before the graphs by chance')
    before = descriptors(a.p.pid), memory(a.p.pid)
    end, runs, losses, moved = time.time() + float(os.environ.get('CHANCE', 20)), 0, 0, 0
    while time.time() < end and len(fails) < 5:
        places = [['here', b.place, c.place][rnd.randrange(3)] for _ in range(rnd.randrange(1, 6))]
        others = [['here', b.place, c.place][rnd.randrange(3)] for _ in range(rnd.randrange(1, 4))]
        args = (rnd.choice((20, 100, 500, 2000)), rnd.choice((1, 2, 5, 50)), rnd.choice((1, 2, 4)), rnd.choice((0, 0, 1, 5)), rnd.choice((0, 0, 5, 3000)))
        spawn = rnd.random() < 0.3
        if spawn:
            # spawn on a group, whose copies wait 0 to 2 ms
            args = args[:3] + (rnd.choice((0, 1, 2)),)
            g = Spawning(places, args)
        else:
            g = Moving(places, others, args, 60)
        stop = threading.Event()
        def harm(rnd=random.Random(rnd.random())):
            while not stop.wait(rnd.random() * 0.8):
                if rnd.random() < 0.7:
                    ps = processes('workers') + processes('more')
                    if ps:
                        kill(rnd.choice(ps))
                else:
                    d = rnd.choice((b, c))
                    d.stop(signal.SIGKILL)
                    if stop.wait(rnd.random()):
                        d.start()
                        return
                    d.start()
        t = threading.Thread(target=harm)
        t.start()
        g.all()
        stop.set()
        t.join()
        # a value that was lost five times is a fair end here
        good = (spawned(g) == spawns(args[0]) if spawn else g.out == right(args[0])) and g.end.get('status') == 0
        often = 'one value was on 5 hosts' in g.end.get('error', '') or 'no host of this group is left' in g.end.get('error', '')
        check('by chance', good or often, (places, others, args, g.out, g.lines[-8:]))
        runs, losses, moved = runs + good, losses + len(g.lost()), moved + sum(l['moved'] for l in g.lost())
    print(f'by chance: {runs} graphs were done, {losses} times a host was lost, {moved} values moved')
    check('by chance: graphs were done', runs > 0 and (moved > 0 or losses < 20))
    quiet('by chance')
    after = descriptors(a.p.pid), memory(a.p.pid)
    check('descriptors', after[0] <= before[0] + 2, (before, after))
    check('memory', after[1] < before[1] + 30000, (before, after))
finally:
    finish('groups of hosts', [a, b, c])
