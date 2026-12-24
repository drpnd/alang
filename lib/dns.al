// lib/dns.al: names to addresses, and the TXT, MX and PTR records of a
// name, with the DNS servers of the system (/etc/resolv.conf), over UDP
// and, for an answer that does not fit, TCP (RFC 1035, 7766).
//
//   import "lib/dns.al"
//
//   let addrs: [NetIp] = make([NetIp], 8)
//   let n: i64 = dns_lookup("imap.example.com", 0, addrs)
//   // n addresses (IPv4 as IPv4-mapped IPv6, as in lib/net.al), the A
//   // records first, then AAAA; kind 4 or 6 asks for one kind only.
//   // 0: the name has no address of the kind; -1: no such name, -2: no
//   // answer from any server, -3: the name is not one; g_dns_err says it
//   // in words.
//
//   let texts: [[u8]] = make([[u8]], 16)
//   let k: i64 = dns_txt("example.com", texts)        // TXT, strings joined
//   dns_free_all(texts, k)
//   let mx: [DnsMx] = make([DnsMx], 16)
//   let j: i64 = dns_mx("example.com", mx)            // mx[0].pref, mx[0].name
//   dns_mx_free(mx, j)
//   let names: [[u8]] = make([[u8]], 4)
//   let p: i64 = dns_ptr(&addrs[0], names)             // the names of an address
//
// The lookups of records answer as dns_lookup: how many (at most as many
// as out holds; g_dns_count says how many the answer had), 0 when the name
// exists and has none of that type, -1 when the name does not exist, -2
// when no answer came now (no server answered, or each one failed: try
// again later), -3 when the name is not one.  What a lookup gives is
// bounded by out and by its answer, 65,535 bytes at most.
//
// The text of an IP address gives that address and asks no server;
// localhost is 127.0.0.1 and ::1 (RFC 6761); the names of /etc/hosts come
// from there (for addresses only).  The search domains are not used: a
// name is a full name.  CNAMEs are followed (8 at most).  The wait is poll
// with a time-out (options timeout: and attempts: of resolv.conf; 2
// seconds and 2 tries by default), which holds the thread: for a server
// of many connections, look names up before or beside its coroutines.
// The answer is not authenticated (no DNSSEC): the TLS check of the
// server's certificate is what authenticates the server.  On iOS the app's
// host has the resolver (ios_resolve of lib/ios.al).
//
// Import it as import "lib/dns.al" (it imports lib/net.al).

import "lib/net.al"

let g_dns_err: string = ""

struct DnsConf {
    servers: [NetIp],   // the name servers
    count: i64,
    timeout: i64,       // milliseconds a try waits
    attempts: i64,      // tries for each server
    port: i64,          // the port of the servers: 53
    hosts: [u8],        // the text of /etc/hosts (empty: none)
    own: bool           // that text is the configuration's own, and goes back with it
}

// The byte c in lower case.
fn dns_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 65 && c <= 90 { mut r = c + 32 }
}

// The number at the start of s, or -1.
fn dns_num(s: [u8]) (r: i64) {
    mut r = 0 - 1
    let i: i64 = 0
    while i < s.len && s[i] >= 48 && s[i] <= 57 {
        if r < 0 { mut r = 0 }
        mut r = r * 10 + s[i] - 48
        mut i = i + 1
    }
}

