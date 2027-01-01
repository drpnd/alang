#!/usr/bin/env python3
"""Check lib/mime.al (lib/tests/mime_test.al) against Python's email
package: the trees of parts of messages written by hand (the examples of
RFC 2046, nested multiparts, message/rfc822, digests, boundaries with
padding and without their end, lines in LF alone) and of random messages
that Python writes; the bodies without base64 and quoted-printable; the
texts in their charsets; the names of files in the parameters of RFC 2231
and in encoded words; header fields with the encoded words of RFC 2047
(the examples of its section 8, and ISO-2022-JP in words that are each
whole or in pieces of one text, in fields, names of files and the
pieces of RFC 2231); messages written by lib/mime.al, read
back by Python; the bounds of parts and depth; and messages damaged at
random, which must give a tree and no crash.

    mime_check.py PROGRAM [ARGUMENTS...]     (deno run -A web_run.js mime.wasm
                                              for the web)"""
import base64, email, email.header, email.policy, email.utils, os, quopri, random, re, subprocess, sys, tempfile
import atexit, shutil
from email.message import EmailMessage

prog = sys.argv[1:]
fails = count = 0
rnd = random.Random(2045)
work = tempfile.mkdtemp()
atexit.register(shutil.rmtree, work, ignore_errors=True)
h = lambda b: (b.encode() if isinstance(b, str) else b).hex() or '-'
unh = lambda s: b'' if s == '-' else bytes.fromhex(s)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL mime: {name} {more}')


def write(name, data):
    p = os.path.join(work, name)
    with open(p, 'wb') as f:
        f.write(data)
    return p


asks = []      # (command, name, test of the lines of its answer)


def ask(cmd, name, test, lines=1):
    asks.append((cmd, name, test, lines))


# === Trees against Python ===

def py_parts(raw):
    m = email.message_from_bytes(raw, policy=email.policy.default)
    out = []
    for p in m.walk():
        d = {'type': p.get_content_type(), 'multi': p.is_multipart() or p.get_content_maintype() == 'message' and isinstance(p.get_payload(), list)}
        cs = p.get_param('charset')
        if isinstance(cs, tuple):
            cs = email.utils.collapse_rfc2231_value(cs)
        d['charset'] = (cs or '').lower()
        d['filename'] = p.get_filename() or ''
        if not d['multi']:
            d['body'] = p.get_payload(decode=True)
            d['cte'] = p.get('content-transfer-encoding', '7bit').strip().lower()
        out.append(d)
    return out


def tree_test(raw, name, texts=True):
    want = py_parts(raw)

    def test(lines):
        head = lines[0].split(' ')
        got = [l.split(' ') for l in lines[1:-1]]
        ok = head[0] == 'tree' and int(head[1]) == len(want) and len(got) == len(want)
        more = f'{len(got)} parts, Python {len(want)}'
        for g, w in zip(got, want):
            if not ok:
                break
            ty, cs, fn = unh(g[4]).decode(), unh(g[5]).decode().lower(), unh(g[6]).decode()
            if ty != w['type'] or cs != w['charset'] or fn != w['filename']:
                ok, more = False, f'{(ty, cs, fn)} != {(w["type"], w["charset"], w["filename"])}'
            elif not w['multi'] and w['body'] is not None:
                body = unh(g[11])
                wb = w['body']
                if w['cte'] == 'quoted-printable':
                    body, wb = body.replace(b'\r\n', b'\n'), wb.replace(b'\r\n', b'\n')
                if body != wb:
                    ok, more = False, f'{ty}: body {body[:80]!r} != {wb[:80]!r}'
        return ok, more
    ask(f'parse {write("t" + str(len(asks)), raw)}', 'tree: ' + name, test, 'tree')


