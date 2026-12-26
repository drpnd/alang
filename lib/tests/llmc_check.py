#!/usr/bin/env python3
"""Check lib/llmc.al (lib/tests/llmc_test.al) against a server that plays a
model (llm_mock.py), in OpenAI's chat completions and in Anthropic's
Messages API: the requests it sends (the messages, the tools, the headers,
the options), answers that come whole and as server-sent events in pieces
of any size, calls of tools and their results, thinking that goes back as
it came, the reasons an answer stops, errors and the tries after them,
tools as text for a server that takes none, a chat saved and read back,
connections that are kept, several chats at once in coroutines, and with
deno a stream over HTTP/2 and TLS.

    llmc_check.py LLMC_TEST PORT        (PORT and the one above it)
"""
import json, os, shutil, socket, subprocess, sys, threading, time

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from llm_mock import *

prog, port = sys.argv[1], int(sys.argv[2])
fails = count = 0
URL = f'http://127.0.0.1:{port}/v1'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL llmc: {name} {more}')


class Prog:
    """llmc_test: lines of JSON in, lines of JSON out."""
    def __init__(self, env=None):
        e = {k: v for k, v in os.environ.items() if not k.startswith(('ANTHROPIC_', 'OPENAI_', 'LLM_'))}
        e.update(env or {})
        self.p = subprocess.Popen([prog], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=e)

    def do(self, what, **kw):
        self.p.stdin.write((json.dumps(dict(kw, do=what)) + '\n').encode())
        self.p.stdin.flush()

    def get(self, what, **kw):
        self.do(what, **kw)
        line = self.p.stdout.readline()
        try:
            return json.loads(line)
        except ValueError:
            return {'bad_line': line.decode(errors='replace')}

    def llm(self, api, url=URL, key='test-key', model='mock-model', **sets):
        self.do('llm', api=api, url=url, key=key, model=model)
        for k, v in sets.items():
            self.do('set', name=k, value=v)

    def ask(self, mode='wait'):
        return self.get('ask', mode=mode)

    def chat(self):
        return self.get('chat')

    def close(self):
        self.p.stdin.close()
        try:
            return self.p.wait(timeout=20)
        except subprocess.TimeoutExpired:
            self.p.kill()
            return -9


def watchdog():
    time.sleep(600)
    print('FAIL llmc: the check took more than 600 seconds')
    os._exit(1)


threading.Thread(target=watchdog, daemon=True).start()
mock = Mock(port)

WEATHER = {'type': 'object', 'properties': {'city': {'type': 'string', 'description': 'The city'}}, 'required': ['city']}
TEXT = 'The sky is blue: Rayleigh scattering. "Quoted", back\\slash, tab\there,\nnew line, caf\u00e9, \u65e5\u672c\u8a9e, \U0001F680 and <tags> & more.'

# --- the requests and whole answers ----------------------------------------

