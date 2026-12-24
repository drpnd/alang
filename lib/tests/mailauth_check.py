#!/usr/bin/env python3
"""Check the checks of a mail's sender: lib/base64.al against Python's
base64, lib/mail.al (fields and addresses), lib/dkim.al against messages
that a second implementation of DKIM signs here (RFC 6376 written out in
Python, RSA by the openssl command, Ed25519 by ed25519_ref.py), lib/spf.al
against records of every mechanism, modifier, macro and limit of RFC 7208
(the macros against the examples of its section 7.4), lib/dmarc.al
(records, alignment, organizational domains of a list of public
suffixes) and the field Authentication-Results of lib/mailauth.al, with
name servers in Python on 127.0.0.1; then messages damaged at random,
which must give a result and no crash.

    mailauth_check.py PROGRAM PORT"""
import base64, hashlib, os, random, re, shutil, socket, struct, subprocess, sys, tempfile, threading

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ed25519_ref

prog, port = sys.argv[1], int(sys.argv[2])
fails = count = 0
rnd = random.Random(7208)
work = tempfile.mkdtemp()
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL mailauth: {name} {more}')


# === Name servers ===

ZONE = {}
SPECIAL = {}


def add(name, kind, value):
    ZONE.setdefault(name.lower(), []).append((kind, value))


def enc_name(n):
    out = b''
    for label in n.rstrip('.').split('.'):
        if label:
            out += bytes([len(label)]) + label.encode()
    return out + b'\0'


def dec_name(m, at):
    labels = []
    while m[at]:
        labels.append(m[at + 1:at + 1 + m[at]].decode('latin-1'))
        at += 1 + m[at]
    return '.'.join(labels), at + 1


TYPES = {'A': 1, 'AAAA': 28, 'CNAME': 5, 'TXT': 16, 'MX': 15, 'PTR': 12}


def rr(name, kind, value):
    if kind == 'A':
        data = socket.inet_pton(socket.AF_INET, value)
    elif kind == 'AAAA':
        data = socket.inet_pton(socket.AF_INET6, value)
    elif kind == 'TXT':
        parts = value if isinstance(value, list) else [value[i:i + 255] for i in range(0, len(value), 255)] or [b'']
        data = b''.join(bytes([len(x)]) + x for x in parts)
    elif kind == 'MX':
        data = struct.pack('>H', value[0]) + enc_name(value[1])
    else:
        data = enc_name(value)
    return enc_name(name) + struct.pack('>HHIH', TYPES[kind], 1, 300, len(data)) + data


def answer(q, tcp):
    qid = struct.unpack('>H', q[:2])[0]
    name, at = dec_name(q, 12)
    qtype = struct.unpack('>H', q[at:at + 2])[0]
    question = q[12:at + 4]
    head = lambda rcode, an, tc=0: struct.pack('>HHHHHH', qid, 0x8180 | (0x200 if tc else 0) | rcode, 1, an, 0, 0)
    special = SPECIAL.get(name.lower())
    if special == 'servfail':
        return head(2, 0) + question
    if special == 'silent':
        return None
    if name.lower() not in ZONE:
        return head(3, 0) + question
    recs = [rr(name, k, v) for k, v in ZONE[name.lower()] if TYPES[k] == qtype]
    msg = head(0, len(recs)) + question + b''.join(recs)
    if len(msg) > 512 and not tcp:
        return head(0, 0, tc=1) + question
    return msg


def serve():
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.bind(('127.0.0.1', port))
    t = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    t.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    t.bind(('127.0.0.1', port))
    t.listen(16)

    def udp():
        while True:
            q, peer = u.recvfrom(4096)
            a = answer(q, False)
            if a:
                u.sendto(a, peer)

    def one(c):
        with c:
            n = struct.unpack('>H', c.recv(2, socket.MSG_WAITALL))[0]
            a = answer(c.recv(n, socket.MSG_WAITALL), True)
            if a:
                c.sendall(struct.pack('>H', len(a)) + a)

    def tcp():
        while True:
            c, _ = t.accept()
            threading.Thread(target=one, args=(c,), daemon=True).start()
    threading.Thread(target=udp, daemon=True).start()
    threading.Thread(target=tcp, daemon=True).start()


serve()
CONF = f'conf nameserver 127.0.0.1|port {port}|options timeout:1 attempts:1'

# the commands and what each must answer
asks = []


def ask(line, name, test):
    asks.append((line, name, test))


def equal(want):
    return lambda got: (got == want, f'{got!r}, not {want!r}')


def write(name, data):
    p = os.path.join(work, name)
    with open(p, 'wb') as f:
        f.write(data)
    return p


ask(CONF, 'the configuration', equal('1'))

# === base64 ===

for n in list(range(0, 10)) + [rnd.randrange(10, 300) for _ in range(20)]:
    b = bytes(rnd.randrange(256) for _ in range(n))
    t = base64.b64encode(b)
    ask(f'b64put {h(b)}', f'base64 of {n} bytes', equal(t.decode()))
    ask(f'b64 {h(t)}', f'base64 read, {n} bytes', equal(h(b)))
    if n > 3:
        # folded as MIME folds it, and without its =
        f = b'\r\n'.join(t[i:i + 7] for i in range(0, len(t), 7)) + b'\r\n'
        ask(f'b64 {h(f)}', f'base64 read with folds, {n} bytes', equal(h(b)))
        ask(f'b64 {h(t.rstrip(b"="))}', f'base64 read without =, {n} bytes', equal(h(b)))
for bad in [b'A', b'AB=C', b'ABC==', b'A===', b'AB*D', b'ABCD=AB', b'=ABC', b'ABCDE']:
    ask(f'b64 {h(bad)}', f'not base64: {bad!r}', equal('-1'))

# === addresses ===


def addr_want(items):
    out = [str(len(items))]
    for name, local, domain, group, back in items:
        out.append(f'{h(name.encode())}|{h(local.encode())}|{h(domain.encode())}|{group}|{h(back.encode())}')
    return ' '.join(out)


ADDRS = [
    ('ann@example.org', [('', 'ann', 'example.org', 0, 'ann@example.org')]),
    ('Ann Lee <ann@example.org>, "Lee, Bob" <bob.lee@Example.NET> (work)',
     [('Ann Lee', 'ann', 'example.org', 0, 'Ann Lee <ann@example.org>'),
      ('Lee, Bob', 'bob.lee', 'Example.NET', 0, '"Lee, Bob" <bob.lee@Example.NET>')]),
    ('undisclosed-recipients:;', []),
    ('Team: a@b.example, (x) d@e.example;, g@h.example',
     [('', 'a', 'b.example', 1, 'a@b.example'), ('', 'd', 'e.example', 1, 'd@e.example'), ('', 'g', 'h.example', 0, 'g@h.example')]),
    ('<@route.a,@route.b:x@y.example>', [('', 'x', 'y.example', 0, 'x@y.example')]),
    ('"john doe"@example.com', [('', 'john doe', 'example.com', 0, '"john doe"@example.com')]),
    ('"a\\"b" <"q\\\\x"@example.com>', [('a"b', 'q\\x', 'example.com', 0, '"a\\"b" <"q\\\\x"@example.com>')]),
    ('Mary.Q. Public <mary@x.example>', [('Mary.Q. Public', 'mary', 'x.example', 0, '"Mary.Q. Public" <mary@x.example>')]),
    ('=?utf-8?q?J=C3=BCrgen?= <j@x.example>', [('=?utf-8?q?J=C3=BCrgen?=', 'j', 'x.example', 0, '=?utf-8?q?J=C3=BCrgen?= <j@x.example>')]),
    ('a@[192.0.2.1]', [('', 'a', '[192.0.2.1]', 0, 'a@[192.0.2.1]')]),
    ('x@y.example,,w@v.example', [('', 'x', 'y.example', 0, 'x@y.example'), ('', 'w', 'v.example', 0, 'w@v.example')]),
    ('Pete(A nice \\) chap) <pete(his account)@silly.test(his host)>', [('Pete', 'pete', 'silly.test', 0, 'Pete <pete@silly.test>')]),
    ('A Group:Ed Jones <c@a.test>,joe@where.test,John <jdoe@one.test>;',
     [('Ed Jones', 'c', 'a.test', 1, 'Ed Jones <c@a.test>'), ('', 'joe', 'where.test', 1, 'joe@where.test'),
      ('John', 'jdoe', 'one.test', 1, 'John <jdoe@one.test>')]),
    ('"Joe Q. Public" <john.q.public@example.com>\r\n , Mary Smith <mary@x.test>',
     [('Joe Q. Public', 'john.q.public', 'example.com', 0, '"Joe Q. Public" <john.q.public@example.com>'),
      ('Mary Smith', 'mary', 'x.test', 0, 'Mary Smith <mary@x.test>')]),
    ('山田 <yamada@example.jp>', [('山田', 'yamada', 'example.jp', 0, '山田 <yamada@example.jp>')]),
    ('first . last @ example . com', [('', 'first.last', 'example.com', 0, 'first.last@example.com')]),
]
for text, items in ADDRS:
    ask(f'addrs {h(text.encode())}', f'addresses {text!r}', equal(addr_want(items)))
