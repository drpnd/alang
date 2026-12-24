#!/usr/bin/env python3
"""Check nodes with state (NAME[N, state]) with the program of
graph_state_test.al:

  python3 graph_state_check.py PROGRAM
"""
import subprocess, sys

prog = sys.argv[1]
fails, count = [], 0
SRC = 'lib/tests/graph_state_test.al'

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

def run(*args, seconds=60):
    try:
        r = subprocess.run([prog, *map(str, args)], capture_output=True, timeout=seconds)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, '', ''

def lines(out):
    d = {}
    for line in out.split('\n'):
        name, _, v = line.partition(' ')
        if v and all(x.isdigit() for x in v.split()):
            d.setdefault(name, []).append([int(x) for x in v.split()])
    return d

# count: each copy says how many values it counted and their sum; a value
# that ends in 3 fails after it was counted, and is not counted after all
for n, c in ((0, 1), (1, 1), (100, 1), (1000, 1), (1000, 4), (20000, 3), (5000, 8)):
    for _ in range(2):
        s, out, err = run('count', n, c)
        got = [v[0] for v in lines(out).get('count', [])]
        good = [v for v in range(n) if v % 10 != 3]
        check('count %d %d status' % (n, c), (s, err) == (0, ''), (s, err[-300:]))
        # c copies give two numbers each: how many and the sum
        check('count %d %d lines' % (n, c), len(got) == 2 * c, got)
        small = sorted(got)[:c]
        check('count %d %d total' % (n, c), sum(got) == len(good) + sum(good) and sum(small) <= len(good), (got, len(good), sum(good)))

# by a key, with fail: skip: the count of each key is that of its values
# that do not end in 7
for n, c in ((100, 1), (100, 3), (5000, 4), (20000, 8)):
    s, out, err = run('bykey', n, c)
    d = {}
    for k, v in lines(out).get('key', []):
        d[k] = d.get(k, 0) + v
    want = {}
    for v in range(n):
        if v % 10 != 7:
            want[v % 8] = want.get(v % 8, 0) + 1
    check('bykey %d %d' % (n, c), (s, err, d) == (0, '', want), (s, err[-300:], d, want))
    # one copy for each key: no key comes twice
    keys = [k for k, v in lines(out).get('key', [])]
    check('bykey %d %d once' % (n, c), len(keys) == len(set(keys)), keys)

# channels, an argument before the state, a state of structs, and a
# division by 0 that fails
for n, k in ((0, 3), (100, 7), (3000, 2)):
    s, out, err = run('chan', n, k)
    got = [v[0] for v in lines(out).get('acc', [])]
    good = [v for v in range(n) if v % 10 != 3]
    want = [len(good), sum(good), len(good), k * sum(good)] + ([1] if good else [])
    check('chan %d %d' % (n, k), (s, err, got) == (0, '', want), (s, err[-300:], got, want))

# fail: EDGE: the texts go to the edge, and the state goes on
for n in (30, 200):
    s, out, err = run('edge', n)
    texts = sorted(l for l in out.split('\n') if l.startswith('count: '))
    got = [v[0] for v in lines(out).get('count', [])]
    good = [v for v in range(n) if v % 10 != 3]
    check('edge %d texts' % n, texts == sorted('count: no %d' % v for v in range(n) if v % 10 == 3), texts)
    check('edge %d state' % n, (s, err, got) == (0, '', [len(good), sum(good)]), (s, err, got))

# state without fail:, and no failure
for n, c in ((0, 2), (1000, 3), (100000, 4)):
    s, out, err = run('plain', n, c)
    got = [v[0] for v in lines(out).get('count', [])]
    check('plain %d %d' % (n, c), (s, err, len(got), sum(got)) == (0, '', 2 * c, n + n * (n - 1) // 2), (s, err, got))

# a failure without fail: stops the graph, as without state
s, out, err = run('stop', 30)
check('stop', (s, err) == (1, 'graph stop: no 3\n'), (s, err))
s, out, err = run('crash', 10)
check('crash status', s == 101, s)
check('crash text', err.startswith('%s:150: index 3 out of range for length 3\n' % SRC), err)
got = [v[0] for v in lines(out).get('count', [])]
check('crash values', got == [1, 3, 6][:len(got)], got)

# restart(3, 60000): three failures go, the fourth stops the graph
s, out, err = run('many', 100)
check('many', (s, err) == (1, 'graph many: no 33\ngraph many: count failed more than 3 times in 60000 ms\n'), (s, err))

if fails:
    print('graph_state_check: %d of %d checks failed' % (len(fails), count))
    sys.exit(1)
print('graph_state_check: %d checks passed' % count)
