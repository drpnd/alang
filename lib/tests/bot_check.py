#!/usr/bin/env python3
"""Check lib/bot.al (lib/tests/bot_test.al) with a server that plays the
model (llm_mock.py): the chat on a terminal; the server's page, its
answers whole and as server-sent events, sessions that go on and that
end, tools, the errors of requests, the key, pages and hosts that may
not ask, a WebSocket (questions, pieces, tools, stop, reset, ping, a
session taken up again, the key as a message), clients that leave in the
middle of an answer, clients that say nothing, many chats at once, and
TLS.

    bot_check.py BOT_TEST PORT          (PORT and the one above it)
"""
import atexit, base64, http.client, json, os, socket, ssl, struct, subprocess, sys, threading, time

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from llm_mock import *

prog, port = sys.argv[1], int(sys.argv[2])
fails = count = 0
MODEL = f'http://127.0.0.1:{port + 1}/v1'
ENV = {k: v for k, v in os.environ.items() if not k.startswith(('ANTHROPIC_', 'OPENAI_', 'LLM_'))}


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL bot: {name} {more}')


def watchdog():
    time.sleep(600)
    print('FAIL bot: the check took more than 600 seconds')
    os._exit(1)


threading.Thread(target=watchdog, daemon=True).start()
mock = Mock(port + 1)


def reply(req):
    """What the model of the tests says: it repeats the last message, calls
    add for "add A B", is slow for "slow", fails for "fail"."""
    last = req.json['messages'][-1]
    if last['role'] == 'tool':
        return oa_text('The tool said ' + last['content'] + '.')
    word = last['content']
    turns = len([m for m in req.json['messages'] if m['role'] == 'user'])
    if word.startswith('add '):
        a, b = word.split()[1:3]
        return {'events': oa_events('Adding.', [('c1', 'add', {'a': int(a), 'b': int(b)})], 'tool_calls')}
    if word == 'fail':
        return oa_error(400, 'invalid_request_error', 'the model said no')
    if word.startswith('slow'):
        return dict(oa_text(f'slow answer to {word}', size=4), split=300, slow=0.3)
    if word == 'cut':
        return oa_text('half an ans', finish='length')
    return oa_text(f'answer {turns} to {word}', size=6)


class Bot:
    """bot_test serve, with its values."""
    def __init__(self, **values):
        mock.reset()
        mock.default = reply
        args = [prog, 'serve', str(port), MODEL] + [f'{k}={v}' for k, v in values.items()]
        self.p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=ENV)
        atexit.register(self.p.kill)
        line = self.p.stdout.readline()
        if line.strip() != b'listening':
            raise SystemExit(f'FAIL bot: the server did not start: {line!r} {self.p.stderr.read()!r}')
        self.tls = 'tls' in values

    def conn(self):
        if self.tls:
            ctx = ssl.create_default_context(cafile=os.path.join(here, 'tls', 'ec-ca.pem'))
            return http.client.HTTPSConnection('localhost', port, timeout=20, context=ctx)
        return http.client.HTTPConnection('127.0.0.1', port, timeout=20)

    def ask(self, method, path, body=None, headers=None, raw=False):
        """(status, headers, body); the body as JSON when it is."""
        c = self.conn()
        h = dict(headers or {})
        data = None
        if body is not None:
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            h.setdefault('content-type', 'application/json')
        c.request(method, path, data, h)
        r = c.getresponse()
        text = r.read()
        c.close()
        got = text
        if not raw:
            try:
                got = json.loads(text)
            except ValueError:
                pass
        return r.status, {k.lower(): v for k, v in r.getheaders()}, got

    def chat(self, text, session=None, **more):
        body = {'text': text}
        if session:
            body['session'] = session
        return self.ask('POST', '/chat', body, **more)

    def stream(self, text, session=None, headers=None):
        """The events of an answer that comes as a stream: [(name, data)]."""
        body = {'text': text, 'stream': True}
        if session:
            body['session'] = session
        status, h, raw = self.ask('POST', '/chat', body, headers=headers, raw=True)
        events = []
        if h.get('content-type') != 'text/event-stream':
            return status, h, raw
        for block in raw.decode().split('\n\n'):
            name, data = 'message', []
            for line in block.split('\n'):
                if line.startswith('event: '):
                    name = line[7:]
                elif line.startswith('data: '):
                    data.append(line[6:])
            if data:
                events.append((name, json.loads('\n'.join(data))))
        return status, h, events

    def stop(self):
        self.p.kill()
        self.p.wait()
        mock.default = None
        return self.p.stderr.read().decode(errors='replace')


