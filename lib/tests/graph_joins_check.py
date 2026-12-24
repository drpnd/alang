#!/usr/bin/env python3
"""Check the parts of lib/graph.al that join edges, make windows and know
time, with the program of graph_joins_test.al:

  python3 graph_joins_check.py PROGRAM DIR PORT

DIR is a directory for files, PORT and PORT + 1 are free ports of this
machine.
"""
import os, socket, subprocess, sys, time

prog, work, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
fails, count = [], 0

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
    """NAME VALUE lines as a dict of lists, in their order"""
    d = {}
    for line in out.split('\n'):
        if line:
            name, v = line.split(' ')
            d.setdefault(name, []).append(int(v))
    return d

def joins(n):
    v = list(range(n))
    want = {
        'zip': [x * 1000 + 2 * x for x in v],
        'zip_p': [(x + 1) * 1000 + x for x in v],
        'window': [sum(v[i:i + 4]) for i in range(0, n, 4)],
        'window_p': [sum(x * 10 + 3 for x in v[i:i + 3]) for i in range(0, n, 3)],
        'window_f': [int(sum(x * 0.5 for x in v[i:i + 5]) * 2) for i in range(0, n, 5)],
    }
    if n > 0:
        last = n - 1
        want['combine'] = [last * 1000 + b for b in range(4)]
        want['combine_p'] = [last * 1000 + 2 * b for b in range(3)]
        want['join'] = [a * 1000 + b for b in range(6) for a in v if a % 3 == b % 3]
        kept = v[-2:]
        want['join_p'] = [a * 10 + k for k in range(2) for a in kept if a % 2 == k]
    return want

for n in (10, 1, 0, 100, 1000):
    for _ in range(3):
        s, out, err = run('joins', n)
        got = lines(out)
        want = joins(n)
        for name in sorted(set(want) | set(got)):
            w, g = want.get(name, []), got.get(name, [])
            if name in ('zip', 'zip_p', 'window', 'window_p', 'window_f', 'combine', 'combine_p'):
                ok = g == w
            else:
                ok = sorted(g) == sorted(w)
            check('joins %d %s' % (n, name), ok, (g, w))
        check('joins %d status' % n, (s, err) == (0, ''), (s, err))

# time: values at 20 ms, 0 1 2, then 8 9 after a pause of 120 ms
for _ in range(3):
    t0 = time.time()
    s, out, err = run('time')
    took = time.time() - t0
    got = lines(out)
    check('time status', (s, err) == (0, ''), (s, err))
    check('time ticks', got.get('ticks') == [0, 11, 22, 33, 44], got.get('ticks'))
    q = got.get('timeout', [])
    check('time timeout', [x for x in q if x >= 0] == [0, 1, 2, 8, 9] and q[:3] == [0, 1, 2]
          and q[-2:] == [8, 9] and 1 <= q.count(-1) <= 3, q)
    check('time debounce', got.get('debounce') == [2, 9], got.get('debounce'))
    w = got.get('window_ms', [])
    check('time window_ms', sum(w) == 5020 and len(w) >= 2, w)
    check('time took', 0.15 < took < 5, took)

# lines from a file and from the standard input
path = os.path.join(work, 'joins_lines.txt')
with open(path, 'wb') as f:
    f.write(b'one\ntwo2\n\nthree\r\nlast')
s, out, err = run('lines', path)
check('lines', (s, lines(out).get('line'), err) == (0, [3, 4, 0, 5, 4], ''), (s, out, err))
with open(path, 'wb') as f:
    f.write(b'')
s, out, err = run('lines', path)
check('lines empty', (s, out, err) == (0, '', ''), (s, out, err))
s, out, err = run('lines', os.path.join(work, 'nothing.txt'))
check('lines no file', s == 1 and 'cannot open the file' in err, (s, err))

# datagrams: the program as the source and as the sink
p = subprocess.Popen([prog, 'udp', str(port)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
time.sleep(0.4)
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
for v in (5, 6):
    u.sendto(v.to_bytes(8, 'little'), ('127.0.0.1', port))
u.sendto((7).to_bytes(8, 'little') + (8).to_bytes(8, 'little'), ('127.0.0.1', port))
time.sleep(0.3)
s, out, err = run('send', port)
check('udp send status', (s, err) == (0, ''), (s, err))
time.sleep(0.3)
p.kill()
out = p.communicate()[0].decode()
check('udp', lines(out).get('udp') == [5, 6, 7, 8, 0, 7, 14], out)

# connections: every one to a copy that spawn starts
p = subprocess.Popen([prog, 'listen', str(port + 1)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
time.sleep(0.4)
answers = []
for _ in range(3):
    try:
        c = socket.create_connection(('127.0.0.1', port + 1), timeout=5)
        answers.append(c.makefile('rb').read())
        c.close()
    except OSError as e:
        answers.append(str(e))
p.kill()
p.communicate()
check('listen', answers == [b'hello\n'] * 3, answers)

if fails:
    print('graph_joins_check: %d of %d checks failed' % (len(fails), count))
    sys.exit(1)
print('graph_joins_check: %d checks passed' % count)