// The configuration of the text of a resolv.conf: "nameserver ADDRESS"
// (3 at most, as in the C library), "options timeout:N attempts:N", and
// "port N" as in the files of resolver(5) on macOS.  No server: 127.0.0.1.
fn dns_conf_text(text: [u8]) (r: *DnsConf) {
    let c = make(DnsConf)
    mut c.servers = make([NetIp], 3)
    mut c.count = 0
    mut c.timeout = 2000
    mut c.attempts = 2
    mut c.port = 53
    let i: i64 = 0
    while i < text.len {
        let e: i64 = i
        while e < text.len && text[e] != 10 {
            mut e = e + 1
        }
        // the words of the line
        let words: [[u8]] = make([[u8]], 8)
        let n: i64 = 0
        let k: i64 = i
        while k < e && n < 8 {
            while k < e && (text[k] == 32 || text[k] == 9 || text[k] == 13) {
                mut k = k + 1
            }
            let s: i64 = k
            while k < e && text[k] != 32 && text[k] != 9 && text[k] != 13 {
                mut k = k + 1
            }
            if k > s {
                mut words[n] = text[s..k]
                mut n = n + 1
            }
        }
        if n >= 2 && words[0][0] != 35 && words[0][0] != 59 {
            if dns_same(words[0], "nameserver") && c.count < 3 {
                // an IPv6 address may have %zone at its end: not taken
                if net_ip_parse(words[1], &c.servers[c.count]) >= 0 { mut c.count = c.count + 1 }
            }
            if dns_same(words[0], "port") {
                let v: i64 = dns_num(words[1])
                if v >= 1 && v <= 65535 { mut c.port = v }
            }
            if dns_same(words[0], "options") {
                for j in 1..n {
                    let w: [u8] = words[j]
                    if w.len > 8 && dns_same(w[0..8], "timeout:") {
                        let v: i64 = dns_num(w[8..w.len])
                        if v >= 1 && v <= 30 { mut c.timeout = v * 1000 }
                    }
                    if w.len > 9 && dns_same(w[0..9], "attempts:") {
                        let v: i64 = dns_num(w[9..w.len])
                        if v >= 1 && v <= 5 { mut c.attempts = v }
                    }
                }
            }
        }
        free(words)
        mut i = e + 1
    }
    if c.count == 0 {
        let k: i64 = net_ip_parse(dns_text("127.0.0.1"), &c.servers[0])
        mut c.count = 1
    }
    mut r = c
}

fn dns_text(s: string) (r: [u8]) {
    mut r = view([u8], s, str_len(s))
}

// true when the bytes w are the string s.
fn dns_same(w: [u8], s: string) (r: bool) {
    mut r = w.len == str_len(s)
    let i: i64 = 0
    while r && i < w.len {
        if w[i] != str_at(s, i) { mut r = false }
        mut i = i + 1
    }
}

// The text of the file at path (at most 1 MiB; empty, with no memory of
// its own, when it cannot be read or has nothing), a new slice.
fn dns_file(path: string) (r: [u8]) {
    let fd: i64 = __os_open(path, 0)
    if fd >= 0 {
        let b: [u8] = make([u8], 1 << 20)
        let n: i64 = 0
        let k: i64 = 1
        while k > 0 && n < b.len {
            mut k = __os_read(fd, b.ptr + n, b.len - n)
            if k > 0 { mut n = n + k }
        }
        let e: i64 = __os_close(fd)
        if n > 0 {
            mut r = make([u8], n)
            for i in 0..n {
                mut r[i] = b[i]
            }
        }
        free(b)
    }
}

// The names of a hosts file (text: "ADDRESS NAME ALIAS..." each line) for
// the configuration c, looked at before the name servers.
fn dns_hosts_text(c: *DnsConf, text: [u8]) (r: i64) {
    if c.own && c.hosts.len > 0 { free(c.hosts) }
    mut c.own = false
    mut c.hosts = text
    mut r = 0
}

// The configuration of the system: /etc/resolv.conf and /etc/hosts.
fn dns_conf() (r: *DnsConf) {
    // the whole slice is given back, not the part of it that was read
    let b: [u8] = make([u8], 65536)
    let n: i64 = 0
    let fd: i64 = __os_open("/etc/resolv.conf", 0)
    if fd >= 0 {
        let k: i64 = 1
        while k > 0 && n < b.len {
            mut k = __os_read(fd, b.ptr + n, b.len - n)
            if k > 0 { mut n = n + k }
        }
        let e: i64 = __os_close(fd)
    }
    mut r = dns_conf_text(b[0..n])
    free(b)
    mut r.hosts = dns_file("/etc/hosts")
    mut r.own = true
}

fn dns_conf_free(c: *DnsConf) {
    if c.own && c.hosts.len > 0 { free(c.hosts) }
    free(c.servers)
    free(c)
}

// --- messages ---

