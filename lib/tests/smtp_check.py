#!/usr/bin/env python3
"""Check lib/smtp.al (lib/tests/smtp_test.al) against Python: its server
with the client of smtplib and with lines sent by hand (plain, STARTTLS,
TLS from the first byte, logins, recipients and texts that are refused,
dots, the size limit, commands that are wrong), and its client with a
server written here (the three modes, AUTH PLAIN and LOGIN, answers of
several lines, recipients and messages that the server refuses, a server
that hangs up, a certificate of another name, logins by a token with
OAUTHBEARER and XOAUTH2, on the line of AUTH and after it, and tokens
that the server refuses, told apart from other refusals; the last answer
of a connection and the size that the server names), and logins by a
token at its server, with the client of the library and by hand.

    smtp_check.py SMTP_TEST PORT        (PORT and the two above it)
"""
import base64, json, os, smtplib, socket, socketserver, ssl, subprocess, sys, tempfile, threading, time
import atexit, shutil

prog, port = sys.argv[1], int(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))
chain, key, ca = (os.path.join(here, 'tls', f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
fails = count = 0
work = tempfile.mkdtemp()
atexit.register(shutil.rmtree, work, ignore_errors=True)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL smtp: {name} {more}')


# --- the server of lib/smtp.al --------------------------------------------

class Server:
    """smtp_test serve, for a number of connections."""
    def __init__(self, port, conns, *flags, cert=True):
        args = [prog, 'serve', str(port), str(conns)] + ([chain, key] if cert else ['-', '-']) + list(flags)
        self.p = subprocess.Popen(args, stdout=subprocess.PIPE)
        line = self.p.stdout.readline()
        if line.strip() != b'listening':
            raise SystemExit(f'FAIL smtp: the server did not start: {line!r}')

    def output(self):
        try:
            out, _ = self.p.communicate(timeout=30)
        except subprocess.TimeoutExpired:
            self.p.kill()
            out, _ = self.p.communicate()
            out += b'\n(killed)'
        return out

    def messages(self):
        """[(from, [rcpt], text)] of what it printed."""
        out = self.output()
        msgs = []
        rest = out
        while b'message ' in rest:
            head, rest = rest[rest.index(b'message '):].split(b'\n', 1)
            _, frm, rcpts, n = head.split(b' ')
            n = int(n)
            msgs.append((frm.decode(), rcpts.decode().split(','), rest[:n]))
            rest = rest[n:]
        return msgs, out


def trusted():
    return ssl.create_default_context(cafile=ca)


TEXT = 'Subject: test\r\nFrom: a@x.test\r\n\r\nline one\r\n.a dot\r\n..two dots\r\n.\r\nthe last line\r\n'

# plain: recipients, dots, two messages on one connection
srv = Server(port, 1)
c = smtplib.SMTP('127.0.0.1', port, timeout=10)
code, hello = c.ehlo('tester.test')
check('ehlo', code == 250 and b'STARTTLS' in hello and b'SIZE 20000' in hello and b'AUTH' not in hello, hello)
refused = c.sendmail('a@x.test', ['b@y.test', 'nobody@y.test', 'c@y.test'], TEXT)
check('one recipient refused', list(refused) == ['nobody@y.test'] and refused['nobody@y.test'][0] == 550, refused)
check('a second message', c.sendmail('', ['d@y.test'], 'Subject: bounce\r\n\r\nfrom nobody\r\n') == {})
try:
    c.sendmail('a@x.test', ['no@y.test'], TEXT)
    check('all recipients refused', False)
except smtplib.SMTPRecipientsRefused:
    check('all recipients refused', True)
try:
    c.sendmail('a@x.test', ['b@y.test'], 'Subject: no\r\n\r\nREFUSE this\r\n')
    check('a text refused', False)
except smtplib.SMTPDataError as e:
    check('a text refused', e.smtp_code == 550, e)
try:
    c.sendmail('a@x.test', ['b@y.test'], 'Subject: no\r\n\r\ncome back LATER\r\n')
    check('a text for later', False)
except smtplib.SMTPDataError as e:
    check('a text for later', e.smtp_code == 451, e)
try:
    c.sendmail('a@x.test', ['b@y.test'], 'Subject: big\r\n\r\n' + 'x' * 70 + '\r\n' + ('0123456789' * 7 + '\r\n') * 300)
    check('too large', False)
except smtplib.SMTPException as e:
    check('too large', getattr(e, 'smtp_code', 0) == 552, e)
check('after too large', c.sendmail('a@x.test', ['e@y.test'], 'Subject: small\r\n\r\nok\r\n') == {})
check('quit', c.quit()[0] == 221)
msgs, out = srv.messages()
check('messages', len(msgs) == 5, out[-300:])
if len(msgs) == 5:
    check('envelope', msgs[0][0] == 'a@x.test' and msgs[0][1] == ['b@y.test', 'c@y.test'], msgs[0][:2])
    check('dots', msgs[0][2] == TEXT.encode(), msgs[0][2])
    check('no sender', msgs[1][0] == '' and msgs[1][1] == ['d@y.test'], msgs[1][:2])
    check('the last one', msgs[4][1] == ['e@y.test'] and msgs[4][2] == b'Subject: small\r\n\r\nok\r\n', msgs[4])

# by hand: commands in one piece, in any case, out of order, wrong
srv = Server(port, 3)
s = socket.create_connection(('127.0.0.1', port), timeout=10)
f = s.makefile('rb')


def reply():
    lines = []
    while True:
        line = f.readline()
        lines.append(line)
        if len(line) < 4 or line[3:4] != b'-':
            return int(line[:3] or b'0'), b''.join(lines)


check('greeting', reply()[0] == 220)
s.sendall(b'ehlo x\r\nmail FROM:<a@x.test> SIZE=100\r\nRcpt To:<@relay.test:b@y.test>\r\nDATA\r\nSubject: p\r\n\r\n.. dot\r\n.\r\nNOOP\r\n')
codes = [reply()[0] for _ in range(6)]
check('pipelined', codes == [250, 250, 250, 354, 250, 250], codes)
for cmd, want in ((b'DATA', 503), (b'RCPT TO:<b@y.test>', 503), (b'MAIL FROM:<a@x.test> SIZE=999999', 552),
                  (b'MAIL FROM:a@x.test', 501), (b'MAIL FROM:<a b@x.test>', 501), (b'FROB', 500),
                  (b'STARTTLS now', 220)):
    if cmd.startswith(b'STARTTLS'):
        break
    s.sendall(cmd + b'\r\n')
    got = reply()[0]
    check(f'{cmd.decode()} gives {want}', got == want, got)
s.sendall(b'MAIL FROM:<a@x.test>\r\nMAIL FROM:<b@x.test>\r\nRSET\r\nVRFY x\r\nHELP\r\nAUTH PLAIN AHVzZXIAc2VjcmV0\r\n')
codes = [reply()[0] for _ in range(6)]
check('twice MAIL, RSET, VRFY, HELP, AUTH without TLS', codes == [250, 503, 250, 252, 214, 502], codes)
s.sendall(b'QUIT\r\n')
check('quit by hand', reply()[0] == 221 and f.read() == b'')
s.close()
# too many commands that are wrong: the server hangs up
s = socket.create_connection(('127.0.0.1', port), timeout=10)
f = s.makefile('rb')
reply()
s.sendall(b'NOPE\r\n' * 30)
codes = []
while True:
    code, _ = reply()
    if code == 0:
        break
    codes.append(code)
check('too many wrong commands', codes[-1] == 421 and codes.count(500) == 21, codes)
s.close()
# a line without an end
s = socket.create_connection(('127.0.0.1', port), timeout=10)
f = s.makefile('rb')
reply()
s.sendall(b'EHLO ' + b'x' * 6000)
check('a line too long', reply()[0] == 500 and f.read() == b'')
s.close()
msgs, out = srv.messages()
check('the pipelined message', len(msgs) == 1 and msgs[0][1] == ['b@y.test'] and msgs[0][2] == b'Subject: p\r\n\r\n. dot\r\n', msgs)

# STARTTLS and logins
srv = Server(port, 3, 'auth')
c = smtplib.SMTP('localhost', port, timeout=10)
c.ehlo()
try:
    c.sendmail('a@x.test', ['b@y.test'], TEXT)
    check('mail without a login', False)
except smtplib.SMTPSenderRefused as e:
    check('mail without a login', e.smtp_code == 530, e)
check('starttls', c.starttls(context=trusted())[0] == 220)
code, hello = c.ehlo()
check('ehlo under TLS', b'AUTH PLAIN LOGIN' in hello and b'STARTTLS' not in hello, hello)
try:
    c.login('user', 'wrong')
    check('a wrong password', False)
except smtplib.SMTPAuthenticationError as e:
    check('a wrong password', e.smtp_code == 535, e)
check('AUTH PLAIN', c.login('user', 'secret')[0] == 235)
check('mail after the login', c.sendmail('a@x.test', ['b@y.test'], TEXT) == {})
c.quit()
c = smtplib.SMTP('localhost', port, timeout=10)
c.ehlo()
c.starttls(context=trusted())
c.ehlo()
c.docmd('AUTH LOGIN')
code, _ = c.docmd(base64.b64encode(b'user').decode())
check('AUTH LOGIN asks for the password', code == 334)
check('AUTH LOGIN', c.docmd(base64.b64encode(b'secret').decode())[0] == 235)
check('mail after AUTH LOGIN', c.sendmail('a@x.test', ['c@y.test'], 'Subject: l\r\n\r\nlogin\r\n') == {})
c.quit()
# plain text behind STARTTLS in one piece is thrown away (RFC 3207)
s = socket.create_connection(('127.0.0.1', port), timeout=10)
f = s.makefile('rb')
reply()
s.sendall(b'EHLO x\r\nSTARTTLS\r\nMAIL FROM:<evil@x.test>\r\n')
reply()
check('STARTTLS by hand', reply()[0] == 220)
t = trusted().wrap_socket(s, server_hostname='localhost')
t.sendall(b'NOOP\r\n')
got = t.recv(100)
check('nothing of the plain text is answered', got.startswith(b'250') and got.count(b'\n') == 1, got)
t.close()
msgs, out = srv.messages()
check('messages after logins', [m[1] for m in msgs] == [['b@y.test'], ['c@y.test']], out[-200:])

# TLS from the first byte
srv = Server(port, 1, 'tls')
c = smtplib.SMTP_SSL('localhost', port, timeout=10, context=trusted())
code, hello = c.ehlo()
check('ehlo with TLS from the start', code == 250 and b'STARTTLS' not in hello and b'AUTH' in hello, hello)
check('mail with TLS from the start', c.sendmail('a@x.test', ['b@y.test'], TEXT) == {})
c.quit()
msgs, out = srv.messages()
check('its message', len(msgs) == 1 and msgs[0][2] == TEXT.encode(), out[-200:])

# a server without a certificate has no STARTTLS
srv = Server(port, 1, cert=False)
c = smtplib.SMTP('127.0.0.1', port, timeout=10)
code, hello = c.ehlo()
check('no STARTTLS without a certificate', b'STARTTLS' not in hello and c.docmd('STARTTLS')[0] == 502, hello)
c.quit()
srv.output()

# --- the client of lib/smtp.al ---------------------------------------------

class Handler(socketserver.StreamRequestHandler):
    """A server for one client: it notes what it is told, and is wrong in
    the ways its server object asks for."""
    def say(self, line):
        self.wfile.write(line.encode() + b'\r\n')
        self.wfile.flush()

    def handle(self):
        o = self.server
        if o.tls_first:
            self.wrap()
        self.say('220-python.test ESMTP\r\n220 ready')
        secure = o.tls_first
        frm, rcpts = None, []
        while True:
            line = self.rfile.readline()
            if not line:
                return
            o.lines.append(line)
            cmd = line.strip().decode('utf-8', 'surrogateescape')
            up = cmd.upper()
            if up.startswith('EHLO'):
                o.ehlos.append(cmd[5:])
                caps = ['python.test'] + ([o.size] if o.size else []) + ['8BITMIME'] + (['SMTPUTF8'] if o.utf8 else [])
                if o.starttls and not secure:
                    caps.append('STARTTLS')
                if o.auth and (secure or o.auth_plain_text):
                    caps.append('AUTH ' + o.auth)
                self.say('\r\n'.join(f'250-{c}' for c in caps[:-1]) + f'\r\n250 {caps[-1]}')
            elif up == 'STARTTLS':
                self.say('220 go ahead')
                self.wrap()
                secure = True
            elif up.startswith('AUTH PLAIN'):
                _, user, pw = base64.b64decode(cmd[11:]).split(b'\0')
                o.logins.append((user.decode(), pw.decode(), secure))
                self.say('235 ok' if (user, pw) == (b'me', b'pw') else '535 no')
            elif up == 'AUTH LOGIN':
                self.say('334 VXNlcm5hbWU6')
                user = base64.b64decode(self.rfile.readline())
                self.say('334 UGFzc3dvcmQ6')
                pw = base64.b64decode(self.rfile.readline())
                o.logins.append((user.decode(), pw.decode(), secure))
                self.say('235 ok' if (user, pw) == (b'me', b'pw') else '535 no')
            elif up.startswith('AUTH OAUTHBEARER') or up.startswith('AUTH XOAUTH2'):
                words = cmd.split(' ')
                mech, initial = words[1].upper(), len(words) > 2
                if initial:
                    arg = words[2]
                else:
                    self.say('334 ')
                    arg = self.rfile.readline().strip().decode()
                resp = base64.b64decode(arg)
                if mech == 'OAUTHBEARER':
                    head, _, rest = resp.partition(b'\x01')
                    kv = dict(f.split(b'=', 1) for f in rest.split(b'\x01') if f)
                    user = head[len(b'n,a='):-1].replace(b'=2C', b',').replace(b'=3D', b'=')
                else:
                    kv = dict(f.split(b'=', 1) for f in resp.split(b'\x01') if f)
                    user = kv.get(b'user', b'')
                token = kv.get(b'auth', b'')[len(b'Bearer '):]
                o.tokens.append((mech, resp, secure, initial, len(line)))
                if token == o.token.encode():
                    self.say('235 2.7.0 accepted')
                elif o.token_answer:
                    self.say(o.token_answer)
                elif o.challenge:
                    why = {'status': 'invalid_token', 'scope': 'mail'} if mech == 'OAUTHBEARER' else {'status': '400', 'schemes': 'Bearer', 'scope': 'https://mail.google.com/'}
                    self.say('334 ' + base64.b64encode(json.dumps(why).encode()).decode())
                    o.ends.append(self.rfile.readline())
                    self.say('535-5.7.8 Username and Password not accepted.\r\n535 5.7.8 https://support.example/BadCredentials')
                else:
                    self.say('535 5.7.3 Authentication unsuccessful')
            elif up.startswith('MAIL FROM:'):
                frm, rcpts = cmd[10:], []
                if o.bye_at_mail:
                    self.say('421-4.3.2 this server goes down\r\n421 4.3.2 come back later')
                    return
                self.say('550 not you' if 'badsender' in cmd else '250 ok')
            elif up.startswith('RCPT TO:'):
                if 'refused' in cmd:
                    self.say('550-no such user\r\n550 here')
                else:
                    rcpts.append(cmd[8:])
                    self.say('250 ok')
            elif up == 'DATA':
                if o.hang_up_at_data:
                    return
                self.say('354 go')
                if o.hang_up_in_text:
                    self.rfile.readline()
                    return
                data = b''
                while not data.endswith(b'\r\n.\r\n') and data != b'.\r\n':
                    more = self.rfile.readline()
                    if not more:
                        return
                    data += more
                o.messages.append((frm, rcpts, data))
                self.say('451 later' if b'LATER' in data else '250 2.0.0 queued as 42')
            elif up == 'RSET':
                self.say('250 ok')
            elif up == 'QUIT':
                self.say('221 bye')
                return
            else:
                self.say('500 what')

    def wrap(self):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(self.server.chain, key)
        self.connection = ctx.wrap_socket(self.connection, server_side=True)
        self.rfile = self.connection.makefile('rb')
        self.wfile = self.connection.makefile('wb')


class PyServer(socketserver.TCPServer):
    allow_reuse_address = True

    def __init__(self, port, **kw):
        self.starttls = self.tls_first = self.hang_up_at_data = self.auth_plain_text = self.utf8 = False
        self.hang_up_in_text = self.bye_at_mail = False
        self.size = 'SIZE 1000000'
        self.auth = ''
        self.token, self.token_answer, self.challenge = 'tok-en.1', None, True
        self.chain = chain
        self.__dict__.update(kw)
        self.lines, self.ehlos, self.logins, self.messages, self.tokens, self.ends = [], [], [], [], [], []
        super().__init__(('127.0.0.1', port), Handler)
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def handle_error(self, request, client_address):
        pass

    def stop(self):
        self.shutdown()
        self.server_close()


def message(name, text):
    p = os.path.join(work, name)
    with open(p, 'wb') as f:
        f.write(text)
    return p


last = {}     # what the client said on its standard error: last, size


def send(port, mode, *msgs, roots='-', user='-', pw='-', host='localhost'):
    args = [prog, 'send', host, str(port), mode, roots, user, pw]
    for m in msgs:
        args += list(m)
    p = subprocess.run(args, capture_output=True, timeout=60)
    last.clear()
    for l in p.stderr.decode('latin-1').splitlines():
        k, _, v = l.partition(' ')
        last[k] = v
    return p.returncode, p.stdout.decode('latin-1').splitlines()


m1 = message('m1', b'Subject: one\nFrom: a@x.test\n\nbare line feeds\n.a dot\n\n..\nno end of line')
m1_wire = b'Subject: one\r\nFrom: a@x.test\r\n\r\nbare line feeds\r\n..a dot\r\n\r\n...\r\nno end of line\r\n.\r\n'
m2 = message('m2', b'Subject: two\r\n\r\nsecond\r\n')
later = message('later', b'Subject: l\r\n\r\ncome back LATER\r\n')

p2 = port + 1
# plain: three messages on one connection
py = PyServer(p2)
rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test, c@y.test,refused@y.test', m1), ('a@x.test', 'refused@y.test', m2),
               ('a@x.test', 'd@y.test', later), ('badsender@x.test', 'd@y.test', m2), ('a@x.test', 'e@y.test', m2))
check('the client ends with 1 after failures', rc == 1, out)
check('five lines', len(out) == 5, out)
if len(out) == 5:
    check('a message with one recipient refused', out[0] == 'ok 250 2 2.0.0 queued as 42', out[0])
    check('all recipients refused', out[1] == 'failed 550 no such user | here', out[1])
    check('refused for now', out[2] == 'failed 451 later', out[2])
    check('the sender refused', out[3] == 'failed 550 not you', out[3])
    check('the one after them', out[4] == 'ok 250 1 2.0.0 queued as 42', out[4])
check('what the server got', [m[:2] for m in py.messages] ==
      [('<a@x.test>', ['<b@y.test>', '<c@y.test>']), ('<a@x.test>', ['<d@y.test>']), ('<a@x.test>', ['<e@y.test>'])],
      [m[:2] for m in py.messages])
check('the text on the wire', py.messages and py.messages[0][2] == m1_wire, py.messages[:1])
check('EHLO with its name, QUIT at the end', py.ehlos == ['client.test'] and py.lines[-1].strip() == b'QUIT', py.lines[-3:])
check('smtp_last: the answer to QUIT', last.get('last') == '221 bye', last)
check('smtp_size: SIZE of EHLO', last.get('size') == '1000000', last)
py.stop()
# smtp_last tells where a connection ended; smtp_size without SIZE
for kw, want, name in [(dict(hang_up_at_data=True), '250 ok', 'before 354: the answer to RCPT'),
                       (dict(hang_up_in_text=True), '354 go', 'after 354: the text went, or some of it'),
                       (dict(bye_at_mail=True), '421 4.3.2 this server goes down | 4.3.2 come back later', '421 and its words')]:
    py = PyServer(p2, **kw)
    rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test', m2))
    check(f'smtp_last: {name}', rc == 1 and last.get('last') == want, (out, last))
    py.stop()
for size, want in [(None, '0'), ('SIZE', '0'), ('SIZE 35882577', '35882577'), ('size  52428800', '52428800'), ('SIZE 123456789012345678901', '123456789012345678')]:
    py = PyServer(p2, size=size)
    rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test', m2))
    check(f'smtp_size: {size}', rc == 0 and last.get('size') == want, (out, last))
    py.stop()
rc, out = send(port + 2, 'plain', ('a@x.test', 'b@y.test', m2))
check('smtp_last and smtp_size without a connection', last == {'last': '0 ', 'size': '0'}, last)

# STARTTLS, with AUTH PLAIN
py = PyServer(p2, starttls=True, auth='LOGIN PLAIN')
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me', pw='pw')
check('STARTTLS and AUTH PLAIN', rc == 0 and out == ['ok 250 1 2.0.0 queued as 42'], out)
check('the login went through TLS', py.logins == [('me', 'pw', True)] and py.ehlos == ['client.test'] * 2, (py.logins, py.ehlos))
py.stop()
# AUTH LOGIN when that is all the server has; a wrong password
py = PyServer(p2, starttls=True, auth='LOGIN')
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me', pw='pw')
check('AUTH LOGIN', rc == 0 and py.logins == [('me', 'pw', True)], (out, py.logins))
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me', pw='no')
check('a wrong password', rc == 1 and out == ['failed -4 the server refused the login'] and len(py.messages) == 1, out)
py.stop()
# no STARTTLS at the server: no message and no password in plain text
py = PyServer(p2, auth='PLAIN', auth_plain_text=True)
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me', pw='pw')
check('a server without STARTTLS', rc == 1 and out == ['failed -4 the server has no STARTTLS'] and py.logins == [] and py.messages == [], (out, py.logins))
# ... but in the mode plain the caller asked for it
rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test', m2), user='me', pw='pw')
check('a login in plain text when asked', rc == 0 and py.logins == [('me', 'pw', False)], (out, py.logins))
py.stop()
# a certificate that the roots do not cover, and one of another name
py = PyServer(p2, starttls=True)
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=os.path.join(here, 'tls', 'mldsa-ca.pem'))
check('an unknown CA', rc == 1 and out and out[0].startswith('failed -3') and py.messages == [], out)
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, host='127.0.0.1')
check('the address in the certificate', rc == 0, out)
py.stop()
# TLS from the first byte
py = PyServer(p2, tls_first=True, auth='PLAIN')
rc, out = send(p2, 'tls', ('a@x.test', 'b@y.test', m1), ('a@x.test', 'c@y.test', m2), roots=ca, user='me', pw='pw')
check('TLS from the first byte', rc == 0 and len(out) == 2 and len(py.messages) == 2 and py.messages[0][2] == m1_wire, out)
py.stop()
# a server that hangs up in the middle, and none at all
py = PyServer(p2, hang_up_at_data=True)
rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test', m2), ('a@x.test', 'c@y.test', m2))
check('a server that hangs up', rc == 1 and out == ['failed -1 the connection ended'] * 2, out)
py.stop()
rc, out = send(port + 2, 'plain', ('a@x.test', 'b@y.test', m2))
check('no server', rc == 1 and out == ['failed -3 no connection'], out)
# addresses that cannot be ones
py = PyServer(p2)
rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test>\r\nRCPT TO:<evil@y.test', m2), ('a b@x.test', 'b@y.test', m2), ('a@x.test', 'ok@y.test', m2))
check('addresses that would add commands', rc == 1 and len(out) == 3 and out[0].startswith('failed -2') and out[1].startswith('failed -2') and out[2].startswith('ok 250'), out)
check('only the good one went out', [m[1] for m in py.messages] == [['<ok@y.test>']], py.messages)
py.stop()

