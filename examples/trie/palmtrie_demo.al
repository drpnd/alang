// examples/trie/palmtrie_demo.al: the rules of a packet filter, by hand
// and from a file.
//
//   parser examples/trie/palmtrie_demo.al demo.dfasm     (in the top folder)
//   dfvm-as demo.dfasm palmtrie_demo --exec
//
//   ./palmtrie_demo                     a list of six rules, step by step
//   ./palmtrie_demo RULES PACKET...     the rule for every PACKET
//   ./palmtrie_demo RULES -             the same for the packets of the
//                                       standard input, one a line
//
// RULES is a file with a rule a line; the first rule that matches a
// packet is the rule for it.  A line that starts with # is a comment.
//
//   ACTION PROTOCOL SOURCE PORTS DESTINATION PORTS [FLAG]
//
//   ACTION                 a word, as permit or deny: it is printed
//   PROTOCOL               tcp, udp, icmp, any, or a number
//   SOURCE, DESTINATION    any, an IPv4 address, or a prefix as 10.1.0.0/16
//   PORTS                  any, a port, or a range as 1024-65535
//   FLAG                   syn, ack or rst: only packets with that TCP flag
//
// A PACKET is "PROTOCOL,SOURCE,PORT,DESTINATION,PORT" with ",FLAGS"
// behind it for the TCP flags that are set, as syn+ack (blanks may stand
// for the commas).  With a file the program prints a line "PACKET: rule
// N ACTION" for every packet, or "PACKET: no rule".
//
// The rules become ternary keys in a Palmtrie (acl.al), and the packets
// are looked up in its Palmtrie+ with one call for all of them.  The
// Palmtrie itself and a list of the keys in the order of the rules are
// asked too, and the program ends with status 3 if the three do not
// agree.

import "examples/trie/acl.al"
import "examples/trie/addr.al"

// The rules of a text: their keys in a Palmtrie, and where the action
// of each rule stands in the text.
struct Rules {
    t: *Palmtrie,
    text: [u8],
    a: [i32],           // rule i + 1: the first byte of its action
    b: [i32],           //   and the place behind it
    n: i64,             // how many rules
    keys: i64,          // how many keys they are
    bad: i64            // the line that is no rule, 0: none
}

// A protocol at `at`: its number, ACL_ANY for "any", -2 for none.
fn read_proto(text: [u8], at: i64) (proto: i64, next: i64) {
    mut next = word_end(text, at)
    mut proto = -2
    if word_is(text, at, next, "any") {
        mut proto = ACL_ANY
    } else if word_is(text, at, next, "tcp") {
        mut proto = ACL_TCP
    } else if word_is(text, at, next, "udp") {
        mut proto = ACL_UDP
    } else if word_is(text, at, next, "icmp") {
        mut proto = ACL_ICMP
    } else {
        let (v, n) = read_number(text, at)
        if v >= 0 && v <= 255 && n == next {
            mut proto = v
        }
    }
    return
}

// "any", an IPv4 address or an IPv4 prefix at `at`: the address and the
// length of the prefix, -1 for none of them.
fn read_net(text: [u8], at: i64) (addr: u64, len: i64, next: i64) {
    mut next = word_end(text, at)
    mut addr = 0
    mut len = -1
    if word_is(text, at, next, "any") {
        mut len = 0
    } else {
        let slash: bool = false
        for i in at..next {
            if text[i] == '/' {
                mut slash = true
            }
        }
        if slash {
            let (hi, lo, l, bits, n) = read_prefix(text, at)
            if bits == 32 && n == next {
                mut addr = hi >> 32
                mut len = l
            }
        } else {
            let (hi, lo, bits, n) = read_addr4(text, at)
            if bits == 32 && n == next {
                mut addr = hi >> 32
                mut len = 32
            }
        }
    }
    return
}

// "any", a port or a range of ports at `at`: the first and the last
// port, -1 for none of them.
fn read_ports(text: [u8], at: i64) (first: i64, last: i64, next: i64) {
    mut next = word_end(text, at)
    mut first = -1
    mut last = -1
    if word_is(text, at, next, "any") {
        mut first = 0
        mut last = 65535
    } else {
        let (v, n) = read_number(text, at)
        let w: i64 = v
        let m: i64 = n
        if n < next && text[n] == '-' {
            let (v2, n2) = read_number(text, n + 1)
            mut w = v2
            mut m = n2
        }
        if v >= 0 && w >= v && w <= 65535 && m == next {
            mut first = v
            mut last = w
        }
    }
    return
}

// The bit of the TCP flag whose name stands from a up to b, 0 for none.
fn flag_bit(text: [u8], a: i64, b: i64) (r: i64) {
    mut r = 0
    if word_is(text, a, b, "syn") {
        mut r = TCP_SYN
    } else if word_is(text, a, b, "ack") {
        mut r = TCP_ACK
    } else if word_is(text, a, b, "rst") {
        mut r = TCP_RST
    }
}

