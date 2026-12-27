// lib/tests/p256_test.al: lib/p256.al by commands on the standard input,
// one per line, the bytes in hex, for lib/tests/p256_check.py.  Each
// prints one line:
//
//   public D            the public key of the secret D (65 bytes)
//   sign D H            the signature of the digest H (64 bytes)
//   verify PK H SIG     1 or 0
//   ecdh D Q            the x of [D] Q (32 bytes), or 0 when Q is no point

import "lib/p256.al"
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 20)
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
