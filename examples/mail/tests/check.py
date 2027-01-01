#!/usr/bin/env python3
"""Check the mail system of examples/mail on this machine: ldap_server with
the users, smtp_server that delivers into Maildirs and into mbox files,
imap_server that lets users in by a bind to the LDAP server or by the
LDIF file; smtp_client, imap_client and ldap_search against them, and
Python's smtplib, imaplib, mailbox and email as the other side and to see
what landed on the disk.

    check.py FOLDER PORT TLS      FOLDER: the programs; PORT and the six
                                  above it; TLS: lib/tests/tls
"""
import atexit, email, email.policy, imaplib, mailbox, os, re, shutil, smtplib, ssl, subprocess, sys, tempfile, time

folder, port, tls = sys.argv[1], int(sys.argv[2]), sys.argv[3]
here = os.path.dirname(os.path.abspath(__file__))
users_src = os.path.join(here, '..', 'users.ldif')
chain, key, ca = (os.path.join(tls, f) for f in ('ec-chain.pem', 'ec.key', 'ec-ca.pem'))
fails = count = 0
work = tempfile.mkdtemp(prefix='mail-check-')
procs = []


@atexit.register
def stop_all():
    for p in procs:
        if p.poll() is None:
            p.kill()
    shutil.rmtree(work, ignore_errors=True)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL examples/mail: {name} {more}')


def program(name, *args):
    return [os.path.join(folder, name), *[str(a) for a in args]]


def serve(name, *args):
    p = subprocess.Popen(program(name, *args), stdout=subprocess.PIPE)
    procs.append(p)
    line = p.stdout.readline().decode()
    check(f'{name} starts', line == 'listening\n', line)
    return p


def run(name, *args, stdin=b'', timeout=60):
    try:
        r = subprocess.run(program(name, *args), input=stdin, capture_output=True, timeout=timeout)
        return r.returncode, r.stdout.decode(), r.stderr.decode()
    except subprocess.TimeoutExpired:
        return -1, '(no end)', ''


users = os.path.join(work, 'users.ldif')
shutil.copy(users_src, users)
root = os.path.join(work, 'mail')
os.makedirs(root)
ldap_p, smtp_p, mbox_p, imap_p, imap2_p, smtps_p = (port + k for k in range(6))
ldap = serve('ldap_server', users, ldap_p, '--admin', 'cn=admin,dc=example,dc=org', 'admin pw', '--save', '--cert', chain, key)
smtp = serve('smtp_server', users, root, smtp_p)
mbox_root = os.path.join(work, 'mbox')
os.makedirs(mbox_root)
mboxs = serve('smtp_server', users, mbox_root, mbox_p, '--mbox')
imap = serve('imap_server', users, root, imap_p, '--ldap', 'localhost', ldap_p, 'ou=people,dc=example,dc=org', '--ldap-starttls', ca)
imap2 = serve('imap_server', users, root, imap2_p, '--cert', chain, key)
smtps = serve('smtp_server', users, root, smtps_p, '--cert', chain, key)

# --- mail in: smtp_client and smtplib ---

attachment = os.path.join(work, 'numbers.bin')
open(attachment, 'wb').write(bytes(range(256)) * 3)
text = 'At one?\nGrüße aus Köln.\n'.encode()
rc, out, err = run('smtp_client', '127.0.0.1', smtp_p, 'plain', 'bob@example.org', 'ann@example.org', 'Lunch à midi', '--attach', attachment, stdin=text)
check('smtp_client: sent', rc == 0 and out == 'sent: 250 2.0.0 OK\n', (rc, out, err))
rc, out, err = run('smtp_client', '127.0.0.1', smtp_p, 'plain', 'bob@example.org', 'nobody@example.org', 'x', stdin=b'hi\n')
check('smtp_client: no such user', rc == 1 and out.startswith('not sent: 550'), (rc, out))
rc, out, err = run('smtp_client', '127.0.0.1', smtps_p, 'starttls', 'bob@example.org', 'ann@example.org', 'over TLS', '--roots', ca, stdin=b'secret\n')
check('smtp_client: STARTTLS', rc == 0, (rc, out, err))
token_file = os.path.join(work, 'token')
with open(token_file, 'w') as f:
    f.write('ya29.a-token\n')
rc, out, err = run('smtp_client', '127.0.0.1', smtp_p, 'plain', 'bob@example.org', 'ann@example.org', 'x', '--token', 'bob@example.org', token_file, stdin=b'hi\n')
check('smtp_client --token: a server without a login by a token', rc == 1 and out == 'not sent: the server has no login by a token (AUTH OAUTHBEARER or XOAUTH2)\n', (rc, out, err))
s = smtplib.SMTP('127.0.0.1', smtp_p)
s.sendmail('cy@elsewhere.example', ['postmaster@example.org', 'bob@example.org'], b'Subject: to two\r\n\r\nfor ann and bob\r\n')
try:
    s.sendmail('cy@elsewhere.example', ['someone@elsewhere.example'], b'Subject: relay\r\n\r\nno\r\n')
    check('no relay for other domains', False)
