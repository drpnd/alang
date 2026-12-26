#!/usr/bin/env python3
"""Check lib/mailbox.al (lib/tests/mailbox_test.al) against Python's
mailbox module, which reads what the library writes and writes what it
reads: mbox files of the kinds mboxo, mboxrd and MMDF (and mboxcl2
against itself), with lines "From " in messages, CR LF, messages without
an end of line; the locks (a lock file of another program that goes
away, one that was left behind); a file written again with messages
taken out; Maildir with flags, new/ and cur/, names of other programs,
UIDs that stay and grow, folders of Maildir++, the cleaning of tmp/; MH
with numbers, folders and sequences; and the dates of asctime against
Python's time module.

    mailbox_check.py MAILBOX_TEST
"""
import mailbox, os, random, shutil, subprocess, sys, tempfile, threading, time

prog = sys.argv[1]
fails = count = 0
rnd = random.Random(5322)
h = lambda b: (b.encode() if isinstance(b, str) else b).hex() or '-'
work = tempfile.mkdtemp(prefix='mailbox-check-')


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL mailbox: {name} {more}')


def run(*steps):
    """The steps, one a line; the lines it printed."""
    r = subprocess.run([prog], input=('\n'.join(steps) + '\n').encode(), capture_output=True, timeout=120)
    if r.returncode != 0:
        print(f'mailbox_test ended with {r.returncode}: {r.stderr.decode()[:500]}')
    return r.stdout.decode().split('\n')[:-1]


def one(step):
    out = run(step)
    return out[0] if out else ''


def path(*parts):
    return os.path.join(work, *parts)


def message(n, extra=b''):
    """A message with a header, lines that start with From and >From."""
    body = (f'Hello number {n}.\n'
            f'From here on, a line that starts with From.\n'
            f'>From a quoted line, and >>From one quoted twice.\n'
            f'\n'
            f'The end {rnd.randrange(10 ** 9)}.\n').encode()
    return (f'From: ann{n}@example.org\nTo: bob@example.net\nSubject: Number {n}\n\n').encode() + body + extra


def mboxo_quote(msg):
    """The text of msg as mboxo writes it: From lines get a >."""
    lines = msg.split(b'\n')
    return b'\n'.join(b'>' + l if l.startswith(b'From ') else l for l in lines)


def mboxrd_quote(msg):
    lines = msg.split(b'\n')
    return b'\n'.join(b'>' + l if l.lstrip(b'>').startswith(b'From ') else l for l in lines)


# === Dates ===

times = [0, 1, 86399, 86400, 951782400, 951868800, 1709208000, 4102444799, 1767225600] + [rnd.randrange(0, 4 * 10 ** 9) for _ in range(40)]
out = run(*[f'asctime {t}' for t in times])
for t, got in zip(times, out):
    check(f'asctime {t}', got == time.asctime(time.gmtime(t)), f'{got!r} {time.asctime(time.gmtime(t))!r}')
out = run(*[f'parsetime {h(time.asctime(time.gmtime(t)))}' for t in times])
for t, got in zip(times, out):
    check(f'the time of asctime {t}', got == str(t), got)
for text, want in [('Jan  1 00:00:00 1970', 0), ('Sat Jan  1 00:00 2000', 946684800), ('Mon Feb 30 12:00:00', -1),
                   ('Thu Jan  1 25:00:00 1970', -1), ('nothing', -1), ('Thu Foo  1 00:00:00 1970', -1)]:
    check(f'the time of {text!r}', one(f'parsetime {h(text)}') == str(want))

# === mbox ===

msgs = [message(n) for n in range(5)]
msgs.append(b'From: c@example.org\r\nSubject: CR LF\r\n\r\nLines in CR LF.\r\nFrom the start.\r\n')
msgs.append(b'Subject: no end of line\n\nThe last line has no LF')
msgs.append(b'Subject: empty lines\n\n\n\nThree empty lines above, two below.\n\n\n')
lf = lambda m: (m.replace(b'\r\n', b'\n') + (b'' if m.endswith(b'\n') else b'\n'))

