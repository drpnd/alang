#!/usr/bin/env python3
"""Check lib/json.al against Python's json module.

    python3 lib/tests/json_check.py PROGRAM WORKDIR

PROGRAM is lib/tests/json_test.al built for this machine.  The script
writes JSON texts (valid and not) into WORKDIR/cases, runs PROGRAM on
them and checks every line: a text Python reads must come back as the
same value, a text Python refuses must be an error, and the first number
of a text must be its float.
"""
import json, random, re, subprocess, sys

def no_constants(name):
    raise ValueError(name)

def lone_to_fffd(v):
    """A \\uD800 to \\uDFFF that is not a pair: U+FFFD, as lib/json.al reads it."""
    if isinstance(v, str):
        return ''.join('\ufffd' if 0xd800 <= ord(c) <= 0xdfff else c for c in v)
    if isinstance(v, list):
        return [lone_to_fffd(e) for e in v]
    if isinstance(v, dict):
        return {lone_to_fffd(k): lone_to_fffd(e) for k, e in v.items()}
    return v

def py_load(t):
    try:
        return True, lone_to_fffd(json.loads(t, parse_constant=no_constants))
    except Exception:
        return False, None

def rand_str(rng):
    pool = ['a', 'Z', ' ', '\\"', '\\\\', '\\/', '\\n', '\\t', '\\b', '\\f', '\\r',
            '\\u00e9', '\\u4e2d', '\\ud83d\\ude00', 'é', '日本', '😀', '\\u0000', "'"]
    return '"' + ''.join(rng.choice(pool) for _ in range(rng.randint(0, 8))) + '"'

def rand_num(rng):
    forms = ['0', '-0', '1', '-17', '3.25', '0.5', '1e3', '2.5E-2', '-1.5e+2',
             '123456789', '9007199254740993', '0.000001', '1.7976931348623157e308',
             '12345678901234567890123', '0.1', '2.0']
    return rng.choice(forms)

def rand_value(rng, depth):
    k = rng.randint(0, 9 if depth < 5 else 4)
    if k == 0: return 'null'
    if k == 1: return 'true'
    if k == 2: return 'false'
    if k in (3, 4): return rand_num(rng)
    if k in (5, 6) or depth >= 5: return rand_str(rng)
    ws = lambda: rng.choice(['', ' ', '\n ', '\t'])
    if k in (7, 8):
        items = [rand_value(rng, depth + 1) for _ in range(rng.randint(0, 4))]
        return '[' + ws() + (',' + ws()).join(items) + ws() + ']'
    members = [rand_str(rng) + ws() + ':' + ws() + rand_value(rng, depth + 1)
               for _ in range(rng.randint(0, 4))]
    return '{' + ws() + (',' + ws()).join(members) + ws() + '}'

FIXED_GOOD = [
    '{"model":"x","messages":[{"role":"user","content":"Hi"}],"stream":true}',
    ' [1, 2 ,3] ', '"\\ud83d\\ude00"', '{"a":1,"a":2}', '[[[[[[]]]]]]', '{}', '[]',
    '{"content":[{"type":"text","text":"x"}],"temperature":0.7,"top_p":1}',
]
FIXED_BAD = [
    '', ' ', '[1,]', '{"a":1,}', '{"a" 1}', '[1 2]', '01', '1.', '.5', '-', '1e',
    'tru', 'nul', '"abc', '"a\\x"', '"a\\u12"', '"tab\tin"', '[', ']', '{"a":}',
    'NaN', 'Infinity', '[1] x', '{1:2}', '"\\u00"', '+1', '1.e5',
    '[' * 70 + ']' * 70,
]

def main():
    prog, work = sys.argv[1], sys.argv[2]
    rng = random.Random(1234)
    cases = FIXED_GOOD + FIXED_BAD + [rand_value(rng, 0) for _ in range(400)]
    # cut texts and changed bytes: mostly not JSON
    for _ in range(150):
        t = rng.choice(cases[:len(FIXED_GOOD)] + cases[-400:])
        if len(t) > 1 and rng.random() < 0.5:
            t = t[:rng.randint(0, len(t) - 1)]
        elif len(t) > 0:
            i = rng.randint(0, len(t) - 1)
            t = t[:i] + rng.choice(',:[]{}"\\ x1') + t[i + 1:]
        cases.append(t)
    with open(work + '/cases', 'wb') as f:
        f.write(b'\0'.join(c.encode() for c in cases))
    out = subprocess.run([prog, work + '/cases'], capture_output=True, check=True).stdout
    lines = out.decode('utf-8', 'replace').split('\n')
    bad = 0
    li = 0
    for t in cases:
        line = lines[li]; li += 1
        ok, v = py_load(t)
        deep = t.count('[') + t.count('{') > 64 and ok
        if line.startswith('error'):
            if ok and not deep:
                bad += 1; print('FAIL refused:', repr(t), line)
            # json_where: a place in the text
            if line.startswith('error -1'):
                at = line.split(' at ')
                if len(at) != 2 or not 0 <= int(at[1]) <= len(t.encode()):
                    bad += 1; print('FAIL where:', repr(t), line)
            continue
        info = lines[li]; li += 1
        if not ok:
            bad += 1; print('FAIL accepted:', repr(t), line); continue
        got = json.loads(line)
        if got != v:
            bad += 1; print('FAIL value:', repr(t), '->', line); continue
        words = info.split()
        if 'num' in words:
            x = int(words[words.index('num') + 1])
            # the first number in text order
            m = re.search(r'(?<![\w."\\])-?\d+(\.\d+)?([eE][+-]?\d+)?', strip_strings(t))
            if m:
                want = float(m.group(0)) * 1e6
                if abs(want) < 9e18 and abs(x - int(want)) > max(2, abs(want) * 1e-12):
                    bad += 1; print('FAIL number:', repr(t), m.group(0), x)
    print('json: %d texts, %d failures' % (len(cases), bad))
    sys.exit(1 if bad else 0)

def strip_strings(t):
    out = []
    i = 0
    while i < len(t):
        c = t[i]
        if c == '"':
            j = i + 1
            while j < len(t) and t[j] != '"':
                j += 2 if t[j] == '\\' else 1
            out.append('""'); i = j + 1
        else:
            out.append(c); i += 1
    return ''.join(out)

main()