# logins by a token of OAuth 2.0 (smtp_oauth): OAUTHBEARER where the server
# offers it, else XOAUTH2; on the line of AUTH when it is short enough
py = PyServer(p2, starttls=True, auth='LOGIN PLAIN XOAUTH2 PLAIN-CLIENTTOKEN OAUTHBEARER XOAUTH')
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:tok-en.1')
check('OAUTHBEARER', rc == 0 and out == ['ok 250 1 2.0.0 queued as 42'] and len(py.messages) == 1 and py.logins == [], (out, py.logins))
want = f'n,a=me@x.test,\x01host=localhost\x01port={p2}\x01auth=Bearer tok-en.1\x01\x01'.encode()
check('OAUTHBEARER: its response, under TLS, on the line of AUTH', py.tokens == [('OAUTHBEARER', want, True, True, py.tokens[0][4] if py.tokens else 0)], py.tokens)
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='a,b=c@x.test', pw='token:tok-en.1')
check('OAUTHBEARER: , and = in the name', rc == 0 and py.tokens[-1][1].startswith(b'n,a=a=2Cb=3Dc@x.test,\x01'), py.tokens[-1:])
long = 'ya29.' + 'A' * 1500
py.token = long
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:' + long)
check('a long token goes after the 334', rc == 0 and py.tokens[-1][3] is False and py.tokens[-1][1].endswith(('auth=Bearer ' + long + '\x01\x01').encode()), (out, py.tokens[-1][3:]))
check('no line of AUTH longer than 512 bytes', max(t[4] for t in py.tokens) <= 512, [t[4] for t in py.tokens])
py.token = 'tok-en.1'
# a token that the server refuses, with its JSON: SMTP_E_TOKEN
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), ('a@x.test', 'c@y.test', m2), roots=ca, user='me@x.test', pw='token:old')
why = 'the server refused the token: 535 5.7.8 Username and Password not accepted. | 5.7.8 https://support.example/BadCredentials | {"status": "invalid_token", "scope": "mail"}'
check('a token refused: -5, the answer and the JSON', rc == 1 and out == ['failed -5 ' + why] * 2, out)
check('OAUTHBEARER: the client ends the exchange with a byte 1', py.ends == [b'AQ==\r\n'], py.ends)
py.stop()
py = PyServer(p2, starttls=True, auth='LOGIN XOAUTH2')
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:tok-en.1')
check('XOAUTH2 when that is all the server has', rc == 0 and py.tokens == [('XOAUTH2', b'user=me@x.test\x01auth=Bearer tok-en.1\x01\x01', True, True, py.tokens[0][4])], (out, py.tokens))
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:old')
check('XOAUTH2: a token refused', rc == 1 and len(out) == 1 and out[0].startswith('failed -5 the server refused the token: 535 ') and '"status": "400"' in out[0], out)
check('XOAUTH2: the client ends the exchange with an empty line', py.ends == [b'\r\n'], py.ends)
py.challenge = False
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:old')
check('535 without JSON is a token refused too', rc == 1 and out == ['failed -5 the server refused the token: 535 5.7.3 Authentication unsuccessful'], out)
py.token_answer = '454 4.7.0 Temporary authentication failure'
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:old')
check('454 is no token refused', rc == 1 and out == ['failed -4 the server refused the login: 454 4.7.0 Temporary authentication failure'], out)
py.token_answer = '534 5.7.9 Please log in with your web browser'
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:old')
check('534 is no token refused', rc == 1 and out == ['failed -4 the server refused the login: 534 5.7.9 Please log in with your web browser'], out)
check('no message went after a failed login', len(py.messages) == 1, py.messages)
py.stop()
py = PyServer(p2, starttls=True, auth='LOGIN PLAIN XOAUTH')
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:tok-en.1')
check('a server without OAUTHBEARER and XOAUTH2', rc == 1 and out == ['failed -4 the server has no login by a token (AUTH OAUTHBEARER or XOAUTH2)'] and py.tokens == [] and py.logins == [], (out, py.tokens, py.logins))
py.stop()
py = PyServer(p2, auth='XOAUTH2 OAUTHBEARER', auth_plain_text=True)
rc, out = send(p2, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='me@x.test', pw='token:tok-en.1')
check('no token without STARTTLS', rc == 1 and out == ['failed -4 the server has no STARTTLS'] and py.tokens == [], (out, py.tokens))
rc, out = send(p2, 'plain', ('a@x.test', 'b@y.test', m2), user='me@x.test', pw='token:tok-en.1')
check('a token in plain text when asked', rc == 0 and [t[:3] for t in py.tokens] == [('OAUTHBEARER', f'n,a=me@x.test,\x01host=localhost\x01port={p2}\x01auth=Bearer tok-en.1\x01\x01'.encode(), False)], (out, py.tokens))
py.stop()