RFC2046 = b'''From: Nathaniel Borenstein <nsb@bellcore.com>
To: Ned Freed <ned@innosoft.com>
Date: Sun, 21 Mar 1993 23:56:48 -0800 (PST)
Subject: Sample message
MIME-Version: 1.0
Content-type: multipart/mixed; boundary="simple boundary"

This is the preamble.  It is to be ignored, though it
is a handy place for composition agents to include an
explanatory note to non-MIME conformant readers.

--simple boundary

This is implicitly typed plain US-ASCII text.
It does NOT end with a linebreak.
--simple boundary
Content-type: text/plain; charset=us-ascii

This is explicitly typed plain US-ASCII text.
It DOES end with a linebreak.

--simple boundary--

This is the epilogue.  It is also to be ignored.
'''
tree_test(RFC2046, 'the example of RFC 2046 with LF alone')
tree_test(RFC2046.replace(b'\n', b'\r\n'), 'the example of RFC 2046 with CR LF')

NESTED = b'''From: a@example.com
To: b@example.org
Subject: nested
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary=outer

--outer
Content-Type: multipart/alternative; boundary="inner (x)"

--inner (x)
Content-Type: text/plain; charset=utf-8
Content-Transfer-Encoding: quoted-printable

Caf=C3=A9 =E2=82=AC soft=
 break and a long line that goes on=
 and on
--inner (x)
Content-Type: text/html; charset="UTF-8"
Content-Transfer-Encoding: base64

PGI+Q2Fmw6k8L2I+Cg==
--inner (x)--
--outer
Content-Type: application/octet-stream; name="data.bin"
Content-Disposition: attachment; filename="data.bin"
Content-Transfer-Encoding: base64

AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8g
ISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+P0BB
--outer
Content-Type: message/rfc822

From: c@example.net
Subject: inner message
Content-Type: multipart/mixed; boundary=deep

--deep
Content-Type: text/plain

inside
--deep
Content-Type: image/png
Content-Transfer-Encoding: base64
Content-Disposition: inline; filename*=utf-8''%E7%94%BB%E5%83%8F.png

iVBORw0KGgo=
--deep--
--outer
Content-Type: multipart/digest; boundary=dig

--dig

From: d1@example.com
Subject: one

first
--dig

From: d2@example.com
Subject: two

second
--dig--
--outer--
'''
tree_test(NESTED.replace(b'\n', b'\r\n'), 'nested parts, a message, a digest')
tree_test(NESTED, 'nested parts with LF alone')
tree_test(NESTED.replace(b'\n', b'\r\n').replace(b'--outer--\r\n', b''), 'no last boundary')
tree_test(b'Content-Type: multipart/mixed; boundary=b\r\n\r\n--b \t \r\nContent-Type: text/plain\r\n\r\npadded\r\n--b--  \r\n',
          'boundaries with transport padding')
tree_test(b'Content-Type: multipart/mixed\r\n\r\n--x\r\n\r\nno boundary parameter\r\n--x--\r\n', 'a multipart without a boundary')
tree_test(b'Content-Type: garbage\r\n\r\ntext\r\n', 'a Content-Type that is not one')
tree_test(b'Subject: none\r\n\r\nplain\r\n', 'no Content-Type')
tree_test(b'Content-Type: TEXT/Plain; CHARSET=ISO-8859-1\r\nContent-Transfer-Encoding: Quoted-Printable\r\n\r\nk=E4se=\r\n=3D\r\n',
          'names in upper case')

