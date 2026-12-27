#!/usr/bin/env python3
"""Check lib/cbor.al and the base64url of lib/base64.al (cbor_test.al):
the examples of RFC 8949, appendix A, that lib/cbor.al reads (no
indefinite lengths, no bignums of more than 63 bits); random items,
written by a second writer here, read back as trees; the same bytes cut
short, with bytes changed and with bytes behind them; heads that are not
right; keys of maps found once and not twice; the writer against this
one; and base64url both ways against Python's base64.

    cbor_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import base64, os, random, struct, subprocess, sys

cmd = sys.argv[1:]
fails = count = 0
rnd = random.Random(int(os.environ.get('CBOR_SEED', '8949')))
asks, want = [], []


def ask(line, answer):
    asks.append(line)
    want.append(answer)


def h(b):
    return b.hex() if b else '-'


# --- a second reader: the tree of the item at at, and where it ends ---

class Bad(Exception):
    pass


def head(s, at):
    if at >= len(s):
        raise Bad()
    b = s[at]
    major, info = b >> 5, b & 31
    p = at + 1
    if info >= 28:
        raise Bad()
    arg = info
    if info >= 24:
        n = 1 << (info - 24)
        if p + n > len(s):
            raise Bad()
        arg = int.from_bytes(s[p:p + n], 'big')
        if arg >= 1 << 63:
            raise Bad()
        p += n
        if major == 7 and info == 24 and arg < 32:
            raise Bad()
    return major, info, arg, p


def read(s, at, depth=32):
    """(tree, end) of the item at at."""
    if depth <= 0:
        raise Bad()
    major, info, arg, p = head(s, at)
    if major == 0:
        return f'u{arg}', p
    if major == 1:
        return f'n{-1 - arg}', p
    if major in (2, 3):
        if p + arg > len(s):
            raise Bad()
        return ('b' if major == 2 else 't') + s[p:p + arg].hex(), p + arg
    if major == 4:
        items = []
        for _ in range(arg):
            t, p = read(s, p, depth - 1)
            items.append(t)
        return 'a(' + ','.join(items) + ')', p
    if major == 5:
        pairs = []
        for _ in range(arg):
            k, p = read(s, p, depth - 1)
            v, p = read(s, p, depth - 1)
            pairs.append(k + ':' + v)
        return 'm(' + ','.join(pairs) + ')', p
    if major == 6:
        t, p = read(s, p, depth - 1)
        return f'g{arg}({t})', p
    if info >= 25:
        return f'f{arg}', p
    return f's{arg}', p


def tree(s):
    try:
        t, end = read(s, 0)
        return f'{t} +{len(s) - end}'
    except (Bad, RecursionError):
        return 'bad'


def value(s, key):
    """The tree of the value of key in the map at the start of s, or
    none (no map, no such key, the key twice)."""
    try:
        major, info, arg, p = head(s, 0)
        read(s, 0)
    except Bad:
        return 'none'
    if major != 5:
        return 'none'
    found = []
    for _ in range(arg):
        k, q = read(s, p)
        v, p = read(s, q)
        if k == key:
            found.append(v)
    return found[0] if len(found) == 1 else 'none'


# --- a second writer ---

def enc_head(major, n):
    m = major << 5
    if n < 24:
        return bytes([m | n])
    if n < 256:
        return bytes([m | 24, n])
    if n < 65536:
        return bytes([m | 25]) + n.to_bytes(2, 'big')
    if n < 1 << 32:
        return bytes([m | 26]) + n.to_bytes(4, 'big')
    return bytes([m | 27]) + n.to_bytes(8, 'big')


def enc_int(v):
    return enc_head(0, v) if v >= 0 else enc_head(1, -1 - v)


def gen(depth=0):
    """Random bytes of one item."""
    k = rnd.randrange(10 if depth < 4 else 6)
    if k == 0:
        return enc_int(rnd.choice([0, 1, 23, 24, 255, 256, 65535, 65536, (1 << 32) - 1, 1 << 32, (1 << 63) - 1,
                                   rnd.randrange(1 << rnd.choice([5, 8, 16, 32, 63]))]))
    if k == 1:
        return enc_int(-1 - rnd.randrange(1 << rnd.choice([3, 8, 16, 40, 63])))
    if k == 2:
        b = bytes(rnd.randrange(256) for _ in range(rnd.choice([0, 1, 5, 23, 24, 30, 300])))
        return enc_head(2, len(b)) + b
    if k == 3:
        b = ''.join(rnd.choice('abcxyz-_é') for _ in range(rnd.randrange(30))).encode()
        return enc_head(3, len(b)) + b
    if k == 4:
        return enc_head(7, rnd.choice([20, 21, 22, 23, 0, 19])) if rnd.random() < 0.7 else \
            bytes([0xf8, rnd.randrange(32, 256)])
    if k == 5:
        return rnd.choice([b'\xf9\x3c\x00', b'\xfa\x47\xc3\x50\x00', b'\xfb' + struct.pack('>d', 1.1)])
    if k in (6, 7):
        n = rnd.randrange(6)
        return enc_head(4, n) + b''.join(gen(depth + 1) for _ in range(n))
    if k == 8:
        n = rnd.randrange(6)
        return enc_head(5, n) + b''.join(gen(depth + 1) + gen(depth + 1) for _ in range(n))
    return enc_head(6, rnd.choice([0, 1, 24, 55799])) + gen(depth + 1)


# RFC 8949, appendix A, as far as lib/cbor.al reads it
for x in ['00', '01', '0a', '17', '1818', '1819', '1864', '1903e8', '1a000f4240', '1b000000e8d4a51000',
          '20', '29', '3863', '3903e7', 'f90000', 'f93c00', 'fa47c35000', 'fb3ff199999999999a', 'f4', 'f5',
          'f6', 'f7', 'f0', 'f8ff', 'c074323031332d30332d32315432303a30343a30305a', 'd74401020304',
          'd818456449455446', '40', '4401020304', '60', '6161', '6449455446', '62225c', '62c3bc', '63e6b0b4',
          '80', '83010203', '8301820203820405', '98190102030405060708090a0b0c0d0e0f101112131415161718181819',
          'a0', 'a201020304', 'a26161016162820203', '826161a161626163',
          'a56161614161626142616361436164614461656145']:
    s = bytes.fromhex(x)
    ask(f'read {x}', tree(s))
# what lib/cbor.al refuses: bignums above 63 bits, indefinite lengths,
# 28 to 30, simple values below 32 in two bytes, too deep
for x in ['1bffffffffffffffff', '3bffffffffffffffff', '1b8000000000000000', '5f42010243030405ff', '9fff',
          'bf61610161629f0203ffff', '1c', '3d', 'fe', 'f818', 'f800', '81' * 33 + '00', '81' * 31 + '00',
          '', '18', '1901', '5a00000010', '62c3', '8201', 'a1', 'a10102', 'c1']:
    s = bytes.fromhex(x)
    ask(f'read {h(s)}', tree(s))

# random items, whole, cut short, changed, with more behind
for i in range(400):
    s = gen()
    ask(f'read {h(s)}', tree(s))
    if len(s) > 1:
        cut = s[:rnd.randrange(len(s))]
        ask(f'read {h(cut)}', tree(cut))
        bad = bytearray(s)
        bad[rnd.randrange(len(s))] ^= 1 << rnd.randrange(8)
        ask(f'read {bytes(bad).hex()}', tree(bytes(bad)))
    more = s + gen()
    ask(f'read {more.hex()}', tree(more))

# keys of maps: integers and texts, once, twice, missing; and arrays
for i in range(150):
    keys = [enc_int(rnd.choice([1, 2, 3, -1, -2, -3, 300, -300])) for _ in range(rnd.randrange(6))]
    tkeys = [enc_head(3, len(w)) + w for w in (rnd.choice([b'fmt', b'alg', b'x5c', b'', b'sig']) for _ in range(3))]
    pairs = keys + tkeys
    rnd.shuffle(pairs)
    s = enc_head(5, len(pairs)) + b''.join(k + gen(2) for k in pairs)
    for k in (1, -1, 3, 300, 7):
        ask(f'int {s.hex()} {k}', value(s, f'u{k}' if k >= 0 else f'n{k}'))
    for w in (b'fmt', b'alg', b'', b'x5'):
        ask(f'text {s.hex()} {h(w)}', value(s, 't' + w.hex()))
    n = rnd.randrange(5)
    items = [gen(2) for _ in range(n)]
    a = enc_head(4, n) + b''.join(items)
    for j in range(-1, n + 1):
        ask(f'item {a.hex()} {j}', read(items[j], 0)[0] if 0 <= j < n else 'none')
ask('int 01 1', 'none')
ask('text 8101 666d74', 'none')
ask('item a0 0', 'none')

# the writer
for i in range(40):
    vs = [rnd.choice([0, 23, 24, 255, 256, 65535, 65536, (1 << 32) - 1, 1 << 32, (1 << 63) - 1])
          * rnd.choice([1, -1]) - rnd.randrange(2) for _ in range(5)]
    ask('put ' + ' '.join(map(str, vs)), b''.join(enc_int(v) for v in vs).hex())
for n in (0, 1, 23, 24, 255, 256, 70000):
    b = bytes(rnd.randrange(1, 128) for _ in range(n))
    ask(f'puts {h(b)}', (enc_head(2, n) + b + enc_head(3, n) + b + b'\xa1\x01' + enc_head(2, n) + b
                         + b'\x83\xf5\xf4\xf6').hex())

# base64url
for n in list(range(12)) + [32, 64, 100]:
    b = bytes(rnd.randrange(256) for _ in range(n))
    if n == 3:
        b = b'\xfb\xff\xbf'                      # + and / in base64
    u = base64.urlsafe_b64encode(b).decode().rstrip('=')
    ask(f'enc {h(b)}', f'{u} {base64.b64encode(b).decode()}')
    ask(f'dec {u or "."}', h(b))
    pad = base64.urlsafe_b64encode(b).decode()
    if pad != u:
        ask(f'dec {pad}', h(b))                  # = where base64 has it
for t in ['A', 'AAAAA', 'A+8', 'A/8', 'AP==8', 'AP=', 'AP===', 'AA=A', '!!', 'AP8Q=']:
    ask(f'dec {t}', 'bad')

got = subprocess.run(cmd, input='\n'.join(asks) + '\n', capture_output=True, text=True).stdout.split('\n')[:-1]
for i, w in enumerate(want):
    count += 1
    g = got[i] if i < len(got) else '(nothing)'
    if g != w:
        fails += 1
        if fails <= 10:
            print(f'FAIL cbor: {asks[i][:100]}\n  got  {g[:200]}\n  want {w[:200]}')
if fails:
    print(f'FAIL cbor: {fails} of {count} checks')
    sys.exit(1)
print(f'cbor: {count} checks passed')
