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
//   signpk SECRET A M        the signature of A || M and the public key
//                            (ed25519_sign2_pk), on one line
//   verify PK M SIG          1 or 0
//   verify2 PK A M SIG       1 or 0

import "lib/ed25519.al"
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 20)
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
            if same == 1 { mut e = line_dash(d) } else { println("pieces differ") }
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
            if same == 1 { mut e = line_dash(d) } else { println("pieces differ") }
        }
        if is(c, "hmac384") {
            let key: [u8] = bytes()
            let m: [u8] = bytes()
            let d: [u8] = make([u8], 48)
            mut e = hmac_sha384(key, m, d)
            mut e = line_dash(d)
        }
        if is(c, "public") {
            let pk: [u8] = make([u8], 32)
            mut e = ed25519_public(pk, bytes())
            mut e = line_dash(pk)
        }
        if is(c, "sign") {
            let sig: [u8] = make([u8], 64)
            let secret: [u8] = bytes()
            mut e = ed25519_sign(sig, secret, bytes())
            mut e = line_dash(sig)
        }
        if is(c, "sign2") {
            let sig: [u8] = make([u8], 64)
            let secret: [u8] = bytes()
            let a: [u8] = bytes()
            mut e = ed25519_sign2(sig, secret, a, bytes())
            mut e = line_dash(sig)
        }
        if is(c, "signpk") {
            let both: [u8] = make([u8], 96)
            let secret: [u8] = bytes()
            let a: [u8] = bytes()
            mut e = ed25519_sign2_pk(both[0..64], both[64..96], secret, a, bytes())
            mut e = line_dash(both)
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