for kind, quote in (('o', mboxo_quote), ('rd', mboxrd_quote)):
    p = path(f'{kind}.mbox')
    out = run(*[f'mbox_append {p} {kind} {h(f"s{i}@example.org")} {1700000000 + i * 3600} {h(m)}' for i, m in enumerate(msgs)])
    check(f'mbox {kind}: appended', out == ['0'] * len(msgs), out)
    check(f'mbox {kind}: no lock is left', not os.path.exists(p + '.lock'))
    box = mailbox.mbox(p, create=False)
    keys = box.keys()
    check(f'mbox {kind}: Python reads {len(msgs)} messages', len(keys) == len(msgs), len(keys))
    for i, k in enumerate(keys[:len(msgs)]):
        want = quote(lf(msgs[i]))
        # Python leaves out the empty line that ends a message: the last
        # empty lines of a message that ends in them are ambiguous
        got = box.get_bytes(k)
        check(f'mbox {kind}: message {i} as Python reads it', got == want or got + b'\n' == want, f'{got[-40:]!r} {want[-40:]!r}')
        frm = box.get_message(k).get_from()
        check(f'mbox {kind}: the line From of {i}', frm == f's{i}@example.org ' + time.asctime(time.gmtime(1700000000 + i * 3600)), frm)
    box.close()
    out = one(f'mbox_read {p} {kind}').split(' ')
    check(f'mbox {kind}: the library reads {len(msgs)}', out[0] == str(len(msgs)), out[:1])
    for i in range(len(msgs)):
        sender, t, text = out[1 + 3 * i: 4 + 3 * i]
        want = lf(msgs[i]) if kind == 'rd' else mboxo_quote(lf(msgs[i]))
        check(f'mbox {kind}: message {i} read back', bytes.fromhex(text) == want, f'{bytes.fromhex(text)[-50:]!r} {want[-50:]!r}')
        check(f'mbox {kind}: sender and time of {i}', bytes.fromhex(sender) == f's{i}@example.org'.encode() and t == str(1700000000 + i * 3600))

# Python writes, the library reads
p = path('python.mbox')
box = mailbox.mbox(p)
for m in msgs[:5]:
    box.add(m)
box.add(mailbox.mboxMessage(b'Subject: with a From line\n\nbody\n'))
box.flush()
want = [box.get_bytes(k) for k in box.keys()]
froms = [box.get_message(k).get_from() for k in box.keys()]
box.close()
out = one(f'mbox_read {p} o').split(' ')
check('mbox of Python: count', out[0] == str(len(want)), out[:1])
for i, w in enumerate(want):
    got = bytes.fromhex(out[3 + 3 * i]) if out[3 + 3 * i] != '-' else b''
    check(f'mbox of Python: message {i}', got == w or got == w + b'\n', f'{got[-40:]!r} {w[-40:]!r}')
    check(f'mbox of Python: sender of {i}', bytes.fromhex(out[1 + 3 * i]).decode() == froms[i].split(' ')[0], out[1 + 3 * i])
# appended to a file of Python: Python still reads all of them
check('mbox: append to a file of Python', one(f'mbox_append {p} o {h("x@example.org")} 0 {h(msgs[1])}') == '0')
box = mailbox.mbox(p)
check('mbox: Python reads the file with the one more', len(box) == len(want) + 1 and box.get_bytes(box.keys()[-1]) == mboxo_quote(lf(msgs[1])), len(box))
box.close()