# names of files
FILES = [
    ('application/pdf; name="plain.pdf"', 'attachment; filename="plain.pdf"'),
    ('application/pdf', "attachment; filename*=utf-8''%E6%97%A5%E6%9C%AC%E8%AA%9E.pdf"),
    ('application/pdf', "attachment; filename*0*=utf-8''%E6%97%A5; filename*1*=%E6%9C%AC; filename*2=\".pdf\""),
    ('application/pdf', "attachment; filename*1=\"b.txt\"; filename*0=\"a\""),
    ('application/pdf', "attachment; filename*=iso-8859-1'en'caf%E9.txt"),
    ('application/pdf; name="=?UTF-8?B?5pel5pys6Kqe?=.pdf"', 'attachment'),
    ('application/pdf', 'attachment; filename="=?UTF-8?B?5pel5pys6Kqe?=.pdf"'),
    ('application/pdf', 'attachment (a comment); filename = "with spaces.txt" (another)'),
    ('application/pdf', 'attachment; filename="q\\"uote.txt"'),
    ('application/pdf; name=old.pdf', 'attachment; filename=new.pdf'),
]
for ct, cd in FILES:
    raw = (f'Content-Type: multipart/mixed; boundary=b\r\n\r\n--b\r\nContent-Type: {ct}\r\n'
           f'Content-Disposition: {cd}\r\nContent-Transfer-Encoding: base64\r\n\r\naGVsbG8=\r\n--b--\r\n').encode()
    tree_test(raw, f'the name of a file: {cd}')

# charsets
TEXTS = [('utf-8', 'Grüße, 日本語, 한국어, 中文 😀'), ('iso-2022-jp', 'こんにちは、世界。カタカナ'), ('shift_jis', '日本語のテキスト ｶﾀｶﾅ'),
         ('euc-jp', '日本語のテキスト'), ('euc-kr', '한국어 텍스트'), ('gb2312', '中文文本'), ('gbk', '中文文本'), ('gb18030', '中文 € 文本'),
         ('big5', '中文文本'), ('koi8-r', 'Русский текст'), ('windows-1251', 'Русский текст'), ('iso-8859-2', 'Žluťoučký kůň'),
         ('iso-8859-7', 'Ελληνικά'), ('windows-1252', 'naïve café “quotes”'), ('us-ascii', 'plain text')]


def text_message(cs, text, cte):
    """A message whose text is in the charset cs with the encoding cte,
    written here: what set_content of the email package writes depends on
    the version of Python (a newer one writes a text in shift_jis or euc-jp
    as ISO-2022-JP, and fails on what that charset does not have)."""
    if cte == 'base64':
        body = base64.encodebytes((text + '\r\n').encode(cs)).replace(b'\n', b'\r\n')
    elif cte == 'quoted-printable':
        body = quopri.encodestring((text + '\n').encode(cs)).replace(b'\n', b'\r\n')
    else:
        body = (text + '\r\n').encode(cs)
        if cs == 'iso-2022-jp':
            cte = '7bit'
    return (f'Subject: charset\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset="{cs}"\r\n'
            f'Content-Transfer-Encoding: {cte}\r\n\r\n').encode() + body


for cs, text in TEXTS:
    for cte in ('8bit', 'base64', 'quoted-printable'):
        raw = text_message(cs, text, cte)

        def test(lines, want=text, cs=cs):
            g = lines[1].split(' ')
            got = unh(g[13]).decode('utf-8', 'replace').replace('\r\n', '\n')
            return lines[0].startswith('tree 1') and g[12] == '0' and got == want + '\n', f'{g[12]} {got!r}'
        ask(f'parse {write("c" + str(len(asks)), raw)}', f'text in {cs}, {cte}', test, 'tree')
raw = b'Content-Type: text/plain; charset=x-unknown\r\n\r\ntext\r\n'
ask(f'parse {write("unk", raw)}', 'a charset that is not known', lambda l: (l[1].split(' ')[12] == '-1' and l[1].split(' ')[13] == '-', l[1]), 'tree')
raw = b'Content-Type: text/plain\r\n\r\ncaf\xe9\r\n'
ask(f'parse {write("nocs", raw)}', 'a text without a charset is US-ASCII, windows-1252',
    lambda l: (unh(l[1].split(' ')[13]) == 'café\r\n'.encode(), l[1]), 'tree')
raw = b'Content-Type: text/plain; charset=utf-8\r\n\r\nbad \xff\xfe utf-8\r\n'
ask(f'parse {write("badu8", raw)}', 'UTF-8 that is not right', lambda l: (l[1].split(' ')[12] == '2', l[1]), 'tree')