# addresses of UTF-8: SMTPUTF8 when the server has it, else no message
py = PyServer(p2, utf8=True)
rc, out = send(p2, 'plain', ('ännä@x.test', 'bö@y.test', m2), ('a@x.test', 'c@y.test', m2))
check('SMTPUTF8: sent', rc == 0 and len(out) == 2, out)
mails = [l for l in py.lines if l.upper().startswith(b'MAIL FROM')]
check('SMTPUTF8 with an address of UTF-8 only', mails == ['MAIL FROM:<ännä@x.test> SMTPUTF8\r\n'.encode(), b'MAIL FROM:<a@x.test>\r\n'], mails)
check('SMTPUTF8: what the server got', [m[:2] for m in py.messages][:1] == [('<ännä@x.test> SMTPUTF8', ['<bö@y.test>'])], py.messages[:1])
py.stop()
py = PyServer(p2)
rc, out = send(p2, 'plain', ('ännä@x.test', 'b@y.test', m2), ('a@x.test', 'c@y.test', m2))
check('no SMTPUTF8 at the server: that message fails, the next goes', rc == 1 and out[0].startswith('failed -2') and out[1].startswith('ok 250') and len(py.messages) == 1, out)
py.stop()

# the server: logins by a token (smtpd_on_token), with the client of the
# library and by hand
srv = Server(port, 5, 'token')
rc, out = send(port, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='user', pw='token:tok-en.1')
check('smtpd_on_token: smtp_oauth with OAUTHBEARER', rc == 0 and out == ['ok 250 1 2.0.0 OK'], out)
long = 'ya29.' + 'Q' * 3000
rc, out = send(port, 'starttls', ('a@x.test', 'c@y.test', m2), roots=ca, user='user', pw='token:' + long)
check('smtpd_on_token: a long token after the 334', rc == 0 and out == ['ok 250 1 2.0.0 OK'], out)
rc, out = send(port, 'starttls', ('a@x.test', 'b@y.test', m2), roots=ca, user='user', pw='token:old')
check('smtpd_on_token: a token refused, SMTP_E_TOKEN and the JSON', rc == 1 and out == ['failed -5 the server refused the token: 535 5.7.8 the token is not taken | {"status":"invalid_token","schemes":"bearer"}'], out)
b64 = lambda b: base64.b64encode(b).decode()
c = smtplib.SMTP('localhost', port, timeout=10)
c.ehlo()
code, msg = c.docmd('AUTH XOAUTH2 ' + b64(b'user=user\x01auth=Bearer tok-en.1\x01\x01'))
check('no token before TLS', code == 502, (code, msg))
c.starttls(context=trusted())
code, hello = c.ehlo()
check('EHLO: AUTH OAUTHBEARER XOAUTH2', b'AUTH OAUTHBEARER XOAUTH2' in hello and b'PLAIN' not in hello, hello)
try:
    c.sendmail('a@x.test', ['b@y.test'], TEXT)
    check('no mail without a login', False)
