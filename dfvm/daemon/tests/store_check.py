#!/usr/bin/env python3
"""Check the store of objects in dfvmd (DAEMON.md, "The store"):

  python3 store_check.py DFVMD DFVM_AS STORE.dfasm PROG.dfasm PORT

The hub on PORT, the daemons a and b on PORT + 1 and PORT + 2, each with a
store of its own; the graph is tests/store.al.

- The requests: HEAD, GET and PUT of objects in pieces, checked against a
  second implementation of BLAKE3 and of the pieces in Python
  (lib/tests/blake3_ref.py); pieces that are changed; trees; names and
  their swaps; what needs the token.
- References between daemons: a blob of 272 MiB, more than a message may
  have, goes over an edge as 48 bytes; a node that reads a hundredth of
  it moves about a hundredth of its bytes (the groups in the store of the
  reading daemon, the blocks of its file, what the daemon counts, and
  what somebody on the line sees); hub and other daemons in every place;
  the whole blob as a view; a second read that moves nothing.
- A daemon that cannot reach the one that has the object: the pieces
  come through the hub, which keeps nothing of them.
- What is refused: a byte changed on the line, bytes changed in the store
  of the daemon that has the object (the pieces have its proof, but not
  its id), also when they come through the hub, a link for objects that
  no graph has, or has no more.
"""
import json, os, signal, socket, struct, sys, threading, time, traceback

from daemons import *
import blake3_ref as ref

MIB = 272                       # the large blob: more than a message may have
SIZE = MIB * 1048576
SMALL = 16                      # the blobs of the other cases
GROUP = 65536


class Tap:
    """A listener on the way to the daemon d: change(conn, way, at, data)
    gets what is sent (way 0: to the daemon) from byte at on, and returns
    what is passed on.  With drop, the first drop connections for objects
    are cut off at once: who dials them cannot reach the daemon."""
    def __init__(self, d, change=lambda conn, way, at, data: data, drop=0):
        self.d, self.change, self.drop = d, change, drop
        self.conns = []
        self.s = socket.create_server(('127.0.0.1', 0))
        self.place = dict(d.place, url='http://127.0.0.1:%d' % self.s.getsockname()[1])
        self.all = []
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                c, _ = self.s.accept()
            except OSError:
                return
            t = socket.create_connection(('127.0.0.1', self.d.port))
            self.all += [c, t]
            conn = {'first': [b'', b''], 'bytes': [0, 0]}
            self.conns.append(conn)
            threading.Thread(target=self.pump, args=(conn, 0, c, t), daemon=True).start()
            threading.Thread(target=self.pump, args=(conn, 1, t, c), daemon=True).start()

    def pump(self, conn, way, a, b):
        try:
            while data := a.recv(65536):
                at = conn['bytes'][way]
                conn['bytes'][way] += len(data)
                if len(conn['first'][way]) < 1 << 20:
                    conn['first'][way] += data
                if way == 0 and at == 0 and data[:8] == b'dfvm-o1\n' and self.drop > 0:
                    self.drop -= 1
                    conn['dropped'] = True
                    break
                b.sendall(self.change(conn, way, at, data))
        except OSError:
            pass
        for s in (a, b):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def objects(self):
        return [c for c in self.conns if c['first'][0][:8] == b'dfvm-o1\n']

    def close(self):
        for s in [self.s] + self.all:
            s.close()


def made(n, seed):
    x = (seed * 2 + 1) & (2**64 - 1)
    out = bytearray(n)
    for i in range(n):
        x ^= (x << 13) & (2**64 - 1)
        x ^= x >> 7
        x ^= (x << 17) & (2**64 - 1)
        out[i] = x & 255
    return bytes(out)


def piece_of(data, ga, gb, kind='p', arg=b''):
    g = ref.groups(len(data))
    gb = min(gb, g)
    nodes = b''
    if g > 1 and (ga, gb) != (0, g):
        nodes = ref.proof(ref.tree(data, kind, arg)[1], g, ga, gb)
    return b'alpiece1' + struct.pack('<4Q', len(data), ga, gb, len(nodes)) + nodes + data[ga * GROUP:gb * GROUP]


