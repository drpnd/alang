#!/usr/bin/env python3
"""Checks of the graph that `parser --emit-graph` writes
(tools/graphview/FORMAT.md), for run_graph_tests.sh.

    graph_check.py form FILE.json...   every graph is well formed
    graph_check.py facts DIR           the graphs of some examples, in DIR
                                       as NAME.json, hold what their code does

Prints one line for each failure and exits with 1 when there is one.
"""

import json
import sys

STEP_KINDS = ('call', 'op', 'loop', 'branch', 'closure')
OPS = {'chan', 'send', 'recv', 'close', 'coro', 'spawn', 'run', 'resume',
       'yield', 'thread', 'par', 'wait', 'wake', 'io', 'await'}
VIAS = {'global', 'memory', 'field', 'local', 'edge', 'param', 'result'}
PARTS = {'source', 'sink', 'map', 'filter', 'reduce', 'broadcast', 'merge',
         'concat', 'split', 'route'}
FAILS = []


def fail(where, what):
    FAILS.append('%s: %s' % (where, what))


def steps_of(body):
    """Every step of a body, those in loops, arms and closures too, with
    whether it is in a loop."""
    def walk(steps, loop):
        for s in steps:
            yield s, loop
            if 'body' in s:
                yield from walk(s['body'], loop or 'loop' in s)
            for arm in s.get('arms', []):
                yield from walk(arm, loop)
    return list(walk(body, False))


def form(path):
    with open(path, encoding='utf-8') as f:
        g = json.load(f)
    where = path
    if g.get('alang_graph') != 1:
        fail(where, 'no "alang_graph": 1')
        return
    for k in ('program', 'files', 'functions', 'globals', 'graphs', 'routes',
              'channels'):
        if k not in g:
            fail(where, 'no "%s"' % k)
            return
    nfiles = len(g['files'])
    names = set()
    nchan = len(g['channels'])
    for i, c in enumerate(g['channels']):
        if c.get('id') != i:
            fail(where, 'channel %d has id %r' % (i, c.get('id')))
        if c.get('via') not in VIAS:
            fail(where, 'channel %d: via %r' % (i, c.get('via')))
        if 'file' in c and not 0 <= c['file'] < nfiles:
            fail(where, 'channel %d: file %r' % (i, c['file']))
    for f in g['functions']:
        fw = '%s: %s' % (where, f.get('name'))
        if f['name'] in names:
            fail(fw, 'twice')
        names.add(f['name'])
        if f.get('kind') not in ('fn', 'coro', 'kernel', 'extern'):
            fail(fw, 'kind %r' % f.get('kind'))
        if f['kind'] != 'extern':
            if not 0 <= f.get('file', -1) < nfiles:
                fail(fw, 'file %r' % f.get('file'))
            if not 0 < f.get('line', 0) <= f.get('end', 0):
                fail(fw, 'line %r, end %r' % (f.get('line'), f.get('end')))
        for s, _ in steps_of(f.get('body', [])):
            kinds = [k for k in STEP_KINDS if k in s]
            if len(kinds) != 1:
                fail(fw, 'a step of kinds %r: %r' % (kinds, s))
                continue
            if not isinstance(s.get('line'), int) or s['line'] <= 0:
                fail(fw, 'a step with line %r' % s.get('line'))
            if 'op' in s and s['op'] not in OPS:
                fail(fw, 'op %r' % s['op'])
            for c in s.get('chan', []):
                if not 0 <= c < nchan:
                    fail(fw, 'channel %r of a step' % c)
            if 'branch' in s and not s.get('arms'):
                fail(fw, 'a branch with no arms')
            if ('loop' in s or 'closure' in s) and not s.get('body'):
                fail(fw, 'an empty %s' % kinds[0])
    for s_name in [s['fn'] for f in g['functions']
                   for s, _ in steps_of(f.get('body', [])) if 'fn' in s]:
        if s_name not in names:
            fail(where, 'a step runs %r, which is not a function' % s_name)
    for gr in g['graphs']:
        if gr.get('kind') == 'coro':
            for n in gr['nodes']:
                if n.get('kind') == 'part':
                    if n['fn'] not in PARTS:
                        fail(where, 'graph %s: part %r' % (gr['name'], n['fn']))
                elif n.get('kind') == 'route':
                    if n['fn'] not in [r['name'] for r in g['routes']]:
                        fail(where, 'graph %s: route %r' % (gr['name'], n['fn']))
                elif n['fn'] not in names:
                    fail(where, 'graph %s: node %r' % (gr['name'], n['fn']))
                for c in n.get('reads', []) + n.get('writes', []):
                    if c not in gr['edges']:
                        fail(where, 'graph %s: port %r' % (gr['name'], c))
            for c in gr['edges']:
                if not 0 <= c < nchan or g['channels'][c].get('via') != 'edge':
                    fail(where, 'graph %s: edge %r' % (gr['name'], c))
        else:
            fail(where, 'graph kind %r' % gr.get('kind'))
    for r in g['routes']:
        for a in r['arms']:
            if a['to'] not in names:
                fail(where, 'route %s: handler %r' % (r['name'], a['to']))
    places(g, where)