except smtplib.SMTPSenderRefused as e:
    check('no mail without a login', e.smtp_code == 530, e)
code, msg = c.docmd('AUTH PLAIN ' + b64(b'\0user\0secret'))
check('AUTH PLAIN where only tokens are taken', code == 504, (code, msg))
code, msg = c.docmd('AUTH XOAUTH2 ' + b64(b'user=user\x01auth=Bearer wrong\x01\x01'))
why = base64.b64decode(msg) if code == 334 else b''
check('XOAUTH2: a token refused, the JSON with 401', why == b'{"status":"401","schemes":"bearer"}', (code, msg))
code, msg = c.docmd('')
check('... and 535 after the empty line', code == 535, (code, msg))
code, msg = c.docmd('AUTH OAUTHBEARER')
check('OAUTHBEARER without a response: 334', code == 334, (code, msg))
code, msg = c.docmd('*')
check('... cancelled', code == 501, (code, msg))
for name, resp in [('no token', b'n,a=user,\x01auth=Bearer \x01\x01'), ('channel binding', b'p=tls-unique,a=user,\x01auth=Bearer tok-en.1\x01\x01'),
                   ('no end', b'n,a=user,\x01auth=Bearer tok-en.1\x01')]:
    code, msg = c.docmd('AUTH OAUTHBEARER ' + b64(resp))
    check(f'OAUTHBEARER: {name} is 501', code == 501, (code, msg))
