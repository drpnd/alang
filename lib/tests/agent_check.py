#!/usr/bin/env python3
"""Check lib/agent.al (lib/tests/agent_test.al) against a server that
plays a model (llm_mock.py), in OpenAI's chat completions and in
Anthropic's Messages API: questions that the model answers by calling
tools, several at once, tools that fail, that are unknown, whose
arguments are wrong or no JSON, results that are long or empty, calls
that are refused, the limit of steps, refusals and pauses, errors of the
server, thinking that a provider does not take back, the memory (the last
turns, a summary, a file, notes), tools that the caller answers,
coroutines, an agent in a graph, and tools as text.

    agent_check.py AGENT_TEST PORT
"""
import json, os, subprocess, sys, tempfile, threading, time
import atexit, shutil

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from llm_mock import *

prog, port = sys.argv[1], int(sys.argv[2])
fails = count = 0
URL = f'http://127.0.0.1:{port}/v1'
work = tempfile.mkdtemp()
atexit.register(shutil.rmtree, work, ignore_errors=True)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL agent: {name} {more}')


class Prog:
    def __init__(self):
        e = {k: v for k, v in os.environ.items() if not k.startswith(('ANTHROPIC_', 'OPENAI_', 'LLM_'))}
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

    def tool(self, name, spec='', kind='echo', description='A tool.'):
        return self.get('tool', name=name, description=description, spec=spec, kind=kind).get('ok')

    def ask(self, text, mode='wait'):
        return self.get('ask', text=text, mode=mode)

    def close(self):
        self.p.stdin.close()
        try:
            return self.p.wait(timeout=20)
        except subprocess.TimeoutExpired:
            self.p.kill()
            return -9


def watchdog():
    time.sleep(600)
    print('FAIL agent: the check took more than 600 seconds')
    os._exit(1)


threading.Thread(target=watchdog, daemon=True).start()
mock = Mock(port)

# --- the arguments of tools, as text ---------------------------------------------

p = Prog()
r = p.get('schema', spec='city: string - the name of the city; unit?: celsius|fahrenheit; days ?: integer\n tags: string[] - labels; ok: bool; x:number - a number - with a dash; ids: int[]')
check('the short form of arguments', r == {'ok': True, 'schema': {'type': 'object', 'properties': {
    'city': {'type': 'string', 'description': 'the name of the city'}, 'unit': {'type': 'string', 'enum': ['celsius', 'fahrenheit']}, 'days': {'type': 'integer'},
    'tags': {'type': 'array', 'items': {'type': 'string'}, 'description': 'labels'}, 'ok': {'type': 'boolean'}, 'x': {'type': 'number', 'description': 'a number - with a dash'},
    'ids': {'type': 'array', 'items': {'type': 'integer'}}}, 'required': ['city', 'tags', 'ok', 'x', 'ids'], 'additionalProperties': False}}, r)
check('no arguments', p.get('schema', spec='') == {'ok': True, 'schema': {'type': 'object', 'properties': {}, 'required': [], 'additionalProperties': False}})
check('a schema as it is', p.get('schema', spec=' {"type":"object","properties":{"a":{"type":["string","null"]}}}') == {'ok': True, 'schema': {'type': 'object', 'properties': {'a': {'type': ['string', 'null']}}}})
for bad in ('{broken', '[1]', 'city string', 'city: text', 'bad name: string', 'a: x||y', ': string', 'a: string[', 'a: []'):
    r = p.get('schema', spec=bad)
    check(f'arguments that are not right: {bad}', r.get('ok') is False and len(r.get('why', '')) > 10, r)
p.close()


def calls_of(api, text, calls, stream=True):
    """An answer of the model that calls tools: calls are (id, name, arguments)."""
    if api == 'openai':
        return {'events': oa_events(text, calls, 'tool_calls')} if stream else oa_message(text, calls, 'tool_calls')
    blocks = ([{'type': 'text', 'text': text}] if text else []) + [
        (dict(tool_use(i, n, {}), _raw_input=a) if isinstance(a, str) else tool_use(i, n, a)) for i, n, a in calls]
    if stream:
        return {'events': an_events(blocks, 'tool_use')}
    return an_message([dict(b, input={}) if '_raw_input' in b else b for b in blocks], 'tool_use')