# MMDF both ways
p = path('lib.mmdf')
out = run(*[f'mbox_append {p} mmdf {h("m@example.org")} {i} {h(m)}' for i, m in enumerate(msgs)])
check('MMDF: appended', out == ['0'] * len(msgs), out)
box = mailbox.MMDF(p, create=False)
check('MMDF: Python reads them', [box.get_bytes(k) for k in box.keys()] == [lf(m) for m in msgs], len(box))
box.close()
out = one(f'mbox_read {p} mmdf').split(' ')
check('MMDF: read back', out[0] == str(len(msgs)) and all(bytes.fromhex(out[3 + 3 * i]) == lf(m) for i, m in enumerate(msgs)), out[:1])
p = path('python.mmdf')
box = mailbox.MMDF(p)
for m in msgs[:4]:
    box.add(m)
box.flush()
want = [box.get_bytes(k) for k in box.keys()]
box.close()
out = one(f'mbox_read {p} mmdf').split(' ')
check('MMDF of Python', out[0] == str(len(want)) and all(bytes.fromhex(out[3 + 3 * i]) == w for i, w in enumerate(want)), out[:2])

# mboxcl2: nothing quoted, Content-Length says where each body ends
p = path('cl.mbox')
cl_msgs = msgs[:3] + [b'Subject: a body with From lines\nContent-Length: 999\n\nFrom me to you.\n\nFrom the start of a line.\n']
out = run(*[f'mbox_append {p} cl {h("c@example.org")} 0 {h(m)}' for m in cl_msgs])
raw = open(p, 'rb').read()
check('mboxcl2: Content-Length fields', raw.count(b'Content-Length:') == len(cl_msgs) and b'>From' not in raw.replace(b'>From a quoted', b'').replace(b'>>From one', b''), raw[:200])
out = one(f'mbox_read {p} cl').split(' ')
check('mboxcl2: read back', out[0] == str(len(cl_msgs)), out[:1])
for i, m in enumerate(cl_msgs):
    got = bytes.fromhex(out[3 + 3 * i])
    want = lf(m)
    body = want[want.index(b'\n\n') + 2:]
    check(f'mboxcl2: message {i}', got.endswith(body) and b'Content-Length: %d' % len(body) in got, got[-60:])

# a file written again without some messages
p = path('o.mbox')
check('mbox_save', one(f'mbox_save {p} o 10101010') == '0')
box = mailbox.mbox(p)
check('mbox_save: Python reads the four that stay', len(box) == 4 and box.get_bytes(box.keys()[1]) == mboxo_quote(lf(msgs[2])), len(box))
box.close()
check('mbox_save: no file is left beside it', not os.path.exists(p + '.new') and not os.path.exists(p + '.lock'))

# locks: one of another program that goes away after a second, one left
# behind ten minutes ago
p = path('locked.mbox')
open(p + '.lock', 'w').write(f'{os.getpid()} {int(time.time())}\n')
threading.Timer(1.0, lambda: os.remove(p + '.lock')).start()
t0 = time.time()
r = one(f'mbox_append {p} rd {h("a@b")} 0 {h(msgs[0])}')
check('mbox: waits for the lock of another program', r == '0' and time.time() - t0 >= 0.9, f'{r} {time.time() - t0:.2f}')
open(p + '.lock', 'w').write(f'99999 {int(time.time()) - 600}\n')
r = one(f'mbox_append {p} rd {h("a@b")} 0 {h(msgs[1])}')
check('mbox: a lock left behind is taken away', r == '0' and not os.path.exists(p + '.lock'), r)
box = mailbox.mbox(p)
check('mbox: both messages are there', len(box) == 2, len(box))
box.close()
check('mbox: a file that is not there is an empty box', one(f'mbox_read {path("none.mbox")} rd') == '0')

# === Maildir ===