for bad in ['bad', 'a@b.', 'x@y.example <', '(unclosed a@b.example', '"unclosed@x.example', 'a@[1.2.3.4',
            'John Smith@example.com', '<a@b.example', 'a@b.example>', 'g: a@b.example', '@x.example', 'a@',
            'a@b.example; c@d.example', '<>']:
    ask(f'addrs {h(bad.encode())}', f'not addresses {bad!r}', equal('-1'))

# === the header ===

msg = (b'From: a@b.example\r\nSubject: hi\r\n there\r\n\tagain\r\nX-Empty:\r\nbad line\r\n'
       b'Subject : old style\r\n\r\nbody\r\n')
fields = [b'From: a@b.example', b'Subject: hi\r\n there\r\n\tagain', b'X-Empty:', b'Subject : old style']
ask(f'head {write("h1", msg)}', 'fields, folds and a bad line',
    equal(f'4 1 {msg.index(b"body")} ' + ' '.join(h(f) for f in fields)))
msg = msg.replace(b'\r\n', b'\n')
fields = [f.replace(b'\r\n', b'\n') for f in fields]
ask(f'head {write("h2", msg)}', 'fields with LF alone',
    equal(f'4 1 {msg.index(b"body")} ' + ' '.join(h(f) for f in fields)))
ask(f'head {write("h3", b"From: x@y.example")}', 'a header without an end', equal(f'1 0 17 {h(b"From: x@y.example")}'))
ask(f'head {write("h4", b"")}', 'nothing', equal('0 0 0'))

# === Organizational domains ===

PSL = b'''// a part of the list of public suffixes, for the test
// ===BEGIN ICANN DOMAINS===
com
example
uk
co.uk
jp
kobe.jp
*.kobe.jp
!city.kobe.jp
ck
*.ck
!www.ck
// ===BEGIN PRIVATE DOMAINS===
blogspot.com
'''
ask(f'psl {write("psl", PSL)}', 'the list: 10 names', equal('10'))
for name, org in [('mail.example.com', 'example.com'), ('Example.COM', 'example.com'), ('com', 'com'),
                  ('a.b.example.co.uk', 'example.co.uk'), ('example.co.uk', 'example.co.uk'), ('co.uk', 'co.uk'),
                  ('c.kobe.jp', 'c.kobe.jp'), ('b.c.kobe.jp', 'b.c.kobe.jp'), ('a.b.c.kobe.jp', 'b.c.kobe.jp'),
                  ('city.kobe.jp', 'city.kobe.jp'), ('www.city.kobe.jp', 'city.kobe.jp'),
                  ('test.ck', 'test.ck'), ('b.test.ck', 'b.test.ck'), ('a.b.test.ck', 'b.test.ck'),
                  ('www.ck', 'www.ck'), ('www.www.ck', 'www.ck'), ('me.blogspot.com', 'me.blogspot.com'),
                  ('a.unlisted', 'a.unlisted'), ('x.a.unlisted', 'a.unlisted'), ('example.com.', 'example.com')]:
    ask(f'org {name}', f'the organizational domain of {name}', equal(h(org.encode())))

# === SPF ===

V4, V6 = '192.0.2.3', '2001:db8::cb01'


def txt(name, text):
    add(name, 'TXT', text.encode() if isinstance(text, str) else text)


def spf(ip, helo, mail_from, result, name, domain=None, exp=None, why=None, lookups=None):
    def test(got):
        w = got.split(' ')
        ok = len(w) == 5 and w[0] == result
        if ok and domain is not None:
            ok = w[1] == h(domain.encode())
        if ok and exp is not None:
            e = bytes.fromhex(w[4]) if w[4] != '-' else b''
            ok = exp(e) if callable(exp) else e == exp.encode()
        if ok and why is not None:
            ok = why in (bytes.fromhex(w[3]).decode() if w[3] != '-' else '')
        if ok and lookups is not None:
            ok = int(w[2]) == lookups
        shown = got
        if len(w) == 5:
            shown = ' '.join([w[0], w[1], w[2], bytes.fromhex(w[3]).decode() if w[3] != '-' else '-',
                              repr(bytes.fromhex(w[4])) if w[4] != '-' else '-'])
        return ok, shown
    ask(f'spf {ip} {helo or "-"} {mail_from or "-"}', 'SPF: ' + name, test)


# the macros of RFC 7208, 7.4, through an explanation
txt('email.example.com', 'v=spf1 -all exp=explain._spf.%{d}')
add('3.2.0.192.in-addr.arpa', 'PTR', 'mx.example.org')
add('mx.example.org', 'A', V4)
add('1.0.b.c.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa', 'PTR', 'mx.example.org')
add('mx.example.org', 'AAAA', V6)
MACROS = [('%{s}', 'strong-bad@email.example.com'), ('%{o}', 'email.example.com'), ('%{d}', 'email.example.com'),
          ('%{d4}', 'email.example.com'), ('%{d3}', 'email.example.com'), ('%{d2}', 'example.com'),
          ('%{d1}', 'com'), ('%{dr}', 'com.example.email'), ('%{d2r}', 'example.email'), ('%{l}', 'strong-bad'),
          ('%{l-}', 'strong.bad'), ('%{lr}', 'strong-bad'), ('%{lr-}', 'bad.strong'), ('%{l1r-}', 'strong'),
          ('%{ir}.%{v}._spf.%{d2}', '3.2.0.192.in-addr._spf.example.com'),
          ('%{lr-}.lp._spf.%{d2}', 'bad.strong.lp._spf.example.com'),
          ('%{lr-}.lp.%{ir}.%{v}._spf.%{d2}', 'bad.strong.lp.3.2.0.192.in-addr._spf.example.com'),
          ('%{ir}.%{v}.%{l1r-}.lp._spf.%{d2}', '3.2.0.192.in-addr.strong.lp._spf.example.com'),
          ('%{d2}.trusted-domains.example.net', 'example.com.trusted-domains.example.net'),
          ('%{S}', 'strong-bad%40email.example.com'), ('%{c}', V4), ('%{r}', 'mx.receiver.test'),
          ('%{h}', 'helo.example.org'), ('%{p}', 'mx.example.org'), ('%%%_%-', '% %20'), ('%{i}', V4),
          ('%{ir}', '3.2.0.192'), ('%{d0r}', None)]
txt('explain._spf.email.example.com', ' '.join(m for m, _ in MACROS[:-1]))
spf(V4, 'helo.example.org', 'strong-bad@email.example.com', 'fail', 'the macros of RFC 7208, 7.4',
    domain='email.example.com', exp=' '.join(w for _, w in MACROS[:-1]))
txt('v6.example.com', 'v=spf1 -all exp=explain6._spf.%{d}')
txt('explain6._spf.v6.example.com', '%{ir}.%{v}._spf.%{d2} %{c} %{p} %{i}')
spf(V6, 'helo.example.org', 'strong-bad@v6.example.com', 'fail', 'the macros of an IPv6 address',
    exp='1.0.b.c.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6._spf.example.com 2001:db8::cb01 mx.example.org '
        '2.0.0.1.0.d.b.8.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.c.b.0.1')
txt('time.example.com', 'v=spf1 -all exp=t._spf.example.com')
txt('t._spf.example.com', 'at %{t}')
spf(V4, 'x.example', 'a@time.example.com', 'fail', 'the macro t', exp=lambda e: re.fullmatch(rb'at \d{10}', e) is not None)
txt('badexp.example.com', 'v=spf1 -all exp=bad._spf.example.com')
txt('bad._spf.example.com', 'a %{x} b')
spf(V4, 'x.example', 'a@badexp.example.com', 'fail', 'an explanation that is not right is none', exp='')
txt('twoexp.example.com', 'v=spf1 -all exp=two._spf.example.com')
txt('two._spf.example.com', 'one')
txt('two._spf.example.com', 'two')
spf(V4, 'x.example', 'a@twoexp.example.com', 'fail', 'two explanations are none', exp='')
txt('passexp.example.com', 'v=spf1 +all exp=explain._spf.email.example.com')
spf(V4, 'x.example', 'a@passexp.example.com', 'pass', 'no explanation for a pass', exp='')
txt('d0.example.com', 'v=spf1 exists:%{d0}.x.example -all')
spf(V4, 'x.example', 'a@d0.example.com', 'permerror', 'a macro of 0 parts')

