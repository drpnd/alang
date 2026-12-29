#!/usr/bin/env python3
"""Check the store in a graph over daemons (DAEMON.md, "The store in a
graph"): nodes that say memo, and sink("store:NAME").

  python3 memo_check.py DFVMD DFVM_AS MEMO.dfasm PROG.dfasm PORT

The hub on PORT, the daemons of the hosts left and right on PORT + 1 and
PORT + 2, each with a store of its own; the group crowd has both; the
graph is tests/memo.al.

- A second run of the same graph runs none of its nodes that say memo, on
  the host left, on the group and on the hub; more rows run only the new
  ones.  The records are in the store of the hub, the machine that starts
  the graph, whichever host ran the node.
- The names of the sinks are in the store of the hub, and move once for
  each run that ends well.
- A graph that fails after its sinks have all they get, one whose client
  goes away, one that is stopped and one that loses its hub change no
  name.
- A graph with a standby and such a sink is refused with a message.
"""
import json, os, re, signal, struct, sys, time, traceback

from daemons import *


def store_of(d):
    return os.path.join(work, d.name + '-store')


def daemon(name, port):
    return Daemon(name, port, '--silence', '5', '--store', os.path.join(work, name + '-store'))


hub, a, b = daemon('hub', port), daemon('a', port + 1), daemon('b', port + 2)
ids = {}


def body(args, seconds=60, **more):
    hosts = {'left': a.place, 'right': b.place, 'crowd': [a.place, b.place]}
    return json.dumps({'hosts': hosts, 'args': [str(x) for x in args], 'seconds': seconds, **more}).encode()


def run(*args, **more):
    return Graph(hub, ids['hub'], body=body(args, **more)).all()


def versions(d, name):
    """the versions of a name in the store of a daemon"""
    folder = os.path.join(store_of(d), 'names', name.replace('/', '%2F'))
    try:
        return sorted(int(v) for v in os.listdir(folder) if v.isdigit())
    except OSError:
        return []


def blob_of(d, name):
    """the bytes of the blob that the name holds in the store of a daemon"""
    v = versions(d, name)
    text = open(os.path.join(store_of(d), 'names', name.replace('/', '%2F'), str(v[-1]))).read()
    h = re.search(r'^id ([0-9a-f]{64})$', text, re.M)[1]
    return open(os.path.join(store_of(d), 'objects', h[:2], h[2:]), 'rb').read()


def records(d):
    """how many records the memo table of a daemon has"""
    n = 0
    for _, _, files in os.walk(os.path.join(store_of(d), 'memo')):
        n += len(files)
    return n


def ran(g, word):
    """the rows for which a node that says memo ran, by its lines"""
    return sorted(int(x) for x in re.findall(word + r' (\d+)', g.err))


def sums(n):
    return [float(sum((r * 64 + i) * 0.5 for i in range(64)) + r) for r in range(n)]


def state():
    return versions(a, 'd/sums'), versions(b, 'd/sums'), versions(hub, 'd/sums'), versions(hub, 'd/squares'), versions(hub, 'd/cubes')


def quiet():
    return wait_for(lambda: not parts() and not hub.runs() and not a.runs() and not b.runs(), 12)


