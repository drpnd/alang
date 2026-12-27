#!/usr/bin/env python3
"""Check the programs of examples/agent with a server that plays the model
(lib/tests/llm_mock.py): ask writes the answer as it comes; assistant
answers a question with its tools (the calculator against Python, the
date, a file of its folder and none outside of it, its notes, a call
that nobody confirms) and chats, through a pipe and on a terminal with
the keys of lib/lineedit.al; server serves the page and answers;
pipeline passes every line through two agents.

    check.py FOLDER PORT LIB_TESTS      (the programs in FOLDER; PORT and
                                        the one above it)
"""
import http.client, json, os, re, subprocess, sys, tempfile, time
import atexit, shutil

work, port, lib_tests = sys.argv[1], int(sys.argv[2]), sys.argv[3]
sys.path.insert(0, lib_tests)
from llm_mock import *

fails = count = 0
MODEL = f'http://127.0.0.1:{port + 1}/v1'
# the model of the tests is the only one that the programs may find
BASE = {k: v for k, v in os.environ.items() if not k.startswith(('ANTHROPIC_', 'OPENAI_', 'LLM_', 'BOT_'))}
ENV = dict(BASE, LLM_URL=MODEL, LLM_MODEL='mock-model')
folder = tempfile.mkdtemp()
atexit.register(shutil.rmtree, folder, ignore_errors=True)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL examples/agent: {name} {more}')


def run(name, *args, stdin=b'', env=ENV, timeout=60):
    # in a session of its own, so that it has no terminal to ask at
    r = subprocess.run([os.path.join(work, name)] + list(args), input=stdin, capture_output=True, timeout=timeout, env=env, start_new_session=True)
    return r.returncode, r.stdout.decode(), r.stderr.decode()


def results(req):
    """The results of tools at the end of a request: {id: text}."""
    out = {}
    for m in req.json['messages'][::-1]:
        if m['role'] != 'tool':
            break
        out[m['tool_call_id']] = m['content']
    return out


def calls(*cs):
    return {'events': oa_events('', [(f'c{i}', n, a) for i, (n, a) in enumerate(cs)], 'tool_calls')}


mock = Mock(port + 1)

# --- ask ----------------------------------------------------------------------

mock.say(dict(oa_text('The sky is blue because of Rayleigh scattering.', size=7), split=100))
st, out, err = run('ask', 'Why is the sky blue?')
check('ask: the answer', (st, out, err) == (0, 'The sky is blue because of Rayleigh scattering.\n', ''), (st, out, err))
check('ask: what it sent', mock.requests[-1].json['messages'] == [{'role': 'user', 'content': 'Why is the sky blue?'}] and mock.requests[-1].json['model'] == 'mock-model', mock.requests[-1].json)
mock.say(oa_error(401, 'invalid_api_key', 'Incorrect API key provided'))
st, out, err = run('ask', 'x')
check('ask: an error of the server', (st, out, err) == (1, '', 'ask: Incorrect API key provided\n'), (st, out, err))
st, out, err = run('ask', 'x', env=BASE)
check('ask: no model in the environment', st == 2 and out == '' and 'names no model' in err, (st, out, err))
st, out, err = run('ask')
check('ask: no question', st == 2 and err.startswith('usage: ask'), (st, err))

# --- assistant: the tools -------------------------------------------------------------

EXPRESSIONS = [('1 + 2 * 3', 7), ('(17.5 + 2) * 3 ^ 2', 175.5), ('2 ^ 10', 1024), ('2 ^ -2', 0.25), ('-3 ^ 2', -9), ('10 % 4', 2), ('7 / 2', 3.5),
               ('sqrt(2)', 2 ** 0.5), ('abs(-4.5)', 4.5), ('floor(-2.5)', -3), ('ceil(2.1)', 3), ('round(2.5)', 3), ('round(-2.5)', -3),
               ('min(3, max(1, 2))', 2), ('  12.5*( 4 - 1 )/3 ', 12.5), ('1000000 * 1000000', 10 ** 12), ('0.1 + 0.2', 0.1 + 0.2), ('2480 * 17.5 / 100', 434)]
