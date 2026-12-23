#!/usr/bin/env python3
"""Check lib/sse.al (lib/tests/sse_test.al): streams of server-sent events
made here at random (line ends of all three kinds, comments, fields with
and without a space or a value, ids, retry times, a byte order mark,
events without data, a stream that ends in the middle of an event), fed
1, 2, 3, 7 and 4096 bytes at a time, against a reader written here after
the text of HTML; and what sse_put writes, read back by that reader.

    sse_check.py SSE_TEST
"""
import random, subprocess, sys

prog = sys.argv[1]
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL sse: {name} {more}')


def read(stream):
    """The events of a stream, as HTML says: [(name, data)], the last id, retry."""
    if stream.startswith(b'\xef\xbb\xbf'):
        stream = stream[3:]
    events, name, data, has, last_id, retry = [], b'', [], False, b'', -1
    lines = []
    line = b''
    i = 0
    while i < len(stream):
        c = stream[i:i + 1]
        if c == b'\r':
            lines.append(line)
            line = b''
            if stream[i + 1:i + 2] == b'\n':
                i += 1
        elif c == b'\n':
            lines.append(line)
            line = b''
        else:
            line += c
        i += 1
    for line in lines:                       # what is behind the last line end is no line
        if line == b'':
            if has:
                events.append((name or b'message', b'\n'.join(data)))
            name, data, has = b'', [], False
            continue
        if line.startswith(b':'):
            continue
        field, _, value = line.partition(b':')
        if value.startswith(b' '):
            value = value[1:]
        if field == b'data':
            data.append(value)
            has = True
        elif field == b'event':
            name = value
        elif field == b'id':
            if b'\0' not in value:
                last_id = value
        elif field == b'retry':
            if value.isdigit() and len(value) < 12:
                retry = int(value)
    return events, last_id, retry


def run(args, data):
    return subprocess.run([prog] + args, input=data, capture_output=True, timeout=60).stdout


def expected(stream):
    events, last_id, retry = read(stream)
    out = b''
    for name, data in events:
        out += b'event ' + name + b' %d\n' % len(data) + data + b'\n'
    return out + b'id ' + last_id + b'\nretry %d\n' % retry


rnd = random.Random(20261224)
WORDS = [b'hello', b'{"a": 1}', b'', b' two spaces', b'caf\xc3\xa9', b'x' * 300, b'a:b:c', b'[DONE]', b'\xe6\x97\xa5\xe6\x9c\xac']


def line(rnd):
    k = rnd.randrange(12)
    w = rnd.choice(WORDS)
    if k < 5:
        return b'data:' + rnd.choice([b' ', b'', b'  ']) + w
    if k == 5:
        return b'event: ' + rnd.choice([b'delta', b'message_stop', b'', b'ping'])
    if k == 6:
        return b': ' + w
    if k == 7:
        return b'id: ' + rnd.choice([b'7', b'abc', b''])
    if k == 8:
        return b'retry: ' + rnd.choice([b'300', b'12x', b'', b'5000'])
    if k == 9:
        return rnd.choice([b'data', b'event', b'unknown: field', b'nocolon'])
    return b''


for n in range(120):
    stream = b'\xef\xbb\xbf' if n % 17 == 3 else b''
    end = [b'\n', b'\r\n', b'\r'][n % 3] if n % 4 else None
    for _ in range(rnd.randrange(1, 40)):
        stream += line(rnd) + (end or rnd.choice([b'\n', b'\r\n', b'\r']))
    if n % 5 == 0:
        stream += b'data: the stream ends here'          # no line end: no event
    want = expected(stream)
    for step in (1, 2, 3, 7, 4096):
        got = run(['read', str(step)], stream)
        check(f'stream {n} in pieces of {step}', got == want, (stream, got, want))

# what sse_put writes is what the reader reads
for n in range(60):
    events = [(rnd.choice([b'', b'delta', b'done']), rnd.choice(WORDS + [b'line one\nline two', b'ends with a line feed\n', b'cr\r\nlf', b'\n\n'])) for _ in range(rnd.randrange(1, 8))]
    text = b''.join(name + b'\n%d\n' % len(data) + data for name, data in events)
    stream = run(['write'], text)
    got, _, _ = read(stream)
    want = [(name or b'message', data.replace(b'\r\n', b'\n')) for name, data in events]
    check(f'events written {n}', got == want, (stream, got, want))

print(f'sse: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
