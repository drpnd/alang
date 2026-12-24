// examples/trie/acl.al: the rules of a packet filter as ternary keys.
//
// A rule of an access control list says which packets it is for by the
// fields of their headers: the protocol, a prefix of the source and of
// the destination address, a range of source and of destination ports,
// and bits of the TCP flags.  As a ternary key (palmtrie.al) a field
// that the rule does not care about is all *, a prefix is its bits and
// then *, and a range of ports is one or more keys, one for each block
// of 2^j ports that makes it up.  The key of a packet has these 128
// bits:
//
//   hi  bits 63..32  the source address (IPv4)
//       bits 31..0   the destination address
//   lo  bits 63..56  the protocol (1 ICMP, 6 TCP, 17 UDP)
//       bits 55..40  the source port
//       bits 39..24  the destination port
//       bits 23..16  the TCP flags (0x02 SYN, 0x04 RST, 0x10 ACK)
//       bits 15..0   0
//
// acl_add puts one rule into a Palmtrie, and acl_campus the list of
// the paper's measurements: the policy of a campus network of 2^q
// departments, 17 rules (18 keys) each.  acl_uniform and acl_scan make
// the packets of its two kinds of traffic.

import "examples/trie/palmtrie.al"
import "examples/trie/tables.al"

const ACL_ANY = -1          // any protocol
const ACL_ICMP = 1
const ACL_TCP = 6
const ACL_UDP = 17

const TCP_SYN = 0x02
const TCP_RST = 0x04
const TCP_ACK = 0x10

// The key of a packet.
fn acl_key(src: u64, dst: u64, proto: i64, sport: i64, dport: i64, flags: i64) (hi: u64, lo: u64) {
    mut hi = (src << 32) | dst
    mut lo = (proto << 56) | (sport << 40) | (dport << 24) | (flags << 16)
    return
}

// The largest j for which the 2^j numbers from a on are a block of a
// prefix (a is a multiple of 2^j) and end at or before b.
fn acl_block(a: i64, b: i64) (r: i64) {
    mut r = 0
    let more: bool = true
    while more && r < 16 {
        let size: i64 = 2 << r
        if (a % size) != 0 || a + size - 1 > b {
            mut more = false
        } else {
            mut r = r + 1
        }
    }
}

// One rule into the Palmtrie t, with the priority prio and the value
// val: packets of the protocol proto (ACL_ANY for all) from an address
// that starts with the first slen bits of src, from a port of sp_lo to
// sp_hi, to an address that starts with the first dlen bits of dst and
// a port of dp_lo to dp_hi, whose TCP flags are `flags` in the bits of
// fmask (0 for any flags; 0 to 65535 for any port).  Gives the number of
// keys that the rule became.
fn acl_add(t: *Palmtrie, prio: i64, val: u64, proto: i64, src: u64, slen: i64, sp_lo: i64, sp_hi: i64, dst: u64, dlen: i64, dp_lo: i64, dp_hi: i64, flags: i64, fmask: i64) (r: i64) {
    // the * of the addresses, the protocol and the flags
    let smask: u64 = 0xffffffff
    if slen > 0 {
        mut smask = (1 << (32 - slen)) - 1
    }
    let dmask: u64 = 0xffffffff
    if dlen > 0 {
        mut dmask = (1 << (32 - dlen)) - 1
    }
    let mhi: u64 = (smask << 32) | dmask
    let p: i64 = proto
    let pmask: u64 = 0
    if proto == ACL_ANY {
        mut p = 0
        mut pmask = 0xff
    }
    let fm: u64 = (fmask ^ 0xff) & 0xff
    mut r = 0
    // every block of source ports with every block of destination ports
    let a: i64 = sp_lo
    while a <= sp_hi {
        let ja: i64 = acl_block(a, sp_hi)
        let b: i64 = dp_lo
        while b <= dp_hi {
            let jb: i64 = acl_block(b, dp_hi)
            let (hi, lo) = acl_key(src, dst, p, a, b, flags & fmask)
            let mlo: u64 = (pmask << 56) | (((1 << ja) - 1) << 40) | (((1 << jb) - 1) << 24) | (fm << 16)
            let e = palmtrie_add(t, hi, lo, mhi, mlo, prio, val)
            mut r = r + 1
            mut b = b + (1 << jb)
        }
        mut a = a + (1 << ja)
    }
}