for api in ('openai', 'anthropic'):
    oa = api == 'openai'
    text_of = (lambda t, **kw: oa_text(t, **kw)) if oa else (lambda t, **kw: an_text(t, **kw))
    mock.reset()
    mock.conns = 0
    p = Prog()
    p.llm(api, key='test-key\n', stream=False)
    p.do('system', text='Be brief.')
    p.do('user', text='Why is the sky blue?')
    mock.say(text_of(TEXT, stream=False))
    r = p.ask()
    q = mock.requests[-1]
    check(f'{api}: a whole answer', r.get('ok') and r['answer'] == TEXT and r['stop'] == 'end' and r['calls'] == 0, r)
    check(f'{api}: its path', q.path == ('/v1/chat/completions' if oa else '/v1/messages'), q.path)
    check(f'{api}: content-type and accept', q.headers.get('content-type') == 'application/json' and q.headers.get('accept') == 'application/json', q.headers)
    if oa:
        check('openai: the key as a bearer, without its line feed', q.headers.get('authorization') == 'Bearer test-key', q.headers)
        check('openai: the messages', q.json['messages'] == [{'role': 'system', 'content': 'Be brief.'}, {'role': 'user', 'content': 'Why is the sky blue?'}], q.json)
        check('openai: model, limit, no stream', q.json['model'] == 'mock-model' and q.json['max_tokens'] == 16000 and 'stream' not in q.json and 'tools' not in q.json, q.json)
        check('openai: the tokens', (r['in'], r['out'], r['cached']) == (11, 7, 0), r)
    else:
        check('anthropic: the key and the version', q.headers.get('x-api-key') == 'test-key' and q.headers.get('anthropic-version') == '2026-10-21' and 'anthropic-beta' not in q.headers, q.headers)
        check('anthropic: system and messages', q.json['system'] == 'Be brief.' and q.json['messages'] == [{'role': 'user', 'content': [{'type': 'text', 'text': 'Why is the sky blue?'}]}], q.json)
        check('anthropic: model, limit, no stream, no cache for another server', q.json['model'] == 'mock-model' and q.json['max_tokens'] == 16000 and 'stream' not in q.json and 'cache_control' not in q.json and 'fallbacks' not in q.json, q.json)
        check('anthropic: the tokens', (r['in'], r['out'], r['cached']) == (25, 15, 0), r)
    c = p.chat()
    check(f'{api}: the answer is the last message', c['messages'][-1] == {'role': 'assistant', 'parts': [{'kind': 'text', 'text': TEXT}]} and len(c['messages']) == 2, c)

    # the next question goes with the answer before it, on the same connection
    p.do('user', text='And at dusk?')
    mock.say(text_of('Red.', stream=False, usage=(40, 2, 30) if oa else (10, 2, 30, 5)))
    r = p.ask()
    q = mock.requests[-1]
    msgs = q.json['messages']
    if oa:
        check('openai: the conversation so far', [m['role'] for m in msgs] == ['system', 'user', 'assistant', 'user'] and msgs[2]['content'] == TEXT, msgs)
        check('openai: tokens of the cache', (r['in'], r['cached']) == (40, 30), r)
    else:
        check('anthropic: the conversation so far', [m['role'] for m in msgs] == ['user', 'assistant', 'user'] and msgs[1]['content'] == [{'type': 'text', 'text': TEXT}], msgs)
        check('anthropic: tokens of the cache count as tokens of the request', (r['in'], r['cached']) == (45, 30), r)
    check(f'{api}: one connection for both requests', mock.conns == 1, mock.conns)
    t = p.get('totals')
    check(f'{api}: totals', t == ({'in': 51, 'out': 9, 'idle': 1, 'protocol': 1} if oa else {'in': 70, 'out': 17, 'idle': 1, 'protocol': 1}), t)

    # --- answers as streams -------------------------------------------------
    for split, mode, framing, crlf in ((1, 'wait', 'chunked', False), (7, 'stream', 'chunked', True), (4096, 'coro', 'close', False), (3, 'stream', 'length', False)):
        mock.reset()
        p.do('clear')
        p.do('set', name='stream', value=True)
        p.do('user', text='Why?')
        ans = text_of(TEXT)
        ans.update(split=split, framing=framing, crlf=crlf)
        mock.say(ans)
        r = p.ask(mode)
        q = mock.requests[-1]
        name = f'{api}: a stream in pieces of {split} bytes ({mode}, {framing})'
        check(name, r.get('ok') and r['answer'] == TEXT and r['stop'] == 'end', r)
        check(name + ': the pieces are the text', r.get('deltas') == ('' if mode == 'wait' else TEXT) and (mode != 'stream' or r['pieces'] >= 1), r)
        check(name + ': the tokens', (r.get('in'), r.get('out')) == ((11, 7) if oa else (25, 15)), r)
        check(name + ': asked for', q.json.get('stream') is True and q.headers.get('accept') == 'text/event-stream' and (not oa or q.json.get('stream_options') == {'include_usage': True}), q.json)
    big = ''.join(chr(0x4e00 + (i * 7) % 500) + 'ab\n' for i in range(40000))
    mock.reset()
    p.do('clear')
    p.do('user', text=big)
    ans = text_of(big, size=997)
    mock.say(ans)
    r = p.ask('stream')
    check(f'{api}: a long question and a long answer', r.get('ok') and r['answer'] == big and r['deltas'] == big and r['pieces'] >= 1, {k: v for k, v in r.items() if k not in ('answer', 'deltas')})
    q = mock.requests[-1]
    sent = q.json['messages'][-1]['content']
    check(f'{api}: the long question came whole', (sent if oa else sent[0]['text']) == big)

    # --- tools --------------------------------------------------------------
    for stream in (False, True):
        mock.reset()
        p.do('clear')
        p.do('tools_clear')
        p.do('set', name='stream', value=stream)
        p.do('tool', name='get_weather', description='The weather of a city', schema=json.dumps(WEATHER))
        p.do('tool', name='get_time', description='The time', schema='')
        p.do('user', text='Weather in Paris and Tokyo?')
        args1, args2 = {'city': 'Paris "FR"'}, {'city': '\u6771\u4eac'}
        if oa:
            calls = [('call_a', 'get_weather', args1), ('call_b', 'get_weather', args2)]
            mock.say({'events': oa_events('Let me look.', calls, 'tool_calls')} if stream else oa_message('Let me look.', calls, 'tool_calls'))
        else:
            blocks = [{'type': 'text', 'text': 'Let me look.'}, tool_use('toolu_a', 'get_weather', args1), tool_use('toolu_b', 'get_weather', args2)]
            mock.say({'events': an_events(blocks, 'tool_use')} if stream else an_message(blocks, 'tool_use'))
        r = p.ask('stream' if stream else 'wait')
        how = 'a stream' if stream else 'whole'
        check(f'{api}: calls of tools, {how}', r.get('ok') and r['stop'] == 'tools' and r['calls'] == 2 and r['answer'] == 'Let me look.', r)
        if stream:
            check(f'{api}: the pieces of a message with calls are its text', r['deltas'] == 'Let me look.', r)
        q = mock.requests[-1]
        if oa:
            check('openai: the tools of the request', q.json['tools'] == [
                {'type': 'function', 'function': {'name': 'get_weather', 'description': 'The weather of a city', 'parameters': WEATHER}},
                {'type': 'function', 'function': {'name': 'get_time', 'description': 'The time', 'parameters': {'type': 'object', 'properties': {}}}}], q.json['tools'])
        else:
            check('anthropic: the tools of the request', q.json['tools'] == [
                {'name': 'get_weather', 'description': 'The weather of a city', 'input_schema': WEATHER},
                {'name': 'get_time', 'description': 'The time', 'input_schema': {'type': 'object', 'properties': {}}}], q.json['tools'])
        c = p.chat()
        parts = c['messages'][-1]['parts']
        ids = ['call_a', 'call_b'] if oa else ['toolu_a', 'toolu_b']
        check(f'{api}: the calls in the chat, {how}', [x['kind'] for x in parts] == ['text', 'call', 'call'] and [x.get('id') for x in parts[1:]] == ids
              and [x.get('name') for x in parts[1:]] == ['get_weather'] * 2 and [json.loads(x['text']) for x in parts[1:]] == [args1, args2], parts)
        p.do('result', id=ids[0], name='get_weather', text='18 degrees, "sunny"')
        p.do('result', id=ids[1], name='get_weather', text='no such city', failed=True)
        mock.say(text_of('Paris: 18.', stream=stream))
        r = p.ask()
        check(f'{api}: the answer after the results', r.get('ok') and r['answer'] == 'Paris: 18.' and r['stop'] == 'end', r)
        msgs = mock.requests[-1].json['messages']
        if oa:
            a = msgs[-3]
            check(f'openai: the calls go back, {how}', a['role'] == 'assistant' and a['content'] == 'Let me look.' and [(t['id'], t['type'], t['function']['name'], json.loads(t['function']['arguments'])) for t in a['tool_calls']] ==
                  [('call_a', 'function', 'get_weather', args1), ('call_b', 'function', 'get_weather', args2)], a)
            check(f'openai: the results, {how}', msgs[-2:] == [{'role': 'tool', 'tool_call_id': 'call_a', 'content': '18 degrees, "sunny"'}, {'role': 'tool', 'tool_call_id': 'call_b', 'content': 'no such city'}], msgs[-2:])
        else:
            a = msgs[-2]
            check(f'anthropic: the calls go back, {how}', a == {'role': 'assistant', 'content': [{'type': 'text', 'text': 'Let me look.'}, tool_use('toolu_a', 'get_weather', args1), tool_use('toolu_b', 'get_weather', args2)]}, a)
            check(f'anthropic: the results in one message, {how}', msgs[-1] == {'role': 'user', 'content': [
                {'type': 'tool_result', 'tool_use_id': 'toolu_a', 'content': '18 degrees, "sunny"'},
                {'type': 'tool_result', 'tool_use_id': 'toolu_b', 'content': 'no such city', 'is_error': True}]}, msgs[-1])

    # a call without text, and a server that says "stop" with calls
    mock.reset()
    p.do('clear')
    p.do('user', text='Time?')
    if oa:
        mock.say(oa_message(None, [('', 'get_time', '')], 'stop'))
    else:
        mock.say({'events': an_events([tool_use('toolu_t', 'get_time', {})], 'tool_use')})
    r = p.ask()
    c = p.chat()
    part = c['messages'][-1]['parts'][0]
    check(f'{api}: a call without text and without arguments', r.get('ok') and r['stop'] == 'tools' and r['calls'] == 1 and part['kind'] == 'call' and json.loads(part['text']) == {} and part.get('id'), (r, part))
    p.do('result', id=part['id'], name='get_time', text='noon')
    mock.say(text_of('Noon.', stream=False))
    r = p.ask()
    a = mock.requests[-1].json['messages'][-2]
    if oa:
        check('openai: an answer of calls alone has null for its text', a['content'] is None and a['tool_calls'][0]['id'] == part['id'] and a['tool_calls'][0]['function']['arguments'] == '{}', a)
    else:
        check('anthropic: an answer of calls alone has no block of text', a['content'] == [tool_use('toolu_t', 'get_time', {})], a)

    # --- why an answer stops ---------------------------------------------------
    for stream in (False, True):
        how = 'a stream' if stream else 'whole'
        p.do('set', name='stream', value=stream)
        mock.reset()
        p.do('clear')
        p.do('user', text='Go on.')
        if oa:
            mock.say({'events': oa_events('Once upon', (), 'length')} if stream else oa_message('Once upon', (), 'length'))
        else:
            mock.say({'events': an_events('Once upon', 'max_tokens')} if stream else an_message('Once upon', 'max_tokens'))
        r = p.ask()
        check(f'{api}: cut at the limit, {how}', r.get('ok') and r['stop'] == 'length' and r['answer'] == 'Once upon' and r['reason'] == ('length' if oa else 'max_tokens'), r)
        # a call that was cut off is no call, and does not stay in the chat
        mock.reset()
        p.do('clear')
        p.do('user', text='Weather?')
        if oa:
            calls = [('call_a', 'get_weather', '{"city": "Par')]
            mock.say({'events': oa_events('Hm.', calls, 'length')} if stream else oa_message('Hm.', calls, 'length'))
        else:
            blocks = [{'type': 'text', 'text': 'Hm.'}, dict(tool_use('toolu_a', 'get_weather', {}), _raw_input='{"city": "Par')]
            mock.say({'events': an_events(blocks, 'max_tokens', open_last=True)} if stream else an_message([blocks[0], tool_use('toolu_a', 'get_weather', {})], 'max_tokens'))
        r = p.ask()
        c = p.chat()
        check(f'{api}: a call cut at the limit is none, {how}', r.get('ok') and r['stop'] == 'length' and r['calls'] == 0 and c['messages'][-1]['parts'] == [{'kind': 'text', 'text': 'Hm.'}], (r, c['messages'][-1]))
        mock.reset()
        p.do('clear')
        p.do('user', text='Something bad.')
        if oa:
            mock.say({'events': oa_events('', (), 'content_filter')} if stream else oa_message(None, (), 'content_filter', refusal='I cannot help with that.'))
        else:
            det = {'type': 'refusal', 'category': 'cyber', 'explanation': 'declined'}
            mock.say({'events': an_events([], 'refusal', details=det)} if stream else an_message([], 'refusal', details=det))
        r = p.ask()
        check(f'{api}: a refusal, {how}', r.get('ok') and r['stop'] == 'refusal' and r['answer'] == '', r)
        if not oa:
            check(f'anthropic: the category of a refusal, {how}', r['detail'] == 'cyber', r)
        elif not stream:
            check('openai: the text of a refusal', r['detail'] == 'I cannot help with that.', r)
        # an empty answer is left out of the next request (Anthropic takes none)
        p.do('user', text='Then this.')
        mock.say(text_of('Fine.', stream=stream))
        r = p.ask()
        msgs = mock.requests[-1].json['messages']
        if not oa:
            check(f'anthropic: an empty answer does not go back, {how}', [m['role'] for m in msgs] == ['user', 'user'], msgs)
    mock.reset()
    p.do('clear')
    p.do('user', text='x')
    if oa:
        mock.say(oa_message('odd', (), 'something_new'))
    else:
        mock.say(an_message('odd', 'model_context_window_exceeded'))
    r = p.ask()
    check(f'{api}: a reason it does not know', r.get('ok') and r['stop'] == 'other' and r['reason'] in ('something_new', 'model_context_window_exceeded'), r)

    # --- options ---------------------------------------------------------------
    mock.reset()
    p.do('clear')
    p.do('tools_clear')
    p.do('set', name='stream', value=False)
    p.do('set', name='temperature', value=0.25)
    p.do('set', name='effort', value='high')
    p.do('set', name='max_tokens', value=321)
    p.do('set', name='extra', value='"top_p":0.5,"metadata":{"a":[1,2]}')
    p.do('user', text='one')
    p.do('note', text='Answer in French.')
    mock.say(text_of('un', stream=False))
    r = p.ask()
    j = mock.requests[-1].json
    check(f'{api}: temperature, limit and more members', j.get('temperature') == 0.25 and j.get('max_tokens') == 321 and j.get('top_p') == 0.5 and j.get('metadata') == {'a': [1, 2]}, j)
    check(f'{api}: the effort', (j.get('reasoning_effort') == 'high') if oa else (j.get('output_config') == {'effort': 'high'}), j)
    check(f'{api}: a word of the system in the conversation', j['messages'][-1] == {'role': 'system', 'content': 'Answer in French.'}, j['messages'])
    check(f'{api}: the end of the program', p.close() == 0)

