#!/usr/bin/env python3
"""Poptrie and Palmtrie of examples/trie against a second implementation.

    trie_check.py POPTRIE_DEMO PALMTRIE_DEMO [SEED]

Makes a random routing table (IPv4 and IPv6) with addresses to look up,
and a random list of rules of a packet filter with packets, gives them
to the two demo programs as files, and compares every line that they
print with what this file finds in the plainest way: for an address the
longest prefix of the table that it starts with, for a packet the first
rule of the list that matches.  It shares no code with the alang, only
the forms of the files (poptrie_demo.al, palmtrie_demo.al).
"""

import ipaddress
import os
import random
import subprocess
import sys
import tempfile

FAIL = 0


def check(ok, what):
    global FAIL
    if ok:
        print("PASS: " + what)
    else:
        print("FAIL: " + what)
        FAIL += 1


def run(program, table, lines):
    """The lines that PROGRAM TABLE - prints for the lines on its input."""
    p = subprocess.run([program, table, "-"], input="".join(x + "\n" for x in lines),
                       capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout.splitlines(), p.stderr


# --- Routes ---

def routes(rng, bits, count):
    """count routes of addresses of `bits` bits as {(length, prefix): hop},
    many of them inside each other."""
    table = {}
    # a few places where the routes are dense
    homes = [rng.getrandbits(bits) for _ in range(12)]
    while len(table) < count:
        kind = rng.random()
        if kind < 0.001:
            length = rng.randint(3, 7)
        elif kind < 0.8:
            length = rng.randint(8, min(bits, 48) if bits > 32 else 24)
        else:
            length = rng.randint(8, bits)
        a = rng.choice(homes)
        # the same start as a home for some bits, then anything
        keep = rng.randint(0, bits)
        a = (a >> (bits - keep) << (bits - keep)) | rng.getrandbits(bits - keep) if keep < bits else a
        prefix = a >> (bits - length) if length else 0
        table[(length, prefix)] = rng.randint(1, 65535)     # the later one of two stays
    return table


def addresses(rng, bits, table, count):
    out = []
    keys = list(table)
    full = (1 << bits) - 1
    for i in range(count):
        kind = i % 4
        if kind == 0:
            out.append(rng.getrandbits(bits))
            continue
        length, prefix = rng.choice(keys)
        first = prefix << (bits - length)
        last = first | ((1 << (bits - length)) - 1)
        if kind == 1:
            out.append(rng.randint(first, last))
        elif kind == 2:
            out.append(rng.choice([first, last]))
        else:
            out.append(rng.choice([(first - 1) & full, (last + 1) & full]))
    return out


def longest(table, bits, a):
    for length in range(bits, -1, -1):
        hop = table.get((length, a >> (bits - length) if length else 0))
        if hop is not None:
            return hop
    return 0


def text_of(bits, a):
    if bits == 32:
        return str(ipaddress.IPv4Address(a))
    return str(ipaddress.IPv6Address(a))


def poptrie(program, rng, work):
    t4 = routes(rng, 32, 4000)
    t6 = routes(rng, 128, 3000)
    t6[(0, 0)] = 65535          # IPv6 has a route for everything
    path = os.path.join(work, "routes.txt")
    lines = ["# made by trie_check.py"]
    for bits, table in ((32, t4), (128, t6)):
        for (length, prefix), hop in table.items():
            lines.append("%s/%d %d" % (text_of(bits, prefix << (bits - length)), length, hop))
    rng.shuffle(lines)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    asked = [(32, a) for a in addresses(rng, 32, t4, 6000)] + [(128, a) for a in addresses(rng, 128, t6, 6000)]
    rng.shuffle(asked)
    status, out, err = run(program, path, [text_of(bits, a) for bits, a in asked])
    check(status == 0 and len(out) == len(asked), "poptrie_demo answers %d addresses of %d routes" % (len(asked), len(t4) + len(t6)))
    wrong = [0, 0]
    for (bits, a), line in zip(asked, out):
        want = "%s %d" % (text_of(bits, a), longest(t4 if bits == 32 else t6, bits, a))
        if line != want:
            if sum(wrong) < 5:
                print("  wanted '%s', got '%s'" % (want, line))
            wrong[bits == 128] += 1
    check(wrong[0] == 0, "IPv4: every next hop is that of the longest prefix")
    check(wrong[1] == 0, "IPv6: every next hop is that of the longest prefix")
    hops = sum(1 for (bits, a) in asked if bits == 32 and longest(t4, 32, a) != 0)
    check(0 < hops < len(asked) // 2, "IPv4: some addresses have a route and some have none (%d of %d)" % (hops, len(asked) // 2))

    # what is no route and what is no address
    bad = os.path.join(work, "bad.txt")
    with open(bad, "w") as f:
        f.write("10.0.0.0/8 1\n10.0.0.0/33 2\n")
    status, out, err = run(program, bad, ["10.0.0.1"])
    check(status == 2 and "line 2 is no route" in err, "a line that is no route is refused with its number")
    status, out, err = run(program, path, ["10.0.0.256", "2001:db8::1::2", "10.0.0.1"])
    check(status == 1 and len(out) == 3 and out[0].endswith("is no address") and out[1].endswith("is no address")
          and not out[2].endswith("is no address"), "a word that is no address is said to be none")


# --- Rules ---

PROTOCOLS = {"tcp": 6, "udp": 17, "icmp": 1}
FLAGS = {"syn": 0x02, "rst": 0x04, "ack": 0x10}


def net(rng, homes):
    """(text, address, length) of a source or a destination."""
    kind = rng.random()
    if kind < 0.3:
        return "any", 0, 0
    a = rng.choice(homes)
    if kind < 0.4:
        a = (a & 0xffffff00) | rng.getrandbits(8)
        return text_of(32, a), a, 32
    length = rng.randint(4, 32)
    a = a >> (32 - length) << (32 - length)
    return "%s/%d" % (text_of(32, a), length), a, length


def ports(rng):
    kind = rng.random()
    if kind < 0.45:
        return "any", 0, 65535
    if kind < 0.7:
        p = rng.choice([22, 53, 80, 443, rng.randint(0, 65535)])
        return str(p), p, p
    a = rng.choice([0, 1, 80, 1024, rng.randint(0, 65535)])
    b = rng.choice([65535, 1023, 443, rng.randint(0, 65535)])
    a, b = min(a, b), max(a, b)
    return "%d-%d" % (a, b), a, b


def rules(rng, count, homes):
    out = []
    for i in range(count):
        kind = rng.random()
        if kind < 0.5:
            proto_text = "tcp"
        elif kind < 0.7:
            proto_text = "udp"
        elif kind < 0.8:
            proto_text = "icmp"
        elif kind < 0.9:
            proto_text = "any"
        else:
            proto_text = str(rng.choice([47, 50, 6, 0, 255]))
        proto = PROTOCOLS.get(proto_text, -1 if proto_text == "any" else int(proto_text) if proto_text.isdigit() else None)
        src = net(rng, homes)
        sp = ports(rng) if proto_text in ("tcp", "udp", "any") else ("any", 0, 65535)
        dst = net(rng, homes)
        dp = ports(rng) if proto_text in ("tcp", "udp", "any") else ("any", 0, 65535)
        flag = rng.choice(list(FLAGS)) if proto_text == "tcp" and rng.random() < 0.25 else ""
        action = rng.choice(["permit", "deny", "log"])
        text = " ".join(x for x in (action, proto_text, src[0], sp[0], dst[0], dp[0], flag) if x)
        out.append((text, action, proto, src, sp, dst, dp, FLAGS.get(flag, 0)))
    return out


def matches(rule, packet):
    text, action, proto, src, sp, dst, dp, flag = rule
    p, s, sport, d, dport, flags = packet
    if proto != -1 and proto != p:
        return False
    if src[2] and (s >> (32 - src[2])) != (src[1] >> (32 - src[2])):
        return False
    if dst[2] and (d >> (32 - dst[2])) != (dst[1] >> (32 - dst[2])):
        return False
    if not (sp[1] <= sport <= sp[2] and dp[1] <= dport <= dp[2]):
        return False
    return flag == 0 or (flags & flag) != 0


def packets(rng, count, table, homes):
    out = []
    for i in range(count):
        if i % 5 == 0:
            packet = [rng.choice([1, 6, 17, 47]), rng.getrandbits(32), rng.randint(0, 65535),
                      rng.getrandbits(32), rng.randint(0, 65535), rng.choice([0, 2, 16, 18, 4, 20])]
        else:
            # one that a rule matches, but for a field now and then
            text, action, proto, src, sp, dst, dp, flag = rng.choice(table)
            s = src[1] | rng.getrandbits(32 - src[2]) if src[2] < 32 else src[1]
            d = dst[1] | rng.getrandbits(32 - dst[2]) if dst[2] < 32 else dst[1]
            packet = [rng.choice([1, 6, 17, 47]) if proto == -1 else proto, s, rng.randint(sp[1], sp[2]),
                      d, rng.randint(dp[1], dp[2]), flag | rng.choice([0, 0, 2, 16])]
            change = rng.random()
            if change < 0.1:
                packet[1] ^= 1 << rng.randint(0, 31)
            elif change < 0.2:
                packet[3] ^= 1 << rng.randint(0, 31)
            elif change < 0.3:
                packet[rng.choice([2, 4])] = rng.randint(0, 65535)
            elif change < 0.35:
                packet[5] = 0
        out.append(tuple(packet))
    return out


def packet_text(rng, packet):
    p, s, sport, d, dport, flags = packet
    proto = {6: "tcp", 17: "udp", 1: "icmp"}.get(p, str(p))
    if rng.random() < 0.1:
        proto = str(p)
    words = [proto, text_of(32, s), str(sport), text_of(32, d), str(dport)]
    names = [name for name, bit in FLAGS.items() if flags & bit]
    if names:
        rng.shuffle(names)
        words.append("+".join(names))
    return rng.choice([",", " "]).join(words)


def palmtrie(program, rng, work, count, catch_all):
    homes = [rng.getrandbits(32) for _ in range(6)]
    table = rules(rng, count, homes)
    if catch_all:
        table.append(("deny any any any any any", "deny", -1, ("any", 0, 0), ("any", 0, 65535), ("any", 0, 0), ("any", 0, 65535), 0))
    path = os.path.join(work, "rules%d.txt" % count)
    with open(path, "w") as f:
        f.write("# made by trie_check.py\n\n" + "\n".join(r[0] for r in table) + "\n")
    asked = packets(rng, 6000, table, homes)
    lines = [packet_text(rng, p) for p in asked]
    status, out, err = run(program, path, lines)
    check(status == 0 and len(out) == len(asked), "palmtrie_demo answers %d packets of %d rules, and its three tables agree" % (len(asked), len(table)))
    wrong = 0
    none = 0
    for packet, line, got in zip(asked, lines, out):
        want = line + ": no rule"
        for i, rule in enumerate(table):
            if matches(rule, packet):
                want = "%s: rule %d %s" % (line, i + 1, rule[1])
                break
        else:
            none += 1
        if got != want:
            if wrong < 5:
                print("  wanted '%s', got '%s'" % (want, got))
            wrong += 1
    check(wrong == 0, "%d rules: every packet has the first rule that matches it" % len(table))
    if catch_all:
        check(none == 0, "with a last rule for everything no packet is without a rule")
    else:
        check(0 < none < len(asked), "some packets have no rule (%d of %d)" % (none, len(asked)))
    return path


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    seed = int(sys.argv[3]) if len(sys.argv) > 3 else 20261225
    rng = random.Random(seed)
    with tempfile.TemporaryDirectory() as work:
        poptrie(sys.argv[1], rng, work)
        palmtrie(sys.argv[2], rng, work, 40, False)
        path = palmtrie(sys.argv[2], rng, work, 400, True)
        bad = os.path.join(work, "bad.txt")
        with open(bad, "w") as f:
            f.write("permit tcp any any any 80\npermit tcp any any any 80-70\n")
        status, out, err = run(sys.argv[2], bad, [])
        check(status == 2 and "line 2 is no rule" in err, "a line that is no rule is refused with its number")
        status, out, err = run(sys.argv[2], path, ["tcp,10.0.0.1,1,10.0.0.2,2", "tcp,10.0.0.1,1,10.0.0.2", "tcp,10.0.0.1,1,10.0.0.2,2,fin"])
        check(status == 1 and len(out) == 3 and not out[0].endswith("no packet") and out[1].endswith("no packet")
              and out[2].endswith("no packet"), "a line that is no packet is said to be none")
    print("%d failed" % FAIL)
    sys.exit(1 if FAIL else 0)


if __name__ == "__main__":
    main()
