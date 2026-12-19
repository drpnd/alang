#!/usr/bin/env python3
"""Check a graph of parts of the library (source, sink, map, ...) and a
route as a node over several hosts and groups of hosts, one with structs
on its edges, one of coroutines that yield, and one with spawn:

  python3 parts_check.py DFVMD DFVM_AS PARTS.dfasm PROG.dfasm PORT RECORDS.dfasm YIELDS.dfasm SPAWNS.dfasm

PARTS.dfasm, RECORDS.dfasm, YIELDS.dfasm and SPAWNS.dfasm are the DFVM
assembly of parts.al, records.al, yields.al and spawns.al.  The script
starts three daemons, on PORT to PORT + 2.
"""
from daemons import *

a = Daemon('a', port)
b = Daemon('b', port + 1)
c = Daemon('c', port + 2)

def right(n):
    squares = [v * v for v in range(n)]
    one = sum(s + 1 for s in squares)
    two = 7 + sum(s // 3 if s % 2 == 0 else s for s in squares if s % 3 == 0)
    return sorted([one, two])

def records(n):
    """what records.al prints for n points"""
    T = 10 ** 15
    pts = [(i * i % 97, i) for i in range(n)]
    through = [(x + 1, y) for x, y in pts if x + 1 > 10]
    top = max([x * 100000 + y for x, y in through] + [0])
    return sorted([T + len(through), 2 * T + sum(x for x, _ in through), 3 * T + top,
                   4 * T + sum(x * 3 + y for x, y in pts)])

def spawns(n):
    """what spawns.al prints for n numbers"""
    T = 10 ** 15
    square = sum(x * v for v in range(n) for x in range(v % 5 + 1))
    return sorted([T + square, 2 * T + square,
                   3 * T + sum(v for v in range(n) if v % 2 == 0),
                   4 * T + sum(v * v + v for v in range(n) if v % 2 == 1),
                   5 * T + sum(x + 1 for v in range(n) for x in range(v % 3 + 1)),
                   6 * T + sum(x + 1 for v in range(n) for x in range(v % 4))])

def yields(n):
    """what yields.al prints for n numbers"""
    evens = [v * v for v in range(n) if v % 2 == 0]
    k = n // 2
    return sorted([2 * sum(evens) + len(evens), k * (k + 1) // 2])

try:
    id = a.load(graph)
    for name, hosts in (
            ('here', {}),
            ('two', {'far': b.place, 'sink': b.place}),
            ('three', {'far': b.place, 'left': c.place}),
            ('groups', {'workers': [b.place, c.place], 'more': [c.place, 'here']}),
            ('all', {'far': b.place, 'left': c.place, 'sink': c.place,
                     'workers': ['here', b.place, c.place], 'more': [b.place]})):
        for args in ([], [0], [1], [1000, 1, 1], [3000, 64, 3], [500, 2, 2]):
            g = Graph(a, id, hosts, [str(x) for x in args]).all()
            n = args[0] if args else 100
            got = sorted(int(x) for x in g.out.split()) if g.out.strip().replace('\n', '').isdigit() else g.out
            check(f'parts_{name}_{args}', got == right(n) and g.end.get('status') == 0 and g.err == '', g.lines[1:])
    d = g.lines[0]['graph']
    check('description', [x['name'] for x in d['nodes']] == ['numbers', 'map', 'broadcast', 'split', 'merge', 'map', 'reduce',
                                                             'filter', 'kind', 'merge', 'reduce', 'sink'], d)

    # structs on the edges: between hosts they are their bytes
    id = a.load(os.path.abspath(sys.argv[6]))
    for name, hosts in (
            ('here', {}),
            ('two', {'far': b.place, 'sink': b.place}),
            ('three', {'far': b.place, 'left': c.place}),
            ('groups', {'workers': [b.place, c.place], 'more': [c.place, 'here']}),
            ('all', {'far': b.place, 'left': c.place, 'sink': c.place,
                     'workers': ['here', b.place, c.place], 'more': [b.place]})):
        for args in ([], [0], [1], [1000, 1, 1], [3000, 64, 3], [500, 2, 2]):
            g = Graph(a, id, hosts, [str(x) for x in args]).all()
            n = args[0] if args else 100
            got = sorted(int(x) for x in g.out.split()) if g.out.strip().replace('\n', '').isdigit() else g.out
            check(f'records_{name}_{args}', got == records(n) and g.end.get('status') == 0 and g.err == '', g.lines[1:])
    d = g.lines[0]['graph']
    check('the edges of structs', {(e['type'], e.get('of')) for e in d['edges']} == {('msg', 'Point'), ('msg', 'Stat'), ('i64', None)}, d)

    # coroutines that yield, also on a group
    id = a.load(os.path.abspath(sys.argv[7]))
    for name, hosts in (
            ('here', {}),
            ('two', {'far': b.place, 'sink': b.place}),
            ('three', {'far': b.place, 'left': c.place}),
            ('groups', {'workers': [b.place, c.place]}),
            ('all', {'far': b.place, 'left': c.place, 'sink': c.place,
                     'workers': ['here', b.place, c.place]})):
        for args in ([], [0], [1], [1000, 1, 1], [3000, 64, 3], [500, 2, 2]):
            g = Graph(a, id, hosts, [str(x) for x in args]).all()
            n = args[0] if args else 100
            got = sorted(int(x) for x in g.out.split()) if g.out.strip().replace('\n', '').isdigit() else g.out
            check(f'yields_{name}_{args}', got == yields(n) and g.end.get('status') == 0 and g.err == '', g.lines[1:])
    d = g.lines[0]['graph']
    check('the nodes that yield', [x['name'] for x in d['nodes']] == ['count', 'parity', 'twice', 'reduce', 'stamps', 'reduce', 'sink'], d)

    # spawn on a host and on a group: a copy for every value, whose
    # results on a group come once with the word that the value is done
    id = a.load(os.path.abspath(sys.argv[8]))
    for name, hosts in (
            ('here', {}),
            ('two', {'far': b.place, 'sink': b.place}),
            ('left', {'left': c.place}),
            ('groups', {'workers': [b.place, c.place]}),
            ('all', {'far': b.place, 'left': c.place, 'sink': c.place,
                     'workers': ['here', b.place, c.place]}),
            ('twice', {'left': b.place, 'workers': [b.place, b.place, c.place]})):
        for args in ([], [0], [1], [1000, 1, 1], [1000, 64, 0], [300, 2, 2], [40, 3, 0, 2]):
            g = Graph(a, id, hosts, [str(x) for x in args]).all()
            n = args[0] if args else 100
            got = sorted(int(x) for x in g.out.split()) if g.out.strip().replace('\n', '').isdigit() else g.out
            check(f'spawns_{name}_{args}', got == spawns(n) and g.end.get('status') == 0 and g.err == '', g.lines[1:])
    d = g.lines[0]['graph']
    check('the spawn nodes', [(x['name'], x['host'], x.get('group', False)) for x in d['nodes'] if x.get('spawn')] ==
          [('square', 'left', False), ('square', 'workers', True), ('parity', 'workers', True),
           ('inner', 'workers', True), ('fan', 'workers', True)], d)
finally:
    finish('parts of the library on hosts', [a, b, c])
sys.exit(1 if fails else 0)