# random messages that Python writes
WORDS = ['alpha', 'beta', 'Grüße', '日本語', '😀', 'line\nbreak', 'x' * 120, '=?not?a?word?=', '--', 'a.b@c']
def rtext():
    return ' '.join(rnd.choice(WORDS) for _ in range(rnd.randrange(1, 30))) + '\n'

def rmsg(depth=0):
    m = EmailMessage(policy=email.policy.SMTP)
    m['From'] = 'Ann <ann@example.com>'
    m['Subject'] = rtext().strip().replace('\n', ' ')[:60]
    m.set_content(rtext(), cte=rnd.choice(['quoted-printable', 'base64', '8bit']))
    if rnd.randrange(2):
        m.add_alternative('<p>' + rtext() + '</p>', subtype='html')
    for _ in range(rnd.randrange(0, 4)):
        k = rnd.randrange(4)
        if k == 0:
            m.add_attachment(bytes(rnd.randrange(256) for _ in range(rnd.randrange(0, 3000))), maintype='application',
                             subtype='octet-stream', filename=rnd.choice(['a.bin', 'ファイル.bin', 'with space.bin', 'naïve.bin']))
        elif k == 1:
            m.add_attachment(('<p>' + rtext() + '</p>').encode(), maintype='text', subtype='html', filename='page.html')
        elif k == 2 and depth < 2:
            m.add_attachment(rmsg(depth + 1))
        else:
            m.add_attachment(rtext(), subtype='plain', filename='notes.txt')
    return m


for i in range(40):
    tree_test(rmsg().as_bytes(), f'random message {i}')

# === Header fields ===

def field_test(value, name):
    raw = b'Subject: ' + value + b'\r\n\r\n'
    want = str(email.header.make_header(email.header.decode_header(value.replace(b'\r\n', b'').decode('latin-1'))))

    def test(lines):
        g = lines[0].split(' ')
        return g[0] == '1' and unh(g[1]).decode() == want, f'{unh(g[1]).decode()!r} != {want!r}'
    ask(f'field {write("f" + str(len(asks)), raw)} subject', 'field: ' + name, test)


for v, name in [
    (b'=?ISO-8859-1?Q?a?=', 'RFC 2047 8: (a)'), (b'=?ISO-8859-1?Q?a?= b', 'a b'),
    (b'=?ISO-8859-1?Q?a?= =?ISO-8859-1?Q?b?=', 'ab'), (b'=?ISO-8859-1?Q?a?=  =?ISO-8859-1?Q?b?=', 'ab, two spaces'),
    (b'=?ISO-8859-1?Q?a?=\r\n    =?ISO-8859-1?Q?b?=', 'ab, folded'), (b'=?ISO-8859-1?Q?a_b?=', 'a_b'),
    (b'=?ISO-8859-1?Q?a?= =?ISO-8859-2?Q?_b?=', 'two charsets'),
    (b'=?ISO-2022-JP?B?GyRCJDMkcyRLJEEkTxsoQg==?=', 'ISO-2022-JP'),
    (b'=?UTF-8?B?5pel5pys?= =?UTF-8?B?6Kqe?=', 'UTF-8 in two words'),
    (b'=?UTF-8?B?5pel5pys6A==?= =?UTF-8?B?qp4=?=', 'a character split between two words'),
    (b'Re: =?utf-8?q?caf=C3=A9?= and more', 'text around a word'),
    (b'plain subject', 'no word'), (b'=?utf-8?q?=E3=81=82?= =?iso-8859-1?q?=E9?=', 'two charsets in a row'),
]:
    field_test(v, name)
p_fu = write("fu", "Subject: 日本語 plain\r\n\r\n".encode())
ask(f'field {p_fu} subject', 'field: UTF-8 in a header (RFC 6532)',
    lambda l: (l[0] == '1 ' + h('日本語 plain'), l[0]))
p_fx = write("fx", b"Subject: =?x-unknown?Q?abc?= ok\r\n\r\n")
ask(f'field {p_fx} subject', 'field: a charset that is not known stays',
    lambda l: (l[0] == '1 ' + h('=?x-unknown?Q?abc?= ok'), l[0]))
