#!/usr/bin/env python3
"""Check lib/imap.al (lib/tests/imap_test.al) against a server of IMAP
written here, which Python's imaplib checks first: plain, STARTTLS and
TLS from the first byte; LOGIN with quoted strings and literals (and
LITERAL+), AUTHENTICATE PLAIN with SASL-IR and without, XOAUTH2 and
OAUTHBEARER with a token that is right and one that is not; SELECT and
EXAMINE, UID SEARCH, UID FETCH of BODY.PEEK[] in pieces (and from a server
that sends the whole message), UID STORE, UID MOVE and its fallbacks
(COPY, STORE and UID EXPUNGE or EXPUNGE), LIST with names in modified
UTF-7, IDLE with news, sent again and ended by a command, commands given
together, a command of the caller; modified UTF-7 against a second
implementation; servers that are wrong (garbage, BYE, a literal too long,
a certificate of another CA).  IMAP_WORLD=1 also greets the IMAP servers
of Gmail and Outlook over TLS.

    imap_check.py IMAP_TEST PORT
"""
import base64, hashlib, imaplib, os, random, re, select, socket, ssl, subprocess, sys, threading, time

prog, port = sys.argv[1], int(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))
chain, key, ca = (os.path.join(here, 'tls', f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
other_ca = os.path.join(here, 'tls', 'mldsa-ca.pem')
fails = count = 0
rnd = random.Random(3501)
h = lambda b: (b.encode() if isinstance(b, str) else b).hex() or '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL imap: {name} {more}')


# === A server ===

def utf7(s):
    """Modified UTF-7 of RFC 3501, 5.1.3."""
    out, run = '', ''
    def flush():
        nonlocal out, run
        if run:
            out += '&' + base64.b64encode(run.encode('utf-16-be')).decode().rstrip('=').replace('/', ',') + '-'
            run = ''
    for ch in s:
        if 0x20 <= ord(ch) <= 0x7e:
            flush()
            out += '&-' if ch == '&' else ch
        else:
            run += ch
    flush()
    return out


def message(n, size=None):
    body = f'Message number {n}.\r\n'.encode()
    if size:
        line = bytes(rnd.randrange(32, 127) for _ in range(76)) + b'\r\n'
        body = (line * (size // len(line) + 1))[:size]
    return (f'From: a{n}@example.com\r\nTo: me@example.org\r\nSubject: number {n}\r\n'
            f'Message-ID: <{n}@example.com>\r\n\r\n').encode() + body


class Mailboxes:
    def __init__(self):
        self.boxes = {'INBOX': [], 'Archive': [], 'Trash': [], '[Gmail]/すべてのメール': [], 'Ann & Bob': [], 'Ünïcödé 😀': []}
        self.uidnext = {}
        for name in self.boxes:
            self.uidnext[name] = 1
        for i, size in enumerate([None, None, 3500000, None, 70000]):
            self.add('INBOX', message(i + 1, size), set() if i != 1 else {'\\Seen'})

    def add(self, box, data, flags):
        uid = self.uidnext[box]
        self.uidnext[box] = uid + 1
        self.boxes[box].append({'uid': uid, 'flags': set(flags), 'data': data})
        return uid


class Conn:
    """One connection of the server."""
    def __init__(self, srv, sock):
        self.srv, self.s, self.buf = srv, sock, b''
        self.box = None
        self.authed = False
        self.secure = srv.mode == 'tls'

    def send(self, b):
        if isinstance(b, str):
            b = b.encode()
        self.srv.log.append(('S', b))
        self.s.sendall(b)

    def readline(self):
        while b'\r\n' not in self.buf:
            d = self.s.recv(65536)
            if not d:
                raise EOFError
            self.buf += d
        line, self.buf = self.buf.split(b'\r\n', 1)
        return line

    def read(self, n):
        while len(self.buf) < n:
            d = self.s.recv(65536)
            if not d:
                raise EOFError
            self.buf += d
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def command(self):
        """A command with its literals, as bytes in one piece."""
        line = self.readline()
        whole = line
        while True:
            m = re.search(rb'\{(\d+)(\+?)\}$', line)
            if not m:
                break
            n = int(m.group(1))
            if not m.group(2):
                self.send('+ go on\r\n')
            elif 'LITERAL+' not in self.srv.caps():
                self.srv.notes.append('a literal+ to a server without LITERAL+')
            data = self.read(n)
            line = self.readline()
            whole += b'\r\n' + data + line
        self.srv.log.append(('C', whole))
        return whole

    def caps(self):
        c = self.srv.caps(self.secure, self.authed)
        return 'CAPABILITY ' + ' '.join(c)

    def run(self):
        srv = self.srv
        if srv.greeting:
            self.send(srv.greeting)
        else:
            self.send(f'* OK [{self.caps()}] test server ready\r\n' if srv.greet_caps else '* OK test server ready\r\n')
        while True:
            line = self.command()
            self.line = line
            words = parse(line)
            if len(words) < 2:
                self.send('* BAD what\r\n')
                continue
            tag, cmd, args = words[0].decode(), words[1].decode().upper(), words[2:]
            if cmd == 'UID' and args:
                cmd, args = 'UID ' + args[0].decode().upper(), args[1:]
            fn = getattr(self, 'do_' + cmd.replace(' ', '_'), None)
            if srv.hook and srv.hook(self, tag, cmd, args):
                continue
            if fn is None:
                self.send(f'{tag} BAD unknown command\r\n')
                continue
            if fn(tag, args) == 'end':
                return

    # --- the commands ---

    def do_CAPABILITY(self, tag, args):
        self.send(f'* {self.caps()}\r\n{tag} OK done\r\n')

    def do_NOOP(self, tag, args):
        if self.srv.noop_news and self.box:
            uid = self.srv.boxes.add(self.box, message(99), [])
            self.send(f'* {len(self.srv.boxes.boxes[self.box])} EXISTS\r\n')
        self.send(f'{tag} OK noop\r\n')

    def do_STARTTLS(self, tag, args):
        self.send(f'{tag} OK begin TLS\r\n')
        ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
        ctx.load_cert_chain(chain, key)
        self.s = ctx.wrap_socket(self.s, server_side=True)
        self.secure = True
        self.buf = b''

    def login_ok(self, tag, user, secret):
        ok = (user, secret) in self.srv.users
        self.srv.logins.append((user, secret, self.secure))
        if ok:
            self.authed = True
            self.send(f'{tag} OK logged in\r\n')
        else:
            self.send(f'{tag} NO [AUTHENTICATIONFAILED] wrong\r\n')

    def need_login(self, tag):
        if not self.authed:
            self.send(f'{tag} NO log in first\r\n')
        return not self.authed

    def do_LOGIN(self, tag, args):
        if 'LOGINDISABLED' in self.srv.caps(self.secure):
            self.send(f'{tag} NO disabled\r\n')
            return
        self.login_ok(tag, args[0].decode('utf-8', 'replace'), args[1].decode('utf-8', 'replace'))

    def do_AUTHENTICATE(self, tag, args):
        mech = args[0].decode().upper()
        if len(args) > 1:
            first = args[1]
        else:
            self.send('+ \r\n')
            first = self.readline()
            self.srv.log.append(('C', first))
        raw = base64.b64decode(first)
        self.srv.mechs.append(mech)
        if mech == 'PLAIN':
            _, user, pw = raw.split(b'\0')
            self.login_ok(tag, user.decode(), pw.decode())
        elif mech in ('XOAUTH2', 'OAUTHBEARER'):
            text = raw.decode()
            if mech == 'XOAUTH2':
                m = re.fullmatch('user=([^\x01]*)\x01auth=Bearer ([^\x01]*)\x01\x01', text)
                user, token = m.groups() if m else ('', '')
            else:
                m = re.fullmatch('n,a=([^,]*),\x01host=[^\x01]*\x01port=\\d+\x01auth=Bearer ([^\x01]*)\x01\x01', text)
                user, token = m.groups() if m else ('', '')
                user = user.replace('=2C', ',').replace('=3D', '=')
            self.srv.logins.append((user, token, self.secure))
            if (user, token) in self.srv.tokens:
                self.authed = True
                self.send(f'{tag} OK logged in\r\n')
            else:
                self.send('+ ' + base64.b64encode(b'{"status":"401"}').decode() + '\r\n')
                answer = self.readline()
                self.srv.log.append(('C', answer))
                self.srv.notes.append(('oauth answer', mech, answer))
                self.send(f'{tag} NO [AUTHENTICATIONFAILED] invalid token\r\n')
        else:
            self.send(f'{tag} NO no such mechanism\r\n')

    def do_SELECT(self, tag, args, examine=False):
        if self.need_login(tag):
            return
        name = args[0].decode()
        dec = {utf7(k): k for k in self.srv.boxes.boxes}
        if name.upper() == 'INBOX':
            name = 'INBOX'
        if name not in dec and name != 'INBOX':
            self.send(f'{tag} NO no such mailbox\r\n')
            return
        self.box = dec.get(name, name)
        msgs = self.srv.boxes.boxes[self.box]
        self.send(f'* {len(msgs)} EXISTS\r\n* 0 RECENT\r\n* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)\r\n'
                  f'* OK [UIDVALIDITY 1234] uids are good\r\n* OK [UIDNEXT {self.srv.boxes.uidnext[self.box]}] next\r\n'
                  f'{tag} OK [{"READ-ONLY" if examine else "READ-WRITE"}] selected\r\n')

    def do_EXAMINE(self, tag, args):
        self.do_SELECT(tag, args, True)

    def msgs(self):
        return self.srv.boxes.boxes[self.box]

    def do_UID_SEARCH(self, tag, args):
        crit = b' '.join(args).decode().upper()
        if crit == 'ALL':
            uids = [m['uid'] for m in self.msgs()]
        elif crit == 'UNSEEN':
            uids = [m['uid'] for m in self.msgs() if '\\Seen' not in m['flags']]
        elif crit == 'SEEN':
            uids = [m['uid'] for m in self.msgs() if '\\Seen' in m['flags']]
        else:
            self.send(f'{tag} BAD criteria\r\n')
            return
        self.send('* SEARCH' + ''.join(f' {u}' for u in uids) + f'\r\n{tag} OK search done\r\n')

    def do_UID_FETCH(self, tag, args):
        uid = int(args[0])
        items = self.line.split(b' ', 4)[4].decode()
        self.srv.fetches.append(items)
        for seq, m in enumerate(self.msgs(), 1):
            if m['uid'] != uid:
                continue
            if self.srv.unsolicited:
                self.send(f'* 1 FETCH (FLAGS (\\Seen))\r\n')
            parts = [f'UID {uid}']
            if 'RFC822.SIZE' in items:
                parts.append(f'RFC822.SIZE {len(m["data"])}')
            if 'FLAGS' in items:
                parts.append('FLAGS (' + ' '.join(sorted(m['flags'])) + ')')
            out = '* %d FETCH (%s' % (seq, ' '.join(parts))
            pm = re.search(r'BODY\.PEEK\[\]<(\d+)\.(\d+)>', items)
            data = m['data']
            if pm and not self.srv.whole:
                o, n = int(pm.group(1)), int(pm.group(2))
                chunk = data[o:o + n]
                out += f' BODY[]<{o}> {{{len(chunk)}}}\r\n'
                self.send(out.encode() + chunk + b')\r\n')
            else:
                self.send(out.encode() + f' BODY[] {{{len(data)}}}\r\n'.encode() + data + b')\r\n')
        self.send(f'{tag} OK fetch done\r\n')

    def do_UID_STORE(self, tag, args):
        uid, how = int(args[0]), args[1].decode().upper()
        flags = set(f.decode() for f in args[2])
        for m in self.msgs():
            if m['uid'] == uid:
                if how.startswith('+'):
                    m['flags'] |= flags
                elif how.startswith('-'):
                    m['flags'] -= flags
                else:
                    m['flags'] = flags
        self.send(f'{tag} OK store done\r\n')

    def target(self, name):
        dec = {utf7(k): k for k in self.srv.boxes.boxes}
        return dec.get(name.decode())

    def do_UID_MOVE(self, tag, args):
        uid, to = int(args[0]), self.target(args[1])
        if to is None:
            self.send(f'{tag} NO [TRYCREATE] no such mailbox\r\n')
            return
        for seq, m in enumerate(self.msgs(), 1):
            if m['uid'] == uid:
                new = self.srv.boxes.add(to, m['data'], m['flags'])
                self.msgs().remove(m)
                self.send(f'* OK [COPYUID 1234 {uid} {new}] moved\r\n* {seq} EXPUNGE\r\n')
                break
        self.send(f'{tag} OK move done\r\n')

    def do_UID_COPY(self, tag, args):
        uid, to = int(args[0]), self.target(args[1])
        if to is None:
            self.send(f'{tag} NO [TRYCREATE] no such mailbox\r\n')
            return
        for m in self.msgs():
            if m['uid'] == uid:
                self.srv.boxes.add(to, m['data'], m['flags'] - {'\\Deleted'})
        self.send(f'{tag} OK copy done\r\n')

    def expunge(self, tag, uids=None):
        out = ''
        seq = 1
        for m in list(self.msgs()):
            if '\\Deleted' in m['flags'] and (uids is None or m['uid'] in uids):
                self.msgs().remove(m)
                out += f'* {seq} EXPUNGE\r\n'
            else:
                seq += 1
        self.send(out + f'{tag} OK expunged\r\n')

    def do_EXPUNGE(self, tag, args):
        self.expunge(tag)

    def do_UID_EXPUNGE(self, tag, args):
        self.expunge(tag, {int(args[0])})

    def do_LIST(self, tag, args):
        out = ''
        for i, name in enumerate(self.srv.boxes.boxes):
            enc = utf7(name)
            flags = '\\HasNoChildren' + (' \\Archive' if name == 'Archive' else '')
            if i == 2:
                out += f'* LIST ({flags}) "/" {{{len(enc)}}}\r\n{enc}\r\n'
            elif name == 'INBOX':
                out += f'* LIST ({flags}) "/" INBOX\r\n'
            else:
                q = enc.replace('\\', '\\\\').replace('"', '\\"')
                out += f'* LIST ({flags}) "/" "{q}"\r\n'
        self.send(out + f'{tag} OK list done\r\n')

    def do_IDLE(self, tag, args):
        self.srv.idles += 1
        self.send('+ idling\r\n')
        self.s.settimeout(0.05)
        start = time.time()
        sent = False
        while True:
            try:
                line = self.readline()
                break
            except socket.timeout:
                if self.srv.idle_news and not sent and time.time() - start > 0.2 and self.box:
                    self.srv.boxes.add(self.box, message(77), [])
                    self.send(f'* {len(self.msgs())} EXISTS\r\n* 1 FETCH (FLAGS (\\Seen))\r\n')
                    sent = True
        self.s.settimeout(None)
        self.srv.log.append(('C', line))
        if line.upper() != b'DONE':
            self.send(f'{tag} BAD expected DONE\r\n')
        else:
            self.send(f'{tag} OK idle done\r\n')

    def do_NAMESPACE(self, tag, args):
        self.send(f'* NAMESPACE (("" "/")) NIL NIL\r\n{tag} OK namespace\r\n')

    def do_LOGOUT(self, tag, args):
        self.send(f'* BYE bye\r\n{tag} OK logout\r\n')
        return 'end'


def parse(line):
    """The words of a command: atoms, quoted strings, literals, lists."""
    out, i = [], 0
    while i < len(line):
        c = line[i:i + 1]
        if c == b' ':
            i += 1
        elif c == b'"':
            j, s = i + 1, b''
            while line[j:j + 1] != b'"':
                if line[j:j + 1] == b'\\':
                    j += 1
                s += line[j:j + 1]
                j += 1
            out.append(s)
            i = j + 1
        elif c == b'{':
            m = re.match(rb'\{(\d+)\+?\}\r\n', line[i:])
            n = int(m.group(1))
            start = i + m.end()
            out.append(line[start:start + n])
            i = start + n
        elif c == b'(':
            j = line.index(b')', i)
            out.append(line[i + 1:j].split())
            i = j + 1
        else:
            j = i
            depth = 0
            while j < len(line) and (line[j:j + 1] != b' ' or depth):
                if line[j:j + 1] in b'[(<':
                    depth += 1
                if line[j:j + 1] in b'])>':
                    depth -= 1
                j += 1
            out.append(line[i:j])
            i = j
    return out


class Server:
    """A server at the port, in a thread of its own.  It serves the first
    conns connections; one that comes later is closed at once.  It listens
    until close(), which the test calls when its client has ended: a
    listener that closed while a client was connecting again could leave
    that client, on Linux, with a connection that nobody answers, and one
    closed under a thread in accept() kept the port for a moment."""
    def __init__(self, port, mode='plain', caps=('IMAP4rev1', 'IDLE', 'MOVE', 'UIDPLUS'), greet_caps=True,
                 users=(('me@example.org', 'secret'),), tokens=(), greeting=None, hook=None, whole=False,
                 idle_news=False, noop_news=False, unsolicited=False, conns=1):
        self.mode, self.base_caps, self.greet_caps, self.greeting, self.hook = mode, list(caps), greet_caps, greeting, hook
        self.users, self.tokens = set(users), set(tokens)
        self.whole, self.idle_news, self.noop_news, self.unsolicited = whole, idle_news, noop_news, unsolicited
        self.boxes = Mailboxes()
        self.log, self.logins, self.mechs, self.notes, self.fetches = [], [], [], [], []
        self.idles = 0
        self.late = 0
        self.ls = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.ls.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.ls.bind(('127.0.0.1', port))
        self.ls.listen(16)
        self.ls.setblocking(False)
        self.conns = conns
        self.served = threading.Event()
        self.wake, self.waker = socket.socketpair()
        self.closed = False
        self.t = threading.Thread(target=self.serve, daemon=True)
        self.t.start()

    def caps(self, secure=True, authed=False):
        c = list(self.base_caps)
        if self.mode == 'starttls' and not secure:
            c.append('STARTTLS')
            c = [x for x in c if not x.startswith('AUTH=')] + ['LOGINDISABLED']
        return c

    def serve(self):
        left = self.conns
        while True:
            ready, _, _ = select.select([self.ls, self.wake], [], [])
            if self.wake in ready:
                break
            try:
                s, _ = self.ls.accept()
            except OSError:
                continue
            s.setblocking(True)
            if left == 0:
                # the client connected again: nobody is there
                self.late += 1
                s.close()
                continue
            left -= 1
            self.one(s)
            if left == 0:
                self.served.set()
        self.ls.close()

    def one(self, s):
        """Serve the connection s to its end."""
        if self.mode == 'tls':
            ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
            ctx.load_cert_chain(chain, key)
            try:
                s = ctx.wrap_socket(s, server_side=True)
            except (ssl.SSLError, OSError) as e:
                self.notes.append(('tls', str(e)))
                return
        c = Conn(self, s)
        try:
            c.run()
        except (EOFError, OSError, ssl.SSLError, ValueError, IndexError) as e:
            self.notes.append(('ended', repr(e)))
        try:
            c.s.close()
        except OSError:
            pass

    def close(self):
        """The client has ended: wait until its connections were served to
        their end, then stop listening.  The thread closes the listener
        itself, and it has ended when this returns."""
        if self.closed:
            return
        self.closed = True
        self.served.wait(5)
        self.waker.send(b'x')
        self.t.join(5)
        self.wake.close()
        self.waker.close()


def client(srv_port, mode, roots, steps, timeout=60):
    p = subprocess.run([prog, 'localhost', str(srv_port), mode, roots], input='\n'.join(steps) + '\n',
                       capture_output=True, text=True, timeout=timeout)
    return p.stdout.split('\n')[:-1], p.returncode, p.stderr


def words(line):
    return line.split(' ')


ME, PW = h('me@example.org'), h('secret')

# === The server checked by imaplib ===

srv = Server(port, mode='plain')
m = imaplib.IMAP4('127.0.0.1', port)
m.login('me@example.org', 'secret')
typ, data = m.select('INBOX')
check('imaplib: SELECT', typ == 'OK' and data == [b'5'], (typ, data))
typ, data = m.uid('SEARCH', None, 'UNSEEN')
check('imaplib: SEARCH', typ == 'OK' and data == [b'1 3 4 5'], (typ, data))
typ, data = m.uid('FETCH', '1', '(BODY.PEEK[])')
check('imaplib: FETCH', typ == 'OK' and data[0][1] == message(1), data[:1])
typ, data = m.list()
check('imaplib: LIST', typ == 'OK' and len([x for x in data if x != b'']) == 6, data)
m.logout()
srv.close()

# === Plain: LOGIN, SELECT, SEARCH, FETCH, STORE, LIST, MOVE ===

srv = Server(port, mode='plain')
out, rc, err = client(port, 'plain', '-', [
    f'login {ME} {PW}', f'select {h("INBOX")}', f'search {h("ALL")}', 'fetch 1 1000000',
    f'flags 1 add {h(chr(92) + "Seen")}', f'search {h("UNSEEN")}', f'list {h("")} {h("*")}',
    f'move 4 {h("Archive")}', f'examine {h("Archive")}', f'search {h("ALL")}', 'fetch 99 1000', 'logout'])
check('plain: the program ends well', rc == 0 and len(out) == 12, (rc, out, err[-300:]))
if len(out) == 12:
    check('plain: LOGIN', words(out[0])[0] == '1' and srv.logins == [('me@example.org', 'secret', False)], (out[0], srv.logins))
    check('plain: SELECT', words(out[1])[:4] == ['1', '5', '1234', '6'], out[1])
    check('plain: SEARCH', words(out[2])[:-1] == ['1', '1', '2', '3', '4', '5'], out[2])
    w = words(out[3])
    check('plain: FETCH', w[0] == '1' and int(w[1]) == len(message(1)) and int(w[3]) == len(message(1))
          and w[4] == hashlib.sha256(message(1)).hexdigest(), out[3])
    check('plain: FETCH with BODY.PEEK and the size', 'BODY.PEEK[]<0.1048576>' in srv.fetches[0] and 'RFC822.SIZE' in srv.fetches[0], srv.fetches)
    check('plain: STORE', words(out[4])[0] == '1' and '\\Seen' in srv.boxes.boxes['INBOX'][0]['flags'], out[4])
    check('plain: SEARCH UNSEEN after it', words(out[5])[:-1] == ['1', '3', '4', '5'], out[5])
    w = words(out[6])
    names = [bytes.fromhex(x.split('/')[0]).decode() for x in w[2:-1]]
    flags = [bytes.fromhex(x.split('/')[1]).decode() if x.split('/')[1] != '-' else '' for x in w[2:-1]]
    check('plain: LIST in UTF-8', w[0] == '1' and names == list(srv.boxes.boxes), names)
    check('plain: LIST flags', flags[1] == '\\HasNoChildren \\Archive', flags)
    check('plain: MOVE', words(out[7])[0] == '1' and [m['uid'] for m in srv.boxes.boxes['INBOX']] == [1, 2, 3, 5]
          and len(srv.boxes.boxes['Archive']) == 1, out[7])
    check('plain: UID MOVE on the wire', any(d == 'C' and b'UID MOVE 4 Archive' in b for d, b in srv.log), '')
    check('plain: EXAMINE', words(out[8])[:2] == ['1', '1'], out[8])
    check('plain: SEARCH in Archive', words(out[9])[:-1] == ['1', '1'], out[9])
    check('plain: FETCH of no message', words(out[10])[0] == '-6', out[10])
    check('plain: LOGOUT', out[11] == 'closed 1', out[11])
srv.close()

# === TLS from the first byte: AUTHENTICATE PLAIN with SASL-IR, pieces ===

srv = Server(port, mode='tls', caps=('IMAP4rev1', 'AUTH=PLAIN', 'SASL-IR', 'IDLE', 'MOVE', 'UIDPLUS'))
big = srv.boxes.boxes['INBOX'][2]['data']
out, rc, err = client(port, 'tls', ca, [f'login {ME} {PW}', f'select {h("INBOX")}', 'fetch 3 10000000',
                                        'piece 100000', 'cofetch 3 10000000', 'fetch 3 1000000', 'fetch 5 10000000', 'logout'])
check('tls: the program ends well', rc == 0 and len(out) == 8, (rc, out, err[-300:]))
if len(out) == 8:
    check('tls: AUTHENTICATE PLAIN with SASL-IR', words(out[0])[0] == '1' and srv.mechs == ['PLAIN']
          and any(d == 'C' and re.search(rb'AUTHENTICATE PLAIN \S+', b) for d, b in srv.log) and srv.logins[0][2], srv.logins)
    w = words(out[2])
    check('tls: a message of 3.5 MB in pieces of 1 MiB', w[0] == '1' and int(w[1]) == len(big) and int(w[3]) == len(big)
          and w[4] == hashlib.sha256(big).hexdigest(), out[2])
    check('tls: four pieces', [f.split('<')[1] for f in srv.fetches[:4]] == ['0.1048576>)', '1048576.1048576>)', '2097152.1048576>)', '3145728.1048576>)']
          and srv.fetches[4].startswith('(UID RFC822.SIZE'), srv.fetches[:5])
    w = words(out[4])
    check('tls: in a coroutine, pieces of 100000', w[0] == '1' and int(w[3]) == len(big) and w[4] == hashlib.sha256(big).hexdigest(), out[4])
    check('tls: larger than the limit', words(out[5])[0] == '-5', out[5])
    m5 = srv.boxes.boxes['INBOX'][4]['data']
    w = words(out[6])
    check('tls: 70000 bytes in one piece of 100000', w[0] == '1' and int(w[3]) == len(m5) and w[4] == hashlib.sha256(m5).hexdigest(), out[6])
srv.close()

# a server that sends the whole message for a part
srv = Server(port, mode='plain', whole=True, unsolicited=True)
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'piece 100000', 'fetch 3 10000000', 'noop', 'logout'])
check('whole: the program ends well', rc == 0 and len(out) == 6, (rc, out, err[-300:]))
if len(out) == 6:
    big = srv.boxes.boxes['INBOX'][2]['data']
    w = words(out[3])
    check('whole: the message at once', w[0] == '1' and int(w[3]) == len(big) and w[4] == hashlib.sha256(big).hexdigest()
          and len(srv.fetches) == 1, (out[3], srv.fetches))
    check('whole: a FETCH no command asked for is news', words(out[4])[1] == '1', out[4])
srv.close()

# === The first bytes of a message (imap_fetch_first) ===

srv = Server(port, mode='plain')
big = srv.boxes.boxes['INBOX'][2]['data']
m1 = message(1)
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'first 1 1000000', 'first 3 5000',
                                           'piece 100000', 'first 3 250000', 'first 3 100000', 'first 99 1000', 'first 1 0', 'fetch 1 1000000', 'logout'])