def ask(d, method, path, body=b'', token=None):
    """status, headers (lower case), body"""
    s = d.open(method, path, body, token=token)
    f = s.makefile('rb')
    status = int(f.readline().split()[1])
    heads = {}
    while (l := f.readline().strip()):
        k, _, v = l.partition(b':')
        heads[k.decode().lower()] = v.strip().decode()
    data = b'' if method == 'HEAD' else f.read(int(heads.get('content-length', 0)))
    s.close()
    return status, heads, data


def store_of(d):
    return os.path.join(work, d.name + '-store')


def obj_file(d, hexid, suffix='', top='objects'):
    return os.path.join(store_of(d), top, hexid[:2], hexid[2:] + suffix)


def daemon(name, port):
    return Daemon(name, port, '--silence', '5', '--store', os.path.join(work, name + '-store'))


hub, a, b = daemon('hub', port), daemon('a', port + 1), daemon('b', port + 2)


def run(hosts, args, seconds=120, d=hub):
    body = json.dumps({'hosts': hosts, 'args': [str(x) for x in args], 'seconds': seconds}).encode()
    return Graph(d, ids[d.name], body=body).all()


def lines(g):
    return sorted(l for l in g.out.split('\n') if l)


def left():
    return wait_for(lambda: not parts() and not hub.runs() and not a.runs() and not b.runs(), 12)


def have(d, hexid):
    """how many groups of an object that is being fetched the daemon has"""
    try:
        return sum(open(obj_file(d, hexid, '.have'), 'rb').read())
    except OSError:
        return -1