// The query for name (text, no dot at its end) and the type (1 A, 28
// AAAA) with the id into q: its length, or -1 when the name is not one.
fn dns_query(name: [u8], kind: i64, id: i64, q: [u8]) (r: i64) {
    mut r = 0 - 1
    if name.len == 0 || name.len > 253 || q.len < name.len + 30 { return }
    mut q[0] = u8((id >> 8) & 255)
    mut q[1] = u8(id & 255)
    // RD: recursion desired
    mut q[2] = 1
    mut q[3] = 0
    mut q[4] = 0
    mut q[5] = 1
    for i in 6..12 {
        mut q[i] = 0
    }
    // the name as labels
    let at: i64 = 12
    let s: i64 = 0
    for i in 0..name.len + 1 {
        if i == name.len || name[i] == 46 {
            let n: i64 = i - s
            if n == 0 || n > 63 { return }
            mut q[at] = u8(n)
            for j in 0..n {
                mut q[at + 1 + j] = name[s + j]
            }
            mut at = at + 1 + n
            mut s = i + 1
        }
    }
    mut q[at] = 0
    mut q[at + 1] = u8(kind >> 8)
    mut q[at + 2] = u8(kind & 255)
    mut q[at + 3] = 0
    mut q[at + 4] = 1
    mut at = at + 5
    // EDNS(0): answers of up to 1232 bytes over UDP (an OPT record)
    mut q[11] = 1
    let opt: [u8] = [0, 0, 41, 4, 208, 0, 0, 0, 0, 0, 0]
    for i in 0..11 {
        mut q[at + i] = opt[i]
    }
    free(opt)
    mut r = at + 11
}

// The name at at of the message m, with its pointers followed, into out
// as text (lower case, labels joined by dots): where the name ends in the
// message (after its first pointer), or -1 when it is not one.
fn dns_name(m: [u8], at: i64, out: [u8]) (r: i64) {
    mut r = 0 - 1
    let p: i64 = at
    let n: i64 = 0
    let end: i64 = 0 - 1
    let jumps: i64 = 0
    let go: bool = true
    while go {
        if p >= m.len || jumps > 32 { return }
        let len: i64 = m[p]
        if len == 0 {
            mut go = false
            if end < 0 { mut end = p + 1 }
        } else {
            if len >= 192 {
                if p + 1 >= m.len { return }
                if end < 0 { mut end = p + 2 }
                mut p = ((len & 63) << 8) | m[p + 1]
                mut jumps = jumps + 1
            } else {
                if len > 63 || p + 1 + len > m.len { return }
                if n > 0 {
                    if n >= out.len { return }
                    mut out[n] = 46
                    mut n = n + 1
                }
                if n + len > out.len { return }
                for i in 0..len {
                    mut out[n + i] = u8(dns_lower(m[p + 1 + i]))
                }
                mut n = n + len
                mut p = p + 1 + len
            }
        }
    }
    mut g_dns_len = n
    mut r = end
}

let g_dns_len: i64 = 0

// true when a and b are the same name in any case.
fn dns_eq(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i: i64 = 0
    while r && i < a.len {
        if dns_lower(a[i]) != dns_lower(b[i]) { mut r = false }
        mut i = i + 1
    }
}

// The kinds of records (RFC 1035, 3596).
const DNS_A = 1
const DNS_CNAME = 5
const DNS_PTR = 12
const DNS_MX = 15
const DNS_TXT = 16
const DNS_AAAA = 28

