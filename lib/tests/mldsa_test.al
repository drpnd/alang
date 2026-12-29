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
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 23)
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
            // the hash of the secret key, which the test compares
            mut e = line(public(d))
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
