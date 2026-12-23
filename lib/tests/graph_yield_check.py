#!/usr/bin/env python3
"""Check coroutines that yield as nodes of a graph with the program of
graph_yield_test.al:

  python3 graph_yield_check.py YIELDS [WASM WEB_RUN]

WASM is the program as a WebAssembly module, which deno runs with the
script WEB_RUN (selfhost/tests/web_run.js).
"""
import subprocess, sys

yields = sys.argv[1]
fails, count = [], 0
T = 10 ** 15

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

def run(command, *args, seconds=60):
    try:
        r = subprocess.run([*command, *map(str, args)], stdin=subprocess.DEVNULL, capture_output=True, timeout=seconds)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, '', ''

def want(n):
    """the lines that graph_yield_test.al prints for n values, sorted"""
    half = n // 2
    big = sum(v for v in range(n) if v >= half)
    chains = {
        1: sum(range(half)),
        2: big * 3 + big * 2,
        3: sum(v for v in range(n) if v % 3 == 0),
        4: sum(v for v in range(n) if v % 3 != 0),
        5: 4 * sum(range(n)),
        6: 2 * sum(range(n)),
        7: 4 * sum(range(n)),
        8: sum(range(1, n + 1)),
        9: sum(100 + i for i in range(min(3, n))),
        10: sum(len(str(i * 3)) for i in range(n)),
        11: sum((i % 4 + 1) * i + (i % 4 + 1) * (i % 4) // 2 for i in range(n)),
        12: 2 * sum(range(n)),
        13: 0 + 1 + 2 + 3 + 4,
        14: sum(v * v for v in range(n)),
        15: 4 * sum(range(n)),
        16: 2 * sum(range(n)),
    }
    return sorted(str(k * T + v) for k, v in chains.items())

hosts = {'native': [yields]}
if len(sys.argv) > 3:
    hosts['web'] = ['deno', 'run', '-A', sys.argv[3], sys.argv[2]]
for host, command in hosts.items():
    rounds = 5 if host == 'native' else 1
    for n in (100, 0, 1, 7, 1000, 20000):
        for _ in range(rounds):
            s, out, err = run(command, n)
            if (s, err) != (0, '') or sorted(out.split()) != want(n):
                check(f'{host} {n}', False, (s, sorted(out.split())[:14], want(n), err))
                break
        else:
            check(f'{host} {n}', True)

print(f'graph_yield_check: {count - len(fails)} passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
