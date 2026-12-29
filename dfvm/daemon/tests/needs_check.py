"""Hosts that fit the needs of nodes (DAEMON.md, "Hosts that fit"): what a
daemon has (GET /v1, --has), parts whose nodes need more are refused
before the graph starts, a group goes on without the hosts that do not
fit, a run of a program whose main needs more is refused, and a node that
opens a file runs on the machine that starts the graph only.

  python3 needs_check.py DFVMD DFVM_AS NEEDS.dfasm NEEDS_MAIN.dfasm PORT LOCAL.dfasm
"""
import json, os, subprocess, sys
from daemons import *

hub = Daemon('hub', port)
two = Daemon('two', port + 1, '--has', 'ssd,big')
three = Daemon('three', port + 2, '--has', 'ssd')

# what each has
about = json.loads(hub.ask('GET', '/v1')[1])
check('has: the system and the processor', about['has'][:2] == [about['system'], about['processor'].replace('-', '_')], about)
about2 = json.loads(two.ask('GET', '/v1')[1])
check('has: the labels', about2['has'][-2:] == ['ssd', 'big'], about2)
for bad in ['linux', 'Big', 'ssd,,big', 'mlx', 'here']:
    p = subprocess.run([dfvmd, '--dir', os.path.join(work, 'bad'), '--port', str(port + 3), '--has', bad],
                       capture_output=True, text=True, timeout=10)
    check(f'--has {bad}: refused', p.returncode == 1 and '--has' in p.stderr, p.stderr)

prog = hub.load(graph)
for d in (two, three):
    d.load(graph)

# a host outside groups that lacks a label: the graph ends at its start
g = Graph(hub, prog, {'disk': 'here', 'workers': [two.place]}).all()
check('lacking here: the end', g.end.get('host') == 'here+disk' and 'fast needs ssd, which this daemon lacks' in g.end.get('error', ''), g.end)
check('lacking here: no value moved', all(e['values'] == 0 for e in g.end['edges']), g.end)
g = Graph(hub, prog, {'disk': 'join', 'workers': [two.place]}).all()
check('lacking on a page: the end', 'fast needs ssd, which a page lacks (it has web,wasm)' in g.end.get('error', ''), g.end)
g = Graph(hub, prog, {'disk': three.place, 'workers': [three.place]}).all()
check('lacking there: the end', 'plus needs big, which http://127.0.0.1:%d lacks (it has ' % (port + 2) in g.end.get('error', ''), g.end)

# a group goes on with the hosts that fit
g = Graph(hub, prog, {'disk': two.place, 'workers': ['here', three.place, two.place]}).all()
lost = [l for l in g.lines if 'lost' in l]
check('group: two hosts left out', sorted(l['host'] for l in lost) == ['workers[0]', 'workers[1]'], lost)
check('group: why', all('plus needs big, which' in l['lost'] for l in lost), lost)
check('group: the values', g.end.get('status') == 0 and sorted(g.out.split()) == sorted(str((i + 1) * 10) for i in range(5)), g.lines[-3:])
g = Graph(hub, prog, {'disk': two.place, 'workers': ['here']}).all()
check('group: none fits', 'no host of this group is left: plus needs big' in g.end.get('error', ''), g.end)

# a run whose main needs a label
main = hub.load(plain)
st, d = hub.ask('POST', f'/v1/programs/{main}/run')
check('run: refused', st == 409 and json.loads(d).get('lacks') == 'ssd', (st, d))
main = two.load(plain)
s = two.open('POST', f'/v1/programs/{main}/run', headers='Connection: close\r\n')
d = s.makefile('rb').read()
s.close()
check('run: where it fits', d.startswith(b'HTTP/1.1 200') and b'"out":"42\\n"' in d, d)

# files stay on the machine that starts the graph
local = os.path.abspath(sys.argv[6])
prog = hub.load(local)
two.load(local)
g = Graph(hub, prog, {'disk': 'here', 'calc': two.place}).all()
check('here: the file on the hub, the rest there', g.end.get('status') == 0 and g.out.split() == ['0', '10', '20'], (g.end, g.out))
g = Graph(hub, prog, {'disk': 'here', 'calc': 'here'}).all()
check('here: all on the hub', g.end.get('status') == 0 and g.out.split() == ['1', '11', '21'], (g.end, g.out))
g = Graph(hub, prog, {'disk': two.place, 'calc': 'here'}).all()
why = 'load (os_open in load) stays on the machine that starts the graph, where files, sockets, processes and the store are, and %s is another one' % two.place['url']
check('here: refused on another daemon', why in g.end.get('error', ''), g.end)
check('here: no value moved', all(e['values'] == 0 for e in g.end['edges']), g.end)
g = Graph(hub, prog, {'disk': 'join', 'calc': 'here'}).all()
check('here: refused on a page', 'load (os_open in load) stays on the machine that starts the graph, where files, sockets, processes and the store are, and a page is another one' in g.end.get('error', ''), g.end)

finish('needs_check.py', [hub, two, three])