check('first: the program ends well', rc == 0 and len(out) == 11, (rc, out, err[-300:]))
if len(out) == 11:
    w = words(out[2])
    check('first: a message smaller than the limit, whole', w[0] == '1' and int(w[1]) == len(m1) and int(w[3]) == len(m1)
          and w[4] == hashlib.sha256(m1).hexdigest(), out[2])
    w = words(out[3])
    check('first: 5000 bytes of 3.5 MB, and the size of the whole', w[0] == '1' and int(w[1]) == len(big) and int(w[3]) == 5000
          and w[4] == hashlib.sha256(big[:5000]).hexdigest(), out[3])
    check('first: asked for no more than that', srv.fetches[1] == '(UID RFC822.SIZE FLAGS BODY.PEEK[]<0.5000>)', srv.fetches[1])
    w = words(out[5])
    check('first: 250000 bytes in pieces of 100000', w[0] == '1' and int(w[3]) == 250000 and w[4] == hashlib.sha256(big[:250000]).hexdigest(), out[5])
    check('first: the last piece is what is left', [f.split('<')[1] for f in srv.fetches[2:5]] == ['0.100000>)', '100000.100000>)', '200000.50000>)'], srv.fetches[2:5])
    w = words(out[6])
    check('first: a limit that is one piece', w[0] == '1' and int(w[3]) == 100000 and srv.fetches[5].endswith('<0.100000>)') and len(srv.fetches) == 8, (out[6], srv.fetches[5:]))
    check('first: no such message', words(out[7])[0] == '-6', out[7])
    check('first: no bytes asked for', words(out[8])[0] == '-2', out[8])
    w = words(out[9])
    check('first: a whole fetch behind it', w[0] == '1' and int(w[3]) == len(m1), out[9])
