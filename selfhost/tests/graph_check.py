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
PARTS = {'source', 'sink', 'map', 'filter', 'reduce', 'broadcast', 'merge', 'delay', 'scan',
         'concat', 'split', 'route', 'zip', 'combine_latest', 'join', 'ticks', 'window',
         'window_ms', 'timeout', 'debounce'}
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
    if g.get('alang_graph') != 2:
        fail(where, 'no "alang_graph": 2')
        return
    for k in ('program', 'files', 'functions', 'globals', 'graphs', 'routes',
              'channels'):
        if k not in g:
            fail(where, 'no "%s"' % k)
            return
    nfiles = len(g['files'])
    # the prelude is a text of the compiler, in "texts" (FORMAT.md)
    if 'prelude' not in g['files'] or 'prelude' not in g.get('texts', {}):
        fail(where, 'no "prelude" in "files" and "texts"')
    for t in g.get('texts', {}):
        if t not in g['files']:
            fail(where, 'the text %r is of no file' % t)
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
    kinds = {f['name']: f['kind'] for f in g['functions']}
    with_params = {gr['name'] for gr in g['graphs'] if gr.get('params')}
    if sum(1 for gr in g['graphs'] if gr.get('main')) > 1:
        fail(where, 'more than one graph of the program')
    for gr in g['graphs']:
        gw = '%s: graph %s' % (where, gr.get('name'))
        if 'kind' in gr:
            fail(gw, 'a kind: %r' % gr['kind'])
        if gr.get('main') and gr.get('params'):
            fail(gw, 'the graph of the program has parameters')
        for n in gr['nodes']:
            k = n.get('kind')
            if k == 'part':
                if n['fn'] not in PARTS:
                    fail(gw, 'part %r' % n['fn'])
            elif k == 'route':
                if n['fn'] not in [r['name'] for r in g['routes']]:
                    fail(gw, 'route %r' % n['fn'])
            elif k == 'graph':
                if n['fn'] not in with_params:
                    fail(gw, 'node %r is no graph with parameters' % n['fn'])
            elif k in ('coro', 'fn'):
                if kinds.get(n['fn']) != k:
                    fail(gw, 'node %r is a %s, not a %r' % (n['fn'], k, kinds.get(n['fn'])))
            else:
                fail(gw, 'node %r of kind %r' % (n['fn'], k))
            if 'spawn' in n:
                # spawn NAME: a coroutine or a graph, which reads one edge,
                # on a host or on a group of hosts
                if n['spawn'] != 1 or k not in ('coro', 'graph') or len(n.get('reads', [])) != 1 \
                        or n.get('group') not in (None, 1):
                    fail(gw, 'spawn %r of kind %r, reads %r' % (n['fn'], k, n.get('reads')))
            for c in n.get('reads', []) + n.get('writes', []):
                if c not in gr['edges']:
                    fail(gw, 'port %r' % c)
        for c in gr['edges']:
            if not 0 <= c < nchan or g['channels'][c].get('via') != 'edge' \
                    or g['channels'][c].get('graph') != gr['name']:
                fail(gw, 'edge %r' % c)
        read = {c for n in gr['nodes'] for c in n.get('reads', [])}
        written = {c for n in gr['nodes'] for c in n.get('writes', [])}
        seen_out = False
        for k, p in enumerate(gr.get('params', [])):
            if 'name' not in p or 'type' not in p:
                fail(gw, 'parameter %d: %r' % (k, p))
                continue
            if p['type'].startswith('chan<') or p['type'].startswith('stream<'):
                c = p.get('edge')
                if c not in gr['edges'] or g['channels'][c].get('param') != k \
                        or g['channels'][c]['name'] != p['name'] or 'cap' in g['channels'][c]:
                    fail(gw, 'parameter %s: its edge %r' % (p['name'], c))
                    continue
                if p.get('way') == 'in':
                    if c not in read or c in written or seen_out:
                        fail(gw, 'parameter %s is read' % p['name'])
                elif p.get('way') == 'out':
                    seen_out = True
                    if c not in written or c in read:
                        fail(gw, 'parameter %s is written' % p['name'])
                else:
                    fail(gw, 'parameter %s: way %r' % (p['name'], p.get('way')))
            elif 'edge' in p or 'way' in p:
                fail(gw, 'parameter %s is no edge' % p['name'])
        for c in gr['edges']:
            if 'param' in g['channels'][c] and not any(p.get('edge') == c for p in gr.get('params', [])):
                fail(gw, 'edge %r says that it is a parameter' % c)
    for r in g['routes']:
        for a in r['arms']:
            if a['to'] not in names:
                fail(where, 'route %s: handler %r' % (r['name'], a['to']))
    checks(g, where, names)
    places(g, where)


