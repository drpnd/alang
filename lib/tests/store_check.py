#!/usr/bin/env python3
"""Check lib/store.al and the tool dfvm-store against a second reading and
writing of the store's folder in Python (the BLAKE3 of blake3_ref.py):

- blobs: the id of what is put, the file of its bytes, its outboard, the
  same through a writer, views and ranges, floats;
- trees: the bytes and the id of a tree, trees that Python wrote, lists of
  more than 4096 entries in parts, entries by number and by name, types
  that are expected and refused;
- names: the files of their versions, a swap from an old version, a
  version that Python wrote, a version without its end, eight programs
  that swap at once (one wins), names taken away, their history;
- pins, the collector (what a name, an old version, a pin and a tree keep;
  the grace time; old versions; outboards; tmp/), linked objects (the
  note, the view, a file that changed), objects that are damaged;
- the tool: put and get of a folder, a safetensors file as a tree of
  linked tensors and back as the same file, ls, name, pin, gc, check;
- pieces, the form in which objects go between machines: made as the
  second implementation makes them, taken into another store group by
  group, a range read from an object that is being fetched, and pieces
  that are changed, cut short or of another object, which are refused;
- several threads of one program at once.

    store_check.py TEST_PROGRAM DFVM_STORE"""
import json, os, shutil, struct, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blake3_ref as ref

prog, tool = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
fails = count = 0
TREE_CTX = b'alang store 2026-12 tree'
TYPE_CTX = b'alang store 2026-12 type'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL store: {name} {more}')


work = tempfile.mkdtemp()
store = os.path.join(work, 'store')
env = dict(os.environ, ALANG_STORE=store)


def run(*lines):
    p = subprocess.run([prog], input='\n'.join(lines) + '\n', capture_output=True, text=True, env=env)
    if p.returncode != 0:
        print(f'FAIL store: the test program ended with status {p.returncode}: {p.stdout[-300:]} {p.stderr[-300:]}')
        sys.exit(1)
    return p.stdout.split('\n')[:-1]


def one(line):
    out = run(line)
    return out[0] if out else ''


def dfvm_store(*args, ok=True):
    p = subprocess.run([tool, '--store', store] + list(args), capture_output=True, text=True)
    if ok and p.returncode != 0:
        print(f'FAIL store: dfvm-store {" ".join(args)}: status {p.returncode}: {p.stderr[-300:]}')
    return p


def made(n, seed):
    x = (seed * 2 + 1) & (2**64 - 1)
    out = bytearray(n)
    for i in range(n):
        x ^= (x << 13) & (2**64 - 1)
        x ^= x >> 7
        x ^= (x << 17) & (2**64 - 1)
        out[i] = x & 255
    return bytes(out)


def obj_file(hexid, suffix='', top='objects'):
    return os.path.join(store, top, hexid[:2], hexid[2:] + suffix)


def read(path):
    with open(path, 'rb') as f:
        return f.read()


def type_id(text):
    return ref.blake3(text.encode(), 32, 'd', TYPE_CTX)


def tree_bytes(entries):
    """entries: (name, kind, id bytes, len, type id bytes or None, part)"""
    out = b'alangtr\x01' + struct.pack('<Q', len(entries))
    for name, kind, id, length, ty, part in entries:
        nb = name.encode()
        out += struct.pack('<BBHIQ', kind, 1 if part else 0, len(nb), 0, length) + (ty or bytes(32)) + id + nb
    return out


def tree_id(data):
    return ref.blake3(data, 32, 'd', TREE_CTX)


def put_tree(entries):
    """Write a tree into the store as Python makes it: its id in hex."""
    data = tree_bytes(entries)
    h = tree_id(data).hex()
    os.makedirs(os.path.dirname(obj_file(h)), exist_ok=True)
    with open(obj_file(h, '.tree'), 'wb') as f:
        f.write(data)
    return h


def age(path, seconds):
    t = time.time() - seconds
    os.utime(path, (t, t))