# --- what only one of the two has ------------------------------------------------

p = Prog()
r = p.get('llm', api='openai', url='https://api.openai.com/v1', key='k', model='m', describe=True)
check('openai: its own address', (r.get('host'), r.get('port'), r.get('base'), r.get('secure'), r.get('limit'), r.get('bad')) == ('api.openai.com', 443, '/v1', True, 'max_completion_tokens', False), r)
for url, want in (('http://[::1]:8080/v1/', ('::1', 8080, '/v1', False)), ('http://localhost', ('localhost', 80, '', False)), ('https://h.example:8443/a/b', ('h.example', 8443, '/a/b', True))):
    r = p.get('llm', api='openai', url=url, key='', model='m', describe=True)
    check(f'the address {url}', (r.get('host'), r.get('port'), r.get('base'), r.get('secure')) == want and r.get('bad') is False, r)
for url in ('', 'localhost:8080', 'ftp://x/', 'http://', 'http://h:0/', 'http://h:99999/', 'http://h:80x/', 'http://h/a b', 'http://[::1/v1'):
    r = p.get('llm', api='openai', url=url, key='', model='m', describe=True)
    check(f'the address {url!r} is none', r.get('bad') is True, r)
    p.do('user', text='x')
    r = p.ask()
    check(f'asking at {url!r} fails at once', r.get('ok') is False and r['code'] == 1, r)
    p.do('clear')
