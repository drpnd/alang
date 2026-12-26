#!/usr/bin/env python3
"""Check the server of the LLM library (lib/llm/serve.al) with
OpenAI's Python client and plain HTTP.

    python3 lib/llm/tests/serve_check.py PROGRAM MODEL [PORT [OPTION...]]

PROGRAM is a program of the library (gemma4_fast, gemma4_mlx) and MODEL
an instruction-tuned model it reads; the OPTIONs go to every run of it
(--backend mlx, for example).  Starts PROGRAM MODEL --serve on
127.0.0.1 and ::1, PORT (default
18490), with an API key, then checks: the models and the health; that the
greedy answer (temperature 0) is the answer of --chat; that a stream
gives the same text as a whole answer, with the usage at its end when
asked; seed, stop strings and max_tokens; that the next message of a
conversation finds its start in the cache; requests at once (they wait
for the model); a client that goes away in the middle of a stream; a
client over IPv6 and the client's address in the log; the errors.  Then
the options of addresses and access lists: wrong values end the program
at once, and servers with --allow and --deny (on PORT + 1) answer the
clients they keep out with 403, and a server with --read 2 (on PORT + 2)
answers a wrong key before the body comes and closes connections whose
client is too slow; pages of other origins get 403, and those of the
origins of --origin are told that they may.  Needs the openai package (pip
install openai).
"""
import json, socket, subprocess, sys, threading, time

import openai

prog, model = sys.argv[1], sys.argv[2]
port = int(sys.argv[3]) if len(sys.argv) > 3 else 18490
opts = sys.argv[4:]
KEY = 'test-key'
fails = []


def check(name, cond, info=''):
    print(('ok   ' if cond else 'FAIL ') + name + ('' if cond else '  ' + repr(info)[:400]))
    if not cond:
        fails.append(name)


def raw(method, path, body=None, headers=None, key=KEY, host='127.0.0.1', at=None, source=None):
    """One request over a new connection to host and port at (default:
    port), from the address source: (status, headers, body)."""
    s = socket.create_connection((host, at or port), timeout=600,
                                 source_address=(source, 0) if source else None)
    h = {'Host': 'x', 'Connection': 'close'}
    if key:
        h['Authorization'] = 'Bearer ' + key
    if body is not None:
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        h['Content-Type'] = 'application/json'
        h['Content-Length'] = str(len(body))
    h.update(headers or {})
    s.sendall(('%s %s HTTP/1.1\r\n' % (method, path) + ''.join(
        '%s: %s\r\n' % kv for kv in h.items()) + '\r\n').encode() + (body or b''))
    data = b''
    while True:
        d = s.recv(65536)
        if not d:
            break
        data += d
    s.close()
    head, _, rest = data.partition(b'\r\n\r\n')
    lines = head.decode().split('\r\n')
    hdr = {k.strip().lower(): v.strip() for k, v in (l.split(':', 1) for l in lines[1:])}
    return int(lines[0].split()[1]), hdr, rest


def chat_answer(msg, reply):
    """The answer of --chat to one message."""
    p = subprocess.run([prog, model] + opts + ['--chat', '--reply', str(reply)], input=(msg + '\n').encode(),
                       capture_output=True, timeout=600)
    out = p.stdout.decode('utf-8', 'replace')
    # "> " before the answer, "\n" after it, "> " for the next message
    assert out.startswith('> ')
    return out[2:].rsplit('\n> ', 1)[0]


def start(args):
    """The server with args, and the lines of its log as they come."""
    srv = subprocess.Popen([prog, model] + opts + ['--serve'] + args, stderr=subprocess.PIPE)
    log = []
    threading.Thread(target=lambda: [log.append(l.decode()) for l in srv.stderr], daemon=True).start()
    for _ in range(600):
        if any(l.startswith('serving ') for l in log):
            break
        if srv.poll() is not None:
            print(''.join(log))
            sys.exit('the server did not start')
        time.sleep(0.1)
    return srv, log


srv, log = start(['--host', '127.0.0.1', '--host', '::1', '--port', str(port), '--api-key', KEY])

