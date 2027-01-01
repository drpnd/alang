#!/usr/bin/env python3
"""Check lib/mailtext.al (lib/tests/mailtext_test.al): the dates of mails
against Python's email.utils, also in their old forms and for dates that
are none; the days of dates and their names against datetime; the fields
of messages that Python's email package writes (encoded words, addresses,
message ids, the charsets of Japan, parts in base64 and
quoted-printable); the text of mails of every build (plain, HTML alone,
both, with files on them, a mail in a mail, a text without a charset,
parts one after the other and among pictures, alternatives as the mail
programs write them, a related part's root, a list's line under a page,
a mail on a mail with no text of its own, digests);
the text of HTML written by hand against what a person reads there; what
a mail quotes, in the ways the mail programs write it; what is left out
of fields and texts because it cannot be seen or steers a terminal; the
bounds; and messages cut and damaged at random, which must give text in
UTF-8 and no crash.

    mailtext_check.py PROGRAM"""
import datetime, email.utils, json, random, subprocess, sys
from email.message import EmailMessage

prog = sys.argv[1:]
fails = count = 0
rnd = random.Random(5322)
h = lambda b: (b.encode() if isinstance(b, str) else b).hex() or '-'
unh = lambda s: b'' if s == '-' else bytes.fromhex(s)
asks = []       # (the command, what it is, the test of its answer)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL mailtext: {name} {str(more)[:600]}')


def ask(cmd, name, test):
    asks.append((cmd, name, test))


def text_is(want):
    return lambda out: (unh(out).decode() == want, repr(unh(out).decode()))


def read(msg, name, test, max=100000):
    """mailtext_read of the bytes msg; test gets the fields."""
    def t(out):
        try:
            m = json.loads(out)
        except ValueError:
            return False, out[:300]
        r = test(m)
        return (r, m) if isinstance(r, bool) else r
    ask(f'read {h(msg)} {max}', name, t)


# === Dates ===

def date_is(v, t, zone):
    ask(f'date {h(v)}', f'date {v!r}', lambda out: (out == f'{t} {zone}', (out, t, zone)))


def py_date(v):
    d = email.utils.parsedate_to_datetime(v)
    off = d.utcoffset()
    if off is None:
        return int(d.replace(tzinfo=datetime.timezone.utc).timestamp()), 0
    return int(d.timestamp()), int(off.total_seconds())


for v in ['Thu, 24 Dec 2026 10:05:00 +0900', '24 Dec 2026 10:05:00 +0900', 'Thu, 24 Dec 2026 10:05 +0900', 'Thu,  1 Jan 2026 00:00:00 -0000',
          'Thu, 24 Dec 2026 10:05:00 +0900 (JST)', 'Thu, 24 Dec 2026 23:59:59 GMT',
          'Thu, 24 Dec 2026 01:02:03 EST', 'Thu, 24 Dec 2026 01:02:03 PDT', 'Thu, 24 Dec 2026 01:02:03 UT', 'Mon, 29 Feb 2016 12:00:00 +0530',
          '24 dec 2026 10:05:00 -1200', 'THU, 24 DEC 2026 10:05:00 +1400', 'Thu, 24 Dec 26 10:05:00 +0000', 'Fri, 31 Dec 99 23:59:59 +0000',
          'Thu, 01 Jan 1970 00:00:00 +0000', 'Wed, 31 Dec 1969 23:59:59 +0000', 'Tue, 19 Jan 2038 03:14:08 +0000', 'Thu,24 Dec 2026 10:05:00 +0900',
          'Thu, 24 Dec 2026 10:05:00 +0900\r\n', '  Thu,\r\n 24 Dec 2026\r\n 10:05:00 +0900']:
    date_is(v, *py_date(v))
# a comment may stand anywhere between the words
date_is('Thu, 24 Dec 2026 10:05:00 (a (nested \\) one) comment) -0500', *py_date('Thu, 24 Dec 2026 10:05:00 -0500'))
date_is('Thu (day), 24 (of) Dec 2026 10:05:00 -0500', *py_date('Thu, 24 Dec 2026 10:05:00 -0500'))
# zones that RFC 5322 does not know are +0000; JST is known here
date_is('Thu, 24 Dec 2026 10:05:00 JST', py_date('Thu, 24 Dec 2026 10:05:00 +0900')[0], 32400)
date_is('Thu, 24 Dec 2026 10:05:00 XYZ', *py_date('Thu, 24 Dec 2026 10:05:00 +0000'))
date_is('Thu, 24 Dec 2026 10:05:00', *py_date('Thu, 24 Dec 2026 10:05:00 +0000'))
# as asctime writes it
date_is('Thu Dec 24 10:05:00 2026', *py_date('Thu, 24 Dec 2026 10:05:00 +0000'))
# years of two digits as RFC 5322 reads them: below 50 in this century
date_is('1 Jan 49 00:00:00 +0000', *py_date('1 Jan 2049 00:00:00 +0000'))
date_is('1 Jan 50 00:00:00 +0000', *py_date('1 Jan 1950 00:00:00 +0000'))
for v in ['', 'hello', '32 Dec 2026 10:00:00 +0000', 'Thu, 24 Foo 2026 10:00:00 +0000', '24 Dec 2026', '24 Dec 2026 25:00:00 +0000', '24 Dec 2026 10:61:00 +0000',
          '24 Dec 2026 10:00:00 +09', '24 Dec 2026 10:00:00 +0960', '10:00:00', 'Dec 2026 10:00:00', '0 Dec 2026 10:00:00 +0000', '24 Dec 2026 10: +0000',
          '2026-12-24T10:05:00Z', '24 Dec 1 2 3 10:00:00', '(((', '24 Dec 99999 10:00:00 +0000']:
    date_is(v, -1, 0)