def places(g, where):
    """The places in the files (bytes from the start) of the parts of a
    graph block and of the capacities of __chan_create hold what they say.
    The files are read relative to this directory."""
    texts = {}

    def text(i):
        if i not in texts:
            try:
                with open(g['files'][i], 'rb') as f:
                    texts[i] = f.read()
            except OSError:
                texts[i] = None
        return texts[i]

    def cut(b, p):
        if not (isinstance(p, list) and len(p) == 2 and 0 <= p[0] <= p[1] <= len(b)):
            return None
        return b[p[0]:p[1]].decode('utf-8', 'replace')
    for gr in g['graphs']:
        at = gr.get('at')
        if gr.get('kind') != 'coro' or not at:
            continue
        gw = '%s: graph %s' % (where, gr['name'])
        b = text(gr['file'])
        if b is None:
            continue
        span = cut(b, at['span'])
        if not span or not span.startswith('graph') or not span.endswith('}') \
                or b[at['open'] - 1:at['open']] != b'{' or b[at['close']:at['close'] + 1] != b'}':
            fail(gw, 'the places of the block')
            continue
        for k, st in enumerate(at['stmts']):
            if st[0] not in ('edge', 'let', 'chain') or not at['open'] <= st[1] < st[2] <= at['close']:
                fail(gw, 'statement %d: %r' % (k, st))
        for n in gr['nodes']:
            a = n.get('at')
            if not a:
                fail(gw, 'node %s has no places' % n['fn'])
                continue
            st = at['stmts'][a['stmt']] if 0 <= a.get('stmt', -1) < len(at['stmts']) else None
            if not st or st[0] != 'chain' or not st[1] <= a['span'][0] <= a['span'][1] <= st[2]:
                fail(gw, 'node %s: not in its statement' % n['fn'])
            if cut(b, a['name']) != n['fn']:
                fail(gw, 'node %s: its name is %r' % (n['fn'], cut(b, a['name'])))
            for key, first, last in (('host', '@', '/'), ('copies', '[', ']'), ('args', '(', ')')):
                if key in a:
                    t = cut(b, a[key]) or ''
                    if not (t.startswith(first) and t.endswith(last)):
                        fail(gw, 'node %s: its %s is %r' % (n['fn'], key, t))
    for c in g['channels']:
        a = c.get('at')
        if c.get('via') != 'edge' or not a:
            continue
        b = text(c['file'])
        if b is None:
            continue
        cw = '%s: edge %s' % (where, c['name'] or c['id'])
        for u in a.get('uses', []):
            if cut(b, u) != c['name']:
                fail(cw, 'a use is %r' % cut(b, u))
        if 'name' in a:
            if cut(b, a['name']) != c['name'] or cut(b, a['type']) != c['type'] \
                    or b[a['after'] - 1:a['after']] != b'>':
                fail(cw, 'its declaration: %r %r' % (cut(b, a['name']), cut(b, a['type'])))
            if 'size' in a and cut(b, a['size']) != c['cap']:
                fail(cw, 'its size is %r' % cut(b, a['size']))
    for f in g['functions']:
        for s, _ in steps_of(f.get('body', [])):
            if 'cap_at' not in s:
                continue
            b = text(f['file'])
            t = cut(b, s['cap_at']) if b is not None else ''
            cap = s.get('cap', '')
            if b is not None and (not t or not t.strip() or (cap.isdigit() and t != cap)):
                fail('%s: %s' % (where, f['name']), 'the capacity at line %d is %r' % (s['line'], t))