def results_of(api, req):
    """The results of tools in the last messages of a request: [(id, text, failed)]."""
    msgs = req.json['messages']
    if api == 'openai':
        out = []
        for m in msgs[::-1]:
            if m['role'] != 'tool':
                break
            out.insert(0, (m['tool_call_id'], m['content'], None))
        return out
    return [(b['tool_use_id'], b['content'], b.get('is_error', False)) for b in msgs[-1]['content'] if b['type'] == 'tool_result']


for api in ('openai', 'anthropic'):
    oa = api == 'openai'
    text_of = (lambda t, **kw: oa_text(t, **kw)) if oa else (lambda t, **kw: an_text(t, **kw))
    err = oa_error if oa else an_error

    def new(**sets):
        mock.reset()
        q = Prog()
        q.do('llm', api=api, url=URL, model='mock-model')
        q.do('system', text='You are a test.')
        for k, v in sets.items():
            q.do('set', name=k, value=v)
        return q

    # --- a question, a tool, an answer --------------------------------------------
    for mode in ('wait', 'coro', 'steps'):
        p = new(watch=True)
        check(f'{api}: a tool is taken', p.tool('get_weather', 'city: string - the city; unit?: celsius|fahrenheit', description='The weather of a city.') is True)
        mock.say(calls_of(api, 'Let me look.', [('id_1', 'get_weather', {'city': 'Paris', 'unit': 'celsius'})]), text_of('It is sunny.', usage=(30, 5, 0) if oa else (30, 5)))
        r = p.ask('Weather in Paris?', mode)
        check(f'{api}: the answer after a tool ({mode})', r.get('ok') and r['answer'] == 'It is sunny.' and r['steps'] == 2 and r['cut'] is False, r)
        check(f'{api}: two requests', len(mock.requests) == 2, len(mock.requests))
        first, second = mock.requests[0], mock.requests[-1]
        tools = first.json['tools']
        schema = {'type': 'object', 'properties': {'city': {'type': 'string', 'description': 'the city'}, 'unit': {'type': 'string', 'enum': ['celsius', 'fahrenheit']}}, 'required': ['city'], 'additionalProperties': False}
        if oa:
            check('openai: the tool as the model is told', tools == [{'type': 'function', 'function': {'name': 'get_weather', 'description': 'The weather of a city.', 'parameters': schema}}], tools)
            check('openai: the system prompt and the question', first.json['messages'] == [{'role': 'system', 'content': 'You are a test.'}, {'role': 'user', 'content': 'Weather in Paris?'}], first.json['messages'])
        else:
            check('anthropic: the tool as the model is told', tools == [{'name': 'get_weather', 'description': 'The weather of a city.', 'input_schema': schema}], tools)
            check('anthropic: the system prompt and the question', first.json['system'] == 'You are a test.' and first.json['messages'] == [{'role': 'user', 'content': [{'type': 'text', 'text': 'Weather in Paris?'}]}], first.json)
        res = results_of(api, second)
        check(f'{api}: the result of the tool went to the model ({mode})', len(res) == 1 and res[0][0] == 'id_1' and res[0][1].startswith('echo:') and json.loads(res[0][1][5:]) == {'city': 'Paris', 'unit': 'celsius'} and not res[0][2], res)
        check(f'{api}: the same tools in the second request', second.json['tools'] == tools)
        ev = r.get('events', [])
        check(f'{api}: the call and its result were seen ({mode})', [e[0] for e in ev] == ['call', 'result'] and ev[0][1] == 'get_weather' and json.loads(ev[0][2]) == {'city': 'Paris', 'unit': 'celsius'} and ev[1][2] == res[0][1], ev)
        check(f'{api}: the text as it came, each answer a paragraph ({mode})', r.get('seen') == 'Let me look.\n\nIt is sunny.', r.get('seen'))
        check(f'{api}: the tokens of both requests', (r['in'], r['out'], r['size']) == ((11 + 30, 7 + 5, 35) if oa else (25 + 30, 15 + 5, 35)), r)
        # the next question goes on with the conversation
        mock.say(text_of('Rain tomorrow.'))
        r = p.ask('And tomorrow?', mode)
        msgs = mock.requests[-1].json['messages']
        roles = [m['role'] for m in msgs]
        check(f'{api}: the conversation goes on ({mode})', r.get('ok') and r['answer'] == 'Rain tomorrow.' and r['steps'] == 1 and roles == (['system', 'user', 'assistant', 'tool', 'assistant', 'user'] if oa else ['user', 'assistant', 'user', 'assistant', 'user']), roles)
        p.do('reset')
        mock.say(text_of('Fresh.'))
        r = p.ask('Hello?', mode)
        check(f'{api}: a new conversation keeps the system prompt and the tools ({mode})', r.get('ok') and len(mock.requests[-1].json['messages']) == (2 if oa else 1) and mock.requests[-1].json['tools'] == tools, mock.requests[-1].json)
        check(f'{api}: the end of the program ({mode})', p.close() == 0)

    # --- several calls, and all that can be wrong with them -----------------------------
    p = new(watch=True, max_result=120)
    p.tool('typed', 's?: string; i?: integer; x?: number; b?: boolean; list?: string[]; nums?: integer[]; o?: object', 'typed')
    p.tool('strict', 'city: string; unit?: celsius|fahrenheit; n?: integer', 'echo')
    p.tool('loose', '{"type":"object","properties":{"a":{"type":["integer","null"]}}}', 'echo')
    p.tool('fail', '', 'fail')
    p.tool('empty', 'fail?: boolean', 'empty')
    p.tool('big', 'n: integer', 'big')
    p.tool('zero', '', 'zero')
    calls = [
        ('c1', 'typed', {'s': 'caf\u00e9 "x"', 'i': -42, 'x': 2.5, 'b': True, 'list': ['a', 'b'], 'nums': [3, 4], 'o': {'k': [1]}}),
        ('c2', 'typed', {}),
        ('c3', 'nope', {'a': 1}),
        ('c4', 'strict', '{"city": "Par'),
        ('c5', 'strict', {'unit': 'celsius'}),
        ('c6', 'strict', {'city': 5}),
        ('c7', 'strict', {'city': 'Oslo', 'unit': 'kelvin'}),
        ('c8', 'strict', {'city': 'Oslo', 'extra': 1}),
        ('c9', 'strict', {'city': 'Oslo', 'n': 1.5}),
        ('c10', 'strict', '[1, 2]'),
        ('c11', 'loose', {'a': None, 'other': 'fine'}),
        ('c12', 'loose', {'a': 'text'}),
        ('c13', 'fail', {}),
        ('c14', 'empty', {}),
        ('c15', 'empty', {'fail': True}),
        ('c16', 'big', {'n': 100}),
        ('c17', 'zero', {}),
        ('c18', 'strict', {'city': 'Rome', 'n': 3}),
    ]
    mock.say(calls_of(api, '', calls), text_of('Done.'))
    r = p.ask('Do it all.')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: every call has its result, in order', r.get('ok') and [x[0] for x in res] == [c[0] for c in calls], (r, [x[0] for x in res]))
    by = {x[0]: x for x in res}

    def result(i, text=None, failed=False, starts=None):
        got = by.get(i, (None, None, None))
        ok = (got[1] == text if starts is None else (got[1] or '').startswith(starts)) and (oa or bool(got[2]) == failed)
        check(f'{api}: the result of the call {i}', ok, got)
    result('c1', 's=caf\u00e9 "x" i=-42 x1000=2500 b=true has_s=true has_z=false list=a,b, nums=3,4, o={"k":[1]}')
    result('c2', 's= i=-1 x1000=-1500 b=false has_s=false has_z=false list= nums= o=')
    result('c3', 'There is no tool "nope". The tools are: typed strict loose fail empty big zero', True)
    result('c4', json.dumps({'INVALID_JSON': '{"city": "Par'}, separators=(',', ':')), True)
    result('c5', 'the argument "city" is missing', True)
    result('c6', 'the argument "city" must be of the type "string"', True)
    result('c7', 'the argument "unit" must be one of ["celsius","fahrenheit"]', True)
    result('c8', 'there is no argument "extra"', True)
    result('c9', 'the argument "n" must be of the type "integer"', True)
    result('c10', json.dumps({'INVALID_JSON': '[1, 2]'}, separators=(',', ':')), True)
    result('c11', starts='echo:')
    result('c12', 'the argument "a" must be of the type ["integer","null"]', True)
    result('c13', 'it broke', True)
    result('c14', '(done; the tool gave no output)')
    result('c15', '(the tool failed and said nothing)', True)
    big = ''.join('\u65e5' if i % 3 == 0 else chr(97 + i % 26) for i in range(100)).encode()
    keep = big[:120]
    while (big[len(keep)] & 0xc0) == 0x80:
        keep = keep[:-1]
    result('c16', keep.decode() + f'\n[the result was cut here: {len(big) - len(keep)} more bytes]')
    result('c17', 'before after')
    result('c18', starts='echo:')
    kinds = [e[0] for e in r.get('events', [])]
    check(f'{api}: what was seen of the calls', kinds.count('call') == 9 and kinds.count('result') == 7 and kinds.count('failed') == 11, kinds)
    p.close()

    # --- a call that is refused -----------------------------------------------------
    p = new(deny='danger')
    p.tool('danger', 'what: string')
    p.tool('safe', '')
    mock.say(calls_of(api, '', [('c1', 'danger', {'what': 'rm'}), ('c2', 'safe', {})]), text_of('Fine.'))
    r = p.ask('Do it.')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: a refused call', r.get('ok') and res[0][1] == 'The user declined this call of the tool.' and res[1][1] == 'echo:{}' and (oa or (res[0][2] and not res[1][2])), res)
    p.close()

    # --- the limit of steps -------------------------------------------------------------
    p = new(max_steps=3)
    p.tool('loop', '')
    mock.default = lambda req: calls_of(api, '', [(f'c{len(req.json["messages"])}', 'loop', {})])
    r = p.ask('Go.')
    check(f'{api}: too many steps', (r.get('ok'), r.get('code'), r.get('steps')) == (False, 7, 3) and len(mock.requests) == 3, (r, len(mock.requests)))
    mock.default = None
    mock.say(calls_of(api, '', [('cx', 'loop', {})]), text_of('At last.'))
    r = p.get('again')
    check(f'{api}: and on from there', r.get('ok') and r['answer'] == 'At last.' and r['steps'] == 2, r)
    last = mock.requests[-1].json['messages']
    check(f'{api}: with all that was done', len([m for m in last if m['role'] == ('tool' if oa else 'user')]) == (4 if oa else 5), [m['role'] for m in last])
    p.close()

    # --- answers that end otherwise ---------------------------------------------------------
    p = new()
    mock.say(text_of('Once upon', finish='length') if oa else text_of('Once upon', stop='max_tokens'))
    r = p.ask('A story.')
    check(f'{api}: an answer cut at the limit is an answer', r.get('ok') and r['answer'] == 'Once upon' and r['cut'] is True, r)
    if oa:
        mock.say(oa_message(None, (), 'content_filter', refusal='I cannot help with that.'))
    else:
        mock.say({'events': an_events([], 'refusal', details={'type': 'refusal', 'category': 'cyber', 'explanation': 'declined'})})
    r = p.ask('Something bad.')
    check(f'{api}: a refusal is an error', (r.get('ok'), r.get('code')) == (False, 6) and r['kind'] == ('content_filter' if oa else 'refusal'), r)
    mock.say(oa_message('x', (), 'weird') if oa else an_message('x', 'model_context_window_exceeded'))
    r = p.ask('Odd.')
    check(f'{api}: an unknown end is an error', (r.get('ok'), r.get('code')) == (False, 8), r)
    mock.say(err(401, 'authentication_error', 'bad key'))
    r = p.ask('Hello.')
    check(f'{api}: an error of the server', (r.get('ok'), r.get('code'), r.get('status'), r.get('kind'), r.get('text')) == (False, 3, 401, 'authentication_error', 'bad key'), r)
    n = len(mock.requests[-1].json['messages'])
    mock.say(text_of('Hello yourself.'))
    r = p.get('again')
    check(f'{api}: once more after an error, with the same conversation', r.get('ok') and r['answer'] == 'Hello yourself.' and len(mock.requests[-1].json['messages']) == n, r)
    p.close()

    # --- tools that the caller answers -----------------------------------------------------------
    p = new(watch=True)
    p.tool('ask_user', 'question: string; fail?: integer', 'later')
    p.tool('now', '')
    mock.say(calls_of(api, '', [('c1', 'ask_user', {'question': 'Sure?'}), ('c2', 'now', {}), ('c3', 'ask_user', {'question': 'Really?', 'fail': 1})]), text_of('Good.'))
    r = p.ask('Go.', 'steps')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: tools that the caller answers', r.get('ok') and r['answer'] == 'Good.' and sorted(x[0] for x in res) == ['c1', 'c2', 'c3'], (r, res))
    by = {x[0]: x for x in res}
    check(f'{api}: their results', by['c1'][1].startswith('ask_user later:') and json.loads(by['c1'][1][15:]) == {'question': 'Sure?'} and by['c2'][1] == 'echo:{}' and by['c3'][1].startswith('ask_user later:') and (oa or (by['c3'][2] and not by['c1'][2])), res)
    check(f'{api}: the caller saw them', [e[0] for e in r['events']].count('wanted') == 2, r['events'])
    mock.say(calls_of(api, '', [('c4', 'ask_user', {})]), text_of('Hm.'))
    r = p.ask('Again.', 'steps')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: a call with wrong arguments does not reach the caller', res[0][1] == 'the argument "question" is missing' and 'wanted' not in [e[0] for e in r['events']], (res, r['events']))
    mock.say(calls_of(api, '', [('c5', 'ask_user', {'question': 'x'})]), text_of('Oh.'))
    r = p.ask('Without a caller.')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: without a caller such a tool says so', r.get('ok') and res[0][1] == 'This tool cannot be run here.', res)
    p.close()

    # --- an agent in a graph ----------------------------------------------------------------------
    p = new()
    p.tool('double', 'n: integer')

    def node(req):
        last = req.json['messages'][-1]
        if (last['role'] == 'tool') if oa else (last['content'][0]['type'] == 'tool_result'):
            return text_of('tool said ' + (last['content'] if oa else last['content'][0]['content']))
        word = last['content'] if oa else last['content'][0]['text']
        if word == 'fail':
            return err(400, 'invalid_request_error', 'no')
        if word == 'tool':
            return calls_of(api, '', [('c1', 'double', {'n': 4})])
        return text_of('answer to ' + word)
    mock.default = node
    r = p.get('node', questions=['one', 'tool', 'fail', 'four'])
    check(f'{api}: an agent as a node of a graph', r == ['answer to one', 'tool said echo:{"n":4}', 'error: no', 'answer to four'], r)
    mock.default = None
    p.close()

