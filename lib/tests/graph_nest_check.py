#!/usr/bin/env python3
"""Check graphs that stand in graphs with the program of graph_nest_test.al:

  python3 graph_nest_check.py PROGRAM [WASM WEB_RUN]

WASM is the same program as a WebAssembly module, which deno runs with the
script WEB_RUN (selfhost/tests/web_run.js).
"""
import json, subprocess, sys

fails, count = [], 0

def check(name, cond, info):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:400])

def want(n, lanes):
    """the output for n numbers through so many copies of the graph lane"""
    return '%d\n%d\n%d\n%d\n' % (n, sum(4 * i ** 4 for i in range(n)), lanes, sum(16 ** c for c in range(lanes)))

def run(command, *args, seconds=30):
    try:
        r = subprocess.run([*command, *map(str, args)], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=seconds)
        return r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired:
        return None, '', ''

stuck = ('graph nest: every node waits, and nothing will come\n'
         '  risk.trouble waits for a value of a channel of its own\n'
         '  risk.last waits for a value of the edge from risk.trouble to risk.last\n')
hosts = {'native': [sys.argv[1]]}
if len(sys.argv) > 3:
    hosts['web'] = ['deno', 'run', '-A', sys.argv[3], sys.argv[2]]
for host, command in hosts.items():
    rounds = 20 if host == 'native' else 1
    for n, lanes in ((100, 3), (0, 1), (1, 1), (1000, 5), (3000, 2), (300, 12)):
        for _ in range(rounds):
            s, out, err = run(command, n, lanes)
            if (s, out, err) != (0, want(n, lanes), ''):
                check(f'{host} {n} {lanes}', False, (s, out, err))
                break
        else:
            check(f'{host} {n} {lanes}', True, '')
    # every node of the graph in the graph waits: the other nodes come to
    # their end first, and then the graph says who waits for what
    s, out, err = run(command, 50, 2, 1)
    check(host + ' stuck', s == 1 and out == want(50, 2) and err.endswith(stuck), (s, out, err))
    s, out, err = run(command, 10, 0)
    check(host + ' no copies', s == 1 and 'a graph in a graph has 1 to 4096 copies' in err, (s, out, err))

s, out, err = run(hosts['native'], '--graph', 5, 2)
d = json.loads(out) if s == 0 else {'edges': [], 'nodes': []}
edges = [e['name'] for e in d['edges']]
nodes = {n['name']: n for n in d['nodes']}
check('the edges', [e for e in edges if e] == ['a', 'b', 'marks', 'feed.stage.mid', 'lane.inner', 'lane.stage.mid',
                                                'lane#1.inner', 'lane#1.stage.mid', 'report.x', 'report.y'], edges)
check('the nodes', [n['name'] for n in d['nodes']] == [
    'feed.numbers', 'feed.stage.square', 'feed.stage.scale', 'lane.tag', 'lane.stage.square', 'lane.stage.scale',
    'lane#1.tag', 'lane#1.stage.square', 'lane#1.stage.scale', 'report.sums', 'report.sums', 'report.order',
    'report.show', 'risk.trouble', 'risk.last'], list(nodes))
check('the hosts', [n['host'] for n in d['nodes']] == ['left'] * 3 + ['here'] * 6 + ['right'] * 4 + ['here'] * 2,
      [n['host'] for n in d['nodes']])
if len(nodes) == 14:
    # the edges that a graph gets are those of the graph around it, and
    # every copy has its own inner ones
    a, b, marks = edges.index('a'), edges.index('b'), edges.index('marks')
    check('an edge that a graph gets', nodes['feed.stage.scale']['writes'] == [a] and nodes['lane.tag']['reads'] == [a]
          and nodes['lane#1.tag']['reads'] == [a] and nodes['lane#1.stage.scale']['writes'] == [b], nodes)
    check('the edges of a copy', nodes['lane.tag']['writes'] == [edges.index('lane.inner'), marks]
          and nodes['lane#1.tag']['writes'] == [edges.index('lane#1.inner'), marks]
          and nodes['lane#1.stage.square']['writes'] == [edges.index('lane#1.stage.mid')], nodes)
print(f'graphs in graphs: {count - len(fails)} checks passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