for k in range(300):
    t = rnd.randrange(0, 4102444800)
    off = rnd.choice([0, 0, 540, -300, 330, -210, 765, -720, 840, rnd.randrange(-720, 841)])
    d = datetime.datetime.fromtimestamp(t, datetime.timezone(datetime.timedelta(minutes=off)))
    v = email.utils.format_datetime(d)
    date_is(v, t, off * 60)

# days and their names
for k in range(200):
    days = rnd.randrange(0, 60000)
    d = datetime.date(1970, 1, 1) + datetime.timedelta(days=days)
    ask(f'putday {days}', f'putday {days}', lambda out, d=d: (out == f'{d.isoformat()} {d.strftime("%A")}', out))
    ask(f'day {h(d.isoformat())}', f'day {d}', lambda out, days=days: (out == str(days), out))
for v in ['2026-02-29', '2026-13-01', '2026-00-10', '2026-04-31', '2026-1-01', '20261224', '2026/12/24', '1969-12-31', 'next Friday', '', '2026-12-2x', '2026-12-24 ']:
    ask(f'day {h(v)}', f'day {v!r}', lambda out: (out == '-1', out))
ask(f'day {h("2028-02-29")}', 'day 2028-02-29', lambda out: (out == str((datetime.date(2028, 2, 29) - datetime.date(1970, 1, 1)).days), out))
for t, zone in [(1798074300, 32400), (0, 0), (0, -3600), (86399, 1), (1798074300, -43200), (951782400, 0)]:
    d = datetime.datetime.fromtimestamp(t, datetime.timezone(datetime.timedelta(seconds=zone)))
    ask(f'puttime {t} {zone}', f'puttime {t} {zone}', lambda out, d=d: (out == d.strftime('%Y-%m-%d %H:%M'), out))

# === Subjects ===

for v, key, fw in [('Re: Lunch', 'lunch', 0), ('RE: Re: AW: Lunch on  Friday ', 'lunch on friday', 0), ('Fwd: Lunch', 'lunch', 1), ('Re: FW: Re[2]: Plan', 'plan', 1),
                   ('Lunch', 'lunch', 0), ('Re:Lunch', 'lunch', 0), ('Reply: no', 'reply: no', 0), ('Re', 're', 0), ('', '', 0), ('Re: ', '', 0),
                   ('Re\uff1a 会議', '会議', 0), ('WG: Antw: Termin', 'termin', 1), ('[list] Re: Hello', '[list] re: hello', 0), ('Meeting: Re: x', 'meeting: re: x', 0),
                   ('TR: Réunion', 'réunion', 1), ('SV: VS: Möte', 'möte', 1), ('Re[12]: a', 'a', 0), ('Re[]: a', 're[]: a', 0)]:
    ask(f'key {h(v)}', f'key {v!r}', lambda out, key=key, fw=fw: (out.split(' ') == [str(fw), h(key)], (out, unh(out.split(' ')[1]).decode())))

# === Lines and texts ===

for v, want in [('a  b\t c', 'a b c'), ('  a\r\n b  ', 'a b'), ('a\x1b[31mb\x07c', 'a[31mbc'), ('a\u202eb\u200bc\ufeffd', 'abcd'), ('caf\u00e9\u00a0x', 'café x'),
                ('', ''), ('   ', ''), ('a\x00b', 'ab'), ('\u3000x\u3000', '\u3000x\u3000'), ('😀 ok', '😀 ok'), ('a\u0085b\u009bc', 'abc'), ('soft\u00adhyphen', 'softhyphen')]:
    ask(f'line {h(v)}', f'line {v!r}', text_is(want))
ask(f'line {h(b"a" + bytes([0xff, 0xc3]) + b"b")}', 'line: bytes that are no UTF-8', text_is('a\ufffd\ufffdb'))
for v, want in [('a\r\nb\r\n', 'a\nb'), ('a  \n\n\n\nb\n\n', 'a\n\nb'), ('\n\n a\n', ' a'), ('a\rb', 'a\nb'), ('a\tb', 'a b'), ('', ''), ('\n \n', ''),
                ('x\u200b\u200c\u00ad\u034f y', 'x y'), ('a \u00a0\nb', 'a\nb'), ('1\x1b]0;title\x07 2', '1]0;title 2'), ('日本語\r\nテキスト  ', '日本語\nテキスト'),
                ('a\n\n\nb\n\n\nc', 'a\n\nb\n\nc'), ('  indented\n    more', '  indented\n    more')]:
    ask(f'tidy {h(v)}', f'tidy {v!r}', text_is(want))
ask(f'tidy {h(b"ok " + bytes([0xe3, 0x81]) + b" end" + bytes([0xf0, 0x9f]))}', 'tidy: a character cut short', text_is('ok \ufffd\ufffd end\ufffd\ufffd'))
for v, n, want in [('abcdef', 4, 4), ('abc', 10, 3), ('aé', 2, 1), ('aé', 3, 3), ('日本語', 4, 3), ('日本語', 5, 3), ('日本語', 6, 6), ('😀😀', 5, 4), ('😀', 0, 0), ('', 5, 0), ('abc', -1, 0)]:
    ask(f'fit {h(v)} {n}', f'fit {v!r} {n}', lambda out, want=want: (out == str(want), out))

# === HTML ===

