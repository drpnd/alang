#!/usr/bin/env python3
"""Check lib/overlay.al with lib/tests/overlay_test.al: two nodes of an
overlay network that show each other who they are over a connection of
lib/secure.al (dfvm-n2), and every way in which that fails: an expired
certificate, another network, another root, a node on the deny list, a
hello of the wrong side, a changed signature, the hello of another
connection; the policy, the local policy and the defaults; the map.  The
certificates and documents come from lib/tests/cert_test.al.

    overlay_check.py OVERLAY_TEST CERT_TEST PORT

WORK=DIR puts the folders of the nodes there, and KEEP=1 keeps them."""
import os, shutil, subprocess, sys, tempfile, time

prog, cert_prog, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
fails = count = 0
T0 = 1798000000
DAY = 86400
NOW = T0 + 3600
work = os.environ.get('WORK') or tempfile.mkdtemp()


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL overlay: {name} {more}')


saved = [b'dfvm-k1\n' + os.urandom(64) for _ in range(8)]
made = 0


def certs(lines, loads=False):
    """What cert_test answers, with the keys loaded first."""
    pre = [f'load {k.hex()}' for k in saved]
    p = subprocess.run([cert_prog], input='\n'.join(pre + lines) + '\n', capture_output=True, text=True)
    return p.stdout.split('\n')[(0 if loads else len(pre)):-1]


ROOT, CTRL, A, B, C, ROOT2, CTRL2, D = range(8)
keys = certs([], True)
ids = [k.split()[1] for k in keys]
ALL = 'hub,worker,relay,admin,ca,control'


def issue(kind, signer, subject, name, roles, groups='-', frm=T0, until=T0 + DAY, life=0, may_roles='-', may_groups='-', network='lab'):
    return f'issue {kind} {signer} {subject} {network} {name} {roles} {groups} {frm} {until} {life} {may_roles} {may_groups}'


reqs = [
    issue('root', ROOT, ROOT, 'root', 'ca,control', '-', T0 - DAY, T0 + 3650 * DAY, 400 * DAY, ALL, '*'),
    issue('issuer', ROOT, CTRL, 'control', 'ca,control', '-', T0 - DAY, T0 + 365 * DAY, 2 * DAY, 'hub,worker,relay,admin', '*'),
    issue('node', CTRL, A, 'laptop', 'hub', 'lab'),
    issue('node', CTRL, B, 'gpu1', 'worker', 'gpu,lab'),
    issue('node', CTRL, C, 'gpu2', 'worker', 'gpu', T0 - DAY + 10, T0 - DAY + 1000),
    issue('root', ROOT2, ROOT2, 'root', 'ca,control', '-', T0 - DAY, T0 + 3650 * DAY, 400 * DAY, ALL, '*'),
    issue('issuer', ROOT2, CTRL2, 'control', 'ca,control', '-', T0 - DAY, T0 + 365 * DAY, 2 * DAY, 'hub,worker', '*'),
    issue('node', CTRL2, D, 'laptop', 'hub', 'lab'),
    issue('root', ROOT, ROOT, 'root', 'ca,control', '-', T0 - DAY, T0 + 3650 * DAY, 400 * DAY, ALL, '*', network='lab2'),
    issue('issuer', ROOT, CTRL, 'control', 'ca,control', '-', T0 - DAY, T0 + 365 * DAY, 2 * DAY, 'hub,worker', '*', network='lab2'),
    issue('node', CTRL, D, 'laptop', 'hub', 'lab', network='lab2'),
    issue('node', CTRL, C, 'gpu2', 'worker', 'gpu', T0, T0 + DAY),
]
out = certs(reqs)
check('the certificates', len(out) == len(reqs) and not any(o.startswith('no') for o in out), [o[:60] for o in out])
(root, ctrl, ca, cb, cc_old, root2, ctrl2, cd, root_l2, ctrl_l2, cd_l2, cc) = [bytes.fromhex(o) for o in out]