code, msg = c.docmd('AUTH OAUTHBEARER ' + b64(b'n,a=user,\x01host=localhost\x01port=1\x01auth=Bearer tok-en.1\x01\x01'))
check('OAUTHBEARER with its response on the line: 235', code == 235, (code, msg))
check('mail after a login by a token', c.sendmail('a@x.test', ['d@y.test'], TEXT) == {})
c.quit()
c = smtplib.SMTP('localhost', port, timeout=10)
c.ehlo()
c.starttls(context=trusted())
c.ehlo()
code, msg = c.docmd('AUTH XOAUTH2 ' + b64(b'user=user\x01auth=Bearer ' + b'x' * 9000 + b'\x01\x01'))
check('a line of AUTH of 12 KB is taken (RFC 4954)', code == 334, (code, len(msg)))
c.docmd('')
c.quit()
msgs, out = srv.messages()
check('the messages after logins by a token', [m[1] for m in msgs] == [['b@y.test'], ['c@y.test'], ['d@y.test']], out[-300:])

# the server: SMTPUTF8, the codes of RFC 3463, and the trace fields
srv = Server(port, 1, cert=False)
c = smtplib.SMTP('127.0.0.1', port)
code, hello = c.ehlo('tester.test')
check('ehlo: SMTPUTF8 and ENHANCEDSTATUSCODES', b'SMTPUTF8' in hello and b'ENHANCEDSTATUSCODES' in hello, hello)
c.sendmail('ännä@x.test', ['bö@y.test'], 'Subject: ü\r\n\r\nhi\r\n'.encode(), mail_options=['SMTPUTF8'])
try:
    c.sendmail('ännä@x.test', ['b@y.test'], b'Subject: no\r\n\r\nhi\r\n')
    check('an address of UTF-8 without SMTPUTF8 is refused', False)