p_fn = write("fn", b"Subject: x\r\n\r\n")
p_wt = write("wt", b"Subject: =?utf-8?Q?=E2=82=AC?=100\r\n\r\n")
ask(f'field {p_wt} subject', 'field: a word with text right after it', lambda l: (l[0] == '1 ' + h('€100'), l[0]))
ask(f'field {p_fn} from', 'field: none', lambda l: (l[0] == '0 -', l[0]))
# ISO-2022-JP in more than one word: each word whole in itself, going back
# to ASCII at its end (the subject of request 69), or one text cut in pieces


def jis(s):
    return s.encode('iso-2022-jp')


def b_word(raw, cs='ISO-2022-JP'):
    return b'=?' + cs.encode() + b'?B?' + base64.b64encode(raw) + b'?='


def words_is(value, want, name, python=True):
    p = write('j' + str(len(asks)), b'Subject: ' + value + b'\r\n\r\n')
    ask(f'field {p} subject', 'field: ' + name, lambda l, want=want: (l[0] == '1 ' + h(want), unh(l[0].split(' ')[1]).decode('utf-8', 'replace')))
    if python:
        field_test(value, name + ' (as Python reads it)')


REQ69 = b'=?ISO-2022-JP?B?GyRCREJCXzdATHMkTjdvGyhC?=\r\n =?ISO-2022-JP?B?GyRCIUo/XkxMJEskRCQkJEYhSxsoQg==?='
words_is(REQ69, '賃貸契約の件（図面について）', 'ISO-2022-JP in two words that are whole')
words_is(b' '.join(b_word(jis(s)) for s in ['賃貸契約の件', '（図面について）', 'と別紙の件']), '賃貸契約の件（図面について）と別紙の件', 'ISO-2022-JP in three words')
words_is(b_word(jis('Re: ')) + b' ' + b_word(jis('賃貸契約の件')) + b'\r\n\t' + b_word(jis('（図面）')), 'Re: 賃貸契約の件（図面）', 'ISO-2022-JP: a word of ASCII alone before them')
whole = jis('日本語の件名です')
words_is(b_word(whole[:7]) + b' ' + b_word(whole[7:14]) + b' ' + b_word(whole[14:]), '日本語の件名です', 'ISO-2022-JP cut in the middle of characters')
words_is(b_word(jis('件名')[:-3]) + b' ' + b_word(jis('の続き')), '件名の続き', 'ISO-2022-JP: a word that does not go back to ASCII')
words_is(b_word(jis('件名')) + b' ' + b_word(jis('abc')) + b' ' + b_word(jis('続き')), '件名abc続き', 'ISO-2022-JP: a word of ASCII between them')
words_is(b_word(jis('件名')) + b' plain ' + b_word(jis('続き')), '件名 plain 続き', 'ISO-2022-JP: text between two words')
words_is(b_word(jis('件名')) + b' ' + b_word(jis('続き'), 'iso-2022-jp') + b' ' + b_word('の件'.encode(), 'UTF-8'), '件名続きの件', 'ISO-2022-JP, in another case, then UTF-8')
# a step back to ASCII inside one word followed by another step is still an
# error, as the Encoding Standard says (Python lets it pass)
words_is(b_word(b'\x1b$B7oL>\x1b(B\x1b$B\x21\x21\x1b(B'), '件名\ufffd\u3000', 'ISO-2022-JP: two steps in a row inside one word', python=False)
# the name of a file in such words, in a parameter and in a part
fname = b'"' + b_word(jis('賃貸契約書')) + b'\r\n ' + b_word(jis('（図面）.pdf')) + b'"'
ask(f'param {h(b"attachment; filename=" + fname)} filename', 'param: a name in two words of ISO-2022-JP',
    lambda l: (l[0] == '1 ' + h('賃貸契約書（図面）.pdf'), l[0]))
