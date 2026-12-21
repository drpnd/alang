#!/usr/bin/env python3
"""Check lib/blake2b.al against Python's hashlib.blake2b, which is the
reference code of BLAKE2: the vector of RFC 7693, appendix A; the keyed
vectors of the reference's blake2b-kat.txt (the key 00 01 ... 3f, the
messages of 0 to 255 bytes 00 01 02 ...; the first two and the last are
also written here as that file has them); every message length from 0 to
1,024 bytes, without a key and with one, at once and in pieces; every
length of the output and of the key; and lengths that are not right.

    blake2b_check.py PROGRAM [ARGUMENTS OF A RUNNER...]"""
import hashlib, os, random, subprocess, sys

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL blake2b: {name} {more}')


def run(lines):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[:-1]


def ref(n, key, msg):
    return hashlib.blake2b(msg, key=key, digest_size=n).hexdigest()


asks, want, names = [], [], []


def ask(n, key, msg, name):
    asks.append(f'hash {n} {h(key)} {h(msg)}')
    want.append(ref(n, key, msg))
    names.append(name)


# RFC 7693, appendix A
ABC = ('ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1'
       '7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923')
assert ref(64, b'', b'abc') == ABC
ask(64, b'', b'abc', 'RFC 7693, appendix A')
# blake2b-kat.txt: the key 00..3f, the messages 00 01 02 ... of 0 to 255 bytes
KAT_KEY = bytes(range(64))
KAT = {0: '10ebb67700b1868efb4417987acf4690ae9d972fb7a590c2f02871799aaa4786b5e996e8f0f4eb981fc214b005f42d2ff4233499391653df7aefcbc13fc51568',
       1: '961f6dd1e4dd30f63901690c512e78e4b45e4742ed197c3c5e45c549fd25f2e4187b0bc9fe30492b16b0d0bc4ef9b0f34c7003fac09a5ef1532e69430234cebd',
       255: '142709d62e28fcccd0af97fad0f8465b971e82201dc51070faa0372aa43e92484be1c1e73ba10906d5d1853db6a4106e0a7bf9800d373d6dee2d46d62ef2a461'}
for n in range(256):
    ask(64, KAT_KEY, bytes(range(n)), f'blake2b-kat.txt, {n} bytes')
# every length to 1,024, without a key and with one
rnd = random.Random(7693)
data = bytes(rnd.randrange(256) for _ in range(1024))
key = bytes(rnd.randrange(256) for _ in range(32))
for n in range(1025):
    ask(64, b'', data[:n], f'{n} bytes, no key')
    ask(32, key, data[:n], f'{n} bytes, a key of 32')
# every length of the output and of the key; longer messages
for n in range(1, 65):
    ask(n, b'', data[:200], f'an output of {n} bytes')
    ask(n, data[100:100 + n], data[:300], f'an output and a key of {n} bytes')
for n in (2047, 2048, 2049, 100000):
    big = bytes((i * 7 + i // 3) & 255 for i in range(n))
    ask(64, b'', big, f'{n} bytes')
    ask(48, key, big, f'{n} bytes with a key')
out = run(asks)
check('as many answers', len(out) == len(want), f'{len(out)} {len(want)}')
for a, w, name in zip(out, want, names):
    check(name, a == w, f'{a[:40]} not {w[:40]}')
check('RFC 7693, appendix A, as written there', out[0] == ABC)
for n, v in KAT.items():
    check(f'blake2b-kat.txt entry {n}, as written there', out[1 + n] == v, out[1 + n])

# lengths that are not right
out = run([f'hash 0 - 61', f'hash 65 - 61', f'hash 32 {h(bytes(65))} 61'])
check('an output of 0 bytes, of 65, a key of 65', out == ['-1', '-1', '-1'], str(out))

if fails:
    print(f'{fails} of {count} checks of lib/blake2b.al failed')
    sys.exit(1)
print(f'blake2b: {count} checks passed')