srv.close()

# commands that are given back when they are done (imap_forget)
srv = Server(port, mode='plain')
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'fetch 1 1000000', 'held', 'forgetting 1', 'fetch 1 1000000', 'fetch 2 1000000',
                                           f'search {h("ALL")}', 'fetch 99 1000', 'first 1 0', 'noop', 'held', 'forgetting 0', 'fetch 1 1000000', 'held', 'logout'])
check('forget: the program ends well', rc == 0 and len(out) == 16, (rc, out, err[-300:]))
if len(out) == 16:
    held = int(out[3])
    check('forget: commands stay until then', held >= 3, out[3])
    check('forget: every command answers as before', [words(out[i])[0] for i in (5, 6, 7, 8, 9, 10)] == ['1', '1', '1', '-6', '-2', '1']
          and words(out[5])[4] == hashlib.sha256(m1).hexdigest(), out[5:11])
    check('forget: none of them stays', int(out[11]) == held, (held, out[11]))
    check('forget: and one more without it does', words(out[13])[0] == '1' and int(out[14]) == held + 1, out[13:15])
srv.close()

# a server that sends the whole message for a part: cut at the limit
srv = Server(port, mode='plain', whole=True)
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'first 3 70000', 'logout'])
check('first, whole: the program ends well', rc == 0 and len(out) == 4, (rc, out, err[-300:]))
if len(out) == 4:
    big = srv.boxes.boxes['INBOX'][2]['data']
    w = words(out[2])
    check('first, whole: what the server sent beyond the limit is left out', w[0] == '1' and int(w[3]) == 70000
          and w[4] == hashlib.sha256(big[:70000]).hexdigest() and len(srv.fetches) == 1, (out[2], srv.fetches))