// The TCP flags of a packet at `at`, names with + between them: their
// bits, -1 when a name is none.
fn read_flags(text: [u8], at: i64) (flags: i64, next: i64) {
    mut next = word_end(text, at)
    mut flags = 0
    let a: i64 = at
    while a < next && flags >= 0 {
        let b: i64 = a
        while b < next && text[b] != '+' {
            mut b = b + 1
        }
        let bit: i64 = flag_bit(text, a, b)
        if bit == 0 {
            mut flags = -1
        } else {
            mut flags = flags | bit
        }
        mut a = b + 1
    }
    return
}

// The rules of the text, in a Palmtrie of the stride 8.
fn read_rules(text: [u8]) (r: *Rules) {
    let lines: i64 = 1
    for i in 0..text.len {
        if text[i] == '\n' {
            mut lines = lines + 1
        }
    }
    mut r = make(Rules)
    mut r.t = palmtrie_new(8)
    mut r.text = text
    mut r.a = make([i32], lines)
    mut r.b = make([i32], lines)
    let at: i64 = 0
    let line: i64 = 0
    while at < text.len && r.bad == 0 {
        mut line = line + 1
        let a: i64 = word_start(text, at)
        if a < text.len && text[a] != '#' && text[a] != '\n' && text[a] != '\r' {
            let b: i64 = word_end(text, a)
            let (proto, n1) = read_proto(text, word_start(text, b))
            let (src, slen, n2) = read_net(text, word_start(text, n1))
            let (sp_lo, sp_hi, n3) = read_ports(text, word_start(text, n2))
            let (dst, dlen, n4) = read_net(text, word_start(text, n3))
            let (dp_lo, dp_hi, n5) = read_ports(text, word_start(text, n4))
            let f: i64 = word_start(text, n5)
            let flag: i64 = flag_bit(text, f, word_end(text, f))
            let rest: bool = word_end(text, f) > f && flag == 0
            if proto == -2 || slen < 0 || sp_lo < 0 || dlen < 0 || dp_lo < 0 || rest {
                mut r.bad = line
            } else {
                // the rule that stands earlier has the higher priority
                mut r.a[r.n] = a
                mut r.b[r.n] = b
                mut r.n = r.n + 1
                mut r.keys = r.keys + acl_add(r.t, lines - r.n, r.n, proto, src, slen, sp_lo, sp_hi, dst, dlen, dp_lo, dp_hi, flag, flag)
            }
        }
        mut at = line_end(text, at)
    }
}

// The key of the packet at `at` of text; ok is false when it is none.
fn read_packet(text: [u8], at: i64) (hi: u64, lo: u64, ok: bool, next: i64) {
    let (proto, n1) = read_proto(text, word_start(text, at))
    let (src, x1, sbits, n2) = read_addr4(text, word_start(text, n1))
    let (sport, n3) = read_number(text, word_start(text, n2))
    let (dst, x2, dbits, n4) = read_addr4(text, word_start(text, n3))
    let (dport, n5) = read_number(text, word_start(text, n4))
    let f: i64 = word_start(text, n5)
    let flags: i64 = 0
    mut next = n5
    if word_end(text, f) > f {
        let (fl, n6) = read_flags(text, f)
        mut flags = fl
        mut next = n6
    }
    mut ok = proto >= 0 && sbits == 32 && dbits == 32 && sport >= 0 && sport <= 65535 && dport >= 0 && dport <= 65535 && flags >= 0
    mut hi = 0
    mut lo = 0
    if ok {
        let (h, l) = acl_key(src >> 32, dst >> 32, proto, sport, dport, flags)
        mut hi = h
        mut lo = l
    }
    return
}

// A line for every packet of the text (one a line, or one is the whole
// text): the rule that the Palmtrie+ p finds for it.  The Palmtrie and
// the sorted list are asked too.  Gives 1 when a line is no packet, 3
// when the three tables do not agree, else 0.
fn answer(r: *Rules, p: *PalmPlus, sl: *SortedList, text: [u8], indent: string) (status: i64) {
    let lines: i64 = 1
    for i in 0..text.len {
        if text[i] == '\n' {
            mut lines = lines + 1
        }
    }
    let keys: [u64] = make([u64], 2 * lines)
    let from: [i32] = make([i32], lines)
    let to: [i32] = make([i32], lines)
    let good: [u8] = make([u8], lines)
    let n: i64 = 0
    let at: i64 = 0
    mut status = 0
    while at < text.len {
        let a: i64 = word_start(text, at)
        if a < text.len && text[a] != '\n' && text[a] != '\r' && text[a] != '#' {
            let (hi, lo, ok, e) = read_packet(text, a)
            let b: i64 = line_end(text, a)
            while b > a && (text[b - 1] == '\n' || text[b - 1] == '\r' || text[b - 1] == ' ') {
                mut b = b - 1
            }
            mut from[n] = a
            mut to[n] = b
            mut keys[2 * n] = hi
            mut keys[2 * n + 1] = lo
            if ok && word_start(text, e) >= b {
                mut good[n] = 1
            }
            mut n = n + 1
        }
        mut at = line_end(text, at)
    }
    // all packets with one call
    let out: [u64] = make([u64], n + 1)
    let stack: [u32] = make([u32], PALM_STACK)
    let e = pplus_lookup_n(p, keys[0..2 * n], out[0..n], stack)
    for i in 0..n {
        let word = str_from(text[from[i]..to[i]])
        if good[i] == 0 {
            println(format("{indent}{word}: no packet"))
            if status == 0 {
                mut status = 1
            }
        } else {
            let rule: i64 = out[i]
            if palmtrie_lookup(r.t, keys[2 * i], keys[2 * i + 1]) != out[i] || sorted_lookup(sl, keys[2 * i], keys[2 * i + 1]) != out[i] {
                println(format("{indent}{word}: the tables do not agree"))
                mut status = 3
            } else if rule == 0 {
                println(format("{indent}{word}: no rule"))
            } else {
                let action = str_from(r.text[r.a[rule - 1]..r.b[rule - 1]])
                println(format("{indent}{word}: rule {rule} {action}"))
                str_free(action)
            }
        }
        str_free(word)
    }
    free(keys)
    free(from)
    free(to)
    free(good)
    free(out)
    free(stack)
}

