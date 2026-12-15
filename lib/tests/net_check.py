#!/usr/bin/env python3
"""Check the addresses, networks and access lists of lib/net.al against
Python's ipaddress module.

    python3 lib/tests/net_check.py PROGRAM WORKDIR

PROGRAM is lib/tests/net_test.al built for this machine.  The script
writes lines of cases (valid and not) into WORKDIR/net_cases, runs PROGRAM
on them and compares every answer with what ipaddress says: the 16 bytes
and the text of an address (RFC 5952; an IPv4 address, also one mapped
into IPv6, as a.b.c.d), the bits and the bytes of a network, and the
answer of an access list (the first rule that holds the address decides;
an address that no rule holds is allowed only when no rule allows).
"""
import ipaddress, random, subprocess, sys

MAPPED = 0xffff << 32


def as16(addr):
    """An ipaddress address as the 16 bytes of lib/net.al: IPv4 mapped."""
    if addr.version == 4:
        return (MAPPED | int(addr)).to_bytes(16, 'big')
    return int(addr).to_bytes(16, 'big')


def text16(b):
    """The text lib/net.al writes for 16 bytes."""
    a = ipaddress.IPv6Address(b)
    if a.ipv4_mapped is not None:
        return str(a.ipv4_mapped)
    return a.compressed


def py_ip(t):
    if '%' in t or '/' in t:
        return None
    try:
        return ipaddress.ip_address(t)
    except ValueError:
        return None


def py_net(t):
    """(bits of 128, 16 bytes of the network) or None."""
    if t == 'all':
        return 0, bytes(16)
    if '%' in t:
        return None
    if '/' in t:
        a, _, p = t.partition('/')
        # lib/net.al takes one to three digits
        if not (1 <= len(p) <= 3 and p.isascii() and p.isdigit()) or '.' in p:
            return None
    try:
        n = ipaddress.ip_network(t, strict=False)
    except ValueError:
        return None
    if n.version == 4:
        return 96 + n.prefixlen, as16(n.network_address)
    return n.prefixlen, as16(n.network_address)


def rule_text(allow, bits, b):
    w = 'allow ' if allow else 'deny '
    if bits == 0:
        return w + 'all'
    a = ipaddress.IPv6Address(b)
    if a.ipv4_mapped is not None and bits >= 96:
        return w + '%s/%d' % (a.ipv4_mapped, bits - 96)
    return w + '%s/%d' % (a.compressed, bits)


def expect(line):
    kind, _, rest = line.partition(' ')
    if kind == 'ip':
        a = py_ip(rest)
        if a is None:
            return '-1'
        b = as16(a)
        return '%d %s %s' % (a.version, b.hex(), text16(b))
    if kind == 'net':
        n = py_net(rest)
        if n is None:
            return '-1'
        return '%d %s' % (n[0], n[1].hex())
    rules_text, _, addr_text = rest.rpartition(' ')
    rules = []
    for r in rules_text.split(';'):
        if len(r) < 2:
            continue
        parts = [p for p in r[1:].split(',') if p]
        if not parts:
            return '-1'
        for part in parts:
            n = py_net(part)
            if n is None:
                return '-1'
            rules.append((r[0] == '+', n[0], n[1]))
    a = py_ip(addr_text)
    if a is None:
        return '-1'
    a = int.from_bytes(as16(a), 'big')
    allowed = not any(r[0] for r in rules)
    for allow, bits, b in rules:
        mask = ((1 << bits) - 1) << (128 - bits) if bits else 0
        if a & mask == int.from_bytes(b, 'big') & mask:
            allowed = allow
            break
    return ';'.join([str(int(allowed))] + [rule_text(*r) for r in rules])


def rand_v4(rng):
    parts = [str(rng.choice([0, 1, 10, 127, 172, 192, 255, rng.randint(0, 255)])) for _ in range(4)]
    k = rng.randint(0, 19)
    if k == 0:
        parts[rng.randrange(4)] = '0' + parts[rng.randrange(4)]
    elif k == 1:
        parts[rng.randrange(4)] = str(rng.randint(256, 999))
    elif k == 2:
        parts.append(str(rng.randint(0, 255)))
    elif k == 3:
        parts.pop()
    elif k == 4:
        parts[rng.randrange(len(parts))] = ''
    return '.'.join(parts)


