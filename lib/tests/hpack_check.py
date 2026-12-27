#!/usr/bin/env python3
"""Check lib/hpack.al: blocks that Go's encoder of HPACK made
(hpack_vectors.jsonl: a dynamic table, Huffman's code, changes of the
size of the table, fields never indexed) decode to their fields; blocks
that are not right (indexes out of range, codes that do not end as RFC
7541 says, upper case names, a size above the limit) are errors; and
what the encoder writes decodes to the same fields, here and, where the
go command is, with Go's decoder (tmp copy of golang.org/x/net/http2/hpack
of GOROOT).

    hpack_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import json, os, random, shutil, subprocess, sys

cmd = sys.argv[1:]
here = os.path.dirname(os.path.abspath(__file__))
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL hpack: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[:-1]


# Go's blocks
asks, want = [], []
for line in open(os.path.join(here, 'hpack_vectors.jsonl')):
    v = json.loads(line)
    if v['op'] == 'new':
        asks.append(f'new {v["limit"]}')
        want.append('ok')
    else:
        asks.append(f'decode {v["block"] or "-"}')
        want.append(' | '.join(f'{n}: {val}' for n, val, s in v['fields']))
out = run(asks)
check('as many answers', len(out) == len(want), f'{len(out)} {len(want)}')
for i, (a, w) in enumerate(zip(out, want)):
    check(f'a block of Go {i}', a == w, f'{a[:80]!r} {w[:80]!r}')

# blocks that are not right
bad = {
    'index 0': '80', 'index 62 of an empty table': 'be', 'index 200': 'ff4900',
    'an integer cut short': 'ff', 'an integer too long': 'ff8080808080808001',
    'a string cut short': '40 05 61 62'.replace(' ', ''),
    'Huffman: padding of 8 bits': '00 01 61 82 1f ff'.replace(' ', ''),
    'Huffman: padding not all 1': '40 81 61 81 1e'.replace(' ', ''),
    'Huffman: EOS': '40 81 61 84 ff ff ff ff'.replace(' ', ''),
    'a size update after a field': '82 3f e1 1f'.replace(' ', ''),
    'a size above the limit': '3f e1 3f'.replace(' ', ''),
    'a name in upper case': '00 01 41 01 62'.replace(' ', ''),
    'an empty name': '00 00 01 62'.replace(' ', ''),
    'a value with CR': '00 01 61 01 0d'.replace(' ', ''),
    'a value with a zero byte': '00 01 61 02 62 00'.replace(' ', ''),
}
asks = []
for name, block in bad.items():
    asks += ['new 4096', f'decode {block}']
out = run(asks)
for i, name in enumerate(bad):
    check(f'refused: {name}', len(out) > 2 * i + 1 and out[2 * i + 1] == 'error', str(out[2 * i + 1:2 * i + 2]))
# what is right: the static table, a literal with indexing then its index
out = run(['new 4096', 'decode 828684', 'decode 400a637573746f6d2d6b65790d637573746f6d2d686561646572be',
           'new 4096', 'decode 3f61', 'new 100', 'decode 3f45', 'decode 3f46'])
check('the static table', out[1] == ':method: GET | :scheme: http | :path: /', out[1])
check('a literal added to the table, then its index', out[2] == 'custom-key: custom-header | custom-key: custom-header', out[2])
check('a size of 0 for the table', out[4] == '', repr(out[4]))
check('the largest size', out[6] == '', repr(out[6]))
check('one above it', out[7] == 'error', out[7])

# the encoder: random fields back through the decoder here, and Go's
rnd = random.Random(7541)
cases = []
names = [b':method', b':path', b':scheme', b':authority', b'content-type', b'authorization', b'apns-topic',
         b'apns-push-type', b'x-a', b'user-agent', b'content-length']
for i in range(60):
    fields = []
    for _ in range(rnd.randrange(1, 9)):
        name = rnd.choice(names)
        value = rnd.choice([b'GET', b'POST', b'/', b'https', b'', bytes(rnd.randrange(32, 127) for _ in range(rnd.randrange(0, 400)))])
        value = value.strip()
        fields.append((name, value, rnd.randrange(2)))
    cases.append(fields)
asks = ['encode %d %s' % (len(f), ' '.join(f'{h(n)} {h(v)} {s}' for n, v, s in f)) for f in cases]
blocks = run(asks)
check('as many blocks', len(blocks) == len(cases))
out = run(['new 4096'] + [f'decode {b}' for b in blocks])
for i, f in enumerate(cases):
    w = ' | '.join(f'{n.decode()}: {v.decode()}' for n, v, s in f)
    check(f'encoded and decoded here {i}', out[1 + i] == w, f'{out[1 + i][:80]!r} {w[:80]!r}')
go = shutil.which('go')
gohp = os.environ.get('HPACK_GO')   # a folder with main.go and the copy of hpack, as tmp/h2/gohp
if go and gohp and os.path.isdir(gohp):
    p = subprocess.run([go, 'run', '.', 'decode'], cwd=gohp, input='\n'.join(blocks) + '\n', capture_output=True, text=True)
    gout = p.stdout.split('\n')[:-1]
    for i, f in enumerate(cases):
        w = ' | '.join(f'{n.decode()}: {v.decode()}' + ('!' if s else '') for n, v, s in f)
        check(f'encoded here, decoded by Go {i}', i < len(gout) and gout[i] == w, f'{gout[i][:80] if i < len(gout) else ""!r} {w[:80]!r}')
else:
    print('hpack: Go\'s decoder left out (set HPACK_GO to the folder of the program of Go)')

# a block that names one long field of the table again and again: one byte
# of block for 4,000 bytes of field.  More than a megabyte of fields from
# one block is refused (HPACK_MOST): a server could make a few kilobytes of
# block into gigabytes in the memory of a client.
long_field = bytes([0x40, 0x01, 0x61, 0x7f, 0xa1, 0x1e]) + b'x' * 4000      # a: xxx..., added to the table
out = run(['new 4096', 'decode ' + (long_field + bytes([0xbe]) * 200).hex(), 'new 4096', 'decode ' + (long_field + bytes([0xbe]) * 300).hex()])
check('a field of the table 200 times: 800,000 bytes of fields', len(out) == 4 and out[1].count('a: ') == 201, f'{[len(x) for x in out]}')
check('300 times, more than a megabyte: refused', len(out) == 4 and out[3] == 'error', f'{[len(x) for x in out]}')

if fails:
    print(f'{fails} of {count} checks of lib/hpack.al failed')
    sys.exit(1)
print(f'hpack: {count} checks passed')