root = path('Maildir')
check('maildir_make', one(f'md_make {root}') == '0')
check('maildir_make again', one(f'md_make {root}') == '0')
check('maildir_make: the three directories', all(os.path.isdir(os.path.join(root, d)) for d in ('tmp', 'new', 'cur')))
check('maildir_make: 0700', (os.stat(os.path.join(root, 'cur')).st_mode & 0o777) == 0o700, oct(os.stat(os.path.join(root, 'cur')).st_mode))
mmsgs = [message(n) for n in range(4)] + [b'Subject: CR LF\r\n\r\nkept as it is\r\n']
out = run('host ' + h('mail/host:1'), *[f'md_deliver {root} {h(m)} {h(f)}' for m, f in zip(mmsgs, ['', 'S', 'RS', 'FDT', ''])])
names = out[1:]
check('maildir_deliver: five names', len(names) == 5 and all(n != '0' and ',S=' in n for n in names), out)
crlf_size = lambda m: len(m) + m.count(b'\n') - m.count(b'\r\n')
check('maildir_deliver: S= and W= in the names', all(f',S={len(m)},W={crlf_size(m)}' in n for n, m in zip(names, mmsgs)), names[:2])
check('maildir_deliver: the host as the format asks', all(n.split(',')[0].endswith('mail\\057host\\0721') for n in names), names[:1])
check('maildir_deliver: tmp/ is empty', os.listdir(os.path.join(root, 'tmp')) == [])
box = mailbox.Maildir(root, factory=None, create=False)
pk = {k.split(',S=')[0]: k for k in box.keys()}
check('Maildir: Python sees five', len(box) == 5, len(box))
for n, m, f in zip(names, mmsgs, ['', 'S', 'RS', 'DFT', '']):
    k = n
    if k not in box:
        check(f'Maildir: Python has {n}', False)
        continue
    msg = box.get_message(k)
    check(f'Maildir: bytes of {n[:20]}', box.get_bytes(k) == m)
    check(f'Maildir: flags of {n[:20]}', msg.get_flags() == f, msg.get_flags())
    check(f'Maildir: place of {n[:20]}', msg.get_subdir() == ('cur' if f else 'new'), msg.get_subdir())
box.close()
out = one(f'md_scan {root}').split(' ')
check('maildir_scan: five', out[0] == '5', out[:1])
items = [x.split('/') for x in out[1:]]
now = int(time.time())
for (nm, fl, new, size, t), n, m, f in zip(items, names, mmsgs, ['', 'S', 'RS', 'DFT', '']):
    check(f'maildir_scan: {n[:24]}', bytes.fromhex(nm).decode() == n and (bytes.fromhex(fl).decode() if fl != '-' else '') == f
          and new == ('false' if f else 'true') and size == str(len(m)) and abs(int(t) - now) < 60, (nm, fl, new, size, t))
# Python adds two, one of them read and flagged in cur/
box = mailbox.Maildir(root, factory=None)
k1 = box.add(b'Subject: from Python\n\nOne.\n')
pm = mailbox.MaildirMessage(b'Subject: from Python too\n\nTwo.\n')
pm.set_subdir('cur')
pm.set_flags('FS')
k2 = box.add(pm)
box.close()
out = one(f'md_scan {root}').split(' ')
items = {bytes.fromhex(x.split('/')[0]).decode(): x.split('/') for x in out[1:]}
check('maildir_scan: the two of Python', out[0] == '7' and k1 in items and k2 in items, out[:1])
if k2 in items:
    check('maildir_scan: the flags and size of Python\'s', bytes.fromhex(items[k2][1]) == b'FS' and items[k2][3] == str(len(b'Subject: from Python too\n\nTwo.\n')), items[k2])
# flags changed by the library: Python sees them
r = run(f'md_flags {root} {h(names[0])} {h("SRS")}', f'md_addflag {root} {h(k1)} F', f'md_delflag {root} {h(names[2])} R',
        f'md_read {root} {h(names[3])}', f'md_remove {root} {h(names[4])}', f'md_remove {root} {h("no.such")}')
check('maildir flags, read, remove', r[:3] == ['0', '0', '0'] and bytes.fromhex(r[3]) == mmsgs[3] and r[4] == '0' and r[5] == 'nothing', r)
box = mailbox.Maildir(root, factory=None)
check('Maildir: Python sees the flags', box.get_message(names[0]).get_flags() == 'RS' and box.get_message(k1).get_flags() == 'F'
      and box.get_message(names[2]).get_flags() == 'S' and names[4] not in box and len(box) == 6,
      [box.get_message(k).get_flags() for k in (names[0], k1, names[2])])
