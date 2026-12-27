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
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 22)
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