class Graph:
    def __init__(self, path):
        with open(path, encoding='utf-8') as f:
            self.g = json.load(f)
        self.path = path
        self.fn = {f['name']: f for f in self.g['functions']}

    def chan(self, name):
        cs = [c for c in self.g['channels'] if c['name'] == name]
        if len(cs) != 1:
            fail(self.path, '%d channels named %s' % (len(cs), name))
            return None
        return cs[0]

    def steps(self, func, **want):
        """The steps of function func that have the fields of want."""
        f = self.fn.get(func)
        if f is None:
            fail(self.path, "no function " + func)
            return []
        out = []
        for s, loop in steps_of(f.get('body', [])):
            if all(s.get(k) == v for k, v in want.items()):
                out.append((s, loop))
        return out

    def expect(self, what, ok):
        if not ok:
            fail(self.path, what)


def facts(d):
    # Channels made in main and given to coroutines.
    g = Graph(d + '/channel_coro_pipeline.json')
    ch1 = g.chan('ch1')
    if ch1:
        g.expect('ch1: local of main, capacity 8',
                 ch1['via'] == 'local' and ch1.get('fn') == 'main'
                 and ch1.get('cap') == '8')
        i = ch1['id']
        g.expect('generator sends on ch1',
                 any(i in s.get('chan', []) for s, _ in g.steps('generator', op='send')))
        g.expect('doubler receives from ch1',
                 any(i in s.get('chan', []) for s, _ in g.steps('doubler', op='recv')))
    g.expect('main makes coroutines of generator and doubler',
             {s['fn'] for s, _ in g.steps('main', op='coro')} == {'generator', 'doubler'})
    g.expect('main resumes generator in a loop',
             any(loop for s, loop in g.steps('main', op='resume', fn='generator')))

    # The server of Gemma 4: a global channel, a channel in a field of a
    # struct, a listener that spawns connections, a team of threads.
    g = Graph(d + '/gemma4_fast.json')
    jobs, news = g.chan('g_srv_jobs'), g.chan('.news')
    if jobs:
        g.expect('g_srv_jobs: global, capacity 256, made in srv_serve',
                 jobs['via'] == 'global' and jobs.get('cap') == '256'
                 and jobs.get('fn') == 'srv_serve')
        g.expect('srv_chat sends to g_srv_jobs',
                 any(jobs['id'] in s.get('chan', []) for s, _ in g.steps('srv_chat', op='send')))
        g.expect('srv_model receives from g_srv_jobs in its loop',
                 any(jobs['id'] in s.get('chan', []) and loop
                     for s, loop in g.steps('srv_model', op='recv')))
    if news:
        g.expect('.news: a field, capacity 1, made in srv_job_new',
                 news['via'] == 'field' and news.get('cap') == '1'
                 and news.get('fn') == 'srv_job_new')
        g.expect('srv_notify sends to .news',
                 any(news['id'] in s.get('chan', []) for s, _ in g.steps('srv_notify', op='send')))
        g.expect('srv_conn receives from .news',
                 any(news['id'] in s.get('chan', []) for s, _ in g.steps('srv_conn', op='recv')))
    g.expect('srv_listener spawns srv_conn on the scheduler, in a loop',
             any(loop and s.get('sched') == 1
                 for s, loop in g.steps('srv_listener', op='coro', fn='srv_conn')))
    g.expect('srv_listener waits for its socket',
             any(s.get('on') == 'sfd' for s, _ in g.steps('srv_listener', op='io', name='__io_wait')))
    g.expect('srv_serve starts srv_listener and srv_model and runs the scheduler',
             {s['fn'] for s, _ in g.steps('srv_serve', op='coro')} >= {'srv_listener', 'srv_model'}
             and g.steps('srv_serve', op='run'))
    g.expect('team_start starts team_worker threads in a loop',
             any(loop for s, loop in g.steps('team_start', op='thread', fn='team_worker')))
    g.expect('job_run wakes g_team', g.steps('job_run', op='wake', on='g_team'))
    g.expect('team_worker waits on g_team', g.steps('team_worker', op='wait', on='g_team'))
    g.expect('srv_model yields', g.steps('srv_model', op='yield'))
    g.expect('srv_serve writes g_srv_jobs', 'g_srv_jobs' in g.fn['srv_serve'].get('writes', []))
    g.expect('srv_model reads g_srv_jobs', 'g_srv_jobs' in g.fn['srv_model'].get('reads', []))
    g.expect('srv_conn is a coroutine in examples/llm/serve.al',
             g.fn['srv_conn']['kind'] == 'coro'
             and g.g['files'][g.fn['srv_conn']['file']] == 'examples/llm/serve.al')
    g.expect('srv_chat calls srv_job_new', g.steps('srv_chat', call='srv_job_new'))

    # A graph block of coroutines on hosts.
    g = Graph(d + '/mandel.json')
    gr = [x for x in g.g['graphs'] if x['name'] == 'mandel']
    g.expect('one graph mandel', len(gr) == 1)
    if gr:
        gr = gr[0]
        by = {n['fn']: n for n in gr['nodes']}
        g.expect('nodes view, compute, draw', list(by) == ['view', 'compute', 'draw'])
        ch = {g.g['channels'][e]['name']: g.g['channels'][e] for e in gr['edges']}
        g.expect('edges jobs and tiles of msg, capacity 16',
                 set(ch) == {'jobs', 'tiles'}
                 and all(c.get('type') == 'msg' and c.get('cap') == '16' for c in ch.values()))
        if set(by) == {'view', 'compute', 'draw'} and set(ch) == {'jobs', 'tiles'}:
            j, t = ch['jobs']['id'], ch['tiles']['id']
            g.expect('view writes jobs', by['view']['writes'] == [j])
            g.expect('compute reads jobs and writes tiles on a group of workers',
                     by['compute']['reads'] == [j] and by['compute']['writes'] == [t]
                     and by['compute'].get('host') == 'workers' and by['compute'].get('group') == 1)
            g.expect('draw reads tiles on the page',
                     by['draw']['reads'] == [t] and by['draw'].get('host') == 'page')
            g.expect('compute receives from jobs and sends to tiles',
                     any(j in s.get('chan', []) for s, _ in g.steps('compute', op='recv'))
                     and any(t in s.get('chan', []) for s, _ in g.steps('compute', op='send')))
            g.expect('the loop of compute is over jobs',
                     any(s['loop'] == 'in jobs' for s, _ in g.steps('compute') if 'loop' in s))

    # A graph of parts of the library, and routes.
    g = Graph(d + '/pipeline.json')
    g.expect('a graph from the part source through double to the part sink',
             [[(n['fn'], n.get('kind'), n.get('args'), n['reads'], n['writes']) for n in x['nodes']]
              for x in g.g['graphs']]
             == [[('source', 'part', '"stdin"', [], [0]), ('double', None, None, [0], [1]),
                  ('sink', 'part', '"stdout"', [1], [])]])
    g = Graph(d + '/route_firewall.json')
    r = {x['name']: x for x in g.g['routes']}
    g.expect('routes Firewall and ThreatLevel', set(r) == {'Firewall', 'ThreatLevel'})
    if 'Firewall' in r:
        g.expect('Firewall: four conditions and a default',
                 [a.get('when') for a in r['Firewall']['arms']]
                 == ['pkt == 80', 'pkt == 443', 'pkt == 53', 'pkt == 22', None]
                 and r['Firewall']['arms'][-1]['to'] == 'drop_packet')
    g.expect('main calls the route Firewall',
             g.steps('main', call='Firewall', route=1))


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == 'form':
        for p in sys.argv[2:]:
            try:
                form(p)
            except (OSError, ValueError, KeyError, TypeError) as e:
                fail(p, 'cannot read: %s' % e)
    elif len(sys.argv) == 3 and sys.argv[1] == 'facts':
        facts(sys.argv[2])
    else:
        print(__doc__)
        return 2
    for f in FAILS:
        print('FAIL: ' + f)
    return 1 if FAILS else 0


if __name__ == '__main__':
    sys.exit(main())