HTML = [
    ('<p>Hello <b>Ann</b>,</p><p>see you.</p>', 'Hello Ann,\n\nsee you.'),
    ('one<br>two<br><br>three<br/>four<BR >five', 'one\ntwo\n\nthree\nfour\nfive'),
    ('<div>a</div><div>b</div><div><div>c</div></div>', 'a\nb\nc'),
    ('  lots   of\n\t white \r\n space  ', 'lots of white space'),
    ('a&amp;b &lt;c&gt; &quot;d&quot; &apos;e&apos; &nbsp;f', 'a&b <c> "d" \'e\' f'),
    ('&eacute;&Eacute;&uuml;&szlig;&euro;&mdash;&hellip;&copy;&alpha;&Omega;', 'éÉüß€—…©αΩ'),
    ('&#233;&#xe9;&#XE9;&#128512;&#x1F600;&#x65e5;&#26412;', 'ééé😀😀日本'),
    ('&bogus; &amp &; &#; &#x; & a &#0; &#xD800; &#x110000; &#65', '&bogus; &amp &; &#; &#x; & a \ufffd \ufffd \ufffd A'),
    ('<ul><li>one</li><li>two <i>2</i></li></ul><ol><li>three</li></ol>', '- one\n- two 2\n- three'),
    ('<h1>Title</h1>text<h2>Sub</h2>more', 'Title\n\ntext\n\nSub\n\nmore'),
    ('<table><tr><td>a</td><td>b</td></tr><tr><th>c</th><td>d</td></tr></table>', 'a b\nc d'),
    ('<pre>  keep\n    this\n\n\n\nway</pre>after', '  keep\n    this\n\nway\n\nafter'),
    ('<blockquote>quoted<br>lines<p>more</p></blockquote>mine', '> quoted\n> lines\n\n> more\n\nmine'),
    ('<blockquote><blockquote>deep</blockquote>back</blockquote>out', '> deep\n\n> back\n\nout'),
    ('<a href="https://example.org/a?b=1&amp;c=2">here</a>.', 'here <https://example.org/a?b=1&c=2>.'),
    ('<a href="https://example.org">example.org</a> <a href="https://example.org/">https://example.org/</a> <a href=http://x.example/>x.example</a>', 'example.org https://example.org/ x.example'),
    ('<a href="mailto:bob@example.org">Bob</a> <a href="javascript:alert(1)">click</a> <a href="/local">local</a> <a>none</a>', 'Bob click local none'),
    ('<a href="https://example.org/' + 'x' * 120 + '">long</a>', 'long'),
    ('<a href="https://example.org/a b">space</a> <a href="https://example.org/<x>">angle</a>', 'space angle'),
    ('<a href="https://example.org/1">one <a href="https://example.org/2">two</a>', 'one <https://example.org/1>two <https://example.org/2>'),
    ('<a href="https://example.org/img"><img src="x.png" alt="logo"></a>after', 'after'),
    ('<a href=\'https://example.org/q\' title="a > b">quoted &gt;</a>', 'quoted > <https://example.org/q>'),
    ('<html><head><title>T</title><style>p { color: red }</style><script>var a = "<p>no</p>";</script></head><body>yes</body></html>', 'yes'),
    ('a<!-- gone <b>too</b> -->b<!DOCTYPE html>c<?xml version="1.0"?>d<![CDATA[x]]>e', 'abcde'),
    ('a<script>never ends', 'a'),
    ('a<!-- never ends', 'a'),
    ('<STYLE type="text/css">\n.x { }\n</STYLE >text<Script>x</SCRIPT>!', 'text!'),
    ('1 < 2 and 3 > 2 and a<b>b</b> and <3', '1 < 2 and 3 > 2 and ab and <3'),
    ('a tag that never ends: <b and so on', 'a tag that never ends:'),
    ('x&zwnj;&nbsp;&zwnj;&nbsp;&#847; &#8203;y&shy;z', 'x yz'),
    ('<p>caf\u00e9 \u65e5\u672c\u8a9e</p>', 'caf\u00e9 \u65e5\u672c\u8a9e'),
    ('<div><br></div><div><br></div><div>x</div><p></p><p></p><p>y</p>', 'x\n\ny'),
    ('<td>a</td><td></td><td>b</td>', 'a b'),
    ('<p>a<hr>b</p>', 'a\n\nb'),
    ('<span>in</span><span>line</span> <em>tags</em><wbr>stay', 'inline tagsstay'),
    ('<p title="1 > 0" class=x>attr</p>', 'attr'),
    ('<p', ''), ('<', '<'), ('<>', '<>'), ('</', ''), ('a < b', 'a < b'), ('<a href=', ''), ('<a href="x', ''), ('&', '&'), ('', ''),
    ('text<br', 'text'),
    ('<li>only', '- only'),
    ('<div>\x1b[2Jesc\u202e</div>', '[2Jesc'),
]
for page, want in HTML:
    def t(out, want=want):
        got = unh(out).decode()
        # the lines as tidy leaves them, which is how a mail shows them
        return got.strip('\n') == want, repr(got)
    ask(f'html {h(page)}', f'html {page[:60]!r}', t)

# === What a mail quotes ===