def checks(g, where, names):
    """What the checks of the compiler found ("checks" in FORMAT.md): the
    contracts, the claims of the prover, the secrets and the graphs that
    may wait for ever, each of a function or a graph that the file has."""
    c = g.get('checks')
    if c is None:
        fail(where, 'no "checks"')
        return
    for k in ('contracts', 'claims', 'secrets', 'waits'):
        if not isinstance(c.get(k), list):
            fail(where, 'checks: no list "%s"' % k)
            return
    words = ('requires', 'ensures', 'invariant', 'decreases', 'assert', 'secret')
    for x in c['contracts']:
        if x.get('function') not in names or x.get('kind') not in words \
                or not isinstance(x.get('line'), int) or not isinstance(x.get('text'), str):
            fail(where, 'checks: contract %r' % x)
    for x in c['claims']:
        if (x.get('function') and x['function'] not in names) or not isinstance(x.get('what'), str) \
                or x.get('answer') not in ('proved', 'does not hold', 'not proved'):
            fail(where, 'checks: claim %r' % x)
    for x in c['secrets']:
        if x.get('function') not in names or not isinstance(x.get('params'), list):
            fail(where, 'checks: secrets %r' % x)
    graphs = {gr['name'] for gr in g['graphs']}
    for x in c['waits']:
        if x.get('graph') not in graphs or x.get('waits') not in ('room', 'value') \
                or not isinstance(x.get('node'), str) or not (x.get('edge') or x.get('from') or x.get('to')):
            fail(where, 'checks: wait %r' % x)
    # whether each graph gives the same output in every run
    if [x.get('graph') for x in c.get('repeat', [])] != [gr['name'] for gr in g['graphs']]:
        fail(where, 'checks: repeat is not one for each graph')
    for x in c.get('repeat', []):
        gr = next((y for y in g['graphs'] if y['name'] == x.get('graph')), None)
        if x.get('repeatable') not in (True, False) or (x['repeatable'] is False and not x.get('why')) \
                or ('node' in x and not (gr and 0 <= x['node'] < len(gr['nodes']))):
            fail(where, 'checks: repeat %r' % x)