client = openai.OpenAI(base_url='http://127.0.0.1:%d/v1' % port, api_key=KEY, max_retries=0)
try:
    # models and health
    ms = client.models.list()
    name = ms.data[0].id
    check('models', len(ms.data) == 1 and ms.data[0].object == 'model', ms)
    check('model', client.models.retrieve(name).id == name)
    st, h, b = raw('GET', '/v1/models/' + name.replace('/', '%2F'))
    st2, h, b2 = raw('GET', '/v1/models/' + name)
    check('model escaped and not', st == 200 and st2 == 200 and json.loads(b)['id'] == name, (st, st2, b))
    st, h, b = raw('GET', '/health', key=None)
    check('health', st == 200 and json.loads(b) == {'status': 'ok'}, (st, b))

    # greedy: the answer of --chat
    q = 'What is the capital of France? Answer in one sentence.'
    r = client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': q}],
                                       temperature=0, max_tokens=40)
    greedy = r.choices[0].message.content
    want = chat_answer(q, 40)
    check('greedy is --chat', greedy == want, (greedy, want))
    check('usage', r.usage.completion_tokens <= 40 and r.usage.prompt_tokens > 5, r.usage)

    # the same as a stream, with the usage at the end
    parts, finish, usage, first_role = [], None, None, None
    for ch in client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': q}],
                                             temperature=0, max_tokens=40, stream=True,
                                             stream_options={'include_usage': True}):
        if ch.choices:
            d = ch.choices[0].delta
            if d.role and first_role is None:
                first_role = d.role
            if d.content:
                parts.append(d.content)
            if ch.choices[0].finish_reason:
                finish = ch.choices[0].finish_reason
        if ch.usage:
            usage = ch.usage
    check('stream text', ''.join(parts) == greedy, (''.join(parts), greedy))
    check('stream role and finish', first_role == 'assistant' and finish == r.choices[0].finish_reason,
          (first_role, finish))
    check('stream usage', usage is not None and usage.completion_tokens == r.usage.completion_tokens, usage)

    # the cache: the second message of the conversation runs only its own
    # tokens (and those at the start of the answer that the answer's turn
    # leaves out: Qwen 3.5's <think>\n, or <think>\n\n</think>\n\n with
    # --think off)
    msgs = [{'role': 'user', 'content': q}, {'role': 'assistant', 'content': greedy},
            {'role': 'user', 'content': 'And of Italy?'}]
    r2 = client.chat.completions.create(model=name, messages=msgs, temperature=0, max_tokens=20)
    cached = r2.usage.prompt_tokens_details.cached_tokens
    check('cached tokens', cached >= r.usage.prompt_tokens - 4, (cached, r.usage.prompt_tokens))

    # max_tokens
    r3 = client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': 'Count from 1 to 100.'}],
                                        temperature=0, max_tokens=5)
    check('max_tokens', r3.choices[0].finish_reason == 'length' and r3.usage.completion_tokens == 5, r3)

    # stop strings: the text ends before the first one, also in a stream
    long = client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': 'Count from 1 to 30, separated by commas.'}],
                                          temperature=0, max_tokens=60).choices[0].message.content
    stop = long[len(long) // 2: len(long) // 2 + 3]
    want = long[:long.index(stop)]
    r4 = client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': 'Count from 1 to 30, separated by commas.'}],
                                        temperature=0, max_tokens=60, stop=[stop, 'never here'])
    check('stop', r4.choices[0].message.content == want and r4.choices[0].finish_reason == 'stop',
          (r4.choices[0].message.content, want, stop))
    s4 = ''.join(c.choices[0].delta.content or '' for c in client.chat.completions.create(
        model=name, messages=[{'role': 'user', 'content': 'Count from 1 to 30, separated by commas.'}],
        temperature=0, max_tokens=60, stop=stop, stream=True) if c.choices)
    check('stop in a stream', s4 == want, (s4, want))

    # sampling: the same seed, the same answer
    kw = dict(model=name, messages=[{'role': 'user', 'content': 'Write a line of a poem.'}],
              temperature=1.0, top_p=0.95, max_tokens=24)
    a = client.chat.completions.create(seed=7, **kw).choices[0].message.content
    b2 = client.chat.completions.create(seed=7, **kw).choices[0].message.content
    others = {client.chat.completions.create(seed=s, **kw).choices[0].message.content for s in (8, 9, 10)}
    check('seed', a == b2, (a, b2))
    check('seeds differ', len(others | {a}) > 1, others)

    # requests at once: they wait for the model, each gets its answer
    res = {}
    def one(i):
        res[i] = client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': q}],
                                                temperature=0, max_tokens=40).choices[0].message.content
    ts = [threading.Thread(target=one, args=(i,)) for i in range(3)]
    for t in ts: t.start()
    for t in ts: t.join()
    check('at once', [res[i] for i in range(3)] == [greedy] * 3, res)

    # a client that goes away in the middle of a stream; the next request is served at once
    s = socket.create_connection(('127.0.0.1', port))
    body = json.dumps({'model': name, 'messages': [{'role': 'user', 'content': 'Tell a long story.'}],
                       'max_tokens': 2000, 'stream': True}).encode()
    s.sendall(b'POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer ' + KEY.encode() +
              b'\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n' % len(body) + body)
    got = b''
    while got.count(b'data: ') < 4:
        got += s.recv(65536)
    s.close()
    t0 = time.time()
    client.chat.completions.create(model=name, messages=[{'role': 'user', 'content': 'Hi'}], max_tokens=3)
    check('gone client', time.time() - t0 < 30 and any('client went away' in l for l in log), time.time() - t0)

    # errors
    for what, method, path, body, key, want_status in [
            ('no key', 'GET', '/v1/models', None, None, 401),
            ('wrong key', 'POST', '/v1/chat/completions', {'messages': [{'role': 'user', 'content': 'x'}]}, 'nope', 401),
            ('not json', 'POST', '/v1/chat/completions', b'{"messages": [', KEY, 400),
            ('no messages', 'POST', '/v1/chat/completions', {'model': 'x'}, KEY, 400),
            ('n', 'POST', '/v1/chat/completions', {'messages': [{'role': 'user', 'content': 'x'}], 'n': 2}, KEY, 400),
            ('tools', 'POST', '/v1/chat/completions', {'messages': [{'role': 'user', 'content': 'x'}],
                                                      'tools': [{'type': 'function', 'function': {'name': 'f'}}]}, KEY, 400),
            ('role', 'POST', '/v1/chat/completions', {'messages': [{'role': 'tool', 'content': 'x'}]}, KEY, 400),
            ('image', 'POST', '/v1/chat/completions', {'messages': [{'role': 'user', 'content': [
                {'type': 'image_url', 'image_url': {'url': 'http://x'}}]}]}, KEY, 400),
            ('temperature', 'POST', '/v1/chat/completions', {'messages': [{'role': 'user', 'content': 'x'}],
                                                            'temperature': 5}, KEY, 400),
            ('too long', 'POST', '/v1/chat/completions', {'messages': [{'role': 'user', 'content': 'word ' * 6000}]}, KEY, 400),
            ('not found', 'GET', '/v1/nothing', None, KEY, 404),
            ('model not found', 'GET', '/v1/models/none', None, KEY, 404),
            ('method', 'GET', '/v1/chat/completions', None, KEY, 405),
            ('options', 'OPTIONS', '/v1/chat/completions', None, None, 204)]:
        st, h, b = raw(method, path, body, key=key)
        ok = st == want_status
        if st >= 400:
            e = json.loads(b)['error']
            ok = ok and isinstance(e['message'], str) and 'type' in e
        if what == 'too long':
            ok = ok and json.loads(b)['error']['code'] == 'context_length_exceeded'
        # no --origin: the answers say nothing to pages
        check('error: ' + what, ok and 'access-control-allow-origin' not in h, (st, b[:200]))

    # a page of another origin, as the browser on this machine sends it:
    # 403 before the body is read, also for the question before a request
    # and for a request that needs no question (text/plain)
    evil = {'Origin': 'http://evil.example'}
    for what, method, path, body, extra in [
            ('models', 'GET', '/v1/models', None, evil),
            ('chat', 'POST', '/v1/chat/completions', b'{"messages":[{"role":"user","content":"x"}]}',
             dict(evil, **{'Content-Type': 'text/plain'})),
            # the answer comes without waiting for the body
            ('chat without its body', 'POST', '/v1/chat/completions', None,
             dict(evil, **{'Content-Type': 'text/plain', 'Content-Length': '1000'})),
            ('preflight', 'OPTIONS', '/v1/chat/completions', None,
             dict(evil, **{'Access-Control-Request-Method': 'POST'}))]:
        t0 = time.time()
        st, h, b = raw(method, path, body, headers=extra)
        ok = st == 403 and json.loads(b)['error']['code'] == 'origin_not_allowed'
        check('origin: a page of another origin, ' + what,
              ok and 'access-control-allow-origin' not in h and time.time() - t0 < 2, (st, h, b[:200]))

    # IPv6, and the client's address in the log
    c6 = openai.OpenAI(base_url='http://[::1]:%d/v1' % port, api_key=KEY, max_retries=0)
    r6 = c6.chat.completions.create(model=name, messages=[{'role': 'user', 'content': q}], temperature=0, max_tokens=8)
    a6 = r6.choices[0]
    # the start of the greedy answer: 8 tokens of it, or all of it when it is shorter
    check('ipv6', c6.models.list().data[0].id == name and greedy.startswith(a6.message.content)
          and ((a6.finish_reason == 'length' and r6.usage.completion_tokens == 8)
               or (a6.finish_reason == 'stop' and a6.message.content == greedy)), r6)
    time.sleep(0.2)
    check('client addresses in the log', any(l.startswith('[serve] ::1 chat 200: ') for l in log)
          and any(l.startswith('[serve] 127.0.0.1 chat 200: ') for l in log), log[-5:])
    check('listening on both', any('http://127.0.0.1:%d/v1, http://[::1]:%d/v1 (' % (port, port) in l for l in log), log[:3])