# results of all, the qualifiers, none
for q, res in [('', 'pass'), ('+', 'pass'), ('-', 'fail'), ('~', 'softfail'), ('?', 'neutral')]:
    txt(f'q{res}{q and 1}.example', f'v=spf1 {q}all')
    spf(V4, 'x.example', f'a@q{res}{q and 1}.example', res, f'all with "{q}"')
txt('nomatch.example', 'v=spf1 ip4:10.0.0.1')
spf(V4, 'x.example', 'a@nomatch.example', 'neutral', 'no term matches', why='no term matched')
txt('other.example', 'google-site-verification=x')
spf(V4, 'x.example', 'a@other.example', 'none', 'no record of SPF among the TXT records')
spf(V4, 'x.example', 'a@nowhere.example', 'none', 'no such domain')
spf(V4, 'x.example', 'a@localhost', 'none', 'a domain of one label')
spf(V4, 'x.example', 'a@bad..example', 'none', 'a domain that is no name')
txt('two.example', 'v=spf1 +all')
txt('two.example', 'v=spf1 -all')
spf(V4, 'x.example', 'a@two.example', 'permerror', 'two records')
txt('spf10.example', 'v=spf10 +all')
spf(V4, 'x.example', 'a@spf10.example', 'none', 'v=spf10 is no record')
txt('CaSe.example', 'V=SPF1 IP4:192.0.2.0/24 -ALL')
spf(V4, 'x.example', 'a@case.example', 'pass', 'words in upper case')
SPECIAL['temp.example'] = 'servfail'
spf(V4, 'x.example', 'a@temp.example', 'temperror', 'no answer for the record')
SPECIAL['silent.example'] = 'silent'
spf(V4, 'x.example', 'a@silent.example', 'temperror', 'no answer at all')

# ip4 and ip6
txt('ip.example', f'v=spf1 ip4:192.0.2.0/24 ip6:2001:db8::/32 ip4:198.51.100.7 -all')
spf(V4, 'x.example', 'a@ip.example', 'pass', 'ip4 with a length')
spf('198.51.100.7', 'x.example', 'a@ip.example', 'pass', 'ip4 alone')
spf('198.51.100.8', 'x.example', 'a@ip.example', 'fail', 'ip4 alone, another address')
spf(V6, 'x.example', 'a@ip.example', 'pass', 'ip6 with a length')
spf('2001:db9::1', 'x.example', 'a@ip.example', 'fail', 'ip6 outside')
spf('::ffff:192.0.2.9', 'x.example', 'a@ip.example', 'pass', 'an IPv4-mapped address is IPv4')
txt('ip0.example', 'v=spf1 ip4:0.0.0.0/0 -all')
spf('203.0.113.9', 'x.example', 'a@ip0.example', 'pass', 'ip4 of length 0')
spf(V6, 'x.example', 'a@ip0.example', 'fail', 'ip4 never matches IPv6')
for bad in ['ip4:192.0.2.0/33', 'ip4:192.0.2.0/024', 'ip4:192.0.2', 'ip4:2001:db8::1', 'ip6:192.0.2.1',
            'ip6:2001:db8::/129', 'ip4', 'ip4:', 'a/33', 'a//129', 'a:foo.123', 'a:', 'include', 'include:',
            'exists', 'mx:x.example/', 'all:x', 'foo', 'foo:bar', '-redirect=x.example', 'a:foo.-x',
            'a:%{z}.example', 'a:%', 'ptr:', 'exp=%{l', 'a:x.example/1/2']:
        name = 'bad' + str(len(ZONE)) + '.example'
        txt(name, f'v=spf1 +all {bad}')
        spf(V4, 'x.example', 'a@' + name, 'permerror', f'a term that is not right: {bad} (after +all)')
txt('mod.example', 'v=spf1 foo=bar x.y-z_w=%{d} +all')
spf(V4, 'x.example', 'a@mod.example', 'pass', 'modifiers this checker does not know')
txt('redir2.example', 'v=spf1 redirect=a.example redirect=b.example')
spf(V4, 'x.example', 'a@redir2.example', 'permerror', 'redirect twice')
txt('exp2.example', 'v=spf1 -all exp=a.example exp=b.example')
spf(V4, 'x.example', 'a@exp2.example', 'permerror', 'exp twice')
txt('tab.example', 'v=spf1\t+all')
spf(V4, 'x.example', 'a@tab.example', 'none', 'a tab after v=spf1 is no record')
txt('spaces.example', 'v=spf1   ip4:192.0.2.3    -all  ')
spf(V4, 'x.example', 'a@spaces.example', 'pass', 'spaces in a row')

# a, mx, ptr, exists
add('host.example', 'A', '192.0.2.3')
add('host.example', 'AAAA', '2001:db8::cb01')
add('net.example', 'A', '192.0.2.200')
add('net.example', 'AAAA', '2001:db8::1:0')
txt('host.example', 'v=spf1 a -all')
spf(V4, 'x.example', 'a@host.example', 'pass', 'a of the domain')
spf(V6, 'x.example', 'a@host.example', 'pass', 'a of the domain, IPv6')
spf('192.0.2.4', 'x.example', 'a@host.example', 'fail', 'a of the domain, another address')
txt('acidr.example', 'v=spf1 a:net.example/24//64 -all')
spf(V4, 'x.example', 'a@acidr.example', 'pass', 'a with lengths, IPv4')
spf('2001:db8::abcd', 'x.example', 'a@acidr.example', 'pass', 'a with lengths, IPv6')
spf('2001:db8:0:1::1', 'x.example', 'a@acidr.example', 'fail', 'a with lengths, IPv6 outside')
txt('acidr4.example', 'v=spf1 a/24 -all')
add('acidr4.example', 'A', '192.0.2.77')
spf(V4, 'x.example', 'a@acidr4.example', 'pass', 'a/24 of the domain')
add('mx1.example', 'A', '198.51.100.1')
add('mx2.example', 'A', '192.0.2.3')
add('mxd.example', 'MX', (10, 'mx1.example'))
add('mxd.example', 'MX', (20, 'mx2.example'))
txt('mxd.example', 'v=spf1 mx -all')
spf(V4, 'x.example', 'a@mxd.example', 'pass', 'mx of the domain')
spf('198.51.100.2', 'x.example', 'a@mxd.example', 'fail', 'mx, another address')
txt('mxo.example', 'v=spf1 mx:mxd.example/24 -all')
spf('198.51.100.99', 'x.example', 'a@mxo.example', 'pass', 'mx of another domain with a length')
for i in range(11):
    add('mx11.example', 'MX', (i, f'm{i}.example'))
txt('mx11.example', 'v=spf1 mx -all')
spf(V4, 'x.example', 'a@mx11.example', 'permerror', 'more than 10 MX records', why='10 MX')
for i in range(10):
    add('mx10.example', 'MX', (i, f'm{i}.example'))
txt('mx10.example', 'v=spf1 mx ?all')
spf(V4, 'x.example', 'a@mx10.example', 'neutral', '10 MX records')
txt('ptr.example.org', 'v=spf1 ptr -all')
spf(V4, 'x.example', 'a@ptr.example.org', 'fail', 'ptr: the name is not in the domain')
txt('example.org', 'v=spf1 ptr -all')
spf(V4, 'x.example', 'a@example.org', 'pass', 'ptr: a validated name under the domain')
txt('ptr2.example', 'v=spf1 ptr:mx.example.org -all')
spf(V6, 'x.example', 'a@ptr2.example', 'pass', 'ptr with a domain, IPv6')
add('9.2.0.192.in-addr.arpa', 'PTR', 'liar.example.org')
add('liar.example.org', 'A', '192.0.2.10')
spf('192.0.2.9', 'x.example', 'a@example.org', 'fail', 'ptr: a name whose address is another')
add('3.2.0.192.list.example', 'A', '127.0.0.2')
txt('exists.example', 'v=spf1 exists:%{ir}.list.example -all')
spf(V4, 'x.example', 'a@exists.example', 'pass', 'exists')
spf('192.0.2.4', 'x.example', 'a@exists.example', 'fail', 'exists, not listed')