GMAIL = """Hi Ann,

thanks. Please send the numbers by Friday.

On Wed, Dec 23, 2026 at 9:00 AM Ann <ann@example.org> wrote:
> Hi Bob,
> here is the draft.
>
> > older words
> Ann
"""
FOLDED = """Yes.

On Wed, Dec 23, 2026 at 9:00 AM Ann Example <ann@example.org>
wrote:

> Is Friday fine?
"""
OUTLOOK = """Yes, Friday works.

Bob

-----Original Message-----
From: Ann <ann@example.org>
Sent: Wednesday, December 23, 2026 9:00 AM
To: Bob <bob@example.org>
Subject: Friday?

Is Friday fine?
"""
OUTLOOK2 = """Fine with me.
________________________________
From: Ann <ann@example.org>
Sent: Wednesday, December 23, 2026 9:00 AM
To: Bob <bob@example.org>
Subject: Friday?

Is Friday fine?
> and an older line
"""
GERMAN = """Passt.

Von: Ann <ann@example.org>
Gesendet: Mittwoch, 23. Dezember 2026 09:00
An: Bob <bob@example.org>
Betreff: Freitag?

Geht Freitag?
"""
SIGNED = """See below.
-- 
Bob
Example Corp.

> the question
> of Ann
"""
INLINE = """> Can you come on Friday?
Yes.
> And bring the slides?
I will.
"""
FORWARD = """FYI, see below.

---------- Forwarded message ---------
From: Cy <cy@example.net>
Date: Wed, Dec 23, 2026 at 9:00 AM
Subject: Invoice
To: Bob <bob@example.org>

Please pay by Monday.
> a line with a mark
"""
JAPANESE = """了解です。

2026年12月23日(水) 9:00 Ann <ann@example.org>：
> 金曜日でよいですか。
"""
NOTQUOTE = """From: is a word that starts this line.
Dates:
- one
The list:
-- not a signature
--- Agenda ---
1. the plan
----------
__________
From: one more line like it
"""
ONLY = """> all of it
> is quoted
"""
for name, text, body, quote, lines in [
        ('the marks of Gmail', GMAIL, 'Hi Ann,\n\nthanks. Please send the numbers by Friday.\n\n\n', 'Hi Bob,\nhere is the draft.\n\nolder words\nAnn\n', 5),
        ('a line before the quote that was folded', FOLDED, 'Yes.\n\n\n\n', 'Is Friday fine?\n', 1),
        ('Original Message', OUTLOOK, 'Yes, Friday works.\n\nBob\n\n', OUTLOOK[OUTLOOK.index('-----'):] + '\n', 8),
        ('the fields of the mail under a row of underscores', OUTLOOK2, 'Fine with me.\n', OUTLOOK2[OUTLOOK2.index('____'):] + '\n', 9),
        ('the fields in German', GERMAN, 'Passt.\n\n', GERMAN[GERMAN.index('Von:'):] + '\n', 7),
        ('a signature above the quote', SIGNED, 'See below.\n\n', 'the question\nof Ann\n', 2),
        ('answers between the quotes', INLINE, 'Yes.\nI will.\n\n', 'Can you come on Friday?\nAnd bring the slides?\n', 2),
        ('a mail passed on keeps what it passes on', FORWARD, FORWARD + '\n', '', 0),
        ('a wide colon', JAPANESE, '了解です。\n\n\n', '金曜日でよいですか。\n', 1),
        ('lines that only look like it', NOTQUOTE, NOTQUOTE + '\n', '', 0),
        ('Original Message in other languages', 'Ja.\n-----Ursprüngliche Nachricht-----\nalt\n', 'Ja.\n', '-----Ursprüngliche Nachricht-----\nalt\n\n', 3),
        ('and in Japanese', 'はい。\n----- 元のメッセージ -----\n前のメール', 'はい。\n', '----- 元のメッセージ -----\n前のメール\n', 2),
        ('nothing but a quote', ONLY, '\n', 'all of it\nis quoted\n', 2),
        ('no quote', 'Just\ntext.', 'Just\ntext.\n', '', 0),
        ('nothing', '', '\n', '', 0)]:
    def t(out, body=body, quote=quote, lines=lines):
        w = out.split(' ')
        got = (int(w[0]), unh(w[1]).decode(), unh(w[2]).decode())
        return got == (lines, body, quote), got
    ask(f'unquote {h(text)}', f'unquote: {name}', t)

# === Mails ===

def mail(text=None, html=None, files=(), charset='utf-8', cte=None, **fields):
    m = EmailMessage()
    for k, v in fields.items():
        m[k.replace('_', '-')] = v
    if text is not None:
        m.set_content(text, charset=charset, cte=cte)
        if html is not None:
            m.add_alternative(html, subtype='html')
    elif html is not None:
        m.set_content(html, subtype='html', charset=charset, cte=cte)
    for name, kind, data in files:
        a, b = kind.split('/')
        m.add_attachment(data, maintype=a, subtype=b, filename=name)
    return m.as_bytes()


FIELDS = dict(From='Bob Müller <Bob@Example.ORG>', To='ann@example.org, "Cy, the third" <cy@example.net>', Cc='Dee <dee@example.org>', Subject='Re: Zahlen für Köln 日本語 😀',
              Date='Thu, 24 Dec 2026 10:05:00 +0900', Message_ID='<m2@example.org>', In_Reply_To='<m1@example.org>', References='<m0@example.org> <m1@example.org>',
              Reply_To='bob+reply@example.org')
read(mail(GMAIL, **FIELDS), 'a mail: its fields',
     lambda m: (m['from'], m['to'], m['cc'], m['subject'], m['date'], m['reply_to']) == ('Bob Müller <Bob@Example.ORG>', 'ann@example.org, "Cy, the third" <cy@example.net>',
                                                                                         'Dee <dee@example.org>', 'Re: Zahlen für Köln 日本語 😀', 'Thu, 24 Dec 2026 10:05:00 +0900', 'bob+reply@example.org'))