box.close()

# UIDs
out = one(f'md_sync {root}').split(' ')
validity, nxt, n = int(out[0]), int(out[1]), int(out[2])
uids = [(int(x.split('/')[0]), bytes.fromhex(x.split('/')[1]).decode()) for x in out[3:]]
check('maildir_sync: UIDs 1 to 6', n == 6 and [u for u, _ in uids] == list(range(1, 7)) and nxt == 7 and abs(validity - now) < 60, out[:3])
first = dict((nm, u) for u, nm in uids)
r = run(f'md_deliver {root} {h(message(9))} -', f'md_remove {root} {h(names[1])}')
out = one(f'md_sync {root}').split(' ')
uids2 = dict((bytes.fromhex(x.split('/')[1]).decode(), int(x.split('/')[0])) for x in out[3:])
check('maildir_sync: a new one gets 7, the others keep theirs', int(out[0]) == validity and out[1] == '8' and uids2.get(r[0]) == 7
      and all(uids2[k] == first[k] for k in uids2 if k in first) and names[1] not in uids2 and len(uids2) == 6, out[:3])
check('maildir_sync: the same again', one(f'md_sync {root}') == ' '.join(out))
lst = open(os.path.join(root, 'alang-uidlist')).read().split('\n')
check('maildir_sync: the list file', lst[0] == f'V{validity} N8' and len(lst) == 8, lst[:2])
# two programs that sync at once
procs = [subprocess.Popen([prog], stdin=subprocess.PIPE, stdout=subprocess.PIPE) for _ in range(4)]
for i, p in enumerate(procs):
    p.stdin.write((f'md_deliver {root} {h(message(20 + i))} -\nmd_sync {root}\n' * 5).encode())
    p.stdin.close()
for p in procs:
    p.wait(timeout=60)
out = one(f'md_sync {root}').split(' ')
us = [int(x.split('/')[0]) for x in out[3:]]
check('maildir_sync: four programs at once', out[2] == '26' and us == sorted(set(us)) and max(us) == int(out[1]) - 1 == 27, out[:3])

# folders
r = run(f'md_mkfolder {root} {h("Sent")}', f'md_mkfolder {root} {h("Lists/alang")}', f'md_folder {root} {h("INBOX")}',
        f'md_folder {root} {h("Lists/alang")}')