# --- thinking that the provider does not take back --------------------------------------------------

THINK = {'type': 'thinking', 'thinking': '', 'signature': 'c2lnbmF0dXJl'}
p = Prog()
mock.reset()
p.do('llm', api='anthropic', url=URL, model='mock-model')
mock.say({'events': an_events([THINK, {'type': 'text', 'text': 'One.'}])})
r = p.ask('First?')
mock.say(an_error(400, 'invalid_request_error', 'messages.1.content.0: Invalid `signature` in `thinking` block. The block is bound to a different conversation.'), an_text('Two.'))
r = p.ask('Second?')
check('thinking that is refused: once more without it', r.get('ok') and r['answer'] == 'Two.' and r['steps'] == 1 and len(mock.requests) == 3, (r, len(mock.requests)))
check('the first try had the thinking', mock.requests[1].json['messages'][1]['content'][0] == THINK, mock.requests[1].json['messages'][1])
check('the second had none', mock.requests[2].json['messages'][1]['content'] == [{'type': 'text', 'text': 'One.'}], mock.requests[2].json['messages'][1])
mock.say(an_error(400, 'invalid_request_error', 'something else'), an_text('Three.'))
r = p.ask('Third?')
check('another 400 is an error at once', (r.get('ok'), r.get('code'), r.get('status')) == (False, 3, 400) and len(mock.requests) == 4, (r, len(mock.requests)))
p.close()

