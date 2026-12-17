#!/usr/bin/env python3
"""Check a host of a group (lib/graph.al) with the program of
group_test.al: this script plays the daemon.

  python3 group_check.py PROGRAM
"""
import json, os, random, socket, struct, subprocess, sys

fails, count = [], 0

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:400])

def frame(kind, edge=0, n=0, payload=b''):
    return struct.pack('<IBBHII', len(payload), ord(kind), 0, edge, n, 0) + payload

def item(m):
    return struct.pack('<II', len(m), 0) + m + bytes(-len(m) % 8)

def message(v, j, more):
    return struct.pack(f'<{2 + more}q', v, j, *(v * 4 + j + i for i in range(more)))

# the edges of group_test.al
JOBS, SOME, DONE, COUNT, SUMS = range(5)

class Part:
    """the part of one host"""
    def __init__(self, host, *args):
        self.s, s = socket.socketpair()
        self.s.settimeout(20)
        self.p = subprocess.Popen(['part:' + host, *map(str, args)], executable=sys.argv[1], stdin=s,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        s.close()
        self.buf = b''
        self.graph = json.loads(self.next()[3])
        k, _, _, r = self.next()
        self.readers = struct.unpack(f'<{len(r) // 8}q', r)
        self.send(frame('S', payload=bytes(40)))

    def send(self, data):
        try:
            self.s.sendall(data)
        except OSError:
            pass

    def next(self):
        """the next frame: kind, edge, count, payload; None at the end"""
        while len(self.buf) < 16 or len(self.buf) < 16 + struct.unpack('<I', self.buf[:4])[0]:
            b = self.s.recv(65536)
            if not b:
                return None
            self.buf += b
        n, kind, _, edge, c, _ = struct.unpack('<IBBHII', self.buf[:16])
        f = chr(kind), edge, c, self.buf[16:16 + n]
        self.buf = self.buf[16 + n:]
        return f

    def done(self, f):
        """what a frame V says: the number of the value, and the results"""
        kind, edge, c, p = f
        if kind != 'V':
            return f
        id, at, out = struct.unpack('<q', p[:8])[0], 8, []
        while at < len(p):
            e = struct.unpack('<q', p[at:at + 8])[0]
            if e in (SOME, DONE):
                n = struct.unpack('<I', p[at + 8:at + 12])[0]
                out.append((e, p[at + 16:at + 16 + n]))
                at += 16 + (n + 7) // 8 * 8
            else:
                out.append((e, struct.unpack('<q', p[at + 8:at + 16])[0]))
                at += 16
        check('count', c == len(out), (c, out))
        return id, out

    def end(self):
        out, err = self.p.communicate(timeout=20)
        self.s.close()
        return self.p.returncode, out, err

def want(v, more=0):
    """the results of one number, edge by edge"""
    r = [(SOME if j < v % 3 else DONE, message(v, j, more)) for j in range(v % 4)]
    return sorted(r, key=lambda x: x[0]) + [(COUNT, v)]

# every value is answered with its number and all its results
rnd = random.Random(1)
for copies, size, more in ((1, 1, 0), (2, 4, 0), (4, 2, 5), (3, 64, 1000)):
    p = Part('workers', 1000, size, copies, 0, more)
    check('version', p.graph['version'] == 2 and p.graph['nodes'][1]['group'] is True and 'group' not in p.graph['nodes'][0])
    check('readers', p.readers == (copies, 0, 0, 0, 0), p.readers)
    values = [rnd.randrange(1 << 40) for _ in range(500)]
    at, back, good = 0, {}, True
    while len(back) < len(values):
        # as many as the daemon may have in work there
        n = min(size + copies - (at - len(back)), len(values) - at)
        if n:
            p.send(frame('D', JOBS, n, struct.pack(f'<{n}q', *values[at:at + n])))
            at += n
        id, out = p.done(p.next())
        good = good and id not in back and id < at and sorted(out, key=lambda x: x[0]) == want(values[id], more)
        back[id] = 1
    check(f'results {copies} {size} {more}', good)
    p.send(frame('E', JOBS))
    ends = []
    while ends[-1:] != ['Z']:
        k, e, _, _ = p.next()
        ends.append(k if k == 'Z' else k + str(e))
    check('ends', sorted(ends[:-1]) == ['E1', 'E2', 'E3', 'K0'], ends)
    check('status', p.end() == (0, '', ''))

# messages as values
p = Part('more', 1000, 4, 1, 0, 3)
check('readers more', p.readers == (0, 1, 0, 0, 0), p.readers)
m = [message(v, 1, v % 7) for v in range(5)]
p.send(frame('D', SOME, 5, b''.join(map(item, m))))
check('messages', [p.done(p.next()) for _ in m] == [(i, [(DONE, x)]) for i, x in enumerate(m)])
p.send(frame('E', SOME))
check('ends more', [p.next()[:2] for _ in range(3)] == [('K', SOME), ('E', DONE), ('Z', 0)])
check('status more', p.end() == (0, '', ''))

# a copy that finishes early: the value that it has is done
p = Part('workers', 100, 8, 1, 0, 0, 0, 0, 3)
p.send(frame('D', JOBS, 5, struct.pack('<5q', 1, 2, 3, 4, 5)))
check('early', [p.done(p.next())[0] for _ in range(3)] == [0, 1, 2])
check('early ends', sorted(p.next()[:2] for _ in range(4)) == [('E', SOME), ('E', DONE), ('E', COUNT), ('K', JOBS)])
check('early end', p.next()[0] == 'Z' and p.end() == (0, '', ''))

# nobody reads the results any more
p = Part('workers', 100, 8, 1)
for e in (SOME, DONE, COUNT):
    p.send(frame('K', e))
p.send(frame('D', JOBS, 2, struct.pack('<2q', 3, 7)))
id, out = p.done(p.next())
check('nobody', id == 0 and len(out) <= 4, out)
p.send(frame('E', JOBS))
while (f := p.next()) and f[0] != 'Z':
    pass
check('nobody end', f and p.end() == (0, '', ''))

# what a node on a group must not do, and what breaks
for how, text, status in ((7, 'may send only while it works on a value', 1), (8, 'may send only while it works on a value', 1),
                          (4, 'this number is not wanted', 1), (1, '', 3)):
    p = Part('workers', 100, 8, 1, 0, 0, how, 2)
    p.send(frame('D', JOBS, 3, struct.pack('<3q', 1, 2, 3)) + frame('E', JOBS))
    try:
        while p.next():
            pass
    except OSError:
        pass
    s, out, err = p.end()
    check(f'broken {how}', s == status and text in err, (s, out, err))
for name, f in (('credit', frame('C', JOBS, 1)), ('other edge', frame('D', SUMS, 1, bytes(8))), ('short', frame('D', JOBS, 2, bytes(8)))):
    p = Part('workers', 100, 8, 1)
    p.send(f)
    s, out, err = p.end()
    check('bad ' + name, s == 1 and 'does not fit' in err, (s, out, err))
print(f'groups: {count - len(fails)} checks passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