try:
    # --- the requests
    data = made(300000, 5)                      # 5 groups
    h = ref.blake3(data).hex()
    st, hs, _ = ask(a, 'HEAD', '/v1/objects/' + h)
    check('head_none', st == 404, st)
    st, hs, d = ask(a, 'GET', '/v1/objects/' + h)
    check('get_none', st == 404 and b'not in this store' in d, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, piece_of(data, 1, 3))
    check('put_part', st == 202 and json.loads(d) == {'whole': False}, (st, d))
    st, hs, _ = ask(a, 'HEAD', '/v1/objects/' + h)
    check('head_part', st == 404, st)
    bad = bytearray(piece_of(data, 3, 5))
    bad[-9] ^= 4
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, bytes(bad))
    check('put_changed', st == 400 and b'do not have the id' in d, (st, d))
    bad = bytearray(piece_of(data, 3, 5))
    bad[41] ^= 4
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, bytes(bad))
    check('put_changed_node', st == 400 and b'do not have the id' in d, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, piece_of(made(300000, 6), 3, 5))
    check('put_other', st == 400, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, b'no piece at all')
    check('put_no_piece', st == 400, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, piece_of(data, 3, 5))
    check('put_more', st == 202, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, piece_of(data, 0, 1))
    check('put_last', st == 201 and json.loads(d) == {'whole': True}, (st, d))
    check('put_file', open(obj_file(a, h), 'rb').read() == data
          and open(obj_file(a, h, top='outboard'), 'rb').read() == ref.tree(data)[1])
    st, hs, _ = ask(a, 'HEAD', '/v1/objects/' + h)
    check('head', st == 200 and hs.get('x-object-length') == '300000' and hs.get('x-object-kind') == 'blob', (st, hs))
    for name, q, ga, gb in (('get_range', '?from=70000&to=140000', 1, 3), ('get_first', '?from=0&to=1', 0, 1),
                            ('get_last', '?from=299999&to=300000', 4, 5), ('get_all', '', 0, 5),
                            ('get_from', '?from=200000', 3, 5)):
        st, hs, d = ask(a, 'GET', '/v1/objects/' + h + q)
        fine = st == 200 and d == piece_of(data, ga, gb)
        if fine and (ga, gb) != (0, 5):
            n = struct.unpack('<Q', d[32:40])[0]
            fine = ref.range_ok(bytes.fromhex(h), 300000, ga, gb, d[40:40 + n], d[40 + n:])
        check(name, fine, (st, len(d)))
    st, _, d = ask(a, 'GET', '/v1/objects/' + h + '?from=400000&to=500000')
    check('get_beyond', st == 416, (st, d))
    st, _, d = ask(a, 'GET', '/v1/objects/' + h + '?kind=tree')
    check('get_other_kind', st == 404, (st, d))
    st, _, d = ask(a, 'GET', '/v1/objects/' + h, token='')
    check('get_no_token', st == 401, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + h, piece_of(data, 0, 1), token='0' * 64)
    check('put_wrong_token', st == 401, (st, d))
    st, _, d = ask(a, 'GET', '/v1/objects/abc')
    check('get_no_id', st == 404, (st, d))
    # a small object in one piece, and a tree
    small = b'one small object\n'
    hsm = ref.blake3(small).hex()
    st, _, d = ask(a, 'PUT', '/v1/objects/' + hsm, piece_of(small, 0, 1))
    check('put_small', st == 201 and open(obj_file(a, hsm), 'rb').read() == small, (st, d))
    tb = b'alangtr\x01' + struct.pack('<Q', 1) + struct.pack('<BBHIQ', 0, 0, 5, 0, len(small)) + bytes(32) + bytes.fromhex(hsm) + b'small'
    th = ref.blake3(tb, 32, 'd', b'alang store 2026-12 tree').hex()
    tp = b'alpiece1' + struct.pack('<4Q', len(tb), 0, 1, 0) + tb
    st, _, d = ask(a, 'PUT', '/v1/objects/' + th, tp)
    check('put_tree_as_blob', st == 400, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/objects/' + th + '?kind=tree&len=1', tp)
    check('put_tree', st == 201 and open(obj_file(a, th, '.tree'), 'rb').read() == tb, (st, d))
    st, hs, d = ask(a, 'GET', '/v1/objects/' + th + '?kind=tree')
    check('get_tree', st == 200 and d == tp and hs.get('x-object-kind') == 'tree', (st, hs))
    # names
    st, _, d = ask(a, 'GET', '/v1/names/runs/one')
    check('name_none', st == 404, (st, d))
    st, _, d = ask(a, 'PUT', f'/v1/names/runs/one?old=none&id={th}&kind=tree&len=1')
    check('name_set', st == 200 and json.loads(d) == {'version': 1}, (st, d))
    st, _, d = ask(a, 'GET', '/v1/names/runs/one')
    j = json.loads(d) if st == 200 else {}
    check('name_get', (j.get('name'), j.get('version'), j.get('kind'), j.get('id'), j.get('len')) == ('runs/one', 1, 'tree', th, 1), (st, d))
    st, _, d = ask(a, 'PUT', f'/v1/names/runs/one?old=none&id={h}&kind=blob&len=300000')
    check('name_swap_old', st == 412, (st, d))
    st, _, d = ask(a, 'PUT', f'/v1/names/runs/one?old={hsm}&id={h}&kind=blob&len=300000')
    check('name_swap_other', st == 412, (st, d))
    st, _, d = ask(a, 'PUT', f'/v1/names/runs/one?old={th}&id={h}&kind=blob&len=300000')
    check('name_swap', st == 200 and json.loads(d) == {'version': 2}, (st, d))
    st, _, d = ask(a, 'GET', '/v1/names/runs/one')
    j = json.loads(d) if st == 200 else {}
    check('name_moved', (j.get('version'), j.get('kind'), j.get('id'), j.get('len')) == (2, 'blob', h, 300000), (st, d))
    check('name_file', os.path.exists(os.path.join(store_of(a), 'names', 'runs%2Fone', '2')))
    st, _, d = ask(a, 'PUT', f'/v1/names/runs/one?old={h}&id=none')
    st2, _, d2 = ask(a, 'GET', '/v1/names/runs/one')
    check('name_taken_away', st == 200 and st2 == 404, (st, d, st2, d2))
    st, _, d = ask(a, 'GET', '/v1/names/runs/one', token='')
    check('name_no_token', st == 401, (st, d))
    st, _, d = ask(a, 'PUT', '/v1/names/runs/one')
    check('name_no_words', st == 400, (st, d))

    # --- a program that the daemon runs has the store of the daemon
    ids = {d.name: d.load(graph) for d in (hub, a, b)}
    sk = a.open('POST', f'/v1/programs/{ids["a"]}/run?arg=1&arg=1000&arg=3')
    d = sk.makefile('rb').read()
    sk.close()
    st = int(d.split()[1])
    out = ''.join(json.loads(l).get('out', '') for l in d.decode(errors='replace').splitlines() if l.startswith('{'))
    made_id = out.split('made ')[1].split()[0] if 'made ' in out else ''
    check('run_store', 'has 1' in out and 'read 1048576 fine' in out and os.path.exists(obj_file(a, made_id)), (st, d))

    # --- a reference between daemons: a hundredth of 272 MiB
    t0 = time.time()
    g = run({'src': a.place}, [MIB, 10])
    out = lines(g)
    big = out[1].split()[1] if len(out) == 3 and out[1].startswith('made ') else ''
    want = SIZE // 1000 * 10 & -8
    check('reference', out == ['has 0', 'made ' + big, f'read {want} fine'] and g.end.get('status') == 0, (out, g.end))
    print(f'  a blob of {MIB} MiB made, passed as a reference and a hundredth of it read in {time.time() - t0:.1f} s')
    check('holder_has', os.path.getsize(obj_file(a, big)) == SIZE)
    n = have(hub, big)
    blocks = os.stat(obj_file(hub, big, '.part')).st_blocks * 512 if n > 0 else -1
    moved = g.end.get('objects', {}).get('bytes', -1)
    print(f'  the reading daemon has {n} of {SIZE // GROUP} groups ({n * GROUP} bytes, {100 * n * GROUP / SIZE:.2f}%), '
          f'its file takes {blocks} bytes on the disk, and {moved} bytes of pieces came ({100 * moved / SIZE:.2f}%)')
    check('a_hundredth_groups', want // GROUP <= n <= want // GROUP + 2, n)
    check('a_hundredth_blocks', 0 < blocks < SIZE // 50, blocks)
    check('a_hundredth_bytes', want <= moved < want * 1.1 + 2 * GROUP, moved)
    check('not_whole_there', not os.path.exists(obj_file(hub, big)) and os.path.getsize(obj_file(hub, big, '.part')) == SIZE)
    edges = g.end.get('edges', [])
    check('the_edge_is_small', len(edges) == 1 and edges[0].get('bytes') == 48, edges)
    # again: the groups are here, nothing moves
    g = run({'src': a.place}, [MIB, 10])
    check('again_nothing_moves', lines(g) == ['has 0', 'made ' + big, f'read {want} fine']
          and 'objects' not in g.end and have(hub, big) == n, (lines(g), g.end))
    # another part of it: more groups, the old ones stay
    g = run({'src': a.place}, [MIB, 25])
    n2 = have(hub, big)
    check('more_of_it', lines(g)[2] == f'read {SIZE // 1000 * 25 & -8} fine' and n < n2 <= SIZE // 1000 * 25 // GROUP + 2, (lines(g), n2))
    # the reader on another daemon, the object on the hub; and both away
    # from the hub (smaller blobs)
    small = SMALL * 1048576 // 1000 * 10 & -8
    g = run({'dst': b.place}, [SMALL, 10, 5])
    out = lines(g)
    big5 = out[1].split()[1] if len(out) == 3 else ''
    check('from_the_hub', out == ['has 0', 'made ' + big5, f'read {small} fine']
          and small // GROUP <= have(b, big5) <= small // GROUP + 2 and os.path.exists(obj_file(hub, big5)), (out, have(b, big5)))
    g = run({'src': a.place, 'dst': b.place}, [SMALL, 10, 1])
    out = lines(g)
    big1 = out[1].split()[1] if len(out) == 3 else ''
    check('between_two_others', out == ['has 0', 'made ' + big1, f'read {small} fine'] and big1 != big5
          and small // GROUP <= have(b, big1) <= small // GROUP + 2 and have(hub, big1) == -1
          and not os.path.exists(obj_file(hub, big1)), (out, have(b, big1)))
    check('left', left(), (parts(), a.runs(), b.runs()))

    # the whole blob as a view: it is an object of the reading daemon then
    t0 = time.time()
    g = run({'src': a.place}, [MIB, 1000])
    check('whole_view', lines(g) == ['has 0', 'made ' + big, f'read {SIZE} fine'], (lines(g), g.end))
    print(f'  the whole blob fetched, checked and read in {time.time() - t0:.1f} s')
    same = os.path.exists(obj_file(hub, big)) and os.path.getsize(obj_file(hub, big)) == SIZE
    check('whole_object', same and not os.path.exists(obj_file(hub, big, '.part')) and not os.path.exists(obj_file(hub, big, '.have')))
    check('whole_outboard', same and open(obj_file(hub, big, top='outboard'), 'rb').read() == open(obj_file(a, big, top='outboard'), 'rb').read())
    st, hs, _ = ask(hub, 'HEAD', '/v1/objects/' + big)
    check('whole_head', st == 200 and hs.get('x-object-length') == str(SIZE), (st, hs))
    g = run({'src': a.place}, [MIB, 10])
    check('whole_is_here', lines(g) == ['has 1', 'made ' + big, f'read {want} fine'] and 'objects' not in g.end, (lines(g), g.end))

    # --- what somebody on the line sees, and what a changed byte does
    m = Tap(a)
    g = run({'src': m.place}, [SMALL, 10, 2])
    out = lines(g)
    big2 = out[1].split()[1] if len(out) == 3 else ''
    conns = m.objects()
    seen = sum(c['bytes'][1] for c in conns)
    print(f'  on the line from the daemon that has a blob of {SMALL} MiB: {seen} bytes in {len(conns)} connection(s) for objects '
          f'({100 * seen / (SMALL * 1048576):.2f}%)')
    check('tapped', out == ['has 0', 'made ' + big2, f'read {small} fine'], (out, g.end))
    check('tapped_a_hundredth', len(conns) >= 1 and small <= seen < small + 4 * GROUP, seen)
    plain = struct.pack('<Q', ((SMALL * 1048576 // 2 // 8 + 5 + 2) * 0x9e3779b97f4a7c15) & (2**64 - 1))
    check('tapped_encrypted', all(plain not in c['first'][1] for c in conns))
    check('tapped_no_secrets', all(t.encode() not in c['first'][0] + c['first'][1] for c in conns for t in (a.token, hub.token)))
    old = conns[0]['first'][0][:40] if conns else b''
    m.close()

    def flip(conn, way, at, data):
        # a byte of a piece, on its way from the daemon that has the blob
        if way == 1 and conn['first'][0][:8] == b'dfvm-o1\n' and at <= 100000 < at + len(data):
            data = bytearray(data)
            data[100000 - at] ^= 1
        return bytes(data)

    m = Tap(a, flip)
    g = run({'src': m.place}, [SMALL, 10, 3])
    out = lines(g)
    big3 = out[1].split()[1] if len(out) == 3 else ''
    check('changed_on_the_line', out[:2] == ['has 0', 'made ' + big3] and out[2].startswith('refused: ') and big3 in out[2], (out, g.end))
    check('changed_nothing_kept', have(hub, big3) <= 0 and not os.path.exists(obj_file(hub, big3)), have(hub, big3))
    m.close()
    check('left_tapped', left(), (parts(), a.runs(), b.runs()))

    # a daemon that cannot reach the one that has the object asks through
    # the hub: b's connection for objects to a is cut off, the hub's is not
    m = Tap(a, drop=1)
    g = run({'src': m.place, 'dst': b.place}, [SMALL, 10, 8])
    out = lines(g)
    big8 = out[1].split()[1] if len(out) == 3 else ''
    conns = m.objects()
    check('through_the_hub', out == ['has 0', 'made ' + big8, f'read {small} fine']
          and small // GROUP <= have(b, big8) <= small // GROUP + 2 and have(hub, big8) == -1, (out, g.end, have(b, big8)))
    check('through_the_hub_ways', len(conns) == 2 and conns[0].get('dropped') and conns[0]['bytes'][1] == 0
          and small <= conns[1]['bytes'][1] < small + 4 * GROUP, [(c.get('dropped'), c['bytes']) for c in conns])
    # the whole of it that way, and a piece that the hub changes is refused by
    # the daemon that asked (here: one that a keeps wrong)
    m.drop = 1
    g = run({'src': m.place, 'dst': b.place}, [SMALL, 1000, 8])
    check('through_the_hub_whole', lines(g) == ['has 0', 'made ' + big8, f'read {SMALL * 1048576} fine']
          and os.path.exists(obj_file(b, big8)) and not os.path.exists(obj_file(hub, big8)), (lines(g), g.end))
    g = run({'src': m.place, 'dst': b.place}, [SMALL, 0, 9])
    big9 = lines(g)[1].split()[1]
    p = obj_file(a, big9)
    os.chmod(p, 0o644)
    with open(p, 'r+b') as f:
        f.seek(SMALL * 1048576 // 2 + 70000)
        f.write(b'\x01\x02\x03')
    m.drop = 1
    g = run({'src': m.place, 'dst': b.place}, [SMALL, 10, 9])
    out = lines(g)
    check('through_the_hub_changed', out[:2] == ['has 0', 'made ' + big9] and out[2].startswith('refused: ')
          and 'do not have the id ' + big9 in out[2] and have(b, big9) <= 0, (out, g.end))
    m.close()
    check('left_through_the_hub', left(), (parts(), a.runs(), b.runs()))

    # bytes changed in the store of the daemon that has the object: its
    # pieces come with their proof, and do not have the id
    g = run({'src': a.place}, [SMALL, 0, 4])
    big4 = lines(g)[1].split()[1]
    p = obj_file(a, big4)
    os.chmod(p, 0o644)
    with open(p, 'r+b') as f:
        f.seek(SMALL * 1048576 // 2 + 100000)
        f.write(b'\x55\xaa')
    g = run({'src': a.place}, [SMALL, 10, 4])
    out = lines(g)
    check('changed_in_the_store', out[:2] == ['has 0', 'made ' + big4] and out[2].startswith('refused: ')
          and 'do not have the id ' + big4 in out[2], (out, g.end))
    check('changed_in_the_store_nothing_kept', have(hub, big4) <= 0, have(hub, big4))

    # --- a link for objects that no graph has, or has no more
    for name, hello in (('unknown_link', b'dfvm-o1\n' + b'0123456789abcdef' * 2), ('old_link', old)):
        s = socket.create_connection(('127.0.0.1', a.port), timeout=10)
        s.sendall(hello + bytes(1300))
        try:
            d = s.makefile('rb').read()
        except OSError:
            d = b''
        check(name, len(hello) == 40 and b'200' not in d[:20], d[:100])
        s.close()
    # a part's key is good for its graph only
    st, _, d = ask(hub, 'POST', f'/v1/store/fetch?id={big}&kind=b&len={SIZE}&from=0&to=100', token='0123456789abcdef' * 2)
    check('fetch_no_key', st == 401, (st, d))
    st, _, d = ask(hub, 'POST', f'/v1/store/fetch?id={big}&kind=b&len={SIZE}&from=0&to=100')
    check('fetch_with_the_token', st == 401, (st, d))
    check('left_end', left(), (parts(), a.runs(), b.runs()))
finally:
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('the store', (hub, a, b))