class WebSocket:
    """A client of WebSocket, as much as the tests need."""
    def __init__(self, path='/ws', headers=None, tls=False):
        s = socket.create_connection(('127.0.0.1', port), timeout=20)
        if tls:
            s = ssl.create_default_context(cafile=os.path.join(here, 'tls', 'ec-ca.pem')).wrap_socket(s, server_hostname='localhost')
        self.s = s
        key = base64.b64encode(os.urandom(16)).decode()
        h = {'Host': f'127.0.0.1:{port}', 'Upgrade': 'websocket', 'Connection': 'Upgrade', 'Sec-WebSocket-Key': key, 'Sec-WebSocket-Version': '13'}
        h.update(headers or {})
        s.sendall((f'GET {path} HTTP/1.1\r\n' + ''.join(f'{k}: {v}\r\n' for k, v in h.items()) + '\r\n').encode())
        self.buf = b''
        while b'\r\n\r\n' not in self.buf:
            more = s.recv(4096)
            if not more:
                break
            self.buf += more
        head, _, self.buf = self.buf.partition(b'\r\n\r\n')
        self.status = int(head.split(b' ')[1]) if head else 0
        self.head = head

    def send(self, text, kind=1):
        data = text if isinstance(text, bytes) else (text if isinstance(text, str) else json.dumps(text)).encode()
        mask = os.urandom(4)
        n = len(data)
        head = bytes([0x80 | kind]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack('>H', n) if n < 65536 else bytes([0x80 | 127]) + struct.pack('>Q', n))
        self.s.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def need(self, n):
        while len(self.buf) < n:
            more = self.s.recv(65536)
            if not more:
                raise EOFError
            self.buf += more

    def frame(self):
        """(kind, bytes) of the next frame; (8, b'') at the end."""
        try:
            self.need(2)
            kind, n = self.buf[0] & 15, self.buf[1] & 127
            at = 2
            if n == 126:
                self.need(4)
                n, at = struct.unpack('>H', self.buf[2:4])[0], 4
            elif n == 127:
                self.need(10)
                n, at = struct.unpack('>Q', self.buf[2:10])[0], 10
            self.need(at + n)
        except (EOFError, OSError):
            return 8, b''
        data, self.buf = self.buf[at:at + n], self.buf[at + n:]
        return kind, data

    def message(self):
        """The next message as JSON; None at the end.  Pings are left out."""
        while True:
            kind, data = self.frame()
            if kind == 8:
                return None
            if kind == 1:
                return json.loads(data)

    def until(self, *kinds):
        """The messages up to one of the kinds, that one too."""
        out = []
        while True:
            m = self.message()
            if m is None:
                return out
            out.append(m)
            if m.get('type') in kinds:
                return out

    def close(self):
        try:
            self.send(b'', 8)
            self.s.close()
        except OSError:
            pass


# --- the chat on a terminal -------------------------------------------------------------

