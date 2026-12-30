#!/usr/bin/env python3
"""Check daemons on an overlay network (net.al) with its control plane
(dfvm/control/control.al):

  python3 overlay_check.py DFVMD DFVM_AS GRAPH.dfasm GROUP.dfasm PORT DFVM_CONTROL

A root, a control plane on PORT + 3 whose certificates live 30 seconds,
and three daemons on PORT to PORT + 2 that join with invites: laptop (a
hub and admin of the group lab), gpu1 (a worker of gpu and lab) and gpu2
(a worker of gpu); a relay on PORT + 4, and gpu3 on PORT + 5, a worker
of gpu that gives the map no address (--hidden) and is reached through
the relay.  Graphs run between them with no token; the policy, a local
policy, the deny list and the removal of a node take effect; the
certificates are renewed before they end; a node joins with the approval
of an admin; what is not right is refused; the nodes find the control
plane again after it was away.
"""
import json, os, re, struct, subprocess, sys, threading, time, traceback

from daemons import *

control = os.path.abspath(sys.argv[6])
cport = port + 3
ctl = os.path.join(work, 'ctl')
log = open(os.path.join(work, 'log'), 'a+')


def node(name, port, *options):
    """a daemon of the network, with a store of its own"""
    return Daemon(name, port, *options, '--store', os.path.join(work, name + '-store'))


def serve():
    return subprocess.Popen([control, 'serve', '--dir', ctl, '--port', str(cport), '--life', '30'], stderr=log, stdin=subprocess.DEVNULL)


def policy(text):
    """the policy of the network from now on"""
    with open(os.path.join(work, 'policy'), 'w') as f:
        f.write(text)
    st, out = admin('policy', os.path.join(work, 'policy'))
    time.sleep(1)
    return st == 0


def text_of(g, key):
    """what the hosts wrote, each host's bytes together"""
    by = {}
    for l in g.lines:
        if key in l:
            by[l.get('host', '')] = by.get(l.get('host', ''), '') + l[key]
    return '\n'.join(by.values())


def error_of(data):
    try:
        return json.loads(data).get('error', '')
    except ValueError:
        return repr(data[:80])


def admin(*words):
    r = subprocess.run([control, *words, '--dir', ctl], capture_output=True, text=True, timeout=30)
    return r.returncode, r.stdout


def join(name, roles, groups, more=()):
    st, code = admin('invite', name, roles, groups)
    r = subprocess.run([dfvmd, 'join', code.strip(), '--dir', os.path.join(work, name), *more], capture_output=True, text=True, timeout=30)
    return r.returncode, r.stderr


def nodes():
    return {l.split()[0]: l.split() for l in admin('nodes')[1].splitlines() if l.strip()}


def reported(*names):
    """every node has said where it listens"""
    n = nodes()
    return all(x in n and n[x][-1].startswith('127.0.0.1:') for x in names)


