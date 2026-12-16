#!/usr/bin/env python3
"""Check graphs over several hosts:

  python3 graph_check.py DFVMD DFVM_AS GRAPH.dfasm PROG.dfasm PORT

GRAPH.dfasm is the DFVM assembly of graph.al, PROG.dfasm that of prog.al,
which has no graph.  The script starts two daemons, on PORT and PORT + 1,
and runs the graph in one process, over both daemons and with pages that
it plays itself, with nodes that break, hosts that are lost and pages that
send nonsense.  `--random SECONDS` at the end adds random graphs.
"""
import base64, hashlib, json, os, random, re, shutil, signal, socket
import struct, subprocess, sys, tempfile, threading, time

dfvmd, dfvm_as, graph, plain = (os.path.abspath(p) for p in sys.argv[1:5])
port = int(sys.argv[5])
work = tempfile.mkdtemp()
fails, count = [], 0

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

class Daemon:
    def __init__(self, name, port, *options):
        self.name, self.port, self.options = name, port, options
        self.dir = os.path.join(work, name)
        self.start()

    def start(self):
        self.log = open(os.path.join(work, 'log'), 'a+')
        self.p = subprocess.Popen([dfvmd, '--dir', self.dir, '--port', str(self.port), '--dfvm-as', dfvm_as, *self.options],
                                  stderr=self.log, stdin=subprocess.DEVNULL)
        for _ in range(100):
            try:
                socket.create_connection(('127.0.0.1', self.port), timeout=5).close()
                break
            except OSError:
                time.sleep(0.05)
        self.token = open(os.path.join(self.dir, 'token')).read().strip()
        self.place = {'url': f'http://127.0.0.1:{self.port}', 'token': self.token}

    def stop(self, sig=signal.SIGTERM):
        self.p.send_signal(sig)
        self.p.wait()

    def open(self, method, path, body=b'', token=None, headers=''):
        s = socket.create_connection(('127.0.0.1', self.port), timeout=30)
        auth = f'Authorization: Bearer {self.token if token is None else token}\r\n' if token != '' else ''
        s.sendall(f'{method} {path} HTTP/1.1\r\nHost: x\r\n{auth}{headers}Content-Length: {len(body)}\r\n\r\n'.encode() + body)
        return s

    def ask(self, method, path, body=b'', **k):
        s = self.open(method, path, body, **k)
        f = s.makefile('rb')
        status = int(f.readline().split()[1])
        n = 0
        while (l := f.readline().strip()):
            if l.lower().startswith(b'content-length:'):
                n = int(l.split(b':')[1])
        data = f.read(n)
        s.close()
        return status, data

    def load(self, path):
        st, d = self.ask('POST', '/v1/programs', open(path, 'rb').read())
        return json.loads(d)['id']

    def runs(self):
        return json.loads(self.ask('GET', '/v1/runs')[1])['runs']

class Graph:
    """a graph that runs: its lines as they come"""
    def __init__(self, d, id, hosts={}, args=[], seconds=20, body=None):
        if body is None:
            body = json.dumps({'hosts': hosts, 'args': args, 'seconds': seconds}).encode()
        self.s = d.open('POST', f'/v1/programs/{id}/graph', body)
        self.f = self.s.makefile('rb')
        self.status = int(self.f.readline().split()[1])
        head = b''
        while (l := self.f.readline()) not in (b'\r\n', b''):
            head += l.lower()
        self.chunked = b'transfer-encoding: chunked' in head
        self.lines = []
        if not self.chunked:
            self.error = json.loads(self.f.read(int(re.search(rb'content-length: (\d+)', head)[1])))['error']
        else:
            self.next()
            self.join = self.lines[0].get('join', {})

    def next(self):
        l = self.f.readline()
        if l in (b'0\r\n', b''):
            return None
        data = self.f.read(int(l, 16) + 2)
        self.lines += [json.loads(x) for x in data.decode().splitlines() if x]
        return self.lines[-1]

    def all(self):
        while self.next():
            pass
        self.s.close()
        self.end = self.lines[-1]
        self.out = ''.join(l['out'] for l in self.lines if 'out' in l)
        self.err = ''.join(l['err'] for l in self.lines if 'err' in l)
        return self

