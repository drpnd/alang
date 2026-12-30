#!/usr/bin/env python3
"""Check the checkpoints of a whole graph (lib/graph/checkpoint.al):
programs that are killed with SIGKILL at random times and started again
until they end by themselves must give exactly the output of a run that
was never killed; and what cannot go on from a checkpoint is refused with
a message.

  python3 graph_checkpoint_check.py PROGRAM COMPILER DFVM_AS WORK [FLAGS]

PROGRAM is lib/tests/graph_checkpoint_test.al built; the programs of
lib/tests/graph_checkpoint/ are built here, with COMPILER and DFVM_AS
(and the FLAGS of dfvm-as), from the top of the repository.  Each runs in
WORK, the folder of its files.  CK_ROUNDS (2) says how often each one is
run to its end, SEED which kills, CK_DAMAGE (12) how many checkpoints
with bytes changed at random each of four programs is given.
"""
import os, random, shutil, signal, struct, subprocess, sys, time

prog, compiler, dfvm_as, work = [os.path.abspath(a) for a in sys.argv[1:5]]
flags = sys.argv[5:]
root = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
rounds = int(os.environ.get('CK_ROUNDS', '2'))
seed = int(os.environ.get('SEED', str(int(time.time() * 1000) % 1000000)))
rnd = random.Random(seed)
fails, count = [], 0
work = os.path.join(work, 'checkpoint')
if os.path.exists(work):
    shutil.rmtree(work)
os.makedirs(work)

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:800])

def build(src, out):
    r = subprocess.run([compiler, src, out + '.dfasm'], cwd=root, capture_output=True)
    if r.returncode == 0:
        r = subprocess.run([dfvm_as, out + '.dfasm', out, '--exec', *flags], capture_output=True)
    return r.returncode, (r.stdout + r.stderr).decode()

def run(exe, *args, seconds=120, env=None):
    try:
        r = subprocess.run([exe, *args], cwd=work, capture_output=True, timeout=seconds, env=env)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, '', ''

