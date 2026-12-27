#!/usr/bin/env python3
"""Check the store in a graph (lib/graph_store.al): source("store:NAME"),
sink("store:NAME") and nodes that say memo, with the program of
graph_store_test.al and the programs of examples/store.

  python3 graph_store_check.py PROGRAM DIR DFVM_STORE COMPILER DFVM_AS [FLAGS]

FLAGS are the options that make the assembler write for this machine.

The store is a folder of the test, DIR/graph-store, which this script
reads by itself: the versions of a name, the bytes of a blob, the entries
of a tree, their types (BLAKE3 of lib/tests/blake3_ref.py).

- memo: the first run does every call, the second one none; a call that
  gave Err runs again; more values run only the new ones; a changed
  program runs them all; a record whose result, or an object that the
  result names, is gone is no record; equal values in several copies at
  once run once.  Functions, map and filter with closures, structs,
  strings and messages.
- sink: one object of all the values, numbers of every width, bool and
  structs as a [T] holds them, references as a tree; the name moves once
  for each run that ends well, and not for one that fails or is killed.
- source: the values of a blob and the entries of a tree; what does not
  fit the edge is refused.
- dfvm-store memo, memo --drop, and what the collector keeps.
- examples/store: the hits and misses of --graph-stats and --graph-live.
"""
import json, os, re, signal, struct, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blake3_ref as ref

prog, work, tool, compiler, dfvm_as = sys.argv[1:6]
flags = sys.argv[6:]
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
store = os.path.join(work, 'graph-store')
env = dict(os.environ, ALANG_STORE=store, ALANG_HOME=root)
fails, count = [], 0
TYPE_CTX = b'alang store 2026-12 type'


def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:700])


def run(*args, program=None, seconds=120):
    try:
        r = subprocess.run([program or prog, *map(str, args)], capture_output=True, timeout=seconds, env=env)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, '', ''


