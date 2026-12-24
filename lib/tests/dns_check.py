#!/usr/bin/env python3
"""Check lib/dns.al against name servers here, in Python, on 127.0.0.1
and ::1 (UDP and TCP): A and AAAA records, TXT records (strings joined,
many, long ones over TCP), MX records (in order of preference, names
compressed, the null MX), PTR records of IPv4 and IPv6 addresses, the
three answers of a lookup of records told apart (records, none, no answer
now), CNAMEs (also in a loop),
NXDOMAIN, a server that fails and one that does not answer, answers that
do not fit in UDP (TC, then TCP), answers of another id or question,
names compressed with pointers (also pointers in a loop) and answers that
are broken; then, where the system has name servers, names of the world
against Python's getaddrinfo.

    dns_check.py PROGRAM PORT"""
import os, random, socket, struct, subprocess, sys, threading, time

prog, port = sys.argv[1], int(sys.argv[2])
fails = count = 0
rnd = random.Random(1035)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL dns: {name} {more}')


def enc_name(n):
    out = b''
    for label in n.rstrip('.').split('.'):
        out += bytes([len(label)]) + label.encode()
    return out + b'\0'


def dec_name(m, at):
    labels = []
    while m[at]:
        labels.append(m[at + 1:at + 1 + m[at]].decode())
        at += 1 + m[at]
    return '.'.join(labels), at + 1


ZONE = {
    'a.test': [('A', '192.0.2.1'), ('A', '192.0.2.2'), ('AAAA', '2001:db8::1')],
    'v4.test': [('A', '198.51.100.7')],
    'v6.test': [('AAAA', '2001:db8::6')],
    'alias.test': [('CNAME', 'chain.test')],
    'chain.test': [('CNAME', 'a.test')],
    'loop1.test': [('CNAME', 'loop2.test')],
    'loop2.test': [('CNAME', 'loop1.test')],
    'empty.test': [],
    'many.test': [('A', f'10.0.{i // 250}.{i % 250 + 1}') for i in range(300)],
    'MiXeD.Test': [('A', '192.0.2.9')],
    'txt.test': [('TXT', [b'v=spf1 ip4:192.0.2.0/24 -all']), ('TXT', [b'part one ', b'part two']), ('TXT', [b'']),
                 ('A', '192.0.2.5')],
    'bin.test': [('TXT', [bytes(range(256))[:255], bytes(range(1, 256))])],
    'txtalias.test': [('CNAME', 'txt.test')],
    'longtxt.test': [('TXT', [bytes([65 + i % 26]) * 250 for i in range(12)])],
    'manytxt.test': [('TXT', [f'record {i}'.encode()]) for i in range(20)],
    'mail.test': [('MX', (10, 'mx1.mail.test')), ('MX', (5, 'mx0.test')), ('MX', (10, 'mx2.test')), ('TXT', [b'x'])],
    'nullmx.test': [('MX', (0, '.'))],
    'bigmx.test': [('MX', (i * 7 % 13, f'mx{i}.bigmx.test')) for i in range(13)],
    '1.2.0.192.in-addr.arpa': [('PTR', 'a.test'), ('PTR', 'alias.test')],
    '1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa': [('PTR', 'v6.test')],
}
SPECIAL = {}  # name: what the server does


def rr(name, kind, value, ptr=None):
    t = {'A': 1, 'AAAA': 28, 'CNAME': 5, 'TXT': 16, 'MX': 15, 'PTR': 12}[kind]
    if kind == 'A':
        data = socket.inet_pton(socket.AF_INET, value)
    elif kind == 'AAAA':
        data = socket.inet_pton(socket.AF_INET6, value)
    elif kind == 'TXT':
        data = b''.join(bytes([len(x)]) + x for x in value)
    elif kind == 'MX':
        target = value[1]
        if ptr is not None and target.lower().endswith('.' + name.lower()):
            # the name of the exchanger with a pointer to the question
            data = struct.pack('>H', value[0]) + enc_name(target[:-len(name) - 1])[:-1] + struct.pack('>H', 0xc000 | ptr)
        else:
            data = struct.pack('>H', value[0]) + (b'\0' if target == '.' else enc_name(target))
    else:
        data = enc_name(value)
    owner = struct.pack('>H', 0xc000 | ptr) if ptr is not None else enc_name(name)
    return owner + struct.pack('>HHIH', t, 1, 300, len(data)) + data


