#!/usr/bin/env python3
"""Check structs, slices, strings, addresses and enums on the edges of a
graph with the program of graph_types_test.al:

  python3 graph_types_check.py TYPES DIR [WASM WEB_RUN]

DIR is a directory for files.  WASM is the program as a WebAssembly
module, which deno runs with the script WEB_RUN
(selfhost/tests/web_run.js).
"""
import os, struct, subprocess, sys

types, work = sys.argv[1], sys.argv[2]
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

def path(name):
    return os.path.join(work, name)

def total(points):
    return len(points) + sum(x for x, _ in points) * 7 + sum(y for _, y in points) * 13

def want(n):
    """the lines that graph_types_test.al prints for n values, sorted"""
    pts = [(i, i * i % 97) for i in range(n)]
    swapped = [(y, x) for x, y in pts]
    far = [(x, y) for x, y in swapped if x > 10]
    order = 7
    for x, y in [p for p in pts if p[1] % 2 == 0] + [p for p in pts if p[1] % 2 == 1]:
        order = (order * 31 + x + y * 3) % 1000003
    near = [1000 + y for x, y in pts if x < 5]
    away = [2000 + y for x, y in pts if x >= 5]
    size = [1 if i % 3 == 0 else i * 2 if i % 3 == 1 else i * 3 + 1 for i in range(n)]
    chains = {
        1: total([(x * 3, y) for x, y in far]),
        2: sum(x + 2 * y for x, y in pts),
        3: sum(v % 7 + 1 for v in range(n) if v % 3 == 0),
        4: total(pts * 3),
        5: order,
        6: total([p for p in pts if p[0] % 4 == 1]),
        7: total([p for p in pts if p[0] % 4 == 2]),
        8: total([p for p in pts if p[0] % 4 == 3]),
        9: sum(x + y * 2 for x, y in pts if x % 2 == 0 and x > 2),
        11: sum(x + y * 2 + 7 for x, y in swapped),
        12: sum(near) + sum(away),
        13: sum(near),
        14: sum(away),
        18: sum(x + y for x, y in swapped[:3]),
        19: total(far),
        20: sum(2 * i for i in range(n)),
        21: sum(s for s in size if s != 4),
    }
    lines = [str(k * T + v) for k, v in chains.items()]
    lines += [str(15 * T + x * 100 + y) for x, y in pts if x < 3]
    lines += [str(16 * T + x * 100 + y) for x, y in pts if x < 2]
    lines += ['even' if x % 2 == 0 else 'odd' for x, _ in pts if x < 6]
    return sorted(lines)

def samples(n):
    return [(i, i * 1.5, int(i % 3 != 0), i & 255) for i in range(n)]

def pairs(rows):
    """what the chain from the source to the sink makes of the samples"""
    return b''.join(struct.pack('<qdqqq', at, level, ok, kind, at * 2 + kind)
                    for at, level, ok, kind in rows if ok and level < 1000.0)

def read(name):
    with open(path(name), 'rb') as f:
        return f.read()

hosts = {'native': [types]}
if len(sys.argv) > 4:
    hosts['web'] = ['deno', 'run', '-A', sys.argv[4], sys.argv[3]]
for host, command in hosts.items():
    rounds = 5 if host == 'native' else 1
    for n in (100, 0, 1, 7, 1000, 20000):
        rows = samples(min(n, 3000))
        with open(path('samples'), 'wb') as f:
            # what is left behind the last whole value is dropped
            f.write(b''.join(struct.pack('<qdqq', *r) for r in rows) + b'abc'[:n % 4])
        for _ in range(rounds):
            for name in ('pairs', 'lines'):
                if os.path.exists(path(name)):
                    os.remove(path(name))
            s, out, err = run(command, n, 'file:' + path('samples'), 'file:' + path('pairs'), 'file:' + path('lines'))
            evens = b'even\n' * len([i for i in range(n) if i % 2 == 0])
            if (s, err) != (0, '') or sorted(out.split()) != want(n):
                check(f'{host} {n}', False, (s, sorted(out.split())[:8], want(n)[:8], err))
                break
            if read('pairs') != pairs(rows) or read('lines') != evens:
                check(f'{host} {n}: files', False, (len(read('pairs')), len(pairs(rows)), read('lines')[:40]))
                break
        else:
            check(f'{host} {n}', True)

# what goes wrong: a struct does not print
with open(path('samples'), 'wb') as f:
    f.write(struct.pack('<qdqq', 1, 1.0, 1, 1))
s, out, err = run([types], 3, 'file:' + path('samples'), 'stdout', 'file:' + path('lines'))
check('a struct to the standard output', s == 1 and 'graph types: sink: a struct does not print' in err and 'Pair' in err, (s, err))
s, out, err = run([types], 3, 'file:' + path('missing'), 'file:' + path('pairs'), 'file:' + path('lines'))
check('a file that is not there', s == 1 and 'graph types: source: cannot open the file' in err, (s, err))

print(f'graph_types_check: {count - len(fails)} passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