srv.close()

# === STARTTLS, LOGIN after it ===

srv = Server(port, mode='starttls', greet_caps=False)
out, rc, err = client(port, 'starttls', ca, [f'login {ME} {PW}', f'select {h("INBOX")}', 'can STARTTLS', 'can IDLE', 'logout'])
check('starttls: the program ends well', rc == 0 and len(out) == 5, (rc, out, err[-300:]))
if len(out) == 5:
    cmds = [b.split(b' ')[1] for d, b in srv.log if d == 'C' and b' ' in b]
    check('starttls: CAPABILITY, STARTTLS, CAPABILITY, then LOGIN', cmds[:4] == [b'CAPABILITY', b'STARTTLS', b'CAPABILITY', b'LOGIN'], cmds)
    check('starttls: the password over TLS', srv.logins == [('me@example.org', 'secret', True)], srv.logins)
    check('starttls: the capabilities of TLS', out[2] == '0' and out[3] == '1', out[2:4])
srv.close()
srv = Server(port, mode='plain', caps=('IMAP4rev1',))
out, rc, err = client(port, 'starttls', ca, [f'login {ME} {PW}', 'error'])
check('starttls: a server without STARTTLS', len(out) == 2 and words(out[0])[0] == '-4' and srv.logins == [], (out, srv.logins))
srv.close()
srv = Server(port, mode='tls')
out, rc, err = client(port, 'tls', other_ca, [f'login {ME} {PW}', 'error'])
check('tls: a certificate of another CA', len(out) == 2 and words(out[0])[0] == '-3' and srv.logins == [], (out, srv.notes))
srv.close()
srv = Server(port, mode='plain')
out, rc, err = client(port, 'tls', '-', [f'login {ME} {PW}'])
check('tls without roots', len(out) == 1 and words(out[0])[0] == '-3', out)
srv.close()