finally:
    srv.terminate()
    srv.wait(timeout=10)
print(''.join(l for l in log if l.startswith('[serve]'))[-2000:])

# wrong values of the options: the program ends at once, with a message
for args, says in [(['--host', '1.2.3'], 'not an IP address'),
                   (['--host', '127.0.0.1,'], 'not an IP address'),
                   (['--host', '[::1'], 'not an IP address'),
                   (['--host', '127.0.0.1:0'], 'not an IP address'),
                   (['--host', '::1%lo0'], 'not an IP address'),
                   (['--port', '65536'], 'not a port'),
                   (['--allow', '10.0.0.0/33'], 'not a network'),
                   (['--deny', '::1,,x'], 'not a network'),
                   (['--read', '0'], 'not a number of seconds'),
                   (['--origin', 'localhost:3000'], 'not an origin'),
                   (['--origin', 'http://localhost:3000/'], 'not an origin'),
                   (['--origin', 'http://ok.example,'], 'not an origin'),
                   (['--allow'], 'needs a value')]:
    p = subprocess.run([prog, model] + opts + ['--serve'] + args, capture_output=True, timeout=60)
    err = p.stderr.decode()
    check('option ' + ' '.join(args), p.returncode == 1 and says in err and 'layers' not in err, err)


def acl_case(args, want4, want6, more=None):
    """A server with access rules args on PORT + 1: the status for a client
    of 127.0.0.1 and of ::1 (and for more: [(source, status)])."""
    at = port + 1
    s, l = start(['--host', '127.0.0.1,::1', '--port', str(at)] + args)
    try:
        st4, h4, b4 = raw('GET', '/health', host='127.0.0.1', at=at)
        st6, h6, b6 = raw('GET', '/health', host='::1', at=at)
        ok = st4 == want4 and st6 == want6
        if '--origin' in args:
            # --origin "*": any page, and the answer says so
            st, h, b = raw('GET', '/health', host='::1', at=at, headers={'Origin': 'http://any.example'})
            ok = ok and st == 200 and h.get('access-control-allow-origin') == '*'
        for b, st in ((b4, st4), (b6, st6)):
            if st == 403:
                ok = ok and json.loads(b)['error']['code'] == 'access_denied'
        got_more = []
        for src, want in more or []:
            st, h, b = raw('GET', '/health', host='127.0.0.1', at=at, source=src)
            got_more.append(st)
            ok = ok and st == want
        if want4 == 403:
            # the client of OpenAI raises PermissionDeniedError
            c = openai.OpenAI(base_url='http://127.0.0.1:%d/v1' % at, api_key='x', max_retries=0)
            try:
                c.models.list()
                ok = False
            except openai.PermissionDeniedError as e:
                ok = ok and e.status_code == 403
        time.sleep(0.2)
        denied = sum(1 for x in l if x.startswith('[serve] ') and x.endswith(' denied\n'))
        want_denied = [want4, want6].count(403) + [w for _, w in more or []].count(403)
        if want4 == 403:
            want_denied += 1
        check('access ' + ' '.join(args), ok and denied == want_denied and any(x.startswith('clients: ') for x in l),
              (st4, st6, got_more, l[-6:]))
    finally:
        s.terminate()
        s.wait(timeout=10)