def rand_v6(rng):
    groups = []
    for _ in range(8):
        groups.append(rng.choice([0, 0, 0, 1, 0xffff, 0xdb8, 0x2001, rng.randint(0, 0xffff)]))
    style = rng.randint(0, 6)
    if style == 0:
        t = ':'.join('%x' % g for g in groups)
    elif style == 1:
        t = ':'.join('%04X' % g for g in groups)
    elif style == 2:
        t = ipaddress.IPv6Address(b''.join(g.to_bytes(2, 'big') for g in groups)).compressed
    elif style == 3:
        # a run of zeros as :: somewhere
        i = rng.randint(0, 7)
        j = rng.randint(i, 8)
        t = ':'.join('%x' % g for g in groups[:i]) + '::' + ':'.join('%x' % g for g in groups[j:])
    elif style == 4:
        t = '::ffff:' + rand_v4(rng)
    elif style == 5:
        t = ':'.join('%x' % g for g in groups[:6]) + ':' + rand_v4(rng)
    else:
        t = rng.choice(['::', '::1', '1::', 'fe80::1', '::0', '0::0', '1:2:3:4:5:6:7::',
                        '::2:3:4:5:6:7:8', '1:2:3:4:5:6:7:8:9', '1::2::3', ':1::', '1:::2',
                        '12345::', 'g::1', '::1%en0', '::1.2.3', '1.2.3.4::', '::ffff:1.2.3.4',
                        '::1.2.3.4', '0:0:0:0:0:ffff:7f00:1', '2001:db8:0:0:1:0:0:1',
                        '2001:0:0:1:0:0:0:1', '1:0:0:0:1:0:0:0', ':', ':::'])
    k = rng.randint(0, 9)
    if k == 0 and t:
        i = rng.randrange(len(t))
        t = t[:i] + t[i + 1:]
    elif k == 1:
        i = rng.randrange(len(t) + 1)
        t = t[:i] + rng.choice([':', '0', 'f', '.', 'x']) + t[i:]
    return t


def rand_addr(rng):
    k = rng.randint(0, 9)
    if k < 4:
        return rand_v4(rng)
    if k < 9:
        return rand_v6(rng)
    return ''.join(rng.choice('0123456789abcdefABCDEF:.') for _ in range(rng.randint(1, 16)))


def rand_net(rng):
    k = rng.randint(0, 11)
    if k == 0:
        return 'all'
    a = rand_addr(rng)
    if k < 4:
        return a
    four = ':' not in a
    if rng.randint(0, 9) == 0:
        p = rng.choice(['', '33', '129', '-1', 'a', '0008', '1.0'])
    else:
        p = str(rng.randint(0, 32 if four else 128))
    return a + '/' + p


def main():
    prog, work = sys.argv[1], sys.argv[2]
    rng = random.Random(4242)
    lines = []
    for _ in range(3000):
        lines.append('ip ' + rand_addr(rng))
    for _ in range(1500):
        lines.append('net ' + rand_net(rng))
    # access lists: rules near the address, so that they hold it often
    for _ in range(3000):
        a = rand_addr(rng)
        while rng.randint(0, 4) and py_ip(a) is None:
            a = rand_addr(rng)
        rules = []
        for _ in range(rng.randint(0, 4)):
            if py_ip(a) is not None and rng.randint(0, 1):
                ip = py_ip(a)
                bits = rng.randint(0, 32 if ip.version == 4 else 128)
                net = '%s/%d' % (ipaddress.ip_network('%s/%d' % (ip, bits), strict=False).network_address, bits)
                if rng.randint(0, 3) == 0:
                    # another address of that network
                    net = '%s/%d' % (ipaddress.ip_address(int(ip) ^ rng.randint(0, 255)), bits)
            else:
                net = rand_net(rng)
            if rng.randint(0, 5) == 0:
                net += ',' + rand_net(rng)
            rules.append(rng.choice('+-') + net)
        lines.append('acl ' + ';'.join(rules) + ' ' + a)
    # no empty text, no empty address
    lines = [l for l in lines if l.rsplit(' ', 1)[1] != '']
    path = work + '/net_cases'
    with open(path, 'w') as f:
        f.write('\n'.join(lines) + '\n')
    out = subprocess.run([prog, path], capture_output=True, timeout=120).stdout.decode()
    got = out.split('\n')[:-1]
    fails = 0
    if len(got) != len(lines):
        print('FAIL: %d answers for %d lines' % (len(got), len(lines)))
        fails += 1
    kinds = {}
    for line, g in zip(lines, got):
        e = expect(line)
        k = line.split(' ')[0] + (' valid' if e != '-1' else ' invalid')
        kinds[k] = kinds.get(k, 0) + 1
        if e != g:
            fails += 1
            if fails <= 15:
                print('FAIL: %r\n  want %r\n  got  %r' % (line, e, g))
    print('net: %d lines (%s), %d failures' % (
        len(lines), ', '.join('%s %d' % kv for kv in sorted(kinds.items())), fails))
    sys.exit(1 if fails else 0)


main()