# include and redirect
txt('inc.example', 'v=spf1 include:ip.example include:host.example -all')
spf('198.51.100.7', 'x.example', 'a@inc.example', 'pass', 'include that passes')
spf('203.0.113.1', 'x.example', 'a@inc.example', 'fail', 'include that fails is no match', lookups=3)
txt('incnone.example', 'v=spf1 include:other.example -all')
spf(V4, 'x.example', 'a@incnone.example', 'permerror', 'include of a domain without a record')
txt('inctemp.example', 'v=spf1 include:temp.example -all')
spf(V4, 'x.example', 'a@inctemp.example', 'temperror', 'include of a domain without an answer')
txt('incperm.example', 'v=spf1 include:two.example -all')
spf(V4, 'x.example', 'a@incperm.example', 'permerror', 'include of a permerror')
txt('incexp.example', 'v=spf1 include:email.example.com -all')
spf(V4, 'x.example', 'a@incexp.example', 'fail', 'no explanation from an include', exp='')
txt('redir.example', 'v=spf1 redirect=ip.example')
spf('198.51.100.7', 'x.example', 'a@redir.example', 'pass', 'redirect')
spf('203.0.113.1', 'x.example', 'a@redir.example', 'fail', 'redirect that fails')
txt('redirnone.example', 'v=spf1 redirect=other.example')
spf(V4, 'x.example', 'a@redirnone.example', 'permerror', 'redirect to a domain without a record')
txt('redirall.example', 'v=spf1 +all redirect=nomatch.example')
spf(V4, 'x.example', 'a@redirall.example', 'pass', 'all before redirect wins')
txt('rexp.example', 'v=spf1 redirect=rexp2.example exp=nothing.example')
txt('rexp2.example', 'v=spf1 -all exp=t._spf.example.com')
spf(V4, 'x.example', 'a@rexp.example', 'fail', 'the explanation of the target of a redirect', exp=lambda e: e.startswith(b'at '))
txt('loop.example', 'v=spf1 include:loop.example -all')
spf(V4, 'x.example', 'a@loop.example', 'permerror', 'an include of itself')
txt('rloop.example', 'v=spf1 redirect=rloop.example')
spf(V4, 'x.example', 'a@rloop.example', 'permerror', 'a redirect to itself')

# the limits
txt('ten.example', 'v=spf1 ' + ' '.join(f'a:host.example/{8 + i}' for i in range(9)) + ' ip4:203.0.113.5 include:nomatch.example -all')
spf('203.0.113.5', 'x.example', 'a@ten.example', 'pass', '10 terms that ask DNS (after the ninth) and ip4', lookups=9)
spf('203.0.113.6', 'x.example', 'a@ten.example', 'fail', '10 terms that ask DNS', lookups=10)
txt('eleven.example', 'v=spf1 ' + ' '.join(f'a:host.example/{8 + i}' for i in range(11)) + ' -all')
spf('203.0.113.6', 'x.example', 'a@eleven.example', 'permerror', '11 terms that ask DNS', why='10 terms')
for i in range(12):
    txt(f'chain{i}.example', f'v=spf1 include:chain{i + 1}.example -all' if i < 11 else 'v=spf1 +all')
spf(V4, 'x.example', 'a@chain0.example', 'permerror', 'includes 11 deep')
spf(V4, 'x.example', 'a@chain2.example', 'pass', 'includes 9 deep')
txt('voids.example', 'v=spf1 a:no1.example a:no2.example a:no3.example +all')
spf(V4, 'x.example', 'a@voids.example', 'permerror', 'three lookups that find nothing', why='nothing')
txt('voids2.example', 'v=spf1 a:no1.example mx:no2.example +all')
spf(V4, 'x.example', 'a@voids2.example', 'pass', 'two lookups that find nothing')
SPECIAL['tempa.example'] = 'servfail'
txt('atemp.example', 'v=spf1 a:tempa.example +all')
spf(V4, 'x.example', 'a@atemp.example', 'temperror', 'a without an answer')
long_l = 'x' * 60
txt('trunc.example', 'v=spf1 exists:%{l}.%{l}.%{l}.%{l}.%{l}.trunc.example -all')
add(('.'.join([long_l] * 3) + '.trunc.example'), 'A', '127.0.0.2')
spf(V4, 'x.example', f'{long_l}@trunc.example', 'pass', 'a name over 253 bytes loses labels from its left')

# the identities
txt('helo.example', 'v=spf1 ip4:192.0.2.3 -all')
spf(V4, 'helo.example', '', 'pass', 'a bounce: the name of HELO', domain='helo.example')
spf(V4, 'helo.example', 'postmaster', 'none', 'MAIL FROM without @: its text is the domain')
asks.append((f'helo {V4} helo.example', 'SPF: the check of HELO alone', lambda got: (got.startswith('pass ' + h(b'helo.example')), got)))

# === DKIM ===

OSSL = shutil.which('openssl')
RSA = {}


def ossl(*args, data=None):
    return subprocess.run([OSSL, *args], input=data, capture_output=True, check=True).stdout


def rsa_key(bits):
    if bits not in RSA:
        p = os.path.join(work, f'rsa{bits}.pem')
        ossl('genpkey', '-algorithm', 'RSA', '-pkeyopt', f'rsa_keygen_bits:{bits}', '-out', p)
        spki = ossl('pkey', '-in', p, '-pubout', '-outform', 'DER')
        pkcs1 = ossl('rsa', '-in', p, '-RSAPublicKey_out', '-outform', 'DER')
        RSA[bits] = (p, spki, pkcs1)
    return RSA[bits]


def rsa_pkcs1(pem, out):
    """The key of the file pem as PKCS #1 in the file out.  The rsa command
    of OpenSSL 3 writes PKCS #8 unless -traditional asks for the old form;
    LibreSSL (the openssl of macOS) and OpenSSL 1.1 write PKCS #1 and do
    not know the option."""
    try:
        ossl('rsa', '-in', pem, '-traditional', '-out', out)
    except subprocess.CalledProcessError:
        ossl('rsa', '-in', pem, '-out', out)
    assert open(out, 'rb').read().startswith(b'-----BEGIN RSA PRIVATE KEY-----'), 'openssl rsa wrote no PKCS #1 key'


ED_SECRET = bytes.fromhex('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60')
ED_PUBLIC = ed25519_ref.public(ED_SECRET)


def canon_body(body, c):
    if c == 'relaxed':
        body = re.sub(rb'[ \t]+', b' ', body)
        body = body.replace(b' \r\n', b'\r\n')
        if body.endswith(b' '):
            body = body[:-1]
    if body and not body.endswith(b'\r\n'):
        body += b'\r\n'
    while body.endswith(b'\r\n\r\n'):
        body = body[:-2]
    if body == b'\r\n':
        body = b''
    if c == 'simple' and not body:
        body = b'\r\n'
    return body


def canon_field(raw, c):
    if c == 'simple':
        return raw + b'\r\n'
    name, value = raw.split(b':', 1)
    value = re.sub(rb'[ \t]+', b' ', value.replace(b'\r\n', b'')).strip(b' ')
    return name.rstrip(b' \t').lower() + b':' + value + b'\r\n'


def split_message(m):
    head, body = m.split(b'\r\n\r\n', 1) if b'\r\n\r\n' in m else (m, b'')
    raws = []
    for line in head.split(b'\r\n'):
        if line[:1] in (b' ', b'\t') and raws:
            raws[-1] += b'\r\n' + line
        else:
            raws.append(line)
    return raws, body