r = p.get('llm', api='anthropic', url='', key='k', model='claude-opus-5-6', describe=True)
check('anthropic: its own address, cache and fallbacks', (r.get('host'), r.get('port'), r.get('base'), r.get('secure'), r.get('cache'), r.get('fallbacks')) == ('api.anthropic.com', 443, '/v1', True, True, True), r)
p.do('tool', name='t', description='d', schema='')
p.do('user', text='x')
j = p.get('body')
check('anthropic: cache, fallbacks, and arguments that come as they are written', j.get('cache_control') == {'type': 'ephemeral'} and j.get('fallbacks') == 'default' and j['tools'][0].get('eager_input_streaming') is True and j.get('stream') is True, j)
r = p.get('llm', api='anthropic', url='', key='k', model='claude-haiku-5-5', describe=True)
check('anthropic: a model without fallbacks', r.get('fallbacks') is False and r.get('cache') is True, r)
p.close()

# the header anthropic-beta
p = Prog()
for sets, want in (({'fallbacks': True}, 'server-side-fallback-2026-07-01'), ({'beta': 'a-1,b-2'}, 'a-1,b-2'), ({'fallbacks': True, 'beta': 'a-1'}, 'server-side-fallback-2026-07-01,a-1')):
    mock.reset()
    p.llm('anthropic', stream=False, **sets)
    p.do('clear')
    p.do('user', text='x')
    mock.say(an_message('y'))
    r = p.ask()
    q = mock.requests[-1]
    check(f'anthropic: the beta header for {sets}', q.headers.get('anthropic-beta') == want and (q.json.get('fallbacks') == 'default') == bool(sets.get('fallbacks')), q.headers)

# thinking goes back as it came; citations stay with their text
THINK = {'type': 'thinking', 'thinking': 'First, the \u201cplan\u201d:\n1. look', 'signature': 'EqQBCgIYAhIM+abc/def=='}
REDACTED = {'type': 'redacted_thinking', 'data': 'b3BhcXVl'}
CITED = {'type': 'text', 'text': 'It rains.', 'citations': [{'type': 'char_location', 'cited_text': 'rain', 'document_index': 0, 'document_title': 'W', 'start_char_index': 1, 'end_char_index': 5}]}
SERVER = {'type': 'server_tool_use', 'id': 'srvtoolu_1', 'name': 'web_search', 'input': {'query': 'weather'}}
FOUND = {'type': 'web_search_tool_result', 'tool_use_id': 'srvtoolu_1', 'content': [{'type': 'web_search_result', 'title': 'W', 'url': 'https://w.example/', 'encrypted_content': 'RXY=', 'page_age': None}]}
for stream in (False, True):
    how = 'a stream' if stream else 'whole'
    mock.reset()
    p.llm('anthropic', stream=stream)
    p.do('clear')
    p.do('tools_clear')
    p.do('tool', name='get_weather', description='w', schema=json.dumps(WEATHER))
    p.do('tool', raw=json.dumps({'type': 'web_search_20260318', 'name': 'web_search'}))
    p.do('user', text='Weather?')
    blocks = [THINK, REDACTED, {'type': 'text', 'text': 'Looking.'}, tool_use('toolu_1', 'get_weather', {'city': 'Oslo'})]
    mock.say({'events': an_events(blocks, 'tool_use', size=3)} if stream else an_message(blocks, 'tool_use'))
    r = p.ask('stream' if stream else 'wait')
    check(f'anthropic: thinking and a call, {how}', r.get('ok') and r['stop'] == 'tools' and r['answer'] == 'Looking.' and r['calls'] == 1, r)
    check(f'anthropic: a tool of the provider goes as it is, {how}', mock.requests[-1].json['tools'][1] == {'type': 'web_search_20260318', 'name': 'web_search'}, mock.requests[-1].json['tools'])
    c = p.chat()
    kinds = [x['kind'] for x in c['messages'][-1]['parts']]
    check(f'anthropic: the parts of that answer, {how}', kinds == ['thinking', 'thinking', 'text', 'call'] and c['messages'][-1]['parts'][0]['text'] == THINK['thinking'], c['messages'][-1])
    p.do('result', id='toolu_1', name='get_weather', text='rain')
    blocks2 = [SERVER, FOUND, CITED]
    mock.say({'events': an_events(blocks2, 'pause_turn', size=4)} if stream else an_message(blocks2, 'pause_turn'))
    r = p.ask('stream' if stream else 'wait')
    q = mock.requests[-1]
    check(f'anthropic: thinking goes back as it came, {how}', q.json['messages'][1] == {'role': 'assistant', 'content': blocks}, q.json['messages'][1])
    check(f'anthropic: a paused turn, {how}', r.get('ok') and r['stop'] == 'pause' and r['answer'] == 'It rains.' and r['calls'] == 0, r)
    mock.say(an_text('Done.', stream=stream))
    r = p.ask()
    q = mock.requests[-1]
    check(f'anthropic: blocks of the provider and citations go back, {how}', q.json['messages'][3] == {'role': 'assistant', 'content': blocks2}, q.json['messages'][3])
    # a saved chat has it all, and without the thinking the rest stays
    saved = p.chat()
    check(f'anthropic: load takes what save wrote, {how}', p.get('load', chat=json.dumps(saved)) == {'ok': True} and p.chat() == saved)
    n = p.get('drop_thinking')
    c = p.chat()
    check(f'anthropic: the thinking leaves, {how}', n == 2 and [x['kind'] for x in c['messages'][1]['parts']] == ['text', 'call'], c['messages'][1])
    p.do('drop_first', n=2)
    c = p.chat()
    check(f'the first messages leave, {how}', len(c['messages']) == len(saved['messages']) - 2 and c['messages'][0]['role'] == 'results', c)
