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
    os.remove(ck('t2'))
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
    check('far file', g.end.get('status') != 0 and 'its files and connections stay on the host of the hub' in text, g.lines[-3:])
    check('far file: no checkpoint', not os.path.exists(ck('far')))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('checkpoints of dfvmd', (hub, left, right))
