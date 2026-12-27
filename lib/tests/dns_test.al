// lib/tests/dns_test.al: lib/dns.al by commands on the standard input, one
// per line, for lib/tests/dns_check.py.  Each prints one line: the
// result of dns_lookup and the addresses as text.
//
//   conf TEXT...                the configuration is this text of a
//                               resolv.conf, "|" for the ends of lines
//   system                      the configuration of the system
//   lookup KIND NAME            dns_lookup_with of NAME (KIND 0, 4 or 6)
//   txt MAX NAME                dns_txt_with into MAX places: the result,
//                               g_dns_count and each record in hex
//   mx MAX NAME                 dns_mx_with: the result, g_dns_count and
//                               PREF:NAME of each
//   ptr ADDRESS                 dns_ptr_with: the result and the names
//   servers                     the servers and the time-out

import "lib/dns.al"
import "lib/str.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 87 }
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn line(p: [u8]) (r: i64) {
    let out: [u8] = make([u8], p.len * 2 + 2)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + 48 + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + 48 + ((v & 15) / 10) * 39
    }
    __print_str_ln(out.ptr)
    free(out)
    mut r = 0
}

// The bytes p in hex (empty: "-").
fn hex(p: [u8]) {
    if p.len == 0 { print("-") }
    let out: [u8] = make([u8], p.len * 2 + 1)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = u8((v >> 4) + 48 + ((v >> 4) / 10) * 39)
        mut out[i * 2 + 1] = u8((v & 15) + 48 + ((v & 15) / 10) * 39)
    }
    mut out[p.len * 2] = 0
    __print_str(out.ptr)
    free(out)
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - '0'
    }
}

fn main() (r: i64) {
    let cap: i64 = 1 << 20
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let c: *DnsConf = dns_conf()
    let out: [NetIp] = make([NetIp], 16)
    let text: [u8] = make([u8], 64)
    while g_at < g_in.len {
        let w: [u8] = word()
        if is(w, "conf") {
            let s: i64 = g_at
            while g_at < g_in.len && g_in[g_at] != '\n' {
                if g_in[g_at] == '|' { mut g_in[g_at] = 10 }
                mut g_at = g_at + 1
            }
            mut c = dns_conf_text(g_in[s..g_at])
            println(c.count)
            // the end of the line is passed over below
            mut g_at = g_at - 1
            mut g_in[g_at] = 32
        }
        if is(w, "system") {
            mut c = dns_conf()
            println(c.count)
        }
        if is(w, "servers") {
            for i in 0..c.count {
                let tn: i64 = net_ip_text(&c.servers[i], text)
                __print_str(str_from(text[0..tn]))
                print(" ")
            }
            print(c.timeout)
            print(" ")
            print(c.attempts)
            print(" ")
            println(c.port)
        }
        if is(w, "lookup") {
            let kind: i64 = num()
            let name: [u8] = word()
            let got: i64 = dns_lookup_with(c, name, kind, out)
            print(got)
            for i in 0..got {
                let tn: i64 = net_ip_text(&out[i], text)
                print(" ")
                __print_str(str_from(text[0..tn]))
            }
            println("")
        }
        if is(w, "txt") {
            let max: i64 = num()
            let name: [u8] = word()
            let texts: [[u8]] = make([[u8]], max)
            let got: i64 = dns_txt_with(c, name, texts)
            print(got)
            print(" ")
            print(g_dns_count)
            for i in 0..got {
                print(" ")
                hex(texts[i])
            }
            println("")
            if got > 0 { dns_free_all(texts, got) }
            free(texts)
        }
        if is(w, "mx") {
            let max: i64 = num()
            let name: [u8] = word()
            let mx: [DnsMx] = make([DnsMx], max)
            let got: i64 = dns_mx_with(c, name, mx)
            print(got)
            print(" ")
            print(g_dns_count)
            for i in 0..got {
                print(" ")
                print(mx[i].pref)
                print(":")
                __print_str(str_from(mx[i].name))
            }
            println("")
            if got > 0 { dns_mx_free(mx, got) }
            free(mx)
        }
        if is(w, "ptr") {
            let a: *NetIp = make(NetIp)
            let parsed: i64 = net_ip_parse(word(), a)
            let names: [[u8]] = make([[u8]], 8)
            let got: i64 = dns_ptr_with(c, a, names)
            print(got)
            for i in 0..got {
                print(" ")
                __print_str(str_from(names[i]))
            }
            println("")
            if got > 0 { dns_free_all(names, got) }
            free(names)
            free(a)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
