// lib/tests/ed25519_test.al: lib/sha512.al and lib/ed25519.al by commands on
// the standard input, one per line, the bytes in hex ("-" for none), for
// lib/tests/ed25519_check.py.  Each prints one line:
//
//   sha512 M                 the digest of M, at once and in two pieces
//   sha384 M                 the same with SHA-384
//   hmac384 K M              HMAC-SHA384 of M under the key K
//   public SECRET            the public key
//   sign SECRET M            the signature of M
//   sign2 SECRET A M         the signature of A || M
//   verify PK M SIG          1 or 0
//   verify2 PK A M SIG       1 or 0

import "lib/ed25519.al"

let g_in: [u8]
let g_at: i64 = 0

// The next word of the input, or a slice of length 0 at the end of a line.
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

// The bytes of the next word, written in hex.
fn bytes() (r: [u8]) {
    let w: [u8] = word()
    let n: i64 = w.len / 2
    if w.len == 1 { mut n = 0 }
    mut r = make([u8], n)
    for i in 0..n {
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
    if p.len == 0 { mut out[0] = 45 }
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
        if is(c, "sha512") {
            let m: [u8] = bytes()
            let d: [u8] = make([u8], 64)
            let d2: [u8] = make([u8], 64)
            mut e = sha512(m, d)
            let st: i64 = __alloca(sha512_size())
            mut e = sha512_init(st)
            mut e = sha512_add(st, m.ptr, m.len / 3)
            mut e = sha512_add(st, m.ptr + m.len / 3, m.len - m.len / 3)
            mut e = sha512_end(st, d2.ptr)
            let same: i64 = 1
            for i in 0..64 {
                if d[i] != d2[i] { mut same = 0 }
            }
            if same == 1 { mut e = line(d) } else { println("pieces differ") }
        }
        if is(c, "sha384") {
            let m: [u8] = bytes()
            let d: [u8] = make([u8], 48)
            let d2: [u8] = make([u8], 48)
            mut e = sha384(m, d)
            let st: i64 = __alloca(sha512_size())
            mut e = sha384_init(st)
            mut e = sha512_add(st, m.ptr, m.len / 3)
            mut e = sha512_add(st, m.ptr + m.len / 3, m.len - m.len / 3)
            mut e = sha384_end(st, d2.ptr)
            let same: i64 = 1
            for i in 0..48 {
                if d[i] != d2[i] { mut same = 0 }
            }
            if same == 1 { mut e = line(d) } else { println("pieces differ") }
        }
        if is(c, "hmac384") {
            let key: [u8] = bytes()
            let m: [u8] = bytes()
            let d: [u8] = make([u8], 48)
            mut e = hmac_sha384(key, m, d)
            mut e = line(d)
        }
        if is(c, "public") {
            let pk: [u8] = make([u8], 32)
            mut e = ed25519_public(pk, bytes())
            mut e = line(pk)
        }
        if is(c, "sign") {
            let sig: [u8] = make([u8], 64)
            let secret: [u8] = bytes()
            mut e = ed25519_sign(sig, secret, bytes())
            mut e = line(sig)
        }
        if is(c, "sign2") {
            let sig: [u8] = make([u8], 64)
            let secret: [u8] = bytes()
            let a: [u8] = bytes()
            mut e = ed25519_sign2(sig, secret, a, bytes())
            mut e = line(sig)
        }
        if is(c, "verify") {
            let pk: [u8] = bytes()
            let m: [u8] = bytes()
            println(ed25519_verify(pk, m, bytes()))
        }
        if is(c, "verify2") {
            let pk: [u8] = bytes()
            let a: [u8] = bytes()
            let m: [u8] = bytes()
            println(ed25519_verify2(pk, a, m, bytes()))
        }
        // the rest of the line
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