def sign(m, d='example.com', s='sel', alg='rsa', bits=2048, c='relaxed/relaxed', hs=('from', 'to', 'subject'),
         l=None, t=None, x=None, i=None, extra='', fold=False, a=None, bh=None, v='1', q=None):
    """m with a DKIM-Signature field in front, made here."""
    ch, cb = (c.split('/') + ['simple'])[:2]
    raws, body = split_message(m)
    cbody = canon_body(body, cb)
    if l is not None:
        cbody = cbody[:l]
    if bh is None:
        bh = base64.b64encode(hashlib.sha256(cbody).digest()).decode()
    a = a or ('rsa-sha256' if alg == 'rsa' else 'ed25519-sha256')
    tags = [f'v={v}', f'a={a}', f'c={c}', f'd={d}', f's={s}']
    if q:
        tags.append(f'q={q}')
    if i is not None:
        tags.append(f'i={i}')
    if t is not None:
        tags.append(f't={t}')
    if x is not None:
        tags.append(f'x={x}')
    if l is not None:
        tags.append(f'l={l}')
    tags.append('h=' + (' :\r\n\t'.join(hs) if fold else ':'.join(hs)))
    if extra:
        tags.append(extra)
    tags.append(f'bh={bh}')
    sep = ';\r\n\t' if fold else '; '
    field = ('DKIM-Signature: ' + sep.join(tags) + sep + 'b=').encode()
    data = b''
    used = set()
    for name in hs:
        for k in range(len(raws) - 1, -1, -1):
            if k not in used and raws[k].split(b':', 1)[0].strip().lower() == name.lower().encode():
                used.add(k)
                data += canon_field(raws[k], ch)
                break
    data += canon_field(field, ch)[:-2]
    if alg == 'rsa':
        p = os.path.join(work, 'data')
        with open(p, 'wb') as f:
            f.write(data)
        sig = ossl('dgst', '-sha256', '-sign', rsa_key(bits)[0], p)
    else:
        sig = ed25519_ref.sign(ED_SECRET, hashlib.sha256(data).digest())
    b = base64.b64encode(sig)
    if fold:
        b = b'\r\n\t '.join(b[k:k + 50] for k in range(0, len(b), 50))
    return field + b + b'\r\n' + m


def key_record(alg='rsa', bits=2048, form='spki', extra=''):
    if alg == 'rsa':
        der = rsa_key(bits)[1 if form == 'spki' else 2]
        return f'v=DKIM1; k=rsa;{extra} p={base64.b64encode(der).decode()}'.encode()
    return f'v=DKIM1; k=ed25519;{extra} p={base64.b64encode(ED_PUBLIC).decode()}'.encode()


# the reference against the hashes of an empty body that every DKIM knows
check('the reference: the empty body, simple', base64.b64encode(hashlib.sha256(canon_body(b'', 'simple')).digest())
      == b'frcCV1k9oG9oKj3dpUqdJg1PxRT2RSN/XKdLCPjaYaY=')
check('the reference: the empty body, relaxed', base64.b64encode(hashlib.sha256(canon_body(b'\r\n\r\n', 'relaxed')).digest())
      == b'47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=')
txt('sel._domainkey.example.com', key_record())
txt('ed._domainkey.example.com', key_record('ed'))
MSG = (b'From: Joe SixPack <joe@example.com>\r\nTo: Suzie Q <suzie@shopping.example.net>\r\n'
       b'Subject: Is dinner ready?\r\nDate: Fri, 11 Jul 2003 21:00:37 -0700 (PDT)\r\n'
       b'Message-ID: <20030712040037.46341.5F8J@example.com>\r\n\r\n'
       b'Hi.\r\n\r\nWe lost the game.  Are you hungry yet?\r\n\r\nJoe.\r\n\r\n\r\n')
NOW = 1700000000


def dkim(m, name, want, why=None, now=NOW, max=8, more=None):
    """want: the words of the results, one for each signature."""
    p = write(f'm{len(asks)}', m)

    def test(got):
        w = got.split(' ')
        res = [x.split(',') for x in w[1:]]
        ok = w[0] == str(len(want)) and len(res) == len(want) and all(r[0] == x for r, x in zip(res, want))
        whys = [bytes.fromhex(r[8]).decode() if len(r) > 8 and r[8] != '-' else '' for r in res]
        if ok and why is not None:
            ok = why in whys[0]
        if ok and more is not None:
            ok = more(res)
        return ok, f'{w[0]} ' + ' '.join(f'{r[0]}({y})' for r, y in zip(res, whys))
    ask(f'dkim {p} {now} {max}', 'DKIM: ' + name, test)


for c in ('relaxed/relaxed', 'simple/simple', 'relaxed/simple', 'simple/relaxed', 'relaxed', 'simple'):
    dkim(sign(MSG, c=c), f'rsa-sha256, {c}', ['pass'])
dkim(sign(MSG, alg='ed', s='ed'), 'ed25519-sha256', ['pass'],
     more=lambda r: r[0][5] == '256' and r[0][4] == '2')
dkim(sign(MSG, fold=True), 'tags and b= folded', ['pass'])
dkim(sign(MSG).replace(b'\r\n', b'\n'), 'a message whose lines end in LF', ['pass'])
dkim(sign(MSG, hs=('from', 'from', 'subject', 'subject', 'x-none')), 'fields signed twice and one that is not there', ['pass'])
signed = sign(MSG)
dkim(signed, 'the values that come back', ['pass'],
     more=lambda r: r[0][1] == h(b'example.com') and r[0][2] == h(b'sel') and r[0][3] == h(b'@example.com')
     and r[0][5] == '2048' and r[0][6] == '0' and bytes.fromhex(r[0][7]) == signed.split(b'b=')[1][:12])
dkim(signed.replace(b'We lost', b'We won'), 'a body changed', ['fail'], why='body')
dkim(signed.replace(b'Is dinner', b'Is lunch'), 'a signed field changed', ['fail'], why='does not hold')
dkim(signed + b'More.\r\n', 'a line added to the body', ['fail'], why='body')
dkim(signed.replace(b'\r\n\r\nHi.', b'\r\nX-Added: yes\r\n\r\nHi.'), 'a field added that is not signed', ['pass'])
dkim(signed.replace(b'From: Joe', b'From: Bob'), 'From changed', ['fail'])
dkim(signed.replace(b'Subject: Is dinner ready?', b'Subject:   Is dinner\r\n ready?   '), 'a field folded, relaxed', ['pass'])
dkim(signed.replace(b'Subject: ', b'SUBJECT:'), 'the case of a name, relaxed', ['pass'])
dkim(signed.replace(b'We lost the game.  Are', b'We lost the game. \t Are'), 'spaces in the body, relaxed', ['pass'])
dkim(signed + b'\r\n\r\n', 'empty lines added at the end, relaxed', ['pass'])
ss = sign(MSG, c='simple/simple')
dkim(ss.replace(b'Subject: Is', b'Subject:  Is'), 'a field changed by a space, simple', ['fail'])
dkim(ss.replace(b'game.  Are', b'game. Are'), 'the body changed by a space, simple', ['fail'])
dkim(ss + b'\r\n', 'an empty line added at the end, simple', ['pass'])
dkim(sign(MSG, c='simple/simple').replace(b'SixPack <', b'SixPack  <'), 'From with two spaces, simple', ['fail'])
empty = MSG.split(b'\r\n\r\n')[0] + b'\r\n\r\n'
for c in ('simple/simple', 'relaxed/relaxed'):
    dkim(sign(empty, c=c), f'an empty body, {c}', ['pass'])
    dkim(sign(MSG.split(b'\r\n\r\n')[0] + b'\r\n\r\nno end of line', c=c), f'a body without an end of line, {c}', ['pass'])