read(mail(GMAIL, **FIELDS), 'a mail: the sender, the ids, the time',
     lambda m: (m['addr'], m['id'], m['parent'], m['thread'], m['time'], m['zone']) == ('bob@example.org', 'm2@example.org', 'm1@example.org', 'm0@example.org', 1798074300, 32400))
read(mail(GMAIL, **FIELDS), 'a mail: its text without the quote',
     lambda m: (m['text'], m['quote'], m['kind'], m['quoted'], m['cut'], m['nfiles'], m['forward'], m['automatic'])
     == ('Hi Ann,\n\nthanks. Please send the numbers by Friday.', 'Hi Bob,\nhere is the draft.\n\nolder words\nAnn', 1, 5, 0, 0, 0, 0))
read(mail('x', From='ann@example.org', Subject='plain'), 'a mail with few fields',
     lambda m: (m['to'], m['cc'], m['id'], m['parent'], m['thread'], m['time'], m['addr'], m['text']) == ('', '', '', '', '', -1, 'ann@example.org', 'x'))
read(mail('x', From='A <a@example.org>', Message_ID='<only@example.org>'), 'a conversation starts with its first mail', lambda m: m['thread'] == 'only@example.org' and m['parent'] == '')
read(mail('x', From='A <a@example.org>', Message_ID='<r@example.org>', In_Reply_To='<q@example.org>'), 'no References: the mail it answers', lambda m: m['thread'] == 'q@example.org')
read(b'From: =?ISO-2022-JP?B?GyRCOzNFRBsoQg==?= <yamada@example.jp>\r\nSubject: =?UTF-8?Q?=E4=BC=9A=E8=AD=B0?= =?UTF-8?Q?=E3=81=AE=E4=BB=B6?=\r\n'
     b'Message-ID:\r\n <folded@example.jp>\r\nReferences: <a@x>\r\n\t<b@x>\r\n\r\nbody\r\n', 'encoded words and folded fields',
     lambda m: (m['from'], m['subject'], m['id'], m['thread'], m['addr']) == ('山田 <yamada@example.jp>', '会議の件', 'folded@example.jp', 'a@x', 'yamada@example.jp'))
read(b'From: "Evil\x1b[2J" <e@example.org>\r\nSubject: a\x07b =?UTF-8?B?4oCuZXZpbA==?=\r\n\r\nred \x1b[31malert\x1b[0m \xe2\x80\xae\r\n', 'nothing that steers a terminal',
     lambda m: (m['from'], m['subject'], m['text']) == ('"Evil[2J" <e@example.org>', 'ab evil', 'red [31malert[0m'))
read(b'Subject: no sender\r\n\r\nx\r\n', 'no From', lambda m: m['from'] == '' and m['addr'] == '')
read(b'From: not an address\r\n\r\nx\r\n', 'a From that is no address', lambda m: m['from'] == 'not an address' and m['addr'] == '')
read(b'Message-ID: no-brackets@example.org\r\nIn-Reply-To: <a b@x> <ok@x>\r\n\r\nx\r\n', 'ids that are none', lambda m: m['id'] == '' and m['parent'] == 'ok@x')
read(b'', 'no mail at all', lambda m: (m['from'], m['text'], m['kind'], m['time']) == ('', '', 0, -1))
read(b'\r\n\r\njust a body\r\n', 'no header', lambda m: m['text'] == 'just a body')

# the build of a mail
read(mail('plain words', '<p>the <b>page</b></p>', From='a@example.org'), 'plain and HTML: the plain part', lambda m: (m['text'], m['kind']) == ('plain words', 1))
read(mail(None, '<p>the <b>page</b> &amp; more</p><p>second</p>', From='a@example.org'), 'HTML alone', lambda m: (m['text'], m['kind']) == ('the page & more\n\nsecond', 2))
read(mail('  \n', '<p>the page</p>', From='a@example.org'), 'an empty plain part: the page', lambda m: (m['text'], m['kind']) == ('the page', 2))
read(mail(None, '<div>Sure.</div><div class="gmail_quote"><div>On Wed, Ann wrote:</div><blockquote>Is Friday fine?<br>Ann</blockquote></div>', From='a@example.org'),
     'a quote in HTML', lambda m: (m['text'], m['quote'], m['kind']) == ('Sure.', 'Is Friday fine?\nAnn', 2))
read(mail('see the files', files=[('zahlen für Q4.pdf', 'application/pdf', b'%PDF'), ('photo.jpg', 'image/jpeg', b'\xff\xd8'), ('notes.txt', 'text/plain', b'not the text')], From='a@example.org'),
     'files on a mail', lambda m: (m['text'], m['files'], m['nfiles']) == ('see the files', 'zahlen für Q4.pdf (application/pdf)\nphoto.jpg (image/jpeg)\nnotes.txt (text/plain)\n', 3))