# --- memory: the last turns ---------------------------------------------------------------------------

for api in ('openai', 'anthropic'):
    oa = api == 'openai'
    text_of = (lambda t, **kw: oa_text(t, **kw)) if oa else (lambda t, **kw: an_text(t, **kw))
    p = Prog()
    mock.reset()
    p.do('llm', api=api, url=URL, model='mock-model')
    p.do('set', name='keep_turns', value=2)
    p.tool('t', '')
    for i in range(1, 5):
        if i == 2:
            mock.say(calls_of(api, '', [('c1', 't', {})]))
        if oa:
            mock.say(text_of(f'answer {i}'))
        else:
            mock.say({'events': an_events([THINK, {'type': 'text', 'text': f'answer {i}'}])})
        p.ask(f'question {i}')
    msgs = mock.requests[-1].json['messages']
    flat = json.dumps(msgs)
    check(f'{api}: the last two turns and the new question', 'question 1' not in flat and 'question 2' in flat and 'c1' in flat and 'question 3' in flat and 'answer 3' in flat and 'question 4' in flat and msgs[0]['role'] == 'user', msgs)
    mock.say(text_of('answer 5'))
    p.ask('question 5')
    msgs = mock.requests[-1].json['messages']
    flat = json.dumps(msgs)
    check(f'{api}: a turn with its tools leaves whole', 'question 2' not in flat and 'c1' not in flat and len(msgs) == 5 and msgs[0]['role'] == 'user', msgs)
    if not oa:
        check('anthropic: the thinking of the turns that stay goes too', 'thinking' not in flat, msgs)
        third = mock.requests[-3].json['messages']
        check('anthropic: nothing leaves before the limit', 'question 1' in json.dumps(third) and 'thinking' in json.dumps(third), third)
    p.close()

    # --- memory: a summary ------------------------------------------------------------------
    p = Prog()
    mock.reset()
    p.do('llm', api=api, url=URL, model='mock-model')
    p.do('system', text='You are a test.')
    p.do('set', name='summarize_at', value=1000)
    p.tool('t', '')
    mock.say(text_of('small answer', usage=(100, 10, 0) if oa else (100, 10)))
    p.ask('question 1')
    mock.say(calls_of(api, '', [('c1', 't', {})]), text_of('large answer', usage=(1200, 10, 0) if oa else (1200, 10)))
    r = p.ask('question 2')
    check(f'{api}: no summary below the limit', len(mock.requests) == 3 and r['size'] == 1210, (len(mock.requests), r))
    mock.say(text_of('SUMMARY: the user asked two questions.'), text_of('answer 3', usage=(50, 5, 0) if oa else (50, 5)))
    r = p.ask('question 3')
    ask, after = mock.requests[-2].json, mock.requests[-1].json
    last = ask['messages'][-1]
    said = last['content'] if oa else last['content'][0]['text']
    check(f'{api}: beyond the limit the model is asked for a summary', len(mock.requests) == 5 and last['role'] == 'user' and said.startswith('The conversation above is about to be replaced by a summary') and 'question 2' in json.dumps(ask['messages']) and ask.get('tools'), ask)
    msgs = after['messages'][1:] if oa else after['messages']
    said = msgs[0]['content'] if oa else msgs[0]['content'][0]['text']
    check(f'{api}: the summary takes the place of the conversation', r.get('ok') and r['answer'] == 'answer 3' and len(msgs) == 1 and said == 'This conversation was long, and what came before this message was replaced by this summary of it:\n\n<summary>\nSUMMARY: the user asked two questions.\n</summary>\n\nquestion 3', msgs)
    check(f'{api}: the system prompt stays', (after['messages'][0] == {'role': 'system', 'content': 'You are a test.'}) if oa else (after['system'] == 'You are a test.'), after)
    mock.say(text_of('answer 4'))
    r = p.ask('question 4')
    check(f'{api}: and the conversation goes on small', len(mock.requests) == 6 and len(mock.requests[-1].json['messages']) == (4 if oa else 3), mock.requests[-1].json['messages'])
    # a summary that fails: the conversation stays as it was
    p.do('set', name='summarize_at', value=10)
    err = oa_error if oa else an_error
    mock.say(err(400, 'invalid_request_error', 'no'), text_of('answer 5'))
    n = len(mock.requests[-1].json['messages'])
    r = p.ask('question 5')
    msgs = mock.requests[-1].json['messages']
    check(f'{api}: without a summary the conversation stays', r.get('ok') and r['answer'] == 'answer 5' and len(msgs) == n + 2 and 'replaced by a summary' not in json.dumps(msgs), msgs)
    p.close()

    # --- memory: a file -------------------------------------------------------------------------
    path = os.path.join(work, f'chat-{api}.json')
    p = Prog()
    mock.reset()
    p.do('llm', api=api, url=URL, model='mock-model')
    p.do('system', text='First system.')
    p.tool('t', '')
    mock.say(calls_of(api, 'Hm.', [('c1', 't', {})]), text_of('kept answer'))
    p.ask('kept question')
    check(f'{api}: the conversation into a file', p.get('save', path=path) == {'ok': True} and json.load(open(path))['messages'][0]['parts'][0]['text'] == 'kept question')
    saved = p.get('chat')
    p.close()
    p = Prog()
    p.do('llm', api=api, url=URL, model='mock-model')
    p.do('system', text='Second system.')
    p.tool('t', '')
    check(f'{api}: and back', p.get('load', path=path) == {'ok': True} and p.get('chat') == dict(saved, system='Second system.'), p.get('chat'))
    check(f'{api}: no such file', p.get('load', path=path + '.none') == {'ok': False})
    mock.say(text_of('goes on'))
    r = p.ask('next question')
    flat = json.dumps(mock.requests[-1].json)
    check(f'{api}: the conversation goes on from the file', r.get('ok') and 'kept question' in flat and 'kept answer' in flat and 'Second system.' in flat and 'First system.' not in flat, flat)
    p.close()

    # --- notes ---------------------------------------------------------------------------------------
    path = os.path.join(work, f'notes-{api}.json')
    p = Prog()
    mock.reset()
    p.do('llm', api=api, url=URL, model='mock-model')
    check(f'{api}: no notes yet', p.get('notes', path=path) == 0)
    mock.say(calls_of(api, '', [('c1', 'remember', {'note': 'The user likes green tea.'}), ('c2', 'remember', {'note': 'The cat of the user is named Tama.'}), ('c3', 'remember', {'note': 'The user was born in Kyoto.'})]), text_of('Noted.'))
    r = p.ask('Remember these.')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: notes written', [x[1] for x in res] == ['Remembered as note 1.', 'Remembered as note 2.', 'Remembered as note 3.'] and [n['text'] for n in json.load(open(path))['notes']] == ['The user likes green tea.', 'The cat of the user is named Tama.', 'The user was born in Kyoto.'], res)
    names = [t['function']['name'] if oa else t['name'] for t in mock.requests[0].json['tools']]
    check(f'{api}: the tools of the notes', names == ['remember', 'recall', 'forget'], names)
    p.close()
    p = Prog()
    p.do('llm', api=api, url=URL, model='mock-model')
    check(f'{api}: the notes of an earlier run', p.get('notes', path=path) == 3)
    mock.say(calls_of(api, '', [('c1', 'recall', {'query': 'What TEA does the user like?'}), ('c2', 'recall', {'query': ''}), ('c3', 'recall', {'query': 'zebra'}), ('c4', 'forget', {'id': 2}), ('c5', 'forget', {'id': 9}), ('c6', 'remember', {'note': 'A fourth.'})]), text_of('Green tea.'))
    r = p.ask('What do I like?')
    res = results_of(api, mock.requests[-1])
    check(f'{api}: a note found by its words', res[0][1].split('\n')[0] == '1: The user likes green tea.' and '3: The user was born in Kyoto.' in res[0][1], res[0])
    check(f'{api}: the newest notes', res[1][1] == '3: The user was born in Kyoto.\n2: The cat of the user is named Tama.\n1: The user likes green tea.\n', res[1])
    check(f'{api}: nothing found', res[2][1] == 'There are no notes about that.', res[2])
    check(f'{api}: a note forgotten, one that is not there, and a new one', (res[3][1], res[4][1], res[5][1]) == ('Forgotten.', 'There is no note of that number.', 'Remembered as note 4.') and [n['id'] for n in json.load(open(path))['notes']] == [1, 3, 4], res[3:])
    p.close()

