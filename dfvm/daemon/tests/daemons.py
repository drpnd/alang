"""What the tests of graphs over several hosts share (graph_check.py,
parts_check.py, link_check.py, move_check.py, standby_check.py): the
daemons, a graph that runs, and a page, the other end of a WebSocket, by
hand.  The scripts begin with

  DFVMD DFVM_AS GRAPH.dfasm PROG.dfasm PORT
"""
import base64, hashlib, json, os, random, re, shutil, signal, socket
import struct, subprocess, sys, tempfile, threading, time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../../lib/tests'))
import noise

dfvmd, dfvm_as, graph, plain = (os.path.abspath(p) for p in sys.argv[1:5])
port = int(sys.argv[5])
work = tempfile.mkdtemp()
fails, count = [], 0

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:int(os.environ.get('INFO', 600))])

class Daemon:
    def __init__(self, name, port, *options):
        self.name, self.port, self.options = name, port, options
        self.dir = os.path.join(work, name)
        self.start()

    def start(self):
        self.log = open(os.path.join(work, 'log'), 'a+')
        # the store of objects of the daemons of a test is a folder of the
        # test (a daemon with --store has its own)
        self.p = subprocess.Popen([dfvmd, '--dir', self.dir, '--port', str(self.port), '--dfvm-as', dfvm_as, *self.options],
                                  stderr=self.log, stdin=subprocess.DEVNULL,
                                  env=dict(os.environ, ALANG_STORE=os.path.join(work, 'store')))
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

def ours(pid, known={}):
    """does the process run a program of these daemons?  Other daemons on
    this machine have processes with the same names."""
    if pid not in known:
        try:
            files = os.readlink(f'/proc/{pid}/exe') if os.path.isdir('/proc/self') else \
                subprocess.run(['lsof', '-a', '-p', str(pid), '-d', 'txt', '-Fn'], capture_output=True, text=True).stdout
        except OSError:
            files = ''
        if not files:
            return False        # it has just ended
        known[pid] = os.path.basename(work) + '/' in files
    return known[pid]

def processes(host=''):
    """the processes of graphs, or those of one host (which may share its
    process with others)"""
    o = subprocess.run(['ps', '-axo', 'pid=,stat=,command='], capture_output=True, text=True).stdout
    rows = [l.split(None, 2) for l in o.splitlines()]
    return [int(r[0]) for r in rows if len(r) == 3 and r[1][0] != 'Z'
            and re.match(r'part:(\S*\+)?' + host, r[2]) and ours(int(r[0]))]

def kill(pid, sig=signal.SIGKILL):
    try:
        os.kill(pid, sig)
    except ProcessLookupError:
        pass

def parts():
    return processes()

def descriptors(pid):
    if os.path.isdir(f'/proc/{pid}/fd'):
        return len(os.listdir(f'/proc/{pid}/fd'))
    return len(subprocess.run(['lsof', '-p', str(pid)], capture_output=True, text=True).stdout.splitlines())

def memory(pid):
    return int(subprocess.run(['ps', '-o', 'rss=', '-p', str(pid)], capture_output=True, text=True).stdout)

def finish(what, daemons):
    """stop the daemons, and say how the tests went"""
    for d in daemons:
        d.p.kill()
        d.p.wait()
    if fails:
        print(open(os.path.join(work, 'log')).read()[-1500:])
    shutil.rmtree(work, ignore_errors=True)
    print(f'{what}: {count - len(fails)} checks passed, {len(fails)} failed')
    sys.exit(1 if fails else 0)