check('load refuses what is no chat', p.get('load', chat='{"messages":3}') == {'ok': False} and p.get('load', chat='nonsense') == {'ok': False})
p.close()

# a stream that ends without its last event but says why it stopped; OpenAI without [DONE]
p = Prog()
p.llm('openai')
p.do('user', text='x')
mock.reset()
mock.say({'events': oa_events('abc', done=False)})
r = p.ask('stream')
check('openai: a stream without [DONE]', r.get('ok') and r['answer'] == 'abc', r)
# a server that keeps the connection open after the last event
p.do('user', text='y')
mock.say({'events': oa_events('def'), 'stall': 4})
t0 = time.time()
r = p.ask('stream')
check('openai: the answer does not wait for a body that does not end', r.get('ok') and r['answer'] == 'def' and time.time() - t0 < 3.5, (r, time.time() - t0))
# a server whose calls all have the index 0, and one whose arguments are an object
mock.reset()
ev = [(None, {'choices': [{'index': 0, 'delta': {'role': 'assistant', 'content': ''}}]}),
      (None, {'choices': [{'index': 0, 'delta': {'tool_calls': [{'index': 0, 'id': 'c1', 'function': {'name': 'a', 'arguments': '{"x":1}'}}]}}]}),
      (None, {'choices': [{'index': 0, 'delta': {'tool_calls': [{'index': 0, 'id': 'c2', 'function': {'name': 'b', 'arguments': {'y': [2]}}}]}}]}),
      (None, {'choices': [{'index': 0, 'delta': {}, 'finish_reason': 'tool_calls'}]}), (None, '[DONE]')]
p.do('clear')
p.do('user', text='z')
mock.say({'events': ev})
r = p.ask()
parts = p.chat()['messages'][-1]['parts']
check('openai: calls that all have the index 0', r.get('calls') == 2 and [(x['id'], x['name'], json.loads(x['text'])) for x in parts] == [('c1', 'a', {'x': 1}), ('c2', 'b', {'y': [2]})], parts)
p.close()

# --- errors ---------------------------------------------------------------------

for api in ('openai', 'anthropic'):
    oa = api == 'openai'
    err = oa_error if oa else an_error
    ok = (lambda **kw: oa_text('fine', **kw)) if oa else (lambda **kw: an_text('fine', **kw))
    p = Prog()
    p.llm(api)
    p.do('user', text='x')

    def asked(*answers, mode='wait', **sets):
        mock.reset()
        for k, v in sets.items():
            p.do('set', name=k, value=v)
        mock.say(*answers)
        t0 = time.time()
        r = p.ask(mode)
        if r.get('ok'):
            p.do('drop_first', n=0)
            c = p.chat()
            p.do('load', chat=json.dumps(dict(c, messages=c['messages'][:1])))
            p.p.stdout.readline()
        return r, len(mock.requests), time.time() - t0

    r, n, t = asked(err(400, 'invalid_request_error', 'max_tokens: too large'))
    check(f'{api}: 400 is an error at once', (r.get('ok'), r.get('code'), r.get('status'), r.get('kind'), r.get('text'), n) == (False, 3, 400, 'invalid_request_error', 'max_tokens: too large', 1), (r, n))
    r, n, t = asked(err(401, 'authentication_error', 'invalid x-api-key'))
    check(f'{api}: 401', (r.get('code'), r.get('status'), r.get('kind'), n) == (3, 401, 'authentication_error', 1), (r, n))
    r, n, t = asked({'status': 404, 'raw': b'<html>no such page</html>', 'headers': {'content-type': 'text/html'}})
    check(f'{api}: an error that is no JSON', (r.get('code'), r.get('status'), r.get('text'), n) == (3, 404, '<html>no such page</html>', 1), (r, n))
    r, n, t = asked(err(429, 'rate_limit_error', 'slow down', headers={'retry-after': '1'}), ok())
    check(f'{api}: 429 goes again after the time it names', r.get('ok') and r['answer'] == 'fine' and n == 2 and 0.9 < t < 3, (r, n, t))
    r, n, t = asked(err(429, 'rate_limit_error', 'slow down', headers={'retry-after-ms': '200'}), ok())
    check(f'{api}: and after its milliseconds', r.get('ok') and n == 2 and 0.15 < t < 1.5, (r, n, t))
    r, n, t = asked(err(429, 'rate_limit_error', 'come back later', headers={'retry-after': '300'}), ok())
    check(f'{api}: a wait of minutes is an error', (r.get('code'), r.get('status'), n) == (3, 429, 1) and t < 2, (r, n, t))
    r, n, t = asked(err(500, 'api_error', 'oops'), err(503, 'api_error', 'oops'), ok())
    check(f'{api}: 500 and 503 go again', r.get('ok') and n == 3 and t < 6, (r, n, t))
    over = 'overloaded_error'
    r, n, t = asked(err(529, over, 'Overloaded'), err(529, over, 'Overloaded'), err(529, over, 'Overloaded'), ok())
    check(f'{api}: after the tries the error stays', (r.get('ok'), r.get('code'), r.get('status'), r.get('kind'), n) == (False, 3, 529, over, 3), (r, n, t))
    r, n, t = asked(err(529, over, 'Overloaded'), ok(), retries=0)
    check(f'{api}: no tries when retries is 0', (r.get('code'), n) == (3, 1), (r, n))
    p.do('set', name='retries', value=2)
    if oa:
        r, n, t = asked(oa_error(429, 'insufficient_quota', 'You exceeded your quota', code='insufficient_quota'), ok())
    else:
        a = an_error(429, 'rate_limit_error', 'spend limit')
        a['json']['error']['details'] = {'error_code': 'enforced_spend_limit_reached'}
        r, n, t = asked(a, ok())
    check(f'{api}: a limit of spending does not go again', (r.get('code'), r.get('status'), n) == (3, 429, 1), (r, n))
    r, n, t = asked({'drop': True}, ok())
    check(f'{api}: a connection that ends before the answer goes again', r.get('ok') and n == 2, (r, n, t))
    r, n, t = asked({'hang': 3}, ok(), timeout_ms=300, retries=1)
    check(f'{api}: a server that says nothing: again, then the answer', r.get('ok') and n == 2 and t < 2.5, (r, n, t))
    r, n, t = asked({'hang': 3}, {'hang': 3}, timeout_ms=300, retries=1)
    check(f'{api}: a server that says nothing is an error', (r.get('ok'), r.get('code'), n) == (False, 2, 2) and t < 2.5, (r, n, t))
    p.do('set', name='timeout_ms', value=600000)
    p.do('set', name='retries', value=2)
    r, n, t = asked({'raw': b'not json at all'})
    check(f'{api}: an answer that is no JSON', (r.get('ok'), r.get('code'), n) == (False, 4, 1), (r, n))
    r, n, t = asked({'json': {'choices': [], 'content': 'x'}})
    check(f'{api}: an answer of another shape', (r.get('ok'), r.get('code')) == (False, 4), r)
    # a stream that breaks
    whole = oa_events('one two three four five') if oa else an_events('one two three four five')
    r, n, t = asked({'events': whole, 'cut': 1}, {'events': whole})
    check(f'{api}: a stream that breaks before any text goes again', r.get('ok') and r['answer'] == 'one two three four five' and n == 2, (r, n))
    r, n, t = asked({'events': whole, 'cut': 5}, {'events': whole}, mode='stream')
    check(f'{api}: a stream that breaks in the text is an error', (r.get('ok'), r.get('code'), n) == (False, 5, 1) and r.get('deltas', '').startswith('one'), (r, n))
    if oa:
        first = [(None, {'error': {'message': 'model crashed', 'type': 'server_error'}})]
        late = oa_events('some text')[:3] + first
    else:
        first = [('error', {'type': 'error', 'error': {'type': 'overloaded_error', 'message': 'Overloaded'}})]
        late = an_events('some text')[:4] + first
    r, n, t = asked({'events': first}, {'events': whole})
    check(f'{api}: an error event at the start goes again', r.get('ok') and n == 2, (r, n))
    r, n, t = asked({'events': late}, {'events': whole})
    check(f'{api}: an error event in the text is an error', (r.get('ok'), r.get('code'), r.get('kind'), n) == (False, 5, 'server_error' if oa else 'overloaded_error', 1), (r, n))
    if not oa:
        bad = [('error', {'type': 'error', 'error': {'type': 'invalid_request_error', 'message': 'no'}})]
        r, n, t = asked({'events': bad}, {'events': whole})
        check('anthropic: an error event that waiting does not mend', (r.get('ok'), r.get('code'), r.get('kind'), n) == (False, 5, 'invalid_request_error', 1), (r, n))
    p.close()

    # no server at all
    dead = Prog()
    dead.llm(api, url=f'http://127.0.0.1:{port + 1}/v1', retries=1)
    dead.do('user', text='x')
    t0 = time.time()
    r = dead.ask()
    check(f'{api}: no server', (r.get('ok'), r.get('code'), r.get('status')) == (False, 1, 0) and time.time() - t0 < 10, (r, time.time() - t0))
    dead.close()