# --- tools that are not right ----------------------------------------------------------------------------

p = Prog()
mock.reset()
p.do('llm', api='openai', url=URL, model='mock-model')
check('a tool with a name that is none', p.tool('bad name', '') is False)
check('a tool whose arguments are not right', p.tool('fine', 'a: nothing') is False)
check('a tool that is taken', p.tool('fine', 'a: string') is True)
check('a second tool of the same name', p.tool('fine', '') is False)
r = p.ask('Hello?')
check('the next question says what was wrong', (r.get('ok'), r.get('code')) == (False, 4) and r['text'].startswith('the tool bad name: the name of a tool is') and len(mock.requests) == 0, r)
p.close()

# --- a tool of the provider, and a turn that pauses -----------------------------------------------------------

p = Prog()
mock.reset()
p.do('llm', api='anthropic', url=URL, model='mock-model')
p.do('raw', definition=json.dumps({'type': 'web_search_20260318', 'name': 'web_search'}))
SERVER = {'type': 'server_tool_use', 'id': 'srvtoolu_1', 'name': 'web_search', 'input': {'query': 'weather'}}
mock.say({'events': an_events([SERVER], 'pause_turn')}, an_text('Found it.'))
r = p.ask('Search.')
check('a paused turn goes on', r.get('ok') and r['answer'] == 'Found it.' and r['steps'] == 2 and mock.requests[-1].json['messages'][-1] == {'role': 'assistant', 'content': [SERVER]} and mock.requests[0].json['tools'] == [{'type': 'web_search_20260318', 'name': 'web_search'}], (r, mock.requests[-1].json))
mock.default = lambda req: {'events': an_events([SERVER], 'pause_turn')}
r = p.ask('Search for ever.')
check('a turn that pauses again and again is an error', (r.get('ok'), r.get('code')) == (False, 8) and len(mock.requests) == 2 + 6, (r, len(mock.requests)))
mock.default = None
p.close()

# --- tools as text ----------------------------------------------------------------------------------------------

p = Prog()
mock.reset()
p.do('llm', api='openai', url=URL, model='mock-model')
p.do('llm_set', name='text_tools', value=True)
p.do('set', name='watch', value=True)
p.tool('get_weather', 'city: string')
mock.say(oa_text('I will look.\n```tool_call\n{"name": "get_weather", "arguments": {"city": "Paris"}}\n```', size=3), oa_text('Sunny.'))
r = p.ask('Weather in Paris?')
msgs = mock.requests[-1].json['messages']
check('tools as text: the agent runs the call', r.get('ok') and r['answer'] == 'Sunny.' and r['steps'] == 2 and msgs[-1] == {'role': 'user', 'content': '```tool_result\n{"name":"get_weather","result":"echo:{\\"city\\":\\"Paris\\"}"}\n```'}, (r, msgs[-1]))
check('tools as text: what is shown has no call in it', r['seen'] in ('I will look.\n\nSunny.', 'I will look.\n\n\nSunny.'), r['seen'])
p.close()

mock.close()
print(f'agent: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