def doc(kind, seq, text, signer=CTRL, network='lab', expires=T0 + DAY):
    o = certs([f'doc {kind} {network} {seq} {T0} {expires} {text.encode().hex() or "-"} {signer}'])
    return bytes.fromhex(o[0])


def node(name, key, cert, issuer=ctrl, rt=root, rid=ids[ROOT], network='lab', docs={}, local='', now=NOW):
    global made
    made += 1
    d = os.path.join(work, f'{made:02d}-{name}')
    os.makedirs(d)
    files = {'node.key': saved[key], 'node.crt': cert, 'issuer.crt': issuer, 'root.crt': rt,
             'root.id': rid.encode(), 'network': network.encode(), 'now': str(now).encode()}
    for k, v in docs.items():
        files[k] = v
    if local:
        files['local'] = local.encode()
    for k, v in files.items():
        open(os.path.join(d, k), 'wb').write(v)
    return d


def pair(server, client, how_s='', how_c=''):
    """Both sides of one connection: what each printed."""
    s = subprocess.Popen([prog, 'listen', str(port), server] + ([how_s] if how_s else []), stdout=subprocess.PIPE, text=True)
    before = []
    while True:
        line = s.stdout.readline()
        if line.strip() == 'listening':
            break
        if not line:
            s.wait()
            return before, []
        before.append(line.strip())
    c = subprocess.run([prog, 'connect', str(port), client] + ([how_c] if how_c else []), capture_output=True, text=True, timeout=30)
    try:
        s.wait(timeout=5)
    except subprocess.TimeoutExpired:
        # the other side did not connect
        s.kill()
    rest = s.stdout.read()
    return before + rest.split('\n')[:-1], c.stdout.split('\n')[:-1]


gpu1 = node('gpu1', B, cb)
laptop = node('laptop', A, ca)
srv, cli = pair(gpu1, laptop)
check('the worker sees the hub', srv[:1] == ['peer laptop hub [lab] 0'], srv)
check('the hub sees the worker', cli[:1] == ['peer gpu1 worker [gpu,lab] 0'], cli)
check('the defaults let a hub run, standby, status', srv[1:] == ['run 1', 'standby 1', 'status 1', 'link 0'], srv)
check('the defaults let a worker do nothing', cli[1:] == ['run 0', 'standby 0', 'status 0', 'link 0'], cli)

cases = [
    ('an expired certificate', node('gpu1', B, cb), node('gpu2', C, cc_old, now=T0 - DAY + 100), 'refused a certificate that has expired', 'refused a certificate that is not valid yet'),
    ('another root of the same network', node('gpu1', B, cb), node('d', D, cd, ctrl2, root2, ids[ROOT2]), 'refused another key signed it', 'refused another key signed it'),
    ('another network', node('gpu1', B, cb), node('d', D, cd_l2, ctrl_l2, root_l2, ids[ROOT], 'lab2'), 'refused the connection ended', 'refused the connection ended'),
]
for name, s_dir, c_dir, want_s, want_c in cases:
    srv, cli = pair(s_dir, c_dir)
    check(f'{name}: the side that listens', srv[:1] == [want_s], srv)
    check(f'{name}: the side that connects', cli[:1] == [want_c], cli)

# mischief of the side that connects
for how, want in [('side', 'refused a hello of the wrong side'), ('sig', 'refused the hello is not signed by the key of its certificate'),
                  ('replay', 'refused the hello is not signed by the key of its certificate')]:
    srv, cli = pair(node('gpu1', B, cb), node('laptop', A, ca), '', how)
    check(f'mischief {how}', srv[:1] == [want], srv)
# and of the side that listens
srv, cli = pair(node('gpu1', B, cb), node('laptop', A, ca), 'side', '')
check('mischief side, of the side that listens', cli[:1] == ['refused a hello of the wrong side'], cli)

# a root that is not the one the node trusts
srv, cli = pair(node('gpu1', B, cb, rid=ids[ROOT2]), node('laptop', A, ca))
check('its own root is not trusted', srv[:1] == ['refused own the root is not the one this node trusts'], srv)