lsig = sign(MSG, l=20)
dkim(lsig + b'Appended.\r\n', 'l=: what comes after is not signed', ['pass'])
dkim(sign(MSG, l=5000), 'l= longer than the body', ['fail'], why='l=')
dkim(sign(MSG, l=0), 'l=0', ['pass'])
dkim(sign(MSG, t=NOW - 100, x=NOW + 100), 't= and x= in time', ['pass'])
dkim(sign(MSG, t=NOW - 100, x=NOW - 10), 'x= past', ['fail'], why='expired')
dkim(sign(MSG, t=NOW + 100, x=NOW + 50), 'x= before t=', ['permerror'], why='x= is before t=')
dkim(sign(MSG, t=NOW + 86400), 't= in the future', ['pass'])
dkim(sign(MSG, hs=('to', 'subject')), 'From not signed', ['permerror'], why='From')
dkim(sign(MSG, i='joe@example.com'), 'i= in d=', ['pass'], more=lambda r: r[0][3] == h(b'joe@example.com'))
dkim(sign(MSG, i='@mail.example.com'), 'i= under d=', ['pass'])
dkim(sign(MSG, i='joe@example.net'), 'i= outside d=', ['permerror'], why='i=')
dkim(sign(MSG, i='joe@badexample.com'), 'i= in a domain that ends as d=', ['permerror'], why='i=')
dkim(sign(MSG, v='2'), 'v=2', ['permerror'], why='version')
dkim(sign(MSG, a='rsa-sha1'), 'rsa-sha1', ['permerror'], why='RFC 8301')
dkim(sign(MSG, a='rsa-sha512'), 'an algorithm that is not known', ['permerror'])
dkim(sign(MSG, c='relaxed/fancy'), 'c= that is not known', ['permerror'])
dkim(sign(MSG, q='dns/txt'), 'q=dns/txt', ['pass'])
dkim(sign(MSG, q='https'), 'q= without dns/txt', ['permerror'])
dkim(sign(MSG, extra='z=From:x|To:y; foo=bar'), 'z= and a tag that is not known', ['pass'])
dkim(sign(MSG, extra='d=other.example'), 'a tag twice', ['permerror'], why='tag-list')
dkim(sign(MSG, bh='AAAA'), 'bh= of 3 bytes', ['permerror'])
dkim(sign(MSG, extra='1x=y'), 'a tag that is no tag', ['permerror'])
dkim(MSG.replace(b'From:', b'DKIM-Signature: v=1; a=rsa-sha256; d=example.com; s=sel; h=from; bh=x; b=\r\nFrom:'), 'b= empty', ['permerror'])
dkim(MSG.replace(b'From:', b'DKIM-Signature: v=1; a=rsa-sha256; d=example.com; h=from; bh=x; b=abc\r\nFrom:'), 'no s=', ['permerror'])
dkim(MSG.replace(b'From:', b'DKIM-Signature: \r\nFrom:'), 'an empty signature', ['permerror'])
dkim(MSG, 'no signature', [])
# the keys
txt('pkcs1._domainkey.example.com', key_record(form='pkcs1'))
dkim(sign(MSG, s='pkcs1'), 'a key as RSAPublicKey (RFC 6376)', ['pass'])
txt('k1024._domainkey.example.com', key_record(bits=1024))
dkim(sign(MSG, s='k1024', bits=1024), 'a key of 1024 bits', ['pass'], more=lambda r: r[0][5] == '1024')
txt('k4096._domainkey.example.com', key_record(bits=4096))
dkim(sign(MSG, s='k4096', bits=4096), 'a key of 4096 bits (its record over TCP)', ['pass'])
txt('k768._domainkey.example.com', key_record(bits=768))
dkim(sign(MSG, s='k768', bits=768), 'a key of 768 bits', ['policy'], why='1024')
txt('revoked._domainkey.example.com', b'v=DKIM1; k=rsa; p=')
dkim(sign(MSG, s='revoked'), 'a revoked key', ['permerror'], why='revoked')
dkim(sign(MSG, s='nokey'), 'no key', ['permerror'], why='no key')
SPECIAL['tempkey._domainkey.example.com'] = 'servfail'
dkim(sign(MSG, s='tempkey'), 'no answer for the key', ['temperror'])
txt('edrsa._domainkey.example.com', key_record('ed'))
dkim(sign(MSG, s='edrsa'), 'a key of Ed25519 for rsa-sha256', ['permerror'], why='algorithm')
txt('sha1._domainkey.example.com', key_record(extra=' h=sha1;'))
dkim(sign(MSG, s='sha1'), 'a key for SHA-1 only', ['permerror'])
txt('both._domainkey.example.com', key_record(extra=' h=sha1:sha256;'))
dkim(sign(MSG, s='both'), 'a key for SHA-1 and SHA-256', ['pass'])
txt('svc._domainkey.example.com', key_record(extra=' s=other;'))
dkim(sign(MSG, s='svc'), 'a key for another service', ['permerror'])
txt('svc2._domainkey.example.com', key_record(extra=' s=email;'))
dkim(sign(MSG, s='svc2'), 'a key for mail', ['pass'])
txt('testing._domainkey.example.com', key_record(extra=' t=y;'))
dkim(sign(MSG, s='testing'), 'a key in testing', ['pass'], more=lambda r: r[0][6] == '1')
txt('strict._domainkey.example.com', key_record(extra=' t=s;'))
dkim(sign(MSG, s='strict', i='@mail.example.com'), 'a key with t=s, i= under d=', ['permerror'], why='t=s')
dkim(sign(MSG, s='strict', i='joe@example.com'), 'a key with t=s, i= in d=', ['pass'])
txt('v2._domainkey.example.com', key_record().replace(b'DKIM1', b'DKIM2'))
dkim(sign(MSG, s='v2'), 'a key of DKIM2', ['permerror'])
txt('vlate._domainkey.example.com', b'k=rsa; v=DKIM1; p=' + base64.b64encode(rsa_key(2048)[1]))
dkim(sign(MSG, s='vlate'), 'a key with v= not first', ['permerror'])
txt('nov._domainkey.example.com', b'p=' + base64.b64encode(rsa_key(2048)[1]))
dkim(sign(MSG, s='nov'), 'a key with p= alone', ['pass'])
txt('junk._domainkey.example.com', b'v=DKIM1; p=AAAA')
dkim(sign(MSG, s='junk'), 'p= that is no key', ['permerror'])
txt('twokeys._domainkey.example.com', b'not a key at all')
txt('twokeys._domainkey.example.com', key_record())
dkim(sign(MSG, s='twokeys'), 'two records, the second a key', ['pass'])
# several signatures
two = sign(sign(MSG, alg='ed', s='ed'), s='sel')
dkim(two, 'two signatures', ['pass', 'pass'])
dkim(two, 'two signatures, one checked', ['pass'], max=1)
dkim(sign(sign(MSG, s='nokey')), 'one good signature after a bad one', ['pass', 'permerror'])
dkim(sign(MSG, hs=('from', 'dkim-signature'), s='sel'), 'a signature that signs no other signature', ['pass'])

# === DMARC ===

PSL_PATH = write('psl2', PSL)


def auth(m, ip, helo, mail_from, name, field=None, values=None):
    p = write(f'a{len(asks)}', m)

    def test(got):
        sp = got.rfind(' ')
        f, v = got[:sp], got[sp + 1:].split(',')
        ok = True
        if field is not None:
            ok = f == field
        if ok and values is not None:
            ok = all(want is None or want == v[k] for k, want in enumerate(values))
        shown = f'{f!r} ' + ','.join(v[:1] + [bytes.fromhex(x).decode() if x != '-' else '-' for x in v[1:3]] + v[3:])
        return ok, shown
    ask(f'auth {p} {ip} {helo or "-"} {mail_from or "-"}', 'DMARC: ' + name, test)


def dv(result, from_=None, org=None, policy=None, pct=None, spf=None, dkim=None, disp=None):
    hx = lambda s: None if s is None else h(s.encode())
    return [result, hx(from_), hx(org), policy, None if pct is None else str(pct), spf, dkim, disp]


txt('_dmarc.example.com', 'v=DMARC1; p=reject; rua=mailto:d@example.com')
txt('example.com', 'v=spf1 ip4:192.0.2.0/24 -all')
txt('mail.example.com', 'v=spf1 ip4:192.0.2.0/24 -all')
txt('bounce.example.net', 'v=spf1 ip4:192.0.2.0/24 -all')
auth(MSG, V4, 'mx.example.com', 'joe@example.com', 'SPF aligned',
     values=dv('pass', 'example.com', 'example.com', 'reject', 100, '1', '0', 'none'))
auth(MSG, V4, 'mx.example.com', 'joe@mail.example.com', 'SPF aligned relaxed', values=dv('pass', spf='1'))
auth(sign(MSG), '203.0.113.1', 'mx.example.com', 'joe@bounce.example.net', 'DKIM aligned, SPF fails',
     values=dv('pass', spf='0', dkim='1'))
auth(sign(MSG, d='mail.example.com', s='sub'), '203.0.113.1', 'mx', 'joe@bounce.example.net',
     'DKIM of a subdomain, relaxed', values=dv('pass', dkim='1'))
txt('sub._domainkey.mail.example.com', key_record())
auth(MSG, V4, 'mx.example.com', 'joe@bounce.example.net', 'SPF passes for another domain',
     values=dv('fail', spf='0', dkim='0', disp='reject'))
auth(sign(MSG, d='other.example', s='o'), '203.0.113.1', 'mx', 'joe@bounce.example.net', 'DKIM passes for another domain',
     values=dv('fail', dkim='0'))
txt('o._domainkey.other.example', key_record())
# strict
m2 = MSG.replace(b'joe@example.com', b'joe@strict.example')
txt('_dmarc.strict.example', 'v=DMARC1; p=quarantine; adkim=s; aspf=s')
txt('mail.strict.example', 'v=spf1 +all')
txt('s._domainkey.mail.strict.example', key_record())
auth(sign(m2, d='mail.strict.example', s='s'), V4, 'mx', 'joe@mail.strict.example', 'strict: subdomains are not aligned',
     values=dv('fail', 'strict.example', 'strict.example', 'quarantine', 100, '0', '0', 'quarantine'))