BAD = ['1 / 0', '2 +', '(1 + 2', 'sqrt(-1)', 'foo(1)', '1 2', 'two', '2 ^ 0.5', '']
mock.reset()
mock.say(calls(*[('calculate', {'expression': e}) for e, _ in EXPRESSIONS + [(b, 0) for b in BAD]]), oa_text('Done.'))
st, out, err = run('assistant', 'Calculate.')
got = results(mock.requests[-1])
check('assistant: a question with tools', (st, out) == (0, 'Done.\n') and len(got) == len(EXPRESSIONS) + len(BAD), (st, out, err, len(got)))
for i, (e, want) in enumerate(EXPRESSIONS):
    text = got.get(f'c{i}', '')
    try:
        ok = abs(float(text) - want) <= 1e-12 * max(1, abs(want)) and (text == str(want) if isinstance(want, int) else True)
    except ValueError:
        ok = False
    check(f'assistant: calculate {e}', ok, (text, want))
for i, e in enumerate(BAD):
    text = got.get(f'c{len(EXPRESSIONS) + i}', '')
    check(f'assistant: calculate refuses {e!r}', 'at place' in text, text)
tools = [t['function']['name'] for t in mock.requests[0].json['tools']]
check('assistant: its tools', tools == ['now', 'calculate'], tools)

mock.reset()
mock.say(calls(('now', {})), oa_text('It is today.'))
st, out, err = run('assistant', 'What day is it?')
got = results(mock.requests[-1]).get('c0', '')
m = re.fullmatch(r'(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d) UTC \((\w+)\)', got)
now = time.gmtime()
check('assistant: now', bool(m) and (int(m[1]), int(m[2]), int(m[3])) == (now.tm_year, now.tm_mon, now.tm_mday) and m[7] == time.strftime('%A', now) and abs(int(m[4]) - now.tm_hour) <= 1, got)

os.makedirs(os.path.join(folder, 'open', 'sub'))
with open(os.path.join(folder, 'open', 'sub', 'todo.txt'), 'w') as f:
    f.write('buy milk\ncall Ada\n')
with open(os.path.join(folder, 'outside.txt'), 'w') as f:
    f.write('not for the model')
mock.reset()
mock.say(calls(('read_file', {'path': 'sub/todo.txt'}), ('read_file', {'path': '../outside.txt'}), ('read_file', {'path': 'sub/../../outside.txt'}),
               ('read_file', {'path': os.path.join(folder, 'outside.txt')}), ('read_file', {'path': 'none.txt'}), ('read_file', {'path': '..'})), oa_text('Read.'))
st, out, err = run('assistant', '--folder', os.path.join(folder, 'open'), 'Read my list.')
got = results(mock.requests[-1])
check('assistant: a file of its folder', got.get('c0') == 'buy milk\ncall Ada\n', got)
check('assistant: no file outside of it', all('must name a file inside the folder' in got.get(f'c{i}', '') for i in (1, 2, 3, 5)) and 'not for the model' not in json.dumps(got), got)
check('assistant: a file that is not there', got.get('c4', '').startswith('There is no such file'), got)
check('assistant: read_file is a tool with --folder only', [t['function']['name'] for t in mock.requests[0].json['tools']] == ['now', 'calculate', 'read_file'])

notes = os.path.join(folder, 'notes.json')
mock.reset()
mock.say(calls(('remember', {'note': 'The user drinks green tea.'})), oa_text('Noted.'))
st, out, err = run('assistant', '--notes', notes, 'I drink green tea.')
check('assistant: a note written', st == 0 and json.load(open(notes))['notes'][0]['text'] == 'The user drinks green tea.', (st, err))
mock.say(calls(('recall', {'query': 'tea'})), oa_text('Green tea.'))
st, out, err = run('assistant', '--notes', notes, 'What do I drink?')
check('assistant: and found again by a later run', results(mock.requests[-1]).get('c0') == '1: The user drinks green tea.\n' and out == 'Green tea.\n', (results(mock.requests[-1]), out))