// The answer m to the query q (of the type kind) for name: the records of
// that type of name, or of the name its CNAMEs lead to, of the class IN:
// where the data of each starts and how long it is, into spots (two
// numbers each, spots.len / 2 records at most).  How many records the
// answer has (perhaps more than spots holds), -1 for no such name
// (NXDOMAIN), -4 when the answer is no answer to this query or is broken,
// -5 when the server failed (try another).
fn dns_records(m: [u8], q: [u8], name: [u8], kind: i64, spots: [i64]) (r: i64) {
    mut r = 0 - 4
    if m.len < 12 { return }
    // the same id, an answer (QR), the same question
    if m[0] != q[0] || m[1] != q[1] || (m[2] & 128) == 0 || m[4] != 0 || m[5] != 1 { return }
    let rcode: i64 = m[3] & 15
    let text: [u8] = make([u8], 256)
    let qe: i64 = dns_name(m, 12, text)
    if qe < 0 || qe + 4 > m.len || !dns_eq(text[0..g_dns_len], name) || m[qe] * 256 + m[qe + 1] != kind {
        free(text)
        return
    }
    mut r = 0 - 5
    if rcode == 3 { mut r = 0 - 1 }
    if rcode != 0 {
        free(text)
        return
    }
    let an: i64 = m[6] * 256 + m[7]
    // the name of the records sought: name, then the targets of CNAMEs
    let want: [u8] = make([u8], 256)
    for i in 0..name.len {
        mut want[i] = u8(dns_lower(name[i]))
    }
    let wn: i64 = name.len
    let found: i64 = 0
    for pass in 0..9 {
        let p: i64 = qe + 4
        let moved: bool = false
        let k: i64 = 0
        while k < an && p >= 0 {
            let e: i64 = dns_name(m, p, text)
            if e < 0 || e + 10 > m.len {
                mut p = 0 - 1
            } else {
                let tn: i64 = g_dns_len
                let ty: i64 = m[e] * 256 + m[e + 1]
                let cl: i64 = m[e + 2] * 256 + m[e + 3]
                let rl: i64 = m[e + 8] * 256 + m[e + 9]
                let rd: i64 = e + 10
                if rd + rl > m.len {
                    mut p = 0 - 1
                } else {
                    let mine: bool = cl == 1 && dns_eq(text[0..tn], want[0..wn])
                    if mine && ty == DNS_CNAME && !moved && kind != DNS_CNAME {
                        // CNAME: the records of its target count now
                        let t2: [u8] = make([u8], 256)
                        if dns_name(m, rd, t2) >= 0 {
                            for i in 0..g_dns_len {
                                mut want[i] = t2[i]
                            }
                            mut wn = g_dns_len
                            mut moved = true
                        }
                        free(t2)
                    }
                    if mine && pass == 8 && ty == kind {
                        if 2 * found + 1 < spots.len {
                            mut spots[2 * found] = rd
                            mut spots[2 * found + 1] = rl
                        }
                        mut found = found + 1
                    }
                    mut p = rd + rl
                }
            }
            mut k = k + 1
        }
        if p < 0 {
            free(text)
            free(want)
            mut r = 0 - 4
            return
        }
    }
    free(text)
    free(want)
    mut r = found
}

// The addresses of the n records of the type kind (A or AAAA) at spots
// in the answer m into out from at on: how many it added.
fn dns_addrs(m: [u8], spots: [i64], n: i64, kind: i64, out: [NetIp], at: i64) (r: i64) {
    mut r = 0
    for j in 0..n {
        if 2 * j + 1 < spots.len && at + r < out.len {
            let rd: i64 = spots[2 * j]
            let rl: i64 = spots[2 * j + 1]
            let a: [u8] = view([u8], &out[at + r], 16)
            if kind == DNS_A && rl == 4 {
                for i in 0..10 {
                    mut a[i] = 0
                }
                mut a[10] = 255
                mut a[11] = 255
                for i in 0..4 {
                    mut a[12 + i] = m[rd + i]
                }
                mut r = r + 1
            }
            if kind == DNS_AAAA && rl == 16 {
                for i in 0..16 {
                    mut a[i] = m[rd + i]
                }
                mut r = r + 1
            }
        }
    }
}

// --- the exchange ---

// A socket of the kind (2 UDP, 1 TCP) connected to the server at the
// port, without blocking: the socket, or a negative error number.
fn dns_socket(server: *NetIp, port: i64, kind: i64) (r: i64) {
    let sa: i64 = __alloca(32)
    let p: [u8] = view([u8], server, 16)
    let n: i64 = 28
    let k: i64 = 0
    if net_ip_is4(server) == 1 {
        mut n = 16
        mut r = __socket_create(2, kind, 0)
        mut k = net_sockaddr(sa, p[12] | (p[13] << 8) | (p[14] << 16) | (p[15] << 24), port)
    } else {
        mut r = __socket_create(net_af6(), kind, 0)
        mut k = net_sockaddr6(sa, server, port)
    }
    if r >= 0 {
        mut k = __fcntl_set_nonblock(r)
        mut k = __socket_connect(r, sa, n)
        if k < 0 && k != 0 - 36 && k != 0 - 115 && net_again(k) == 0 {
            mut k = __os_close(r)
            mut r = 0 - 1
        }
    }
}

// The query q over UDP to the server: the answer into m, its length; 0
// when none came in time; -1 when it did not fit (truncated: TC).
fn dns_udp(server: *NetIp, port: i64, q: [u8], m: [u8], ms: i64) (r: i64) {
    mut r = 0
    let fd: i64 = dns_socket(server, port, 2)
    if fd < 0 { return }
    let k: i64 = __socket_send(fd, q.ptr, q.len, 0)
    let start: i64 = __time_ns() / 1000000
    let go: bool = k == q.len
    while go {
        let left: i64 = start + ms - __time_ns() / 1000000
        if left <= 0 || !net_wait(fd, 1, left) {
            mut go = false
        } else {
            let n: i64 = __socket_recv(fd, m.ptr, m.len, 0)
            // an answer of another id is not this one: wait on
            if n >= 12 && m[0] == q[0] && m[1] == q[1] {
                mut r = n
                if (m[2] & 2) != 0 { mut r = 0 - 1 }
                mut go = false
            }
            if n < 0 && net_again(n) == 0 { mut go = false }
        }
    }
    let e: i64 = __os_close(fd)
}

