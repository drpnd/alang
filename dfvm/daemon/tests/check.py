#!/usr/bin/env python3
"""Check dfvmd: python3 check.py DFVMD DFVM_AS PROG.dfasm PARSER.dfasm PORT

DFVMD is the daemon, DFVM_AS the assembler for it, PROG.dfasm the DFVM
assembly of prog.al and PARSER.dfasm that of the alang compiler.  The
script starts the daemon on PORT with a folder of its own and sends it
requests: without and with the token, programs that are right and wrong,
runs that end, crash, hang and are stopped, many at once.
"""
import base64, hashlib, json, os, re, shutil, signal, socket, subprocess
import sys, tempfile, threading, time, urllib.parse

dfvmd, dfvm_as, prog, compiler = (os.path.abspath(p) for p in sys.argv[1:5])
port = int(sys.argv[5])
work = tempfile.mkdtemp()
home = os.path.join(work, 'home')
fails, count = [], 0

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:300])

class Daemon:
    def __init__(self, *options, port=port, dir=home):
        self.port, self.dir = port, dir
        self.log = open(os.path.join(work, 'log'), 'a+')
        # its store of objects is a folder of the test
        self.p = subprocess.Popen([dfvmd, '--dir', dir, '--port', str(port), '--dfvm-as', dfvm_as, *options],
                                  stderr=self.log, stdin=subprocess.DEVNULL,
                                  env=dict(os.environ, ALANG_STORE=os.path.join(work, 'store')))
        for _ in range(100):
            try:
                socket.create_connection(('127.0.0.1', port), timeout=5).close()
                break
            except OSError:
                time.sleep(0.05)
        self.token = open(os.path.join(dir, 'token')).read().strip()

    def open(self, method, path, body=b'', token=None, headers=''):
        s = socket.create_connection(('127.0.0.1', self.port), timeout=30)
        auth = f'Authorization: Bearer {self.token if token is None else token}\r\n' if token != '' else ''
        s.sendall(f'{method} {path} HTTP/1.1\r\nHost: x\r\n{auth}{headers}Content-Length: {len(body)}\r\n\r\n'.encode() + body)
        return s

    def ask(self, method, path, body=b'', **k):
        """status, headers, body of one request"""
        s = self.open(method, path, body, **k)
        r = answer(s)
        s.close()
        return r

    def load(self, text):
        st, _, d = self.ask('POST', '/v1/programs', text)
        return st, json.loads(d)

    def run(self, id, *args, stdin=b'', seconds=None):
        """out, err, the last line, the messages"""
        q = [('arg', a) for a in args] + ([('seconds', seconds)] if seconds else [])
        st, h, d = self.ask('POST', f'/v1/programs/{id}/run?' + urllib.parse.urlencode(q), stdin)
        if st != 200:
            return None, None, st, d
        return collect(d)

    def runs(self):
        return json.loads(self.ask('GET', '/v1/runs')[2])['runs']

    def stop(self):
        self.p.terminate()
        self.p.wait()

def answer(s):
    """status, headers, body of the answer that comes over the socket s"""
    f = s.makefile('rb')
    status = int(f.readline().split()[1])
    head = {}
    while (l := f.readline().strip()):
        a, b = l.decode().split(':', 1)
        head[a.lower()] = b.strip()
    if head.get('transfer-encoding') == 'chunked':
        parts = []
        while (n := int(f.readline(), 16)):
            parts.append(f.read(n))
            f.readline()
        data = b''.join(parts)
    else:
        data = f.read(int(head.get('content-length', 0)))
    return status, head, data

def closed_after(s, seconds):
    """the seconds until the daemon closes the socket s (what comes before
    is dropped), or None when it is still open after so many"""
    t0 = time.time()
    s.settimeout(seconds)
    try:
        while s.recv(65536):
            pass
    except socket.timeout:
        return None
    except OSError:
        pass
    return time.time() - t0