except (smtplib.SMTPSenderRefused, smtplib.SMTPNotSupportedError, UnicodeEncodeError):
    check('an address of UTF-8 without SMTPUTF8 is refused', True)
c.ehlo('tester.test')
r = c.sendmail('a@x.test', ['b@y.test', 'c@y.test'], b'Subject: two\r\n\r\nhi\r\n')
c.quit()
msgs, out = srv.messages()
check('the server took the address of UTF-8', [m[:2] for m in msgs][:1] == [('ännä@x.test', ['bö@y.test'])], msgs[:1])
rec = [l for l in out.split(b'\n') if l.startswith(b'received ')]
check('two messages, two traces', len(rec) == 2, rec)
if len(rec) == 2:
    t0 = rec[0].decode().replace('\r', '')
    check('Return-Path and Received', t0.startswith('received Return-Path: <ännä@x.test> | Received: from tester.test ([127.0.0.1]) | \tby server.test with UTF8SMTP | \tfor <bö@y.test>; '), t0)
    t1 = rec[1].decode().replace('\r', '')
    check('Received with ESMTP and no "for" for two recipients', ' | \tby server.test with ESMTP; ' in t1, t1)
    import email.utils
    when = email.utils.parsedate_to_datetime(t1.split('; ')[-1].split(' |')[0])
    check('the date of Received', abs(when.timestamp() - time.time()) < 120, when)

if fails:
    print(f'smtp: {fails} of {count} checks failed')
    sys.exit(1)
print(f'smtp: {count} checks passed')