pct = lambda raw: ''.join(f'%{c:02X}' for c in raw).encode()
rfc2231 = b"attachment; filename*0*=iso-2022-jp''" + pct(jis('賃貸契約書')) + b'; filename*1*=' + pct(jis('（図面）')) + b'; filename*2=.pdf'
ask(f'param {h(rfc2231)} filename', 'param: pieces of RFC 2231 in ISO-2022-JP, each whole',
    lambda l: (l[0] == '1 ' + h('賃貸契約書（図面）.pdf'), l[0]))
JISFILE = (b'From: a@example.jp\r\nSubject: ' + REQ69 + b'\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=b\r\n\r\n'
           b'--b\r\nContent-Type: text/plain; charset=iso-2022-jp\r\n\r\n' + jis('図面を送ります。') + b'\r\n'
           b'--b\r\nContent-Type: application/pdf; name=' + fname + b'\r\nContent-Disposition: attachment; filename=' + fname +
           b'\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERg==\r\n--b--\r\n')


def jis_tree(lines):
    parts = [l.split(' ') for l in lines[1:-1]]
    ok = len(parts) == 3 and unh(parts[2][6]).decode() == '賃貸契約書（図面）.pdf' and unh(parts[1][-1]) == '図面を送ります。'.encode()
    return ok, [unh(p[6]).decode('utf-8', 'replace') for p in parts]


ask(f'parse {write("jt", JISFILE)}', 'tree: the name of a file in two words of ISO-2022-JP', jis_tree, 'tree')
ask(f'field {write("jf", JISFILE)} subject', 'field: the subject of that mail', lambda l: (l[0] == '1 ' + h('賃貸契約の件（図面について）'), l[0]))

names_v = h(b'=?UTF-8?B?5bGx55Sw?= <y@example.jp>, "Lee, Ann" <a@x.example>, b@y.example')
names_w = '3 ' + h('山田\nLee, Ann\n\n')
ask(f'names {names_v}', 'display names decoded', lambda l: (l[0] == names_w, l[0]))

# parameters
for v, name, want in [
    (b'text/plain; charset="utf-8"', 'charset', 'utf-8'),
    (b'text/plain; CHARSET = utf-8 (a comment)', 'charset', 'utf-8'),
    (b"attachment; filename*=UTF-8''%E2%82%AC%20rates.txt", 'filename', '€ rates.txt'),
    (b"attachment; filename*0=\"long\"; filename*1=\"name\"; filename*2=\".txt\"", 'filename', 'longname.txt'),
    (b"attachment; filename*0*=utf-8'ja'%E6%97%A5; filename*1=x; filename*2*=%E6%9C%AC", 'filename', '日x本'),
    (b'multipart/mixed; boundary="=_a;b"; other=1', 'boundary', '=_a;b'),
    (b'text/plain; charset=utf-8', 'name', None),
    (b'attachment; filename="a"; filename*=utf-8\'\'b', 'filename', 'b'),
]:
    ask(f'param {h(v)} {name}', f'param: {v!r}', lambda l, want=want: (l[0] == ('0 -' if want is None else '1 ' + h(want)), l[0]))

# quoted-printable and base64
for v, want, errors in [
    (b'a=3Db=\r\nc\r\nd  \r\n', b'a=bc\r\nd\r\n', 0), (b'=E3=81=82', '\u3042'.encode(), 0), (b'=e3=81=82', '\u3042'.encode(), 0),
    (b'bad =G1 and = end', b'bad =G1 and = end', 2), (b'soft at the end=', b'soft at the end', 0), (b'', b'', 0)]:
    ask(f'qp {h(v)}', f'qp: {v!r}', lambda l, want=want, errors=errors: (l[0] == f'{errors} {h(want)}', l[0]))
for v, want, errors in [(b'aGVs\r\nbG8=', b'hello', 0), (b'aGVs*bG8', b'hello', 1), (b'aGVsbG8=junk', b'hello', 0)]:
    ask(f'b64 {h(v)}', f'base64: {v!r}', lambda l, want=want, errors=errors: (l[0] == f'{errors} {h(want)}', l[0]))