def places(g, where):
    """The places in the files (bytes from the start) of the parts of a
    graph block and of the capacities of __chan_create hold what they say.
    The files are read relative to this directory."""
    texts = {}

    def text(i):
        if i not in texts:
            inner = g.get('texts', {}).get(g['files'][i])
            if inner is not None:
                texts[i] = inner.encode('utf-8')
                return texts[i]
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
        gw = '%s: graph %s' % (where, gr['name'])
        if not at:
            fail(gw, 'no places')
            continue
        b = text(gr['file'])
        if b is None:
            continue
        for p in gr.get('params', []):
            if cut(b, p.get('at')) != p['name'] or not at['span'][0] < p['at'][0] < at['open']:
                fail(gw, 'parameter %s: its place holds %r' % (p['name'], cut(b, p.get('at'))))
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

    # The server of Gemma 4, a graph (srv_graph): listeners that yield the
    # connections, spawn srv_conn for each, the edge jobs to the model, the
    # answer back on a channel in a field of the job, a team of threads.
    g = Graph(d + '/gemma4_fast.json')
    news = g.chan('.news')
    gr = [x for x in g.g['graphs'] if x['name'] == 'srv_graph']
    g.expect('one graph srv_graph, with three values as parameters',
             len(gr) == 1 and [(p['name'], p.get('edge')) for p in gr[0].get('params', [])]
             == [('nhosts', None), ('conns', None), ('clock', None)])
    if gr:
        gr = gr[0]
        by = {n['fn']: n for n in gr['nodes']}
        g.expect('srv_graph: srv_listen, spawn srv_conn, srv_model, srv_clock',
                 [(n['fn'], n['kind'], n.get('spawn')) for n in gr['nodes']]
                 == [('srv_listen', 'coro', None), ('srv_conn', 'coro', 1),
                     ('srv_model', 'coro', None), ('srv_clock', 'coro', None)])
        ch = {g.g['channels'][e]['name']: g.g['channels'][e] for e in gr['edges']}
        g.expect('srv_graph: came of *SrvPeer (16), jobs of *SrvJob (256)',
                 {k: (c.get('type'), c.get('cap')) for k, c in ch.items()}
                 == {'came': ('*SrvPeer', '16'), 'jobs': ('*SrvJob', '256')})
        if len(by) == 4 and set(ch) == {'came', 'jobs'}:
            came, jobs = ch['came']['id'], ch['jobs']['id']
            g.expect('srv_listen, one for each host, writes came',
                     by['srv_listen']['writes'] == [came] and by['srv_listen'].get('copies') == 'nhosts')
            g.expect('spawn srv_conn reads came, writes jobs, at most conns at once',
                     by['srv_conn']['reads'] == [came] and by['srv_conn']['writes'] == [jobs]
                     and by['srv_conn'].get('copies') == 'conns')
            g.expect('srv_model reads jobs', by['srv_model']['reads'] == [jobs])
            g.expect('srv_chat sends to the edge jobs',
                     any(jobs in s.get('chan', []) for s, _ in g.steps('srv_chat', op='send')))
            g.expect('srv_model takes the edge jobs in its loop',
                     any(jobs in s.get('chan', []) and loop for s, loop in g.steps('srv_model', op='recv')))
    if news:
        g.expect('.news: a field, capacity 1, made in srv_job_new',
                 news['via'] == 'field' and news.get('cap') == '1'
                 and news.get('fn') == 'srv_job_new')
        g.expect('srv_notify sends to .news',
                 any(news['id'] in s.get('chan', []) for s, _ in g.steps('srv_notify', op='send')))
        g.expect('srv_conn receives from .news',
                 any(news['id'] in s.get('chan', []) for s, _ in g.steps('srv_conn', op='recv')))
    g.expect('srv_listen waits for its socket',
             any(s.get('on') == 'sfd' for s, _ in g.steps('srv_listen', op='io', name='__io_wait')))
    g.expect('srv_serve runs the graph srv_graph, a function too',
             g.steps('srv_serve', call='srv_graph') and g.steps('srv_graph', call='srv_graph.graph'))
    g.expect('team_start starts team_worker threads in a loop',
             any(loop for s, loop in g.steps('team_start', op='thread', fn='team_worker')))
    g.expect('job_run wakes g_team', g.steps('job_run', op='wake', on='g_team'))
    g.expect('team_worker waits on g_team', g.steps('team_worker', op='wait', on='g_team'))
    g.expect('srv_model yields', g.steps('srv_model', op='yield'))
    g.expect('srv_conn is a coroutine in lib/llm/serve.al',
             g.fn['srv_conn']['kind'] == 'coro'
             and g.g['files'][g.fn['srv_conn']['file']] == 'lib/llm/serve.al')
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
             == [[('source', 'part', '"stdin"', [], [0]), ('double', 'fn', None, [0], [1]),
                  ('sink', 'part', '"stdout"', [1], [])]])
    g.expect('it is the graph of the program',
             [x.get('main') for x in g.g['graphs']] == [1])
    # Graphs with parameters, which are nodes of other graphs.
    g = Graph(d + '/graph_nest_test.json')
    by = {x['name']: x for x in g.g['graphs']}
    g.expect('six graphs, and nest is the one that runs',
             list(by) == ['stage', 'feed', 'lane', 'report', 'risk', 'nest']
             and [x['name'] for x in g.g['graphs'] if x.get('main')] == ['nest'])
    if 'stage' in by and 'nest' in by and 'feed' in by:
        st = by['stage']
        g.expect('stage(from, to, k) reads from and writes to',
                 [(p['name'], p['type'], p.get('way')) for p in st['params']]
                 == [('from', 'chan<i64>', 'in'), ('to', 'chan<i64>', 'out'), ('k', 'i64', None)])
        g.expect('stage: square is a function, scale a coroutine with the argument k',
                 [(n['fn'], n['kind'], n.get('args')) for n in st['nodes']]
                 == [('square', 'fn', None), ('scale', 'coro', 'k')])
        if len(st['params']) == 3 and len(st['nodes']) == 2:
            g.expect('stage: square reads the parameter from, scale writes the parameter to',
                     st['nodes'][0]['reads'] == [st['params'][0]['edge']]
                     and st['nodes'][1]['writes'] == [st['params'][1]['edge']])
            g.expect('scale sends to the parameter to of stage',
                     any(st['params'][1]['edge'] in s.get('chan', []) for s, _ in g.steps('scale', op='send')))
        g.expect('feed: numbers, then the graph stage with the argument 2',
                 [(n['fn'], n['kind'], n.get('args')) for n in by['feed']['nodes']]
                 == [('numbers', 'coro', 'n'), ('stage', 'graph', '2')])
        g.expect('nest: four nodes that are graphs, feed on the host left, copies of lane',
                 [(n['fn'], n['kind']) for n in by['nest']['nodes']]
                 == [('feed', 'graph'), ('lane', 'graph'), ('report', 'graph'), ('risk', 'graph')]
                 and by['nest']['nodes'][0].get('host') == 'left'
                 and by['nest']['nodes'][1].get('copies') == 'lanes')

    # Structs on edges, a route of the program as a node.
    g = Graph(d + '/graph_records.json')
    gr = g.g['graphs'][0] if g.g['graphs'] else {'nodes': [], 'edges': []}
    g.expect('graph_records: orders, filter, bill, the route price, merge, reduce, describe, sink',
             [(n['fn'], n['kind']) for n in gr['nodes']]
             == [('orders', 'coro'), ('filter', 'part'), ('bill', 'fn'), ('price', 'route'),
                 ('merge', 'part'), ('reduce', 'part'), ('describe', 'fn'), ('sink', 'part')])
    g.expect('graph_records: its edges carry Order, Line, f64, Total and string',
             {g.g['channels'][e].get('type') for e in gr['edges']}
             == {'Order', 'Line', 'f64', 'Total', 'string'})

    # spawn: a new copy of the graph steps for every number, at most 8 at
    # once; a new echo for every connection
    g = Graph(d + '/graph_spawn.json')
    by = {x['name']: x for x in g.g['graphs']}
    if 'main' in by and 'steps' in by:
        m = by['main']['nodes']
        g.expect('graph_spawn: numbers, then spawn steps[8], then reduce and show',
                 [(n['fn'], n['kind'], n.get('spawn'), n.get('copies')) for n in m]
                 == [('numbers', 'coro', None, None), ('steps', 'graph', 1, '8'),
                     ('reduce', 'part', None, None), ('show', 'fn', None, None)])
        if len(m) == 4:
            counts = [e for e in by['main']['edges'] if g.g['channels'][e]['name'] == 'counts']
            g.expect('graph_spawn: spawn steps reads the numbers and writes counts',
                     m[1]['reads'] == m[0]['writes'] and m[1]['writes'] == counts and len(counts) == 1)
        st = by['steps']
        g.expect('graph_spawn: steps writes out, and takes n',
                 [(p['name'], p.get('way')) for p in st['params']] == [('out', 'out'), ('n', None)])
        g.expect('graph_spawn: label sends to the parameter out of steps',
                 any(st['params'][0]['edge'] in s.get('chan', []) for s, _ in g.steps('label', op='send')))
    else:
        g.expect('graph_spawn: the graphs main and steps', False)
    g = Graph(d + '/tcp_echo_spawn.json')
    m = g.g['graphs'][0]['nodes'] if g.g['graphs'] else []
    g.expect('tcp_echo_spawn: connections yields, spawn echo writes no edge',
             [(n['fn'], n['kind'], n.get('spawn'), len(n['writes'])) for n in m]
             == [('connections', 'coro', None, 1), ('echo', 'coro', 1, 0)])
    g.expect('tcp_echo_spawn: echo waits for its socket', g.steps('echo', op='io'))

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