try:
    for d in (hub, a, b):
        ids[d.name] = d.load(graph)

    # --- the first run does every call, the second one none
    g = run(8)
    check('first status', g.end.get('status') == 0, g.lines[-3:])
    check('first render', ran(g, 'render') == list(range(8)), g.err)
    check('first square', ran(g, 'square') == list(range(8)), g.err)
    check('first cube', ran(g, 'cube') == list(range(8)), g.err)
    check('first names', state() == ([], [], [1], [1], [1]), state())
    got = blob_of(hub, 'd/sums')
    check('first sums', list(struct.unpack('<8d', got)) == sums(8), got)
    got = blob_of(hub, 'd/squares')
    check('first squares', list(struct.unpack('<8q', got)) == [k * k for k in range(8)], got)
    got = blob_of(hub, 'd/cubes')
    check('first cubes', sorted(struct.unpack('<8q', got)) == [k * k * k for k in range(8)], got)
    check('first records', (records(a), records(hub), records(b)) == (0, 24, 0), (records(a), records(hub), records(b)))

    g = run(8)
    check('second status', g.end.get('status') == 0, g.lines[-3:])
    check('second runs none', ran(g, 'render') == [] and ran(g, 'square') == [] and ran(g, 'cube') == [], g.err)
    check('second names', state() == ([], [], [1, 2], [1, 2], [1, 2]), state())
    check('second sums', list(struct.unpack('<8d', blob_of(hub, 'd/sums'))) == sums(8))

    # --- more rows: only the new ones run
    g = run(11)
    check('more status', g.end.get('status') == 0, g.lines[-3:])
    check('more render', ran(g, 'render') == [8, 9, 10] and ran(g, 'square') == [8, 9, 10] and ran(g, 'cube') == [8, 9, 10], g.err)
    check('more sums', list(struct.unpack('<11d', blob_of(hub, 'd/sums'))) == sums(11))
    check('more names', state() == ([], [], [1, 2, 3], [1, 2, 3], [1, 2, 3]), state())
    check('quiet', quiet(), (parts(), hub.runs(), a.runs(), b.runs()))

    # --- a graph that fails when its sinks have all they get
    before = state()
    g = run(12, 1)
    check('fail status', g.end.get('status') != 0 and 'boom' in json.dumps(g.lines), g.lines[-3:])
    check('fail ran', ran(g, 'render') == [11] and ran(g, 'square') == [11] and ran(g, 'cube') == [11], g.err)
    check('fail names', state() == before, (state(), before))
    check('fail quiet', quiet(), (parts(), hub.runs(), a.runs(), b.runs()))

    # --- a client that goes away, with the graph waiting in the node late
    g = Graph(hub, ids['hub'], body=body([12, 2]))
    wait_for(lambda: len(parts()) >= 3, 10)
    time.sleep(1.0)
    g.s.close()
    g.f.close()
    check('client gone quiet', quiet(), (parts(), hub.runs(), a.runs(), b.runs()))
    check('client gone names', state() == before, (state(), before))

    # --- a graph that is stopped
    g = Graph(hub, ids['hub'], body=body([12, 2]))
    wait_for(lambda: len(parts()) >= 3, 10)
    time.sleep(1.0)
    check('stop', hub.ask('DELETE', '/v1/runs/%s' % g.lines[0]['run'])[0] == 200)
    g.all()
    check('stopped status', g.end.get('reason') == 'stopped' and 'status' not in g.end, g.lines[-3:])
    check('stopped quiet', quiet(), (parts(), hub.runs(), a.runs(), b.runs()))
    check('stopped names', state() == before, (state(), before))

    # --- a graph that loses its hub
    g = Graph(hub, ids['hub'], body=body([12, 2]))
    wait_for(lambda: len(parts()) >= 3, 10)
    time.sleep(1.0)
    hub.stop(signal.SIGKILL)
    check('hub lost quiet', wait_for(lambda: not a.runs() and not b.runs(), 15), (a.runs(), b.runs()))
    time.sleep(0.5)
    check('hub lost names', state() == before, (state(), before))
    # the part of the hub is nobody's now
    for pid in parts():
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass
    hub.start()
    ids['hub'] = hub.load(graph)

    # --- and after all that a good run moves the names once
    g = run(12)
    check('again status', g.end.get('status') == 0, g.lines[-3:])
    check('again runs none', ran(g, 'render') == [] and ran(g, 'square') == [] and ran(g, 'cube') == [], g.err)
    check('again names', state() == ([], [], before[2] + [before[2][-1] + 1], before[3] + [before[3][-1] + 1], before[4] + [before[4][-1] + 1]), (state(), before))
    check('again sums', list(struct.unpack('<12d', blob_of(hub, 'd/sums'))) == sums(12))

    # --- a standby: the hub says that it cannot
    before = state()
    g = run(12, standby=[a.place])
    text = json.dumps(g.lines)
    check('standby refused', g.end.get('status') != 0 and 'with a standby cannot say yet' in text, g.lines[-3:])
    check('standby names', state() == before, (state(), before))
    check('standby quiet', quiet(), (parts(), hub.runs(), a.runs(), b.runs()))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('the store in a graph', (hub, a, b))