# === Logins: strings, literals, LITERAL+, tokens ===

for caps, name in [(('IMAP4rev1',), 'synchronizing literals'), (('IMAP4rev1', 'LITERAL+'), 'LITERAL+')]:
    pw = 'pä"ss\\wörd'
    srv = Server(port, mode='plain', caps=caps, users=(('me@example.org', pw), ('q"u\\ote', 'x y')))
    out, rc, err = client(port, 'plain', '-', [f'login {ME} {h(pw)}', 'logout'])
    check(f'login: a password with 8-bit bytes, {name}', len(out) == 2 and words(out[0])[0] == '1'
          and srv.logins == [('me@example.org', pw, False)], (out, srv.logins))
    lit = [b for d, b in srv.log if d == 'C' and b' LOGIN ' in b]
    check(f'login: the password as a literal, {name}', lit and (b'+}' in lit[0]) == ('LITERAL+' in caps) and not srv.notes[:-1], (lit, srv.notes))
    srv.close()
srv = Server(port, mode='plain', users=(('q"u\\ote', 'x y'),))
out, rc, err = client(port, 'plain', '-', [f'login {h(chr(113) + chr(34) + "u" + chr(92) + "ote")} {h("x y")}', 'logout'])
check('login: quoted strings', len(out) == 2 and words(out[0])[0] == '1' and srv.logins == [('q"u\\ote', 'x y', False)], (out, srv.logins))
check('login: quotes on the wire', any(d == 'C' and b'LOGIN "q\\"u\\\\ote" "x y"' in b for d, b in srv.log), srv.log[:6])
srv.close()
srv = Server(port, mode='plain')
out, rc, err = client(port, 'plain', '-', [f'login {ME} {h("wrong")}', f'select {h("INBOX")}', 'logout'])
check('login: a wrong password', len(out) == 3 and words(out[0])[0] == '2' and words(out[1])[0] == '2', out)
srv.close()
srv = Server(port, mode='plain', caps=('IMAP4rev1', 'AUTH=PLAIN'))
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', 'logout'])
check('login: AUTHENTICATE PLAIN after "+"', len(out) == 2 and words(out[0])[0] == '1' and srv.mechs == ['PLAIN']
      and any(d == 'C' and b == b'A1 AUTHENTICATE PLAIN' or b.endswith(b'AUTHENTICATE PLAIN') for d, b in srv.log), (out, srv.log[:6]))