def want(n):
    return '%d\n%d\n' % (n, sum(k * k for k in range(n)))

# --- a page: the other end of a WebSocket, by hand ---

def frame(kind, edge=0, count=0, payload=b''):
    return struct.pack('<IBBHII', len(payload), ord(kind), 0, edge, count, 0) + payload

class Page:
    def __init__(self, d, key, hello=True):
        self.d, self.key, self.buf = d, key, b''
        st, b = d.ask('GET', '/v1/graphs/' + key, token='')
        self.about = json.loads(b)
        self.s = socket.create_connection(('127.0.0.1', d.port), timeout=10)
        nonce = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(f'GET /v1/graphs/{key} HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
                       f'Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {nonce}\r\n\r\n'.encode())
        head = b''
        while not head.endswith(b'\r\n\r\n'):
            c = self.s.recv(1)
            if not c:
                break
            head += c
        self.status = int(head.split()[1])
        digest = base64.b64encode(hashlib.sha1((nonce + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest())
        self.accepted = digest in head

    def send(self, data, kind=2, mask=True, last=True):
        n = len(data)
        h = bytes([(128 if last else 0) | kind])
        m = 128 if mask else 0
        h += bytes([m | n]) if n < 126 else bytes([m | 126]) + struct.pack('>H', n) if n < 65536 else bytes([m | 127]) + struct.pack('>Q', n)
        if mask:
            k = os.urandom(4)
            data = bytes(b ^ k[i & 3] for i, b in enumerate(data))
            h += k
        try:
            self.s.sendall(h + data)
        except OSError:
            pass

    def message(self):
        """the next message: its kind and bytes, or 0 at the end"""
        def need(n):
            b = b''
            while len(b) < n:
                try:
                    c = self.s.recv(n - len(b))
                except OSError:
                    c = b''
                if not c:
                    raise EOFError
                b += c
            return b
        try:
            a, n = need(2)
            if n == 126: n = struct.unpack('>H', need(2))[0]
            elif n == 127: n = struct.unpack('>Q', need(8))[0]
            return a & 15, need(n)
        except EOFError:
            return 0, b''

    def frames(self):
        """the frames that come, until the end; self.bye is the reason"""
        self.bye = None
        while True:
            kind, data = self.message()
            if kind == 8:
                self.bye = struct.unpack('>H', data[:2])[0], data[2:].decode()
            if kind in (0, 8):
                return
            self.buf += data
            while len(self.buf) >= 16:
                n, k, _, edge, cnt, _ = struct.unpack('<IBBHII', self.buf[:16])
                if len(self.buf) < 16 + n:
                    break
                yield chr(k), edge, cnt, self.buf[16:16 + n]
                self.buf = self.buf[16 + n:]

    def ready(self, g, readers):
        """say that this part is ready; readers: how many read each edge"""
        self.send(frame('G', payload=json.dumps(g.lines[0]['graph'], separators=(',', ':')).encode()))
        self.send(frame('R', payload=struct.pack('<%dq' % len(readers), *readers)))

    def square(self, g, most=0):
        """play the host far with one node in the first way of graph.al"""
        self.ready(g, (1, 0, 0))
        self.got, may, todo, done, told = [], 0, [], False, False
        for kind, edge, cnt, data in self.frames():
            if kind == 'S': self.share = struct.unpack('<3q', data)
            if kind == 'C': may += cnt
            if kind == 'D': todo += struct.unpack('<%dq' % cnt, data)
            if kind == 'E': done = True
            while todo and may and not (most and len(self.got) >= most):
                v = todo.pop(0)
                self.got.append(v)
                may -= 1
                self.send(frame('D', 1, 1, struct.pack('<4q', 16, v, v * v, 0)[:24]))
                self.send(frame('C', 0, 1))
            if most and len(self.got) >= most and not told:
                told = True
                self.send(frame('K', 0))
            if done and (told or not todo):
                if told:
                    if todo: self.send(frame('B', 0, len(todo), struct.pack('<%dq' % len(todo), *todo)))
                    self.send(frame('F', 0))
                self.send(frame('E', 1))
                self.send(frame('Z'))
                done = False

def wait_for(f, seconds=5):
    end = time.time() + seconds
    while time.time() < end:
        if f():
            return True
        time.sleep(0.02)
    return False

def parts():
    o = subprocess.run(['ps', '-axo', 'pid=,stat=,command='], capture_output=True, text=True).stdout
    return [l for l in o.splitlines() if re.match(r'\s*\d+\s+[^Z]\S*\s+part:', l)]

def descriptors(pid):
    if os.path.isdir(f'/proc/{pid}/fd'):
        return len(os.listdir(f'/proc/{pid}/fd'))
    return len(subprocess.run(['lsof', '-p', str(pid)], capture_output=True, text=True).stdout.splitlines())

def memory(pid):
    return int(subprocess.run(['ps', '-o', 'rss=', '-p', str(pid)], capture_output=True, text=True).stdout)

a = Daemon('a', port)
b = Daemon('b', port + 1)
try:
    id = a.load(graph)

    # the places
    for name, hosts, hosts_seen in (
            ('here', {}, ['here+left+right+far+sink']),
            ('here_named', {'left': 'here', 'sink': 'here'}, ['here+left+right+far+sink']),
            ('two', {'far': b.place}, ['far', 'here+left+right+sink']),
            ('two_merged', {'far': b.place, 'left': b.place}, ['here+right+sink', 'left+far']),
            ('slash', {'far': dict(b.place, url=b.place['url'] + '/')}, ['far', 'here+left+right+sink']),
            ('localhost', {'far': dict(b.place, url=f'http://localhost:{b.port}')}, ['far', 'here+left+right+sink']),
            ('itself', {'far': a.place, 'sink': b.place}, ['far', 'here+left+right', 'sink'])):
        for args in ([], [0], [1, 1], [2000, 1], [500, 64, 4, 2, 0, 0, 1000]):
            g = Graph(a, id, hosts, args).all()
            n = args[0] if args else 100
            check(f'run_{name}_{args}', g.out == want(n) and g.end['status'] == 0 and g.err == ''
                  and sorted(l['host'] for l in g.lines if l.get('ready')) == sorted(hosts_seen), g.lines[1:])
    e = {x['name']: x for x in g.end['edges']}
    check('edges', e['work']['values'] == 500 and e['work']['bytes'] == 4000 and e['done']['values'] == 500
          and e['sums']['values'] == 500, g.end)
    d = g.lines[0]['graph']
    check('description', d['graph'] == 'squares' and [x['name'] for x in d['edges']] == ['work', 'done', 'sums']
          and d['nodes'][1] == {'name': 'square', 'host': 'left', 'copies': 4, 'reads': [0], 'writes': [1]}, d)
    for lim in (1, 2, 30):
        for size in (1, 3, 100):
            g = Graph(a, id, {'left': b.place, 'sink': b.place}, [1000, size, 3, 1, lim]).all()
            check(f'early_{lim}_{size}', g.out == want(1000), g.lines[1:])

    # the file hosts
    with open(a.dir + '/hosts', 'w') as f:
        f.write(f'# the machines\nother http://127.0.0.1:1 x\n  bee\t{b.place["url"]}  {b.token}\nlast http://127.0.0.1:2 y')
    g = Graph(a, id, {'far': 'bee'}).all()
    check('hosts_file', g.out == want(100) and any(l.get('host') == 'far' for l in g.lines), g.lines[1:])
    g = Graph(a, id, {'far': 'last'}).all()
    check('hosts_file_last', 'cannot connect to http://127.0.0.1:2' in g.end.get('error', ''), g.end)

    # requests that are wrong
    other = a.load(plain)
    for name, program, kw, status, text in (
            ('no_program', '0' * 64, {}, 404, 'no such program'),
            ('no_graph', other, {}, 400, 'no graph'),
            ('no_json', id, {'body': b'{"hosts"'}, 400, 'JSON'),
            ('no_object', id, {'body': b'[]'}, 400, 'JSON'),
            ('empty', id, {'body': b''}, 400, 'JSON'),
            ('hosts_list', id, {'body': b'{"hosts":[1]}'}, 400, 'hosts'),
            ('unknown_host', id, {'hosts': {'lefd': 'here'}}, 400, 'lefd'),
            ('unknown_place', id, {'hosts': {'left': 'nowhere'}}, 400, 'left'),
            ('number_place', id, {'hosts': {'left': 5}}, 400, 'left'),
            ('no_token', id, {'hosts': {'left': {'url': 'http://127.0.0.1:1'}}}, 400, 'left'),
            ('https', id, {'hosts': {'left': {'url': 'https://127.0.0.1:1', 'token': 'x'}}}, 400, 'address'),
            ('no_port', id, {'hosts': {'left': {'url': 'http://127.0.0.1', 'token': 'x'}}}, 400, 'address'),
            ('name', id, {'hosts': {'left': {'url': 'http://example.com:80', 'token': 'x'}}}, 400, 'address'),
            ('args_object', id, {'body': b'{"args":{}}'}, 400, 'args'),
            ('args_nested', id, {'body': b'{"args":[[1]]}'}, 400, 'args'),
            ('seconds_0', id, {'seconds': 0}, 400, 'seconds'),
            ('seconds_text', id, {'seconds': 'x'}, 400, 'seconds'),
            ('seconds_many', id, {'seconds': 601}, 400, 'seconds'),
            ('size_0', id, {'args': [10, 0]}, 400, 'size of an edge'),
            ('size_large', id, {'args': [10, 2000000]}, 400, 'size of an edge'),
            ('no_number', id, {'args': [10, 'four']}, 400, 'no number')):
        g = Graph(a, program, **kw)
        check('wrong_' + name, not g.chunked and g.status == status and text in g.error, (g.status, vars(g)))
    check('part_needs_upgrade', a.ask('POST', f'/v1/programs/{id}/part?hosts=left')[0] == 400)
    check('graph_needs_token', a.ask('POST', f'/v1/programs/{id}/graph', b'{}', token='')[0] == 401
          and a.ask('POST', f'/v1/programs/{id}/part?hosts=left', token='', headers='Upgrade: dfvm-part\r\n')[0] == 401)

    # nodes that break
    for how, text in ((1, 'ended with status 3'), (2, 'ended by signal'), (4, 'ended with status 1'), (5, 'ended with status 0')):
        for name, hosts in (('here', {}), ('there', {'far': b.place})):
            t0 = time.time()
            g = Graph(a, id, hosts, [100, 1, 1, 1, 0, how]).all()
            check(f'broken_{how}_{name}', 'status' not in g.end and text in g.end['error'] and 'far' in g.end['host']
                  and time.time() - t0 < 3 and (how != 4 or 'this number is not wanted' in g.err), g.lines[1:])
    g = Graph(a, id, {'far': b.place}, [100, 1, 1, 1, 0, 3], seconds=1).all()
    check('time', g.end['reason'] == 'time' and 900 < g.end['ms'] < 3000, g.end)
    g = Graph(a, id, {'far': b.place}, [100, 4, 1, 1, 0, 6]).all()
    text = ''.join('%d\n' % i for i in range(100000))
    check('output', ''.join(l.get('out', '') for l in g.lines if l.get('host') == 'far') == text and g.end['status'] == 0, g.end)
    check('nothing_left', wait_for(lambda: not parts() and not a.runs() and not b.runs()), (parts(), a.runs(), b.runs()))

    # stopped, and left by its client
    def hang(hosts={'far': b.place}):
        g = Graph(a, id, hosts, [100, 1, 1, 1, 0, 3])
        while not g.lines[-1].get('started'):
            g.next()
        time.sleep(0.1)
        return g
    g = hang()
    check('two_runs', len(a.runs()) == 1 and len(b.runs()) == 1, (a.runs(), b.runs()))
    check('stop', a.ask('DELETE', f'/v1/runs/{g.lines[0]["run"]}')[0] == 200)
    g.all()
    check('stopped', g.end['reason'] == 'stopped' and 'status' not in g.end, g.end)
    g = hang()
    g.s.close()
    g.f.close()
    check('client_gone', wait_for(lambda: not parts() and not a.runs() and not b.runs()), (parts(), a.runs(), b.runs()))

    # hosts that are not there
    g = Graph(a, id, {'far': {'url': 'http://127.0.0.1:1', 'token': 'x'}}).all()
    check('no_daemon', 'cannot connect to http://127.0.0.1:1' in g.end['error'] and g.end['host'] == 'far', g.end)
    g = Graph(a, id, {'far': dict(b.place, token='f' * 64)}).all()
    check('wrong_token', 'token' in g.end['error'] and g.end['host'] == 'far' and 'f' * 64 not in json.dumps(g.lines), g.end)
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
    s.listen()
    g = Graph(a, id, {'far': {'url': 'http://127.0.0.1:%d' % s.getsockname()[1], 'token': 'x'}})
    c, _ = s.accept()
    c.recv(10000)
    c.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi')
    g.all()
    check('no_dfvmd', 'no daemon of this kind' in g.end['error'], g.end)
    for text in (b'\0' * 100000, b'x' * 100000):
        g = Graph(a, id, {'far': {'url': 'http://127.0.0.1:%d' % s.getsockname()[1], 'token': 'x'}})
        c, _ = s.accept()
        c.recv(10000)
        c.sendall(text)
        g.all()
        check('nonsense', 'no daemon of this kind' in g.end['error'], g.end)
    g = Graph(a, id, {'far': {'url': 'http://127.0.0.1:%d' % s.getsockname()[1], 'token': 'x'}}, seconds=1).all()
    check('silent_daemon', g.end['reason'] == 'time', g.end)
    g = hang()
    b.stop(signal.SIGKILL)
    t0 = time.time()
    g.all()
    check('daemon_dies', 'is gone' in g.end['error'] and g.end['host'] == 'far' and time.time() - t0 < 3, g.end)
    b.start()
    g = hang({'far': a.place, 'sink': b.place})
    os.kill(int([l for l in parts() if 'part:sink' in l][0].split()[0]), signal.SIGKILL)
    g.all()
    check('part_dies', 'signal 9' in g.end['error'] and g.end['host'] == 'sink', g.end)

    # a daemon that has lost the program gets it again
    b.ask('DELETE', f'/v1/programs/{id}')
    g = Graph(a, id, {'far': b.place}).all()
    check('program_sent', g.out == want(100) and b.ask('GET', f'/v1/programs/{id}')[0] == 200, g.end)
    os.unlink([os.path.join(p, f) for p, _, fs in os.walk(a.dir) for f in fs if f == id + '.dfasm'][0])
    b.ask('DELETE', f'/v1/programs/{id}')
    g = Graph(a, id, {'far': b.place}).all()
    check('program_text_lost', 'no text of the program' in g.end['error'], g.end)
    check('program_text_again', a.load(graph) == id and Graph(a, id, {'far': b.place}).all().out == want(100))

    # a page
    g = Graph(a, id, {'far': 'join'}, [200, 8])
    key = g.join['far']
    check('key', re.fullmatch('[0-9a-f]{32}', key) and list(g.join) == ['far'], g.join)
    st, t = a.ask('GET', f'/v1/graphs/{key}/program', token='')
    check('page_program', st == 200 and t == open(graph, 'rb').read(), st)
    p = Page(a, key)
    check('page_about', p.about == {'host': 'far', 'args': ['200', '8'], 'program': id}, p.about)
    check('page_accept', p.status == 101 and p.accepted)
    check('page_key_used', a.ask('GET', '/v1/graphs/' + key, token='')[0] == 404 and Page(a, key).status == 404)
    th = threading.Thread(target=p.square, args=(g,))
    th.start()
    g.all()
    th.join(5)
    check('page', g.out == want(200) and g.end['status'] == 0 and p.got and p.bye == (1000, ''), (g.end, g.out, p.bye))
    check('page_share', p.share == (2, 0, 0), p.share)
    for most in (1, 5):
        g = Graph(a, id, {'far': 'join', 'left': b.place}, [200, 3])
        p = Page(a, g.join['far'])
        th = threading.Thread(target=p.square, args=(g, most))
        th.start()
        g.all()
        th.join(5)
        check(f'page_early_{most}', g.out == want(200) and len(p.got) <= most, (g.end, p.got))
    g = Graph(a, id, {'far': 'join'})
    p = Page(a, g.join['far'])
    p.send(b'hello', kind=9)
    check('ping', p.message() == (10, b'hello'))
    p.s.close()
    g.all()
    check('page_closes', g.end['error'] == 'the page went away' and g.end['host'] == 'far', g.end)
    g = Graph(a, id, {'far': 'join'}, seconds=1).all()
    check('page_never_comes', g.end['reason'] == 'time', g.end)
    g = Graph(a, id, {'far': 'join'})
    p = Page(a, g.join['far'])
    p.send(frame('X', payload=b'some words\n') + frame('Q', count=1, payload='no canvas hére'.encode()))
    g.all()
    check('page_fails', g.err == 'some words\n' and g.end['error'] == 'no canvas hére' and g.end['host'] == 'far', g.lines[1:])
    g = Graph(a, id, {'far': 'join', 'right': b.place}, [100, 1, 1, 1, 0, 0])
    p = Page(a, g.join['far'])
    b.stop(signal.SIGKILL)
    list(p.frames())
    g.all()
    check('page_hears_why', p.bye and p.bye[0] == 4000 and p.bye[1].startswith('right: the connection to'), p.bye)
    b.start()

    # a page that does not keep to the rules: the graph ends, the daemon
    # goes on
    work_frame = struct.pack('<4q', 16, 1, 1, 0)[:24]
    bad = {
        'other_graph': [frame('G', payload=b'{"graph":"x"}')],
        'twice': ['ready', frame('G', payload=b'{}')],
        'early_data': [frame('D', 1, 1, work_frame)],
        'no_credit': ['ready', frame('D', 1, 1000, work_frame * 1000)],
        'wrong_edge': ['ready', frame('D', 9, 1, work_frame)],
        'not_mine': ['ready', frame('D', 0, 1, b'12345678')],
        'much_credit': ['ready', frame('C', 0, 100)],
        'short': ['ready', frame('D', 1, 1, work_frame[:10])],
        'long': ['ready', frame('D', 1, 1, work_frame + b'12345678')],
        'length': ['ready', frame('D', 1, 1, struct.pack('<q', 1 << 31) + b'x' * 16)],
        'count': ['ready', frame('D', 1, 0xffffffff, work_frame)],
        'kind': ['ready', frame('\xff')],
        'hub_kind': ['ready', frame('S')],
        'readers': ['graph', frame('R', payload=b'123')],
        'ready_first': [frame('R', payload=b'\0' * 24)],
        'end_first': ['graph', frame('Z')],
        'huge': [struct.pack('<IBBHII', 0xfffffff0, ord('D'), 0, 1, 1, 0)],
    }
    for name, frames in bad.items():
        g = Graph(a, id, {'far': 'join'}, [100, 4])
        p = Page(a, g.join['far'])
        for f in frames:
            if f in ('ready', 'graph'):
                d = json.dumps(g.lines[0]['graph'], separators=(',', ':')).encode()
                p.send(frame('G', payload=d))
                if f == 'ready':
                    p.send(frame('R', payload=struct.pack('<3q', 1, 0, 0)))
                    while not g.lines[-1].get('started'):
                        g.next()
            else:
                p.send(f)
        g.all()
        check('bad_' + name, 'error' in g.end and g.end['host'] == 'far' and 'reason' not in g.end, g.end)
        p.s.close()
    for name, send in (('unmasked', dict(mask=False)), ('in_pieces', dict(last=False)), ('extension', dict(kind=66))):
        g = Graph(a, id, {'far': 'join'})
        p = Page(a, g.join['far'])
        p.send(b'x', **send)
        g.all()
        check('bad_' + name, g.end.get('error') == 'the page went away', g.end)
    rnd = random.Random(3)
    for k in range(60):
        g = Graph(a, id, {'far': 'join'}, [100, 4])
        p = Page(a, g.join['far'])
        if k % 3: p.ready(g, (rnd.choice((1, 0, -1, 1 << 62)), rnd.randrange(3), 0))
        for _ in range(rnd.randrange(1, 8)):
            if k % 2:
                p.send(frame(rnd.choice('DECKBFZOXGR'), rnd.randrange(4), rnd.randrange(4), rnd.randbytes(rnd.choice((0, 8, 16, 24, 48)))))
            else:
                p.send(rnd.randbytes(rnd.randrange(200)))
        p.s.close()
        g.all()
        if 'error' not in g.end:
            check(f'bad_random_{k}', False, g.end)
    check('still_there', Graph(a, id, {'far': b.place}).all().out == want(100))

    # nothing is left behind
    check('all_gone', wait_for(lambda: not parts() and not a.runs() and not b.runs()), (parts(), a.runs(), b.runs()))
    def rounds(n):
        for i in range(n):
            Graph(a, id, {'far': b.place}, [20, 4, 1, 1, i % 3, i % 2]).all()
            g = Graph(a, id, {'far': 'join'}, [50])
            p = Page(a, g.join['far'])
            if i % 2:
                p.square(g)
            p.s.close()
            g.all()
        time.sleep(0.3)
        return [f(d.p.pid) for d in (a, b) for f in (descriptors, memory)]
    m0, m1 = rounds(40), rounds(80)
    check('descriptors', m1[0] <= m0[0] + 1 and m1[2] <= m0[2] + 1, (m0, m1))
    check('memory', m1[1] - m0[1] < 2048 and m1[3] - m0[3] < 2048, (m0, m1))
    check('no_zombies', not any(subprocess.run(['pgrep', '-P', str(d.p.pid)], capture_output=True).stdout for d in (a, b)))

    if len(sys.argv) > 7:
        # random graphs
        rnd, end, n = random.Random(), time.time() + float(sys.argv[7]), 0
        while time.time() < end:
            n += 1
            args = [rnd.choice([0, 1, 5, 50, 300, 2000]), rnd.choice([1, 2, 3, 4, 8, 64, 1000]), rnd.randint(1, 4),
                    rnd.randint(1, 3), rnd.choice([0, 0, 1, 3, 20]), 0, rnd.choice([0, 1, 100])]
            hosts = {h: rnd.choice(['here', a.place, b.place]) for h in ('left', 'right', 'far', 'sink')}
            g = Graph(a, id, hosts, args).all()
            if g.out != want(args[0]) or g.end.get('status') != 0:
                check(f'random', False, (args, hosts, g.lines[1:]))
        print(n, 'random graphs')
finally:
    for d in (a, b):
        d.p.kill()
        d.p.wait()
    if fails:
        print(open(os.path.join(work, 'log')).read()[-1500:])
    shutil.rmtree(work, ignore_errors=True)
print(f'graphs: {count - len(fails)} checks passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