read(mail(None, None, files=[('only.bin', 'application/octet-stream', b'\x00\x01')], From='a@example.org'), 'a file and no text', lambda m: (m['text'], m['kind'], m['nfiles']) == ('', 0, 1))
inner = EmailMessage()
inner['From'] = 'cy@example.net'
inner['Subject'] = 'inner'
inner.set_content('the inner text')
outer = EmailMessage()
outer['From'] = 'bob@example.org'
outer['Subject'] = 'Fwd: inner'
outer.set_content('see the mail on this one')
outer.add_attachment(inner)
read(outer.as_bytes(), 'a mail on a mail: the text of the outer one', lambda m: (m['text'], m['forward'], m['subject']) == ('see the mail on this one', 1, 'Fwd: inner'))
read(mail(FORWARD, From='bob@example.org', Subject='Fwd: Invoice'), 'a mail passed on keeps its text', lambda m: m['text'] == FORWARD.strip('\n') and m['quote'] == '' and m['forward'] == 1)
read(mail(FORWARD, From='bob@example.org', Subject='Invoice'), 'and so with a mark in its text alone', lambda m: m['text'] == FORWARD.strip('\n') and m['quote'] == '')
read(mail(ONLY, From='bob@example.org'), 'nothing but a quote: the whole text', lambda m: (m['text'], m['quote'], m['quoted']) == (ONLY.strip('\n'), '', 0))
read(mail(OUTLOOK, From='bob@example.org', Subject='RE: Friday?'), 'the mail under an answer', lambda m: m['text'] == 'Yes, Friday works.\n\nBob' and m['quote'].startswith('-----Original Message-----') and m['quote'].endswith('Is Friday fine?'))
inline = EmailMessage()
inline['From'] = 'a@example.org'
inline.set_content('with a picture')
inline.add_related(b'\x89PNG', maintype='image', subtype='png', cid='<pic1>')
read(inline.as_bytes(), 'a picture in the text is no file', lambda m: (m['text'], m['nfiles']) == ('with a picture', 0))

# the parts as a mail program shows them (request 70)


def mime(*lines):
    """A message of lines written by hand, with CR LF."""
    return ('\r\n'.join(lines) + '\r\n').encode()


HEAD = ['From: Bob <bob@example.org>', 'Subject: Fwd: Invoice', 'MIME-Version: 1.0']
INNER = ['From: Cy <cy@example.net>', 'Subject: Invoice 42', 'Content-Type: multipart/mixed; boundary=in', '',
         '--in', 'Content-Type: text/plain', '', 'Please pay by Monday.', '--in', 'Content-Type: application/pdf', 'Content-Disposition: attachment; filename=invoice.pdf',
         'Content-Transfer-Encoding: base64', '', 'JVBERg==', '--in--']
only_mail = mime(*HEAD, 'Content-Type: multipart/mixed; boundary=out', '', '--out', 'Content-Type: message/rfc822', '', *INNER, '--out--')
read(only_mail, 'a mail on a mail and no text of its own: no text, the mail is a file',
     lambda m: (m['text'], m['kind'], m['files'], m['nfiles']) == ('', 0, 'Invoice 42 (message/rfc822)\n', 1))
with_text = mime(*HEAD, 'Content-Type: multipart/mixed; boundary=out', '', '--out', 'Content-Type: text/plain', '', 'See the one below.',
                 '--out', 'Content-Type: message/rfc822', 'Content-Disposition: inline', '', *INNER, '--out--')
read(with_text, 'a mail on a mail: its text, and the mail as one file',
     lambda m: (m['text'], m['kind'], m['files'], m['nfiles']) == ('See the one below.', 1, 'Invoice 42 (message/rfc822)\n', 1))
named = mime(*HEAD, 'Content-Type: multipart/mixed; boundary=out', '', '--out', 'Content-Type: message/rfc822; name="old.eml"', 'Content-Disposition: attachment; filename="old.eml"', '',
             *INNER, '--out--')
read(named, 'a mail on a mail with the name of a file', lambda m: (m['text'], m['files']) == ('', 'old.eml (message/rfc822)\n'))
digest = mime(*HEAD, 'Content-Type: multipart/digest; boundary=d', '', '--d', '', 'Subject: one', '', 'first', '--d', '', 'Subject: two', '', 'second', '--d--')
read(digest, 'a digest: its mails are files', lambda m: (m['text'], m['files'], m['nfiles']) == ('', 'one (message/rfc822)\ntwo (message/rfc822)\n', 2))
LIST_FOOT = '_______________________________________________\ndev mailing list\ndev@lists.example.org'
listed = mime('From: ann@example.org', 'Subject: Release', 'List-Id: <dev.lists.example.org>', 'MIME-Version: 1.0', 'Content-Type: multipart/mixed; boundary=l', '',
              '--l', 'Content-Type: text/html; charset=utf-8', '', '<p>The release is <b>out</b>.</p><p>Thanks, Ann</p>',
              '--l', 'Content-Type: text/plain; charset=us-ascii', 'Content-Disposition: inline', '', *LIST_FOOT.split('\n'), '--l--')
read(listed, 'a page with the line of a list under it: the page, then the line',
     lambda m: (m['text'], m['kind'], m['nfiles'], m['automatic']) == ('The release is out.\n\nThanks, Ann\n\n' + LIST_FOOT, 2, 0, 1))
between = mime('From: ann@example.org', 'Subject: Garden', 'MIME-Version: 1.0', 'Content-Type: multipart/mixed; boundary=p', '',
               '--p', 'Content-Type: text/plain; charset=utf-8', '', 'Here is the garden.', '',
               '--p', 'Content-Type: image/jpeg; name=garden.jpg', 'Content-Disposition: inline; filename=garden.jpg', 'Content-Transfer-Encoding: base64', '', '/9j/4A==',
               '--p', 'Content-Type: text/plain; charset=utf-8', '', 'And the roses after the rain.', '--p--')
read(between, 'text, a picture and more text: both texts, the picture a file',
     lambda m: (m['text'], m['kind'], m['files']) == ('Here is the garden.\n\nAnd the roses after the rain.', 1, 'garden.jpg (image/jpeg)\n'))
