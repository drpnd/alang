// lib/tests/mldsa_test.al: lib/mldsa.al by commands on the standard input,
// one per line, the bytes in hex ("-" for none), for
// lib/tests/mldsa_check.py.  Each prints one line:
//
//   keys SEED                  the public key of the seed, and the SHA-256 of
//                              the secret key
//   sign SEED MSG CTX RND      the signature with the key of the seed
//   verify PK MSG CTX SIG      1 or 0

import "lib/mldsa.al"
import "lib/sha256.al"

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
    if w.len == 1 { mut r = make([u8], 0) }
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

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

fn main() (r: i64) {
    let cap: i64 = 1 << 23
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        let pk: [u8] = make([u8], 1952)
        let sk: [u8] = make([u8], 4032)
        if is(c, "keys") {
            mut e = mldsa_keys(bytes(), pk, sk)
            mut e = line(pk)
            let d: [u8] = make([u8], 32)
            mut e = sha256(sk, d)
            mut e = line(d)
        }
        if is(c, "sign") {
            mut e = mldsa_keys(bytes(), pk, sk)
            let m: [u8] = bytes()
            let ctx: [u8] = bytes()
            let sig: [u8] = make([u8], 3309)
            mut e = mldsa_sign(sig, sk, m, ctx, bytes())
            mut e = line(sig)
        }
        if is(c, "verify") {
            let p: [u8] = bytes()
            let m: [u8] = bytes()
            let ctx: [u8] = bytes()
            println(mldsa_verify(p, m, ctx, bytes()))
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