except smtplib.SMTPRecipientsRefused:
    check('no relay for other domains', True)
s.quit()
time.sleep(0.2)

box = mailbox.Maildir(os.path.join(root, 'ann'), factory=None, create=False)
msgs = sorted((box.get_bytes(k) for k in box.keys()), key=lambda m: email.message_from_bytes(m).get('Subject', ''))
check('ann has three messages', len(msgs) == 3, len(msgs))
m = [email.message_from_bytes(x, policy=email.policy.default) for x in msgs]
lunch = next((x for x in m if 'Lunch' in str(x['Subject'])), None)
check('the subject in UTF-8', lunch is not None and str(lunch['Subject']) == 'Lunch à midi', lunch and lunch['Subject'])
if lunch is not None:
    check('the trace fields', lunch['Return-Path'] == '<bob@example.org>' and 'by localhost with ESMTP' in str(lunch['Received'])
          and 'for <ann@example.org>' in str(lunch['Received']), (lunch['Return-Path'], lunch['Received']))
    parts = list(lunch.iter_parts())
    check('the text, decoded', parts and parts[0].get_content().replace('\r\n', '\n') == text.decode(), parts and repr(parts[0].get_content()))
    att = [p for p in parts if p.get_filename() == 'numbers.bin']
    check('the attachment', att and att[0].get_content() == bytes(range(256)) * 3, len(att))
    check('a Date and a Message-ID', lunch['Date'] is not None and re.match(r'<.+@example\.org>', str(lunch['Message-ID'])), (lunch['Date'], lunch['Message-ID']))
tls_one = next((x for x in m if str(x['Subject']) == 'over TLS'), None)
check('ESMTPS over STARTTLS', tls_one is not None and 'with ESMTPS' in str(tls_one['Received']), tls_one and tls_one['Received'])
box = mailbox.Maildir(os.path.join(root, 'bob'), factory=None, create=False)
check('bob has the one for two', [email.message_from_bytes(box.get_bytes(k))['Subject'] for k in box.keys()] == ['to two'])
check('no mailbox for nobody', not os.path.exists(os.path.join(root, 'nobody')))

# into mbox files
rc, out, err = run('smtp_client', '127.0.0.1', mbox_p, 'plain', 'ann@example.org', 'bob@example.org', 'mbox one', stdin=b'From the start of a line.\n')
rc2, out, err = run('smtp_client', '127.0.0.1', mbox_p, 'plain', 'ann@example.org', 'bob@example.org', 'mbox two', stdin=b'second\n')
mb = mailbox.mbox(os.path.join(mbox_root, 'bob.mbox'))
subs = [email.message_from_bytes(mb.get_bytes(k))['Subject'] for k in mb.keys()]
check('smtp_server --mbox', rc == 0 and rc2 == 0 and subs == ['mbox one', 'mbox two'], subs)
check('mbox: the From line and the quoted line', mb.get_message(mb.keys()[0]).get_from().startswith('ann@example.org ') and b'>From the start' in mb.get_bytes(mb.keys()[0]), mb.get_bytes(mb.keys()[0])[-80:])
mb.close()

# --- mail out: imap_client and imaplib ---

def imapc(*args, p=imap_p, user='ann', pw='ann password', mode='plain'):
    return run('imap_client', '127.0.0.1', p, mode, user, pw, *args)