# the deny list
deny = doc(3, 5, f'key {ids[A]} {T0 + DAY}\n')
srv, cli = pair(node('gpu1', B, cb, docs={'deny.doc': deny}), node('laptop', A, ca))
check('a node on the deny list', srv[:1] == ['refused a node on the deny list'], srv)
srv, cli = pair(node('gpu1', B, cb), node('laptop', A, ca, docs={'deny.doc': deny}))
check('the number of the deny list in the hello', srv[:1] == ['peer laptop hub [lab] 5'], srv)
deny_other = doc(3, 6, f'key {ids[A]} {T0 + DAY}\n', signer=A)
srv, cli = pair(node('gpu1', B, cb, docs={'deny.doc': deny_other}), node('laptop', A, ca))
check('a deny list of another key is not taken', srv[:2] == ['doc another key signed the document', 'peer laptop hub [lab] 0'], srv)

# the policy of the network and the local one
pol = doc(1, 1, 'run from role:hub group:lab on group:gpu\nstatus from any  # every member\nstandby from name:nobody\n')
srv, cli = pair(node('gpu1', B, cb, docs={'policy.doc': pol}), node('laptop', A, ca, docs={'policy.doc': pol}))
check('the policy of the network', srv[1:] == ['run 1', 'standby 0', 'status 1', 'link 0'], srv)
check('the policy: on group:gpu', cli[1:] == ['run 0', 'standby 0', 'status 1', 'link 0'], cli)
srv, cli = pair(node('gpu1', B, cb, docs={'policy.doc': pol}, local='run from name:someone\n'), node('laptop', A, ca))
check('a local policy narrows', srv[1:] == ['run 0', 'standby 0', 'status 1', 'link 0'], srv)
srv, cli = pair(node('gpu1', B, cb, local='standby from role:worker\nlink from any\n'), node('laptop', A, ca))
check('a local policy does not widen', srv[1:] == ['run 1', 'standby 0', 'status 1', 'link 0'], srv)

# the map: a newer certificate of the same key
mp = doc(2, 3, f'node gpu2 {ids[C]} {"0" * 32} {T0 + 2 * DAY} worker gpu 127.0.0.1:3386\nnode laptop {ids[A]} {"0" * 32} {T0 + 2 * DAY} hub lab -\n')
d = node('gpu1', B, cb, docs={'map.doc': mp})
r = subprocess.run([prog, 'still', d, cc.hex(), str(T0 + DAY + 10)], capture_output=True, text=True).stdout.split()
check('a certificate that the map renews', r == ['1', str(T0 + 2 * DAY)], r)
r = subprocess.run([prog, 'still', d, cc.hex(), str(T0 + 2 * DAY)], capture_output=True, text=True).stdout.split()
check('and not after the map\'s end', r == ['0'], r)
r = subprocess.run([prog, 'still', d, cc.hex(), str(T0 + 100)], capture_output=True, text=True).stdout.split()
check('a certificate that holds', r == ['1', str(T0 + DAY)], r)
mp2 = doc(2, 4, f'node gpu2 {ids[C]} {"0" * 32} {T0 + 2 * DAY} worker,hub gpu -\n')
d = node('gpu1', B, cb, docs={'map.doc': mp2})
r = subprocess.run([prog, 'still', d, cc.hex(), str(T0 + DAY + 10)], capture_output=True, text=True).stdout.split()
check('not with other roles', r == ['0'], r)
mp3 = doc(2, 4, f'node gpu2 {ids[B]} {"0" * 32} {T0 + 2 * DAY} worker gpu -\n')
d = node('gpu1', B, cb, docs={'map.doc': mp3})
r = subprocess.run([prog, 'still', d, cc.hex(), str(T0 + DAY + 10)], capture_output=True, text=True).stdout.split()
check('not for another key', r == ['0'], r)

if not os.environ.get('KEEP'):
    shutil.rmtree(work, ignore_errors=True)
if fails:
    print(f'{fails} of {count} checks of lib/overlay.al failed')
    sys.exit(1)
print(f'overlay: {count} checks passed')
