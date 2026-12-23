"""A server that plays a model for the tests of lib/llmc.al, lib/agent.al
and lib/bot.al: it answers POST /v1/chat/completions (OpenAI's chat
completions) and POST /v1/messages (Anthropic's Messages API) with what a
test wrote down beforehand, and keeps every request for the test to look
at.

    m = Mock(port)
    m.say(oa_text('Hello'))            # the next answer; say() again for more
    ...                                # the program under test asks
    m.requests[-1].json                # what it sent
    m.close()

An answer is a dict: status, headers, and one of json (a whole answer),
events (server-sent events: (name, data) pairs, data a dict or text), raw
(bytes), hang (seconds without an answer), drop (the connection closes
without one).  With events: split (bytes per piece), framing ('chunked',
'close' or 'length'), cut (the connection breaks after that many
events), crlf (lines end with CR LF), slow (seconds between pieces).
An answer may be a function of the request that gives such a dict.
"""
import json, socket, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Request:
    def __init__(self, path, headers, body):
        self.path = path
        self.headers = headers
        self.body = body
        try:
            self.json = json.loads(body)
        except ValueError:
            self.json = None


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *a):
        pass

    def setup(self):
        super().setup()
        self.server.mock.conns += 1

    def do_GET(self):
        body = b'{"status":"ok"}'
        self.send_response(200)
        self.send_header('content-type', 'application/json')
        self.send_header('content-length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        mock = self.server.mock
        n = int(self.headers.get('content-length', '0'))
        body = self.rfile.read(n)
        req = Request(self.path, {k.lower(): v for k, v in self.headers.items()}, body)
        with mock.lock:
            mock.requests.append(req)
            ans = mock.script.pop(0) if mock.script else mock.default
        if callable(ans):
            ans = ans(req)
        if ans is None:
            ans = {'status': 500, 'json': {'error': {'type': 'test_error', 'message': 'the test wrote no answer for this request'}}}
        try:
            self.answer(ans)
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True

    def answer(self, ans):
        if ans.get('delay'):
            time.sleep(ans['delay'])
        if 'hang' in ans:
            time.sleep(ans['hang'])
            self.close_connection = True
            return
        if ans.get('drop'):
            self.close_connection = True
            try:
                self.connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            return
        status = ans.get('status', 200)
        headers = dict(ans.get('headers', {}))
        if 'events' in ans:
            self.events(ans, status, headers)
            return
        if 'json' in ans:
            body = json.dumps(ans['json']).encode()
            headers.setdefault('content-type', 'application/json')
        else:
            body = ans.get('raw', b'')
            headers.setdefault('content-type', 'text/plain')
        self.send_response(status)
        for k, v in headers.items():
            self.send_header(k, v)
        self.send_header('content-length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def events(self, ans, status, headers):
        nl = '\r\n' if ans.get('crlf') else '\n'
        events = ans['events']
        cut = ans.get('cut')
        if cut is not None:
            events = events[:cut]
        text = ''
        for name, data in events:
            if name == ':':
                text += ': ' + data + nl + nl
                continue
            if not isinstance(data, str):
                data = json.dumps(data)
            if name:
                text += 'event: ' + name + nl
            for line in data.split('\n'):
                text += 'data: ' + line + nl
            text += nl
        if ans.get('tail'):
            text += ans['tail']
        body = text.encode()
        framing = ans.get('framing', 'chunked')
        headers.setdefault('content-type', 'text/event-stream')
        self.send_response(status)
        for k, v in headers.items():
            self.send_header(k, v)
        if framing == 'chunked':
            self.send_header('transfer-encoding', 'chunked')
        elif framing == 'length':
            self.send_header('content-length', str(len(body)))
        else:
            self.send_header('connection', 'close')
            self.close_connection = True
        self.end_headers()
        split = ans.get('split', 4096)
        for i in range(0, len(body), split):
            piece = body[i:i + split]
            if framing == 'chunked':
                self.wfile.write(b'%x\r\n' % len(piece) + piece + b'\r\n')
            else:
                self.wfile.write(piece)
            self.wfile.flush()
            if ans.get('slow'):
                time.sleep(ans['slow'])
        if cut is not None:
            # the connection breaks in the middle of the answer
            self.close_connection = True
            try:
                self.connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            return
        if ans.get('stall'):
            time.sleep(ans['stall'])
        if framing == 'chunked':
            self.wfile.write(b'0\r\n\r\n')
        self.wfile.flush()


class Server(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def handle_error(self, request, client_address):
        pass                    # a client that left: the tests do that on purpose


class Mock:
    def __init__(self, port):
        self.script = []
        self.default = None
        self.requests = []
        self.conns = 0
        self.lock = threading.Lock()
        self.server = Server(('127.0.0.1', port), Handler)
        self.server.mock = self
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def say(self, *answers):
        with self.lock:
            self.script.extend(answers)

    def reset(self):
        with self.lock:
            self.script.clear()
            self.requests.clear()
            self.default = None

    def close(self):
        self.server.shutdown()
        self.server.server_close()


# --- answers of OpenAI's chat completions ----------------------------------

def oa_message(text=None, calls=(), finish='stop', usage=(11, 7, 0), refusal=None):
    """A whole answer.  calls: (id, name, arguments as a dict or as text)."""
    msg = {'role': 'assistant', 'content': text, 'refusal': refusal}
    if calls:
        msg['tool_calls'] = [{'id': i, 'type': 'function', 'function': {'name': n, 'arguments': a if isinstance(a, str) else json.dumps(a)}} for i, n, a in calls]
    return {'json': {'id': 'chatcmpl-1', 'object': 'chat.completion', 'model': 'mock', 'choices': [{'index': 0, 'message': msg, 'finish_reason': finish}],
                     'usage': {'prompt_tokens': usage[0], 'completion_tokens': usage[1], 'total_tokens': usage[0] + usage[1], 'prompt_tokens_details': {'cached_tokens': usage[2]}}}}


def pieces(s, n):
    return [s[i:i + n] for i in range(0, len(s), n)] or ['']


def oa_events(text=None, calls=(), finish='stop', usage=(11, 7, 0), size=5, done=True):
    """The same as a stream: the text and the arguments in pieces of size."""
    def chunk(delta, fin=None):
        return (None, {'id': 'chatcmpl-1', 'object': 'chat.completion.chunk', 'model': 'mock', 'choices': [{'index': 0, 'delta': delta, 'finish_reason': fin}], 'usage': None})
    ev = [chunk({'role': 'assistant', 'content': ''})]
    if text is not None:
        for p in pieces(text, size):
            ev.append(chunk({'content': p}))
    for k, (i, n, a) in enumerate(calls):
        a = a if isinstance(a, str) else json.dumps(a)
        ev.append(chunk({'tool_calls': [{'index': k, 'id': i, 'type': 'function', 'function': {'name': n, 'arguments': ''}}]}))
        for p in pieces(a, size):
            ev.append(chunk({'tool_calls': [{'index': k, 'function': {'arguments': p}}]}))
    ev.append(chunk({}, finish))
    if usage:
        ev.append((None, {'id': 'chatcmpl-1', 'object': 'chat.completion.chunk', 'model': 'mock', 'choices': [],
                          'usage': {'prompt_tokens': usage[0], 'completion_tokens': usage[1], 'total_tokens': usage[0] + usage[1], 'prompt_tokens_details': {'cached_tokens': usage[2]}}}))
    if done:
        ev.append((None, '[DONE]'))
    return ev


def oa_text(text, stream=True, **kw):
    if stream:
        return {'events': oa_events(text, **kw)}
    kw.pop('size', None)
    return oa_message(text, **kw)


def oa_error(status, kind, message, code=None, **more):
    e = {'message': message, 'type': kind, 'param': None, 'code': code}
    return dict({'status': status, 'json': {'error': e}}, **more)


# --- answers of Anthropic's Messages API -----------------------------------

def an_usage(usage):
    u = {'input_tokens': usage[0], 'output_tokens': usage[1]}
    if len(usage) > 2:
        u['cache_read_input_tokens'] = usage[2]
        u['cache_creation_input_tokens'] = usage[3] if len(usage) > 3 else 0
    return u


def an_message(blocks, stop='end_turn', usage=(25, 15), details=None, model='mock'):
    """A whole answer; a text is a block of text."""
    if isinstance(blocks, str):
        blocks = [{'type': 'text', 'text': blocks}]
    m = {'id': 'msg_1', 'type': 'message', 'role': 'assistant', 'model': model, 'content': blocks, 'stop_reason': stop, 'stop_sequence': None, 'usage': an_usage(usage)}
    if details:
        m['stop_details'] = details
    return {'json': m}


def an_events(blocks, stop='end_turn', usage=(25, 15), size=5, details=None, pings=True, open_last=False, final=True):
    """The same as a stream: text, thinking and the input of tools in pieces
    of size; any other block whole at its start."""
    if isinstance(blocks, str):
        blocks = [{'type': 'text', 'text': blocks}]
    first = dict(an_usage(usage), output_tokens=1)
    ev = [('message_start', {'type': 'message_start', 'message': {'id': 'msg_1', 'type': 'message', 'role': 'assistant', 'content': [], 'model': 'mock', 'stop_reason': None, 'stop_sequence': None, 'usage': first}})]
    for i, b in enumerate(blocks):
        deltas = []
        if b['type'] == 'text':
            start = dict(b, text='')
            if 'citations' in b:
                start['citations'] = []
                deltas += [{'type': 'citations_delta', 'citation': c} for c in b['citations']]
            deltas += [{'type': 'text_delta', 'text': p} for p in pieces(b['text'], size)]
        elif b['type'] in ('tool_use', 'server_tool_use'):
            start = dict(b, input={})
            raw = b.get('_raw_input', json.dumps(b['input']))
            deltas = [{'type': 'input_json_delta', 'partial_json': p} for p in [''] + pieces(raw, size)]
            start.pop('_raw_input', None)
        elif b['type'] == 'thinking':
            start = dict(b, thinking='', signature='')
            deltas = [{'type': 'thinking_delta', 'thinking': p} for p in pieces(b['thinking'], size)]
            deltas.append({'type': 'signature_delta', 'signature': b['signature']})
        else:
            start = b
        ev.append(('content_block_start', {'type': 'content_block_start', 'index': i, 'content_block': start}))
        if pings and i == 0:
            ev.append(('ping', {'type': 'ping'}))
        for d in deltas:
            ev.append(('content_block_delta', {'type': 'content_block_delta', 'index': i, 'delta': d}))
        if not (open_last and i == len(blocks) - 1):
            ev.append(('content_block_stop', {'type': 'content_block_stop', 'index': i}))
    if final:
        delta = {'stop_reason': stop, 'stop_sequence': None}
        if details:
            delta['stop_details'] = details
        ev.append(('message_delta', {'type': 'message_delta', 'delta': delta, 'usage': {'output_tokens': usage[1]}}))
        ev.append(('message_stop', {'type': 'message_stop'}))
    return ev


def an_text(text, stream=True, **kw):
    if stream:
        return {'events': an_events(text, **kw)}
    kw.pop('size', None)
    return an_message(text, **kw)


def an_error(status, kind, message, **more):
    return dict({'status': status, 'json': {'type': 'error', 'error': {'type': kind, 'message': message}, 'request_id': 'req_1'}}, **more)


def tool_use(i, name, args):
    return {'type': 'tool_use', 'id': i, 'name': name, 'input': args}