def collect(d):
    msgs = [json.loads(l) for l in d.decode().splitlines()]
    out = {'out': [], 'err': []}
    for m in msgs[1:-1]:
        (k, v), = m.items()
        out[k[:3]].append(base64.b64decode(v) if k.endswith('64') else v.encode())
    return b''.join(out['out']), b''.join(out['err']), msgs[-1], msgs

def wait_for(f, seconds=5):
    end = time.time() + seconds
    while time.time() < end:
        if f():
            return True
        time.sleep(0.02)
    return False

def processes():
    """the command lines of the programs that run"""
    o = subprocess.run(['ps', '-axo', 'pid=,stat=,command='], capture_output=True, text=True).stdout
    return [l for l in o.splitlines() if re.match(r'\s*\d+\s+[^Z]\S*\s+program( |$)', l)]

def descriptors(pid):
    if os.path.isdir(f'/proc/{pid}/fd'):
        return len(os.listdir(f'/proc/{pid}/fd'))
    return len(subprocess.run(['lsof', '-p', str(pid)], capture_output=True, text=True).stdout.splitlines())

def memory(pid):
    return int(subprocess.run(['ps', '-o', 'rss=', '-p', str(pid)], capture_output=True, text=True).stdout)

text = open(prog, 'rb').read()
d = Daemon()
try:
    # the token and the folder
    check('token', re.fullmatch('[0-9a-f]{64}', d.token), d.token)
    check('token_mode', os.stat(home + '/token').st_mode & 0o777 == 0o600)
    check('dir_mode', os.stat(home).st_mode & 0o777 == 0o700)
    for name, tok in (('none', ''), ('wrong', 'f' * 64), ('short', d.token[:-1]), ('long', d.token + '0'),
                      ('last', d.token[:-1] + ('0' if d.token[-1] != '0' else '1'))):
        for m, p in (('GET', '/v1'), ('POST', '/v1/programs'), ('GET', '/v1/runs'), ('GET', '/nothing')):
            st, h, b = d.ask(m, p, text if m == 'POST' else b'', token=tok)
            check(f'token_{name}_{m}_{p}', st == 401 and h.get('www-authenticate') == 'Bearer', (st, b))
    st, h, b = d.ask('OPTIONS', '/v1/programs', token='')
    check('preflight', st == 204 and 'Authorization' in h['access-control-allow-headers']
          and 'DELETE' in h['access-control-allow-methods'] and h['access-control-allow-origin'] == '*', h)
    st, h, b = d.ask('GET', '/v1')
    about = json.loads(b)
    check('about', st == 200 and about['name'] == 'dfvmd' and about['system'] == {'darwin': 'macos'}.get(sys.platform, sys.platform)
          and about['processor'] == {'arm64': 'aarch64', 'x86_64': 'x86-64'}.get(os.uname().machine, os.uname().machine), about)

    # programs
    sha = hashlib.sha256(text).hexdigest()
    st, _, b = d.ask('GET', f'/v1/programs/{sha}')
    check('not_there', st == 404, st)
    check('load', d.load(text) == (201, {'id': sha}))
    check('load_again', d.load(text) == (200, {'id': sha}))
    st, _, b = d.ask('GET', f'/v1/programs/{sha}')
    check('there', st == 200 and json.loads(b) == {'id': sha}, b)
    st, a = d.load(b'.func main\n    push_i64 1\n    nonsense 3\n.end\n')
    check('wrong_program', st == 400 and 'nonsense' in a['messages'] and 'program:3' in a['messages'].replace(' ', '')
          and work not in a['messages'], a)
    st, a = d.load(b'')
    check('empty_program', st in (400, 201), a)
    st, a = d.load(bytes(range(256)) * 10)
    check('binary_program', st == 400, a)
    check('no_rest', os.listdir(home + '/tmp') == [], os.listdir(home + '/tmp'))

    # runs
    out, err, end, msgs = d.run(sha)
    check('run', out == b'1\nprogram\n' and err == b'' and end['status'] == 0 and 'ms' in end and msgs[0]['run'] > 0, msgs)
    args = ['args', '', 'two words', 'a&b=c+d%', 'ä日本😀', '"\\\n', '--x']
    out, err, end, _ = d.run(sha, *args)
    check('arguments', out.decode() == '8\nprogram\n' + '\n'.join(args) + '\n', out)
    out, _, end, _ = d.run(sha, *(['args'] + ['x'] * 999))
    check('arguments_1000', out.startswith(b'1001\n') and end['status'] == 0, end)
    check('arguments_1001', d.run(sha, *(['args'] + ['x'] * 1000))[2] == 400)
    for n in (0, 1, 70000, 3000000):
        data = os.urandom(n)
        check(f'input_{n}', (r := d.run(sha, 'cat', stdin=data))[0] == data and r[2]['status'] == 0, r[2])
    t = 'ÄÖ 日本語 😀\x00\x01"\\\n' * 20000
    out, _, _, msgs = d.run(sha, 'cat', stdin=t.encode())
    check('input_text', out == t.encode() and all('out' in m for m in msgs[1:-1]))
    out, _, _, msgs = d.run(sha, 'bytes')
    check('bytes', out == bytes(range(256)) and 'out64' in msgs[1], msgs)
    out, _, _, msgs = d.run(sha, 'halves')
    check('halves', [list(m.items())[0] for m in msgs[1:-1]] == [('out', 'あok'), ('out64', 'ww==')], msgs)
    out, err, _, _ = d.run(sha, 'err')
    check('stderr', out == b'to stdout\n' and err == b'to stderr\n', (out, err))
    for n in (0, 1, 127, 255):
        check(f'status_{n}', d.run(sha, 'exit', str(n))[2].get('status') == n)
    out, _, end, _ = d.run(sha, 'crash')
    check('crash', out == b'before\n' and end.get('signal') in (signal.SIGSEGV, signal.SIGBUS) and 'reason' not in end, end)
    out, _, end, _ = d.run(sha, 'flood', '64')
    check('flood', len(out) == 64 << 20 and end['status'] == 0, (len(out), end))
    out, _, _, _ = d.run(sha, 'setting')
    # its environment: ALANG_STORE, the store of the daemon, ALANG_HAS, what
    # the machine has, and on macOS with FUSE ALANG_FUSE_RELAY (needs.al)
    about = json.loads(d.ask('GET', '/v1')[2])
    nvars = 3 if about['system'] == 'macos' and 'fuse' in about['has'] else 2
    setting = f'{nvars}\n0\n1\n2\n{os.path.realpath(home)}/files\n'
    check('setting', out.decode() == setting, out)
    t0 = time.time()
    out, _, end, _ = d.run(sha, 'child')
    check('child', int(out) > 0 and wait_for(lambda: not processes()) and time.time() - t0 < 5, (out, end, processes()))

    # the output comes while the program runs
    s = d.open('POST', f'/v1/programs/{sha}/run?arg=ticks&arg=200')
    f, times = s.makefile('rb'), []
    while (l := f.readline()):
        if l.startswith(b'{"out"'):
            times.append(time.time())
    s.close()
    check('stream', len(times) == 5 and times[-1] - times[0] > 0.6, times)

    # time and stop
    t0 = time.time()
    _, _, end, _ = d.run(sha, 'loop', seconds=1)
    check('time', end.get('signal') == 14 and end.get('reason') == 'time' and 0.8 < time.time() - t0 < 3, end)
    for q in ('0', 'x', '601', ''):
        st, _, _ = d.ask('POST', f'/v1/programs/{sha}/run?seconds={q}')
        check(f'seconds_{q}', st == 400, st)
    box = []
    th = threading.Thread(target=lambda: box.append(d.run(sha, 'loop')))
    th.start()
    check('runs', wait_for(lambda: len(d.runs()) == 1))
    r = d.runs()[0]
    check('runs_what', r['program'] == sha and r['ms'] >= 0, r)
    st, _, b = d.ask('DELETE', f'/v1/runs/{r["run"]}')
    th.join(10)
    check('stop', st == 200 and box and box[0][2].get('reason') == 'stopped' and box[0][2]['signal'] == 9, (st, b, box))
    check('stop_again', d.ask('DELETE', f'/v1/runs/{r["run"]}')[0] == 404)
    for how in ('loop', 'flood'):
        s = d.open('POST', f'/v1/programs/{sha}/run?arg={how}&arg=100000')
        s.recv(1000)
        check(f'gone_{how}_runs', wait_for(lambda: len(d.runs()) == 1))
        s.close()
        check(f'gone_{how}', wait_for(lambda: d.runs() == [] and not processes()), (d.runs(), processes()))
    # a client that does not read holds its program back, and nobody else
    s = d.open('POST', f'/v1/programs/{sha}/run?arg=flood&arg=100000')
    time.sleep(0.5)
    m0 = memory(d.p.pid)
    t0 = time.time()
    check('slow_client_others', d.run(sha, 'exit', '3')[2].get('status') == 3 and time.time() - t0 < 2)
    time.sleep(0.5)
    check('slow_client_memory', memory(d.p.pid) - m0 < 8192, (m0, memory(d.p.pid)))
    s.close()
    check('slow_client_gone', wait_for(lambda: d.runs() == []))

    # many at once, and the limit
    socks = [d.open('POST', f'/v1/programs/{sha}/run?arg=loop') for _ in range(8)]
    check('eight', wait_for(lambda: len(d.runs()) == 8), d.runs())
    st, _, _ = d.ask('POST', f'/v1/programs/{sha}/run?arg=args')
    check('ninth', st == 503, st)
    for s in socks:
        s.close()
    check('eight_gone', wait_for(lambda: d.runs() == [] and not processes()))
    res = [None] * 40
    def one(i):
        for _ in range(200):
            r = d.run(sha, 'cat', stdin=b'%d ' % i * 5000)
            if r[2] != 503:
                break
            time.sleep(0.02)
        res[i] = r[0] == b'%d ' % i * 5000
    ths = [threading.Thread(target=one, args=(i,)) for i in range(40)]
    [x.start() for x in ths]
    [x.join(60) for x in ths]
    check('forty', all(res), res)

    # requests that are wrong
    for m, p, want in (('GET', '/', 404), ('GET', '/v1/programs', 405), ('PUT', '/v1', 405), ('POST', '/v1/runs', 405),
                       ('POST', '/v1/programs/' + 'f' * 64 + '/run', 404), ('GET', '/v1/programs/' + 'F' * 64, 404),
                       ('GET', '/v1/programs/../token', 404), ('POST', f'/v1/programs/{sha}/runx', 404),
                       ('POST', f'/v1/programs/{sha[:-1]}/run', 404), ('DELETE', '/v1/runs/0', 404),
                       ('DELETE', '/v1/runs/99999', 404), ('DELETE', '/v1/runs/x', 404),
                       ('GET', f'/v1/programs/{sha}/run', 405), ('DELETE', '/v1/programs/' + '0' * 64, 404)):
        st, _, b = d.ask(m, p)
        check(f'wrong_{m}_{p[:40]}', st == want and 'error' in json.loads(b), (st, b))
    s = d.open('POST', '/v1/programs', headers='X: y\r\n')
    s.close()
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    s.sendall(f'POST /v1/programs HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {d.token}\r\nContent-Length: 99999999\r\n\r\n'.encode())
    check('too_large', b' 413 ' in s.recv(1000))
    s.close()

    # the head of a request is enough to refuse its body
    for exp in ('', 'Expect: 100-continue\r\n'):
        s = socket.create_connection(('127.0.0.1', port), timeout=10)
        s.sendall(f'POST /v1/programs HTTP/1.1\r\nHost: x\r\n{exp}Content-Length: 1000000\r\n\r\n'.encode())
        a = s.recv(1000)
        check('token_before_body' + ('_continue' if exp else ''),
              a.startswith(b'HTTP/1.1 401 ') and b'Connection: close' in a and closed_after(s, 5) is not None, a)
        s.close()
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    s.sendall(f'POST /v1/programs HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {d.token}\r\nExpect: 100-continue\r\nContent-Length: {len(text)}\r\n\r\n'.encode())
    a = s.recv(1000)
    check('continue', a == b'HTTP/1.1 100 Continue\r\n\r\n', a)
    s.sendall(text)
    check('continue_body', answer(s)[0] == 200)
    s.close()
    # the answer comes, also when the client sends the body anyway
    st, _, b = d.ask('POST', '/v1/programs', b'x' * 3000000, token='')
    check('token_big_body', st == 401, (st, b))

    # the compiler itself as the program: alang source in, assembly out
    st, a = d.load(open(compiler, 'rb').read())
    check('compiler_load', st == 201, a)
    src = os.path.join(home, 'files', 'x.al')
    open(src, 'w').write('fn main() (r: i32) {\n    println(6 * 7)\n    mut r = 0\n}\n')
    _, _, end, _ = d.run(a['id'], 'x.al', 'x.dfasm')
    check('compiler_run', end.get('status') == 0, end)
    st, a = d.load(open(os.path.join(home, 'files', 'x.dfasm'), 'rb').read())
    check('compiled', st == 201 and d.run(a['id'])[0] == b'42\n', a)

    # nothing is left behind
    time.sleep(1.5)
    fd0, mem0 = descriptors(d.p.pid), memory(d.p.pid)
    for i in range(300):
        d.run(sha, 'cat', stdin=b'x' * 1000)
        d.load(b'.func main\n  bad %d\n.end\n' % i)
    time.sleep(1.5)
    fd1, mem1 = descriptors(d.p.pid), memory(d.p.pid)
    check('descriptors', fd1 <= fd0 + 1, (fd0, fd1))
    check('memory', mem1 - mem0 < 2048, (mem0, mem1))
    check('tmp_empty', os.listdir(home + '/tmp') == [])
    check('no_zombies', wait_for(lambda: subprocess.run(['pgrep', '-P', str(d.p.pid)], capture_output=True).stdout == b'', 3))

    # the programs and the token stay
    check('delete', d.ask('DELETE', f'/v1/programs/{a["id"]}')[0] == 200 and d.run(a['id'])[2] == 404)
    tok = d.token
    d.stop()
    d = Daemon('--runs', '1', '--seconds', '1')
    check('token_stays', d.token == tok)
    check('program_stays', d.load(text)[0] == 200 and d.run(sha, 'exit', '5')[2].get('status') == 5)
    check('seconds_option', d.run(sha, 'loop')[2].get('reason') == 'time')
    check('seconds_over', d.run(sha, 'exit', '1', seconds=2)[2] == 400)
    d.stop()
    d = Daemon('--deny', '127.0.0.1')
    check('deny', d.ask('GET', '/v1')[0] == 403)
    check('deny_large', d.ask('POST', '/v1/programs', b'x' * 20000)[0] == 403)
    d.stop()

    # a request that does not come in time
    d = Daemon('--read', '1')
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    t = closed_after(s, 5)
    check('read_nothing', t is not None and 0.9 < t < 3, t)
    s.close()
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    s.sendall(b'GET /v1 HTTP/1.1\r\nHost: x\r\n')
    t = closed_after(s, 5)
    check('read_head', t is not None and 0.9 < t < 3, t)
    s.close()
    s = d.open('GET', '/v1')
    st = answer(s)[0]
    t = closed_after(s, 5)
    check('read_keep', st == 200 and t is not None and 0.9 < t < 3, (st, t))
    s.close()
    # a body that goes on is not cut, also when it takes longer
    data = os.urandom(4000)
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    s.sendall(f'POST /v1/programs/{sha}/run?arg=cat HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {d.token}\r\nContent-Length: {len(data)}\r\n\r\n'.encode())
    for i in range(5):
        time.sleep(0.5)
        s.sendall(data[i * 800:(i + 1) * 800])
    st, _, b = answer(s)
    check('read_body', st == 200 and collect(b)[0] == data, st)
    s.close()
    d.stop()

    # an address with too many connections that have not shown the token,
    # when half of them are taken
    try:
        socket.socket(socket.AF_INET6).bind(('::1', 0))
        v6 = ['--host', '127.0.0.1', '--host', '::1']
    except OSError:
        v6 = []
    d = Daemon('--connections', '8', '--per-address', '2', *v6)
    def is_open(s):
        s.settimeout(0.3)
        try:
            return s.recv(1) != b''
        except socket.timeout:
            return True
        except OSError:
            return False
    keep = [d.open('GET', '/v1') for _ in range(3)]
    check('limit_token', all(answer(s)[0] == 200 for s in keep))
    idle = [socket.create_connection(('127.0.0.1', port), timeout=10)]
    time.sleep(0.2)
    idle.append(socket.create_connection(('127.0.0.1', port), timeout=10))
    check('limit_two', all(is_open(s) for s in idle))
    s = socket.create_connection(('127.0.0.1', port), timeout=10)
    t = closed_after(s, 2)
    check('limit_three', t is not None and t < 1, t)
    s.close()
    if v6:
        s = socket.create_connection(('::1', port), timeout=10)
        s.sendall(f'GET /v1 HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {d.token}\r\n\r\n'.encode())
        check('limit_other_address', answer(s)[0] == 200)
        s.close()
    idle[0].sendall(f'GET /v1 HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {d.token}\r\n\r\n'.encode())
    check('limit_shown', answer(idle[0])[0] == 200)
    s = d.open('GET', '/v1')
    check('limit_room', answer(s)[0] == 200)
    for s in keep + idle + [s]:
        s.close()
    check('log_limit', 'too many connections from 127.0.0.1' in open(os.path.join(work, 'log')).read())
    d.stop()

    # a daemon with more than 1024 connections: its descriptors above 1023
    # do not go to its programs (a program would get the sockets of other
    # clients, and keep them open after the daemon has closed them)
    import resource
    soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    if soft < 1400 and (hard == resource.RLIM_INFINITY or hard >= 1400):
        resource.setrlimit(resource.RLIMIT_NOFILE, (1400, hard))
    if resource.getrlimit(resource.RLIMIT_NOFILE)[0] >= 1400:
        d = Daemon('--connections', '2048', '--per-address', '2048')
        many = [socket.create_connection(('127.0.0.1', port), timeout=30) for _ in range(1100)]
        # its answer comes after all of them are taken
        st, _, _ = answer(d.open('GET', '/v1'))
        out, _, _, _ = d.run(sha, 'setting')
        check('descriptors_above_1023', st == 200 and out.decode() == setting, out[:300])
        for s in many:
            s.close()
        d.stop()
    else:
        print('dfvmd: no room for 1400 descriptors, descriptors_above_1023 left out')

    # a daemon that ends, ends its programs (Linux), or they end by time
    if sys.platform == 'linux':
        d = Daemon()
        s = d.open('POST', f'/v1/programs/{sha}/run?arg=loop')
        check('daemon_dies_runs', wait_for(lambda: len(processes()) == 1))
        d.p.kill()
        d.p.wait()
        check('daemon_dies', wait_for(lambda: not processes()), processes())

    # the command line
    for o in (['--port', '0'], ['--port', 'x'], ['--host', 'nowhere'], ['--runs', '0'], ['--seconds', 'x'],
              ['--read', '0'], ['--connections', '1'], ['--per-address', '0'],
              ['--allow', 'x'], ['--dfvm-as', '/nothing'], ['--nonsense'], ['--port']):
        r = subprocess.run([dfvmd, '--dir', home, *o], capture_output=True, timeout=10)
        check('option_' + ' '.join(o), r.returncode != 0 and r.stderr, r)
finally:
    d.p.kill()
    d.p.wait()
    if fails:
        print(open(os.path.join(work, 'log')).read()[-2000:])
    shutil.rmtree(work, ignore_errors=True)
print(f'dfvmd: {count - len(fails)} checks passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