def answer(q, tcp, who):
    qid, flags, qd = struct.unpack('>HHH', q[:6])
    name, at = dec_name(q, 12)
    qtype = struct.unpack('>H', q[at:at + 2])[0]
    question = q[12:at + 4]
    special = SPECIAL.get(name.lower())
    head = lambda rcode, an, tc=0: struct.pack('>HHHHHH', qid, 0x8180 | (0x200 if tc else 0) | rcode, 1, an, 0, 0)
    if special == 'servfail' and who == 'v4':
        return head(2, 0) + question
    if special == 'silent':
        return None
    if special == 'otherid':
        # an answer of another id, then the right one
        return [struct.pack('>H', qid ^ 1) + head(0, 1)[2:] + question + rr(name, 'A', '203.0.113.66', 12),
                head(0, 1) + question + rr(name, 'A', '203.0.113.1', 12)]
    if special == 'otherq':
        return head(0, 0)[:4] + struct.pack('>HHHH', 1, 0, 0, 0) + enc_name('other.test') + struct.pack('>HH', qtype, 1)
    if special == 'ptrloop':
        return head(0, 1) + question + struct.pack('>H', 0xc000 | (12 + len(question) + 0)) + b'\0' * 10
    if special == 'garbage':
        return head(0, 3) + question + bytes(rnd.randrange(256) for _ in range(rnd.randrange(0, 60)))
    lower = {k.lower(): v for k, v in ZONE.items()}
    if name.lower() not in lower:
        return head(3, 0) + question
    recs, n, cur, seen = b'', 0, name, 0
    while seen < 20:
        seen += 1
        entries = lower.get(cur.lower(), [])
        cn = [v for k, v in entries if k == 'CNAME']
        if cn:
            recs += rr(cur, 'CNAME', cn[0], 12 if cur == name else None)
            n += 1
            cur = cn[0]
            continue
        for k, v in entries:
            if {'A': 1, 'AAAA': 28, 'TXT': 16, 'MX': 15, 'PTR': 12}.get(k) == qtype:
                recs += rr(cur, k, v, 12 if cur == name else None)
                n += 1
        break
    msg = head(0, n) + question + recs
    if len(msg) > 512 and not tcp:
        return head(0, 0, tc=1) + question
    return msg


def udp_server(addr, family, who):
    s = socket.socket(family, socket.SOCK_DGRAM)
    s.bind((addr, port))
    def loop():
        while True:
            q, peer = s.recvfrom(4096)
            a = answer(q, False, who)
            for one in (a if isinstance(a, list) else [a] if a else []):
                s.sendto(one, peer)
    threading.Thread(target=loop, daemon=True).start()