fn from_file(args: [string]) (r: i64) {
    let path = args[1]
    let text = os_read_file(path)
    if g_os_err != 0 {
        os_eprintln(format("palmtrie_demo: cannot read {path}"))
        return 2
    }
    let rules = read_rules(text)
    if rules.bad != 0 {
        let line = rules.bad
        os_eprintln(format("palmtrie_demo: {path}: line {line} is no rule"))
        return 2
    }
    let p = palmtrie_commit(rules.t)
    let sl = sorted_list(rules.t)
    mut r = 0
    for i in 2..args.len {
        let s: i64 = 0
        if str_eq(args[i], "-") {
            mut s = answer(rules, p, sl, read_stdin(), "")
        } else {
            mut s = answer(rules, p, sl, str_bytes(args[i]), "")
        }
        if s > r {
            mut r = s
        }
    }
}

// The 16 bits of a port of a ternary key as text: 0, 1 and *.
fn port_bits(data: u64, mask: u64) (s: string) {
    let b: [u8] = make([u8], 16)
    for i in 0..16 {
        let bit: i64 = 15 - i
        if ((mask >> bit) & 1) == 1 {
            mut b[i] = '*'
        } else if ((data >> bit) & 1) == 1 {
            mut b[i] = '1'
        } else {
            mut b[i] = '0'
        }
    }
    mut s = str_from(b)
    free(b)
}

fn main(args: [string]) (r: i64) {
    if args.len > 1 {
        mut r = from_file(args)
        return
    }
    let list = "permit tcp 10.1.0.0/16 any any 80-443\ndeny tcp any any 10.0.0.0/8 23\npermit tcp any any 10.0.0.0/8 any ack\npermit udp any 53 10.0.0.0/8 any\npermit icmp any any any any\ndeny any any any any any\n"
    let rules = read_rules(str_bytes(list))
    println("The rules (action, protocol, source and its ports, destination and its ports, flag);")
    println("the first one that matches a packet is the rule for it:")
    let at: i64 = 0
    let text = rules.text
    for i in 0..rules.n {
        let next: i64 = line_end(text, at)
        let line = str_from(text[at..next - 1])
        let number = i + 1
        println(format("  {number}  {line}"))
        str_free(line)
        mut at = next
    }
    let n = rules.n
    let keys = rules.keys
    println(format("As ternary keys of 128 bits the {n} rules are {keys} entries: a prefix is its bits and then *,"))
    println("\"any\" is all *, and a range of ports is a key for every block of 2^j ports in it.")
    println("The destination ports 80-443 of rule 1:")
    let t = rules.t
    for e in 0..t.entries {
        if t.e_val[e] == 1 {
            let bits = port_bits((t.e_dlo[e] >> 24) & 0xffff, (t.e_mlo[e] >> 24) & 0xffff)
            let first: i64 = (t.e_dlo[e] >> 24) & 0xffff
            let last: i64 = first + ((t.e_mlo[e] >> 24) & 0xffff)
            println(format("  {bits}  {first}-{last}"))
            str_free(bits)
        }
    }
    let p = palmtrie_commit(t)
    let sl = sorted_list(t)
    println("Packets (protocol, source, port, destination, port, flags), each looked up in the Palmtrie+,")
    println("the Palmtrie and a list of the keys:")
    let packets = "tcp,10.1.5.5,40000,192.0.2.7,443,syn\ntcp,10.1.5.5,40000,192.0.2.7,8080,syn\ntcp,192.0.2.7,40000,10.2.0.9,23,syn\ntcp,192.0.2.7,443,10.1.5.5,40000,syn+ack\ntcp,192.0.2.7,40000,10.2.0.9,22,syn\nudp,192.0.2.53,53,10.2.0.9,3333\nicmp,192.0.2.7,0,198.51.100.1,0\n47,192.0.2.7,0,198.51.100.1,0\n"
    mut r = answer(rules, p, sl, str_bytes(packets), "  ")
    let nodes = p.count
    let bytes = pplus_bytes(p)
    println(format("The Palmtrie+ (stride 8): {nodes} nodes and leaves, {bytes} bytes."))
}
