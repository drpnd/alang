// lib/tests/p384_test.al: the keys and signatures of lib/p384.al by
// commands on the standard input, one per line, the bytes in hex, for
// lib/tests/p384_check.py.  Each prints one line:
//
//   public D            the public key of the secret D (97 bytes), or -1
//   sign D H            the signature of the digest H (96 bytes), or -1
//   verify PK H SIG     1 or 0

import "lib/p384.al"
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 20)
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "public") {
            let pk: [u8] = make([u8], 97)
            if p384_public(pk, bytes()) == 0 { mut e = line(pk) } else { println(-1) }
        }
        if is(c, "sign") {
            let sig: [u8] = make([u8], 96)
            let d: [u8] = bytes()
            if p384_sign(sig, d, bytes()) == 0 { mut e = line(sig) } else { println(-1) }
        }
        if is(c, "verify") {
            let pk: [u8] = bytes()
            let h: [u8] = bytes()
            if p384_verify(pk, h, bytes()) { println(1) } else { println(0) }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
