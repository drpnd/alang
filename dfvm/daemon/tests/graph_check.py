#!/usr/bin/env python3
"""Check graphs over several hosts:

  python3 graph_check.py DFVMD DFVM_AS GRAPH.dfasm PROG.dfasm PORT

GRAPH.dfasm is the DFVM assembly of graph.al, PROG.dfasm that of prog.al,
which has no graph.  The script starts two daemons, on PORT and PORT + 1,
and runs the graph in one process, over both daemons and with pages that
it plays itself, with nodes that break, hosts that are lost and pages that
send nonsense.  `--random SECONDS` at the end adds random graphs.
"""
import json, os, random, re, shutil, signal, socket, struct, subprocess, sys
import threading, time, traceback

from daemons import *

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
    check('no_dfvmd', 'no daemon of this version' in g.end['error'], g.end)
    for text in (b'\0' * 100000, b'x' * 100000):
        g = Graph(a, id, {'far': {'url': 'http://127.0.0.1:%d' % s.getsockname()[1], 'token': 'x'}})
        c, _ = s.accept()
        c.recv(10000)
        c.sendall(text)
        g.all()
        check('nonsense', 'no daemon of this version' in g.end['error'], g.end)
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
    check('page_key_used', a.ask('GET', '/v1/graphs/' + key, token='')[0] == 409 and Page(a, key).status == 409)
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
    # the clock of the links ends with its next tick, a second after the last link
    time.sleep(2)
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
    if sys.exc_info()[0]:
        traceback.print_exc()
        fails.append('the script itself')
    finish('graphs', (a, b))