mock.reset()
mock.say(calls(('calculate', {'expression': '1 + 1'})), oa_text('I could not.'))
st, out, err = run('assistant', '--confirm', 'Add.')
check('assistant: nobody to confirm a call, so it does not run', results(mock.requests[-1]).get('c0') == 'The user declined this call of the tool.', results(mock.requests[-1]))

# --- assistant: the chat ------------------------------------------------------------------

mock.reset()
mock.say(oa_text('Hello!'), calls(('calculate', {'expression': '6 * 7'})), oa_text('It is 42.'), oa_text('New.'))
st, out, err = run('assistant', stdin=b'hello\nwhat is 6 * 7?\n/reset\nagain\n')
check('assistant: a chat', (st, out, err) == (0, '> Hello!\n> It is 42.\n> (a new conversation)\n> New.\n> ', '[calculate]\n'), (st, out, err))
check('assistant: the chat keeps its conversation, and /reset ends it', len(mock.requests[2].json['messages']) == 6 and len(mock.requests[3].json['messages']) == 2, [len(r.json['messages']) for r in mock.requests])
# the chat on a terminal (a pseudo-terminal, lib/tests/ptyterm.py): the keys of
# lib/lineedit.al, a call that the person confirms there, the file of the questions
from ptyterm import Term, LINES, KEYS
asked = os.path.join(folder, 'asked')
mock.reset()
mock.say(calls(('calculate', {'expression': '6 * 7'})), oa_text('It is 42.'), calls(('calculate', {'expression': '1 + 1'})), oa_text('I did not.'),
         oa_text('Two lines.'))
t = Term([os.path.join(work, 'assistant'), '--confirm', '--history', asked], env=ENV, ctty=True)
check('assistant on a terminal: the prompt, and the keys one by one', t.expect(b'> ') and t.wait_modes(KEYS), repr(t.seen))
t.send(b'what is 6 * 8\x7f7?\r')
check('assistant on a terminal: it asks before a call, with whole lines', t.expect(b'Run calculate ') and t.expect(b'? [y/N] ') and t.wait_modes(LINES), (t.seen, t.modes()))
t.send(b'y\n')
check('assistant on a terminal: a call that was confirmed runs', t.expect(b'It is 42.\r\n') and results(mock.requests[1]).get('c0', '').startswith('42'),
      (t.seen, results(mock.requests[1])))
check('assistant on a terminal: the question as the keys left it', mock.requests[0].json['messages'][-1]['content'] == 'what is 6 * 7?', mock.requests[0].json['messages'][-1])
check('assistant on a terminal: the keys one by one again', t.expect(b'> ') and t.wait_modes(KEYS), repr(t.modes()))
t.send(b'and 1 + 1?\r')
t.expect(b'? [y/N] ')
t.send(b'n\n')
check('assistant on a terminal: a call that was refused does not run', t.expect(b'I did not.\r\n') and results(mock.requests[3]).get('c0') == 'The user declined this call of the tool.',
      (t.seen, results(mock.requests[3])))
t.expect(b'> ')
t.send(b'one\x1b\rtwo\r')
check('assistant on a terminal: a question of two lines', t.expect(b'Two lines.\r\n') and mock.requests[4].json['messages'][-1]['content'] == 'one\ntwo', mock.requests[-1].json['messages'][-1])
t.expect(b'> ')
t.send(b'\x04')
rc, same = t.end()
check('assistant on a terminal: Ctrl-D ends it', rc == 0, rc)
kept = open(asked, 'rb').read() if os.path.exists(asked) else None
check('assistant on a terminal: --history keeps the questions', kept == b'what is 6 * 7?\nand 1 + 1?\none\\ntwo\n', kept)
t = Term([os.path.join(work, 'assistant'), '--history', asked], env=ENV, ctty=True)
mock.say(oa_text('Again.'))
t.expect(b'> ')
t.send(b'\x12what\r')
check('assistant on a terminal: a question of the run before, found with Ctrl-R', t.expect(b'Again.\r\n') and mock.requests[-1].json['messages'][-1]['content'] == 'what is 6 * 7?',
      mock.requests[-1].json['messages'][-1])