# --- tools as text ----------------------------------------------------------------

for api in ('openai', 'anthropic'):
    oa = api == 'openai'
    text_of = (lambda t, **kw: oa_text(t, **kw)) if oa else (lambda t, **kw: an_text(t, **kw))
    for stream in (False, True):
        how = 'a stream' if stream else 'whole'
        mock.reset()
        p = Prog()
        p.llm(api, stream=stream, text_tools=True)
        p.do('system', text='Be brief.')
        p.do('tool', name='get_weather', description='The weather of a city', schema=json.dumps(WEATHER))
        p.do('user', text='Weather in Paris?')
        said = 'I will look.\n\n```tool_call\n{"name": "get_weather", "arguments": {"city": "Paris"}}\n```\n'
        mock.say(text_of(said, stream=stream, size=4))
        r = p.ask('stream' if stream else 'wait')
        q = mock.requests[-1]
        system = q.json['messages'][0]['content'] if oa else q.json['system']
        check(f'{api}: tools as text: none in the request, all in the system prompt, {how}', 'tools' not in q.json and system.startswith('Be brief.\n\n# Tools') and json.dumps(WEATHER) in system and '```tool_call' in system, q.json)
        check(f'{api}: tools as text: a call read out of the text, {how}', r.get('ok') and r['stop'] == 'tools' and r['calls'] == 1 and r['answer'] == 'I will look.', r)
        if stream:
            check(f'{api}: tools as text: the pieces leave the call out', r['deltas'] == 'I will look.\n\n' or r['deltas'] == 'I will look.', r)
        part = p.chat()['messages'][-1]['parts'][-1]
        check(f'{api}: tools as text: the call, {how}', part['kind'] == 'call' and part['name'] == 'get_weather' and json.loads(part['text']) == {'city': 'Paris'} and part['id'] == 'call_1', part)
        p.do('result', id=part['id'], name='get_weather', text='18 degrees')
        mock.say(text_of('It is 18 degrees.', stream=stream))
        r = p.ask()
        msgs = mock.requests[-1].json['messages']
        last = msgs[-1]['content'] if oa else msgs[-1]['content'][0]['text']
        before = msgs[-2]['content'] if oa else msgs[-2]['content'][-1]['text']
        check(f'{api}: tools as text: the result as a message of the user, {how}', msgs[-1]['role'] == 'user' and last == '```tool_result\n{"name":"get_weather","result":"18 degrees"}\n```', msgs[-1])
        whole_before = msgs[-2]['content'] if oa else ''.join(b['text'] for b in msgs[-2]['content'])
        check(f'{api}: tools as text: the call goes back as text, {how}', msgs[-2]['role'] == 'assistant' and 'tool_calls' not in msgs[-2] and whole_before.startswith('I will look.') and before.endswith('```tool_call\n{"name":"get_weather","arguments":{"city":"Paris"}}\n```'), msgs[-2])
        check(f'{api}: tools as text: the answer, {how}', r.get('ok') and r['stop'] == 'end' and r['answer'] == 'It is 18 degrees.', r)
        # the other form, two calls, and text that only looks like one
        p.do('user', text='And Rome, and Oslo?')
        mock.say(text_of('<tool_call>{"name":"get_weather","arguments":{"city":"Rome"}}</tool_call>\n<tool_call>\n{"name":"get_weather","parameters":{"city":"Oslo"}}\n</tool_call>', stream=stream, size=3))
        r = p.ask('stream' if stream else 'wait')
        parts = p.chat()['messages'][-1]['parts']
        check(f'{api}: tools as text: two calls in tags, {how}', r.get('calls') == 2 and r['answer'] == '' and [json.loads(x['text']) for x in parts] == [{'city': 'Rome'}, {'city': 'Oslo'}] and r.get('deltas') == '', (r, parts))
        p.do('result', id=parts[0]['id'], name='get_weather', text='hot')
        p.do('result', id=parts[1]['id'], name='get_weather', text='cold', failed=True)
        mock.say(text_of('Hot and cold.', stream=stream))
        r = p.ask()
        msgs = mock.requests[-1].json['messages']
        last = msgs[-1]['content'] if oa else msgs[-1]['content'][0]['text']
        check(f'{api}: tools as text: two results, one failed, {how}', last == '```tool_result\n{"name":"get_weather","result":"hot"}\n```\n```tool_result\n{"name":"get_weather","error":"cold"}\n```', last)
        p.do('user', text='And Bonn?')
        # a small model leaves the marks out at times: the object alone, after text, and in a block of json
        for said, shown in (('{"name": "get_weather", "arguments": {"city": "Bonn"}}', ''),
                            ('Let me see.\n{"name":"get_weather","arguments":{"city":"Bonn"}}\n', 'Let me see.'),
                            ('One moment.\n```json\n{"name": "get_weather",\n "arguments": {"city": "Bonn"}}\n```', 'One moment.'),
                            ('```\n{"name": "get_weather", "parameters": {"city": "Bonn"}}\n```\n', ''),
                            ('tool_call\n{"name": "get_weather", "arguments": {"city": "Bonn"}}', ''),
                            ('call:get_weather{"city": "Bonn"}', ''),
                            ('{"tool_call": {"name": "get_weather", "arguments": {"city": "Bonn"}}}', ''),
                            ('I look it up.\ncall:get_weather{"city": "Bonn"}\n', 'I look it up.'),
                            ('call:get_weather{city:Bonn}', ''),
                            ('call:get_weather{city:<|"|>Bonn<|"|>}', ''),
                            ('One moment.\ncall:get_weather{ city: "Bonn" }\n', 'One moment.'),
                            ('call{"name": "get_weather", "city": "Bonn"}', ''),
                            ('call:{"name": "get_weather", "arguments": {"city": "Bonn"}}', ''),
                            ('I ask.\ncall{"name": "get_weather", "parameters": {"city": "Bonn"}}\n', 'I ask.'),
                            ('{"city": "Bonn", "name": "get_weather"}', ''),
                            ('To the tool.\n\ntool_call\n\n{"name": "get_weather", "arguments": {"city": "Bonn"}}\n', 'To the tool.')):
            mock.say(text_of(said, stream=stream, size=3))
            r = p.ask('stream' if stream else 'wait')
            part = p.chat()['messages'][-1]['parts'][-1]
            check(f'{api}: tools as text: a call without its marks: {said[:24]!r}, {how}', r.get('ok') and r['stop'] == 'tools' and r['calls'] == 1 and r['answer'] == shown and json.loads(part['text']) == {'city': 'Bonn'} and part['name'] == 'get_weather' and (not stream or r['deltas'].strip() == shown), (r, part))
            p.do('result', id=part['id'], name='get_weather', text='mild')
        # the arguments as Gemma writes them: names and values without quotes
        for said, want in (('call:get_weather{city:New York, NY,unit:celsius}', {'city': 'New York, NY', 'unit': 'celsius'}),
                           ('call:get_weather{city:Bonn,days:3,low:-2.5,wet:true,none:null,tags:[a,b c, 7],zip:0123456789012345}',
                            {'city': 'Bonn', 'days': 3, 'low': -2.5, 'wet': True, 'none': None, 'tags': ['a', 'b c', 7], 'zip': '0123456789012345'}),
                           ('call:get_weather{}', {}),
                           ('call:get_weather{city:<|"|>Rome, the city: old<|"|>,note:a "quote" and a \\ in it}', {'city': 'Rome, the city: old', 'note': 'a "quote" and a \\ in it'}),
                           ('call:get_weather{city:1.2.3,when:2026-12-31,n:-}', {'city': '1.2.3', 'when': '2026-12-31', 'n': '-'})):
            mock.say(text_of(said, stream=stream, size=3))
            r = p.ask('stream' if stream else 'wait')
            part = p.chat()['messages'][-1]['parts'][-1]
            check(f'{api}: tools as text: arguments without quotes: {said[:30]!r}, {how}', r.get('ok') and r['stop'] == 'tools' and r['calls'] == 1 and r['answer'] == '' and json.loads(part['text']) == want and part['name'] == 'get_weather', (r, part))
            p.do('result', id=part['id'], name='get_weather', text='mild')
        # an object that names no tool, and one in the middle of a line, are text
        for said in ('{"name": "someone", "arguments": {}}', 'Write {"name": "get_weather", "arguments": {}} to call it.', '{"name": "get_weather", "arguments": 5}', '```python\nprint(1)\n```', 'tool_call is a word.\nto', 'call:nobody{"city": "Bonn"}', 'call:get_weather{not json}', 'call:nobody{city:Bonn}', 'call:get_weather{city Bonn}', 'call:get_weather{:Bonn}', 'call:get_weather{city:Bonn} and more', 'call{"name": "nobody", "city": "Bonn"}', 'call{"city": "Bonn"}', 'call{broken', 'cal'):
            mock.say(text_of(said, stream=stream, size=3))
            r = p.ask('stream' if stream else 'wait')
            check(f'{api}: tools as text: no call: {said[:24]!r}, {how}', r.get('ok') and r['stop'] == 'end' and r['calls'] == 0 and r['answer'] == said and (not stream or r['deltas'] == said), r)
            p.do('user', text='Go on.')
        code = 'Use three backticks: ``` and a < sign, ```tool_cal is no call, nor is ```tool_call\n{broken'
        mock.say(text_of(code, stream=stream, size=2))
        r = p.ask('stream' if stream else 'wait')
        check(f'{api}: tools as text: text that only looks like a call stays text, {how}', r.get('ok') and r['stop'] == 'end' and r['calls'] == 0 and r['answer'] == code and (not stream or r['deltas'] == code), r)
        msgs = mock.requests[-1].json['messages']
        last = msgs[-1]['content'] if oa else msgs[-1]['content'][0]['text']
        check(f'{api}: tools as text: the last result went back', last.startswith('```tool_result\n') or last == 'Go on.', last)
        p.close()