// The query q over TCP to the server (two bytes of length in front): the
// answer into m, its length, or 0.
fn dns_tcp(server: *NetIp, port: i64, q: [u8], m: [u8], ms: i64) (r: i64) {
    mut r = 0
    let fd: i64 = dns_socket(server, port, 1)
    if fd < 0 { return }
    let start: i64 = __time_ns() / 1000000
    let out: [u8] = make([u8], q.len + 2)
    mut out[0] = u8(q.len >> 8)
    mut out[1] = u8(q.len & 255)
    for i in 0..q.len {
        mut out[2 + i] = q[i]
    }
    let sent: i64 = 0
    let ok: bool = true
    while ok && sent < out.len {
        let left: i64 = start + ms - __time_ns() / 1000000
        if left <= 0 || !net_wait(fd, 4, left) {
            mut ok = false
        } else {
            let k: i64 = net_send(fd, out.ptr + sent, out.len - sent)
            if k > 0 { mut sent = sent + k }
            if k == 0 || (k < 0 && net_again(k) == 0) { mut ok = false }
        }
    }
    // the length, then the answer
    let got: i64 = 0
    let want: i64 = 2
    let head: [u8] = make([u8], 2)
    while ok && got < want {
        let left: i64 = start + ms - __time_ns() / 1000000
        if left <= 0 || !net_wait(fd, 1, left) {
            mut ok = false
        } else {
            let k: i64 = 0
            if got < 2 {
                mut k = __socket_recv(fd, head.ptr + got, 2 - got, 0)
            } else {
                mut k = __socket_recv(fd, m.ptr + got - 2, want - got, 0)
            }
            if k > 0 {
                mut got = got + k
                if got == 2 {
                    mut want = 2 + head[0] * 256 + head[1]
                    if want - 2 > m.len || want == 2 { mut ok = false }
                }
            }
            if k == 0 || (k < 0 && net_again(k) == 0) { mut ok = false }
        }
    }
    if ok && got == want { mut r = want - 2 }
    free(out)
    free(head)
    let e: i64 = __os_close(fd)
}

// The query of the type kind for name with the configuration c, to its
// servers in turn (each c.attempts times): the answer into m (65,535
// bytes), the records of that type into spots (as dns_records).  How many
// records there are (perhaps more than spots holds), -1 no such name, -2
// no answer now (no server answered, or each one failed), -3 not a name.
fn dns_exchange(c: *DnsConf, name: [u8], kind: i64, m: [u8], spots: [i64]) (r: i64) {
    mut r = 0 - 2
    let q: [u8] = make([u8], 300)
    let idb: [u8] = make([u8], 2)
    let e: i64 = __random(idb.ptr, 2)
    let qn: i64 = dns_query(name, kind, idb[0] * 256 + idb[1], q)
    if qn < 0 {
        mut r = 0 - 3
    } else {
        let done: bool = false
        for t in 0..c.attempts {
            for s in 0..c.count {
                if !done {
                    let n: i64 = dns_udp(&c.servers[s], c.port, q[0..qn], m, c.timeout)
                    if n < 0 { mut n = dns_tcp(&c.servers[s], c.port, q[0..qn], m, c.timeout) }
                    if n > 0 {
                        let a: i64 = dns_records(m[0..n], q[0..qn], name, kind, spots)
                        if a >= 0 || a == 0 - 1 {
                            mut r = a
                            mut done = true
                        }
                    }
                }
            }
        }
    }
    free(q)
    free(idb)
}

// The addresses of the type (1 A, 28 AAAA) of name with the
// configuration c into out from at on: how many, or -1 no such name, -2
// no answer, -3 not a name.
fn dns_ask(c: *DnsConf, name: [u8], kind: i64, out: [NetIp], at: i64) (r: i64) {
    let m: [u8] = make([u8], 65535)
    let spots: [i64] = make([i64], 2 * (out.len - at) + 2)
    mut r = dns_exchange(c, name, kind, m, spots)
    if r > 0 { mut r = dns_addrs(m, spots, r, kind, out, at) }
    free(m)
    free(spots)
}

