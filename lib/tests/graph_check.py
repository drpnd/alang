#!/usr/bin/env python3
"""Check lib/graph.al and lib/msg.al with the program of graph_test.al:

  python3 graph_check.py PROGRAM [WASM WEB_RUN]

WASM is the same program as a WebAssembly module, which deno runs with the
script WEB_RUN (selfhost/tests/web_run.js).  Graphs over several hosts are
tested by dfvm/daemon/tests/run.sh.
"""
import json, subprocess, sys

fails, count = [], 0

def check(name, cond, info):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:400])

def want(n):
    """the output for n numbers"""
    halves = sum(4 * i // 2 for i in range(n)) if n else 0
    small = sum(i % 100 - 50 for i in range(n))
    return '\n'.join(str(x) for x in (n, n * (n - 1), halves, small, 0x1111)) + '\n'

def run(command, *args, seconds=30):
    try:
        r = subprocess.run([*command, *map(str, args)], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=seconds)
        return r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired:
        return None, '', ''

hosts = {'native': [sys.argv[1]]}
if len(sys.argv) > 3:
    hosts['web'] = ['deno', 'run', '-A', sys.argv[3], sys.argv[2]]
for host, command in hosts.items():
    rounds = 40 if host == 'native' else 1
    for n, size, threads in ((0, 4, 0), (1, 1, 0), (9, 1, 1), (9, 1, 0), (300, 3, 2), (1000, 4, 0), (3000, 1, 0), (3000, 100, 4)):
        for _ in range(rounds):
            s, out, err = run(command, n, size, threads)
            # "hello" comes from another node, at any time
            lines = out.split('\n')
            good = s == 0 and err == '' and 'hello' in lines
            if good:
                lines.remove('hello')
                good = '\n'.join(lines) == want(n)
            if not good:
                check(f'{host} {n} {size} {threads}', False, (s, out, err))
                break
        else:
            check(f'{host} {n} {size} {threads}', True, '')
    s, out, err = run(command, 100, 4, 0, 1)
    check(host + ' fail', s == 1 and err == 'graph all: as asked\n', (s, out, err))
    for args, text in (((10, 0), 'size of an edge'), ((10, 'x'), 'an argument is no number'), (('-',), ''), ((10, 5000000), 'size of an edge')):
        s, out, err = run(command, *args)
        check(f'{host} {args}', s == 1 and text in err or args == ('-',) and s is not None, (s, out, err))
    # no node will ever go on: the graph says who waits for what
    s, out, err = run(command, 10, 4, 0, 2)
    check(host + ' stuck', s == 1 and out.count('\n') == 6 and err.endswith(
        'graph all: every node waits, and nothing will come\n'
        '  trouble waits for a value of a channel of its own\n'
        '  first waits for a value of the edge from trouble to first\n'), (s, out, err))

s, out, err = run(hosts['native'], '--graph', 7, 2)
d = json.loads(out) if s == 0 else {}
check('description', d.get('graph') == 'all' and d['version'] == 2
      and d['edges'][0] == {'name': 'work', 'type': 'i64', 'size': 2} and d['edges'][2]['type'] == 'f64'
      and d['nodes'][2] == {'name': 'words', 'host': 'left', 'copies': 3, 'reads': [0], 'writes': [1]}
      and {n['host'] for n in d['nodes']} == {'here', 'left', 'right'}, (s, out, err))
print(f'graph.al: {count - len(fails)} checks passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