def dfvm_store(*args):
    p = subprocess.run([tool, '--store', store, *args], capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def type_id(text):
    return ref.blake3(text.encode(), 32, 'd', TYPE_CTX)


def versions(name):
    folder = os.path.join(store, 'names', name.replace('/', '%2F'))
    try:
        return sorted(int(v) for v in os.listdir(folder) if v.isdigit())
    except OSError:
        return []


def held(name):
    """what the name holds: kind, id in hex, length, type id (or None)"""
    v = versions(name)
    text = open(os.path.join(store, 'names', name.replace('/', '%2F'), str(v[-1]))).read()
    f = dict(l.split(' ', 1) for l in text.splitlines() if ' ' in l)
    return f['kind'], f['id'], int(f['len']), None if f['type'] == '-' else bytes.fromhex(f['type'])


def obj_file(hexid, suffix=''):
    return os.path.join(store, 'objects', hexid[:2], hexid[2:] + suffix)


def blob(hexid):
    with open(obj_file(hexid), 'rb') as f:
        return f.read()


def tree(hexid):
    """the entries of a tree: (name, kind, length, type id, id in hex)"""
    with open(obj_file(hexid, '.tree'), 'rb') as f:
        data = f.read()
    n = struct.unpack('<Q', data[8:16])[0]
    at, out = 16, []
    for _ in range(n):
        kind, flags, nl, _, length = struct.unpack('<BBHIQ', data[at:at + 16])
        ty, oid = data[at + 16:at + 48], data[at + 48:at + 80]
        out.append((data[at + 80:at + 80 + nl].decode(), kind, length, ty, oid.hex()))
        at += 80 + nl
    return data[:8], out


def ran(err, word):
    """the values for which a node that says memo ran, by its lines"""
    return sorted(int(x) for x in re.findall(word + r' (\d+)', err))


def records(text=''):
    st, out, err = dfvm_store('memo', *([text] if text else []))
    return [l.split(' ') for l in out.splitlines()]


def sums(n):
    return [float(sum((r * 64 + i) * 0.5 for i in range(64)) + r) for r in range(n) if r % 10 != 7]


def errs(n):
    return ['failed: no row %d' % r for r in range(n) if r % 10 == 7]


def f32(x):
    return struct.unpack('<f', struct.pack('<f', x))[0]


# --- memo, and a sink of values
s, out, err = run('memo', 30, 4)
check('memo first status', (s, sorted(out.splitlines())) == (0, sorted(errs(30))), (s, out, err[-300:]))
check('memo first runs all', ran(err, 'render') == list(range(30)), err)
check('memo first name', versions('t/sums') == [1], versions('t/sums'))
kind, first_id, length, ty = held('t/sums')
check('memo first blob', (kind, length, ty) == ('blob', 27 * 8, type_id('[f64]')), (kind, length, ty))
check('memo first sums', list(struct.unpack('<27d', blob(first_id))) == sums(30), blob(first_id))
check('memo records', len(records('render')) == 27, len(records('render')))
rec = records('render')[0]
check('memo record', len(rec) >= 8 and rec[1].endswith('/render') and len(rec[0]) == 64 and rec[6] == '1' and int(rec[3]) > 0, rec)

s, out, err = run('memo', 30, 4)
check('memo second status', (s, sorted(out.splitlines())) == (0, sorted(errs(30))), (s, out, err[-300:]))
check('memo second runs none but Err', ran(err, 'render') == [7, 17, 27], err)
check('memo second name', versions('t/sums') == [1, 2] and held('t/sums')[1] == first_id, (versions('t/sums'), held('t/sums')))

s, out, err = run('memo', 40, 2)
check('memo more', (s, ran(err, 'render')) == (0, [7, 17, 27] + list(range(30, 40))), (s, err))
kind, more_id, length, ty = held('t/sums')
check('memo more sums', list(struct.unpack('<36d', blob(more_id))) == sums(40) and versions('t/sums') == [1, 2, 3], length)

s, out, err = run('sums')
check('source of values', (s, out.splitlines()) == (0, ['f64 %s' % repr(v) for v in sums(40)]), (s, out[:300], err))

# a record whose result is gone, and one whose result names an object
# that is gone, are no records: the call runs
recs = sorted(records('render'), key=lambda r: int(r[2]))
def record(key):
    """the lines of the record of a call"""
    text = open(os.path.join(store, 'memo', key[:2], key[2:])).read()
    return [l.split(' ') for l in text.splitlines()]
def tile(rec):
    """the result of a record of render, which the record holds itself:
    the edge, the length, then the Tile, its row and the id of its floats"""
    res = bytes.fromhex([l[1] for l in record(rec[0]) if l[0] == 'data'][0])
    port, n, row = struct.unpack('<qqq', res[:24])
    return port, n, row, res[24:56].hex(), len(res)
port, n, row1, pixels, size = tile(recs[0])
lines1 = record(recs[0][0])
check('memo record file', lines1[0] == ['alang-memo', '1'] and lines1[-1] == ['end'] and ['ref', pixels, 'blob', '256'] in lines1
      and (port, n, size) == (0, 48, 64) and os.path.exists(obj_file(pixels)) and not os.path.exists(obj_file(recs[0][4])), lines1)
os.remove(obj_file(pixels))
s, out, err = run('memo', 40, 3)
check('memo object gone', (s, ran(err, 'render')) == (0, sorted([7, 17, 27, 37, row1])), (row1, err[-300:]))
check('memo objects gone sums', list(struct.unpack('<36d', blob(held('t/sums')[1]))) == sums(40))
s, out, err = run('memo', 40, 3)
check('memo objects back', (s, ran(err, 'render')) == (0, [7, 17, 27, 37]), (s, err))

# --- numbers of every width, bool and structs
n = 9
s, out, err = run('ints', n)
check('ints status', (s, out, err) == (0, '', ''), (s, out, err))
want = {
    't/i32': ('[i32]', struct.pack('<%di' % n, *[v * 1000003 - 4000000 for v in range(n)])),
    't/u8': ('[u8]', bytes((v * 37) % 256 for v in range(n))),
    't/f32': ('[f32]', struct.pack('<%df' % n, *[v * 0.25 - 3.0 for v in range(n)])),
    't/bool': ('[bool]', struct.pack('<%dq' % n, *[int(v % 3 == 0) for v in range(n)])),
    't/pair': ('[struct{a:i64,b:f64}]', b''.join(struct.pack('<qd', v * v, v * 1.5) for v in range(n))),
}
for name, (text, data) in want.items():
    kind, h, length, ty = held(name)
    check('sink ' + name, (kind, length, ty, blob(h)) == ('blob', len(data), type_id(text), data), (kind, length, blob(h)))
# five sinks on fewer threads than sinks: a sink does not keep its thread
# while it waits for a value
for threads in (1, 2):
    before = {name: versions(name) for name in want}
    s, out, err = run('ints', n, threads, seconds=30)
    check('five sinks on %d thread%s' % (threads, 's' if threads > 1 else ''),
          (s, out, err) == (0, '', '') and all(len(versions(name)) == len(before[name]) + 1 and blob(held(name)[1]) == data
                                             for name, (text, data) in want.items()), (s, out, err))
s, out, err = run('back')
lines = sorted(out.splitlines())
good = ['i32 %d' % (v * 1000003 - 4000000) for v in range(n)] + ['u8 %d' % ((v * 37) % 256) for v in range(n)] \
    + ['f32 %s' % repr(v * 0.25 - 3.0) for v in range(n)] + ['bool %d' % int(v % 3 == 0) for v in range(n)] \
    + ['pair %d %s' % (v * v, repr(v * 1.5)) for v in range(n)]
check('source of every width', (s, lines) == (0, sorted(good)), (s, lines[:8], err))

# --- trees of references
s, out, err = run('tree', 7)
kind, h, length, ty = held('t/tree')
head, entries = tree(h)
check('tree sink', (s, kind, length, head) == (0, 'tree', 7, b'alangtr\x01'), (s, kind, length, head))
check('tree entries', [(e[0], e[1], e[2], e[3]) for e in entries] == [(str(v), 0, (3 + v % 4) * 4, type_id('[f32]')) for v in range(7)], entries)
check('tree blobs', all(blob(e[4]) == struct.pack('<%df' % (3 + v % 4), *[v * 10 + i for i in range(3 + v % 4)]) for v, e in enumerate(entries)))
s, out, err = run('refs')
check('source of references', (s, out.splitlines()) == (0, ['f64 %s' % repr(float(sum(v * 10 + i for i in range(3 + v % 4)))) for v in range(7)]), (s, out, err))
s, out, err = run('objs')
check('source of objects', (s, out.splitlines()) == (0, ['obj 0 %d 1' % ((3 + v % 4) * 4) for v in range(7)]), (s, out, err))
s, out, err = run('trees', 5)
kind, h, length, ty = held('t/trees')
head, entries = tree(h)
check('tree of trees', (s, kind, length) == (0, 'tree', 5) and [(e[0], e[1], e[2]) for e in entries] == [(str(v), 1, v % 3 + 1) for v in range(5)], entries)
s, out, err = run('subs')
check('source of trees', (s, out.splitlines()) == (0, ['i64 %d' % (v % 3 + 1) for v in range(5)]), (s, out, err))

# --- map and filter with closures, structs, strings, messages
want = ['i64 %d' % (v * 3 + 1) for v in range(40) if v % 2 == 0 and (v * 3 + 1) % 5 != 0]
s, out, err = run('parts', 40, 3)
check('parts first', (s, sorted(out.splitlines()), ran(err, 'even')) == (0, sorted(want), list(range(40))), (s, out, err))
s, out, err = run('parts', 40, 3)
check('parts second', (s, sorted(out.splitlines()), err) == (0, sorted(want), ''), (s, out, err))
want = ['pair-%d-%s' % (v % 4, repr((v % 4) * 0.5)) for v in range(9)]
s, out, err = run('text', 9)
check('text first', (s, out.splitlines(), ran(err, 'name')) == (0, want, [0, 1, 2, 3]), (s, out, err))
s, out, err = run('text', 9)
check('text second', (s, out.splitlines(), err) == (0, want, ''), (s, out, err))
def msg_of(v):
    b = bytes(ord('a') + (v + i) % 3 for i in range(v % 3 + 1))
    return 'msg ' + ''.join(chr(c - 32) + chr(c) for c in b)
want = [msg_of(v) for v in range(8)]
s, out, err = run('msgs', 8)
check('msgs first', (s, out.splitlines(), ran(err, 'upper')) == (0, want, [1, 2, 3]), (s, out, err))
s, out, err = run('msgs', 8)
check('msgs second', (s, out.splitlines(), err) == (0, want, ''), (s, out, err))
# a result of more than 1024 bytes is a blob of the store; when it is
# gone, the call runs
want = ['len 3000 %d' % (ord('a') + v % 26) for v in range(5)]
s, out, err = run('wide', 5)
check('wide first', (s, out.splitlines(), ran(err, 'wide')) == (0, want, [0, 1, 2, 3, 4]), (s, out, err))
s, out, err = run('wide', 5)
check('wide second', (s, out.splitlines(), err) == (0, want, ''), (s, out, err))
recs = records('wide')
check('wide records', len(recs) == 5 and all(int(r[5]) == 3016 and os.path.exists(obj_file(r[4])) for r in recs)
      and not any(l[0] == 'data' for l in record(recs[0][0])), recs[:1])
os.remove(obj_file(recs[2][4]))
s, out, err = run('wide', 5)
check('wide result gone', (s, out.splitlines(), len(ran(err, 'wide'))) == (0, want, 1), (s, out, err))

# --- the same value in several copies at once runs once
s, out, err = run('same', 300, 4)
check('same once', (s, out.splitlines(), ran(err, 'slow')) == (0, ['i64 6'] * 300, [5]), (s, len(out.splitlines()), err))

# --- a graph that does not end well changes no name
s, out, err = run('fail', 20)
check('fail', s == 1 and 'boom' in err and versions('t/fail') == [], (s, err, versions('t/fail')))
for sig in (signal.SIGKILL, signal.SIGTERM):
    p = subprocess.Popen([prog, 'hang', '20'], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1.0)
    alive = p.poll() is None
    p.send_signal(sig)
    p.wait()
    check('killed %d' % sig, alive and versions('t/hang') == [], (alive, versions('t/hang')))

# --- what a source refuses
for mode, text in (('wrong', 'holds a blob of another type than [i32]'), ('notree', 'holds a blob, and the edge carries references'),
                   ('unset', 'the name t/none is not set in the store'), ('value', 'is written as a string in the graph')):
    s, out, err = run(mode)
    check('source ' + mode, s == 1 and text in err, (s, out, err))

# --- the tool: the records, their end, and what the collector keeps
all_records = records()
check('tool memo', len(all_records) > 60 and all(len(r) >= 8 for r in all_records), len(all_records))
st, out, err = dfvm_store('gc', '--grace', '0')
check('gc keeps what the records name', st == 0 and out.strip().endswith('0 memo records'), (st, out, err))
s, out, err = run('memo', 40, 3)
check('gc memo still hits', (s, ran(err, 'render')) == (0, [7, 17, 27, 37]), (s, err))
st, out, err = dfvm_store('memo', '--drop', all_records[0][0])
check('tool drop one', (st, out.strip()) == (0, '1 records taken away') and len(records()) == len(all_records) - 1, (st, out, err))
st, out, err = dfvm_store('memo', '--drop', all_records[0][0])
check('tool drop none', st == 1 and 'no record of this call' in err, (st, out, err))
k = len(records('render'))
st, out, err = dfvm_store('memo', '--drop', 'render')
check('tool drop code', (st, out.strip()) == (0, '%d records taken away' % k) and records('render') == [], (st, out, err))
s, out, err = run('memo', 40, 3)
check('dropped run again', (s, ran(err, 'render')) == (0, list(range(40))), (s, err))
st, out, err = dfvm_store('gc', '--keep-days', '0', '--grace', '0')
m = re.search(r'(\d+) memo records', out)
check('gc takes unused records', st == 0 and m and int(m[1]) > 60 and records() == [], (st, out, err))
s, out, err = run('parts', 40, 3)
check('collected run again', (s, ran(err, 'even')) == (0, list(range(40))), (s, err))
st, out, err = dfvm_store('memo', '--drop', '--all')
check('tool drop all', st == 0 and records() == [], (st, out, err))
st, out, err = dfvm_store('memo', '--drop')
check('tool drop nothing', st == 1 and 'memo takes' in err, (st, out, err))

# --- examples/store: the first run renders every row, the second none
def build(source, name):
    asm = os.path.join(work, name + '.dfasm')
    exe = os.path.join(work, name)
    r = subprocess.run([compiler, source, asm], capture_output=True, text=True, cwd=root, env=env)
    if r.returncode == 0:
        r = subprocess.run([dfvm_as, asm, exe, '--exec', *flags], capture_output=True, text=True, cwd=root)
    check('build ' + name, r.returncode == 0, r.stderr[-600:])
    return exe

def memo_line(err):
    m = re.search(r'render .* memo (\d+) hits, (\d+) misses', err)
    return (int(m[1]), int(m[2])) if m else None

example = os.path.join(root, 'examples/store/brightness.al')
bright = build(example, 'brightness')
show = build(os.path.join(root, 'examples/store/show.al'), 'show')
s, out, err = run('--graph-stats', program=bright)
check('example first', (s, out, memo_line(err)) == (0, '', (0, 48)), (s, out, err[-400:]))
s, out, err = run('--graph-stats', program=bright)
check('example second', (s, out, memo_line(err)) == (0, '', (48, 0)), (s, out, err[-400:]))
s, out, err = run('--graph-stats', 64, program=bright)
check('example more', (s, out, memo_line(err)) == (0, '', (48, 16)), (s, out, err[-400:]))
check('example name', versions('runs/brightness') == [1, 2, 3] and held('runs/brightness')[2] == 64 * 8, versions('runs/brightness'))
s, out, err = run(program=show)
means = struct.unpack('<64d', blob(held('runs/brightness')[1]))
check('example show', (s, out.splitlines()) == (0, ['row %3d  %.4f' % (k, v) for k, v in enumerate(means)]), (s, out[:300], err))
check('example means', all(0.0 < v <= 1.0 for v in means) and len(set(means)) > 20, means[:8])
# the live view says the same
live = os.path.join(work, 'live.jsonl')
s, out, err = run('--graph-live=' + live, 64, program=bright)
last = json.loads(open(live).read().splitlines()[-1])
node = [x for x in last['nodes'] if x['name'] == 'render']
check('example live', s == 0 and node and node[0].get('memo') == {'hits': 64, 'misses': 0}, node)
# a changed program runs every call again
changed = os.path.join(work, 'brightness2.al')
with open(changed, 'w') as f:
    f.write(open(example).read().replace('k < 200 &&', 'k < 201 &&'))
bright2 = build(changed, 'brightness2')
s, out, err = run('--graph-stats', program=bright2)
check('changed program', (s, memo_line(err)) == (0, (0, 48)), (s, err[-400:]))
s, out, err = run('--graph-stats', program=bright)
check('the program as it was', (s, memo_line(err)) == (0, (48, 0)), (s, err[-400:]))

if fails:
    print('graph_store: %d of %d checks failed: %s' % (len(fails), count, ', '.join(fails)))
    sys.exit(1)
print('graph_store: all %d checks passed' % count)
