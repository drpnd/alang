// What a signature leaves in memory (request 34): after an Ed25519 and an
// ML-DSA-65 signature, the stack below the caller holds neither the
// secret of the Ed25519 key, nor rho'' of ML-DSA (H(K || rnd || mu)), nor
// the bytes of one of its masks y, nor the seed rho' of its secret
// vectors.  Prints a line for each that is found and "N of N checks
// passed".  lib/tests/run.sh wipe runs it.

import "lib/ed25519.al"
import "lib/mldsa.al"
import "lib/sha3.al"

let g_checks: i64 = 0
let g_failed: i64 = 0

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(__str_cat("FAIL: ", name))
    }
}

// Whether the n bytes at p are in the 256 KiB below the place here.
fn below(here: i64, p: i64, n: i64) (found: bool)
{
    mut found = false
    let from = here - 262144
    let at = from
    while !found && at + n <= here {
        if __byte_load(at, 0) == __byte_load(p, 0) {
            let same = true
            let i = 1
            while same && i < n {
                if __byte_load(at, i) != __byte_load(p, i) { mut same = false }
                mut i = i + 1
            }
            if same { mut found = true }
        }
        mut at = at + 1
    }
}

fn main() (r: i64)
{
    let here = __alloca(8)
    let e = 0
    // what is looked for, made before the signatures, whose stack the
    // making would write over
    let secret: [u8] = make([u8], 32)
    for i in 0..32 { mut secret[i] = 0xa0 + i }
    let msg: [u8] = make([u8], 100)
    let seed: [u8] = make([u8], 32)
    for i in 0..32 { mut seed[i] = 0x51 + i }
    // rho, rho' and K of the seed: H(xi || 6 || 5, 128)
    let x: [u8] = make([u8], 34)
    for i in 0..32 { mut x[i] = seed[i] }
    mut x[32] = 6
    mut x[33] = 5
    let rr: [u8] = make([u8], 128)
    mut e = shake256(x, rr)
    let mpk: [u8] = make([u8], 1952)
    let msk: [u8] = make([u8], 4032)
    let rnd: [u8] = make([u8], 32)
    for i in 0..32 { mut rnd[i] = 0x77 ^ i }
    let ctx: [u8] = make([u8], 0)
    let msig: [u8] = make([u8], 3309)
    let sig: [u8] = make([u8], 64)
    let sig2: [u8] = make([u8], 64)
    let pk: [u8] = make([u8], 32)

    // Ed25519: sha512 had the secret in its state
    mut e = ed25519_public(pk, secret)
    check("the secret of Ed25519 is not left on the stack (public)", !below(here, public(secret.ptr), 32))
    mut e = ed25519_sign(sig, secret, msg)
    check("the secret of Ed25519 is not left on the stack", !below(here, public(secret.ptr), 32))
    mut e = ed25519_sign_pk(sig2, pk, secret, msg)
    check("nor after ed25519_sign_pk", !below(here, public(secret.ptr), 32))

    // ML-DSA-65: the keys
    mut e = mldsa_keys(seed, mpk, msk)
    check("the seed rho' of the secret vectors is not left (keys)", !below(here, public(rr.ptr + 32), 64))
    // mu = H(tr || 0 || 0 || msg), rho'' = H(K || rnd || mu), and the
    // masks y of the tries: the 640 bytes of H(rho'' || counter), of the
    // first 200 counters (the first 32 bytes of each)
    let m2: [u8] = make([u8], 64 + 2 + msg.len)
    for i in 0..64 { mut m2[i] = msk[64 + i] }
    for i in 0..msg.len { mut m2[66 + i] = msg[i] }
    let mu: [u8] = make([u8], 64)
    mut e = shake256(m2, mu)
    let k: [u8] = make([u8], 128)
    for i in 0..32 { mut k[i] = msk[32 + i] }
    for i in 0..32 { mut k[32 + i] = rnd[i] }
    for i in 0..64 { mut k[64 + i] = mu[i] }
    let rho2: [u8] = make([u8], 64)
    mut e = shake256(k, rho2)
    let s: [u8] = make([u8], 66)
    for i in 0..64 { mut s[i] = rho2[i] }
    let y: [u8] = make([u8], 640)
    let ys: [u8] = make([u8], 200 * 32)
    for kappa in 0..200 {
        mut s[64] = kappa & 255
        mut s[65] = kappa >> 8
        mut e = shake256(s, y)
        for i in 0..32 { mut ys[kappa * 32 + i] = y[i] }
    }
    // the signature, and at once the look
    mut e = mldsa_sign(msig, msk, msg, ctx, rnd)
    let any = false
    for kappa in 0..200 {
        if below(here, public(ys.ptr + kappa * 32), 32) { mut any = true }
    }
    check("no mask y is left on the stack", !any)
    check("rho'' is not left on the stack", !below(here, public(rho2.ptr), 64))
    check("nor rho' (sign)", !below(here, public(rr.ptr + 32), 64))
    check("a signature of ML-DSA-65", e == 0 && mldsa_verify(mpk, msg, ctx, msig) == 1)
    print(g_checks - g_failed)
    print(" of ")
    print(g_checks)
    println(" checks passed")
    mut r = 0
    if g_failed > 0 { mut r = 1 }
}
