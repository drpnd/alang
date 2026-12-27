#!/usr/bin/env python3
"""Tests of graphedit.py, the server that writes the edits of the graph to
the source:

    python3 tools/graphview/test_server.py COMPILER DIR

Run from the root of the repository. It starts the server on a program in
DIR and makes edits as the page does: one that compiles is written, one
that does not compile or that was made on old text changes nothing; undo
and redo; the layout file; Run, the live view and Stop; a change of the
file on disk; requests without the key, or for another host, are
refused; and the server, ended while a program runs, leaves no program
and nothing in its temp folder."""

import http.client
import json
import os
import subprocess
import sys
import time
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
compiler, d = sys.argv[1], sys.argv[2]
prog = os.path.join(d, 'pipe.al')
SRC = '''import "lib/graph.al"

// Ünïcödé: the places are in bytes.
coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}
coro print(from: chan<i64>) {
    for v in from { println(v) }
}

graph main {
    work = chan<i64>(8)
    numbers(graph_num(0, 3)) |> work
    work |> print
}
'''
with open(prog, 'w', encoding='utf-8') as f:
    f.write(SRC)

fails = 0
checks = 0


def expect(what, ok, more=''):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
        print('FAIL: %s %s' % (what, more))


# the temp folder of the server is one of this test, to see what it leaves
tmp = os.path.join(d, 'tmp')
os.makedirs(tmp, exist_ok=True)
env = dict(os.environ, ALANG_COMPILER=compiler, TMPDIR=tmp)
srv = subprocess.Popen([sys.executable, os.path.join(HERE, 'graphedit.py'), prog, '--port', '0'],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, text=True)
try:
    line = srv.stdout.readline()
    url = urllib.parse.urlparse(line.split(' open ')[-1].strip())
    key = urllib.parse.parse_qs(url.query).get('k', [''])[0]
    expect('the server starts and gives its address', url.port and key, line)
    if not key:
        raise SystemExit(1)

    def req(method, path, body=None, headers=None, host=None):
        c = http.client.HTTPConnection('127.0.0.1', url.port, timeout=60)
        h = {'X-Graphview-Key': key, 'Content-Type': 'application/json'}
        h.update(headers or {})
        if host:
            c.putrequest(method, path, skip_host=True)
            c.putheader('Host', host)
            for k, v in h.items():
                c.putheader(k, v)
            data = json.dumps(body).encode() if body is not None else b''
            c.putheader('Content-Length', str(len(data)))
            c.endheaders(data)
        else:
            c.request(method, path, json.dumps(body) if body is not None else None, h)
        r = c.getresponse()
        data = r.read()
        c.close()
        try:
            return r.status, json.loads(data)
        except ValueError:
            return r.status, data.decode('utf-8', 'replace')

    def text():
        with open(prog, encoding='utf-8') as f:
            return f.read()

    # the page and the key
    st, page = req('GET', '/', headers={'X-Graphview-Key': ''})
    expect('the page needs the key', st == 403, st)
    st, page = req('GET', '/?k=' + key)
    expect('the page, with graphview.js in it', st == 200 and 'function gvStart()' in page
           and '"load": true' in page and key in page, st)
    st, _ = req('GET', '/bundle', headers={'X-Graphview-Key': 'wrong'})
    expect('the bundle needs the key', st == 403, st)
    st, _ = req('GET', '/bundle', host='evil.example')
    expect('a request for another host is refused', st == 403, st)
    st, b = req('GET', '/bundle')
    expect('the bundle: graph, sources, edit', st == 200 and b['graph']['alang_graph'] == 2
           and b['sources'][prog] == SRC and b['edit']['version'] and not b['edit']['error'], st)

    # an edit as the page makes it: the capacity of work
    work = next(c for c in b['graph']['channels'] if c['name'] == 'work')
    s, e = work['at']['size']
    raw = SRC.encode()
    expect('the place of the capacity is in bytes', raw[s:e] == b'8', raw[s:e])
    edit = {'file': prog, 'start': s, 'end': e, 'old': '8', 'text': '16'}
    v0 = b['edit']['version']
    st, r = req('POST', '/edit', {'version': v0, 'edits': [edit]})
    expect('an edit that compiles is written', st == 200 and r.get('ok') and 'work = chan<i64>(16)' in text(), r)
    v1 = r['bundle']['edit']['version']
    expect('a new version and the new graph', v1 != v0 and r['bundle']['edit']['undo'] == 1
           and next(c for c in r['bundle']['graph']['channels'] if c['name'] == 'work')['cap'] == '16')

    # refused: made on old text, an old version, a program that breaks
    st, r = req('POST', '/edit', {'version': v0, 'edits': [edit]})
    expect('an edit made on an old version is refused', st == 200 and not r['ok'] and 'changed' in r['error'], r)
    st, r = req('POST', '/edit', {'version': v1, 'edits': [edit]})
    expect('an edit made on old text is refused', st == 200 and not r['ok'] and 'not what the page has' in r['error']
           and 'chan<i64>(16)' in text(), r)
    s2, e2 = next(c for c in r['bundle']['graph']['channels'] if c['name'] == 'work')['at']['size']
    bad = {'file': prog, 'start': s2, 'end': e2, 'old': '16', 'text': 'nothing_here'}
    st, r = req('POST', '/edit', {'version': v1, 'edits': [bad]})
    expect('an edit that does not compile changes nothing', st == 200 and not r['ok']
           and 'nothing_here' in r['error'] and 'chan<i64>(16)' in text(), r)
    st, r = req('POST', '/edit', {'version': v1, 'edits': [dict(bad, file='/etc/hosts')]})
    expect('only the files of the program', not r['ok'] and 'not a file of the program' in r['error'], r)

    # undo and redo
    st, r = req('POST', '/undo', {})
    expect('undo', r.get('ok') and text() == SRC, r)
    st, r = req('POST', '/redo', {})
    expect('redo', r.get('ok') and 'chan<i64>(16)' in text(), r)
    st, r = req('POST', '/redo', {})
    expect('nothing to redo', not r.get('ok'), r)

    # the layout beside the program
    st, r = req('POST', '/layout', {'views': {'graph:main': {'main/print#1': [10, 20]}}})
    with open(os.path.join(d, 'pipe.layout.json')) as f:
        lay = json.load(f)
    expect('the layout is written beside the program', r.get('ok')
           and lay['views']['graph:main']['main/print#1'] == [10, 20], lay)
    st, b = req('GET', '/bundle')
    expect('and comes back in the bundle', b['layout']['views']['graph:main']['main/print#1'] == [10, 20])

    # the live view: Run builds the program and runs it with --graph-live
    def ended():
        for _ in range(300):
            st, r = req('GET', '/live')
            if not r['running']:
                return r
            time.sleep(0.1)
        return r
    st, r = req('GET', '/live')
    expect('no run before Run', st == 200 and r['run'] == 0 and not r['running'], r)
    st, r = req('POST', '/run', {'args': ['5']})
    expect('Run starts the program', st == 200 and r['run'] == 1 and not r['error'], r)
    r = ended()
    expect('the program ends with status 0', r['status'] == 0 and not r['err'], r)
    expect('it printed what it prints', r['out'] == ['1', '2', '3', '4', '5'], r['out'])
    L = r['live'] or {}
    expect('the last line of the live view says the end', L.get('end') == 1 and L.get('graph') == 'main'
           and [n['name'] for n in L.get('nodes', [])] == ['numbers', 'print'], L)
    expect('the edge work, where it stands, with the size of the edit',
           [(e['name'], e['in'], e['size'], e['len']) for e in L.get('edges', [])] == [('work', [['main', 0]], 16, 0)], L)
    st, r = req('POST', '/run', {'args': 'x'})
    expect('the arguments are a list', st == 400, r)
    st, r = req('POST', '/run', {'args': ['100000000']})
    time.sleep(0.5)
    st, r = req('GET', '/live')
    expect('a long run runs, and says so', r['running'] and r['run'] == 2 and r['live'] and r['live']['end'] == 0, r)
    st, r = req('POST', '/stop', {})
    r = ended()
    expect('Stop ends it', not r['running'] and r['status'] is not None and r['status'] < 0, r)

    # a change on disk
    v2 = b['edit']['version']
    time.sleep(0.05)
    t = text().replace('graph_num(0, 3)', 'graph_num(0, 4)')
    with open(prog, 'w', encoding='utf-8') as f:
        f.write(t)
    st, r = req('GET', '/version')
    expect('a change on disk is a new version', r['version'] != v2 and not r['error'], r)
    with open(prog, 'a', encoding='utf-8') as f:
        f.write('fn broken( {\n')
    st, r = req('GET', '/version')
    expect('a file that does not compile is told', r['error'], r)
    st, b = req('GET', '/bundle')
    expect('the graph stays the last one that compiled, with its sources',
           b['graph'] and 'graph_num(0, 4)' in b['sources'][prog] and 'broken' not in b['sources'][prog])
    st, r = req('POST', '/edit', {'version': b['edit']['version'], 'edits': []})
    expect('no edit while the program does not compile', not r['ok'] and 'does not compile' in r['error'], r)
    st, r = req('POST', '/undo', {})
    expect('undo is refused when the file changed since', not r['ok'] and 'changed since' in r['error'], r)

    # a program that runs when the server is ended
    with open(prog, 'w', encoding='utf-8') as f:
        f.write(t)
    st, r = req('POST', '/run', {'args': ['100000000']})
    time.sleep(0.5)
    st, r = req('GET', '/live')
    expect('a program runs when the server is ended', r['running'] and len(os.listdir(tmp)) == 1, (r, os.listdir(tmp)))
finally:
    srv.terminate()
    srv.wait()


def programs():
    """the programs of runs of this server that still go"""
    ps = subprocess.run(['ps', '-axo', 'pid=,command='], capture_output=True, text=True).stdout
    return [l.strip() for l in ps.splitlines() if tmp in l]


for _ in range(40):
    if not programs():
        break
    time.sleep(0.05)
expect('no program of the server that was ended runs on', not programs(), programs())
expect('and nothing is left in its temp folder', os.listdir(tmp) == [], os.listdir(tmp))

print('%d of %d checks of graphedit.py' % (checks - fails, checks))
sys.exit(1 if fails else 0)