# as Apple's Mail writes it: each alternative a mixed of text, picture, text
apple = mime('From: ann@example.org', 'Subject: Garden', 'MIME-Version: 1.0', 'Content-Type: multipart/alternative; boundary=a', '',
             '--a', 'Content-Type: multipart/mixed; boundary=m', '',
             '--m', 'Content-Type: text/plain', '', 'Before.', '--m', 'Content-Type: image/png; name=a.png', 'Content-Disposition: inline; filename=a.png', '', 'x',
             '--m', 'Content-Type: text/plain', '', 'After.', '--m--',
             '--a', 'Content-Type: multipart/related; boundary=r', '',
             '--r', 'Content-Type: text/html', '', '<p>Before.</p><img src="cid:a"><p>After.</p>', '--r', 'Content-Type: image/png', 'Content-ID: <a>', '', 'x', '--r--',
             '--a--')
read(apple, 'alternatives of text and pictures: the plain one, both of its texts', lambda m: (m['text'], m['kind']) == ('Before.\n\nAfter.', 1))
html_first = mime('From: ann@example.org', 'MIME-Version: 1.0', 'Content-Type: multipart/alternative; boundary=a', '',
                  '--a', 'Content-Type: text/html', '', '<p>the page</p>', '--a', 'Content-Type: text/plain', '', 'the plain words', '--a--')
read(html_first, 'alternatives with the page first: the plain text', lambda m: (m['text'], m['kind']) == ('the plain words', 1))
two_rich = mime('From: ann@example.org', 'MIME-Version: 1.0', 'Content-Type: multipart/alternative; boundary=a', '',
                '--a', 'Content-Type: text/plain', '', '   ', '--a', 'Content-Type: text/html', '', '<p>a page</p>',
                '--a', 'Content-Type: text/enriched', '', '<bold>rich</bold>', '--a', 'Content-Type: text/html', '', '<p>the last page</p>', '--a--')
read(two_rich, 'alternatives without plain text: the last that says something', lambda m: (m['text'], m['kind']) == ('the last page', 2))
related = mime('From: ann@example.org', 'MIME-Version: 1.0', 'Content-Type: multipart/related; boundary=r; type="text/html"; start="<root@x>"', '',
               '--r', 'Content-Type: image/png', 'Content-ID: <pic@x>', '', 'x', '--r', 'Content-Type: text/html', 'Content-ID: <root@x>', '', '<p>the root</p>',
               '--r', 'Content-Type: text/plain', '', 'not the root', '--r--')
read(related, 'related: the part that start names', lambda m: (m['text'], m['nfiles']) == ('the root', 0))
read(related.replace(b'; start="<root@x>"', b''), 'related without start: the first part, which is no text', lambda m: (m['text'], m['kind']) == ('', 0))
nested = mime('From: ann@example.org', 'MIME-Version: 1.0', 'Content-Type: multipart/mixed; boundary=x', '',
              '--x', 'Content-Type: multipart/alternative; boundary=y', '', '--y', 'Content-Type: text/plain', '', 'plain one', '--y', 'Content-Type: text/html', '', '<p>page one</p>', '--y--',
              '--x', 'Content-Type: text/plain; name=notes.txt', 'Content-Disposition: attachment; filename=notes.txt', '', 'a file of text',
              '--x', 'Content-Type: text/plain; name=more.txt', 'Content-Disposition: inline; filename=more.txt', '', 'text shown in the mail', '--x--')
read(nested, 'alternatives, a file of text and a text shown inline',
     lambda m: (m['text'], m['files'], m['nfiles']) == ('plain one\n\ntext shown in the mail', 'notes.txt (text/plain)\n', 1))
deep = 'From: a@example.org\r\nMIME-Version: 1.0\r\n' + ''.join(f'Content-Type: multipart/mixed; boundary=b{k}\r\n\r\n--b{k}\r\n' for k in range(40)) + 'Content-Type: text/plain\r\n\r\ndeep\r\n'
read(deep.encode(), 'parts nested deeper than the bounds give no crash', lambda m: isinstance(m['text'], str))

# charsets and encodings
for cs, text in [('iso-2022-jp', '会議は金曜日です。\nよろしくお願いします。'), ('shift_jis', '会議は金曜日です。'), ('euc-jp', '日本語のテキスト'), ('iso-8859-1', 'Grüße aus Köln'),
                 ('windows-1252', 'a “quote” — and €'), ('utf-8', 'Grüße 日本語 😀'), ('koi8-r', 'Привет'), ('gb2312', '你好'), ('big5', '繁體中文'), ('euc-kr', '한국어')]:
    for cte in ['base64', 'quoted-printable']:
        read(mail(text, charset=cs, cte=cte, From='a@example.org'), f'text in {cs}, {cte}', lambda m, text=text: m['text'] == text)
raw = 'From: a@example.org\r\nContent-Type: text/plain\r\nContent-Transfer-Encoding: 8bit\r\n\r\nGrüße 日本語\r\n'.encode()
read(raw, 'no charset, UTF-8', lambda m: m['text'] == 'Grüße 日本語')
read(raw.replace(b'text/plain', b'text/plain; charset=x-unknown'), 'a charset that is not known, UTF-8', lambda m: m['text'] == 'Grüße 日本語')
read('From: a@example.org\r\n\r\nGrüße\r\n'.encode('latin-1'), 'no charset, not UTF-8: windows-1252', lambda m: m['text'] == 'Grüße')
read('From: a@example.org\r\nContent-Type: text/html; charset=iso-8859-1\r\n\r\n<p>Gr\xfc\xdfe &uuml;</p>\r\n'.encode('latin-1'), 'a page in ISO-8859-1', lambda m: m['text'] == 'Grüße ü')