def tcp_server(addr, family, who):
    s = socket.socket(family, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((addr, port))
    s.listen(16)
    def serve(c):
        with c:
            n = struct.unpack('>H', c.recv(2, socket.MSG_WAITALL))[0]
            q = c.recv(n, socket.MSG_WAITALL)
            a = answer(q, True, who)
            if isinstance(a, list):
                a = a[-1]
            if a:
                c.sendall(struct.pack('>H', len(a)) + a)
    def loop():
        while True:
            c, _ = s.accept()
            threading.Thread(target=serve, args=(c,), daemon=True).start()
    threading.Thread(target=loop, daemon=True).start()


udp_server('127.0.0.1', socket.AF_INET, 'v4')
tcp_server('127.0.0.1', socket.AF_INET, 'v4')
have6 = True
try:
    udp_server('::1', socket.AF_INET6, 'v6')
    tcp_server('::1', socket.AF_INET6, 'v6')
except OSError:
    have6 = False

SPECIAL.update({'fail.test': 'servfail', 'silent.test': 'silent', 'spoof.test': 'otherid',
                'question.test': 'otherq', 'ptrloop.test': 'ptrloop', 'garbage.test': 'garbage'})
ZONE['fail.test'] = [('A', '192.0.2.77')]
ZONE['spoof.test'] = [('A', '203.0.113.1')]

conf = f'nameserver 127.0.0.1|port {port}|options timeout:1 attempts:1'
conf2 = f'nameserver 127.0.0.1|nameserver ::1|port {port}|options timeout:1 attempts:1'
asks, want, names = [], [], []


def ask(line, answer, name):
    asks.append(line)
    want.append(answer)
    names.append(name)


ask(f'conf {conf}', '1', 'one server')
ask('lookup 0 a.test', '3 192.0.2.1 192.0.2.2 2001:db8::1', 'A and AAAA')
ask('lookup 4 a.test', '2 192.0.2.1 192.0.2.2', 'A only')
ask('lookup 6 a.test', '1 2001:db8::1', 'AAAA only')
ask('lookup 0 A.TEST.', '3 192.0.2.1 192.0.2.2 2001:db8::1', 'any case, a dot at the end')
ask('lookup 0 v4.test', '1 198.51.100.7', 'only an A record')
ask('lookup 0 v6.test', '1 2001:db8::6', 'only an AAAA record')
ask('lookup 0 alias.test', '3 192.0.2.1 192.0.2.2 2001:db8::1', 'two CNAMEs')
ask('lookup 0 loop1.test', '0', 'CNAMEs in a loop')
ask('lookup 0 empty.test', '0', 'a name without addresses')
ask('lookup 0 nothing.test', '-1', 'no such name')
ask('lookup 4 many.test', '16 ' + ' '.join(f'10.0.{i // 250}.{i % 250 + 1}' for i in range(16)), 'a long answer over TCP')
ask('lookup 0 mixed.test', '1 192.0.2.9', 'the case of the server')
ask('lookup 0 spoof.test', '1 203.0.113.1', 'an answer of another id first')
ask('lookup 0 question.test', '-2', 'an answer to another question')
ask('lookup 0 silent.test', '-2', 'a server that does not answer')
ask('lookup 0 ptrloop.test', '-2', 'a name of pointers in a loop')
ask('lookup 0 garbage.test', '-2', 'records that are broken')
ask('lookup 0 fail.test', '-2', 'SERVFAIL')
ask('lookup 0 192.0.2.200', '1 192.0.2.200', 'an address needs no server')
ask('lookup 0 ::ffff:1.2.3.4', '1 1.2.3.4', 'an IPv6 address needs no server')
ask('lookup 0 bad..name', '-3', 'an empty label')
ask(f'lookup 0 {"x" * 64}.test', '-3', 'a label of 64 bytes')
ask(f'lookup 0 {".".join(["abcdefghi"] * 26)}', '-3', 'a name of more than 253 bytes')
if have6:
    ask(f'conf {conf2}', '2', 'two servers')
    ask('lookup 0 fail.test', '1 192.0.2.77', 'SERVFAIL from the first, an answer from the second')
    ask('lookup 0 a.test', '3 192.0.2.1 192.0.2.2 2001:db8::1', 'over IPv6 as well')
ask(f'conf nameserver 127.0.0.1|port {port + 1}|options timeout:1 attempts:2', '1', 'a port where nobody is')
ask('lookup 0 a.test', '-2', 'no server there')
ask('conf # nothing|; nothing', '1', 'no nameserver line: 127.0.0.1')
ask('servers', '127.0.0.1 2000 2 53', 'the defaults')

# TXT, MX and PTR
h = lambda b: b.hex() if b else '-'
ask(f'conf {conf}', '1', 'one server again')
ask('txt 8 txt.test', '3 3 ' + ' '.join(h(x) for x in [b'v=spf1 ip4:192.0.2.0/24 -all', b'part one part two', b'']), 'TXT: strings joined, an empty one')
ask('txt 8 TXT.Test.', '3 3 ' + ' '.join(h(x) for x in [b'v=spf1 ip4:192.0.2.0/24 -all', b'part one part two', b'']), 'TXT in any case')
ask('txt 8 txtalias.test', '3 3 ' + ' '.join(h(x) for x in [b'v=spf1 ip4:192.0.2.0/24 -all', b'part one part two', b'']), 'TXT behind a CNAME')
ask('txt 2 bin.test', '1 1 ' + (bytes(range(255)) + bytes(range(1, 256))).hex(), 'TXT of every byte')
ask('txt 2 longtxt.test', '1 1 ' + b''.join(bytes([65 + i % 26]) * 250 for i in range(12)).hex(), 'TXT of 3000 bytes, over TCP')
ask('txt 4 manytxt.test', '4 20 ' + ' '.join(f'record {i}'.encode().hex() for i in range(4)), 'more TXT records than places')
ask('txt 8 v4.test', '0 0', 'TXT: none on a name that exists')
ask('txt 8 nothing.test', '-1 0', 'TXT: no such name')
ask('txt 8 fail.test', '-2 0', 'TXT: the server failed')
ask('txt 8 silent.test', '-2 0', 'TXT: no answer')
ask('txt 8 bad..name', '-3 0', 'TXT: not a name')
ask('mx 8 mail.test', '3 3 5:mx0.test 10:mx1.mail.test 10:mx2.test', 'MX in order of preference, a name compressed')
ask('mx 8 nullmx.test', '1 1 0:', 'the null MX')
ask('mx 4 bigmx.test', '4 13 ' + ' '.join(f'{p}:mx{i}.bigmx.test' for p, i in sorted((i * 7 % 13, i) for i in range(4))), 'MX: the first four of the answer, in order')
ask('mx 16 bigmx.test', '13 13 ' + ' '.join(f'{p}:mx{i}.bigmx.test' for p, i in sorted((i * 7 % 13, i) for i in range(13))), 'MX: all thirteen')
ask('mx 8 txt.test', '0 0', 'MX: none')
ask('mx 8 nothing.test', '-1 0', 'MX: no such name')
ask('ptr 192.0.2.1', '2 a.test alias.test', 'PTR of an IPv4 address')
ask('ptr 2001:db8::1', '1 v6.test', 'PTR of an IPv6 address')
ask('ptr 192.0.2.99', '-1', 'PTR: no such name')
ask('conf nameserver 192.0.2.53|nameserver 2001:db8::53|nameserver 10.0.0.1|nameserver 10.0.0.2|options timeout:3 attempts:4', '3', 'three servers at most')
ask('servers', '192.0.2.53 2001:db8::53 10.0.0.1 3000 4 53', 'servers and options')

start = time.time()
p = subprocess.run([prog], input='\n'.join(asks) + '\n', capture_output=True, text=True, timeout=120)
out = p.stdout.split('\n')[:-1]
check('the program ends well', p.returncode == 0, str(p.returncode) + p.stderr[-300:])
check('as many answers', len(out) == len(want), f'{len(out)} {len(want)}')
for a, w, name in zip(out, want, names):
    check(name, a == w, f'{a!r}, not {w!r}')

# the world, when the system has name servers that answer
out = subprocess.run([prog], input='system\nlookup 4 example.com\nlookup 0 localhost.invalid\ntxt 32 gmail.com\nmx 16 gmail.com\n', capture_output=True, text=True, timeout=60).stdout.split('\n')
if len(out) >= 3 and out[1].split(' ')[0].isdigit() and int(out[1].split(' ')[0]) > 0:
    try:
        mine = sorted(out[1].split(' ')[1:])
        theirs = sorted(set(a[4][0] for a in socket.getaddrinfo('example.com', None, socket.AF_INET)))
        check('example.com as getaddrinfo has it', set(mine) & set(theirs) != set(), f'{mine} {theirs}')
    except OSError:
        pass
    check('a name that is not', out[2] == '-1', repr(out[2]))
    txt = out[3].split(' ')
    check('the TXT records of gmail.com have SPF', len(txt) > 2 and int(txt[0]) > 0
          and any(bytes.fromhex(t).startswith(b'v=spf1 ') for t in txt[2:] if t != '-'), repr(out[3]))
    mx = out[4].split(' ')
    check('the MX records of gmail.com', len(mx) > 2 and int(mx[0]) > 0
          and all(m.split(':')[1].endswith('google.com') for m in mx[2:]), repr(out[4]))
else:
    print('dns: the name servers of the system do not answer, the names of the world left out')

if fails:
    print(f'{fails} of {count} checks of lib/dns.al failed')
    sys.exit(1)
print(f'dns: {count} checks passed')
