#!/usr/bin/env python3
"""Check lib/udp.al (lib/tests/udp_test.al) against Python's sockets: its
echo with datagrams of several senders, an empty one and a large one, over
IPv4 and IPv6, and its sender against a server in Python, also through a
socket with a fixed other end.

    udp_check.py UDP_TEST PORT        (PORT and the one above it)
"""
import socket, subprocess, sys, threading

prog, port = sys.argv[1], int(sys.argv[2])
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL udp: {name} {more}')


def has_ipv6():
    try:
        s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        s.bind(('::1', 0))
        s.close()
        return True
    except OSError:
        return False


for family, addr in ((socket.AF_INET, '127.0.0.1'), (socket.AF_INET6, '::1')):
    if family == socket.AF_INET6 and not has_ipv6():
        print('udp: no IPv6 here, its checks left out')
        continue
    # the echo of lib/udp.al
    datagrams = [b'hello', b'', b'x' * 1400, b'\x00\xff binary \n']
    p = subprocess.Popen([prog, 'echo', addr, str(port), str(len(datagrams) + 1)], stdout=subprocess.PIPE)
    check(f'{addr}: the echo starts', p.stdout.readline().strip() == b'ready')
    a = socket.socket(family, socket.SOCK_DGRAM)
    b = socket.socket(family, socket.SOCK_DGRAM)
    for s in (a, b):
        s.bind((addr, 0))
        s.settimeout(5)
    for d in datagrams:
        a.sendto(d, (addr, port))
        try:
            got, frm = a.recvfrom(4096)
        except socket.timeout:
            got, frm = b'(nothing)', None
        want = f'{addr} {a.getsockname()[1]} '.encode() + d
        check(f'{addr}: a datagram of {len(d)} bytes comes back with its sender', got == want and frm[1] == port, got[:60])
    b.sendto(b'second sender', (addr, port))
    got, frm = b.recvfrom(4096)
    check(f'{addr}: a second sender', got == f'{addr} {b.getsockname()[1]} second sender'.encode(), got)
    check(f'{addr}: the echo ends', p.wait(timeout=10) == 0)
    a.close()
    b.close()

    # the sender of lib/udp.al against a server in Python
    srv = socket.socket(family, socket.SOCK_DGRAM)
    srv.bind((addr, port + 1))
    srv.settimeout(5)

    def answer():
        for _ in range(2):
            try:
                d, frm = srv.recvfrom(4096)
            except socket.timeout:
                return
            srv.sendto(d.upper() + b'!', frm)
    t = threading.Thread(target=answer)
    t.start()
    for extra in ([], ['connect']):
        r = subprocess.run([prog, 'send', addr, str(port + 1), 'to python'] + extra, capture_output=True, timeout=20)
        check(f'{addr}: send and the answer {extra}', r.returncode == 0 and r.stdout == f'10 {port + 1} {addr}\nTO PYTHON!'.encode(), r.stdout)
    t.join()
    srv.close()

if fails:
    print(f'udp: {fails} of {count} checks failed')
    sys.exit(1)
print(f'udp: {count} checks passed')