// The addresses of name in the hosts file of c (IPv4 first) into out: how
// many.
fn dns_hosts(c: *DnsConf, name: [u8], kind: i64, out: [NetIp]) (r: i64) {
    mut r = 0
    let t: [u8] = c.hosts
    for pass in 0..2 {
        let i: i64 = 0
        while i < t.len {
            let e: i64 = i
            while e < t.len && t[e] != 10 {
                mut e = e + 1
            }
            // the words of the line, up to a #
            let words: [[u8]] = make([[u8]], 16)
            let n: i64 = 0
            let k: i64 = i
            let stop: bool = false
            while k < e && n < 16 && !stop {
                while k < e && (t[k] == 32 || t[k] == 9 || t[k] == 13) {
                    mut k = k + 1
                }
                let s: i64 = k
                while k < e && t[k] != 32 && t[k] != 9 && t[k] != 13 && t[k] != 35 {
                    mut k = k + 1
                }
                if k > s {
                    mut words[n] = t[s..k]
                    mut n = n + 1
                }
                if k < e && t[k] == 35 { mut stop = true }
            }
            let named: bool = false
            for j in 1..n {
                if dns_eq(words[j], name) { mut named = true }
            }
            if named && r < out.len && net_ip_parse(words[0], &out[r]) >= 0 {
                let four: bool = net_ip_is4(&out[r]) == 1
                // IPv4 in the first pass, IPv6 in the second
                if (pass == 0 && four && kind != 6) || (pass == 1 && !four && kind != 4) { mut r = r + 1 }
            }
            free(words)
            mut i = e + 1
        }
    }
}

// The addresses of name (kind 4: A only, 6: AAAA only, 0: both) into
// out: how many, -1 no such name, -2 no answer from the servers, -3 not a
// name.  localhost and the names under it are 127.0.0.1 and ::1 (RFC
// 6761); the names of /etc/hosts come from there.
fn dns_lookup(name: string, kind: i64, out: [NetIp]) (r: i64) {
    let c: *DnsConf = dns_conf()
    mut r = dns_lookup_with(c, dns_text(name), kind, out)
    dns_conf_free(c)
}

// The same with the configuration c and the name as bytes.
fn dns_lookup_with(c: *DnsConf, name: [u8], kind: i64, out: [NetIp]) (r: i64) {
    mut r = 0 - 3
    mut g_dns_err = "not a name"
    let n: [u8] = name
    if n.len > 0 && n[n.len - 1] == 46 { mut n = n[0..n.len - 1] }
    if n.len == 0 || out.len == 0 { return }
    // the text of an address is that address
    if net_ip_parse(n, &out[0]) >= 0 {
        mut r = 1
        mut g_dns_err = ""
        return
    }
    // localhost (RFC 6761), then the hosts file
    let local: bool = dns_eq(n, dns_text("localhost"))
    if n.len > 10 && dns_eq(n[n.len - 10..n.len], dns_text(".localhost")) { mut local = true }
    let got: i64 = 0
    if local {
        if kind != 6 && got < out.len {
            let k: i64 = net_ip_parse(dns_text("127.0.0.1"), &out[got])
            mut got = got + 1
        }
        if kind != 4 && got < out.len {
            let k: i64 = net_ip_parse(dns_text("::1"), &out[got])
            mut got = got + 1
        }
        mut r = got
        mut g_dns_err = ""
        return
    }
    mut got = dns_hosts(c, n, kind, out)
    if got > 0 {
        mut r = got
        mut g_dns_err = ""
        return
    }
    let a: i64 = 0
    let b: i64 = 0
    if kind != 6 {
        mut a = dns_ask(c, n, 1, out, 0)
        if a > 0 { mut got = a }
    }
    if kind != 4 && a != 0 - 1 && a != 0 - 3 {
        mut b = dns_ask(c, n, 28, out, got)
        if b > 0 { mut got = got + b }
    }
    mut r = got
    mut g_dns_err = ""
    if got == 0 {
        if a >= 0 && b >= 0 {
            mut g_dns_err = "the name has no address of this kind"
        } else {
            mut r = 0 - 2
            mut g_dns_err = "no answer from the name servers"
            if a == 0 - 1 || b == 0 - 1 {
                mut r = 0 - 1
                mut g_dns_err = "no such name"
            }
            if a == 0 - 3 || b == 0 - 3 {
                mut r = 0 - 3
                mut g_dns_err = "not a name"
            }
        }
    }
}