srv.close()
for caps, mech in [(('IMAP4rev1', 'AUTH=XOAUTH2', 'SASL-IR'), 'XOAUTH2'), (('IMAP4rev1', 'AUTH=OAUTHBEARER', 'AUTH=XOAUTH2'), 'OAUTHBEARER')]:
    srv = Server(port, mode='plain', caps=caps, tokens=(('me@example.org', 'ya29.token'),), conns=2)
    out, rc, err = client(port, 'plain', '-', [f'oauth {ME} {h("ya29.token")}', 'logout'])
    check(f'oauth: {mech}', len(out) == 2 and words(out[0])[0] == '1' and srv.mechs == [mech]
          and srv.logins == [('me@example.org', 'ya29.token', False)], (out, srv.mechs, srv.logins))
    out, rc, err = client(port, 'plain', '-', [f'oauth {ME} {h("expired")}', 'logout'])
    want = b'AQ==' if mech == 'OAUTHBEARER' else b''
    check(f'oauth: {mech} with a token that is not right', len(out) == 2 and words(out[0])[0] == '2'
          and ('oauth answer', mech, want) in srv.notes, (out, srv.notes))
    srv.close()
srv = Server(port, mode='plain', caps=('IMAP4rev1',))
out, rc, err = client(port, 'plain', '-', [f'oauth {ME} {h("t")}', 'logout'])
check('oauth: a server without either', len(out) == 2 and words(out[0])[0] == '-4', out)
srv.close()