// The services of the servers of a department: the protocol and the
// port of each.
fn acl_service(i: i64) (proto: i64, port: i64) {
    mut proto = ACL_TCP
    mut port = match i {
        0 => 53,
        1 => 53,
        2 => 80,
        3 => 443,
        4 => 443,
        5 => 25,
        6 => 110,
        7 => 143,
        8 => 993,
        _ => 995
    }
    if i == 1 || i == 4 {
        // DNS and QUIC are UDP too
        mut proto = ACL_UDP
    }
    return
}

// The access list of a campus network of 2^q departments into the
// Palmtrie t, as the paper makes its lists D_q (Section 4.1): 10.0.0.0/8
// is cut into 2^q prefixes P, and each gets 17 rules:
//
//   every packet from P passes
//   to P: ICMP, the answers of DNS and NTP (UDP from port 53 and 123),
//         and TCP of connections that stand (the flag ACK or RST: 2 keys)
//   to the first /27 of P (the open hosts): everything
//   to the second /27 of P (the servers): DNS (TCP and UDP), HTTP, HTTPS,
//         QUIC, SMTP, POP3, IMAP, IMAPS and POP3S
//   everything else to P is dropped
//
// which are 18 keys.  A rule that stands earlier has the higher
// priority; its value is its number from 1.  q is 0 to 16.  Gives the
// number of keys.
fn acl_campus(t: *Palmtrie, q: i64) (r: i64) {
    let n: i64 = 1 << q
    let plen: i64 = 8 + q
    let rules: i64 = n * 17
    let id: i64 = 0
    mut r = 0
    for d in 0..n {
        let p: u64 = 0x0a000000 | (d << (24 - q))
        // (the higher priority first: rules - id)
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_ANY, p, plen, 0, 65535, 0, 0, 0, 65535, 0, 0)
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_ICMP, 0, 0, 0, 65535, p, plen, 0, 65535, 0, 0)
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_UDP, 0, 0, 53, 53, p, plen, 0, 65535, 0, 0)
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_UDP, 0, 0, 123, 123, p, plen, 0, 65535, 0, 0)
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_TCP, 0, 0, 0, 65535, p, plen, 0, 65535, TCP_ACK, TCP_ACK)
        mut r = r + acl_add(t, rules - id, id, ACL_TCP, 0, 0, 0, 65535, p, plen, 0, 65535, TCP_RST, TCP_RST)
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_ANY, 0, 0, 0, 65535, p, 27, 0, 65535, 0, 0)
        for s in 0..10 {
            let (proto, port) = acl_service(s)
            mut id = id + 1
            mut r = r + acl_add(t, rules - id, id, proto, 0, 0, 0, 65535, p + 32, 27, port, port, 0, 0)
        }
        mut id = id + 1
        mut r = r + acl_add(t, rules - id, id, ACL_ANY, 0, 0, 0, 65535, p, plen, 0, 65535, 0, 0)
    }
}

// Uniform traffic: key i of keys (two numbers each) is a packet that a
// random key of the table matches, with random bits where that key has
// a *.  (Another key of a higher priority may match it too.)
fn acl_uniform(t: *Palmtrie, g: *Rng, keys: [u64]) {
    for i in 0..keys.len / 2 {
        let e: i64 = rng_below(g, t.entries)
        mut keys[2 * i] = t.e_dhi[e] | (rng_next(g) & t.e_mhi[e])
        mut keys[2 * i + 1] = t.e_dlo[e] | (rng_next(g) & t.e_mlo[e])
    }
}

