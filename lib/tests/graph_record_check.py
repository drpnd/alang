#!/usr/bin/env python3
"""Check --graph-record, --graph-replay and --graph-tap with the program of
graph_record_test.al:

  python3 graph_record_check.py PROGRAM DIR
"""
import json, os, subprocess, sys

prog, work = sys.argv[1], sys.argv[2]
fails, count = [], 0

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

def run(*args):
    args = ['file:' + a if a == lines else a for a in args]
    r = subprocess.run([prog, *map(str, args)], capture_output=True, timeout=60)
    return r.returncode, sorted(r.stdout.decode().split()), r.stderr.decode()

lines = os.path.join(work, 'record_lines.txt')
with open(lines, 'w') as f:
    f.write('one\ntwo2\nthree\n')
rec = os.path.join(work, 'graph.rec')
for n in (10, 0, 1000):
    s1, out1, e1 = run('--graph-record=' + rec, lines, n)
    check('record %d' % n, (s1, e1) == (0, '') and len(out1) == 3 + 1 + n, (s1, e1, len(out1)))
    # the lines change, the clock goes on: the replay gives what was recorded
    with open(lines, 'w') as f:
        f.write('other\n')
    s2, out2, e2 = run('--graph-replay=' + rec, lines, n)
    check('replay %d' % n, (s2, out2, e2) == (0, out1, ''), (s2, e2, out2[:5], out1[:5]))
    s3, out3, e3 = run(lines, n)
    check('run %d' % n, s3 == 0 and out3 != out1, (s3, e3))
    with open(lines, 'w') as f:
        f.write('one\ntwo2\nthree\n')

s, out, err = run('--graph-replay=' + os.path.join(work, 'none.rec'), lines, 3)
check('no record', s == 1 and 'cannot open the file' in err, (s, err))
bad = os.path.join(work, 'bad.rec')
with open(bad, 'wb') as f:
    f.write(b'xx')
s, out, err = run('--graph-replay=' + bad, lines, 3)
check('bad record', s == 1 and 'no record of a graph' in err, (s, err))

# --graph-tap: the last values of the edges of numbers in the live lines
live = os.path.join(work, 'record_live.json')
s, out, err = run('--graph-live=' + live, '--graph-tap', lines, 5)
check('tap status', (s, err) == (0, ''), (s, err))
with open(live) as f:
    last = json.loads(f.read().strip().split('\n')[-1])
taps = [e['last'] for e in last['edges'] if 'last' in e]
check('tap values', any(len(t) == 4 for t in taps) and all(isinstance(v, int) for t in taps for v in t), taps)

if fails:
    print('graph_record_check: %d of %d checks failed' % (len(fails), count))
    sys.exit(1)
print('graph_record_check: %d checks passed' % count)