# === MOVE without MOVE ===

for caps, name, expunge in [(('IMAP4rev1', 'UIDPLUS'), 'UIDPLUS', b'UID EXPUNGE 2'), (('IMAP4rev1',), 'EXPUNGE', b'EXPUNGE')]:
    srv = Server(port, mode='plain', caps=caps)
    out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', f'move 2 {h("[Gmail]/すべてのメール")}', 'logout'])
    cmds = [b.split(b' ', 1)[1] for d, b in srv.log if d == 'C' and b' ' in b]
    check(f'move without MOVE, {name}', len(out) == 4 and words(out[2])[0] == '1'
          and [m['uid'] for m in srv.boxes.boxes['INBOX']] == [1, 3, 4, 5]
          and len(srv.boxes.boxes['[Gmail]/すべてのメール']) == 1, (out, cmds))
    check(f'move without MOVE, {name}: the commands', cmds[3].startswith(b'UID COPY 2 "[Gmail]/&MFkweTBmMG4w4TD8MOs-"')
          and cmds[4] == b'UID STORE 2 +FLAGS.SILENT (\\Deleted)' and cmds[5] == expunge, cmds)
    srv.close()

# === IDLE ===

srv = Server(port, mode='plain', idle_news=True)
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'idle 600', 'logout'])
check('idle: news', len(out) == 4 and words(out[2])[:3] == ['1', '2', '6'] and srv.idles == 1, (out, srv.idles))
srv.close()
srv = Server(port, mode='plain')
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'idletime 250', 'idle 1100', 'logout'])
check('idle: sent again', len(out) == 5 and words(out[3])[0] == '1' and srv.idles >= 4, (out, srv.idles))
srv.close()
srv = Server(port, mode='plain', noop_news=True)
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'idlecmd 300', 'logout'])
check('idle: ended by a command', len(out) == 5 and words(out[2])[0] == '1' and words(out[3])[0] == '1'
      and int(words(out[2])[1]) + int(words(out[3])[1]) == 1 and words(out[3])[2] == '6' and srv.idles == 1, (out, srv.idles))