subprocess.run([control, 'root', 'init', '--dir', os.path.join(work, 'root'), '--network', 'lab'], capture_output=True, check=True)
subprocess.run([control, 'init', '--dir', ctl, '--network', 'lab'], capture_output=True, check=True)
subprocess.run([control, 'root', 'sign', '--dir', os.path.join(work, 'root'), '--to', ctl], capture_output=True, check=True)
cp = serve()
daemons = []
try:
    check('the control plane listens', wait_for(lambda: os.path.exists(os.path.join(ctl, 'port')), 5))
    for name, roles, groups in (('laptop', 'hub,admin', 'lab'), ('gpu1', 'worker', 'gpu,lab'), ('gpu2', 'worker', 'gpu'),
                                ('relay1', 'relay', '-'), ('gpu3', 'worker', 'gpu')):
        st, err = join(name, roles, groups)
        check(f'join {name}', st == 0 and 'joined the network lab as ' + name in err, err)
    # (each in the list at once, so that it is stopped whatever happens)
    a = node('laptop', port, '--net')
    daemons.append(a)
    b = node('gpu1', port + 1, '--net')
    daemons.append(b)
    c = node('gpu2', port + 2, '--net')
    daemons.append(c)
    rl = Daemon('relay1', port + 4, '--relay')
    daemons.append(rl)
    h = node('gpu3', port + 5, '--net', '--hidden')
    daemons.append(h)
    check('the nodes report to the control plane', wait_for(lambda: reported('laptop', 'gpu1', 'gpu2', 'relay1')
          and nodes().get('gpu3', ['-'])[-1] == '-' and nodes()['gpu3'][1] == 'active', 10), nodes())
    st, out = admin('invite', 'gpu1', 'worker', 'gpu')
    check('an invite for a name that is taken', st == 1 and 'is there' in out, out)
    st, out = admin('invite', 'Bad', 'worker', 'gpu')
    check('an invite for a name that is no name', st == 1 and 'no name' in out, out)
    st, out = admin('invite', 'x1', 'worker,ca', 'gpu')
    check('an invite with the role ca', st == 1 and 'roles' in out, out)

    sq = a.load(graph)
    moving = a.load(plain)

    def right(n):
        return '%d\n%d\n0\n0\n' % (n, sum(v % 4 for v in range(n)))

    def ready_of(wanted):
        """The hosts of the group gpu that get ready for a graph, until all
        of wanted are.  A graph starts when one host of a group is ready
        (DAEMON.md, "Groups of hosts"), and a short one has ended before
        another host has built the program, on a busy machine.  This one
        cannot end, since a copy waits for ever at its last number: it is
        stopped when the hosts have said that they are ready (or ends after
        its 60 seconds)."""
        g = Graph(a, moving, {'workers': 'net:group:gpu'}, ['300', '2', '2', '1', '0', '3', '299'], seconds=60)
        hosts, l = set(), g.lines[-1] if g.lines else None
        while l and not wanted <= hosts:
            l = g.next()
            if l and l.get('ready'):
                hosts.add(l['host'])
        if l:
            a.ask('DELETE', '/v1/runs/%s' % g.lines[0]['run'])
            g.all()
        return wanted <= hosts and wait_for(lambda: not parts(), 10), g.lines[1:]

    # graphs between nodes of the network, without tokens
    g = Graph(a, sq, {'left': 'net:gpu1', 'far': 'net:gpu2'}, ['300']).all()
    check('a graph over two nodes', g.out == want(300) and g.end.get('status') == 0, g.lines[1:])
    g = Graph(a, sq, {'left': 'gpu1'}, ['200']).all()
    check('a name of the map without net:', g.out == want(200) and g.end.get('status') == 0, g.lines[1:])
    g = Graph(a, moving, {'workers': 'net:group:gpu'}, ['300', '2', '2', '1']).all()
    check('a group of the network', g.out == right(300) and g.end.get('status') == 0, g.lines[1:])
    check('two hosts of the group are ready', *ready_of({'workers[0]', 'workers[1]'}))
    g = Graph(a, sq, {'left': b.place}, ['100']).all()
    check('a daemon with its token, as before', g.out == want(100) and g.end.get('status') == 0, g.lines[1:])

    # a node without an address, through the relay
    def relayed(n=300):
        g = Graph(a, sq, {'left': 'net:gpu3'}, [str(n)])
        if g.status != 200:
            g.out, g.end, g.lines = '', {'error': g.error}, [{}, {'error': g.error}]
            return g
        return g.all()
    check('the nodes attach to the relay', wait_for(lambda: relayed(10).out == want(10), 10), relayed(10).lines[1:])
    g = relayed(300)
    check('a graph through the relay', g.out == want(300) and g.end.get('status') == 0, g.lines[1:])
    g = Graph(a, moving, {'workers': 'net:group:gpu'}, ['300', '2', '2', '1']).all()
    check('a group with a node behind the relay', g.out == right(300) and g.end.get('status') == 0, g.lines[1:])
    check('the node behind the relay is ready with the others', *ready_of({'workers[0]', 'workers[1]', 'workers[2]'}))
    # how fast: 2000 messages of 8 KiB, directly and through the relay
    big = ['2000', '64', '2', '1', '0', '0', '1000']
    t0 = time.time()
    g1 = Graph(a, sq, {'left': 'net:gpu1'}, big, 60).all()
    t1 = time.time()
    g2 = Graph(a, sq, {'left': 'net:gpu3'}, big, 60).all()
    t2 = time.time()
    check('much through the relay', g1.out == want(2000) and g2.out == want(2000), (g1.lines[-1:], g2.lines[-1:]))
    print(f'overlay: 2000 messages of 8 KiB directly in {t1 - t0:.2f} s, through the relay in {t2 - t1:.2f} s')
    check('the relay copies, in a process of each session', 'the relay joins a session' in open(os.path.join(work, 'log')).read())
    # without the relay, then with it again
    rl.stop()
    g = relayed(10)
    check('no relay', g.out != want(10) and 'relay' in g.end.get('error', ''), g.lines[1:])
    rl.start()
    check('the relay is back', wait_for(lambda: relayed(10).out == want(10), 45), relayed(10).lines[1:])
    g = Graph(a, sq, {'left': 'net:nobody'})
    check('a node that the map does not have', g.status == 400 and 'has no address for the node' in g.error, (g.status, getattr(g, 'error', '')))
    # a worker is no hub: it cannot start parts on others
    g = Graph(b, b.load(graph), {'left': 'net:gpu2'}, ['10']).all()
    check('a worker may not run on another worker', 'policy of the network does not let' in g.end.get('error', ''), g.lines[1:])

    # the audit log
    # (the nodes send their lines every 5 seconds)
    check('the audit log', wait_for(lambda: 'gpu1: a part of a graph for laptop' in admin('audit', '50')[1], 8)
          and 'join laptop with an invite' in admin('audit', '50')[1], admin('audit', '50')[1][-800:])
    # an admin elsewhere: a node with the role admin, with its certificate
    r = subprocess.run([control, 'nodes', '--as', a.dir], capture_output=True, text=True, timeout=30)
    check('an admin node', r.returncode == 0 and 'gpu1 active worker' in r.stdout, (r.stdout, r.stderr))
    r = subprocess.run([control, 'nodes', '--as', b.dir], capture_output=True, text=True, timeout=30)
    check('a node that is no admin', r.returncode == 1 and 'no role admin' in r.stdout, (r.stdout, r.stderr))
    st, out = admin('status')
    check('the status of the nodes', re.search(r'gpu1 seen \d+ s ago: runs \d+ of 8', out), out)

    # the policy of the network
    with open(os.path.join(work, 'policy'), 'w') as f:
        f.write('run from role:hub group:ops on group:gpu\nstatus from role:hub\n')
    st, out = admin('policy', os.path.join(work, 'policy'))
    check('a new policy', st == 0 and 'is in force' in out, out)
    time.sleep(1)
    g = Graph(a, sq, {'left': 'net:gpu1'}, ['10']).all()
    check('the policy refuses', 'policy of the network does not let' in g.end.get('error', ''), g.lines[1:])
    with open(os.path.join(work, 'policy'), 'w') as f:
        f.write('run from role:hub group:lab on group:gpu\n')
    st, out = admin('policy', os.path.join(work, 'policy'))
    with open(os.path.join(work, 'bad'), 'w') as f:
        f.write('run for everyone\n')
    st2, out2 = admin('policy', os.path.join(work, 'bad'))
    check('a policy that is not right', st2 == 1 and 'not a rule' in out2, out2)
    time.sleep(1)
    g = Graph(a, sq, {'left': 'net:gpu1'}, ['10']).all()
    check('the policy lets it', g.out == want(10), g.lines[1:])

    # a local policy narrows it
    with open(os.path.join(b.dir, 'net', 'policy'), 'w') as f:
        f.write('run from name:somebody\n')
    b.stop()
    b.start()
    check('gpu1 is back', wait_for(lambda: reported('gpu1') and int(nodes()['gpu1'][7]) >= int(time.time()) - 3, 10), nodes())
    g = Graph(a, sq, {'left': 'net:gpu1'}, ['10']).all()
    check('a local policy', 'policy of the network does not let' in g.end.get('error', ''), g.lines[1:])
    g = Graph(a, sq, {'left': 'net:gpu2'}, ['10']).all()
    check('another node without it', g.out == want(10), g.lines[1:])
    os.remove(os.path.join(b.dir, 'net', 'policy'))
    b.stop()
    b.start()
    wait_for(lambda: reported('gpu1') and int(nodes()['gpu1'][7]) >= int(time.time()) - 3, 10)

    # certificates are renewed before they end (30 seconds)
    until = {n: int(nodes()[n][5]) for n in ('laptop', 'gpu1', 'gpu2')}
    check('renewed certificates', wait_for(lambda: all(int(nodes()[n][5]) > until[n] for n in until), 30), (until, nodes()))
    time.sleep(max(0, max(until.values()) - time.time() + 1))
    g = Graph(a, sq, {'left': 'net:gpu1', 'far': 'net:gpu2'}, ['100']).all()
    check('a graph after the first certificates ended', g.out == want(100), g.lines[1:])

    # the control plane is away for a while: every node finds it again
    cp.kill()
    cp.wait()
    time.sleep(2.5)
    back = int(time.time())
    cp = serve()
    def all_back():
        n = nodes()     # (empty while the control plane starts)
        return all(x in n and int(n[x][7]) >= back for x in ('laptop', 'gpu1', 'gpu2'))

    check('the nodes are back', wait_for(all_back, 30), nodes())


    # the deny list
    st, out = admin('deny', 'gpu2')
    check('deny', st == 0 and 'denied' in out, out)
    time.sleep(1)
    g = Graph(a, sq, {'far': 'net:gpu2'}, ['10']).all()
    check('a node on the deny list', 'deny list' in g.end.get('error', ''), g.lines[1:])
    # removed: the map has it no more
    st, out = admin('remove', 'gpu1')
    check('remove', st == 0 and 'removed' in out, out)
    time.sleep(1)
    g = Graph(a, sq, {'left': 'net:gpu1'})
    check('a node that was removed', g.status == 400 and 'has no address for the node' in g.error, (g.status, getattr(g, 'error', '')))

    # a node that waits for an approval
    fp = open(os.path.join(ctl, 'root.crt'), 'rb').read()
    root_id = open(os.path.join(a.dir, 'net', 'root.id')).read().strip()
    edge = os.path.join(work, 'edge')
    args = [dfvmd, 'join', '--control', f'127.0.0.1:{cport}', '--root', root_id, '--network', 'lab', '--name', 'edge', '--dir', edge]
    r = subprocess.run(args, capture_output=True, text=True, timeout=30)
    key = re.search(r'the key of this node: ([0-9a-f]{64})', r.stderr)
    check('a join that waits', r.returncode == 3 and key and 'waits' in r.stderr, r.stderr)
    st, out = admin('pending')
    check('it is pending, with its key', key and f'edge key {key[1]}' in out, out)
    st, out = admin('approve', 'edge', 'worker', 'gpu')
    check('approve', st == 0, out)
    r = subprocess.run(args, capture_output=True, text=True, timeout=30)
    check('joined after the approval', r.returncode == 0 and 'joined' in r.stderr, r.stderr)
    r = subprocess.run(args[:5] + ['ffff' * 16] + args[6:], capture_output=True, text=True, timeout=30)
    check('a join with another root', r.returncode == 1 and 'not the control plane' in r.stderr, r.stderr)
    st, code = admin('invite', 'late', 'worker', 'gpu', '0')
    # the last byte of the secret, changed (it is 00 itself once in 256 codes)
    other = code.strip()[:-2] + ('00' if code.strip()[-2:] != '00' else '01')
    r = subprocess.run([dfvmd, 'join', other, '--dir', os.path.join(work, 'late')], capture_output=True, text=True, timeout=30)
    check('an invite with another secret', r.returncode == 1 and 'no such invite' in r.stderr, r.stderr)

    # what is no node of the network
    s = socket.create_connection(('127.0.0.1', c.port))
    s.sendall(b'dfvm-n2\n' + os.urandom(1248))
    s.settimeout(10)
    try:
        # nothing, or an answer that is not encrypted: no hello
        got = s.recv(100)
        check('a handshake of another network', got == b'' or got.startswith(b'HTTP/1.1 4'), got)
    except OSError:
        check('a handshake of another network', True)
    s.close()

    # the table of the control plane is full (4096 nodes): who asks to
    # join without an invite is told so (it used to be told to wait, and
    # was in no list), and an invite takes the place of a node that waits
    cp.kill()
    cp.wait()
    state = open(os.path.join(ctl, 'state')).read()
    have = sum(1 for l in state.splitlines() if l.startswith('node '))
    with open(os.path.join(ctl, 'state'), 'a') as f:
        for i in range(4096 - have):
            f.write('node fill%04d pending - - - - 0 0 0 - 0 ab -\n' % i)
    cp = serve()
    check('a full table: the control plane is back', wait_for(lambda: len(nodes()) == 4096, 30), len(nodes()))
    full = [dfvmd, 'join', '--control', f'127.0.0.1:{cport}', '--root', root_id, '--network', 'lab', '--name', 'onemore',
            '--dir', os.path.join(work, 'onemore')]
    r = subprocess.run(full, capture_output=True, text=True, timeout=30)
    check('a full table: a join without an invite', r.returncode == 1 and 'all the nodes that it can hold' in r.stderr, (r.returncode, r.stderr))
    check('a full table: nothing went for it', len(nodes()) == 4096 and 'onemore' not in nodes(), len(nodes()))
    st, err = join('invited', 'worker', 'gpu')
    n = nodes()
    check('a full table: an invite', st == 0 and 'joined the network lab as invited' in err and len(n) == 4096 and 'invited' in n
          and all(x in n for x in ('laptop', 'gpu2', 'edge')), (st, err, len(n)))
except Exception:
    traceback.print_exc()
    check('the checks ran to their end', False)
finally:
    cp.kill()
    cp.wait()
    for d in daemons:
        d.p.kill()
        d.p.wait()
finish('overlay', daemons)
