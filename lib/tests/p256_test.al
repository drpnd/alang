// lib/tests/p256_test.al: lib/p256.al by commands on the standard input,
// one per line, the bytes in hex, for lib/tests/p256_check.py.  Each
// prints one line:
//
//   public D            the public key of the secret D (65 bytes)
//   sign D H            the signature of the digest H (64 bytes)
//   verify PK H SIG     1 or 0
//   ecdh D Q            the x of [D] Q (32 bytes), or 0 when Q is no point

import "lib/p256.al"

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

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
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
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "public") {
            let pk: [u8] = make([u8], 65)
            mut e = p256_public(pk, bytes())
            mut e = line(pk)
        }
        if is(c, "sign") {
            let sig: [u8] = make([u8], 64)
            let d: [u8] = bytes()
            mut e = p256_sign(sig, d, bytes())
            mut e = line(sig)
        }
        if is(c, "ecdh") {
            let out: [u8] = make([u8], 32)
            let d: [u8] = bytes()
            let q: [u8] = bytes()
            if q.len == 65 && p256_ecdh_at(out.ptr, d.ptr, q.ptr) == 1 {
                mut e = line(out)
            } else {
                println(0)
            }
        }
        if is(c, "verify") {
            let pk: [u8] = bytes()
            let h: [u8] = bytes()
            println(p256_verify(pk, h, bytes()))
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