srv.close()
srv = Server(port, mode='plain', caps=('IMAP4rev1',))
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', 'idle 100', 'logout'])
check('idle: a server without IDLE', len(out) == 3 and words(out[1])[0] == '2', out)
srv.close()

# === Commands together, a command of the caller ===

srv = Server(port, mode='plain')
out, rc, err = client(port, 'plain', '-', ['queue 4', f'login {ME} {PW}', f'select {h("INBOX")}', f'search {h("SEEN")}',
                                           'fetch 2 100000', f'cmd {h("NAMESPACE")}', f'search {h("FROM")}', 'logout'])
check('together: four commands', len(out) == 7 and [words(x)[0] for x in out[:4]] == ['1'] * 4
      and words(out[2])[1] == '2' and words(out[3])[4] == hashlib.sha256(message(2)).hexdigest(), out)
if len(out) == 7:
    check('a command of the caller', words(out[4])[0] == '1' and bytes.fromhex(words(out[4])[1]) == b'* NAMESPACE (("" "/")) NIL NIL\r\n', out[4])
    check('BAD', words(out[5])[0] == '3', out[5])
srv.close()
srv = Server(port, mode='plain')
out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'cmd {h("NOOP" + chr(13) + chr(10) + "A9 LOGOUT")}',
                                           f'search {h("ALL" + chr(13))}', f'flags 1 add {h("(x)")}', f'select {h("")}', 'logout'])
check('arguments that cannot be sent', [words(x)[0] for x in out[1:5]] == ['-2', '-2', '-2', '-2'], out)
srv.close()

# === Modified UTF-7 ===

asks, want = [], []
for name in ['INBOX', '[Gmail]/すべてのメール', 'Ann & Bob', '&', 'Ünïcödé 😀', '日本語/中文', '~peter/mail/台北/日本語',
             ''.join(chr(rnd.randrange(0x20, 0x7f)) for _ in range(20)), ''.join(chr(rnd.choice([rnd.randrange(0xa0, 0xd800), rnd.randrange(0x10000, 0x10ffff)])) for _ in range(9))]:
    asks += [f'utf7 {h(name)}', f'from7 {h(utf7(name))}']
    want += [f'1 {h(utf7(name))}', f'1 {h(name)}']
for bad in ['&', '&Jjo', '&Jjo!-', '&AGE-', '&2D0-', '&3gA-', '&ZeVnLIqe', '&Jjp-', '&-&', 'a\tb']:
    asks.append(f'from7 {h(bad)}')
    want.append('-1')
for bad in [b'\xff', b'\xc3', b'\xed\xa0\x80']:
    asks.append(f'utf7 {bad.hex()}')
    want.append('-1')
out, rc, err = client(port, 'plain', '-', asks)
for a, w, o in zip(asks, want, out + [''] * len(asks)):
    check(f'modified UTF-7: {a}', o == w if not w.startswith('-1') else o.startswith('-1'), (o, w))

# === Servers that are wrong ===

def bad_server(greeting=None, hook=None):
    return Server(port, mode='plain', greeting=greeting, hook=hook)


cases = [
    ('a greeting of BYE', '* BYE go away\r\n', None, '-3'),
    ('garbage', 'hello there\r\n', None, '-1'),
    ('a literal too long', '* OK [CAPABILITY IMAP4rev1] {99999999999}\r\n', None, '-1'),
    ('a line too long', '* OK ' + 'x' * 70000 + '\r\n', None, '-1'),
    ('BYE after the login', None, lambda c, tag, cmd, args: cmd == 'SELECT' and c.send('* BYE shutting down\r\n') is None, '-1'),
    ('an answer of another tag', None, lambda c, tag, cmd, args: cmd == 'SELECT' and c.send('A77 OK what\r\n') is None, '-1'),
    ('a "+" to nothing', None, lambda c, tag, cmd, args: cmd == 'SELECT' and c.send('+ more\r\n') is None, '-1'),
    ('a FETCH that is broken', None, lambda c, tag, cmd, args: cmd == 'SELECT' and c.send('* 1 FETCH (UID {5}\r\nab\r\n') is None and c.s.shutdown(socket.SHUT_RDWR) is None, '-1'),
]
for name, greeting, hook, want in cases:
    srv = bad_server(greeting, hook)
    try:
        out, rc, err = client(port, 'plain', '-', [f'login {ME} {PW}', f'select {h("INBOX")}', 'logout'], timeout=20)
    except subprocess.TimeoutExpired:
        out, rc, err = ['timeout'], -1, ''
    first = words(out[0])[0] if out else ''
    got = first if first != '1' else (words(out[1])[0] if len(out) > 1 else '')
    check(f'a server that is wrong: {name}', rc == 0 and got == want, (rc, out[:3], err[-200:]))
    srv.close()

# === The world ===

if os.environ.get('IMAP_WORLD'):
    for host in ('imap.gmail.com', 'outlook.office365.com'):
        p = subprocess.run([prog, host, '993', 'tls', 'system'], input='noop\ncan IMAP4REV1\ncan AUTH=XOAUTH2\nlogout\n',
                           capture_output=True, text=True, timeout=60)
        out = p.stdout.split('\n')
        check(f'the world: {host}', len(out) >= 4 and words(out[0])[0] == '1' and out[1] == '1' and out[2] == '1', out)

if fails:
    print(f'{fails} of {count} checks of lib/imap.al failed')
    sys.exit(1)
print(f'imap: {count} checks passed')
