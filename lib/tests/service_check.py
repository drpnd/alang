#!/usr/bin/env python3
"""Check what a program that runs as a service needs of its system
(lib/tests/service_test.al): SIGTERM, SIGINT and SIGHUP as bytes on a
socket after proc_signals (lib/proc.al), sent by Python to a program that
goes on, and a program that it starts which stops on SIGTERM again;
net_wait_any of lib/net.al on socket pairs; os_mode and os_fmode of
lib/os.al against os.stat, for files of every mode, a folder, a link and
a path that is not there.

    service_check.py SERVICE_TEST"""
import os, signal, stat, subprocess, sys, tempfile, time
import atexit, shutil

prog = sys.argv[1]
fails = count = 0
work = tempfile.mkdtemp()
atexit.register(shutil.rmtree, work, ignore_errors=True)


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL service: {name} {more}')


# signals as bytes on a socket
p = subprocess.Popen([prog, 'signals', '4'], stdout=subprocess.PIPE, text=True)
try:
    first = p.stdout.readline().split()
    check('proc_signals: ready', first[:1] == ['ready'] and first[1:] == [str(p.pid)], first)
    got = []
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        os.kill(p.pid, sig)
        got.append(p.stdout.readline().strip())
    check('SIGTERM, SIGINT, SIGHUP and SIGTERM again as bytes', got == ['signal 15', 'signal 2', 'signal 1', 'signal 15'], got)
    rest = [p.stdout.readline().strip() for _ in range(3)]
    check('a second call is refused', rest[0] == 'again -16', rest)
    check('a program it starts stops on SIGTERM', rest[1] == 'child 271 -', rest)
    check('the program went on and ended well', rest[2] == 'done' and p.wait(timeout=30) == 0, (rest, p.returncode))
finally:
    if p.poll() is None:
        p.kill()
        p.wait()

# a wait for several sockets
p = subprocess.Popen([prog, 'waits'], stdout=subprocess.PIPE, text=True)
out = p.communicate(timeout=30)[0]
res = dict(l.split(' ') for l in out.strip().split('\n') if ' ' in l)
for name, want in [('none', '-1'), ('waited_enough', '1'), ('second', '1'), ('first_of_two', '1'), ('minus_one_passed_over', '1'),
                   ('empty', '-1'), ('ended', '0'), ('write', '0'), ('no_sockets', '-1')]:
    check(f'net_wait_any: {name}', res.get(name) == want, (res.get(name), want))

# the modes of files
paths = []
for mode in (0o600, 0o644, 0o755, 0o640, 0o400, 0o777, 0o000):
    f = os.path.join(work, f'f{mode:o}')
    with open(f, 'w') as h:
        h.write('x')
    os.chmod(f, mode)
    paths.append(f)
d = os.path.join(work, 'dir')
os.mkdir(d, 0o750)
os.chmod(d, 0o750)
paths.append(d)
ln = os.path.join(work, 'link')
os.symlink(paths[0], ln)
paths.append(ln)
paths.append(os.path.join(work, 'none'))
r = subprocess.run([prog, 'mode'] + paths, capture_output=True, text=True, timeout=30)
lines = r.stdout.strip().split('\n')
check('os_mode: an answer for each path', r.returncode == 0 and len(lines) == len(paths), (r.returncode, lines))
for path, line in zip(paths, lines):
    m, fm = line.split(' ')
    if os.path.exists(path):
        want = stat.S_IMODE(os.stat(path).st_mode) & 0o777
        check(f'os_mode {os.path.basename(path)}', int(m) == want, (m, oct(want)))
        if os.access(path, os.R_OK):
            check(f'os_fmode {os.path.basename(path)}', int(fm) == want, (fm, oct(want)))
    else:
        check('os_mode of a path that is not there', m == '-2' and fm == '-2', line)

if fails:
    print(f'{fails} of {count} checks of the service functions failed')
    sys.exit(1)
print(f'service: {count} checks passed')