txt('strict.example', 'v=spf1 +all')
auth(m2, V4, 'mx', 'joe@strict.example', 'strict: the same domain', values=dv('pass', spf='1'))
# the record of the organizational domain
m3 = MSG.replace(b'joe@example.com', b'joe@news.org.example')
txt('_dmarc.org.example', 'v=DMARC1; p=reject; sp=quarantine; pct=50')
auth(m3, V4, 'mx', 'joe@x.example', 'sp= of the organizational domain',
     values=dv('fail', 'news.org.example', 'org.example', 'quarantine', 50))
txt('_dmarc.news2.org.example', 'v=DMARC1; p=none')
auth(m3.replace(b'news.org', b'news2.org'), V4, 'mx', 'joe@x.example', 'a record of the domain itself first',
     values=dv('fail', policy='none', disp='none'))
# no record, records that are not right
auth(MSG.replace(b'joe@example.com', b'joe@norecord.example'), V4, 'mx', 'joe@x.example', 'no record',
     values=dv('none', policy='none'))
txt('_dmarc.two.example', 'v=DMARC1; p=reject')
txt('_dmarc.two.example', 'v=DMARC1; p=none')
auth(MSG.replace(b'joe@example.com', b'joe@two.example'), V4, 'mx', 'joe@x.example', 'two records are none', values=dv('none'))
txt('_dmarc.nop.example', 'v=DMARC1; rua=mailto:r@nop.example')
auth(MSG.replace(b'joe@example.com', b'joe@nop.example'), V4, 'mx', 'joe@x.example', 'no p= but rua=: p=none',
     values=dv('fail', policy='none'))
txt('_dmarc.nop2.example', 'v=DMARC1; p=everything')
auth(MSG.replace(b'joe@example.com', b'joe@nop2.example'), V4, 'mx', 'joe@x.example', 'p= not right, no rua=', values=dv('none'))
txt('_dmarc.late.example', 'p=reject; v=DMARC1')
auth(MSG.replace(b'joe@example.com', b'joe@late.example'), V4, 'mx', 'joe@x.example', 'v= not first', values=dv('none'))
txt('_dmarc.pct0.example', 'v=DMARC1; p=reject; pct=0')
auth(MSG.replace(b'joe@example.com', b'joe@pct0.example'), V4, 'mx', 'joe@x.example', 'pct=0: the next milder policy',
     values=dv('fail', policy='reject', pct=0, disp='quarantine'))
SPECIAL['_dmarc.tempd.example'] = 'servfail'
auth(MSG.replace(b'joe@example.com', b'joe@tempd.example'), V4, 'mx', 'joe@x.example', 'no answer for the record',
     values=dv('temperror'))
# From
auth(MSG.replace(b'From: Joe', b'From: a@b.example\r\nFrom: Joe'), V4, 'mx', 'joe@example.com', 'two From fields',
     values=dv('permerror'))
auth(MSG.replace(b'<joe@example.com>', b'<joe@example.com>, ann@other.example'), V4, 'mx', 'joe@example.com',
     'From of two domains', values=dv('permerror'))
auth(MSG.replace(b'<joe@example.com>', b'<joe@example.com>, ann@EXAMPLE.com'), V4, 'mx', 'joe@example.com',
     'From of two addresses of one domain', values=dv('pass'))
auth(MSG.replace(b'From: Joe SixPack <joe@example.com>\r\n', b''), V4, 'mx', 'joe@example.com', 'no From',
     values=dv('permerror'))
# organizational domains of the list
m4 = MSG.replace(b'joe@example.com', b'joe@shop.example.co.uk')
txt('_dmarc.example.co.uk', 'v=DMARC1; p=reject')
txt('bounces.example.co.uk', 'v=spf1 +all')
txt('evil.co.uk', 'v=spf1 +all')
ask(f'psl {PSL_PATH}', 'the list again', equal('10'))
auth(m4, V4, 'mx', 'joe@bounces.example.co.uk', 'aligned under co.uk', values=dv('pass', org='example.co.uk', spf='1'))
auth(m4, V4, 'mx', 'joe@evil.co.uk', 'not aligned: another domain under co.uk', values=dv('fail', spf='0'))
ask('nopsl', 'no list', equal('0'))
auth(m4, V4, 'mx', 'joe@evil.co.uk', 'without a list: co.uk is taken for the organizational domain', values=dv('none', org='co.uk'))
ask(f'psl {PSL_PATH}', 'the list once more', equal('10'))

# the field
sel_b = sign(MSG)
bb = sel_b.split(b'b=')[1][:12].decode()
# quoted when it is no token of RFC 2045: of the characters of base64, a
# token has + and has no / and no =
bb = f'"{bb}"' if re.search(r'[/=]', bb) else bb
auth(sel_b, V4, 'mx.example.com', 'joe@example.com', 'the field when all pass',
     field=('Authentication-Results: mx.receiver.test;|\tspf=pass smtp.mailfrom=example.com;|'
            f'\tdkim=pass header.d=example.com header.s=sel header.b={bb};|'
            '\tdmarc=pass (p=reject) header.from=example.com|'))
auth(MSG, '203.0.113.1', 'mx.example.com', 'joe@example.com', 'the field when all fail',
     field=('Authentication-Results: mx.receiver.test;|\tspf=fail reason="a term matched" smtp.mailfrom=example.com;|'
            '\tdkim=none;|\tdmarc=fail (p=reject) reason="neither SPF nor DKIM passed for a domain aligned with From" '
            'header.from=example.com|'))
auth(MSG, V4, 'helo.example', '', 'the field for a bounce', values=dv('fail'),
     field=None)
asks.append((asks[-1][0], 'DMARC: smtp.helo in the field for a bounce', lambda got: ('smtp.helo=helo.example;' in got, got)))
hostile = MSG.replace(b'From: Joe SixPack <joe@example.com>', b'From: "x;\\"y" <a@"we ird".example>')
auth(hostile, V4, 'mx', 'joe@example.com', 'a From that is no address', values=dv('permerror'))
inj = sign(MSG, s='se"l\\x(y)')
asks.append((f'auth {write("inj", inj)} {V4} mx joe@example.com', 'DMARC: a selector with quotes in the field',
             lambda got: ('header.s="se\\"l\\\\x(y)"' in got and 'dkim=permerror' in got, got)))

# taking out the fields of this server
m5 = (b'Authentication-Results: mx.receiver.test; spf=pass\r\nReceived: x\r\n'
      b'Authentication-Results: other.test; dkim=pass\r\nAuthentication-Results:  MX.Receiver.Test ;\r\n dkim=pass\r\n'
      b'From: a@b.example\r\n\r\nbody\r\n')
kept = b'Received: x\r\nAuthentication-Results: other.test; dkim=pass\r\nFrom: a@b.example\r\n\r\nbody\r\n'
ask(f'strip {write("strip", m5)} mx.receiver.test', 'the fields of this server taken out', equal(f'2 {h(kept)}'))

# === Signatures made: RSA and DKIM ===

# RSA against the openssl command, keys of PKCS #8 and of PKCS #1
for bits in (1024, 2048, 3072, 4096):
    pem = rsa_key(bits)[0]
    pkcs1 = os.path.join(work, f'rsa{bits}-pkcs1.pem')
    rsa_pkcs1(pem, pkcs1)
    for k, hash_ in enumerate((256, 384, 512)):
        data = bytes(rnd.randrange(256) for _ in range(rnd.randrange(1, 300)))
        digest = hashlib.new(f'sha{hash_}', data).digest()
        want = ossl('dgst', f'-sha{hash_}', '-sign', pem, data=data)
        for form, path in (('PKCS #8', pem), ('PKCS #1', pkcs1)):
            def test(got, want=want, bits=bits):
                w = got.split(' ')
                if bits in (2048, 4096) and w[0] == '0':
                    TIMES[bits] = w[1]
                return w[0] == '0' and w[2] == want.hex(), got[:80]
            ask(f'rsasign {path} {hash_} {digest.hex()}', f'RSA: {bits} bits, SHA-{hash_}, {form}, as openssl signs', test)
