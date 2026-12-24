#!/usr/bin/env python3
"""Check what a failure in a node of a graph does, and functions that give a
Result to two edges, with the program of graph_fail_test.al:

  python3 graph_fail_check.py PROGRAM
"""
import subprocess, sys

prog = sys.argv[1]
fails, count = [], 0
SRC = 'lib/tests/graph_fail_test.al'

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

def run(*args, seconds=30):
    try:
        r = subprocess.run([prog, *map(str, args)], capture_output=True, timeout=seconds)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, '', ''

def lines(out):
    d = {}
    for line in out.split('\n'):
        if line:
            name, _, v = line.partition(' ')
            d.setdefault(name, []).append(v)
    return d

def ints(d, name):
    return sorted(int(v) for v in d.get(name, []))

for n in (0, 1, 12, 100, 1000):
    v = list(range(n))
    for _ in range(3):
        s, out, err = run('skip', n)
        d = lines(out)
        check('skip %d status' % n, (s, err) == (0, ''), (s, err))
        check('skip %d pick' % n, ints(d, 'pick') == sorted((x % 5 + 1) * 10 + x * 1000 for x in v if x % 5 < 3), d.get('pick'))
        check('skip %d map' % n, ints(d, 'map') == sorted(1000 // (x % 3) + x * 10000 for x in v if x % 3), d.get('map'))

        s, out, err = run('edge', n)
        d = lines(out)
        check('edge %d status' % n, (s, err) == (0, ''), (s, err))
        check('edge %d map' % n, ints(d, 'map') == sorted(100 // (x % 4) for x in v if x % 4), d.get('map'))
        texts = d.get('map:', [])
        check('edge %d texts' % n, texts == ['%s:47: division by zero' % SRC] * len([x for x in v if x % 4 == 0]), texts)

        s, out, err = run('result', n)
        d = lines(out)
        check('result %d status' % n, (s, err) == (0, ''), (s, err))
        check('result %d ok' % n, ints(d, 'ok') == [x * 10 for x in v if x % 3], d.get('ok'))
        check('result %d err' % n, sorted(d.get('bad', [])) == sorted(str(x) for x in v if x % 3 == 0), d.get('bad'))
        check('result %d point' % n, ints(d, 'point') == [x * 1000 + x + 1 for x in v if x % 2 == 0], d.get('point'))
        check('result %d odd' % n, ints(d, 'odd') == sorted(-x for x in v if x % 2), d.get('odd'))

# restart(3, 60000): three failures go, the fourth stops the graph
for n in (12, 4, 16, 40):
    s, out, err = run('restart', n)
    d = lines(out)
    if n <= 12:
        check('restart %d' % n, (s, err, ints(d, 'risky')) == (0, '', list(range(n))), (s, err, d))
    else:
        check('restart %d status' % n, s == 1, s)
        check('restart %d text' % n, err == 'graph restart: no 15\ngraph restart: risky failed more than 3 times in 60000 ms\n', err)
        # what was sent before the fourth failure may not have come out:
        # risky had sent 16 values then, its edge to kept holds 8 of them,
        # and kept may have taken one more that it has not printed, so 7
        # are out at least (a busy machine has shown 9)
        got = ints(d, 'risky')
        check('restart %d values' % n, got == list(range(len(got))) and 7 <= len(got) <= 16, d.get('risky'))

# a node without fail: in a graph whose other nodes have it, and in one
# without any: the graph stops as it always did
for mode in ('stop', 'plain'):
    s, out, err = run(mode, 10)
    d = lines(out)
    check('%s status' % mode, s == 101, s)
    check('%s text' % mode, err == '%s:67: index 3 out of range for length 3\n' % SRC, err)
    # what was sent before the failure may not have come out yet
    check('%s values' % mode, ints(d, 'plain') == [1, 2, 3][:len(ints(d, 'plain'))], d.get('plain'))

if fails:
    print('graph_fail_check: %d of %d checks failed' % (len(fails), count))
    sys.exit(1)
print('graph_fail_check: %d checks passed' % count)