t.expect(b'> ')
t.send(b'/quit\r')
rc, same = t.end()
check('assistant on a terminal: /quit ends it', rc == 0, rc)

st, out, err = run('assistant', '--nonsense')
check('assistant: an option it does not know', st == 2 and err.startswith('usage: assistant'), (st, err))

# --- server ------------------------------------------------------------------------------------

mock.reset()
mock.default = lambda req: oa_text('It is 408.') if req.json['messages'][-1]['role'] == 'tool' else calls(('calculate', {'expression': '12 * 34'}))
srv = subprocess.Popen([os.path.join(work, 'server'), str(port)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=dict(ENV, BOT_KEY='the-key'))
line = srv.stdout.readline()
check('server: it starts', line == f'the bot is at http://127.0.0.1:{port}\n'.encode(), line)


def ask(method, path, body=None, headers=None):
    c = http.client.HTTPConnection('127.0.0.1', port, timeout=20)
    c.request(method, path, json.dumps(body).encode() if body is not None else None, dict({'content-type': 'application/json'}, **(headers or {})))
    r = c.getresponse()
    text = r.read()
    c.close()
    return r.status, text


try:
    st, text = ask('GET', '/')
    check('server: the page', st == 200 and b'<title>alang assistant</title>' in text, (st, text[:100]))
    st, text = ask('POST', '/chat', {'text': 'What is 12 * 34?'})
    check('server: a question without the key', st == 401, (st, text))
    st, text = ask('POST', '/chat', {'text': 'What is 12 * 34?'}, {'Authorization': 'Bearer the-key'})
    check('server: an answer', st == 200 and json.loads(text).get('text') == 'It is 408.' and results(mock.requests[-1]).get('c0') == '408', (st, text))
finally:
    srv.kill()
log = srv.stderr.read().decode()
check('server: its log', '[bot] 127.0.0.1 POST /chat 401\n' in log and '[bot] 127.0.0.1 POST /chat 200 ' in log, log)
st, out, err = run('server', 'nine')
check('server: a port that is none', st == 2 and 'port' in err, (st, err))
mock.default = None

# --- pipeline ----------------------------------------------------------------------------------

mock.reset()
seen = []


def stage(req):
    system = req.json['messages'][0]['content']
    said = req.json['messages'][-1]['content']
    seen.append((time.time(), 'editor' if 'Rewrite' in system else 'writer', len(req.json['messages'])))
    time.sleep(0.5)
    if 'Rewrite' in system:
        return oa_text('short(' + said + ')')
    return oa_text('long answer to ' + said)


mock.default = stage
t0 = time.time()
st, out, err = run('pipeline', stdin=b'Why is the sky blue?\n\n  Why is the sea salty?  \nlast line without an end')
took = time.time() - t0
check('pipeline: every line through both agents', (st, out, err) == (0, 'short(long answer to Why is the sky blue?)\nshort(long answer to Why is the sea salty?)\nshort(long answer to last line without an end)\n', ''), (st, out, err))
check('pipeline: every question stands alone', all(n == 2 for _, _, n in seen) and [w for _, w, _ in seen].count('writer') == 3, seen)
# one after the other, three questions through two agents take 3 seconds
check('pipeline: the two agents work at the same time', took < 2.6, took)
mock.default = None
st, out, err = run('pipeline', stdin=b'x\n', env=BASE)
check('pipeline: no model in the environment', st == 2 and 'names no model' in err, (st, err))

mock.close()
print(f'examples/agent: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
