#!/usr/bin/env python3
"""Check that the store stays on the machine that starts a graph (DAEMON.md,
"The store"):

  python3 store_check.py DFVMD DFVM_AS STORE.dfasm PROG.dfasm PORT

The hub on PORT and the daemon a on PORT + 1, each with a store of its
own; the graph is tests/store.al.

- The daemon serves no objects, names or records of the memo table to its
  clients, and fetches none for the programs that it runs.
- A program that the daemon runs has the store of the daemon's machine.
- A graph whose nodes all run on the hub's machine passes a reference
  from node to node and reads the blob.
- A reference does not go to another daemon: the graph is refused before
  it starts (409), and the answer names the edge.
"""
import json, os, sys, traceback

from daemons import *


def store_of(d):
    return os.path.join(work, d.name + '-store')


def obj_file(d, hexid, suffix='', top='objects'):
    return os.path.join(store_of(d), top, hexid[:2], hexid[2:] + suffix)


def daemon(name, port):
    return Daemon(name, port, '--silence', '5', '--store', os.path.join(work, name + '-store'))


hub, a = daemon('hub', port), daemon('a', port + 1)
ids = {}


def run(hosts, args, seconds=120, d=hub):
    body = json.dumps({'hosts': hosts, 'args': [str(x) for x in args], 'seconds': seconds}).encode()
    return Graph(d, ids[d.name], body=body).all()


def lines(g):
    return sorted(l for l in g.out.split('\n') if l)


def left():
    return wait_for(lambda: not parts() and not hub.runs() and not a.runs(), 12)


try:
    # --- no objects, names or records for clients
    some = '0' * 64
    for method, path in [('GET', '/v1/objects/' + some), ('HEAD', '/v1/objects/' + some), ('PUT', '/v1/objects/' + some),
                         ('GET', '/v1/names/runs%2Fone'), ('PUT', '/v1/names/runs%2Fone?id=' + some),
                         ('GET', '/v1/memo/' + some), ('POST', '/v1/store/fetch?id=' + some),
                         ('GET', '/v1/names/net:x')]:
        st, d = hub.ask(method, path)
        check(f'no {method} {path.split("?")[0][:20]}', st == 404, (st, d))

    # --- a program that the daemon runs has the store of the daemon
    for d in (hub, a):
        ids[d.name] = d.load(graph)
    sk = a.open('POST', f'/v1/programs/{ids["a"]}/run?arg=1&arg=1000&arg=3')
    d = sk.makefile('rb').read()
    sk.close()
    out = ''.join(json.loads(l).get('out', '') for l in d.decode(errors='replace').splitlines() if l.startswith('{'))
    made_id = out.split('made ')[1].split()[0] if 'made ' in out else ''
    check('run_store', 'has 1' in out and 'read 1048576 fine' in out and os.path.exists(obj_file(a, made_id)), d)
    check('run_store_not_hub', made_id != '' and not os.path.exists(obj_file(hub, made_id)), made_id)

    # --- all on the hub's machine: the reference goes from node to node
    g = run({'mid': 'here'}, [4, 10, 7])
    out = lines(g)
    big = out[1].split()[1] if len(out) == 3 and out[1].startswith('made ') else ''
    want = 4 * 1048576 // 1000 * 10 & -8
    check('here', out == ['has 1', 'made ' + big, f'read {want} fine'] and g.end.get('status') == 0, (out, g.end))
    check('here_in_the_store', big != '' and os.path.getsize(obj_file(hub, big)) == 4 * 1048576)
    g = run({'mid': 'here'}, [4, 1000, 7])
    check('here_whole', lines(g) == ['has 1', 'made ' + big, f'read {4 * 1048576} fine'], (lines(g), g.end))
    check('left_here', left(), (parts(), hub.runs(), a.runs()))

    # --- a reference does not go to another daemon
    body = json.dumps({'hosts': {'mid': a.place}, 'args': ['1', '10', '8'], 'seconds': 60}).encode()
    st, d = hub.ask('POST', f'/v1/programs/{ids["hub"]}/graph', body)
    check('refused', st == 409 and 'the edge e goes between the hosts here and mid, but its values are references to objects of the store' in json.loads(d).get('error', ''), (st, d))
    check('left_refused', left(), (parts(), hub.runs(), a.runs()))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('the store on one machine', (hub, a))
