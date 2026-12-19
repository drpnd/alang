#!/usr/bin/env python3
"""The compiler on damaged programs:

    python3 selfhost/tests/parser_fuzz.py COMPILER DIR SEED COUNT

Run from the root of the repository.  Takes COUNT programs of the
repository, cuts them off somewhere, or leaves out, doubles, adds or
replaces one to three of their tokens, and compiles them.  The compiler has
to end within 10 seconds of processor time with status 0, or with status 1
and a message.  The programs it fails on stay in DIR; the same SEED makes
the same programs again.  Ends with status 1 when there are any."""

import os
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

compiler, d, seed, count = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])

WHERE = ['examples/*.al', 'lib/tests/*.al', 'selfhost/tests/*.al', 'dfvm/daemon/tests/*.al']
TOKEN = re.compile(r'\s+|//[^\n]*|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\w+'
                   r'|<-|\|>|=>|==|&&|\|\||.', re.S)
ADD = ('( ) { } [ ] , : | || |> = => .. . @ ? - && < > ; _ 0 "s" /* */ let mut if else match fn coro'
       ' graph route struct enum for in while loop return yield chan extern export import'
       ' kernel pub mod').split()


def sources():
    """The programs: those under git, or all that are there."""
    import glob
    found = []
    for w in WHERE:
        found += glob.glob(w)
        if w.startswith('examples'):
            found += glob.glob('examples/*/*.al')
    return sorted(f for f in set(found) if os.path.getsize(f) < 12000)


def damage(text, rnd):
    t = TOKEN.findall(text)
    for _ in range(rnd.choice([1, 1, 1, 2, 3])):
        if not t:
            break
        k = rnd.randrange(len(t))
        way = rnd.randrange(5)
        if way == 0:
            del t[k:]
        elif way == 1:
            del t[k]
        elif way == 2:
            t.insert(k, t[k])
        elif way == 3:
            t.insert(k, ' ' + rnd.choice(ADD) + ' ')
        else:
            t[k] = ' ' + rnd.choice(ADD) + ' '
    return ''.join(t)


def one(i):
    rnd = random.Random(seed * 1000003 + i)
    src = rnd.choice(files)
    with open(src, encoding='utf-8') as f:
        text = damage(f.read(), rnd)
    p = os.path.join(d, '%d.al' % i)
    with open(p, 'w', encoding='utf-8') as f:
        f.write(text)
    args = ['/bin/sh', '-c', 'ulimit -t 10; exec "$@"', 'sh', compiler, p, p + '.out']
    if rnd.random() < 0.3:
        args.append('--emit-graph')
    r = subprocess.run(args, capture_output=True)
    said = r.stdout + r.stderr
    bad = None
    if r.returncode not in (0, 1):
        bad = 'status %d' % r.returncode
    elif r.returncode == 1 and b'error: ' not in said:
        bad = 'status 1 without a message'
    elif len(said) > 50000:
        bad = '%d bytes of messages' % len(said)
    if os.path.exists(p + '.out'):
        os.unlink(p + '.out')
    if bad is None:
        os.unlink(p)
    return bad, src, p


files = sources()
os.makedirs(d, exist_ok=True)
with ThreadPoolExecutor(os.cpu_count() or 1) as pool:
    bad = [x for x in pool.map(one, range(count)) if x[0]]
for why, src, p in bad[:40]:
    print('%s: %s, made of %s' % (p, why, src))
print('%d of %d damaged programs: the compiler ended as it should' % (count - len(bad), count))
sys.exit(1 if bad else 0)
