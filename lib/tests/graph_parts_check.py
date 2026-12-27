#!/usr/bin/env python3
"""Check the parts of lib/graph.al with the programs of graph_parts_test.al
and graph_io_test.al:

  python3 graph_parts_check.py PARTS IO DIR PORT [WASM WEB_RUN IO_WASM]

DIR is a directory for files, PORT and PORT + 1 are free TCP ports of this
machine.  WASM and IO_WASM are the programs PARTS and IO as WebAssembly
modules, which deno runs with the script WEB_RUN
(selfhost/tests/web_run.js).
"""
import os, socket, struct, subprocess, sys, threading

parts, io, work, port = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
fails, count = [], 0
T = 10 ** 15

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

def run(command, *args, seconds=30, stdin=b''):
    try:
        r = subprocess.run([*command, *map(str, args)], input=stdin, capture_output=True, timeout=seconds)
        return r.returncode, r.stdout, r.stderr.decode()
    except subprocess.TimeoutExpired:
        return None, b'', ''

def want(n):
    """what the chains of graph_parts_test.al give for n numbers: whole
    numbers, and the sum of the chain of floats"""
    v = list(range(n))
    total = sum(v)
    order = 7
    for x in [x for x in v if x % 2 == 0] + [x for x in v if x % 2 == 1]:
        order = (order * 31 + x) % 1000003
    size = [sum(1000000 + x for x in v if x < 10), sum(2000000 + x for x in v if 10 <= x < 100),
            sum(3000000 + x for x in v if x >= 100)]
    chains = [
        sum(x * x for x in v if x * x % 2 == 0),
        5 + sum(3 * x for x in v if 3 * x % 2 == 1),
        3 * total,
        order,
        sum(x for x in v if x % 4 == 1), sum(x for x in v if x % 4 == 2), sum(x for x in v if x % 4 == 3),
        *size, sum(size),
        sum(1000000 + x for x in v if x < 5),
        sum(x * x // 7 + 14 for x in v if x * x % 7 == 0),
        sum(x * x - x for x in v),
        sum(x - x * x for x in v if x * x % 3 == 0),
        sum(x % 1000 for x in v if x % 1000 > 2),
        3,
        sum(x * (x + 1) // 2 for x in v),
        sum(100 + x * (x + 1) // 2 for x in v),
        sum(7 + x * (x + 1) // 2 for x in v)]
    return sorted(c + (k + 1) * T for k, c in enumerate(chains)), 0.25 + sum(1.5 * x for x in v if 1.5 * x > 2.0)

def got(out):
    lines = out.decode().split()
    return sorted(int(x) for x in lines if '.' not in x), [float(x) for x in lines if '.' in x]

stuck = ('graph parts: every node waits, and nothing will come\n'
         '  hold waits for a value of the edge w\n'
         '  hold waits for a value of the edge w\n'
         '  merge waits for a value of the edge b\n'
         '  reduce waits for a value of the edge from merge to reduce\n'
         '  map waits for a value of the edge from reduce to map\n'
         '  sink waits for a value of the edge results\n')
hosts = {'native': [parts]}
if len(sys.argv) > 6:
    hosts['web'] = ['deno', 'run', '-A', sys.argv[6], sys.argv[5]]
for host, command in hosts.items():
    rounds = 10 if host == 'native' else 1
    for n in (100, 0, 1, 7, 1000, 30000):
        whole, floats = want(n)
        for _ in range(rounds):
            s, out, err = run(command, n)
            if (s, err) != (0, '') or got(out) != (whole, [floats]):
                check(f'{host} {n}', False, (s, out, err))
                break
        else:
            check(f'{host} {n}', True)
    # the two nodes hold and the merge behind them wait for ever: the
    # other chains come to their end first
    s, out, err = run(command, 50, 1)
    whole, floats = want(50)
    whole = [w for w in whole if not 17 * T <= w < 18 * T]
    check(host + ' stuck', s == 1 and got(out) == (whole, [floats]) and err.endswith(stuck), (s, out, err))
    s, out, err = run(command, 50, 2)
    check(host + ' no such edge', s == 1 and 'graph parts: route: there is no edge number 4 (the node writes 3)' in err, (s, err))

# --- sources and sinks ---

def path(name):
    return os.path.join(work, name)

def numbers(n):
    return struct.pack('<%dq' % n, *range(n))

def doubled(data):
    v = struct.unpack('<%dq' % (len(data) // 8), data[:len(data) // 8 * 8])
    return struct.pack('<%dq' % len(v), *(2 * x for x in v))

def shifted(data):
    return bytes((b + 1) & 255 for b in data)

def read(name):
    with open(path(name), 'rb') as f:
        return f.read()

text = bytes(os.urandom(1)[0] for _ in range(300000)) + b'the end'
for name, data in (('numbers', numbers(1000)), ('none', b''), ('odd', numbers(5) + b'abc'), ('text', text)):
    with open(path(name), 'wb') as f:
        f.write(data)
with open(path('old'), 'wb') as f:
    f.write(b'x' * 100000)

for n in ('numbers', 'none', 'odd'):
    s, out, err = run([io], 'file:' + path(n), 'file:' + path('out'), 'file:' + path('text'), 'file:' + path('old'))
    check('files: ' + n, (s, out, err) == (0, b'', '') and read('out') == doubled(read(n)) and read('old') == shifted(text),
          (s, out[:100], err, len(read('out')), len(read('old'))))
s, out, err = run([io], 'stdin', 'stdout', 'file:' + path('text'), 'file:' + path('out'), stdin=numbers(300))
check('numbers from the standard input', (s, err) == (0, '') and out.decode().split() == [str(2 * x) for x in range(300)]
      and read('out') == shifted(text), (s, out[:100], err))
s, out, err = run([io], 'file:' + path('numbers'), 'file:' + path('out'), 'stdin', 'stdout', stdin=text)
check('messages from the standard input', (s, err) == (0, '') and out == shifted(text) and read('out') == doubled(numbers(1000)),
      (s, out[:100], err))
s, out, err = run([io], 'file:' + path('none'), 'file:' + path('out'), 'stdin', 'stdout')
check('nothing on the standard input', (s, out, err) == (0, b'', ''), (s, out[:100], err))

# a page has the files and the input that it was given, and no sockets
if len(sys.argv) > 7:
    web = ['deno', 'run', '-A', sys.argv[6], sys.argv[7]]
    s, out, err = run(web, 'file:' + path('odd'), 'file:' + path('out'), 'file:' + path('text'), 'file:' + path('old'))
    check('web: files', (s, out, err) == (0, b'', '') and read('out') == doubled(read('odd')) and read('old') == shifted(text),
          (s, out[:100], err, len(read('out')), len(read('old'))))
    s, out, err = run(web, 'stdin', 'stdout', 'file:' + path('text'), 'file:' + path('out'), stdin=numbers(300))
    check('web: numbers from the standard input', (s, err) == (0, '')
          and out.decode().split() == [str(2 * x) for x in range(300)] and read('out') == shifted(text), (s, out[:100], err))
    # what a page prints is text, so the bytes go to a file
    s, out, err = run(web, 'file:' + path('numbers'), 'file:' + path('out'), 'stdin', 'file:' + path('old'), stdin=text)
    check('web: messages from the standard input', (s, out, err) == (0, b'', '') and read('old') == shifted(text)
          and read('out') == doubled(numbers(1000)), (s, out[:100], err))
    for name, args in (('source', ['tcp:%d' % port, 'stdout', 'stdin', 'stdout']),
                       ('source', ['tcp-listen:%d' % port, 'stdout', 'stdin', 'stdout']),
                       ('sink', ['stdin', 'tcp:%d' % port, 'stdin', 'stdout'])):
        s, out, err = run(web, *args)
        check('web: no sockets, ' + args[0 if name == 'source' else 1].split(':')[0],
              s == 1 and f'graph io: {name}: a page has no sockets' in err, (s, out[:100], err))

# what goes wrong
for name, args, text_ in (
        ('a file that is not there', ['file:' + path('missing'), 'stdout', 'stdin', 'stdout'],
         'graph io: source: cannot open the file ' + path('missing')),
        ('a file that cannot be written', ['stdin', 'file:' + path('no/such/file'), 'stdin', 'stdout'],
         'graph io: sink: cannot write the file ' + path('no/such/file')),
        ('a source that is none', ['somewhere', 'stdout', 'stdin', 'stdout'],
         'graph io: source: a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin, not somewhere'),
        ('a sink that is none', ['stdin', 'stdin', 'stdin', 'stdout'],
         'graph io: sink: a sink is stdout, file:PATH, tcp:PORT, udp:PORT or store:NAME, not stdin'),
        ('no place', [], 'graph io: source: a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin, not nothing'),
        ('no port', ['tcp-listen:http', 'stdout', 'stdin', 'stdout'], 'graph io: source: no port: tcp-listen:http'),
        ('nobody listens', ['stdin', 'tcp:%d' % port, 'stdin', 'stdout'], 'graph io: sink: cannot connect to %d' % port)):
    s, out, err = run([io], *args)
    check(name, s == 1 and text_ in err, (s, out[:100], err))

# TCP: the program listens for its numbers and sends them on; then it
# connects for them
def listener(p):
    l = socket.socket()
    l.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    l.bind(('127.0.0.1', p))
    l.listen(1)
    return l

def take(l, into):
    c, _ = l.accept()
    c.settimeout(30)
    while (d := c.recv(65536)):
        into.append(d)
    c.close()

def connect(p):
    for _ in range(200):
        try:
            return socket.create_connection(('127.0.0.1', p), timeout=30)
        except OSError:
            threading.Event().wait(0.05)

def pieces(c, data, cuts):
    """the data over the connection, cut where the values are not whole"""
    at = 0
    for k in cuts + [len(data)]:
        c.sendall(data[at:k])
        at = k
        threading.Event().wait(0.02)
    c.close()

for name, uris, data, right in (
        ('numbers over TCP', lambda a, b: ['tcp-listen:%d' % a, 'tcp:%d' % b, 'stdin', 'stdout'], numbers(5000), doubled),
        ('messages over TCP', lambda a, b: ['stdin', 'stdout', 'tcp-listen:%d' % a, 'tcp:%d' % b], text, shifted)):
    into = []
    l = listener(port + 1)
    t = threading.Thread(target=take, args=(l, into))
    t.start()
    p = subprocess.Popen([io, *uris(port, port + 1)], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    c = connect(port)
    if c:
        pieces(c, data, [3, 50, 51, 4000, 4001])
    try:
        out, err = p.communicate(timeout=30)
    except subprocess.TimeoutExpired:
        p.kill()
        out, err = p.communicate()
    t.join(30)
    l.close()
    check(name, c is not None and p.returncode == 0 and (out, err) == (b'', b'') and b''.join(into) == right(data),
          (p.returncode, out[:100], err, len(b''.join(into))))

# the source connects, and the other side sends
l = listener(port)
def give():
    c, _ = l.accept()
    pieces(c, numbers(2000), [1, 9, 8001])
t = threading.Thread(target=give)
t.start()
s, out, err = run([io], 'tcp:%d' % port, 'stdout', 'stdin', 'stdout')
t.join(30)
l.close()
check('a source that connects', (s, err) == (0, '') and out.decode().split() == [str(2 * x) for x in range(2000)], (s, out[:100], err))

print(f'graph_parts_check: {count - len(fails)} passed, {len(fails)} failed')
sys.exit(1 if fails else 0)