# --- blobs
sizes = [(0, 1), (1, 2), (1000, 3), (65536, 4), (65537, 5), (200000, 6)]
ids = {}
for n, seed in sizes:
    data = made(n, seed)
    want, ob = ref.tree(data)
    got = one(f'put {n} {seed}')
    ids[n] = got
    check(f'put: the id of {n} bytes', got == want.hex(), got)
    check(f'put: the file of {n} bytes', os.path.exists(obj_file(got)) and read(obj_file(got)) == data)
    if ob:
        check(f'put: the outboard of {n} bytes', os.path.exists(obj_file(got, top='outboard'))
              and read(obj_file(got, top='outboard')) == ob)
    else:
        check(f'put: no outboard for {n} bytes', not os.path.exists(obj_file(got, top='outboard')))
    # (its mode says so: os.access answers for the user, and root may write anything)
    check(f'put: the file of {n} bytes cannot be written', os.stat(obj_file(got)).st_mode & 0o222 == 0)
    check(f'put again: the same id for {n} bytes', one(f'put {n} {seed}') == got)
    check(f'writer: the same id for {n} bytes', one(f'writer {n} {seed}') == got)
    o = f'b:{got}:{n}'
    check(f'view: the whole of {n} bytes', one(f'view {o} 0 0') == ref.blake3(data).hex())
    check(f'has: {n} bytes', one(f'has {o}') == 'true')
    check(f'check: {n} bytes', one(f'check {o}') == 'true')
    if n >= 1000:
        for a, b in ((0, 1), (10, 900), (n - 5, n), (n // 2, n // 2)):
            check(f'range {a}..{b} of {n} bytes', one(f'view {o} {a} {b}') == ref.blake3(data[a:b]).hex()
                  or (a == b == 0))
        check(f'range beyond {n} bytes is refused', one(f'view {o} 5 {n + 1}').startswith('error: the bytes'))
# a writer of more than a group, when the object was not there before
data = made(150000, 77)
got = one('writer 150000 77')
check('writer: a new object and its outboard', got == ref.blake3(data).hex() and read(obj_file(got)) == data
      and read(obj_file(got, top='outboard')) == ref.tree(data)[1])
check('tmp/ is empty after puts and writers', os.listdir(os.path.join(store, 'tmp')) == [])
# floats
got = one('putf32 1000').split()
floats = struct.pack('<1000f', *range(1000))
check('putf32: id and bytes', got == [ref.blake3(floats).hex(), '4000'], str(got))
fo = f'b:{got[0]}:4000'
check('a float through a range', one(f'f32 {fo} 999') == '999.0' and one(f'f32 {fo} 0') == '0.0')
nowhere = 'b:' + 'ab' * 32 + ':10'
check('an object that is not here: has', one(f'has {nowhere}') == 'false')
check('an object that is not here: view', one(f'view {nowhere} 0 0') == f'error: the object {"ab" * 32} is not in this store')

# --- trees
b1000 = bytes.fromhex(ids[1000])
b0 = bytes.fromhex(ids[0])
ty = type_id('[f32]')
entries = [('weights', 0, b1000, 1000, ty, False), ('', 0, b0, 0, None, False),
           ('notes with blanks'.replace(' ', '_'), 0, b1000, 1000, None, False)]
want = tree_bytes(entries)
got = one(f'tree weights=b:{ids[1000]}:1000:[f32] -=b:{ids[0]}:0 notes_with_blanks=b:{ids[1000]}:1000').split()
check('tree: its id', got == [tree_id(want).hex(), '3'], str(got))
tid = got[0]
check('tree: its bytes', os.path.exists(obj_file(tid, '.tree')) and read(obj_file(tid, '.tree')) == want)
check('tree: check', one(f'check t:{tid}:3') == 'true')
check('tree: read', run(f'read t:{tid}:3') == [f'weights b {ids[1000]} 1000 {ty.hex()}', f'- b {ids[0]} 0 -',
                                               f'notes_with_blanks b {ids[1000]} 1000 -'])
check('tree: an entry by number', one(f'at t:{tid}:3 2') == f'notes_with_blanks b {ids[1000]} 1000 -')
check('tree: an entry by name', one(f'find t:{tid}:3 weights') == f'weights b {ids[1000]} 1000 {ty.hex()}')
check('tree: no such entry', one(f'find t:{tid}:3 nothing') == 'error: the tree has no entry nothing')
check('tree: no such number', one(f'at t:{tid}:3 3') == 'error: a tree of 3 entries has no entry 3')
check('tree: an empty one', one('tree').split() == [tree_id(tree_bytes([])).hex(), '0'])
# a tree of trees, written by Python, read by the library
inner = put_tree([('a.bin', 0, b1000, 1000, None, False)])
outer = put_tree([('dir', 1, bytes.fromhex(inner), 1, None, False), ('top.bin', 0, b0, 0, ty, False)])
check('a tree that Python wrote: read', run(f'read t:{outer}:2') == [f'dir t {inner} 1 -', f'top.bin b {ids[0]} 0 {ty.hex()}'])
check('a tree that Python wrote: check', one(f'check t:{outer}:2') == 'true')
# a tree that has the id of its bytes as a blob is no tree
plain = ref.blake3(want).hex()
check('the id of a tree is not the hash of its bytes', plain != tid and one(f'read t:{plain}:3').startswith('error: the object'))
# types
check('expect: the type it has', one(f'expect b:{ids[1000]}:1000:[f32] [f32]') == 'fine')
check('expect: another type', one(f'expect b:{ids[1000]}:1000:[f32] [f64]')
      == f'error: the object {ids[1000]} is not of the type [f64]')
check('expect: no type', one(f'expect b:{ids[1000]}:1000 [f32]').startswith('error: the object'))
# more than 4096 entries: parts
for n in (4096, 4097, 9000):
    got = one(f'wide {n} b:{ids[1]}:1').split()
    ents = [(f'e{i}', 0, bytes.fromhex(ids[1]), 1, None, False) for i in range(n)]
    if n <= 4096:
        want_id = tree_id(tree_bytes(ents)).hex()
    else:
        parts = []
        for a in range(0, n, 4096):
            piece = ents[a:a + 4096]
            parts.append(('', 1, tree_id(tree_bytes(piece)), len(piece), None, True))
        want_id = tree_id(tree_bytes(parts)).hex()
    check(f'a tree of {n} entries: its id', got == [want_id, str(n)], str(got))
    o = f't:{want_id}:{n}'
    for i in (0, 4095, n - 1):
        check(f'a tree of {n} entries: entry {i}', one(f'at {o} {i}') == f'e{i} b {ids[1]} 1 -')
    check(f'a tree of {n} entries: by name', one(f'find {o} e{n - 1}') == f'e{n - 1} b {ids[1]} 1 -')
    check(f'a tree of {n} entries: all of them', len(run(f'read {o}')) == n)

# --- names
NAME = 'runs/last one'.replace(' ', '_')
check('a name that was never set', one(f'name {NAME}') == f'0 n {"0" * 64} 0 -')
check('swap from nothing', one(f'swap {NAME} 0 t:{tid}:3') == 'true')
check('swap from nothing again is refused', one(f'swap {NAME} 0 t:{tid}:3') == 'false')
ndir = os.path.join(store, 'names', 'runs%2Flast_one')
text = read(os.path.join(ndir, '1')).decode().split('\n')
check('the file of version 1', text[:5] == ['alang-name 1', f'id {tid}', 'kind tree', 'len 3', 'type -']
      and text[5].startswith('time ') and text[6].startswith('by ') and text[7:] == ['end', ''], str(text))
check('the time of version 1', abs(int(text[5][5:]) / 1e9 - time.time()) < 60)
check('the name holds the tree', one(f'name {NAME}') == f'1 t {tid} 3 -')
check('swap with a type', one(f'swap {NAME} 1 b:{ids[1000]}:1000:[f32]') == 'true')
check('the name holds the blob and its type', one(f'name {NAME}') == f'2 b {ids[1000]} 1000 {ty.hex()}')
check('swap from the old version is refused', one(f'swap {NAME} 1 b:{ids[0]}:0') == 'false')
# a version that Python wrote
with open(os.path.join(ndir, '5'), 'w') as f:
    f.write(f'alang-name 1\nid {ids[1]}\nkind blob\nlen 1\ntype -\ntime 1700000000000000000\nby python\nend\n')
check('a version that Python wrote', one(f'name {NAME}') == f'5 b {ids[1]} 1 -')
# a version that is not whole is passed over, and the next swap goes above it
with open(os.path.join(ndir, '6'), 'w') as f:
    f.write(f'alang-name 1\nid {ids[0]}\nkind blob\n')
check('a version without its end is passed over', one(f'name {NAME}') == f'5 b {ids[1]} 1 -')
check('a swap goes above it', one(f'swap {NAME} 5 b:{ids[0]}:0') == 'true' and os.path.exists(os.path.join(ndir, '7'))
      and one(f'name {NAME}') == f'7 b {ids[0]} 0 -')
check('the history', run(f'log {NAME}') == [f'1 t {tid} 3', f'2 b {ids[1000]} 1000', f'5 b {ids[1]} 1', f'7 b {ids[0]} 0'])
# taken away
check('a name is taken away', one(f'swap {NAME} 7 none') == 'true' and one(f'name {NAME}') == f'8 n {"0" * 64} 0 -')
check('and set again', one(f'swap {NAME} 8 t:{tid}:3') == 'true' and one(f'name {NAME}') == f'9 t {tid} 3 -')
# eight programs swap from the same version: one wins
procs = [subprocess.Popen([prog], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env) for _ in range(8)]
outs = [p.communicate(f'swap race 0 b:{ids[k % 2]}:{k % 2}\n')[0].strip() for k, p in enumerate(procs)]
check('eight swaps at once: one wins', sorted(outs) == ['false'] * 7 + ['true'], str(outs))
check('eight swaps at once: one version', os.listdir(os.path.join(store, 'names', 'race')) == ['1'])
for k in range(20):
    procs = [subprocess.Popen([prog], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env) for _ in range(4)]
    outs = [p.communicate(f'swap race {k + 1} b:{ids[1]}:1\n')[0].strip() for p in procs]
    if sorted(outs) != ['false'] * 3 + ['true']:
        check(f'four swaps at once, round {k}: one wins', False, str(outs))
        break
else:
    check('four swaps at once, 20 rounds: one wins each', one('name race').startswith('21 b '))
check('the names', run('names') == ['race', NAME])
# the names "." and "..": folders of their own (%2E, %2E%2E).  As they
# were, ".." was the folder of the store itself, and its versions files
# 1, 2, ... beside objects/ and names/.
before = sorted(os.listdir(store))
check('a name ".."', one(f'swap .. 0 b:{ids[0]}:0') == 'true' and one('name ..') == f'1 b {ids[0]} 0 -', one('name ..'))
check('a name "."', one(f'swap . 0 b:{ids[1]}:1') == 'true' and one('name .') == f'1 b {ids[1]} 1 -', one('name .'))
check('their versions are in folders of their own', sorted(os.listdir(store)) == before
      and os.listdir(os.path.join(store, 'names', '%2E%2E')) == ['1'] and os.listdir(os.path.join(store, 'names', '%2E')) == ['1']
      and not os.path.exists(os.path.join(store, 'names', '1')), f'{sorted(os.listdir(store))} {sorted(os.listdir(os.path.join(store, "names")))}')
check('and they are among the names', run('names') == ['.', '..', 'race', NAME], run('names'))
check('they are taken away again', one('swap .. 1 none') == 'true' and one('swap . 1 none') == 'true')
check('a name of nothing', one('name ').startswith('error:') or one('name ') == '')

# --- pins
check('pin', one(f'pin b:{ids[65537]}:65537') == 'true' and run('pins') == [f'b {ids[65537]} 65537'])
check('the file of a pin', os.path.exists(os.path.join(store, 'pins', ids[65537] + '.blob')))
check('pin a tree', one(f'pin t:{outer}:2') == 'true'
      and run('pins') == sorted([f'b {ids[65537]} 65537', f't {outer} 2']))
check('unpin', one(f'unpin t:{outer}:2') == 'true' and one(f'unpin t:{outer}:2') == 'false'
      and run('pins') == [f'b {ids[65537]} 65537'])

# --- the collector
shutil.rmtree(store)
A, B, C, D, E, F = (one(f'put {n} {s}') for n, s in ((100, 11), (70000, 12), (100, 13), (140000, 14), (100, 15), (100, 16)))
T = one(f'tree c=b:{C}:100').split()[0]               # the name holds T, T holds C
one(f'swap kept 0 t:{T}:1')
one(f'swap moved 0 b:{F}:100')                        # F is an old version of moved
one(f'swap moved 1 b:{A}:100')                        # A is what it holds
one(f'pin b:{B}:70000')                               # B is pinned
# D and E are reached by nothing; E is new
for h in (A, B, C, D, F):
    age(obj_file(h), 7200)
age(obj_file(T, '.tree'), 7200)
for h in (B, D):
    age(obj_file(h, top='outboard'), 7200)
left = os.path.join(store, 'tmp', 'left.behind')
with open(left, 'w') as f:
    f.write('x' * 10)
age(left, 7200)
dry = one('gc 7 3600 1').split()
check('gc, dry: what it would do', dry[:2] == ['6', '1'] and dry[3] == '0', str(dry))
check('gc, dry: nothing is taken', os.path.exists(obj_file(D)) and os.path.exists(left))
got = one('gc 7 3600 0').split()
check('gc: the counts', got[:2] == ['6', '1'] and got[3] == '0', str(got))
check('gc: the bytes', int(got[2]) == 140000 + len(ref.tree(made(140000, 14))[1]) + 10, got[2])
check('gc: what nothing reaches is gone, with its outboard',
      not os.path.exists(obj_file(D)) and not os.path.exists(obj_file(D, top='outboard')))
check('gc: what is new stays', os.path.exists(obj_file(E)))
check('gc: what a name holds, a tree reaches, a pin keeps, an old version held', all(
    os.path.exists(p) for p in (obj_file(A), obj_file(T, '.tree'), obj_file(C), obj_file(B),
                                obj_file(B, top='outboard'), obj_file(F))))
check('gc: tmp/ is cleaned', not os.path.exists(left))
# the old version of moved goes when it stopped being the name's value more than the days ago
mdir = os.path.join(store, 'names', 'moved')
for v, days in (('1', 30), ('2', 20)):
    lines = read(os.path.join(mdir, v)).decode().split('\n')
    lines[5] = f'time {int((time.time() - days * 86400) * 1e9)}'
    with open(os.path.join(mdir, v), 'w') as f:
        f.write('\n'.join(lines))
got = one('gc 7 3600 0').split()
check('gc: an old version of a name goes', got[3] == '1' and os.listdir(mdir) == ['2'] and got[1] == '1'
      and not os.path.exists(obj_file(F)), str(got))
check('gc: the name still holds its object', one('name moved') == f'2 b {A} 100 -' and os.path.exists(obj_file(A)))
# with enough days the old version stays
one(f'swap moved 2 b:{E}:100')
got = one('gc 7 0 0').split()
check('gc: a version of the last days stays', got[3] == '0' and os.path.exists(obj_file(A)) and os.path.exists(obj_file(E)))
one('unpin b:' + B + ':70000')
got = one('gc 7 0 0').split()
check('gc: without its pin the object goes', not os.path.exists(obj_file(B)) and got[1] == '1')

# --- linked objects
big = os.path.join(work, 'big.bin')
data = made(300000, 21)
with open(big, 'wb') as f:
    f.write(data)
for off, n in ((0, 300000), (1000, 70000), (5, 10), (299990, 10), (0, 0)):
    got = one(f'link {big} {off} {n}')
    want, ob = ref.tree(data[off:off + n])
    check(f'link {off}+{n}: the id', got == want.hex(), got)
    note = read(obj_file(got, '.link')).decode().split('\n')
    st = os.stat(big)
    check(f'link {off}+{n}: the note', note == ['alang-link 1', f'path {big}', f'offset {off}', f'len {n}',
                                              f'size {st.st_size}', f'time {st.st_mtime_ns}', 'end', ''], str(note))
    check(f'link {off}+{n}: no copy', not os.path.exists(obj_file(got)))
    if ob:
        check(f'link {off}+{n}: the outboard', read(obj_file(got, top='outboard')) == ob)
    o = f'b:{got}:{n}'
    check(f'link {off}+{n}: has, check', one(f'has {o}') == 'true' and one(f'check {o}') == 'true')
    if n:
        check(f'link {off}+{n}: the view', one(f'view {o} 0 0') == ref.blake3(data[off:off + n]).hex())
        check(f'link {off}+{n}: a range', one(f'view {o} 3 9') == ref.blake3(data[off + 3:off + 9]).hex())
whole = ref.blake3(data).hex()
check('link: beyond the file', one(f'link {big} 299999 2').startswith('error: the bytes'))
check('link: no file', one(f'link {work}/nothing 0 1').startswith('error: the store cannot open'))
check('gc: a link stays while its file is as it was', one('gc 7 0 0') and os.path.exists(obj_file(whole, '.link')))
# the file changes: the object is gone
with open(big, 'r+b') as f:
    f.seek(100)
    f.write(b'!')
o = f'b:{whole}:300000'
check('link: a changed file: has', one(f'has {o}') == 'false')
check('link: a changed file: view', one(f'view {o} 0 0') == f'error: the file of the linked object {whole} has changed or is gone: {big}')
got = one('gc 7 0 0').split()
check('gc: the links of a changed file go', not os.path.exists(obj_file(whole, '.link'))
      and not os.path.exists(obj_file(whole, top='outboard')), str(got))

# another file at the same path, of the same size, while the program has
# the first one mapped: the new object has the new bytes
swap = os.path.join(work, 'swap.bin')
with open(swap, 'wb') as f:
    f.write(made(5000, 61))
h1, h2 = ref.blake3(made(5000, 61)).hex(), ref.blake3(made(5000, 62)).hex()
got = run(f'link {swap} 0 5000', f'view b:{h1}:5000 0 0', f'replace {swap} 5000 62', f'has b:{h1}:5000',
          f'link {swap} 0 5000', f'view b:{h2}:5000 0 0', f'view b:{h2}:5000 10 20')
check('a file replaced under a map: the new object has the new bytes',
      got == [h1, h1, '0', 'false', h2, h2, ref.blake3(made(5000, 62)[10:20]).hex()], str(got))

# --- damage
x = one('put 5000 31')
os.chmod(obj_file(x), 0o644)
with open(obj_file(x), 'r+b') as f:
    f.seek(4000)
    f.write(b'\x00\x01')
check('a damaged blob: check', one(f'check b:{x}:5000') == 'false')
os.chmod(obj_file(T, '.tree'), 0o644)
with open(obj_file(T, '.tree'), 'r+b') as f:
    f.seek(20)
    f.write(b'\x07')
check('a damaged tree: check', one(f'check t:{T}:1') in ('false', 'error: a tree object of the store is damaged'))

# --- threads
check('eight threads put, view and give back at once', one('threads 8') == 'fine')

# --- pieces: objects between machines
shutil.rmtree(store)
store_b = os.path.join(work, 'store-b')
env_b = dict(os.environ, ALANG_STORE=store_b)
env_b.pop('ALANG_STORE_DAEMON', None)


def run_b(*lines):
    p = subprocess.run([prog], input='\n'.join(lines) + '\n', capture_output=True, text=True, env=env_b)
    return p.stdout.split('\n')[:-1]


def obj_b(hexid, suffix='', top='objects'):
    return os.path.join(store_b, top, hexid[:2], hexid[2:] + suffix)


def piece_of(data, ga, gb, kind='p', arg=b''):
    """A piece as Python makes it."""
    g = ref.groups(len(data))
    gb = min(gb, g)
    nodes = b''
    if g > 1 and (ga, gb) != (0, g):
        nodes = ref.proof(ref.tree(data, kind, arg)[1], g, ga, gb)
    return b'alpiece1' + struct.pack('<4Q', len(data), ga, gb, len(nodes)) + nodes + data[ga * 65536:gb * 65536]


data = made(300000, 71)                     # 5 groups
h = one('put 300000 71')
o = f'b:{h}:300000'
pf = os.path.join(work, 'piece')
for ga, gb in ((1, 3), (0, 1), (3, 5), (0, 5), (4, 9)):
    got = one(f'piece {o} {ga} {gb} {pf}')
    check(f'piece {ga}..{gb}: as the second implementation makes it', read(pf) == piece_of(data, ga, gb), got)
check('piece: no such groups', one(f'piece {o} 5 6 {pf}').startswith('error: the object'))
# the other store takes them: a part first, which a program may read
with open(pf, 'wb') as f:
    f.write(piece_of(data, 1, 3))
got = run_b(f'take {o} {pf}', f'has {o}', f'groups {o} 1 3', f'groups {o} 0 2', f'view {o} 70000 190000',
            f'view {o} 0 100', f'view {o} 0 0')
check('take: a part of a blob', got[:4] == ['false', 'false', 'true', 'false'], str(got))
check('a range of an object that is being fetched', got[4] == ref.blake3(data[70000:190000]).hex(), got[4])
check('a range that is not here, with no daemon to ask', got[5] == got[6] == f'error: the object {h} is not in this store', str(got[5:]))
check('the files of an object that is being fetched', os.path.getsize(obj_b(h, '.part')) == 300000
      and read(obj_b(h, '.have')) == bytes([0, 1, 1, 0, 0]) and not os.path.exists(obj_b(h)))
# pieces that are changed are refused
good = piece_of(data, 3, 5)
for name, at, flip in (('a byte of the data', len(good) - 7, 1), ('a byte of a node', 45, 128),
                       ('the length of the object', 8, 1), ('the first group', 16, 1)):
    bad = bytearray(good)
    bad[at] ^= flip
    with open(pf, 'wb') as f:
        f.write(bad)
    got = run_b(f'take {o} {pf}')[0]
    check(f'take: {name} changed', got.startswith('error:'), got)
with open(pf, 'wb') as f:
    f.write(good[:-1])
check('take: a piece cut short', run_b(f'take {o} {pf}')[0].startswith('error: a piece of the object'))
with open(pf, 'wb') as f:
    f.write(piece_of(made(300000, 72), 3, 5))
check('take: a piece of another object', run_b(f'take {o} {pf}')[0] == f'error: the bytes do not have the id {h}: a piece of it is refused')
check('nothing of them is kept', read(obj_b(h, '.have')) == bytes([0, 1, 1, 0, 0]))
# the rest: the object is whole, with its hash tree
with open(pf, 'wb') as f:
    f.write(good)
check('take: more groups', run_b(f'take {o} {pf}') == ['false'] and read(obj_b(h, '.have')) == bytes([0, 1, 1, 1, 1]))
with open(pf, 'wb') as f:
    f.write(piece_of(data, 0, 1))
got = run_b(f'take {o} {pf}', f'has {o}', f'check {o}', f'view {o} 0 0')
check('take: the last group makes the object whole', got == ['true', 'true', 'true', ref.blake3(data).hex()], str(got))
check('the object that was fetched: its file and its hash tree', read(obj_b(h)) == data
      and read(obj_b(h, top='outboard')) == ref.tree(data)[1]
      and not os.path.exists(obj_b(h, '.part')) and not os.path.exists(obj_b(h, '.have')))
check('take: a piece of an object that is here', run_b(f'take {o} {pf}') == ['true'])
# whole objects in one piece: of one group, of several, without nodes
for n, seed in ((500, 73), (150000, 74), (0, 75)):
    d2 = made(n, seed)
    h2 = ref.blake3(d2).hex()
    with open(pf, 'wb') as f:
        f.write(piece_of(d2, 0, 99))
    got = run_b(f'take b:{h2}:{n} {pf}', f'check b:{h2}:{n}')
    check(f'take: an object of {n} bytes in one piece', got == ['true', 'true'] and read(obj_b(h2)) == d2, str(got))
    bad = bytearray(piece_of(d2, 0, 99))
    if n:
        bad[-1] ^= 1
        with open(pf, 'wb') as f:
            f.write(bad)
        check(f'take: an object of {n} bytes in one piece, a byte changed',
              run_b(f'take b:{ref.blake3(d2).hex()[:-1]}0:{n} {pf}')[0].startswith('error:'))
# a tree in one piece
tb = tree_bytes([('x', 0, bytes.fromhex(h), 300000, None, False)])
th = tree_id(tb).hex()
one(f'tree x={o}')
got = one(f'piece t:{th}:1 0 9 {pf}')
check('piece: a tree, whole', read(pf) == b'alpiece1' + struct.pack('<4Q', len(tb), 0, 1, 0) + tb, got)
got = run_b(f'take t:{th}:1 {pf}', f'read t:{th}:1')
check('take: a tree', got == ['true', f'x b {h} 300000 -'], str(got))
with open(pf, 'wb') as f:
    f.write(b'alpiece1' + struct.pack('<4Q', len(tb), 0, 1, 0) + tb[:-1] + b'y')
check('take: a tree with a byte changed', run_b(f'take t:{th}:1 {pf}')[0].startswith('error: the bytes do not have the id'))
with open(pf, 'wb') as f:
    f.write(b'alpiece1' + struct.pack('<4Q', len(tb), 0, 1, 0) + tb)
check('take: the bytes of a tree are no blob', run_b(f'take b:{th}:{len(tb)} {pf}')[0].startswith('error: the bytes do not have the id'))
shutil.rmtree(store_b)

# --- the tool
shutil.rmtree(store)
src = os.path.join(work, 'src')
os.makedirs(os.path.join(src, 'sub', 'deep'))
files = {'b.txt': b'second\n', 'a.bin': made(100000, 41), 'sub/x': b'', 'sub/deep/y.txt': b'deep\n', '.hidden': b'h'}
for name, content in files.items():
    with open(os.path.join(src, name), 'wb') as f:
        f.write(content)


def py_tree(path):
    """The tree of a folder as Python makes it: its id in hex, entries by name in byte order."""
    ents = []
    for name in sorted(os.listdir(path), key=lambda s: s.encode()):
        p = os.path.join(path, name)
        if os.path.isdir(p):
            ents.append((name, 1, bytes.fromhex(py_tree(p)), len(os.listdir(p)), None, False))
        else:
            content = read(p)
            ents.append((name, 0, ref.blake3(content), len(content), None, False))
    return tree_id(tree_bytes(ents)).hex()


p = dfvm_store('put', src, '--name', 'src/test')
want = py_tree(src)
check('dfvm-store put of a folder', p.stdout.split() == ['tree', want, '4'], p.stdout)
check('dfvm-store name', dfvm_store('name', 'src/test').stdout.split() == ['tree', want, '4'])
out = dfvm_store('ls', 'src/test').stdout.split('\n')
check('dfvm-store ls of a tree', [l.split()[-1] for l in out if l] == ['.hidden', 'a.bin', 'b.txt', 'sub']
      and out[1].split()[:2] == ['blob', '100000'], str(out))
check('dfvm-store ls', dfvm_store('ls').stdout == f'tree 4 {want} src/test\n')
back = os.path.join(work, 'back')
dfvm_store('get', 'src/test', back)
same = all(os.path.exists(os.path.join(back, n)) and read(os.path.join(back, n)) == c for n, c in files.items())
check('dfvm-store get of a folder', same)
dfvm_store('get', 'src/test/sub/deep/y.txt', os.path.join(work, 'y'))
check('dfvm-store get of an entry by its way', read(os.path.join(work, 'y')) == b'deep\n')
dfvm_store('get', ref.blake3(files['a.bin']).hex(), os.path.join(work, 'a'))
check('dfvm-store get by id', read(os.path.join(work, 'a')) == files['a.bin'])
p = dfvm_store('put', os.path.join(src, 'b.txt'))
check('dfvm-store put of a file', p.stdout.split() == ['blob', ref.blake3(b'second\n').hex(), '7'])
p = dfvm_store('check')
check('dfvm-store check', p.returncode == 0 and p.stdout.startswith('8 objects checked, 0 wrong'), p.stdout)
p = dfvm_store('name', 'no/such', ok=False)
check('dfvm-store name of no name', p.returncode == 1 and p.stderr == 'dfvm-store: the store has no name no/such\n')
p = dfvm_store('get', 'src/test/nothing', os.path.join(work, 'n'), ok=False)
check('dfvm-store get of no entry', p.returncode == 1 and 'has no entry nothing' in p.stderr)
p = dfvm_store('frobnicate', ok=False)
check('dfvm-store with no such command', p.returncode == 1 and 'not a command' in p.stderr)
# names by the tool
dfvm_store('name', 'src/copy', 'src/test/sub')
check('dfvm-store name NAME WHAT', dfvm_store('name', 'src/copy').stdout.split()[0:1] == ['tree'])
log = dfvm_store('name', '--log', 'src/test').stdout.split('\n')
check('dfvm-store name --log', len(log) == 2 and log[0].split()[0] == '1' and log[0].split()[3:] == ['tree', '4', want], str(log))
dfvm_store('name', '--remove', 'src/copy')
check('dfvm-store name --remove', dfvm_store('name', 'src/copy', ok=False).returncode == 1
      and dfvm_store('ls').stdout == f'tree 4 {want} src/test\n')
# pins and the collector by the tool
bid = ref.blake3(b'second\n').hex()
dfvm_store('pin', bid)
check('dfvm-store pins', dfvm_store('pins').stdout == f'blob {bid} 7\n')
dfvm_store('name', '--remove', 'src/test')
p = dfvm_store('gc', '--grace', '0', '--keep-days', '0')
check('dfvm-store gc', p.stdout.startswith('1 objects stay, 7 taken away'), p.stdout)
check('dfvm-store unpin', dfvm_store('unpin', bid).returncode == 0 and dfvm_store('unpin', bid, ok=False).returncode == 1)
p = dfvm_store('hash', os.path.join(src, 'a.bin'))
check('dfvm-store hash', p.stdout.split()[:3] == [ref.blake3(files['a.bin']).hex(), '100000', 'bytes,'], p.stdout)

# a safetensors file: a tree of linked tensors
shutil.rmtree(store)
model = os.path.join(work, 'model')
os.makedirs(model)
tensors = [('emb.weight', 'F32', [4, 8], made(128, 51)), ('layers.0.w', 'BF16', [300, 200], made(120000, 52)),
           ('scale', 'F64', [], made(8, 53)), ('empty', 'F32', [0], b''), ('layers.1.w', 'F16', [3], made(6, 54))]
header = {'__metadata__': {'format': 'pt'}}
at = 0
for name, dtype, shape, content in tensors:
    header[name] = {'dtype': dtype, 'shape': shape, 'data_offsets': [at, at + len(content)]}
    at += len(content)
# the header names them in another order than they lie in the file
hj = json.dumps(dict(sorted(header.items(), reverse=True))).encode()
hj += b' ' * (-len(hj) % 8)
st_bytes = struct.pack('<Q', len(hj)) + hj + b''.join(t[3] for t in tensors)
with open(os.path.join(model, 'model.safetensors'), 'wb') as f:
    f.write(st_bytes)
with open(os.path.join(model, 'config.json'), 'wb') as f:
    f.write(b'{"model_type": "test"}\n')
p = dfvm_store('put', '--link', model, '--name', 'models/tiny')
head = st_bytes[:8 + len(hj)]
ents = [('.header', 0, ref.blake3(head), len(head), None, False)]
names = {'F32': 'f32', 'BF16': 'bf16', 'F64': 'f64', 'F16': 'f16'}
for name, dtype, shape, content in tensors:
    text = '[' + names[dtype] + ('; ' + ' x '.join(str(d) for d in shape) if shape else '') + ']'
    ents.append((name, 0, ref.blake3(content), len(content), type_id(text), False))
st_tree = tree_id(tree_bytes(ents))
folder = [('config.json', 0, ref.blake3(b'{"model_type": "test"}\n'), 23, None, False),
          ('model.safetensors', 1, st_tree, len(ents), type_id('safetensors'), False)]
want = tree_id(tree_bytes(folder)).hex()
check('dfvm-store put --link of a model: the tree', p.stdout.split() == ['tree', want, '2'], p.stdout)
out = dfvm_store('ls', 'models/tiny/model.safetensors').stdout.split('\n')
check('the entries of a safetensors file', [l.split()[-1] for l in out if l]
      == ['.header'] + [t[0] for t in tensors] and out[2].split()[:3] == ['blob', '120000', ref.blake3(tensors[1][3]).hex()], str(out))
objects = [os.path.join(d, f) for d, _, fs in os.walk(os.path.join(store, 'objects')) for f in fs]
check('no bytes of the model are copied', all(f.endswith('.link') or f.endswith('.tree') for f in objects)
      and sum(os.path.getsize(f) for f in objects) < 6000, str(len(objects)))
note = read(obj_file(ref.blake3(tensors[1][3]).hex(), '.link')).decode().split('\n')
check('the note of a tensor', note[1:4] == [f'path {os.path.realpath(model) if False else model}/model.safetensors',
                                            f'offset {8 + len(hj) + 128}', 'len 120000'], str(note))
dfvm_store('get', 'models/tiny', os.path.join(work, 'model2'))
check('dfvm-store get of a linked model: the same files', read(os.path.join(work, 'model2', 'model.safetensors')) == st_bytes
      and read(os.path.join(work, 'model2', 'config.json')) == b'{"model_type": "test"}\n')
p = dfvm_store('check', 'models/tiny')
check('dfvm-store check of a linked model', p.returncode == 0 and p.stdout.startswith('9 objects checked, 0 wrong'), p.stdout)
# a relative path is linked by its whole path
p = subprocess.run([tool, '--store', store, 'put', '--link', 'model/config.json'], capture_output=True, text=True, cwd=work)
note = read(obj_file(ref.blake3(b'{"model_type": "test"}\n').hex(), '.link')).decode().split('\n')
check('a relative path is noted whole', p.returncode == 0 and note[1].startswith('path /') and note[1].endswith('/model/config.json'), note[1])
# tensors with a gap between them: one linked blob
gap = dict(header)
gap['layers.1.w'] = {'dtype': 'F16', 'shape': [2], 'data_offsets': [at - 4, at]}
gj = json.dumps(gap).encode()
gap_bytes = struct.pack('<Q', len(gj)) + gj + b''.join(t[3] for t in tensors)
with open(os.path.join(work, 'gap.safetensors'), 'wb') as f:
    f.write(gap_bytes)
p = dfvm_store('put', '--link', os.path.join(work, 'gap.safetensors'))
check('a safetensors file with a gap is one blob', p.stdout.split() == ['blob', ref.blake3(gap_bytes).hex(), str(len(gap_bytes))], p.stdout)
# the model changes: check says so, and status 1
with open(os.path.join(model, 'model.safetensors'), 'r+b') as f:
    f.seek(len(st_bytes) - 3)
    f.write(b'Z')
p = dfvm_store('check', 'models/tiny', ok=False)
check('dfvm-store check of a model that changed', p.returncode == 1 and 'has changed or is gone' in p.stdout, p.stdout[-200:])

shutil.rmtree(work)
if fails:
    print(f'store: {fails} of {count} checks failed')
    sys.exit(1)
print(f'store: {count} checks passed')