# lists and machines
for name, field, want in [('List-Id', 'List-Id: <dev.example.org>', 1), ('List-Unsubscribe', 'List-Unsubscribe: <mailto:u@example.org>', 1), ('Precedence: bulk', 'Precedence: bulk', 1),
                          ('Precedence: list', 'Precedence:  List ', 1), ('Precedence: first-class', 'Precedence: first-class', 0), ('Auto-Submitted', 'Auto-Submitted: auto-replied', 1),
                          ('Auto-Submitted: no', 'Auto-Submitted: no', 0), ('none', 'X-Other: 1', 0)]:
    read(f'From: a@example.org\r\n{field}\r\n\r\nx\r\n'.encode(), f'a list or a machine: {name}', lambda m, want=want: m['automatic'] == want)

# the bounds
long = 'wörter und 日本語 ' * 2000
for n in [0, 1, 10, 11, 12, 100, 4097, 1 << 20]:
    def t(m, n=n):
        b = long.strip().encode()
        keep = m['text'].encode()
        return len(keep) <= n and b.startswith(keep) and m['cut'] == len(b) - len(keep) and (len(keep) > n - 4 or len(keep) == len(b)), (n, len(keep), m['cut'])
    read(mail(long, From='a@example.org'), f'a text cut at {n} bytes', t, max=n)
read(mail('new\n\n' + '> old line\n' * 500, From='a@example.org'), 'a quote cut at the same bound', lambda m: m['text'] == 'new' and len(m['quote']) == 99 and m['quote'].startswith('old line\nold'), max=99)

# a mail of which only the start is there, as imap_fetch_first gives it
big = mail('the text comes first', files=[('big.bin', 'application/octet-stream', bytes(rnd.randrange(256) for _ in range(40000)))], From='a@example.org', Subject='big')
for n in [len(big), 3000, 700]:
    read(big[:n], f'the first {n} bytes of a mail with a file', lambda m: (m['text'], m['subject']) == ('the text comes first', 'big'))
read(big[:60], 'cut in its header', lambda m: m['text'] == '')

# cut and damaged at random: text in UTF-8 comes, and nothing that cannot be shown
samples = [mail(GMAIL, '<div>' + GMAIL.replace('\n', '<br>') + '</div>', files=[('a.pdf', 'application/pdf', b'1234' * 50)], **FIELDS), big[:5000],
           mail(None, HTML[14][0] + HTML[12][0] + HTML[7][0], From='=?utf-8?b?5pel5pys?= <x@example.jp>', Subject='=?iso-2022-jp?b?GyRCRnxLXDhsGyhC?='),
           mail('会議は金曜日です。', charset='iso-2022-jp', cte='base64', From='a@example.org'), outer.as_bytes()]


def shown(m):
    for k in ('from', 'to', 'cc', 'subject', 'date', 'addr', 'id', 'parent', 'thread', 'text', 'quote', 'files', 'reply_to'):
        for ch in m[k]:
            o = ord(ch)
            if (o < 32 and ch != '\n') or 0x7f <= o <= 0x9f or 0x202a <= o <= 0x202e or o in (0x200b, 0xfeff):
                return False, (k, hex(o))
            if ch == '\n' and k not in ('text', 'quote', 'files'):
                return False, (k, 'a line end')
    return True


for k in range(400):
    s = bytearray(rnd.choice(samples))
    how = rnd.randrange(4)
    if how == 0:
        del s[rnd.randrange(len(s)):]
    elif how == 1:
        for _ in range(rnd.randrange(1, 30)):
            s[rnd.randrange(len(s))] = rnd.randrange(256)
    elif how == 2:
        a = rnd.randrange(len(s))
        del s[a:a + rnd.randrange(1, 200)]
    else:
        a = rnd.randrange(len(s))
        s[a:a] = bytes(rnd.choice(b'<>&;"\'=\r\n-_:()') for _ in range(rnd.randrange(1, 40)))
    read(bytes(s), f'a damaged mail ({k})', shown, max=rnd.choice([50, 500, 100000]))
for k in range(200):
    page = ''.join(rnd.choice(['<', '>', '&', ';', '#', 'x', 'p', '/', 'a', ' href=', '"', "'", 'li', 'pre', 'br', 'blockquote', ' ', '\n', 'é', '日', '-', '!', 'script', 'amp', '1'])
                   for _ in range(rnd.randrange(1, 200)))

    def t(out):
        try:
            unh(out).decode()
            return True
        except UnicodeDecodeError as e:
            return False, str(e)
    ask(f'html {h(page)}', f'a page of random marks ({k})', t)

# === Ask ===

r = subprocess.run(prog, input=''.join(a[0] + '\n' for a in asks).encode(), capture_output=True, timeout=300)
lines = r.stdout.decode().split('\n')
check('the program ends well, with an answer to every command', r.returncode == 0 and len(lines) == len(asks) + 1, (r.returncode, len(lines), len(asks), r.stderr.decode()[-400:]))
for (cmd, name, test), out in zip(asks, lines):
    try:
        res = test(out)
    except Exception as e:      # an answer that is not what the test reads
        res = (False, f'{type(e).__name__}: {e}: {out[:200]}')
    ok, more = res if isinstance(res, tuple) else (res, out[:300])
    check(name, ok, more)

if fails:
    print(f'{fails} of {count} checks of lib/mailtext.al failed')
    sys.exit(1)
print(f'mailtext: {count} checks passed')
