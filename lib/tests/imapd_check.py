#!/usr/bin/env python3
"""Check lib/imapd.al (the server of lib/tests/imapd_test.al) with
Python's imaplib and with a client of raw lines written here, against what
Python's email and mailbox packages make of the same messages: the login
(LOGIN, AUTHENTICATE PLAIN with and without SASL-IR, wrong passwords,
AUTHENTICATE OAUTHBEARER and XOAUTH2 with tokens right and wrong,
LOGINDISABLED and STARTTLS, TLS from the first byte), literals of both
kinds and one too large, SELECT and EXAMINE, APPEND with flags and dates,
FETCH of every item (ENVELOPE and BODYSTRUCTURE of messages with parts,
a message in a message, encoded words, lines in LF in the file), SEARCH
with every key, STORE, COPY, MOVE, EXPUNGE and their UID forms, the
mailboxes (CREATE, DELETE, RENAME, LIST, LSUB, STATUS, names in modified
UTF-7), IDLE and NOOP while other connections and other programs change
the Maildir, and commands that are wrong.  Then lib/imap.al, the client
of the library, against this server.

    imapd_check.py IMAPD_TEST IMAP_TEST PORT       (PORT and the two above it)
"""
import atexit, base64, email, email.header, email.utils, hashlib, imaplib, mailbox, os, re, shutil, socket, ssl
import subprocess, sys, tempfile, time
from email.mime.application import MIMEApplication
from email.mime.message import MIMEMessage
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText

