#!/usr/bin/env python3
"""Check daemons on an overlay network (net.al) with its control plane
(dfvm/control/control.al):

  python3 overlay_check.py DFVMD DFVM_AS GRAPH.dfasm GROUP.dfasm PORT DFVM_CONTROL REPLICAS.dfasm NAMES.dfasm

A root, a control plane on PORT + 3 whose certificates live 30 seconds,
and three daemons on PORT to PORT + 2 that join with invites: laptop (a
hub and admin of the group lab), gpu1 (a worker of gpu and lab) and gpu2
(a worker of gpu); a relay on PORT + 4, and gpu3 on PORT + 5, a worker
of gpu that gives the map no address (--hidden) and is reached through
the relay.  Graphs run between them with no token; the policy, a local
policy, the deny list and the removal of a node take effect; the
certificates are renewed before they end; a node joins with the approval
of an admin; what is not right is refused.

The store of objects in the network (each daemon has a store of its
own; the graph is tests/replicas.al): values that name objects go
between the nodes, and a hub that the policy does not let read objects
(fetch) gets none; a node on a group that says memo; the records of the
memo table between daemons, signed by the node that gives them: one
with a signature that does not hold, and one of a node that the policy
does not name (memo), is not taken; the names of the network (net:NAME)
with the control plane: who may move them (name), two writers of one
name, of which one wins, with both in the audit log, a graph whose
source and sink are names of the network (tests/names.al), and what
holds while the control plane is away.
"""
import json, os, re, struct, subprocess, sys, threading, time, traceback

from daemons import *

control = os.path.abspath(sys.argv[6])
refs = os.path.abspath(sys.argv[7])
doubles = os.path.abspath(sys.argv[8])
tool = os.path.join(os.path.dirname(control), 'dfvm-store')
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


def sums(g):
    """the sums that total of replicas.al wrote, by their rows"""
    return {int(row): float(s) for row, s in re.findall(r'sum (\d+) (\S+)', text_of(g, 'out'))}


def rows_of(rows, salt, scale):
    return {r: float(r + sum((r * 4096 + i + salt) * scale for i in range(4096))) for r in range(rows)}