# --- several chats at once ------------------------------------------------------------

for api in ('openai', 'anthropic'):
    oa = api == 'openai'
    mock.reset()
    mock.conns = 0

    def echo(req):
        last = req.json['messages'][-1]['content']
        word = last if oa else last[0]['text']
        time.sleep(0.3)
        return oa_text('answer ' + word) if oa else an_text('answer ' + word)
    mock.default = echo
    p = Prog()
    p.llm(api)
    p.do('user', text='first')
    t0 = time.time()
    rs = p.get('many', n=6)
    took = time.time() - t0
    check(f'{api}: six chats at once', isinstance(rs, list) and [r.get('answer') for r in rs] == [f'answer {i}' for i in range(6)], rs)
    check(f'{api}: at once, not one after the other', took < 1.5 and mock.conns == 6, (took, mock.conns))
    t = p.get('totals')
    check(f'{api}: four connections are kept', t.get('idle') == 4, t)
    rs = p.get('many', n=3)
    check(f'{api}: and used again', isinstance(rs, list) and len(rs) == 3 and all(r.get('ok') for r in rs) and mock.conns == 6, (rs, mock.conns))
    r = p.get('prompt', system='s', text='hello')
    check(f'{api}: one question, one answer', r == {'ok': True, 'text': 'answer hello'}, r)
    p.close()