// === Records of other types: TXT, MX, PTR ===

let g_dns_count: i64 = 0    // how many records the answer of the last lookup of TXT, MX or PTR had

// A new slice of n bytes (memory of its own even when n is 0).
fn dns_new(n: i64) (r: [u8]) {
    let k: i64 = n
    if k < 1 { mut k = 1 }
    let b: [u8] = make([u8], k)
    mut r = b[0..n]
}

// The records of the type kind of name with c: the answer into m and
// their places into spots; as dns_exchange, with g_dns_err and
// g_dns_count.
fn dns_some(c: *DnsConf, name: [u8], kind: i64, m: [u8], spots: [i64]) (r: i64) {
    mut g_dns_count = 0
    mut r = 0 - 3
    mut g_dns_err = "not a name"
    let n: [u8] = name
    if n.len > 0 && n[n.len - 1] == 46 { mut n = n[0..n.len - 1] }
    if n.len == 0 { return }
    mut r = dns_exchange(c, n, kind, m, spots)
    mut g_dns_err = ""
    if r > 0 { mut g_dns_count = r }
    if r == 0 { mut g_dns_err = "the name has no record of this kind" }
    if r == 0 - 1 { mut g_dns_err = "no such name" }
    if r == 0 - 2 { mut g_dns_err = "no answer from the name servers" }
    if r == 0 - 3 { mut g_dns_err = "not a name" }
}

// The TXT records of name (RFC 1035, 3.3.14), each with its strings
// joined, as new slices into out: how many (out.len at most;
// g_dns_count says how many the answer had); 0 when the name has none,
// -1 no such name, -2 no answer now, -3 not a name.  The system's
// configuration; dns_free_all(out, n) gives the slices back.
fn dns_txt(name: string, out: [[u8]]) (r: i64) {
    let c: *DnsConf = dns_conf()
    mut r = dns_txt_with(c, dns_text(name), out)
    dns_conf_free(c)
}

// The same with the configuration c and the name as bytes.
fn dns_txt_with(c: *DnsConf, name: [u8], out: [[u8]]) (r: i64) {
    let m: [u8] = make([u8], 65535)
    let spots: [i64] = make([i64], 2 * out.len + 2)
    let n: i64 = dns_some(c, name, DNS_TXT, m, spots)
    mut r = n
    if n > 0 {
        mut r = 0
        for j in 0..n {
            if r < out.len && 2 * j + 1 < spots.len {
                let rd: i64 = spots[2 * j]
                let rl: i64 = spots[2 * j + 1]
                // the length of the strings together, then the strings
                let len: i64 = 0
                let p: i64 = rd
                while p < rd + rl {
                    let k: i64 = m[p]
                    if p + 1 + k > rd + rl { mut k = rd + rl - p - 1 }
                    mut len = len + k
                    mut p = p + 1 + k
                }
                let t: [u8] = dns_new(len)
                let at: i64 = 0
                mut p = rd
                while p < rd + rl {
                    let k: i64 = m[p]
                    if p + 1 + k > rd + rl { mut k = rd + rl - p - 1 }
                    for i in 0..k {
                        mut t[at + i] = m[p + 1 + i]
                    }
                    mut at = at + k
                    mut p = p + 1 + k
                }
                mut out[r] = t
                mut r = r + 1
            }
        }
    }
    free(m)
    free(spots)
}

// Gives back the n slices that dns_txt or dns_ptr put into out.
fn dns_free_all(out: [[u8]], n: i64) {
    for i in 0..n {
        free(out[i])
    }
}

// A mail exchanger: its preference (the lower, the sooner) and its name
// (empty for the null MX of RFC 7505, "."), a slice of its own.
struct DnsMx {
    pref: i64,
    name: [u8]
}

// The MX records of name (RFC 1035, 3.3.9) into out, the lowest
// preference first (in the order of the answer among equal ones): how
// many, as dns_txt.  dns_mx_free(out, n) gives the names back.
fn dns_mx(name: string, out: [DnsMx]) (r: i64) {
    let c: *DnsConf = dns_conf()
    mut r = dns_mx_with(c, dns_text(name), out)
    dns_conf_free(c)
}