def read_case():
    """A server with --read 2 on PORT + 2: what a client that is slow, or
    has the wrong key, gets."""
    at = port + 2
    s, l = start(['--port', str(at), '--api-key', KEY, '--read', '2',
                  '--origin', 'http://ok.example,https://app.example:8443'])

    def ends_within(c, lo, hi):
        """c is closed by the server between lo and hi seconds from now,
        without an answer."""
        t0 = time.time()
        c.settimeout(hi + 2)
        try:
            got = c.recv(1000)
        except OSError:
            got = b'?'
        c.close()
        return got == b'' and lo <= time.time() - t0 <= hi
    try:
        # the wrong key: 401 at once, without waiting for 10 MB of body
        c = socket.create_connection(('127.0.0.1', at), timeout=5)
        c.sendall(b'POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer nope\r\n'
                  b'Content-Type: application/json\r\nContent-Length: 10000000\r\n\r\n{"messages":')
        t0 = time.time()
        data = c.recv(65536)
        st = int(data.split(b' ')[1]) if data.startswith(b'HTTP/1.1 ') else 0
        rest = c.recv(65536)
        c.close()
        check('read: wrong key before the body', st == 401 and b'invalid_api_key' in data + rest
              and b'Connection: close' in data and time.time() - t0 < 1.5, (data[:200], time.time() - t0))
        # a head that does not come, a body that stops, an idle connection
        c = socket.create_connection(('127.0.0.1', at), timeout=5)
        c.sendall(b'GET /health HTTP/1.1\r\nHost: x\r\n')
        check('read: a slow head', ends_within(c, 1, 4))
        c = socket.create_connection(('127.0.0.1', at), timeout=5)
        c.sendall(b'POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer ' + KEY.encode() +
                  b'\r\nContent-Length: 100\r\n\r\n{"messages"')
        check('read: a body that stops', ends_within(c, 1, 4))
        c = socket.create_connection(('127.0.0.1', at), timeout=5)
        c.sendall(b'GET /health HTTP/1.1\r\nHost: x\r\n\r\n')
        data = b''
        while b'{"status":"ok"}' not in data:
            data += c.recv(65536)
        check('read: an idle connection', ends_within(c, 1, 4))
        st, h, b = raw('GET', '/health', at=at)
        check('read: the server goes on', st == 200, st)

        # --origin: the pages of those origins may, and are told so
        st, h, b = raw('OPTIONS', '/v1/chat/completions', at=at, key=None,
                       headers={'Origin': 'http://ok.example', 'Access-Control-Request-Method': 'POST'})
        check('origin: the question of a page that may', st == 204
              and h.get('access-control-allow-origin') == 'http://ok.example' and h.get('vary') == 'Origin'
              and 'POST' in h.get('access-control-allow-methods', ''), (st, h))
        st, h, b = raw('GET', '/v1/models', at=at, headers={'Origin': 'https://app.example:8443'})
        check('origin: a request of a page that may', st == 200
              and h.get('access-control-allow-origin') == 'https://app.example:8443', (st, h))
        for o in ('https://app.example', 'http://ok.example.evil', 'null'):
            st, h, b = raw('GET', '/health', at=at, headers={'Origin': o})
            check('origin: not ' + o, st == 403 and 'access-control-allow-origin' not in h, (st, h))
        st, h, b = raw('GET', '/health', at=at)
        check('origin: a client without Origin', st == 200 and 'access-control-allow-origin' not in h, (st, h))
    finally:
        s.terminate()
        s.wait(timeout=10)


read_case()
acl_case(['--allow', '::1', '--deny', 'all', '--origin', '*'], 403, 200)
acl_case(['--deny', '127.0.0.0/8'], 403, 200)
acl_case(['--allow', '::1/128,127.0.0.1', '--deny', '::/0'], 200, 200,
         [('127.0.0.2', 403)] if sys.platform.startswith('linux') else [])
acl_case(['--deny', '127.0.0.1', '--allow', '127.0.0.0/8'], 403, 403,
         [('127.0.0.2', 200), ('127.1.2.3', 200)] if sys.platform.startswith('linux') else [])
print('serve: %d failures' % len(fails))
sys.exit(1 if fails else 0)