prog, client, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
here = os.path.dirname(os.path.abspath(__file__))
chain, key, ca = (os.path.join(here, 'tls', f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
fails = count = 0
work = tempfile.mkdtemp(prefix='imapd-check-')


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL imapd: {name} {more}')


servers = []


@atexit.register
def stop_all():
    """No server stays behind, also when a check ends in an exception."""
    for s in servers:
        if s.poll() is None:
            s.kill()
    shutil.rmtree(work, ignore_errors=True)


def serve(mode, p, root):
    args = [prog, mode, str(p), root]
    if mode != 'plain':
        args += [chain, key]
    s = subprocess.Popen(args, stdout=subprocess.PIPE)
    servers.append(s)
    line = s.stdout.readline()
    check(f'{mode} server starts', line == b'listening\n', line)
    return s


# === A client of raw lines ===

class Raw:
    def __init__(self, p, tls=False, greet=True):
        self.sock = socket.create_connection(('127.0.0.1', p), timeout=20)
        if tls:
            ctx = ssl.create_default_context(cafile=ca)
            self.sock = ctx.wrap_socket(self.sock, server_hostname='localhost')
        self.buf = b''
        self.n = 0
        self.greeting = self.line() if greet else b''

    def fill(self):
        d = self.sock.recv(65536)
        if not d:
            raise EOFError('the server closed the connection')
        self.buf += d

    def line(self):
        """One response line with its literals."""
        out = b''
        while True:
            while b'\r\n' not in self.buf:
                self.fill()
            i = self.buf.index(b'\r\n')
            part, self.buf = self.buf[:i + 2], self.buf[i + 2:]
            out += part
            m = re.search(rb'\{(\d+)\}\r\n$', part)
            if not m:
                return out
            n = int(m.group(1))
            while len(self.buf) < n:
                self.fill()
            out += self.buf[:n]
            self.buf = self.buf[n:]

    def send(self, data):
        self.sock.sendall(data)

    def cmd(self, text, tag=None):
        """The untagged lines and the tagged one."""
        self.n += 1
        tag = tag or f'a{self.n}'
        self.send(f'{tag} '.encode() + (text.encode() if isinstance(text, str) else text) + b'\r\n')
        return self.until(tag)

    def until(self, tag):
        lines = []
        while True:
            l = self.line()
            if l.startswith(tag.encode() + b' '):
                return lines, l
            lines.append(l)

    def close(self):
        self.sock.close()


def ok(tagged):
    return b' OK ' in tagged[:40]


# === A reader of IMAP data ===

def parse(b, i=0):
    """The value at b[i] (atom, number, string, literal, NIL or list) and
    where it ends."""
    while i < len(b) and b[i:i + 1] == b' ':
        i += 1
    c = b[i:i + 1]
    if c == b'(':
        out, i = [], i + 1
        while True:
            while b[i:i + 1] == b' ':
                i += 1
            if b[i:i + 1] == b')':
                return out, i + 1
            v, i = parse(b, i)
            out.append(v)
    if c == b'"':
        out, i = b'', i + 1
        while b[i:i + 1] != b'"':
            if b[i:i + 1] == b'\\':
                i += 1
            out += b[i:i + 1]
            i += 1
        return out, i + 1
    if c == b'{':
        j = b.index(b'}', i)
        n = int(b[i + 1:j])
        start = j + 3
        return b[start:start + n], start + n
    j = i
    while j < len(b) and b[j:j + 1] not in (b' ', b'(', b')') and b[j:j + 1] != b'\r':
        if b[j:j + 1] == b'[':
            j = b.index(b']', j)
        j += 1
    w = b[i:j]
    return (None if w == b'NIL' else w), j


def fetch_items(line):
    """The items of an untagged FETCH as a dict, and the number."""
    m = re.match(rb'\* (\d+) FETCH ', line)
    lst, _ = parse(line, m.end())
    d = {}
    for k in range(0, len(lst), 2):
        d[lst[k].decode().upper()] = lst[k + 1]
    return int(m.group(1)), d


def fetches(lines):
    out = {}
    for l in lines:
        if re.match(rb'\* \d+ FETCH ', l):
            n, d = fetch_items(l)
            out.setdefault(n, {}).update(d)
    return out


# === What the messages should give ===

def crlf(b):
    return re.sub(rb'(?<!\r)\n', b'\r\n', b)


def b_str(v):
    return v if isinstance(v, bytes) else (v.encode() if v is not None else None)


def env_addrs(msg, name, other=None):
    vals = msg.get_all(name) or (msg.get_all(other) if other else None)
    if not vals:
        return None
    out = []
    for nm, addr in email.utils.getaddresses([vals[0]]):
        local, _, dom = addr.rpartition('@')
        out.append([b_str(nm) if nm else None, None, b_str(local), b_str(dom) if dom else None])
    return out or None


def unfold(v):
    return None if v is None else re.sub(r'\r?\n', '', str(v)).strip().encode('utf-8', 'surrogateescape')


def envelope(msg):
    return [unfold(msg['date']), unfold(msg['subject']), env_addrs(msg, 'from'), env_addrs(msg, 'sender', 'from'),
            env_addrs(msg, 'reply-to', 'from'), env_addrs(msg, 'to'), env_addrs(msg, 'cc'), env_addrs(msg, 'bcc'),
            unfold(msg['in-reply-to']), unfold(msg['message-id'])]


def lines_of(b):
    return b.count(b'\n') + (1 if b and not b.endswith(b'\n') else 0)


def params(part, field):
    if part.get(field) is None:
        return [b'charset', b'us-ascii'] if field == 'content-type' else None
    ps = part.get_params(header=field, unquote=True)[1:]
    out = []
    for k, v in ps:
        out += [k.encode(), (v if isinstance(v, str) else '').encode()]
    return out or None


def body_bytes(part):
    p = part.get_payload()
    return p.encode('ascii', 'surrogateescape') if isinstance(p, str) else b''


def raw_body(raw, part):
    """The body of a message/rfc822 part as it is in the raw message: what
    follows its header, up to the CR LF before the next boundary."""
    head = part.as_bytes().split(b'\n\n')[0].replace(b'\n', b'\r\n') + b'\r\n\r\n'
    a = raw.index(head) + len(head)
    z = raw.index(b'\r\n--', a)
    return raw[a:z]


def structure(part, ext=True, raw=None):
    """BODYSTRUCTURE of a part of Python's email, as parse() reads one."""
    ctype = part.get_content_type()
    main, sub = ctype.split('/')
    if part.is_multipart() and main == 'multipart':
        out = [structure(p, ext, raw) for p in part.get_payload()]
        out.append(sub.encode())
        if ext:
            disp = part.get('content-disposition')
            out += [params(part, 'content-type'),
                    [disp.split(';')[0].strip().encode(), params(part, 'content-disposition')] if disp else None, None, None]
        return out
    raw = body_bytes(part) if main != 'message' else raw_body(raw, part)
    out = [main.encode(), sub.encode(), params(part, 'content-type'), unfold(part['content-id']),
           unfold(part['content-description']), unfold(part['content-transfer-encoding']) or b'7bit', str(len(raw)).encode()]
    if ctype == 'message/rfc822':
        inner = part.get_payload()[0]
        out += [envelope(inner), structure(inner, ext, raw), str(lines_of(raw)).encode()]
    elif main == 'text':
        out.append(str(lines_of(raw)).encode())
    if ext:
        disp = part.get('content-disposition')
        out += [None, [disp.split(';')[0].strip().encode(), params(part, 'content-disposition')] if disp else None, None, None]
    return out


def lower(v):
    """Types, subtypes and the names of parameters in lower case."""
    if isinstance(v, list):
        return [lower(x) for x in v]
    if isinstance(v, bytes):
        return v.lower()
    return v


# === The messages ===

plain = (b'From: Ann Example <ann@example.org>\r\nTo: Bob <bob@example.net>, cy@example.net\r\nCc: dee@example.com\r\n'
         b'Subject: Lunch on Friday\r\nDate: Tue, 1 Jul 2003 10:52:37 +0200\r\nMessage-ID: <lunch@example.org>\r\n'
         b'X-Custom: tangerine\r\n\r\nShall we meet at noon?\r\nThe usual place.\r\n')
utf = MIMEText('Grüße aus Köln, und ein Wort: Zwetschgenkuchen.\n', 'plain', 'utf-8')
utf['From'] = '=?utf-8?q?J=C3=BCrgen?= <jurgen@example.de>'
utf['To'] = 'ann@example.org'
utf['Subject'] = email.header.Header('Grüße aus Köln', 'utf-8').encode()
utf['Date'] = 'Wed, 2 Jul 2003 08:00:00 +0000'
utf['Reply-To'] = 'list@example.de'
utf = crlf(utf.as_bytes())
mixed = MIMEMultipart('mixed')
mixed['From'] = 'cy@example.net'
mixed['To'] = 'ann@example.org'
mixed['Subject'] = 'The report, with parts'
mixed['Date'] = 'Thu, 3 Jul 2003 12:00:00 -0500'
alt = MIMEMultipart('alternative')
alt.attach(MIMEText('The report is attached.\nSee the numbers.\n', 'plain'))
alt.attach(MIMEText('<p>The report is <b>attached</b>.</p>\n', 'html'))
mixed.attach(alt)
att = MIMEApplication(bytes(range(256)) * 4, 'octet-stream')
att.add_header('Content-Disposition', 'attachment', filename='numbers.bin')
att.add_header('Content-ID', '<numbers@example.net>')
mixed.attach(att)
inner = MIMEText('A message inside a message: kumquat.\n')
inner['From'] = 'dee@example.com'
inner['Subject'] = 'Forwarded'
inner['Date'] = 'Fri, 4 Jul 2003 00:00:00 +0000'
mixed.attach(MIMEMessage(email.message_from_bytes(inner.as_bytes())))
mixed = crlf(mixed.as_bytes())
big = (b'From: bulk@example.com\r\nSubject: A large one\r\nDate: Sat, 5 Jul 2003 00:00:00 +0000\r\n\r\n'
       + b''.join(b'line %05d of the large message %s\r\n' % (k, b'x' * 40) for k in range(3000)))
msgs = [plain, utf, mixed, big]
dates = [1057049557, 1057132800, 1057251600, 1057363200]     # INTERNALDATE of each, by APPEND


def idate(t):
    return time.strftime('"%d-%b-%Y %H:%M:%S +0000"', time.gmtime(t))


root = os.path.join(work, 'mail')
os.makedirs(root)
srv = serve('plain', port, root)

# --- the login ---

r = Raw(port)
check('greeting', r.greeting.startswith(b'* OK [CAPABILITY IMAP4rev1') and b'AUTH=PLAIN' in r.greeting, r.greeting)
lines, t = r.cmd('CAPABILITY')
check('CAPABILITY', ok(t) and b'IDLE' in lines[0] and b'UIDPLUS' in lines[0] and b'MOVE' in lines[0], lines)
lines, t = r.cmd('SELECT INBOX')
check('SELECT before the login', b' BAD ' in t, t)
lines, t = r.cmd('LOGIN ann wrong')
check('a wrong password', b'NO [AUTHENTICATIONFAILED]' in t, t)
lines, t = r.cmd('LOGIN nobody secret')
check('a wrong name', b'NO [AUTHENTICATIONFAILED]' in t, t)
# a synchronizing literal: the server asks for it
r.send(b'L1 LOGIN {3}\r\n')
cont = r.line()
check('a literal gets its "+"', cont.startswith(b'+'), cont)
r.send(b'ann {6}\r\n')
cont = r.line()
r.send(b'secret\r\n')
lines, t = r.until('L1')
check('LOGIN with two literals', ok(t), t)
lines, t = r.cmd('LOGOUT')
check('LOGOUT', ok(t) and lines and lines[0].startswith(b'* BYE'), (lines, t))
r.close()
# LITERAL+ and a literal that is too large
r = Raw(port)
r.send(b'L2 LOGIN {3+}\r\nbob {9+}\r\npass word\r\n')
lines, t = r.until('L2')
check('LOGIN with LITERAL+ and a blank in the password', ok(t), t)
r.send(b'L3 APPEND INBOX {999999999}\r\n')
lines, t = r.until('L3')
check('a literal too large: NO, and no "+"', b'NO [TOOBIG]' in t and not lines, (lines, t))
lines, t = r.cmd('NOOP')
check('the connection goes on', ok(t), t)
r.close()
# AUTHENTICATE PLAIN, with SASL-IR and without
r = Raw(port)
lines, t = r.cmd('AUTHENTICATE PLAIN ' + base64.b64encode(b'\0ann\0secret').decode())
check('AUTHENTICATE PLAIN with SASL-IR', ok(t), t)
r.close()
r = Raw(port)
r.send(b'A1 AUTHENTICATE PLAIN\r\n')
cont = r.line()
r.send(base64.b64encode(b'admin\0bob\0pass word') + b'\r\n')
lines, t = r.until('A1')
check('AUTHENTICATE PLAIN after "+"', cont.startswith(b'+') and ok(t), (cont, t))
r.close()
r = Raw(port)
r.send(b'A1 AUTHENTICATE PLAIN\r\n')
r.line()
r.send(b'*\r\n')
lines, t = r.until('A1')
check('AUTHENTICATE cancelled', b' BAD ' in t, t)
lines, t = r.cmd('AUTHENTICATE PLAIN ' + base64.b64encode(b'\0ann\0nope').decode())
check('AUTHENTICATE with a wrong password', b'NO [AUTHENTICATIONFAILED]' in t, t)
r.close()
# AUTHENTICATE OAUTHBEARER and XOAUTH2 (lib/sasl.al)
b64 = lambda b: base64.b64encode(b).decode()
bearer = lambda user, token: b'n,a=' + user.replace(b'=', b'=3D').replace(b',', b'=2C') + b',\x01host=localhost\x01port=143\x01auth=Bearer ' + token + b'\x01\x01'
xoauth2 = lambda user, token: b'user=' + user + b'\x01auth=Bearer ' + token + b'\x01\x01'
check('AUTH=OAUTHBEARER and AUTH=XOAUTH2 offered', b'AUTH=OAUTHBEARER AUTH=XOAUTH2' in r.greeting, r.greeting)
r = Raw(port)
lines, t = r.cmd('AUTHENTICATE OAUTHBEARER ' + b64(bearer(b'ann', b'ann-token')))
check('AUTHENTICATE OAUTHBEARER with SASL-IR', ok(t), t)
lines, t = r.cmd('SELECT INBOX')
check('a login by a token opens the mailboxes', ok(t), t)
r.close()
r = Raw(port)
r.send(b'A1 AUTHENTICATE XOAUTH2\r\n')
cont = r.line()
r.send(b64(xoauth2(b'bob', b'bob-token')).encode() + b'\r\n')
lines, t = r.until('A1')
check('AUTHENTICATE XOAUTH2 after "+"', cont.startswith(b'+') and ok(t), (cont, t))
r.close()
r = Raw(port)
r.send(b'A1 AUTHENTICATE OAUTHBEARER ' + b64(bearer(b'ann', b'old-token')).encode() + b'\r\n')
cont = r.line()
why = base64.b64decode(cont[2:].strip()) if cont.startswith(b'+ ') else b''
check('a token refused: the JSON of RFC 7628', b'"status":"invalid_token"' in why, cont)
r.send(b'AQ==\r\n')
lines, t = r.until('A1')
check('... then NO after the client\'s end', b'NO [AUTHENTICATIONFAILED]' in t, t)
r.send(b'A2 AUTHENTICATE XOAUTH2 ' + b64(xoauth2(b'ann', b'bob-token')).encode() + b'\r\n')
cont = r.line()
why = base64.b64decode(cont[2:].strip()) if cont.startswith(b'+ ') else b''
check('XOAUTH2: a token refused, the JSON with 401', b'"status":"401"' in why, cont)
r.send(b'\r\n')
lines, t = r.until('A2')
check('... then NO after an empty line', b'NO [AUTHENTICATIONFAILED]' in t, t)
for name, resp in [('no token', b'n,a=ann,\x01auth=Bearer \x01\x01'), ('no end', b'n,a=ann,\x01auth=Bearer ann-token\x01'),
                   ('channel binding', b'p=tls-unique,a=ann,\x01auth=Bearer ann-token\x01\x01'), ('another scheme', b'n,a=ann,\x01auth=Basic ann-token\x01\x01'),
                   ('a bad escape in the name', b'n,a=a=41nn,\x01auth=Bearer ann-token\x01\x01')]:
    lines, t = r.cmd('AUTHENTICATE OAUTHBEARER ' + b64(resp))
    check(f'OAUTHBEARER: {name} is BAD', b' BAD ' in t, t)
lines, t = r.cmd('AUTHENTICATE XOAUTH2 ' + b64(b'auth=Bearer ann-token\x01\x01'))
check('XOAUTH2 without user= is BAD', b' BAD ' in t, t)
lines, t = r.cmd('AUTHENTICATE XOAUTH2 not-base64!')
check('a token not in base64 is BAD', b' BAD ' in t, t)
lines, t = r.cmd('SELECT INBOX')
check('no login after them', b' BAD ' in t, t)
r.close()
m = imaplib.IMAP4('127.0.0.1', port)
typ, data = m.authenticate('XOAUTH2', lambda _: xoauth2(b'ann', b'ann-token'))
check('imaplib: AUTHENTICATE XOAUTH2', typ == 'OK', (typ, data))
m.logout()

# --- APPEND and SELECT ---

m = imaplib.IMAP4('127.0.0.1', port)
m.login('ann', 'secret')
typ, data = m.select('INBOX')
check('SELECT of an empty INBOX', typ == 'OK' and data == [b'0'], (typ, data))
uids = []
for k, (msg, t) in enumerate(zip(msgs, dates)):
    flags = '(\\Seen)' if k == 0 else ('(\\Flagged \\Answered)' if k == 2 else None)
    typ, data = m.append('INBOX', flags, idate(t), msg)
    mm = re.search(rb'APPENDUID (\d+) (\d+)', data[0])
    check(f'APPEND {k}', typ == 'OK' and mm is not None, data)
    if mm:
        uids.append(int(mm.group(2)))
check('APPENDUID: 1 to 4', uids == [1, 2, 3, 4], uids)
validity = int(m.response('UIDVALIDITY')[1][0] or 0) if False else None
m.logout()

# Python delivers one with LF only, straight into the Maildir
box = mailbox.Maildir(os.path.join(root, 'ann'), factory=None)
lf_msg = b'From: lf@example.org\nSubject: Lines in LF\nDate: Sun, 6 Jul 2003 00:00:00 +0000\n\nOne.\nTwo.\n'
lf_key = box.add(lf_msg)
box.close()
msgs.append(crlf(lf_msg))

r = Raw(port)
r.cmd('LOGIN ann secret')
lines, t = r.cmd('SELECT INBOX')
text = b''.join(lines)
check('SELECT: 5 EXISTS', b'* 5 EXISTS' in text, text)
check('SELECT: RECENT', re.search(rb'\* (\d+) RECENT', text) is not None, text)
check('SELECT: UNSEEN 2', b'[UNSEEN 2]' in text, text)
check('SELECT: UIDNEXT 6', b'[UIDNEXT 6]' in text, text)
check('SELECT: READ-WRITE', b'[READ-WRITE]' in t, t)
check('SELECT: the flags', b'* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)' in text, text)
validity = int(re.search(rb'UIDVALIDITY (\d+)', text).group(1))
box = mailbox.Maildir(os.path.join(root, 'ann'), factory=None)
check('SELECT moved what was new to cur/', all(box.get_message(k).get_subdir() == 'cur' for k in box.keys()),
      [box.get_message(k).get_subdir() for k in box.keys()])
box.close()

# --- FETCH ---

lines, t = r.cmd('FETCH 1:5 (UID FLAGS INTERNALDATE RFC822.SIZE)')
f = fetches(lines)
check('FETCH: five answers', ok(t) and sorted(f) == [1, 2, 3, 4, 5], (sorted(f), t))
for k in range(1, 6):
    d = f.get(k, {})
    check(f'FETCH {k}: UID', d.get('UID') == str(k).encode(), d.get('UID'))
    check(f'FETCH {k}: RFC822.SIZE', d.get('RFC822.SIZE') == str(len(msgs[k - 1])).encode(), (d.get('RFC822.SIZE'), len(msgs[k - 1])))
    if k <= 4:
        check(f'FETCH {k}: INTERNALDATE', d.get('INTERNALDATE') == idate(dates[k - 1]).strip('"').encode(), d.get('INTERNALDATE'))
check('FETCH: flags of APPEND', f[1].get('FLAGS') == [b'\\Seen'] and sorted(f[3].get('FLAGS') or []) == [b'\\Answered', b'\\Flagged'], (f[1].get('FLAGS'), f[3].get('FLAGS')))
check('FETCH: \\Recent of the one that came by the files', b'\\Recent' in (f[5].get('FLAGS') or []), f[5].get('FLAGS'))
lines, t = r.cmd('FETCH 1:5 (ENVELOPE BODYSTRUCTURE)')
f = fetches(lines)
for k in range(1, 6):
    pm = email.message_from_bytes(msgs[k - 1])
    check(f'ENVELOPE of {k}', f.get(k, {}).get('ENVELOPE') == envelope(pm), (f.get(k, {}).get('ENVELOPE'), envelope(pm)))
    check(f'BODYSTRUCTURE of {k}', lower(f.get(k, {}).get('BODYSTRUCTURE')) == lower(structure(pm, True, msgs[k - 1])),
          f"\n  {f.get(k, {}).get('BODYSTRUCTURE')}\n  {structure(pm, True, msgs[k - 1])}")
lines, t = r.cmd('FETCH 3 BODY')
f = fetches(lines)
check('BODY (no extensions)', lower(f.get(3, {}).get('BODY')) == lower(structure(email.message_from_bytes(mixed), False, mixed)), f.get(3))
# the sections
pm = email.message_from_bytes(mixed)
hdr_end = mixed.index(b'\r\n\r\n') + 4
sections = {
    'BODY.PEEK[]': mixed,
    'BODY.PEEK[HEADER]': mixed[:hdr_end],
    'BODY.PEEK[TEXT]': mixed[hdr_end:],
    'BODY.PEEK[1]': None, 'BODY.PEEK[1.1]': body_bytes(pm.get_payload()[0].get_payload()[0]),
    'BODY.PEEK[1.2]': body_bytes(pm.get_payload()[0].get_payload()[1]),
    'BODY.PEEK[2]': body_bytes(pm.get_payload()[1]),
    'BODY.PEEK[3]': raw_body(mixed, pm.get_payload()[2]),
    'BODY.PEEK[3.HEADER]': None, 'BODY.PEEK[3.TEXT]': b'A message inside a message: kumquat.\r\n',
    'BODY.PEEK[3.1]': b'A message inside a message: kumquat.\r\n',
    'BODY.PEEK[2.MIME]': None,
    'BODY.PEEK[HEADER.FIELDS (SUBJECT DATE)]': b'Subject: The report, with parts\r\nDate: Thu, 3 Jul 2003 12:00:00 -0500\r\n\r\n',
    'BODY.PEEK[HEADER.FIELDS.NOT (SUBJECT DATE MIME-VERSION CONTENT-TYPE)]': b'From: cy@example.net\r\nTo: ann@example.org\r\n\r\n',
    'BODY.PEEK[]<0.20>': mixed[:20], 'BODY.PEEK[TEXT]<10.30>': mixed[hdr_end + 10:hdr_end + 40],
    'BODY.PEEK[]<99999999.10>': b'',
}
for item, want in sections.items():
    lines, t = r.cmd(f'FETCH 3 ({item})')
    f = fetches(lines).get(3, {})
    name = item.replace('BODY.PEEK', 'BODY')
    if '<' in name:
        name = name[:name.index('<')] + '<' + name[name.index('<') + 1:].split('.')[0] + '>'
    got = f.get(name.upper())
    if want is None:
        check(f'FETCH 3 {item}', ok(t) and isinstance(got, bytes) and len(got) > 0, (t, list(f)))
    else:
        check(f'FETCH 3 {item}', ok(t) and got == want, (t, list(f), (got or b'')[:80], want[:80]))
# a part that is not there
lines, t = r.cmd('FETCH 3 (BODY.PEEK[7])')
check('a part that is not there: NIL', fetches(lines).get(3, {}).get('BODY[7]', b'x') is None, lines)
# 3.MIME is the header of the part of the message
lines, t = r.cmd('FETCH 3 (BODY.PEEK[3.MIME] BODY.PEEK[1.1.MIME])')
f = fetches(lines).get(3, {})
check('MIME of parts', (f.get('BODY[3.MIME]') or b'').lower().startswith(b'content-type: message/rfc822') and b'text/plain' in (f.get('BODY[1.1.MIME]') or b''), f)
# the large message, in pieces of the server
lines, t = r.cmd('FETCH 4 (BODY.PEEK[])')
check('the large message', fetches(lines).get(4, {}).get('BODY[]') == big, len(fetches(lines).get(4, {}).get('BODY[]') or b''))
# the message of LF lines comes in CR LF
lines, t = r.cmd('FETCH 5 (BODY.PEEK[] BODY.PEEK[TEXT])')
f = fetches(lines).get(5, {})
check('LF lines go out in CR LF', f.get('BODY[]') == crlf(lf_msg) and f.get('BODY[TEXT]') == b'One.\r\nTwo.\r\n', f)
# RFC822 items, macros, and \Seen
lines, t = r.cmd('FETCH 2 (RFC822.HEADER)')
f = fetches(lines).get(2, {})
check('RFC822.HEADER does not set \\Seen', f.get('RFC822.HEADER') == utf[:utf.index(b'\r\n\r\n') + 4] and 'FLAGS' not in f, f.keys())
lines, t = r.cmd('FETCH 2 (BODY[TEXT])')
f = fetches(lines).get(2, {})
check('BODY[TEXT] sets \\Seen, and says so', b'\\Seen' in (f.get('FLAGS') or []), f)
lines, t = r.cmd('FETCH 2 RFC822')
check('RFC822', fetches(lines).get(2, {}).get('RFC822') == utf, t)
lines, t = r.cmd('FETCH 1:2 ALL')
f = fetches(lines)
check('ALL', all(set(f[k]) == {'FLAGS', 'INTERNALDATE', 'RFC822.SIZE', 'ENVELOPE'} for k in (1, 2)), f.get(1, {}).keys())
lines, t = r.cmd('FETCH 1 FAST')
check('FAST', set(fetches(lines)[1]) == {'FLAGS', 'INTERNALDATE', 'RFC822.SIZE'}, lines)
lines, t = r.cmd('FETCH 1 FULL')
check('FULL', set(fetches(lines)[1]) == {'FLAGS', 'INTERNALDATE', 'RFC822.SIZE', 'ENVELOPE', 'BODY'}, lines)
lines, t = r.cmd('UID FETCH 2:4 (FLAGS)')
check('UID FETCH has UID', sorted(fetches(lines)) == [2, 3, 4] and all('UID' in d for d in fetches(lines).values()), lines)
lines, t = r.cmd('UID FETCH 9:* (FLAGS)')
check('UID FETCH 9:* gives the last one', list(fetches(lines)) == [5], lines)
lines, t = r.cmd('FETCH 9 (FLAGS)')
check('FETCH of a number that is not there: BAD', b' BAD ' in t, t)
lines, t = r.cmd('FETCH 1 (BODY[HEADER.FIELDS SUBJECT])')
check('FETCH that is wrong: BAD', b' BAD ' in t, t)

# --- SEARCH ---

def search(crit, uid=False):
    lines, t = r.cmd(('UID ' if uid else '') + 'SEARCH ' + crit)
    if not ok(t):
        return None
    for l in lines:
        if l.startswith(b'* SEARCH'):
            return [int(x) for x in l[8:].split()]
    return []

searches = {
    'ALL': [1, 2, 3, 4, 5], 'SEEN': [1, 2], 'UNSEEN': [3, 4, 5], 'FLAGGED': [3], 'ANSWERED': [3], 'UNANSWERED': [1, 2, 4, 5],
    'DELETED': [], 'UNDELETED': [1, 2, 3, 4, 5], 'DRAFT': [], 'RECENT': [5], 'NEW': [5], 'OLD': [1, 2, 3, 4],
    'FROM ann': [1], 'FROM "Ann Example"': [1], 'FROM jürgen': None, 'TO cy@example.net': [1], 'CC dee': [1], 'BCC anyone': [],
    'SUBJECT lunch': [1], 'SUBJECT "the REPORT"': [3], 'HEADER X-Custom tangerine': [1], 'HEADER X-Custom ""': [1],
    'HEADER Message-ID lunch@example.org': [1],
    'BODY noon': [1], 'BODY kumquat': [3], 'BODY Zwetschgenkuchen': [2], 'TEXT tangerine': [1], 'TEXT noon': [1],
    'TEXT "Lines in LF"': [5],
    'LARGER 100000': [4], 'SMALLER 400': [k + 1 for k in range(5) if len(msgs[k]) < 400], 'NOT LARGER 100000': [1, 2, 3, 5],
    'OR FLAGGED SEEN': [1, 2, 3], 'NOT OR FLAGGED SEEN': [4, 5], '(SEEN NOT FROM ann)': [2], 'SEEN FROM ann': [1],
    '2:4': [2, 3, 4], '4:*': [4, 5], '*': [5], 'UID 1,3': [1, 3], 'UID 4:*': [4, 5],
    'SINCE 3-Jul-2003': [3, 4, 5], 'BEFORE 3-Jul-2003': [1, 2], 'ON 2-Jul-2003': [2],
    'SENTSINCE 3-Jul-2003': [3, 4, 5], 'SENTBEFORE 2-Jul-2003': [1], 'SENTON 03-Jul-2003': [3],
    'KEYWORD $Junk': [], 'UNKEYWORD $Junk': [1, 2, 3, 4, 5], 'CHARSET US-ASCII ALL': [1, 2, 3, 4, 5],
}
# the internal date of the one Python delivered is now
for crit, want in searches.items():
    got = search(crit)
    if crit.startswith('SINCE') or crit.startswith('ON') or crit.startswith('BEFORE'):
        pass
    check(f'SEARCH {crit}', got == want, f'{got} {want}')
check('UID SEARCH', search('FLAGGED', True) == [3], search('FLAGGED', True))
# UTF-8 in a literal
r.n += 1
r.send(f'a{r.n} SEARCH CHARSET UTF-8 SUBJECT {{{len("Grüße".encode())}}}\r\n'.encode())
r.line()
r.send('Grüße'.encode() + b'\r\n')
lines, t = r.until(f'a{r.n}')
check('SEARCH CHARSET UTF-8 SUBJECT (an encoded word)', ok(t) and lines == [b'* SEARCH 2\r\n'], (lines, t))
lines, t = r.cmd('SEARCH CHARSET KOI8-R ALL')
check('SEARCH with a charset that is not known', b'BADCHARSET' in t, t)
lines, t = r.cmd('SEARCH FROM')
check('SEARCH that is wrong: BAD', b' BAD ' in t, t)
# keys in keys: at most 32 deep, and about a thousand keys.  The reader and the
# search call themselves for a key in a key, and a command of 60,000 "("
# ended the server.
check('SEARCH keys 30 deep', search('(' * 30 + 'ALL' + ')' * 30) == [1, 2, 3, 4, 5])
lines, t = r.cmd('SEARCH ' + '(' * 40 + 'ALL' + ')' * 40)
check('SEARCH keys 40 deep: BAD', b' BAD ' in t, t)
lines, t = r.cmd('SEARCH ' + '(' * 30000 + 'ALL' + ')' * 30000)
check('SEARCH keys 30000 deep: BAD', b' BAD ' in t, t)
lines, t = r.cmd('SEARCH ' + 'NOT ' * 15000 + 'ALL')
check('SEARCH with 15000 NOT: BAD', b' BAD ' in t, t)
lines, t = r.cmd('SEARCH ' + ' '.join(['ALL'] * 1500))
check('SEARCH with 1500 keys: BAD', b' BAD ' in t, t)
check('SEARCH with 900 keys', search(' '.join(['ALL'] * 900)) == [1, 2, 3, 4, 5])
check('and the server lives', srv.poll() is None and search('ALL') == [1, 2, 3, 4, 5])

# --- STORE ---

lines, t = r.cmd('STORE 4 +FLAGS (\\Seen \\Flagged)')
check('STORE +FLAGS', ok(t) and fetches(lines).get(4, {}).get('FLAGS') == [b'\\Flagged', b'\\Seen'], lines)
lines, t = r.cmd('STORE 4 -FLAGS (\\Flagged)')
check('STORE -FLAGS', fetches(lines).get(4, {}).get('FLAGS') == [b'\\Seen'], lines)
lines, t = r.cmd('STORE 4 FLAGS.SILENT (\\Draft \\Answered)')
check('STORE FLAGS.SILENT', ok(t) and lines == [], lines)
lines, t = r.cmd('UID STORE 4 +FLAGS \\Flagged')
check('UID STORE without parentheses', fetches(lines).get(4, {}).get('UID') == b'4' and fetches(lines)[4].get('FLAGS') == [b'\\Answered', b'\\Flagged', b'\\Draft'], lines)
box = mailbox.Maildir(os.path.join(root, 'ann'), factory=None)
flags = sorted(box.get_message(k).get_flags() for k in box.keys())
check('STORE: the flags in the names of the files', flags == sorted(['S', 'S', 'FR', 'DFR', '']), flags)
box.close()

# --- mailboxes ---

lines, t = r.cmd('CREATE Archive')
check('CREATE', ok(t), t)
lines, t = r.cmd('CREATE Archive')
check('CREATE again', b'ALREADYEXISTS' in t, t)
lines, t = r.cmd('CREATE INBOX')
check('CREATE INBOX', b' NO ' in t, t)
lines, t = r.cmd('CREATE "Lists.alang."')
check('CREATE with the delimiter at the end', ok(t) and os.path.isdir(os.path.join(root, 'ann', '.Lists.alang')), t)
name7 = 'Entw&APw-rfe'
lines, t = r.cmd(f'CREATE {name7}')
check('CREATE of a name in modified UTF-7', ok(t) and os.path.isdir(os.path.join(root, 'ann', '.Entwürfe')), t)
lines, t = r.cmd('CREATE "a/b"')
check('CREATE with "/": NO', b' NO ' in t, t)
lines, t = r.cmd('CREATE "..x"')
check('CREATE of an empty part: NO', b' NO ' in t, t)
lines, t = r.cmd('LIST "" "*"')
got = [(parse(l, 7)[0], parse(l, parse(l, 7)[1])[0], parse(l, parse(l, parse(l, 7)[1])[1])[0]) for l in lines]
names = [g[2] for g in got]
check('LIST "" "*"', ok(t) and names == [b'Archive', name7.encode(), b'INBOX', b'Lists', b'Lists.alang'], names)
attrs = dict((g[2], g[0]) for g in got)
check('LIST: \\Noselect of a parent that is no folder', attrs.get(b'Lists') == [b'\\Noselect', b'\\HasChildren'], attrs.get(b'Lists'))
check('LIST: special use', attrs.get(b'Archive') == [b'\\HasNoChildren', b'\\Archive'], attrs.get(b'Archive'))
check('LIST: the delimiter', all(g[1] == b'.' for g in got), got)
lines, t = r.cmd('LIST "" "%"')
check('LIST "" "%"', [parse(l, parse(l, parse(l, 7)[1])[1])[0] for l in lines] == [b'Archive', name7.encode(), b'INBOX', b'Lists'], lines)
lines, t = r.cmd('LIST "Lists." "%"')
check('LIST with a reference', [parse(l, parse(l, parse(l, 7)[1])[1])[0] for l in lines] == [b'Lists.alang'], lines)
lines, t = r.cmd('LIST "" ""')
check('LIST "" "": the delimiter', lines == [b'* LIST (\\Noselect) "." ""\r\n'], lines)
lines, t = r.cmd('LIST "" inbox')
check('LIST of INBOX in any case', len(lines) == 1 and b'"INBOX"' in lines[0], lines)
# many "*" against a long name: the time must not double with each of them
# (the server tried every place for every "*" in turn, and this pattern held
# it, and every other connection with it, for longer than anybody waits)
long_name = 'a' * 200
lines, t = r.cmd(f'CREATE {long_name}')
check('CREATE of a name of 200 letters', ok(t), t)
t0 = time.time()
lines, t = r.cmd('LIST "" "' + '*a' * 30 + 'b"')
check('LIST with thirty * that finds nothing', ok(t) and lines == [] and time.time() - t0 < 5, (len(lines), time.time() - t0))
lines, t = r.cmd('LIST "" "' + '*a' * 30 + '"')
check('LIST with thirty * that finds the name', ok(t) and len(lines) == 1 and long_name.encode() in lines[0], lines)
lines, t = r.cmd('LIST "" "' + '%a' * 30 + '%"')
check('LIST with thirty % that finds the name', ok(t) and len(lines) == 1, lines)
lines, t = r.cmd('LIST "" "L%.%l*g"')
check('LIST with % on both sides of the delimiter', ok(t) and [parse(l, parse(l, parse(l, 7)[1])[1])[0] for l in lines] == [b'Lists.alang'], lines)
lines, t = r.cmd('LIST "" "L%g"')
check('LIST: % does not pass the delimiter', ok(t) and lines == [], lines)
lines, t = r.cmd(f'DELETE {long_name}')
check('DELETE of the long name', ok(t), t)
r.cmd('SUBSCRIBE Archive')
r.cmd(f'SUBSCRIBE {name7}')
lines, t = r.cmd('LSUB "" "*"')
check('LSUB', [parse(l, parse(l, parse(l, 7)[1])[1])[0] for l in lines] == [b'Archive', name7.encode()], lines)
r.cmd(f'UNSUBSCRIBE {name7}')
lines, t = r.cmd('LSUB "" "*"')
check('UNSUBSCRIBE', len(lines) == 1, lines)
lines, t = r.cmd('NAMESPACE')
check('NAMESPACE', lines == [b'* NAMESPACE (("" ".")) NIL NIL\r\n'], lines)

# --- COPY, MOVE, EXPUNGE ---

lines, t = r.cmd('COPY 1:2 Archive')
m2 = re.search(rb'COPYUID (\d+) (\S+) (\S+)\]', t)
check('COPY with COPYUID', ok(t) and m2 is not None and m2.group(2) == b'1:2' and m2.group(3) == b'1,2', t)
lines, t = r.cmd('COPY 1 Nowhere')
check('COPY to a mailbox that is not there', b'TRYCREATE' in t, t)
lines, t = r.cmd('STATUS Archive (MESSAGES RECENT UIDNEXT UIDVALIDITY UNSEEN)')
st = dict(zip(*[iter(parse(lines[0], lines[0].index(b'('))[0])] * 2))
check('STATUS', st.get(b'MESSAGES') == b'2' and st.get(b'UIDNEXT') == b'3' and st.get(b'UNSEEN') == b'0', st)
lines, t = r.cmd('UID MOVE 3 Archive')
text = b''.join(lines)
check('UID MOVE: COPYUID, then EXPUNGE', ok(t) and b'[COPYUID' in text and b'* 3 EXPUNGE' in text and text.index(b'COPYUID') < text.index(b'EXPUNGE'), lines)
lines, t = r.cmd('FETCH 1:* UID')
check('after MOVE: 4 messages, UIDs 1 2 4 5', [fetches(lines)[k]['UID'] for k in sorted(fetches(lines))] == [b'1', b'2', b'4', b'5'], lines)
lines, t = r.cmd('STORE 1,3 +FLAGS.SILENT (\\Deleted)')
lines, t = r.cmd('UID EXPUNGE 4')
check('UID EXPUNGE of one of the two', ok(t) and lines == [b'* 3 EXPUNGE\r\n'], lines)
lines, t = r.cmd('EXPUNGE')
check('EXPUNGE of the other', ok(t) and lines == [b'* 1 EXPUNGE\r\n'], lines)
lines, t = r.cmd('UID SEARCH ALL')
check('what is left: UIDs 2 and 5', lines == [b'* SEARCH 2 5\r\n'], lines)
lines, t = r.cmd('RENAME Archive Old')
check('RENAME', ok(t) and os.path.isdir(os.path.join(root, 'ann', '.Old')) and not os.path.exists(os.path.join(root, 'ann', '.Archive')), t)
lines, t = r.cmd('DELETE Old')
check('DELETE', ok(t) and not os.path.exists(os.path.join(root, 'ann', '.Old')), t)
lines, t = r.cmd('DELETE INBOX')
check('DELETE INBOX: NO', b' NO ' in t, t)
lines, t = r.cmd('SELECT Nowhere')
check('SELECT of a mailbox that is not there', b'NO [NONEXISTENT]' in t, t)
lines, t = r.cmd('FETCH 1 FLAGS')
check('no mailbox after a SELECT that failed', b' BAD ' in t, t)

# --- other connections and programs ---

lines, t = r.cmd('SELECT INBOX')
r2 = Raw(port)
r2.cmd('LOGIN ann secret')
lines, t = r2.cmd('EXAMINE INBOX')
check('EXAMINE: READ-ONLY', b'[READ-ONLY]' in t, t)
lines, t = r2.cmd('STORE 1 +FLAGS (\\Flagged)')
check('STORE in EXAMINE: NO', b' NO ' in t, t)
lines, t = r2.cmd('FETCH 1 (BODY[TEXT])')
check('FETCH in EXAMINE sets no \\Seen', 'FLAGS' not in fetches(lines).get(1, {}), lines)
# IDLE: another connection appends, a program delivers, a program
# changes flags and takes one away
r.send(b'I1 IDLE\r\n')
cont = r.line()
check('IDLE', cont.startswith(b'+'), cont)
m = imaplib.IMAP4('127.0.0.1', port)
m.login('ann', 'secret')
m.append('INBOX', None, None, b'Subject: news\r\n\r\nnew\r\n')
m.logout()
l1 = r.line()
l2 = r.line()
check('IDLE: EXISTS of an APPEND of another connection', l1 == b'* 3 EXISTS\r\n' and l2 == b'* 1 RECENT\r\n', (l1, l2))
box = mailbox.Maildir(os.path.join(root, 'ann'), factory=None)
box.add(b'Subject: by Python\n\nhello\n')
box.close()
l1 = r.line()
check('IDLE: EXISTS of a program that delivered', l1 == b'* 4 EXISTS\r\n', l1)
r.line()
r.send(b'DONE\r\n')
lines, t = r.until('I1')
check('DONE', ok(t), t)
box = mailbox.Maildir(os.path.join(root, 'ann'), factory=None)
keys = sorted(box.keys(), key=lambda k: box.get_message(k).get_date())
msg = box.get_message(keys[0])
msg.set_flags('FS')
box[keys[0]] = msg
box.remove(keys[1])
box.close()
lines, t = r.cmd('NOOP')
text = b''.join(lines)
check('NOOP: EXPUNGE and FETCH of what a program changed', b'* 2 EXPUNGE' in text and b'FETCH (FLAGS (\\Flagged \\Seen))' in text, lines)
lines, t = r2.cmd('NOOP')
check('the other connection is told too', b'EXPUNGE' in b''.join(lines) and b'EXISTS' in b''.join(lines), lines)
lines, t = r.cmd('UNSELECT')
check('UNSELECT', ok(t), t)
lines, t = r.cmd('CLOSE')
check('CLOSE without a mailbox', b' BAD ' in t, t)
r2.close()

# --- wrong commands ---

lines, t = r.cmd('FROB')
check('a command that is not there', b' BAD ' in t, t)
lines, t = r.cmd('UID FROB 1')
check('a UID command that is not there', b' BAD ' in t, t)
r.send(b'\r\n')
lines, t = r.cmd('NOOP')
check('an empty line', b'* BAD' in b''.join(lines) and ok(t), (lines, t))
for k in range(25):
    r.send(b'x FROB\r\n')
try:
    out = b''
    while b'* BYE' not in out:
        out += r.line()
    check('too many wrong commands: BYE', True)
except EOFError:
    check('too many wrong commands: BYE', False)
r.close()
r = Raw(port)
r.send(b'a1 NOOP ' + b'x' * 70000 + b'\r\n')
out = b''
try:
    while True:
        out += r.line()
except (EOFError, OSError):
    pass
check('a line too long: BYE', b'* BYE' in out, out[:80])
r.close()

# --- bob has his own mailbox ---

m = imaplib.IMAP4('127.0.0.1', port)
m.login('bob', 'pass word')
typ, data = m.select('INBOX')
check('bob: an empty INBOX of his own', data == [b'0'], data)
m.logout()
srv.terminate()
srv.wait()

# === TLS ===

root2 = os.path.join(work, 'tls')
os.makedirs(root2)
srv = serve('starttls', port + 1, root2)
r = Raw(port + 1)
check('STARTTLS and LOGINDISABLED', b'STARTTLS' in r.greeting and b'LOGINDISABLED' in r.greeting, r.greeting)
lines, t = r.cmd('LOGIN ann secret')
check('no password before TLS', b'PRIVACYREQUIRED' in t, t)
r.close()
ctx = ssl.create_default_context(cafile=ca)
m = imaplib.IMAP4('127.0.0.1', port + 1)
m.starttls(ssl_context=ctx)
typ, caps = m.capability()
check('after STARTTLS: AUTH=PLAIN, no STARTTLS', b'AUTH=PLAIN' in caps[0] and b'STARTTLS' not in caps[0], caps)
m.login('ann', 'secret')
typ, data = m.append('INBOX', None, None, plain)
m.select('INBOX')
typ, data = m.fetch('1', '(BODY.PEEK[])')
check('a message over STARTTLS', data[0][1] == plain, data[:1])
m.logout()
srv.terminate()
srv.wait()
srv = serve('tls', port + 2, root2)
m = imaplib.IMAP4_SSL('127.0.0.1', port + 2, ssl_context=ctx)
m.login('ann', 'secret')
typ, data = m.select('INBOX', readonly=True)
check('TLS from the first byte', data == [b'1'], data)
m.logout()
srv.terminate()
srv.wait()

# === The client of lib/imap.al against this server ===

root3 = os.path.join(work, 'client')
os.makedirs(root3)
srv = serve('plain', port, root3)
m = imaplib.IMAP4('127.0.0.1', port)
m.login('ann', 'secret')
for msg in msgs[:3]:
    m.append('INBOX', None, None, msg)
m.create('Archive')
m.logout()
h = lambda b: (b.encode() if isinstance(b, str) else b).hex() or '-'
steps = '\n'.join(['login ' + h('ann') + ' ' + h('secret'), 'select ' + h('INBOX'), 'search ' + h('ALL'),
                   'fetch 2 100000', 'flags 1 add ' + h('\\Seen'), 'search ' + h('SEEN'), 'move 3 ' + h('Archive'),
                   'search ' + h('ALL'), 'list ' + h('') + ' ' + h('*'), 'noop', 'logout']) + '\n'
out = subprocess.run([client, '127.0.0.1', str(port), 'plain', '-'], input=steps.encode(), capture_output=True, timeout=60).stdout.decode().split('\n')
w = [l.split(' ') for l in out]
check('lib/imap.al: login', w[0][0] == '1', out[:1])
check('lib/imap.al: select', w[1][:2] == ['1', '3'], out[1:2])
check('lib/imap.al: search', w[2][:-1] == ['1', '1', '2', '3'], out[2:3])
want = hashlib.sha256(msgs[1]).hexdigest()
check('lib/imap.al: fetch', w[3][:2] == ['1', str(len(msgs[1]))] and w[3][4] == want, out[3:4])
check('lib/imap.al: flags and search', w[4][0] == '1' and w[5][:-1] == ['1', '1'], out[4:6])
check('lib/imap.al: move', w[6][0] == '1' and w[7][:-1] == ['1', '1', '2'], out[6:8])
check('lib/imap.al: list', w[8][:2] == ['1', '2'], out[8:9])
check('lib/imap.al: logout', out[-2] == 'closed 1', out[-3:])
# imap_oauth: a token right and wrong
steps = '\n'.join(['oauth ' + h('ann') + ' ' + h('ann-token'), 'select ' + h('INBOX'), 'logout']) + '\n'
out = subprocess.run([client, '127.0.0.1', str(port), 'plain', '-'], input=steps.encode(), capture_output=True, timeout=60).stdout.decode().split('\n')
w = [l.split(' ') for l in out]
check('lib/imap.al: imap_oauth', w[0][0] == '1' and w[1][:2] == ['1', '2'], out[:2])
steps = '\n'.join(['oauth ' + h('ann') + ' ' + h('old-token'), 'logout']) + '\n'
out = subprocess.run([client, '127.0.0.1', str(port), 'plain', '-'], input=steps.encode(), capture_output=True, timeout=60).stdout.decode().split('\n')
check('lib/imap.al: imap_oauth with a token refused', out[0].startswith('2 ') and b'AUTHENTICATIONFAILED' in bytes.fromhex(out[0].split(' ')[1]), out[:2])
srv.terminate()
srv.wait()

shutil.rmtree(work)
print(f'imapd: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