def numbers(path):
    p = os.path.join(work, path)
    d = open(p, 'rb').read() if os.path.exists(p) else b''
    return list(struct.unpack('<%dq' % (len(d) // 8), d))

def remove(*names):
    for n in names:
        p = os.path.join(work, n)
        if os.path.exists(p):
            os.remove(p)

# Run exe until it ends by itself, killed at random times in between: its
# status, its stderr, how often it was killed, and all that it printed.
def killed(exe, args=(), lo=0.3, hi=2.5, env=None):
    kills, printed = 0, []
    while True:
        p = subprocess.Popen([exe, *args], cwd=work, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        try:
            out, err = p.communicate(timeout=rnd.uniform(lo, hi))
            printed.append(out.decode())
            return p.returncode, err.decode(), kills, ''.join(printed)
        except subprocess.TimeoutExpired:
            p.send_signal(signal.SIGKILL)
            out, err = p.communicate()
            printed.append(out.decode())
            kills += 1
            if kills > 100:
                return None, 'killed too often', kills, ''.join(printed)

N = 100000
open(os.path.join(work, 'in.bin'), 'wb').write(b''.join(struct.pack('<q', i) for i in range(1, N + 1)))
LINES = ['line %d' % i for i in range(200000)]
open(os.path.join(work, 'lines.txt'), 'w').write(''.join(s + '\n' for s in LINES))
sq = [i * i for i in range(1, N + 1)]

# --- the program of graph_checkpoint_test.al -------------------------------------

def sums(n):
    s, w = 0, []
    for i in range(n):
        s += i * i
        w.append(s)
    return w

# never killed: its output, and its checkpoint is gone at its end
remove('main.ck', 'sums.bin')
s, out, err = run(prog, '3000')
v = numbers('sums.bin')
check('main whole', (s, err) == (0, '') and len(v) == 3000 and v[-1] == sums(3000)[-1], (s, err, len(v)))
check('main removes its checkpoint', not os.path.exists(os.path.join(work, 'main.ck')))
total_kills = 0
for r in range(rounds):
    remove('main.ck', 'sums.bin')
    s, err, k, out = killed(prog, ('20000',))
    total_kills += k
    v = numbers('sums.bin')
    # with four copies the order of the squares may be another one, but
    # each counts once, and the last sum is that of all
    check('main killed %d' % r, (s, err) == (0, '') and len(v) == 20000 and v[-1] == sums(20000)[-1], (s, err, k, len(v), v[-1:]))
    check('main killed %d: no checkpoint left' % r, not os.path.exists(os.path.join(work, 'main.ck')))
check('main was killed', total_kills > 0, total_kills)

# a checkpoint of other arguments is refused, and so is one of another
# graph; --graph-checkpoint=off writes none
remove('main.ck', 'sums.bin')
p = subprocess.Popen([prog, '20000'], cwd=work, stderr=subprocess.PIPE)
time.sleep(2.5)
p.send_signal(signal.SIGKILL)
p.communicate()
check('main has a checkpoint', os.path.exists(os.path.join(work, 'main.ck')))
s, out, err = run(prog, '30000')
check('other arguments', s == 1 and 'the checkpoint file:main.ck is of a run with other arguments' in err, (s, err))
s, out, err = run(prog, '--graph-checkpoint=file:other.ck,1', '3000')
v = numbers('sums.bin')
check('another place', (s, err) == (0, '') and len(v) == 3000 and v[-1] == sums(3000)[-1] and not os.path.exists(os.path.join(work, 'other.ck')), (s, err))
remove('main.ck')
s, out, err = run(prog, '--graph-checkpoint=off', '20000')
check('off', (s, err) == (0, '') and not os.path.exists(os.path.join(work, 'main.ck')), (s, err))
s, out, err = run(prog, '--graph-checkpoint=file:x.ck,1', '--graph-stats', '20000')
check('stats', s == 0 and 'checkpoints in file:x.ck: ' in err and ' written' in err, (s, err[-400:]))

# --- the programs of lib/tests/graph_checkpoint/ ---------------------------------

def window(v):
    w, s = [], 0
    for i in range(0, N, 10):
        s += sum(sq[i:i + 10])
        w.append(s)
    return v == w

def loop(v):
    w, s = [], 0
    for i in range(1, N + 1):
        s += i
        w.append(s)
    return v == w

SHAPES = [
    ('window', window),
    ('merge', lambda v: v == [sum(sq)]),
    ('ordered', lambda v: v == sq),
    ('one', lambda v: v == sq),
    ('bykey', None),
    ('spawn', lambda v: v == [sum(sq)]),
    ('zip', lambda v: v == [sq[i] * i for i in range(N)]),
    ('ticks', lambda v: v == list(range(300))),
    ('loop', loop),
    ('store', lambda v: v == sq),
]
store_env = dict(os.environ, ALANG_STORE=os.path.join(work, 'objects'))
os.makedirs(os.path.join(work, 'objects'))
built = {}
for name in [n for n, _ in SHAPES] + ['lines', 'store_put']:
    s, log = build('lib/tests/graph_checkpoint/%s.al' % name, os.path.join(work, name))
    check('build ' + name, s == 0, log)
    built[name] = s == 0
if built.get('store_put'):
    s, out, err = run(os.path.join(work, 'store_put'), env=store_env)
    check('store_put', (s, err) == (0, ''), (s, err))

for name, good in SHAPES:
    if not built.get(name):
        continue
    exe = os.path.join(work, name)
    env = store_env if name == 'store' else None
    if good is None:
        # by a key: what each copy counts depends on the key alone, so a run
        # that was never killed gives the same values, in another order
        remove(name + '.ck', name + '.out')
        s, out, err = run(exe, env=env)
        ref = sorted(numbers(name + '.out'))
        check(name + ' whole', (s, err) == (0, '') and len(ref) == N, (s, err))
        good = lambda v, ref=ref: sorted(v) == ref
    kills = 0
    for r in range(rounds):
        remove(name + '.ck', name + '.out')
        s, err, k, out = killed(exe, env=env)
        kills += k
        v = numbers(name + '.out')
        check('%s killed %d' % (name, r), (s, err) == (0, '') and good(v), (s, err, k, len(v), v[:3], v[-3:]))
        check('%s killed %d: no checkpoint left' % (name, r), not os.path.exists(os.path.join(work, name + '.ck')))
    print(name, 'killed', kills, 'times')

# lines of text: the file gets each line once; stdout gets each line, in
# order, and those since the last checkpoint once more after a kill
if built.get('lines'):
    exe = os.path.join(work, 'lines')
    want = [s + '!' for s in LINES]
    for r in range(rounds):
        remove('lines.ck', 'lines.out')
        s, err, k, out = killed(exe, lo=0.2, hi=1.6)
        got = open(os.path.join(work, 'lines.out')).read().split('\n')[:-1]
        check('lines killed %d' % r, (s, err) == (0, '') and got == want, (s, err, k, len(got)))
        shown = out.split('\n')[:-1]
        check('lines killed %d: stdout' % r, set(shown) == set(want) and shown[-1] == want[-1], (k, len(shown)))

# a file that a source reads, and that has changed, is refused
if built.get('ordered'):
    exe = os.path.join(work, 'ordered')
    remove('ordered.ck', 'ordered.out')
    p = subprocess.Popen([exe], cwd=work, stderr=subprocess.PIPE)
    time.sleep(2.5)
    p.send_signal(signal.SIGKILL)
    p.communicate()
    check('ordered has a checkpoint', os.path.exists(os.path.join(work, 'ordered.ck')))
    data = bytearray(open(os.path.join(work, 'in.bin'), 'rb').read())
    data[8] ^= 1
    open(os.path.join(work, 'in2.bin'), 'wb').write(data)
    os.rename(os.path.join(work, 'in.bin'), os.path.join(work, 'in.keep'))
    os.rename(os.path.join(work, 'in2.bin'), os.path.join(work, 'in.bin'))
    s, out, err = run(exe)
    check('a file that changed', s == 1 and 'the file in.bin is not what it was at the checkpoint' in err, (s, err))
    os.rename(os.path.join(work, 'in.keep'), os.path.join(work, 'in.bin'))
    s, out, err = run(exe)
    check('the file as it was', (s, err) == (0, '') and numbers('ordered.out') == sq, (s, err))

# a checkpoint of another graph is refused
if built.get('merge') and built.get('loop'):
    remove('loop.ck', 'merge.ck')
    p = subprocess.Popen([os.path.join(work, 'loop')], cwd=work, stderr=subprocess.PIPE)
    time.sleep(2.5)
    p.send_signal(signal.SIGKILL)
    p.communicate()
    check('loop has a checkpoint', os.path.exists(os.path.join(work, 'loop.ck')))
    s, out, err = run(os.path.join(work, 'merge'), '--graph-checkpoint=file:loop.ck,1')
    check('another graph', s == 1 and 'the checkpoint file:loop.ck is of another graph' in err, (s, err))
    remove('loop.ck')

# --- a checkpoint that is damaged ------------------------------------------------------
#
# A checkpoint that is cut off, or in which a length or a count is not
# what it was, is refused with a message (status 1): the library used to
# read with such a length, outside the file.  Where the damage may leave
# a checkpoint that reads well (other values, another state), the program
# may go on; it never ends by a signal.

REFUSED_CK = ('is damaged, a part of it is missing or not what it was', 'that is no checkpoint of a graph',
              'is of another graph', 'is of a run with other arguments', 'is of another version of the library')

def entries(d):
    """where the count of the arguments is, where that of the entries, and of each entry where it begins"""
    at = 16
    at += 4 + struct.unpack_from('<I', d, at)[0]
    argc_at = at
    argc = struct.unpack_from('<I', d, at)[0]
    at += 4
    for _ in range(argc):
        at += 4 + struct.unpack_from('<I', d, at)[0]
    count_at = at
    n = struct.unpack_from('<I', d, at)[0]
    at += 4
    ents = []
    for _ in range(n):
        ents.append(at)
        at += 16 + struct.unpack_from('<I', d, at + 12)[0]
    return argc_at, count_at, ents, at

def put32(d, at, v):
    return d[:at] + struct.pack('<I', v & 0xffffffff) + d[at + 4:]

def put64(d, at, v):
    return d[:at] + struct.pack('<Q', v & 0xffffffffffffffff) + d[at + 8:]

damage = int(os.environ.get('CK_DAMAGE', '12'))
for name, args in (('main', ('20000',)), ('window', ()), ('zip', ()), ('bykey', ())):
    exe = prog if name == 'main' else os.path.join(work, name)
    if name != 'main' and not built.get(name):
        continue
    ck = os.path.join(work, name + '.ck')
    remove(name + '.ck', name + '.out', 'sums.bin')
    p = subprocess.Popen([exe, *args], cwd=work, stderr=subprocess.PIPE)
    t = time.time()
    while not os.path.exists(ck) and time.time() - t < 20 and p.poll() is None:
        time.sleep(0.02)
    time.sleep(0.3)
    p.send_signal(signal.SIGKILL)
    p.communicate()
    check('damaged %s: has a checkpoint' % name, os.path.exists(ck))
    if not os.path.exists(ck):
        continue
    good = open(ck, 'rb').read()
    argc_at, count_at, ents, end = entries(good)
    check('damaged %s: the test reads the checkpoint as the library wrote it' % name, end == len(good) and len(ents) > 0, (end, len(good), len(ents)))
    # refused: cut off, a byte more, counts and lengths of the file itself
    must = [('cut at %d' % n, good[:n]) for n in sorted({0, 3, 15, 19, 20, argc_at, argc_at + 2, count_at, count_at + 3,
                                                           len(good) - 9, len(good) - 1}
                                                          | {e + k for e in ents for k in (0, 7, 16)}) if 0 <= n < len(good)]
    must.append(('a byte more', good + b'\0'))
    must.append(('arguments without end', put32(good, argc_at, 0xffffffff)))
    if args:
        must.append(('the length of an argument', put32(good, argc_at + 4, 0xfffffff0)))
    for v in (len(ents) + 1, len(ents) - 1, 0xffffffff):
        must.append(('%d entries' % v, put32(good, count_at, v)))
    kinds = {}
    for e in ents:
        kind = good[e:e + 1].decode()
        kinds[kind] = kinds.get(kind, 0) + 1
        must.append(('entry %s at %d: its length' % (kind, e), put32(good, e + 12, 0xfffffff0)))
        if kind == 'E':
            must.append(('entry E at %d: an edge that is not there' % e, put32(good, e + 4, 0x7fffffff)))
            must.append(('entry E at %d: values without end' % e, put32(good, e + 8, 0xffffffff)))
            if struct.unpack_from('<I', good, e + 8)[0] > 0:
                must.append(('entry E at %d: the length of a value' % e, put32(good, e + 16, 0x7ffffff0)))
    for what, bad in must:
        open(ck, 'wb').write(bad)
        s, out, err = run(exe, *args, seconds=60)
        check('damaged %s, %s' % (name, what), s == 1 and err.startswith('graph main: ') and any(m in err for m in REFUSED_CK), (s, err[-300:]))
    # never a signal: counts inside the entries, and bytes at random
    may = []
    for e in ents:
        kind = good[e:e + 1].decode()
        # (the entries that follow may still be read as entries, by chance)
        may.append(('entry %s at %d: 4 bytes more' % (kind, e), put32(good, e + 12, struct.unpack_from('<I', good, e + 12)[0] + 4)))
        if kind != 'E' and struct.unpack_from('<I', good, e + 12)[0] >= 8:
            for v in (-1, 65, 1 << 40, 1 << 62):
                may.append(('entry %s at %d: %d in its first number' % (kind, e, v), put64(good, e + 16, v)))
    for k in range(damage):
        bad = bytearray(good)
        for _ in range(rnd.randrange(1, 4)):
            at = rnd.randrange(8, len(bad))
            if rnd.random() < 0.5:
                bad[at] = rnd.randrange(256)
            else:
                bad[at:at + 4] = struct.pack('<I', rnd.choice((0, 1, 0xffffffff, 0x7fffffff, rnd.randrange(1 << 32))))[:len(bad) - at]
        may.append(('bytes at random %d' % k, bytes(bad)))
    for what, bad in may:
        open(ck, 'wb').write(bad)
        s, out, err = run(exe, *args, seconds=2)
        check('damaged %s, %s' % (name, what), s is None or s >= 0, (s, err[-300:]))
    print(name, 'damaged: %d refused, %d more tried; its entries: %s' % (len(must), len(may), kinds))
    remove(name + '.ck', name + '.out', 'sums.bin')

# --- what cannot be in a graph with checkpoints --------------------------------------

REFUSED = [
    ('own_variables', '''
coro count(from: stream<i64>) (to: stream<i64>) {
    let n: i64 = 0
    for v in from {
        mut n = n + 1
        yield n
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:r.ck", 1)
    source("file:in.bin") |> count |> sink("stdout")
}''', 'the node count is in a graph with checkpoints in file:r.ck: a coroutine that keeps what it knows in its own variables cannot go on from a checkpoint'),
    ('stdin', '''
fn sq(x: i64) (r: i64) { mut r = x * x }
graph main {
    let k: i64 = graph_checkpoint("file:r.ck", 1)
    source("stdin") |> sq |> sink("stdout")
}''', 'the node source("stdin") is in a graph with checkpoints in file:r.ck: a checkpoint cannot start this source again where it was'),
    ('source_without_state', '''
coro numbers(n: i64) (out: stream<i64>) {
    for i in 0..n { yield i }
}
graph main {
    let k: i64 = graph_checkpoint("file:r.ck", 1)
    numbers(10) |> sink("stdout")
}''', 'the node numbers is in a graph with checkpoints in file:r.ck: a source of the program goes on from a checkpoint when it has state'),
    ('time', '''
graph main {
    let k: i64 = graph_checkpoint("file:r.ck", 1)
    source("file:in.bin") |> debounce(5) |> sink("stdout")
}''', 'a part of time does not go with checkpoints'),
    ('place', '''
graph main {
    let k: i64 = graph_checkpoint("store:r", 1)
    source("file:in.bin") |> sink("stdout")
}''', 'the place of checkpoints is file:PATH, a file of this machine, not store:r'),
    ('seconds', '''
graph main {
    let k: i64 = graph_checkpoint("file:r.ck", 0)
    source("file:in.bin") |> sink("stdout")
}''', 'graph_checkpoint(PLACE, SECONDS): a checkpoint every SECONDS, which is 1 or more'),
    ('body_reads_twice', '''
coro pairs(from: stream<i64>) (to: stream<i64>) {
    for v in from {
        let w: i64 = chan_recv(from)
        yield v + w
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:r.ck", 1)
    source("file:in.bin") |> pairs |> sink("stdout")
}''', 'the node pairs is in a graph with checkpoints'),
]
for name, body, want in REFUSED:
    src = os.path.join(work, 'refused_%s.al' % name)
    open(src, 'w').write('import "lib/graph.al"\n' + body + '\n')
    exe = os.path.join(work, 'refused_' + name)
    s, log = build(src, exe)
    check('build refused ' + name, s == 0, log)
    if s == 0:
        s, out, err = run(exe)
        check('refused ' + name, s == 1 and ('graph main: ' + want) in err or (s == 1 and want in err), (s, err))
        check('refused %s: no checkpoint' % name, not os.path.exists(os.path.join(work, 'r.ck')))

# a graph in which every node waits is still found with checkpoints
src = os.path.join(work, 'stuck.al')
open(src, 'w').write('''import "lib/graph.al"
coro add(from: stream<i64>, acc: stream<i64>) (sum: stream<i64>, back: stream<i64>) {
    for v in from {
        let s: i64 = v + chan_recv(acc)
        yield sum <- s
        yield back <- s
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:stuck.ck", 1)
    nums = chan<i64>(8)
    acc = chan<i64>(1)
    back = chan<i64>(1)
    sums = chan<i64>(8)
    source("file:in.bin") |> nums
    (from: nums, acc: acc) |> add |> (sum: sums, back: back)
    back |> map(|v: i64| v) |> acc
    sums |> sink("stdout")
}
''')
s, log = build(src, os.path.join(work, 'stuck'))
check('build stuck', s == 0, log)
if s == 0:
    s, out, err = run(os.path.join(work, 'stuck'), seconds=20)
    check('stuck', s == 1 and 'every node waits, and nothing will come' in err and 'add waits for a value of the edge acc' in err, (s, err))

print('graph checkpoints: %d checks, %d failed (SEED=%d)' % (count, len(fails), seed))
if not fails:
    shutil.rmtree(work)
sys.exit(1 if fails else 0)
