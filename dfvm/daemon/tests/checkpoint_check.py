#!/usr/bin/env python3
"""Checkpoints of a graph over several daemons (checkpoint.al of the
daemon): a graph that is stopped by a crash of its hub or of another
daemon goes on from its last checkpoint when it is asked for again, and
its file gets each value once.

  python3 checkpoint_check.py DFVMD DFVM_AS CHECKPOINT.dfasm CHECKPOINT_FAR.dfasm PORT

CHECKPOINT_FAR.dfasm (checkpoint_far.al) has a sink of a file on another
daemon, which such a graph refuses.
"""
import json, os, signal, struct, sys, time, traceback
from daemons import *

hub, left, right = Daemon('hub', port), Daemon('left', port + 1), Daemon('right', port + 2)
try:
    id = hub.load(graph)

    def sums(n):
        s, w = 0, []
        for i in range(n):
            s += i * i
            w.append(s)
        return w

    def body(n, work, name='t1', every=1, **more):
        b = {'hosts': {'left': left.place, 'right': right.place}, 'args': [str(n), str(work)],
             'seconds': 120, 'checkpoint': name, 'every': every}
        b.update(more)
        return json.dumps(b).encode()

    def out(name='sums.bin'):
        p = os.path.join(hub.dir, 'files', name)
        d = open(p, 'rb').read() if os.path.exists(p) else b''
        return list(struct.unpack('<%dq' % (len(d) // 8), d))

    def ck(name='t1'):
        return os.path.join(hub.dir, 'checkpoints', name)

    def wait_for(path, seconds=30):
        t = time.time()
        while time.time() - t < seconds and not os.path.exists(path):
            time.sleep(0.05)
        return os.path.exists(path)

    # a run that nothing stops: the sums, and no checkpoint is left
    g = Graph(hub, id, body=body(2000, 100000)).all()
    v = out()
    check('whole', g.end.get('status') == 0 and len(v) == 2000 and v[-1] == sums(2000)[-1], (g.end, len(v)))
    check('whole: no checkpoint left', not os.path.exists(ck()))

    N, WORK = 20000, 3000000
    # the hub is killed after a checkpoint; started again, the graph goes on
    for round in range(2):
        g = Graph(hub, id, body=body(N, WORK))
        check('crash %d: checkpoint' % round, wait_for(ck()), g.lines[:3])
        time.sleep(0.5 + round)
        hub.stop(signal.SIGKILL)
        hub.start()
        g = Graph(hub, id, body=body(N, WORK)).all()
        v = out()
        went_on = [l for l in g.lines if 'checkpoint' in l]
        check('crash %d: went on' % round, went_on and went_on[0].get('from') is True and went_on[0]['checkpoint'] >= 1, g.lines[:6])
        check('crash %d: sums' % round, g.end.get('status') == 0 and len(v) == N and v[-1] == sums(N)[-1], (g.end, len(v), v[-1:]))
        check('crash %d: no checkpoint left' % round, not os.path.exists(ck()))

    # another daemon is killed: the graph stops, and goes on when asked again
    g = Graph(hub, id, body=body(N, WORK))
    check('far: checkpoint', wait_for(ck()))
    time.sleep(1)
    right.stop(signal.SIGKILL)
    g.all()
    check('far: stopped', g.end.get('status') != 0 and os.path.exists(ck()), g.end)
    right.start()
    g = Graph(hub, id, body=body(N, WORK)).all()
    v = out()
    check('far: went on', g.end.get('status') == 0 and len(v) == N and v[-1] == sums(N)[-1] and any('checkpoint' in l for l in g.lines), (g.end, len(v)))

    # other arguments, another name, refusals
    g = Graph(hub, id, body=body(N, WORK, name='t2'))
    check('t2: checkpoint', wait_for(ck('t2')))
    hub.stop(signal.SIGKILL)
    hub.start()
    g = Graph(hub, id, body=body(N + 1, WORK, name='t2'))
    check('other arguments', g.status == 409 and 'other arguments' in g.error, (g.status, getattr(g, 'error', None)))

    # a checkpoint that is damaged: a part cut off, lengths and counts that
    # are wrong, down to what the other daemons kept of their edges (which
    # the hub reads itself).  It is refused, and the hub is there
    # afterwards; it used to read with those lengths, outside the file.
    good = open(ck('t2'), 'rb').read()
    os.remove(ck('t2'))
    u32 = lambda d, at: struct.unpack_from('<I', d, at)[0]
    put32 = lambda d, at, v: d[:at] + struct.pack('<I', v & 0xffffffff) + d[at + 4:]
    put64 = lambda d, at, v: d[:at] + struct.pack('<Q', v & 0xffffffffffffffff) + d[at + 8:]
    desc_at = 16
    args_at = desc_at + 4 + u32(good, desc_at)
    edges_at = args_at + 4 + u32(good, args_at)
    at = edges_at + 4
    edge_at = []
    for e in range(u32(good, edges_at)):
        edge_at.append(at)
        at += 16 + struct.unpack_from('<q', good, at + 8)[0]
    parts_at = at
    at += 4
    kept = []       # of each part: where its name, where the length of what it kept
    for i in range(u32(good, parts_at)):
        blob = at + 4 + u32(good, at)
        kept.append((at, blob))
        at = blob + 4 + u32(good, blob)
    check('damaged: the test reads the file as the hub wrote it', at == len(good) and len(kept) >= 2, (at, len(good), len(kept)))
    cases = [('cut at %d' % n, good[:n]) for n in sorted({0, 3, 15, 16, 20, args_at, args_at + 3, edges_at, edges_at + 4,
                                                           parts_at - 1, parts_at, parts_at + 4, len(good) - 9, len(good) - 1}
                                                          | {b + k for _, b in kept for k in (0, 4, 8, 12, 30)})
             if 0 <= n < len(good)]
    cases.append(('a byte more', good + b'\0'))
    for name, where in (('description', desc_at), ('arguments', args_at)):
        cases.append(('the length of the %s' % name, put32(good, where, 0xffffffff)))
    for v in (0, 1, len(edge_at) + 1, 0xffffffff):
        cases.append(('%d edges' % v, put32(good, edges_at, v)))
    for e, where in enumerate(edge_at):
        count, size = struct.unpack_from('<qq', good, where)
        for v in (count + 1, 1 << 40, -1):
            cases.append(('edge %d: %d values' % (e, v), put64(good, where, v)))
        for v in (size + 8, size + 16, 1 << 62, -8, (1 << 64) - 16):
            cases.append(('edge %d: %d bytes' % (e, v), put64(good, where + 8, v)))
    for v in (len(kept) + 1, 0xffffffff):
        cases.append(('%d parts' % v, put32(good, parts_at, v)))
    for i, (name, blob) in enumerate(kept):
        cases.append(('part %d: the length of its name' % i, put32(good, name, 0xfffffff0)))
        cases.append(('part %d: the length of what it kept' % i, put32(good, blob, 0xfffffff0)))
        n = u32(good, blob)
        if n >= 8:
            cases.append(('part %d: entries without end' % i, put32(good, blob + 8, 0xffffffff)))
            q = blob + 12
            for k in range(u32(good, blob + 8)):
                cases.append(('part %d, entry %d: its length' % (i, k), put32(good, q + 12, 0xfffffff0)))
                if good[q:q + 1] in (b'R', b'W'):
                    cases.append(('part %d, entry %d: values without end' % (i, k), put32(good, q + 8, 0xffffffff)))
                    if u32(good, q + 8) > 0:
                        cases.append(('part %d, entry %d: the length of a value' % (i, k), put32(good, q + 16, 0x7ffffff0)))
                        cases.append(('part %d, entry %d: a value of 4 bytes' % (i, k), put32(good, q + 16, 4)))
                q += 16 + u32(good, q + 12)
    for name, bad in cases:
        open(ck('t2'), 'wb').write(bad)
        try:
            g = Graph(hub, id, body=body(N, WORK, name='t2'))
            check('damaged, ' + name, g.status == 409 and ('the checkpoint is damaged' in g.error or 'no checkpoint of a graph' in g.error
                                                         or 'of another graph' in g.error or 'other arguments' in g.error),
                  (g.status, getattr(g, 'error', None) or g.lines[:2]))
            if g.status != 409:
                g.all()
        except Exception as e:
            check('damaged, ' + name, False, 'the hub: %r' % e)
        if hub.p.poll() is not None:
            check('damaged, %s: the hub is there' % name, False, hub.p.returncode)
            hub.start()
    if os.path.exists(ck('t2')):
        os.remove(ck('t2'))
    # and the checkpoint as it was is one to go on from
    open(ck('t2'), 'wb').write(good)
    g = Graph(hub, id, body=body(N, WORK, name='t2')).all()
    v = out()
    check('damaged: the file as it was', g.end.get('status') == 0 and len(v) == N and v[-1] == sums(N)[-1]
          and any(l.get('from') is True for l in g.lines if 'checkpoint' in l), (g.end, len(v)))
    for b, want in ((body(10, 1, name='../x'), 'checkpoint: a name'),
                    (body(10, 1, every=0), 'every: the seconds'),
                    (body(10, 1, standby=[left.place]), 'a graph with a standby has no checkpoints'),
                    (body(10, 1, direct=True), 'edges directly between daemons')):
        g = Graph(hub, id, body=b)
        check('refused: ' + want, g.status == 400 and want in g.error, (g.status, getattr(g, 'error', None)))

    # a file on another daemon: its part stops the graph
    far = hub.load(plain)
    g = Graph(hub, far, body=json.dumps({'hosts': {'left': left.place}, 'seconds': 20, 'checkpoint': 'far'}).encode()).all()
    text = json.dumps(g.lines)
    check('far file', g.end.get('status') != 0 and 'stays on the machine that starts the graph' in text, g.lines[-3:])
    check('far file: no checkpoint', not os.path.exists(ck('far')))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('checkpoints of dfvmd', (hub, left, right))
