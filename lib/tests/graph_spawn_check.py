#!/usr/bin/env python3
"""Check spawn NAME, a new coroutine or graph for every value of an edge,
and the live view, with the program of graph_spawn_test.al:

  python3 graph_spawn_check.py SPAWN WORK [WASM WEB_RUN]

WORK is a directory for the lines of the live view. WASM is the program
as a WebAssembly module, which deno runs with the script WEB_RUN
(selfhost/tests/web_run.js).
"""
import json, os, subprocess, sys

spawn, work = sys.argv[1], sys.argv[2]
fails, count = [], 0
T = 10 ** 15


def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])


def run(command, *args, seconds=120):
    try:
        r = subprocess.run([*map(str, command), *map(str, args)], stdin=subprocess.DEVNULL, capture_output=True, timeout=seconds)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, '', ''


def want(n):
    """the lines that graph_spawn_test.al prints for n values, sorted"""
    chains = {
        1: 3 * sum(range(n)),
        2: sum(i * i for i in range(n)),
        3: sum(2 * sum(range(i % 7 + 1)) for i in range(n)),
        4: sum(i % 5 + 1 for i in range(n)),
        5: sum(x for v in range(n) for x in range(v % 9) if x % 2 == 0),
        6: sum(x for v in range(n) for x in range(v % 9) if x % 2 == 1),
        7: sum(i * i for i in range(n)),
        8: sum(range(n)) + n,
    }
    return sorted(str(k * T + v) for k, v in chains.items())


hosts = {'native': [spawn]}
if len(sys.argv) > 4:
    hosts['web'] = ['deno', 'run', '-A', sys.argv[4], sys.argv[3]]
for host, command in hosts.items():
    rounds = 5 if host == 'native' else 1
    for n in (100, 0, 1, 7, 1000, 10000):
        if host == 'web' and n > 1000:
            continue
        for _ in range(rounds):
            s, out, err = run(command, n)
            if (s, err) != (0, '') or sorted(out.split()) != want(n):
                check(f'{host} {n}', False, (s, sorted(out.split())[:14], want(n), err))
                break
        else:
            check(f'{host} {n}', True)

# the copies that wait for ever are in the report of a graph that cannot
# go on, each on a line of its own
s, out, err = run([spawn], 5, 1)
check('stuck: status 1', s == 1, (s, err))
check('stuck: the report', 'every node waits, and nothing will come' in err, err)
for k in range(5):
    check(f'stuck: copy {k}', f'  tell#{k} waits for a value of a channel of its own' in err, err)

# the live view: lines of JSON, the last one at the end
path = os.path.join(work, 'spawn_live.jsonl')
s, out, err = run([spawn, '--graph-live=' + path, 3000])
check('live: the program', (s, sorted(out.split())) == (0, want(3000)), (s, err))
lines = []
try:
    with open(path) as f:
        lines = [json.loads(l) for l in f if l.strip()]
except (OSError, ValueError) as e:
    check('live: the lines are JSON', False, e)
check('live: lines', len(lines) >= 1, len(lines))
if lines:
    last = lines[-1]
    check('live: the last line says the end', last.get('end') == 1 and all(l.get('end') == 0 for l in lines[:-1]), [l.get('end') for l in lines])
    check('live: the graph', last.get('graph') == 'main', last.get('graph'))
    nodes = last.get('nodes', [])
    spawns = {n['name']: n['spawn'] for n in nodes if 'spawn' in n}
    # numbers(n) |> spawn tell, sq, work, inner, pair; stage.sq in stage
    for name in ('tell', 'sq', 'work', 'inner', 'pair', 'stage.sq'):
        check(f'live: spawn {name}', spawns.get(name) == {'live': 0, 'made': 3000}, spawns.get(name))
    check('live: every node has ended', all(n['done'] == n['copies'] for n in nodes),
          [n for n in nodes if n['done'] != n['copies']][:3])
    check('live: where they stand', all(n['in'] and n['in'][0][0] == 'main' for n in nodes), nodes[:2])
    stage = [n for n in nodes if n['name'] == 'stage.sq']
    check('live: a node in a graph in the graph', stage and stage[0]['in'] == [['main', 30], ['stage', 0]], stage)
    edges = last.get('edges', [])
    check('live: the edges have ended', all(e['writers'] == 0 and e['readers'] == 0 and e['len'] == 0 for e in edges),
          [e for e in edges if e['writers'] or e['readers'] or e['len']][:3])
    named = {e['name']: e for e in edges if e['name']}
    check('live: a named edge', named.get('evens', {}).get('in') == [['main', 0]] and named['evens']['size'] == 8, named.get('evens'))
    # the counters: every even number that a copy of pair sends went in
    evens = sum((v % 9 + 1) // 2 for v in range(3000))
    check('live: the values of an edge', named.get('evens', {}).get('sent') == evens, (named.get('evens'), evens))
    top = [n for n in nodes if 'time' in n]
    check('live: the shares of the time of the nodes', top and all(set(n['time']) == {'run', 'value', 'room', 'io'}
          and all(0 <= x <= 100 for x in n['time'].values()) for n in top), top[:2])

# --graph-stats: a table of the whole run on the error output
s, out, err = run([spawn, '--graph-stats', 3000])
check('stats: the program', (s, sorted(out.split())) == (0, want(3000)), (s, err[:300]))
rows = {l.split()[0]: l.split() for l in err.splitlines()[1:] if l.startswith('  ') and l.split()}
check('stats: the table', err.startswith('graph main: ') and 'node' in rows and 'edge' in rows, err[:300])
check('stats: the values of an edge', rows.get('evens', [None, None])[1] == str(sum((v % 9 + 1) // 2 for v in range(3000))), rows.get('evens'))

# while copies run, the line has their nodes, summed for each spawn node
s, out, err = run([spawn, '--graph-live=' + path, 5, 1], seconds=30)
try:
    with open(path) as f:
        lines = [json.loads(l) for l in f if l.strip()]
except (OSError, ValueError) as e:
    lines = []
check('live: stuck ends with a line', s == 1 and lines and lines[-1].get('end') == 1, (s, len(lines)))

print(f'graph_spawn_check: {count - len(fails)} passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