mock.default = None

# --- the environment ---------------------------------------------------------------------

for env, want in (
        ({}, {'none': True}),
        ({'LLM_URL': 'http://127.0.0.1:1234/v1'}, ('openai', '127.0.0.1', 1234, '/v1', 'default', '')),
        ({'LLM_URL': 'http://h:5/x', 'LLM_API': 'anthropic', 'LLM_KEY': 'k1', 'LLM_MODEL': 'm1'}, ('anthropic', 'h', 5, '/x', 'm1', 'k1')),
        ({'ANTHROPIC_API_KEY': 'sk-ant-test'}, ('anthropic', 'api.anthropic.com', 443, '/v1', 'claude-opus-5-6', 'sk-ant-test')),
        ({'ANTHROPIC_API_KEY': 'k', 'ANTHROPIC_MODEL': 'claude-haiku-5-5', 'ANTHROPIC_BASE_URL': 'http://127.0.0.1:7000/'}, ('anthropic', '127.0.0.1', 7000, '/v1', 'claude-haiku-5-5', 'k')),
        ({'ANTHROPIC_BASE_URL': 'http://127.0.0.1:7000'}, {'none': True}),
        ({'OPENAI_API_KEY': 'sk-test'}, {'none': True}),
        ({'OPENAI_API_KEY': 'sk-test', 'OPENAI_MODEL': 'gpt-x'}, ('openai', 'api.openai.com', 443, '/v1', 'gpt-x', 'sk-test')),
        ({'OPENAI_API_KEY': 'sk-test', 'OPENAI_MODEL': 'm', 'OPENAI_BASE_URL': 'http://127.0.0.1:9/v2'}, ('openai', '127.0.0.1', 9, '/v2', 'm', 'sk-test')),
        ({'LLM_URL': 'http://a:1', 'ANTHROPIC_API_KEY': 'k', 'OPENAI_API_KEY': 'k', 'OPENAI_MODEL': 'm'}, ('openai', 'a', 1, '', 'default', ''))):
    p = Prog(env)
    r = p.get('env')
    got = r if 'none' in r else (r.get('api'), r.get('host'), r.get('port'), r.get('base'), r.get('model'), r.get('key'))
    check(f'the environment {sorted(env)}', got == want, r)
    p.close()

mock.close()

# --- HTTP/2 and TLS ------------------------------------------------------------------------

deno = shutil.which('deno')
if deno:
    certs = os.path.join(here, 'tls')
    srv = subprocess.Popen([deno, 'run', '-A', os.path.join(here, 'llmc_serve.js'), str(port + 1), os.path.join(certs, 'ec.pem'), os.path.join(certs, 'ec.key')], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    up = srv.stdout.readline().strip() == b'listening'
    check('the server of deno starts', up)
    if up:
        for api in ('openai', 'anthropic'):
            p = Prog()
            p.llm(api, url=f'https://localhost:{port + 1}/v1')
            p.do('roots', file=os.path.join(certs, 'ec-ca.pem'))
            p.do('tool', name='get_weather', description='w', schema=json.dumps(WEATHER))
            p.do('user', text='Weather in Paris?')
            r = p.ask('stream')
            part = (p.chat()['messages'][-1]['parts'] or [{}])[-1]
            check(f'{api}: a call over HTTP/2 and TLS', r.get('ok') and r['stop'] == 'tools' and r['answer'] == 'Looking.' and r['deltas'] == 'Looking.' and json.loads(part.get('text', '0')) == {'city': 'Paris'}, (r, part))
            p.do('result', id=part.get('id', ''), name='get_weather', text='18 degrees')
            r = p.ask('coro')
            check(f'{api}: the answer over HTTP/2 and TLS', r.get('ok') and r['answer'] == 'the result was 18 degrees' and r['stop'] == 'end', r)
            t = p.get('totals')
            check(f'{api}: it was HTTP/2, on one connection', t.get('idle') == 1 and t.get('protocol') == 2, t)
            rs = p.get('many', n=4)
            check(f'{api}: four chats at once over HTTP/2', isinstance(rs, list) and len(rs) == 4 and all(x.get('ok') for x in rs), rs)
            p.close()
        # a certificate that the roots do not know
        p = Prog()
        p.llm('openai', url=f'https://localhost:{port + 1}/v1', retries=0)
        p.do('roots', file=os.path.join(certs, 'mldsa-ca.pem'))
        p.do('user', text='x')
        r = p.ask()
        check('a server whose certificate is not known is no server', (r.get('ok'), r.get('code')) == (False, 1), r)
        p.close()
    srv.kill()
else:
    print('llmc: no deno, so nothing over HTTP/2 and TLS')

print(f'llmc: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