// The same with the configuration c and the name as bytes.
fn dns_mx_with(c: *DnsConf, name: [u8], out: [DnsMx]) (r: i64) {
    let m: [u8] = make([u8], 65535)
    let spots: [i64] = make([i64], 2 * out.len + 2)
    let text: [u8] = make([u8], 256)
    let n: i64 = dns_some(c, name, DNS_MX, m, spots)
    mut r = n
    if n > 0 {
        mut r = 0
        for j in 0..n {
            if r < out.len && 2 * j + 1 < spots.len {
                let rd: i64 = spots[2 * j]
                let rl: i64 = spots[2 * j + 1]
                if rl >= 3 && dns_name(m[0..rd + rl], rd + 2, text) == rd + rl {
                    let t: [u8] = dns_new(g_dns_len)
                    for i in 0..g_dns_len {
                        mut t[i] = text[i]
                    }
                    let pref: i64 = m[rd] * 256 + m[rd + 1]
                    // in order of preference: after those not above it
                    let at: i64 = r
                    while at > 0 && out[at - 1].pref > pref {
                        mut out[at] = out[at - 1]
                        mut at = at - 1
                    }
                    mut out[at].pref = pref
                    mut out[at].name = t
                    mut r = r + 1
                }
            }
        }
    }
    free(m)
    free(spots)
    free(text)
}

// Gives back the names of the n exchangers that dns_mx put into out.
fn dns_mx_free(out: [DnsMx], n: i64) {
    for i in 0..n {
        free(out[i].name)
    }
}

// The name that holds the PTR records of the address a: d.c.b.a.in-addr.arpa
// for IPv4 (RFC 1035, 3.5), the 32 nibbles backwards and ip6.arpa for IPv6
// (RFC 3596), into out (73 bytes or more): its length.
fn dns_ptr_name(a: *NetIp, out: [u8]) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    let at: i64 = 0
    let tail: string = "ip6.arpa"
    if net_ip_is4(a) == 1 {
        mut tail = "in-addr.arpa"
        let i: i64 = 15
        while i >= 12 {
            let v: i64 = p[i]
            if v >= 100 {
                mut out[at] = u8(48 + v / 100)
                mut at = at + 1
            }
            if v >= 10 {
                mut out[at] = u8(48 + (v / 10) % 10)
                mut at = at + 1
            }
            mut out[at] = u8(48 + v % 10)
            mut out[at + 1] = 46
            mut at = at + 2
            mut i = i - 1
        }
    } else {
        let hex: string = "0123456789abcdef"
        let i: i64 = 15
        while i >= 0 {
            mut out[at] = u8(str_at(hex, p[i] & 15))
            mut out[at + 1] = 46
            mut out[at + 2] = u8(str_at(hex, p[i] >> 4))
            mut out[at + 3] = 46
            mut at = at + 4
            mut i = i - 1
        }
    }
    for i in 0..str_len(tail) {
        mut out[at + i] = u8(str_at(tail, i))
    }
    mut r = at + str_len(tail)
}

// The names of the address a, from its PTR records, as new slices into
// out: how many, as dns_txt.  The names are what the owner of the address
// says: before trusting one, look its addresses up and find a among them
// (as SPF does).
fn dns_ptr(a: *NetIp, out: [[u8]]) (r: i64) {
    let c: *DnsConf = dns_conf()
    mut r = dns_ptr_with(c, a, out)
    dns_conf_free(c)
}

// The same with the configuration c.
fn dns_ptr_with(c: *DnsConf, a: *NetIp, out: [[u8]]) (r: i64) {
    let m: [u8] = make([u8], 65535)
    let spots: [i64] = make([i64], 2 * out.len + 2)
    let text: [u8] = make([u8], 256)
    let qn: [u8] = make([u8], 80)
    let n: i64 = dns_some(c, qn[0..dns_ptr_name(a, qn)], DNS_PTR, m, spots)
    mut r = n
    if n > 0 {
        mut r = 0
        for j in 0..n {
            if r < out.len && 2 * j + 1 < spots.len {
                let rd: i64 = spots[2 * j]
                let rl: i64 = spots[2 * j + 1]
                if dns_name(m[0..rd + rl], rd, text) == rd + rl {
                    let t: [u8] = dns_new(g_dns_len)
                    for i in 0..g_dns_len {
                        mut t[i] = text[i]
                    }
                    mut out[r] = t
                    mut r = r + 1
                }
            }
        }
    }
    free(m)
    free(spots)
    free(text)
    free(qn)
}
