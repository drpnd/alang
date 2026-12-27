// lib/tests/pubkey_test.al: lib/bigint.al, lib/rsa.al and lib/p384.al by
// commands on the standard input, one per line, the bytes in hex ("-" for
// none), for lib/tests/pubkey_check.py.  Each prints one line:
//
//   modexp M X E                X^E modulo M (as many bytes as M)
//   pkcs1 H N E DIGEST SIG      1 or 0: RSA PKCS #1 v1.5 with the hash H
//   pss H SALT N E DIGEST SIG   1 or 0: RSA-PSS, a salt of SALT bytes (-1:
//                               any)
//   p384 PK DIGEST SIG          1 or 0: ECDSA on P-384

import "lib/rsa.al"
import "lib/p384.al"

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

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    let neg: bool = w.len > 0 && w[0] == '-'
    for i in 0..w.len {
        if w[i] != '-' { mut r = r * 10 + w[i] - '0' }
    }
    if neg { mut r = 0 - r }
}

fn main() (r: i64) {
    let cap: i64 = 1 << 22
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
        if is(c, "modexp") {
            let mb: [u8] = bytes()
            let xb: [u8] = bytes()
            let eb: [u8] = bytes()
            let d: i64 = (mb.len + 3) / 4
            let m: [i64] = bn_new(d)
            let x: [i64] = bn_new(d)
            let y: [i64] = bn_new(d)
            mut e = bn_from_bytes(mb, m)
            mut e = bn_from_bytes(xb, x)
            let ctx: *BnMod = bn_mod_new(m)
            mut e = bn_mod_exp(ctx, x, eb, y)
            let out: [u8] = make([u8], mb.len)
            mut e = bn_to_bytes(y, out)
            mut e = line(out)
        }
        if is(c, "pkcs1") {
            let h: i64 = num()
            let nb: [u8] = bytes()
            let eb: [u8] = bytes()
            let dg: [u8] = bytes()
            let sig: [u8] = bytes()
            if rsa_verify_pkcs1(nb, eb, h, dg, sig) { println(1) } else { println(0) }
        }
        if is(c, "pss") {
            let h: i64 = num()
            let salt: i64 = num()
            let nb: [u8] = bytes()
            let eb: [u8] = bytes()
            let dg: [u8] = bytes()
            let sig: [u8] = bytes()
            if rsa_verify_pss(nb, eb, h, dg, sig, salt) { println(1) } else { println(0) }
        }
        if is(c, "p384") {
            let pk: [u8] = bytes()
            let dg: [u8] = bytes()
            let sig: [u8] = bytes()
            if p384_verify(pk, dg, sig) { println(1) } else { println(0) }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