rc, out, err = imapc('messages')
lines = out.strip().split('\n')
check('imap_client messages', rc == 0 and len(lines) == 3 and all(re.match(r'^\d+ ', l) for l in lines), (rc, out, err))
check('imap_client messages: decoded subjects', any(l.endswith('Lunch à midi') for l in lines), lines)
uid = next((int(l.split(' ')[0]) for l in lines if 'Lunch' in l), 0)
rc, out, err = imapc('show', 'INBOX', uid)
check('imap_client show', rc == 0 and 'Subject: Lunch à midi' in out and text.decode() in out and '[attachment numbers.bin, 768 bytes]' in out, out)
rc, out, err = imapc('list', user='ann', pw='wrong')
check('a wrong password, checked by the LDAP server', rc == 1 and 'AUTHENTICATIONFAILED' in err, (rc, err))
rc, out, err = imapc('list', user='bob', pw='bob password')
check('bob logs in', rc == 0 and 'INBOX' in out, (rc, out, err))
rc, out, err = imapc('create', 'Archive')
check('imap_client create', rc == 0, (rc, out, err))
rc, out, err = imapc('flag', 'INBOX', uid, '+\\Flagged')
check('imap_client flag', rc == 0, (rc, err))
rc, out, err = imapc('move', 'INBOX', uid, 'Archive')
check('imap_client move', rc == 0, (rc, err))
rc, out, err = imapc('list')
check('imap_client list', rc == 0 and 'Archive (\\HasNoChildren \\Archive)' in out and 'INBOX' in out, out)
rc, out, err = imapc('messages', 'Archive')
check('the message in Archive, flagged', rc == 0 and '\\Flagged' in out and 'Lunch' in out, out)
rc, out, err = imapc('messages')
first = int(out.strip().split('\n')[0].split(' ')[0])
rc, out, err = imapc('delete', 'INBOX', first)
rc2, out2, err2 = imapc('messages')
check('imap_client delete', rc == 0 and len(out2.strip().split('\n')) == 1, (out2, err))
# IDLE: watch, while a message comes
w = subprocess.Popen(program('imap_client', '127.0.0.1', imap_p, 'plain', 'ann', 'ann password', 'watch', 'INBOX', 4), stdout=subprocess.PIPE)
procs.append(w)
time.sleep(1.5)
run('smtp_client', '127.0.0.1', smtp_p, 'plain', 'bob@example.org', 'ann@example.org', 'news', stdin=b'news\n')
out = w.communicate(timeout=30)[0].decode()
check('imap_client watch', out == '1 messages\nnow 2 messages\n', out)
# imaplib, over STARTTLS, at the server that reads passwords from the LDIF file
m = imaplib.IMAP4('127.0.0.1', imap2_p)
m.starttls(ssl_context=ssl.create_default_context(cafile=ca))
m.login('bob', 'bob password')
typ, data = m.select('INBOX')
typ, data = m.fetch('1', '(BODY.PEEK[HEADER.FIELDS (SUBJECT)])')
check('imaplib over STARTTLS', data[0][1].strip() == b'Subject: to two', data)
m.logout()

# --- the directory ---

rc, out, err = run('ldap_search', '127.0.0.1', ldap_p, 'dc=example,dc=org', '(mail=ann@*)', 'cn', 'mail')
check('ldap_search', rc == 0 and out == 'dn: uid=ann,ou=people,dc=example,dc=org\ncn: Ann Example\nmail: ann@example.org\nmail: postmaster@example.org\n\n', out)
rc, out, err = run('ldap_search', '127.0.0.1', ldap_p, 'ou=people,dc=example,dc=org', '(objectClass=*)', 'uid', '--one')
check('ldap_search --one', rc == 0 and out.count('dn: ') == 2, out)
rc, out, err = run('ldap_search', '127.0.0.1', ldap_p, 'dc=example,dc=org', '(uid=bob)', 'uid', '--starttls', ca,
                   '--bind', 'uid=bob,ou=people,dc=example,dc=org', 'bob password')
check('ldap_search with StartTLS and a bind', rc == 0 and 'uid: bob' in out, (rc, out, err))
rc, out, err = run('ldap_search', '127.0.0.1', ldap_p, 'dc=example,dc=org', '(uid=bob)', '--bind', 'uid=bob,ou=people,dc=example,dc=org', 'bob password')
check('ldap_search: no password without TLS', rc == 1 and err.startswith('ldap_search: 13 '), (rc, err))
rc, out, err = run('ldap_search', '127.0.0.1', ldap_p, 'dc=example,dc=org', '(uid=bob')
check('ldap_search: a filter that is not right', rc == 1 and 'filter' in err, err)
# the ldapmodify of macOS (/usr/bin) has no TLS 1.3, which StartTLS of
# ldap_server needs
apple = shutil.which('ldapmodify') and b'AppleInternal' in subprocess.run(['ldapmodify', '-VV'], capture_output=True).stderr
if shutil.which('ldapmodify') and not apple:
    env = dict(os.environ, LDAPTLS_CACERT=ca)
    p = subprocess.run(['ldapmodify', '-ZZ', '-x', '-H', f'ldap://127.0.0.1:{ldap_p}', '-D', 'cn=admin,dc=example,dc=org', '-w', 'admin pw'],
                       input=b'dn: uid=bob,ou=people,dc=example,dc=org\nchangetype: modify\nadd: mail\nmail: builder@example.org\n',
                       env=env, capture_output=True, timeout=60)
    check('ldapmodify by the administrator', p.returncode == 0, p.stderr)
    time.sleep(0.2)
    check('--save wrote the change to the file', 'mail: builder@example.org' in open(users).read())
else:
    print('examples/mail: no ldapmodify with TLS 1.3, the change of the directory left out')

for p in (ldap, smtp, mboxs, imap, imap2, smtps):
    p.terminate()
print(f'examples/mail: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