# dates
import datetime
for t in [0, 1798113600, 951782400, 4102444799, 1709208000]:
    want = email.utils.format_datetime(datetime.datetime.fromtimestamp(t, datetime.timezone.utc))
    ask(f'date {t}', f'date of {t}', lambda l, want=want: (l[0] == want, l[0]))

# === Writing ===

def write_test(spec, name, test):
    ask(f'write {write("w" + str(len(asks)), spec.encode())}', 'write: ' + name, test)


def read_back(line):
    raw = unh(line)
    return raw, email.message_from_bytes(raw, policy=email.policy.default)


def lines_ok(raw):
    head, _, body = raw.partition(b'\r\n\r\n')
    bare = re.search(rb'(?<!\r)\n', raw) is not None
    long_head = [l for l in head.split(b'\r\n') if len(l) > 78]
    long_body = [l for l in raw.split(b'\r\n') if len(l) > 78 and not l.startswith(b'<')]
    return not bare and not long_head and not long_body, (bare, long_head[:2], long_body[:2])


SUBJECTS = ['Hello', '日本語の件名がとても長い場合でもきちんと折り返されること 😀 そして続く', 'café ' * 30, '=?utf-8?q?x?= looks like a word', 'a' * 200]
for s in SUBJECTS:
    body_h = h('本文です。\nline two\n')
    spec = f'set Subject {h(s)}\nto From {h("山田 太郎")} yamada example.jp\nto To - bob example.net\nto To {h("Lee, Ann")} ann example.org\ntext plain {body_h}\n'

    def test(lines, s=s):
        raw, m = read_back(lines[0])
        ok, more = lines_ok(raw)
        addrs = m['To'].addresses
        ok = ok and str(m['Subject']) == s and m['From'].addresses[0].display_name == '山田 太郎' and m['From'].addresses[0].addr_spec == 'yamada@example.jp'
        ok = ok and [a.addr_spec for a in addrs] == ['bob@example.net', 'ann@example.org'] and addrs[1].display_name == 'Lee, Ann'
        ok = ok and m.get_content().replace('\r\n', '\n') == '本文です。\nline two\n' and m['Message-ID'].endswith('@example.org>') and m['Date'] is not None
        return ok, (more, str(m['Subject'])[:60], raw[:300])
    write_test(spec, f'subject {s[:20]!r}', test)

files = [('report.pdf', bytes(range(256)) * 9), ('日本語のファイル名.pdf', b'%PDF-1.4 ' + bytes(rnd.randrange(256) for _ in range(5000))),
         ('a very long file name that goes on and on and on, with a comma; and a semicolon.txt', b'text'), ('', b'no name')]
spec = 'set Subject ' + h('files') + '\nset From ' + h('a@example.com') + '\nalt ' + h('plain\n') + ' ' + h('<p>html</p>\n') + '\n'
for n, d in files:
    spec += f'file application/pdf {h(n)} {h(d)}\n'
spec += f'inline image/png {h("i.png")} {h(b"PNG")}\n'


def test_files(lines):
    raw, m = read_back(lines[0])
    ok, more = lines_ok(raw)
    parts = list(m.iter_attachments())
    got = [(p.get_filename() or '', p.get_payload(decode=True)) for p in parts]
    types = [p.get_content_type() for p in m.walk()]
    ok = ok and got[:4] == files and types[:4] == ['multipart/mixed', 'multipart/alternative', 'text/plain', 'text/html']
    ok = ok and m.get_body(('plain',)).get_content() == 'plain\r\n' and parts[4].get_content_disposition() == 'inline'
    return ok, (more, [g[0] for g in got], types)