// The traffic of a scan: TCP SYN packets to port 5060 (SIP) of one
// address of 10.0.0.0/8 after the other in the order of the bytes read
// backwards (10.0.0.0, 10.1.0.0, ..., 10.255.0.0, 10.0.1.0, ...), from
// random addresses and ports.  first is the number of the first packet.
fn acl_scan(g: *Rng, keys: [u64], first: i64) {
    for i in 0..keys.len / 2 {
        let c: i64 = first + i
        let dst: u64 = 0x0a000000 | ((c & 255) << 16) | (((c >> 8) & 255) << 8) | ((c >> 16) & 255)
        let (hi, lo) = acl_key(rng_next(g) >> 32, dst, ACL_TCP, 1024 + rng_below(g, 64000), 5060, TCP_SYN)
        mut keys[2 * i] = hi
        mut keys[2 * i + 1] = lo
    }
}

// --- A sorted list ---
//
// What packet filters did before tries: the keys in the order of their
// priorities, the highest first, and a lookup that tries one after the
// other until one matches.  For a short list nothing is faster.

struct SortedList {
    dhi: [u64],
    dlo: [u64],
    mhi: [u64],
    mlo: [u64],
    val: [u64],
    n: i64
}

// The entries of the Palmtrie t that are in the table, sorted.
fn sorted_list(t: *Palmtrie) (r: *SortedList) {
    let n: i64 = t.live
    mut r = make(SortedList)
    mut r.n = n
    mut r.dhi = make([u64], n + 1)
    mut r.dlo = make([u64], n + 1)
    mut r.mhi = make([u64], n + 1)
    mut r.mlo = make([u64], n + 1)
    mut r.val = make([u64], n + 1)
    // the numbers of the entries by priority: a merge sort
    let a: [i32] = make([i32], n + 1)
    let b: [i32] = make([i32], n + 1)
    let m: i64 = 0
    for e in 0..t.entries {
        if t.e_prio[e] >= 0 {
            mut a[m] = e
            mut m = m + 1
        }
    }
    let width: i64 = 1
    while width < n {
        let lo: i64 = 0
        while lo < n {
            let mid: i64 = lo + width
            if mid > n {
                mut mid = n
            }
            let hi: i64 = lo + 2 * width
            if hi > n {
                mut hi = n
            }
            let i: i64 = lo
            let j: i64 = mid
            let k: i64 = lo
            while k < hi {
                let left: bool = j >= hi
                if i < mid && j < hi {
                    mut left = t.e_prio[a[i]] >= t.e_prio[a[j]]
                }
                if left && i < mid {
                    mut b[k] = a[i]
                    mut i = i + 1
                } else {
                    mut b[k] = a[j]
                    mut j = j + 1
                }
                mut k = k + 1
            }
            mut lo = hi
        }
        for i in 0..n {
            mut a[i] = b[i]
        }
        mut width = width * 2
    }
    for i in 0..n {
        let e: i64 = a[i]
        mut r.dhi[i] = t.e_dhi[e]
        mut r.dlo[i] = t.e_dlo[e]
        mut r.mhi[i] = t.e_mhi[e] ^ 0xffffffffffffffff
        mut r.mlo[i] = t.e_mlo[e] ^ 0xffffffffffffffff
        mut r.val[i] = t.e_val[e]
    }
    free(a)
    free(b)
}

fn sorted_free(s: *SortedList) {
    free(s.dhi)
    free(s.dlo)
    free(s.mhi)
    free(s.mlo)
    free(s.val)
    free(s)
}

// The value of the first key of the list that matches (hi, lo), 0 when
// none does.
fn sorted_lookup(s: *SortedList, hi: u64, lo: u64) (r: u64) {
    let i: i64 = 0
    mut r = 0
    while i < s.n {
        if (((hi ^ s.dhi[i]) & s.mhi[i]) | ((lo ^ s.dlo[i]) & s.mlo[i])) == 0 {
            mut r = s.val[i]
            mut i = s.n
        }
        mut i = i + 1
    }
}