check('maildir folders made', r[:2] == ['0', '0'] and r[2] == root and r[3] == os.path.join(root, '.Lists.alang'), r)
check('maildir folders: maildirfolder', os.path.exists(os.path.join(root, '.Sent', 'maildirfolder')))
box = mailbox.Maildir(root, factory=None)
check('Maildir: Python sees the folders', sorted(box.list_folders()) == ['Lists.alang', 'Sent'], box.list_folders())
box.add_folder('Drafts')
box.get_folder('Sent').add(b'Subject: sent\n\nby Python\n')
box.close()
out = one(f'md_folders {root}').split(' ')
check('maildir_folders', [bytes.fromhex(x).decode() for x in out[1:]] == ['Drafts', 'Lists.alang', 'Sent'], out)
sent = os.path.join(root, '.Sent')
check('maildir_copy into a folder', one(f'md_copy {root} {h(names[0])} {sent}') == '1')
box = mailbox.Maildir(sent, factory=None)
got = sorted(box.get_bytes(k) for k in box.keys())
check('maildir_copy: Python reads it, flags and all', len(got) == 2 and mmsgs[0] in got and any(box.get_message(k).get_flags() == 'RS' for k in box.keys()), len(got))
box.close()
# Lists is no folder of its own (only Lists.alang is): its rename fails
r = run(f'md_mvfolder {root} {h("Lists")} {h("Groups")}', f'md_mvfolder {root} {h("Lists.alang")} {h("Groups.alang")}', f'md_folders {root}')
check('maildir_rename_folder', r[0] == '-2' and r[1] == '0' and [bytes.fromhex(x).decode() for x in r[2].split(' ')[1:]] == ['Drafts', 'Groups.alang', 'Sent'], r)
r = run(f'md_mkfolder {root} {h("Box")}', f'md_mkfolder {root} {h("Box.inner")}', f'md_mvfolder {root} {h("Box")} {h("Case")}', f'md_folders {root}')
check('maildir_rename_folder with a folder in it', r[2] == '0' and [bytes.fromhex(x).decode() for x in r[3].split(' ')[1:]] == ['Case', 'Case.inner', 'Drafts', 'Groups.alang', 'Sent'], r)
r = run(f'md_rmfolder {root} {h("Sent")}', f'md_rmfolder {root} {h("INBOX")}', f'md_folders {root}')
check('maildir_remove_folder', r[0] == '0' and r[1] != '0' and 'Sent' not in [bytes.fromhex(x).decode() for x in r[2].split(' ')[1:]], r)
# tmp/: what is older than 36 hours goes
old = os.path.join(root, 'tmp', f'{int(time.time()) - 200000}.M1P1Q1.host')
young = os.path.join(root, 'tmp', f'{int(time.time()) - 100}.M1P1Q2.host')
open(old, 'w').write('x')
open(young, 'w').write('y')
check('maildir_clean', one(f'md_clean {root}') == '1' and not os.path.exists(old) and os.path.exists(young))
check('maildir_scan of no Maildir', one(f'md_scan {path("none")}') == 'none')

# === MH ===

mh = path('Mail', 'inbox')
r = run(*[f'mh_add {mh} {h(m)}' for m in msgs[:4]], f'mh_list {mh}')
check('mh_add: 1 to 4', r == ['1', '2', '3', '4', '4 1 2 3 4'], r)
box = mailbox.MH(mh, factory=None, create=False)
check('MH: Python reads them', sorted(box.keys()) == [1, 2, 3, 4] and all(box.get_bytes(k) == msgs[k - 1] for k in box.keys()))
box.add(b'Subject: from Python\n\nhi\n')
box.add_folder('archive')
box.set_sequences({'unseen': [2, 3, 5], 'flagged': [1]})
box.close()
r = run(f'mh_list {mh}', f'mh_read {mh} 5', f'mh_seq {mh} unseen', f'mh_seq {mh} flagged', f'mh_seq {mh} none', f'mh_folders {mh}')
check('MH of Python: numbers, bytes, sequences, folders', r[0] == '5 1 2 3 4 5' and bytes.fromhex(r[1]) == b'Subject: from Python\n\nhi\n'
      and r[2] == '3 2 3 5' and r[3] == '1 1' and r[4] == '0' and r[5] == '1 ' + h('archive'), r)
r = run(f'mh_seqadd {mh} unseen 4', f'mh_seqadd {mh} replied 1', f'mh_seqdel {mh} unseen 3', f'mh_remove {mh} 2', f'mh_add {mh} {h(msgs[0])}')
check('MH: sequences changed', r == ['0', '0', '0', '0', '6'], r)
box = mailbox.MH(mh, factory=None)
seqs = box.get_sequences()
check('MH: Python reads the sequences', seqs == {'unseen': [4, 5], 'flagged': [1], 'replied': [1]}, seqs)
check('MH: Python sees 2 gone and 6 there', sorted(box.keys()) == [1, 3, 4, 5, 6] and box.get_bytes(6) == msgs[0], box.keys())
box.close()
check('MH: no lock is left', not os.path.exists(os.path.join(mh, '.mh_sequences.lock')))
text = open(os.path.join(mh, '.mh_sequences')).read()
check('MH: ranges in the file', 'unseen: 4-5' in text, text)

shutil.rmtree(work)
print(f'mailbox: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