TIMES = {}
e3 = os.path.join(work, 'rsa-e3.pem')
ossl('genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048', '-pkeyopt', 'rsa_keygen_pubexp:3', '-out', e3)
digest = hashlib.sha256(b'e3').digest()
ask(f'rsasign {e3} 256 {digest.hex()}', 'RSA: a key with e = 3', equal('0 ' + 'X'))
asks[-1] = (asks[-1][0], asks[-1][1], lambda got, w=ossl('dgst', '-sha256', '-sign', e3, data=b'e3'): (got.split(' ')[0] == '0' and got.split(' ')[2] == w.hex(), got[:60]))
enc = os.path.join(work, 'rsa-enc.pem')
ossl('pkcs8', '-topk8', '-in', rsa_key(2048)[0], '-v2', 'aes-256-cbc', '-passout', 'pass:x', '-out', enc)
ask(f'rsasign {enc} 256 {digest.hex()}', 'RSA: an encrypted key is not read', lambda got: (got.startswith('-2 '), got))
ask(f'rsasign {write("junk.pem", b"not a key")} 256 {digest.hex()}', 'RSA: no PEM', lambda got: (got.startswith('-1 '), got))
ED_PKCS8 = bytes.fromhex('302e020100300506032b657004220420') + ED_SECRET
ED_PEM = write('ed.pem', b'-----BEGIN PRIVATE KEY-----\n' + base64.encodebytes(ED_PKCS8) + b'-----END PRIVATE KEY-----\n')
ask(f'rsasign {ED_PEM} 256 {digest.hex()}', 'RSA: a key of Ed25519 is no RSA key', lambda got: (got.startswith('-1 '), got))
broken = open(rsa_key(2048)[0], 'rb').read()
lines = broken.split(b'\n')
lines[5] = lines[5][:10] + b'*' + lines[5][11:]
broken_pem = write("broken.pem", b"\n".join(lines))
ask(f'rsasign {broken_pem} 256 {digest.hex()}', 'RSA: PEM that is not base64', lambda got: (got.startswith('-1 '), got))
ask(f'rsasign {rsa_key(2048)[0]} 256 {digest[:20].hex()}', 'RSA: a digest of the wrong length', lambda got: (got.startswith('-1 '), got))


def ref_verify(m, pub_alg, key):
    """The DKIM-Signature at the top of m checked here, in Python."""
    raws, body = split_message(m)
    sig = raws[0]
    value = sig.split(b':', 1)[1]
    tags = {}
    for part in value.split(b';'):
        if b'=' in part:
            k, v = part.split(b'=', 1)
            tags[k.strip().decode()] = re.sub(rb'[ \t\r\n]', b'', v).decode()
    if base64.b64decode(tags['bh']) != hashlib.sha256(canon_body(body, 'relaxed')).digest():
        return False
    data, used = b'', {0}
    for name in tags['h'].split(':'):
        for k in range(len(raws) - 1, -1, -1):
            if k not in used and raws[k].split(b':', 1)[0].strip().lower() == name.encode():
                used.add(k)
                data += canon_field(raws[k], 'relaxed')
                break
    data += canon_field(re.sub(rb'(;\s*b=)[^;]*', rb'\1', sig), 'relaxed')[:-2]
    s = base64.b64decode(tags['b'])
    if pub_alg == 'ed':
        return ed25519_ref.verify(ED_PUBLIC, hashlib.sha256(data).digest(), s)
    p = write('vdata', data)
    sp = write('vsig', s)
    pub = write('vpub.pem', ossl('pkey', '-in', key, '-pubout'))
    return subprocess.run([OSSL, 'dgst', '-sha256', '-verify', pub, '-signature', sp, p], capture_output=True).returncode == 0


SIGN_MSGS = [MSG, MSG.replace(b'\r\n', b'\n'), MSG.replace(b'To: ', b'To: x@y.example\r\nTo: '), MSG.split(b'\r\n\r\n')[0] + b'\r\n\r\n',
             b'From: a@example.com\r\nSubject: ' + b'long ' * 40 + b'\r\n\r\nbody  with   spaces \r\n\r\n\r\n']
for alg, pem, sel in (('rsa', rsa_key(2048)[0], 'sel'), ('ed', ED_PEM, 'ed')):
    for i, m in enumerate(SIGN_MSGS):
        def test(got, m=m, alg=alg, pem=pem, i=i):
            w = got.split(' ')
            if w[0] != '0':
                return False, got
            field = bytes.fromhex(w[1])
            signed = field + m.replace(b'\r\n', b'\n').replace(b'\n', b'\r\n')
            lines_ok = all(len(l) <= 78 for l in field.split(b'\r\n'))
            SIGNED.append((signed, alg))
            return ref_verify(signed, alg, pem) and lines_ok, field.decode()[:300]
        ask(f'sign {pem} example.com {sel} {NOW} {write(f"s{alg}{i}", m)}', f'DKIM signing, {alg}, message {i}, checked by the reference', test)
SIGNED = []
nofrom = write("nofrom", b"To: a@b.example\r\n\r\nx\r\n")
ask(f'sign {rsa_key(2048)[0]} example.com sel {NOW} {nofrom}', 'DKIM signing: no From',
    lambda got: (got.startswith('-1 '), got))
ask(f'sign {rsa_key(768)[0]} example.com sel {NOW} {write("k768m", MSG)}', 'DKIM signing: a key below 1024 bits',
    lambda got: (got.startswith('-9 '), got))
ask(f'sign {enc} example.com sel {NOW} {write("encm", MSG)}', 'DKIM signing: an encrypted key',
    lambda got: (got.startswith('-9 '), got))
ask(f'sign {ED_PEM} bad..domain sel {NOW} {write("baddom", MSG)}', 'DKIM signing: a domain that is no name',
    lambda got: (got.startswith('-9 '), got))

# === Damage at random ===

base = sign(sign(MSG, alg='ed', s='ed', fold=True), l=40, i='joe@example.com', t=NOW - 5, x=NOW + 1000)
damaged = 0
for k in range(150):
    m = bytearray(base)
    for _ in range(rnd.randrange(1, 6)):
        how = rnd.randrange(4)
        at = rnd.randrange(len(m))
        if how == 0:
            m[at] = rnd.choice(b' \t\r\n;=:@<>"()\\,ab\x00\xff')
        elif how == 1:
            del m[at:at + rnd.randrange(1, 40)]
        elif how == 2:
            m[at:at] = bytes(rnd.choice(b' \t\r\n;=:bhdsvBH') for _ in range(rnd.randrange(1, 8)))
        else:
            m = m[:at]
    p = write(f'r{k}', bytes(m))
    asks.append((f'dkim {p} {NOW} 4', f'DKIM: damaged message {k}', lambda got: (re.fullmatch(r'\d( \S+)*', got) is not None, got[:200])))
    asks.append((f'addrs {h(bytes(m[:300]))}', f'addresses of damaged bytes {k}', lambda got: (re.fullmatch(r'-?\d+( \S+)*', got) is not None, got[:200])))
    asks.append((f'auth {p} {V4} mx joe@example.com', f'all checks of damaged message {k}', lambda got: (got.startswith('Authentication-Results: '), got[:200])))

# === Run ===

p = subprocess.run([prog], input='\n'.join(a for a, _, _ in asks) + '\n', capture_output=True, text=True, timeout=600)
out = p.stdout.split('\n')[:-1]
check('the program ends well', p.returncode == 0, str(p.returncode) + p.stderr[-500:])
check('as many answers', len(out) == len(asks), f'{len(out)} {len(asks)}')
for got, (line, name, test) in zip(out, asks):
    ok, more = test(got)
    check(name, ok, more)
# what lib/dkim.al signed, checked by lib/dkim.al
if SIGNED:
    lines2, want2 = [], []
    for k, (m, alg) in enumerate(SIGNED):
        lines2.append(f'dkim {write(f"back{k}", m)} {NOW + 10} 4')
        changed = write(f"backx{k}", m.replace(b"Subject:", b"Subject: X"))
        lines2.append(f'dkim {changed} {NOW + 10} 4')
    p2 = subprocess.run([prog], input=CONF + '\n' + '\n'.join(lines2) + '\n', capture_output=True, text=True, timeout=120)
    o2 = p2.stdout.split('\n')[1:]
    for k in range(len(SIGNED)):
        good, bad = (o2[2 * k] if 2 * k < len(o2) else ''), (o2[2 * k + 1] if 2 * k + 1 < len(o2) else '')
        hasfrom = True
        check(f'DKIM signing: signed message {k} checked by lib/dkim.al', good.startswith('1 pass,'), good[:120])
        check(f'DKIM signing: signed message {k} changed fails', bad.startswith('1 fail,') or b'Subject:' not in SIGNED[k][0], bad[:120])
if TIMES:
    print('mailauth: an RSA signature takes ' + ', '.join(f'{v} us with {k} bits' for k, v in sorted(TIMES.items())))
shutil.rmtree(work, ignore_errors=True)
if fails:
    print(f'{fails} of {count} checks of the checks of mail failed')
    sys.exit(1)
print(f'mailauth: {count} checks passed')