def records(name):
    """the calls that the memo table of a daemon has"""
    top = os.path.join(work, name + '-store', 'memo')
    return sorted(d + f for d in os.listdir(top) if len(d) == 2 for f in os.listdir(os.path.join(top, d)) if len(f) == 62)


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

    # graphs between nodes of the network, without tokens
    g = Graph(a, sq, {'left': 'net:gpu1', 'far': 'net:gpu2'}, ['300']).all()
    check('a graph over two nodes', g.out == want(300) and g.end.get('status') == 0, g.lines[1:])
    g = Graph(a, sq, {'left': 'gpu1'}, ['200']).all()
    check('a name of the map without net:', g.out == want(200) and g.end.get('status') == 0, g.lines[1:])
    g = Graph(a, moving, {'workers': 'net:group:gpu'}, ['300', '2', '2', '1']).all()
    check('a group of the network', g.out == right(300) and g.end.get('status') == 0
          and {l['host'] for l in g.lines if l.get('ready')} >= {'workers[0]', 'workers[1]'}, g.lines[1:])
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
    check('a group with a node behind the relay', g.out == right(300) and g.end.get('status') == 0
          and {l['host'] for l in g.lines if l.get('ready')} >= {'workers[0]', 'workers[1]', 'workers[2]'}, g.lines[1:])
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

    # --- the store of objects in the network ---
    lab = 'run from role:hub group:lab on group:gpu\n'
    rid = a.load(refs)
    two = {'workers': ['net:gpu1', 'net:gpu2']}

    def tiles(args, **more):
        body = json.dumps({'hosts': two, 'args': [str(x) for x in args], 'seconds': 60, **more}).encode()
        return Graph(a, rid, body=body).all()

    # values that name objects: the nodes make them, the hub reads them
    g = tiles([6, 0, 0, 0, 0, 0, 11, 0])
    check('references between nodes', g.end.get('status') == 0 and sums(g) == rows_of(6, 11, 0.5), g.lines[1:])
    # a node and a daemon that came with its token in one graph: the hub
    # shows its certificate to the node, and asks the other one without
    body = json.dumps({'hosts': {'workers': ['net:gpu1', c.place]}, 'args': ['6', '0', '0', '0', '0', '0', '13', '0'], 'seconds': 60}).encode()
    g = Graph(a, rid, body=body).all()
    check('references from a node and from a daemon with its token', g.end.get('status') == 0 and sums(g) == rows_of(6, 13, 0.5)
          and {l['host'] for l in g.lines if l.get('ready')} >= {'workers[0]', 'workers[1]'}, g.lines[1:])
    # a hub that the policy does not let read objects
    check('a policy without fetch for the hub', policy(lab + 'fetch from name:nobody\n'))
    g = tiles([4, 0, 0, 0, 0, 0, 12, 0], replicas=1)
    told = json.dumps(g.lines)
    check('a hub without fetch gets no object', g.end.get('status') != 0 and '(fetch)' in told and not sums(g), g.lines[1:])
    check('the node says why', 'does not let the hub laptop of a graph read objects here (fetch)' in open(os.path.join(work, 'log')).read())
    check('the policy lets it again', policy(lab))
    g = tiles([4, 0, 0, 0, 0, 0, 12, 0], replicas=1)
    check('the hub reads again', g.end.get('status') == 0 and sums(g) == rows_of(4, 12, 0.5), g.lines[1:])

    # a node on a group that says memo: the hub keeps the calls
    g = tiles([0, 0, 0, 0, 0, 4, 0, 0])
    ran = sorted(int(r) for r in re.findall(r'shade (\d+)', text_of(g, 'err')))
    check('memo on a group of the network', g.end.get('status') == 0 and ran == [0, 1, 2, 3] and sums(g) == rows_of(4, 0, 0.25), g.lines[1:])
    g = tiles([0, 0, 0, 0, 0, 4, 0, 0])
    check('the second run does none of it', g.end.get('status') == 0 and 'shade' not in text_of(g, 'err')
          and sums(g) == rows_of(4, 0, 0.25), g.lines[1:])

    # the records of the memo table between daemons
    calls = records('laptop')
    check('the hub has the records', len(calls) == 4, calls)
    call = calls[0]
    st, rec = a.ask('GET', '/v1/memo/' + call)
    head = 12 + int.from_bytes(rec[8:12], 'big') if rec[:8] == b'dfvm-m1\n' else 0
    check('a record, signed by its node', st == 200 and head > 5000 and rec[head:].startswith(b'alang-memo 1\n'), (st, rec[:40]))
    st, d = a.ask('GET', '/v1/memo/' + 'ab' * 32)
    check('no record of a call', st == 404, (st, d))
    st, d = b.ask('PUT', '/v1/memo/' + call, rec)
    check('a record of a hub is taken', st == 201 and records('gpu1') == [call], (st, d))
    # one whose signature does not hold
    bad = bytearray(rec)
    bad[head - 9] ^= 1
    st, d = c.ask('PUT', '/v1/memo/' + call, bytes(bad))
    check('a signature that does not hold', st == 400 and 'signature' in error_of(d), (st, d))
    bad = bytearray(rec)
    bad[-9] ^= 1
    st, d = c.ask('PUT', '/v1/memo/' + call, bytes(bad))
    check('a text that is not the signed one', st == 400 and 'signature' in error_of(d), (st, d))
    st, d = c.ask('PUT', '/v1/memo/' + calls[1], rec)
    check('the signature of another call', st == 400 and 'signature' in error_of(d), (st, d))
    st, d = c.ask('PUT', '/v1/memo/' + call, rec[:head - 100])
    check('half a signed record', st == 400, (st, d))
    # one of a node that the policy does not name: gpu1 is no hub
    st, own = b.ask('GET', '/v1/memo/' + call)
    st2, d = c.ask('PUT', '/v1/memo/' + call, own)
    check('a record of a node that the policy does not name', st == 200 and own != rec and st2 == 403 and '(memo)' in error_of(d), (st, st2, d))
    check('none of them was taken', records('gpu2') == [], records('gpu2'))
    check('a policy with memo for the group lab', policy(lab + 'memo from group:lab\n'))
    st, d = c.ask('PUT', '/v1/memo/' + call, own)
    check('the policy names its node now', st == 201 and records('gpu2') == [call], (st, d))
    check('a policy with memo for one name', policy(lab + 'memo from name:gpu2\n'))
    st, d = c.ask('PUT', '/v1/memo/' + calls[1], a.ask('GET', '/v1/memo/' + calls[1])[1])
    check('the hub is not named any more', st == 403 and records('gpu2') == [call], (st, d))
    # whoever has the token of a daemon may do everything there
    st, d = c.ask('PUT', '/v1/memo/' + calls[2], a.ask('GET', '/v1/memo/' + calls[2])[1][head:])
    check('a record without a signature, with the token', st == 201 and len(records('gpu2')) == 2, (st, d))
    st, d = c.ask('PUT', '/v1/memo/' + calls[3], b'alang-memo 1\nresult x\n')
    check('what is no record', st == 400 and len(records('gpu2')) == 2, (st, d))
    check('the policy as before', policy(lab))

    # the names of the network: the control plane keeps them
    ida, idb, idc = 'a1' * 32, 'b2' * 32, 'c3' * 32
    at = '/v1/names/net:models/demo'

    def named(d):
        st, data = d.ask('GET', at)
        return (st, json.loads(data)) if st == 200 else (st, {})

    st, d = a.ask('GET', at)
    check('a name that was never set', st == 404, (st, d))
    st, d = a.ask('PUT', at + f'?version=0&id={ida}&kind=blob&len=5')
    check('a hub sets a name of the network', st == 200 and json.loads(d) == {'version': 1}, (st, d))
    st, v = named(b)
    check('every node reads it', st == 200 and (v.get('id'), v.get('version'), v.get('by'), v.get('len'), v.get('name'))
          == (ida, 1, 'laptop', 5, 'net:models/demo') and 'stale' not in v, (st, v))
    st, d = b.ask('PUT', at + f'?version=1&id={idb}&kind=blob&len=5')
    check('a node that the policy does not let move names', st == 403 and '(name)' in error_of(d) and named(a)[1].get('id') == ida, (st, d))
    st, d = a.ask('PUT', at + f'?version=7&id={idb}&kind=blob&len=5')
    check('a swap from another version', st == 412 and named(a)[1].get('id') == ida, (st, d))
    st, d = a.ask('PUT', at + '?id=' + idb)
    check('a swap that does not say from what', st == 400, (st, d))
    # two writers of one name: one of them wins
    check('a policy with name for the group lab', policy(lab + 'name from group:lab\n'))
    got = {}

    def swap(d, to):
        got[d.name] = d.ask('PUT', at + f'?version=1&id={to}&kind=tree&len=2')[0]

    ts = [threading.Thread(target=swap, args=x) for x in ((a, idb), (b, idc))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    won = 'laptop' if got.get('laptop') == 200 else 'gpu1'
    lost = 'gpu1' if won == 'laptop' else 'laptop'
    st, v = named(c)
    check('of two writers one wins', sorted(got.values()) == [200, 412] and v.get('id') == (idb if won == 'laptop' else idc)
          and (v.get('version'), v.get('by'), v.get('kind')) == (2, won, 'tree'), (got, v))
    st, out = admin('audit', '40')
    check('the audit log has both', f'{won}: moved net:models/demo to version 2 (tree ' in out
          and f'{lost}: did not move net:models/demo: it is at version 2 ' in out
          and 'gpu1: may not move net:models/demo' in out, out[-900:])
    # by what the name holds, and a name that is taken away
    st, d = a.ask('PUT', at + f'?old={v.get("id")}&id=none')
    st2, v2 = named(b)
    check('a name is taken away', st == 200 and st2 == 200 and (v2.get('kind'), v2.get('version')) == ('none', 3), (st, d, st2, v2))
    st, d = a.ask('PUT', at + f'?old=none&id={ida}&len=5')
    check('and set again', st == 200 and named(b)[1].get('version') == 4, (st, d))
    st, out = admin('names')
    check('the names with the control plane', st == 0 and f'net:models/demo version 4 (blob {ida}) by laptop' in out, out)
    st, out = admin('names', 'models/demo')
    check('the versions of a name', st == 0 and len(out.splitlines()) == 4 and 'version 3 (nothing) by laptop' in out, out)
    check('the policy as it was', policy(lab))
    # a program asks its daemon: dfvm-store, with the address and the token
    env = dict(os.environ, ALANG_STORE=os.path.join(work, 'laptop-store'), ALANG_STORE_DAEMON=f'127.0.0.1:{a.port}', ALANG_STORE_KEY=a.token)

    def store(*words):
        r = subprocess.run([tool, *words], capture_output=True, text=True, timeout=60, env=env)
        return r.returncode, r.stdout + r.stderr

    for k in (1, 2):
        with open(os.path.join(work, f'file{k}'), 'w') as f:
            f.write(f'the file {k}\n')
    st, out = store('put', os.path.join(work, 'file1'))
    file1 = out.split()[1] if st == 0 else ''
    st, out = store('put', os.path.join(work, 'file2'))
    file2 = out.split()[1] if st == 0 else ''
    st, out = store('name', 'net:tools/file', file1)
    st2, out2 = store('name', 'net:tools/file')
    check('a program sets and reads a name of the network', st == 0 and st2 == 0 and out2.split()[:2] == ['blob', file1], (st, out, st2, out2))
    st, out = store('name', 'net:tools/none')
    check('a program reads a name that is not set', st == 1 and 'no name' in out, (st, out))
    # a graph whose source and sink are names of the network
    with open(os.path.join(work, 'numbers'), 'wb') as f:
        f.write(struct.pack('<3q', 3, 4, 5))
    st, out = store('put', os.path.join(work, 'numbers'))
    st, out = store('name', 'net:tests/numbers', out.split()[1] if st == 0 else '')
    g = Graph(a, a.load(doubles), {}, []).all()
    st2, d = a.ask('GET', '/v1/names/net:tests/doubled')
    v = json.loads(d) if st2 == 200 else {}
    st3, out3 = store('get', 'net:tests/doubled', os.path.join(work, 'doubled'))
    got = open(os.path.join(work, 'doubled'), 'rb').read() if st3 == 0 else b''
    check('a source and a sink of a graph with names of the network', st == 0 and g.end.get('status') == 0
          and (v.get('version'), v.get('by'), v.get('len')) == (1, 'laptop', 24) and len(v.get('type', '')) == 64
          and got == struct.pack('<3q', 6, 8, 10), (st, out, g.lines[1:], st2, d, st3, out3))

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

    # the control plane is away: the nodes read what they knew last, and
    # a swap waits
    at = '/v1/names/net:tools/file'
    st, d = a.ask('GET', at)
    check('the name before', st == 200 and json.loads(d).get('id') == file1 and 'stale' not in json.loads(d), (st, d))
    cp.kill()
    cp.wait()

    def stale():
        st, d = a.ask('GET', at)
        return st == 200 and json.loads(d).get('stale') is True and json.loads(d).get('id') == file1

    check('what the node knew last', wait_for(stale, 10), a.ask('GET', at))
    st, d = a.ask('GET', '/v1/names/net:tools/never')
    check('a name that the node never read', st == 503, (st, d))
    st, d = a.ask('PUT', at + f'?version=1&id={file2}&len=11')
    check('no swap without the control plane', st == 503, (st, d))
    waits = subprocess.Popen([tool, 'name', 'net:tools/file', file2], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, env=env)
    time.sleep(2.5)
    check('the swap of a program waits', waits.poll() is None, waits.poll())
    back = int(time.time())
    cp = serve()
    try:
        waits.wait(60)
    except subprocess.TimeoutExpired:
        waits.kill()
    st, d = a.ask('GET', at)
    check('and is made when the control plane is back', waits.returncode == 0 and st == 200
          and (json.loads(d).get('id'), json.loads(d).get('version')) == (file2, 2) and 'stale' not in json.loads(d),
          (waits.returncode, waits.stderr.read()[-300:], st, d))
    # every node finds the control plane again
    check('the nodes are back', wait_for(lambda: all(int(nodes()[n][7]) >= back for n in ('laptop', 'gpu1', 'gpu2')), 30), nodes())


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
    r = subprocess.run([dfvmd, 'join', code.strip()[:-2] + '00', '--dir', os.path.join(work, 'late')], capture_output=True, text=True, timeout=30)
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
