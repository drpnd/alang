// lib/tests/x509_test.al: lib/x509.al by commands on the standard input,
// one per line, certificates in the hex of their DER, for
// lib/tests/x509_check.py.  Each prints one line:
//
//   roots CERT...               the store of roots is these: how many parse
//   system                      the store is the system's roots: how many
//   check NOW HOST CERT...      x509_check of the chain for HOST at the
//                               time NOW (seconds since 1970, 0 the clock):
//                               0, or the number of what is wrong
//   parse CERT                  1 when it parses, else 0

import "lib/x509.al"
import "lib/tests/input.al"

// The certificates to the end of the line.
fn certs() (r: [[u8]]) {
    let list: [[u8]] = make([[u8]], 32)
    let n: i64 = 0
    while g_at < g_in.len && g_in[g_at] != '\n' && n < 32 {
        let b: [u8] = bytes()
        if b.len > 0 {
            mut list[n] = b
            mut n = n + 1
        }
    }
    mut r = list[0..n]
}

fn main() (r: i64) {
    let cap: i64 = 1 << 24
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = os_read(0, g_in[n..cap])
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let s: *X509Store = x509_store()
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "roots") {
            mut s = x509_store()
            let list: [[u8]] = certs()
            let got: i64 = 0
            for i in 0..list.len {
                if x509_store_add(s, list[i]) { mut got = got + 1 }
            }
            println(got)
        }
        if is(c, "system") {
            mut s = x509_store()
            println(x509_system_roots(s))
        }
        if is(c, "check") {
            let now: i64 = num()
            let host: [u8] = word()
            let list: [[u8]] = certs()
            println(x509_check(s, list, host, now))
        }
        if is(c, "parse") {
            let one: *X509 = make(X509)
            if x509_parse(bytes(), one) { println(1) } else { println(0) }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