mock.reset()
mock.default = reply
r = subprocess.run([prog, 'console', MODEL], input=b'hello\n\n  add 2 3  \n/reset\nagain\n/quit\nnot asked\n', capture_output=True, timeout=60, env=ENV)
check('the terminal: the answers', r.stdout == b'> answer 1 to hello\n> > Adding.\n\nThe tool said 5.\n> (a new conversation)\n> answer 1 to again\n> ', r.stdout)
check('the terminal: the tools that ran', r.stderr == b'[add]\n' and r.returncode == 0, (r.stderr, r.returncode))
check('the terminal: the model was asked four times', len(mock.requests) == 4 and mock.requests[0].json['messages'][0]['content'] == 'You are a test bot. Session: console', len(mock.requests))
r = subprocess.run([prog, 'console', MODEL], input=b'fail\nhello', capture_output=True, timeout=60, env=ENV)
check('the terminal: an error, and a last line without its end', r.stdout == b'> > answer 2 to hello\n> ' and r.stderr == b'\nerror: the model said no\n', (r.stdout, r.stderr))

# the same chat on a terminal (a pseudo-terminal): the keys of lib/lineedit.al
from ptyterm import Term
mock.reset()
mock.default = reply
t = Term([prog, 'console', MODEL], env=ENV)
check('a terminal: the prompt', t.expect(b'> '))
t.send(b'hello\x1b\rthere\x01\x1b[A> \r')
check('a terminal: a question of two lines, with keys of the editor', t.expect(b'answer 1 to > hello\r\nthere\r\n'), repr(t.seen))
check('a terminal: the model got its two lines', mock.requests[-1].json['messages'][-1]['content'] == '> hello\nthere', mock.requests[-1].json['messages'][-1])
t.expect(b'> ')
t.send(b'slow one\r')
check('a terminal: an answer that comes slowly', t.expect(b'slow ans'), repr(t.seen))
t.send(b'\x03')
check('a terminal: Ctrl-C stops it, and the chat goes on', t.expect(b'\x1b[?2004h') and t.expect(b'> '), repr(t.seen))
t.send(b'add 2 3\r')
check('a terminal: a tool', t.expect(b'The tool said 5.\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'next\r')
check('a terminal: the question that was stopped is not in the conversation', t.expect(b'answer 3 to next\r\n')
      and [m['role'] for m in mock.requests[-1].json['messages']] == ['system', 'user', 'assistant', 'user', 'assistant', 'tool', 'assistant', 'user'],
      (t.seen, [m['role'] for m in mock.requests[-1].json['messages']]))
t.expect(b'> ')
t.send(b'/re\t\r')
check('a terminal: /reset, ended by Tab', t.expect(b'(a new conversation)\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x1b[A\x1b[A\r')
check('a terminal: Up finds the question before', t.expect(b'answer 1 to next\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x03')
t.expect(b'^C')
t.expect(b'> ')
t.send(b'\x03')
rc, same = t.end()
err = t.proc.stderr.read()
check('a terminal: Ctrl-C twice ends the chat, and the terminal is as it was', rc == 0 and same, (rc, same))
check('a terminal: the tools that ran, and what Ctrl-C says', err == b'\n(stopped: the question is taken back)\n[add]\n(Ctrl-C again, Ctrl-D or /quit ends)\n', err)

# --- the server ---------------------------------------------------------------------------

bot = Bot(title='Help <desk>', log=1)
st, h, body = bot.ask('GET', '/health')
check('health', (st, body) == (200, {'status': 'ok'}) and h['content-type'] == 'application/json', (st, body))
st, h, page = bot.ask('GET', '/', raw=True)
check('the page', st == 200 and h['content-type'] == 'text/html; charset=utf-8' and page.startswith(b'<!doctype html>') and b'<title>Help &lt;desk&gt;</title>' in page and b'<h1>Help &lt;desk&gt;</h1>' in page and page.rstrip().endswith(b'</html>'), (st, h, page[:200]))
check('the page may not be framed, and loads nothing from elsewhere', "default-src 'none'" in h.get('content-security-policy', '') and "frame-ancestors 'none'" in h['content-security-policy'] and h.get('x-content-type-options') == 'nosniff', h)
check('the page lets no other site read it', 'access-control-allow-origin' not in h, h)
check('the page is what bot_page.html says', page.decode().replace('Help &lt;desk&gt;', '@TITLE@').strip() == open(os.path.join(here, '..', 'bot_page.html')).read().strip())
st, h, body = bot.ask('GET', '/index.html', raw=True)
check('the page as /index.html', st == 200 and body == page)
st, h, body = bot.ask('GET', '/nothing')
check('404', st == 404 and 'error' in body, (st, body))
st, h, body = bot.ask('GET', '/chat')
check('405', st == 405 and 'error' in body, (st, body))
st, h, body = bot.ask('DELETE', '/')
check('405 for the page', st == 405, (st, body))

# a question, and the conversation that goes on
st, h, body = bot.chat('hello')
sid = body.get('session', '')
check('an answer', st == 200 and body.get('text') == 'answer 1 to hello' and len(sid) == 32 and h['content-type'] == 'application/json', (st, body))
check('the model got the system prompt of the session', mock.requests[-1].json['messages'][0] == {'role': 'system', 'content': 'You are a test bot. Session: ' + sid}, mock.requests[-1].json['messages'])
st, h, body = bot.chat('more', sid)
check('the session goes on', st == 200 and body == {'session': sid, 'text': 'answer 2 to more'}, (st, body))
st, h, body = bot.chat('other', 'my-session.1')
check('a session with an id of the client', st == 200 and body == {'session': 'my-session.1', 'text': 'answer 1 to other'}, (st, body))
st, h, body = bot.chat('add 20 22', sid)
check('a tool', st == 200 and body['text'] == 'The tool said 42.', (st, body))
st, h, body = bot.chat('cut', sid)
check('an answer that was cut', st == 200 and body == {'session': sid, 'text': 'half an ans', 'cut': True}, (st, body))
st, h, body = bot.ask('POST', '/reset', {'session': sid})
check('reset', (st, body) == (200, {'ok': True}), (st, body))
st, h, body = bot.chat('fresh', sid)
check('after reset the conversation is new', body.get('text') == 'answer 1 to fresh', body)
st, h, body = bot.ask('POST', '/reset', {'session': 'never-seen'})
check('reset of a session that is none', (st, body) == (200, {'ok': True}), (st, body))

# as a stream
st, h, ev = bot.stream('add 1 2', sid)
names = [e[0] for e in ev]
check('a stream: its events', st == 200 and h['content-type'] == 'text/event-stream' and names[0] == 'session' and names[-1] == 'done' and 'tool' in names and names.count('delta') >= 2, (st, names))
check('a stream: the session, the tool, the pieces and the whole', ev[0][1] == {'session': sid} and ('tool', {'name': 'add'}) in ev and ''.join(e[1]['text'] for e in ev if e[0] == 'delta') == 'Adding.\n\nThe tool said 3.' and ev[-1][1] == {'text': 'The tool said 3.'}, ev)
check('a stream: the tool stands between the texts', names.index('tool') > names.index('delta') and names.index('tool') < len(names) - 2, names)
st, h, ev = bot.stream('cut')
check('a stream: a new session and a cut answer', ev[0][0] == 'session' and len(ev[0][1]['session']) == 32 and ev[-1] == ('done', {'text': 'half an ans', 'cut': True}), ev)
st, h, ev = bot.stream('fail', sid)
check('a stream: an error of the model is an event', st == 200 and ev[-1] == ('error', {'error': 'the model said no'}), ev)
st, h, body = bot.chat('fail', sid)
check('an error of the model is 502', (st, body) == (502, {'error': 'the model said no'}), (st, body))
st, h, body = bot.chat('after the error', sid)
check('the session lives on after an error', st == 200 and body['text'].endswith('to after the error'), (st, body))

# requests that are not right
for name, args, want in (
        ('a body that is no JSON', dict(body=b'{"text": '), 400),
        ('a body that is no object', dict(body=b'[1]'), 400),
        ('no text', dict(body={'session': 'a'}), 400),
        ('a text that is no string', dict(body={'text': 5}), 400),
        ('another type of body', dict(body={'text': 'x'}, headers={'content-type': 'text/plain'}), 400),
        ('an id that is none', dict(body={'text': 'x', 'session': 'a b/c'}), 400),
        ('an id that is too long', dict(body={'text': 'x', 'session': 'a' * 65}), 400),
        ('a text that is too long', dict(body={'text': 'x' * 100001}), 413)):
    st, h, body = bot.ask('POST', '/chat', **args)
    check(name, st == want and isinstance(body, dict) and 'error' in body, (st, body))
s = socket.create_connection(('127.0.0.1', port))
s.sendall(b'POST /chat HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: 1200000\r\n\r\n' + b'x' * 1000)
got = s.recv(1000)
check('a request that is too large is refused before it has come', got.startswith(b'HTTP/1.1 413'), got[:80])
s.close()
n = len(mock.requests)
st, h, body = bot.chat('x' * 100000)
check('a text of the most bytes', st == 200 and len(mock.requests) == n + 1, (st, str(body)[:80]))

# a session answers one question at a time
out = {}
t = threading.Thread(target=lambda: out.update(slow=bot.chat('slow one', 'busy-1')))
t.start()
time.sleep(0.4)
st, h, body = bot.chat('second', 'busy-1')
check('a session that is still answering', (st, body) == (409, {'error': 'the session is still answering'}), (st, body))
st, h, body = bot.ask('POST', '/reset', {'session': 'busy-1'})
check('and cannot be reset meanwhile', st == 409, (st, body))
st, h, body = bot.chat('meanwhile', 'busy-2')
check('another session answers meanwhile', st == 200 and body['text'] == 'answer 1 to meanwhile', (st, body))
t.join()
check('the slow answer came', out['slow'][0] == 200 and out['slow'][2]['text'] == 'slow answer to slow one', out)
st, h, body = bot.chat('second', 'busy-1')
check('and then the next', st == 200 and body['text'] == 'answer 2 to second', (st, body))

# many at once
t0 = time.time()
outs = [None] * 12
ts = [threading.Thread(target=lambda i=i: outs.__setitem__(i, bot.chat(f'slow {i}', f'many-{i}'))) for i in range(12)]
[t.start() for t in ts]
[t.join() for t in ts]
took = time.time() - t0
# one after the other they would take twelve times as long as one
check('twelve chats at once', all(o and o[0] == 200 and o[2]['text'] == f'slow answer to slow {i}' for i, o in enumerate(outs)) and took < 6.0, (took, [o and o[0] for o in outs]))

# pages of other sites, and other hosts
own = f'http://127.0.0.1:{port}'
st, h, body = bot.chat('x', headers={'Origin': own})
check('a page of the bot itself may ask', st == 200 and h.get('access-control-allow-origin') == own, (st, h))
st, h, body = bot.chat('x', headers={'Origin': 'https://evil.example'})
check('a page of another site may not', st == 403 and 'access-control-allow-origin' not in h, (st, h))
st, h, body = bot.chat('x', headers={'Origin': 'null'})
check('nor a page without an origin of its own', st == 403, (st, body))
st, h, body = bot.ask('GET', '/health', headers={'Host': 'evil.example'})
check('a bot of this machine answers for localhost only', st == 403, (st, body))
st, h, body = bot.ask('GET', '/health', headers={'Host': f'localhost:{port}'})
check('as localhost', st == 200, (st, body))
st, h, body = bot.ask('GET', '/health', headers={'Host': f'[::1]:{port}'})
check('as [::1]', st == 200, (st, body))
ws = WebSocket(headers={'Origin': 'https://evil.example'})
check('a WebSocket of a page of another site is refused', ws.status == 403, ws.head)
ws.close()

# --- a WebSocket -----------------------------------------------------------------------------

ws = WebSocket(headers={'Origin': own})
first = ws.message()
wsid = (first or {}).get('session', '')
check('a WebSocket: its session', ws.status == 101 and first == {'type': 'session', 'session': wsid} and len(wsid) == 32, (ws.status, first))
ws.send('hello')
ms = ws.until('done', 'error')
check('a WebSocket: a question as text', ''.join(m['text'] for m in ms if m['type'] == 'delta') == 'answer 1 to hello' and ms[-1] == {'type': 'done', 'text': 'answer 1 to hello'} and len(ms) >= 2, ms)
ws.send({'text': 'add 5 6'})
ms = ws.until('done', 'error')
check('a WebSocket: a question as an object, and a tool', {'type': 'tool', 'name': 'add'} in ms and ms[-1] == {'type': 'done', 'text': 'The tool said 11.'}, ms)
ws.send(b'are you there', 9)
kind, data = ws.frame()
check('a WebSocket: a ping gets its pong', (kind, data) == (10, b'are you there'), (kind, data))
ws.send({'text': 'fail'})
ms = ws.until('done', 'error')
check('a WebSocket: an error of the model', ms[-1] == {'type': 'error', 'text': 'the model said no'}, ms)
ws.send({'text': 'slow and long enough to be stopped in the middle of it'})
m = ws.message()
ws.send({'text': 'too early'})
ws.send({'type': 'reset'})
ws.send({'type': 'stop'})
ms = [m] + ws.until('stopped')
kinds = [m['type'] for m in ms]
check('a WebSocket: a second question, a reset and a stop while it answers', kinds[0] == 'delta' and kinds.count('error') == 2 and kinds[-1] == 'stopped' and 'done' not in kinds, ms)
ws.send({'text': 'after the stop'})
ms = ws.until('done', 'error')
check('a WebSocket: and on after the stop', ms[-1]['type'] == 'done' and ms[-1]['text'].endswith('to after the stop'), ms)
ws.send({'type': 'reset'})
check('a WebSocket: reset', ws.message() == {'type': 'reset'})
ws.send('new')
ms = ws.until('done', 'error')
check('a WebSocket: a new conversation', ms[-1] == {'type': 'done', 'text': 'answer 1 to new'}, ms)
ws.send(b'\xff\xfe', 2)
ws.send({'unknown': 1})
ws.send('still here')
ms = ws.until('done', 'error')
check('a WebSocket: what it does not know is left out', ms[-1] == {'type': 'done', 'text': 'answer 2 to still here'}, ms)
ws.close()
# the session of a WebSocket taken up again, and over HTTP
ws = WebSocket(f'/ws?session={wsid}')
check('a WebSocket: a session taken up again', ws.message() == {'type': 'session', 'session': wsid})
ws.send('back')
ms = ws.until('done', 'error')
check('a WebSocket: its conversation is there', ms[-1] == {'type': 'done', 'text': 'answer 3 to back'}, ms)
st, h, body = bot.chat('over http', wsid)
check('the same session over HTTP', body.get('text') == 'answer 4 to over http', body)
ws.close()
ws = WebSocket('/ws?session=a%20b')
check('a WebSocket: an id that is none', ws.status == 400, ws.head)
ws.close()
st, h, body = bot.ask('GET', '/ws')
check('/ws without a WebSocket', st == 400, (st, body))

# a client that leaves in the middle of an answer: the question is given up
s = socket.create_connection(('127.0.0.1', port))
body = json.dumps({'text': 'slow answer that nobody will read to its end, because the client leaves', 'session': 'leaver', 'stream': True}).encode()
s.sendall(b'POST /chat HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n' % len(body) + body)
got = s.recv(4096)
s.close()
time.sleep(0.6)
st, h, body = bot.chat('again', 'leaver')
check('a client that left: its session is free again', st == 200, (st, body))
ws = WebSocket('/ws?session=leaver-2')
ws.message()
ws.send('slow answer that nobody will read to its end, because the client leaves')
ws.message()
ws.s.close()
time.sleep(0.6)
st, h, body = bot.chat('again', 'leaver-2')
check('a WebSocket that left: its session is free again', st == 200, (st, body))
log = bot.stop()
check('the log has a line for the requests', '[bot] 127.0.0.1 GET /health 200\n' in log and f'[bot] 127.0.0.1 POST /chat 200 {sid}\n' in log and '[bot] 127.0.0.1 GET /ws 101 ' in log and ' 403\n' in log, log[:600])

# --- the key ---------------------------------------------------------------------------------------

bot = Bot(key='s3cret-key')
st, h, body = bot.ask('GET', '/health')
check('with a key: health needs none', st == 200)
st, h, page = bot.ask('GET', '/', raw=True)
check('with a key: the page needs none', st == 200 and page.startswith(b'<!doctype html>'))
st, h, body = bot.chat('x')
check('with a key: a question without it', st == 401 and h.get('www-authenticate') == 'Bearer' and len(mock.requests) == 0, (st, h, body))
for bad in ('Bearer wrong', 'Bearer s3cret-ke', 'Bearer s3cret-key2', 'Basic s3cret-key', 's3cret-key', 'Bearer '):
    st, h, body = bot.chat('x', headers={'Authorization': bad})
    check(f'with a key: {bad!r} is not it', st == 401, (st, body))
st, h, body = bot.ask('POST', '/reset', {'session': 'a'})
check('with a key: reset without it', st == 401, (st, body))
st, h, body = bot.chat('x', headers={'Authorization': 'Bearer s3cret-key'})
check('with a key: the right one', st == 200 and body['text'] == 'answer 1 to x', (st, body))
st, h, ev = bot.stream('y', headers={'Authorization': 'Bearer s3cret-key'})
check('with a key: a stream', st == 200 and ev[-1][0] == 'done', (st, ev))
st, h, body = bot.ask('GET', '/health', headers={'Host': 'bot.example'})
check('with a key: any host', st == 200, (st, body))
ws = WebSocket(headers={'Authorization': 'Bearer s3cret-key'})
ws.message()
ws.send('with a header')
ms = ws.until('done', 'error')
check('with a key: a WebSocket with the header', ms and ms[-1]['type'] == 'done', ms)
ws.close()
ws = WebSocket(headers={'Authorization': 'Bearer wrong'})
check('with a key: a WebSocket with a wrong header', ws.status == 401, ws.head)
ws.close()
ws = WebSocket()
ws.send('no key yet')
m1 = ws.message()
ws.send({'key': 'wrong'})
m2 = ws.message()
ws.send({'type': 'reset'})
m3 = ws.message()
check('with a key: a WebSocket without it is not answered', m1['type'] == 'error' and m2 == {'type': 'error', 'text': 'the key is not right'} and m3['type'] == 'error' and len(mock.requests) == 3, (m1, m2, m3, len(mock.requests)))
ws.send({'key': 's3cret-key'})
m4 = ws.message()
check('with a key: the session of a WebSocket comes with its key', m4 and m4.get('type') == 'session' and len(m4.get('session', '')) == 32, m4)
ws.send('now')
ms = ws.until('done', 'error')
check('with a key: a WebSocket with the key as its first message', ms and ms[-1] == {'type': 'done', 'text': 'answer 1 to now'}, ms)
ws.close()
bot.stop()

# sockets without the key take no room: the sessions of others stay
bot = Bot(key='k', max_sessions=2)
auth = {'Authorization': 'Bearer k'}
bot.chat('hello', 'keep-1', headers=auth)
bot.chat('hello', 'keep-2', headers=auth)
socks = [WebSocket() for _ in range(5)]
for w in socks:
    w.send('let me in')
    w.message()
st, h, body = bot.chat('still there?', 'keep-1', headers=auth)
st2, h, body2 = bot.chat('still there?', 'keep-2', headers=auth)
check('sockets without the key push no session out', body.get('text') == 'answer 2 to still there?' and body2.get('text') == 'answer 2 to still there?', (body, body2))
for w in socks:
    w.close()
bot.stop()

# --- pages that may ask, no page, sessions that end ----------------------------------------------------

bot = Bot(origins='https://a.example, https://b.example', page=0, max_sessions=3, idle=1, read=1)
st, h, body = bot.chat('x', headers={'Origin': 'https://b.example'})
check('a page of the list may ask', st == 200 and h.get('access-control-allow-origin') == 'https://b.example' and 'origin' in h.get('vary', '').lower(), (st, h))
st, h, body = bot.chat('x', headers={'Origin': 'https://c.example'})
check('a page that is not in the list may not', st == 403, (st, body))
st, h, body = bot.chat('x', headers={'Origin': 'https://b.example.evil.test'})
check('nor one whose name begins like one', st == 403, (st, body))
st, h, body = bot.ask('OPTIONS', '/chat', headers={'Origin': 'https://a.example', 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'content-type'})
check('what a page may send (the question before the question)', st == 204 and h.get('access-control-allow-origin') == 'https://a.example' and 'POST' in h.get('access-control-allow-methods', '') and 'content-type' in h.get('access-control-allow-headers', ''), (st, h))
st, h, body = bot.ask('OPTIONS', '/chat', headers={'Origin': 'https://c.example', 'Access-Control-Request-Method': 'POST'})
check('and what one that may not ask is told', st == 403, (st, h))
st, h, body = bot.ask('GET', '/')
check('no page', st == 404, (st, body))
# three sessions; the fourth takes the place of the one that waited longest
for i in (1, 2, 3):
    bot.chat('hello', f's{i}')
    time.sleep(0.05)
bot.chat('again', 's1')
st, h, body = bot.chat('hello', 's4')
check('a fourth session', st == 200 and body['text'] == 'answer 1 to hello', (st, body))
st, h, body = bot.chat('still there?', 's1')
check('the session that was asked last stays', body.get('text') == 'answer 3 to still there?', body)
st, h, body = bot.chat('still there?', 's2')
check('the one that waited longest is gone', body.get('text') == 'answer 1 to still there?', body)
# a session that nobody writes to ends
bot.chat('remember me', 'idle-1')
time.sleep(2.6)
st, h, body = bot.chat('do you?', 'idle-1')
check('a session that was silent for long is new again', body.get('text') == 'answer 1 to do you?', body)
# all at work: no room
outs = []
ts = [threading.Thread(target=lambda i=i: outs.append(bot.chat('slow', f'full-{i}'))) for i in range(3)]
[t.start() for t in ts]
time.sleep(0.4)
st, h, body = bot.chat('x', 'full-4')
check('no room for a session while all are at work', st == 429, (st, body))
[t.join() for t in ts]
# a client that says nothing is let go
s = socket.create_connection(('127.0.0.1', port))
s.sendall(b'POST /chat HTTP/1.1\r\nHost: 127.0.0.1\r\n')
s.settimeout(5)
t0 = time.time()
try:
    gone = s.recv(100) == b''
except OSError:
    gone = False
check('a client whose request does not come is let go', gone and 0.5 < time.time() - t0 < 4, time.time() - t0)
s.close()
s = socket.create_connection(('127.0.0.1', port))
s.sendall(b'NONSENSE\r\n\r\n')
got = s.recv(1000)
check('a request that is none', got.startswith(b'HTTP/1.1 400') or got.startswith(b'HTTP/1.1 505'), got[:60])
s.close()
bot.stop()

# --- TLS ------------------------------------------------------------------------------------------------

certs = os.path.join(here, 'tls')
bot = Bot(tls=os.path.join(certs, 'ec-chain.pem') + ',' + os.path.join(certs, 'ec.key'), key='k')
st, h, body = bot.ask('GET', '/health')
check('over TLS: health', (st, body) == (200, {'status': 'ok'}), (st, body))
st, h, ev = bot.stream('add 3 4', headers={'Authorization': 'Bearer k'})
check('over TLS: a stream with a tool', st == 200 and ev and ev[-1] == ('done', {'text': 'The tool said 7.'}), (st, ev))
ws = WebSocket(headers={'Authorization': 'Bearer k', 'Host': f'localhost:{port}'}, tls=True)
ws.message()
ws.send('secure')
ms = ws.until('done', 'error')
check('over TLS: a WebSocket', ms and ms[-1] == {'type': 'done', 'text': 'answer 1 to secure'}, ms)
ws.close()
bot.stop()

mock.close()
print(f'bot: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