write_test(spec, 'files and alternatives', test_files)
write_test('set Subject ' + h('dot') + '\ntext plain ' + h('.\n.. two\nFrom here\n' + 'x' * 2000 + '\n  trailing  \n') + '\n', 'text that needs quoted-printable',
           lambda l: (read_back(l[0])[1].get_content() == '.\r\n.. two\r\nFrom here\r\n' + 'x' * 2000 + '\r\n  trailing  \r\n' and lines_ok(read_back(l[0])[0])[0], l[0][:200]))
write_test('set X-Note ' + h('line\r\nInjected: yes') + '\n', 'a value with the end of a line',
           lambda l: (b'\r\nInjected:' not in read_back(l[0])[0], read_back(l[0])[0][:300]))
write_test('set Date ' + h('Mon, 1 Jan 2024 00:00:00 +0000') + '\n', 'a Date that is set',
           lambda l: (read_back(l[0])[0].count(b'Date:') == 1, l[0][:200]))

# === Bounds ===

deep = b'Subject: deep\r\n'
for i in range(30):
    deep += f'Content-Type: multipart/mixed; boundary=b{i}\r\n\r\n--b{i}\r\n'.encode()
deep += b'Content-Type: text/plain\r\n\r\nbottom\r\n'
ask(f'parse {write("deep", deep)}', 'bounds: 30 deep stops at 20',
    lambda l: (l[0].startswith('tree 21 ') and int(l[0].split(' ')[2]) > 0, l[0]), 'tree')
many = b'Content-Type: multipart/mixed; boundary=b\r\n\r\n' + b''.join(b'--b\r\n\r\npart\r\n' for _ in range(2000)) + b'--b--\r\n'
ask(f'parse {write("many", many)}', 'bounds: 2000 parts stop at 1000',
    lambda l: (l[0].startswith('tree 1000 ') and int(l[0].split(' ')[2]) > 0, l[0]), 'tree')
ask(f'parsemax {write("few", many)} 5 1', 'bounds: 5 parts',
    lambda l: (l[0].startswith('tree 5 '), l[0]), 'tree')

# === Damage ===

bases = [NESTED.replace(b'\n', b'\r\n'), RFC2046, rmsg().as_bytes()]
for k in range(200):
    m = bytearray(rnd.choice(bases))
    for _ in range(rnd.randrange(1, 8)):
        at = rnd.randrange(len(m))
        how = rnd.randrange(4)
        if how == 0:
            m[at] = rnd.choice(b'-=?\r\n;"\\()<>:*%\'\x00\xff abB')
        elif how == 1:
            del m[at:at + rnd.randrange(1, 50)]
        elif how == 2:
            m[at:at] = rnd.choice([b'--outer\r\n', b'=?utf-8?B?', b'?=', b'filename*0*=', b'\r\n\r\n', b'boundary=', b'{9999}'])
        else:
            m = m[:at]
    p = write(f'r{k}', bytes(m))
    ask(f'parse {p}', f'damaged message {k}', lambda l: (l[0].startswith('tree ') and l[-1] == 'end', l[0]), 'tree')
    ask(f'field {p} subject', f'the subject of damaged message {k}', lambda l: (re.fullmatch(r'[01] \S+', l[0]) is not None, l[0]))

# === Run ===

proc = subprocess.run(prog, input='\n'.join(a[0] for a in asks) + '\n', capture_output=True, text=True, timeout=600)
out = proc.stdout.split('\n')
check('the program ends well', proc.returncode == 0, str(proc.returncode) + proc.stderr[-400:])
at = 0
for cmd, name, test, lines in asks:
    if lines == 'tree':
        end = at
        while end < len(out) and out[end] != 'end':
            end += 1
        got = out[at:end + 1]
        at = end + 1
    else:
        got = out[at:at + lines]
        at += lines
    if not got or (lines == 'tree' and got[-1] != 'end'):
        check(name, False, 'no answer')
        continue
    try:
        ok, more = test(got)
    except Exception as e:
        ok, more = False, f'{e!r} {got[:2]}'
    check(name, ok, more)
if fails:
    print(f'{fails} of {count} checks of lib/mime.al failed')
    sys.exit(1)
print(f'mime: {count} checks passed')
