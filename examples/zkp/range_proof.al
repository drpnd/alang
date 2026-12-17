// examples/zkp/range_proof.al: a proof that a hidden number v lies in
// 0 .. 2^n - 1, for one who sees only a commitment to v.
//
//   range_proof demo                       commitments, proofs and cheats
//   range_proof prove VALUE BITS           C, its blinding r and a proof
//   range_proof forge VALUE BITS           the same from a prover that
//                                          cheats on a VALUE of 2^BITS or
//                                          more
//   range_proof verify BITS C PROOF        "valid" (status 0) or
//                                          "invalid" (status 1)
//
// The commitment is Pedersen's, C = v B + r H with a random scalar r.  It
// hides v: for every v, C is a uniformly random point.  It binds the
// prover to v: to open C as another v' it would need log_B H, which
// nobody knows (group.al makes H from a hash).  Commitments add up:
// C(v, r) + C(v', r') = C(v + v', r + r').
//
// The proof:
//
// - v = b_0 + 2 b_1 + ... + 2^(n-1) b_(n-1), and a commitment to each
//   bit, C_i = b_i B + r_i H, where r_0 + 2 r_1 + ... + 2^(n-1) r_(n-1)
//   = r.  Then C_0 + 2 C_1 + ... + 2^(n-1) C_(n-1) = C, which the
//   verifier checks.
// - For each bit, a proof that C_i is a commitment to 0 or to 1 that
//   does not tell which (an OR proof, Cramer, Damgard and Schoenmakers
//   1994): either C_i = r_i H (b_i = 0) or C_i - B = r_i H (b_i = 1),
//   so it knows the logarithm of P0 = C_i or of P1 = C_i - B to the base
//   H.  These are two Schnorr proofs (schnorr.al) whose challenges
//   c0 + c1 add up to the challenge c of the verifier.  The prover makes
//   the one that it cannot prove with the simulator (c and s first,
//   then R = s H - c P), and proves the other one with the rest of c.
//   Since c comes after both R, it can simulate only one of the two.
// - Fiat-Shamir: c is the hash of n, C and every C_i, R0_i and R1_i.
//
// A proof is 192 bytes for each bit: C_i, R0_i, R1_i, c0_i, s0_i and
// s1_i (c1_i = c - c0_i).  Bulletproofs (Bunz and others, 2018) prove
// the same with 2 log2(n) + 9 numbers instead of 6 n, with more algebra.
//
// An example to learn from, not reviewed cryptography (group.al).

import "examples/zkp/group.al"

// The commitment v B + r H into p.
fn commit(p: [i64], v: i64, r: [i64]) (r2: i64) {
    let t: [i64] = view([i64], __alloca(320), 40)
    let vs: [i64] = view([i64], __alloca(64), 8)
    mut r2 = sc_set(vs, v)
    mut r2 = pt_mul_base(p, vs)
    mut r2 = pt_mul(t, g_hgen, r)
    mut r2 = pt_add(p, p, t)
}

// 1 when s H = R + c P: the check of a Schnorr proof that one knows the
// logarithm of P to the base H.
fn sigma_check(p: [i64], rp: [i64], c: [i64], s: [i64]) (r: i64) {
    let left: [i64] = view([i64], __alloca(320), 40)
    let right: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul(left, g_hgen, s)
    mut r = pt_mul(right, p, c)
    mut r = pt_add(right, right, rp)
    mut r = pt_eq(left, right)
}

// R = s H - c P: what the simulator commits to for a challenge c and a
// response s that it picked.
fn simulate(rp: [i64], p: [i64], c: [i64], s: [i64]) (r: i64) {
    let t: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul(rp, g_hgen, s)
    mut r = pt_mul(t, p, c)
    mut r = pt_sub(rp, rp, t)
}

// === The prover ===

// A proof (192 n bytes) that the commitment to v, which it writes into
// com with its blinding r into blind, is of a number of n bits.  Digit i
// is bit i of v, but the highest is v >> (n - 1): when v is 2^n or more
// that digit is neither 0 nor 1, and the prover cheats.
fn range_prove(proof: [u8], com: [u8], blind: [i64], v: i64, n: i64) (r: i64) {
    let m: i64 = __alloca(1600)
    let cp: [i64] = view([i64], m, 40)      // C
    let ci: [i64] = view([i64], m + 320, 40)  // C_i
    let p1: [i64] = view([i64], m + 640, 40)  // C_i - B
    let rp: [i64] = view([i64], m + 960, 40)
    let t: [i64] = view([i64], m + 1280, 40)
    let c: [i64] = sc_new()
    let acc: [i64] = sc_new()
    // for each bit: r_i, k_i, c0_i, s0_i, c1_i, s1_i
    let rs: [i64] = make([i64], 8 * n)
    let ks: [i64] = make([i64], 8 * n)
    let c0: [i64] = make([i64], 8 * n)
    let s0: [i64] = make([i64], 8 * n)
    let c1: [i64] = make([i64], 8 * n)
    let s1: [i64] = make([i64], 8 * n)
    mut r = sc_random(blind)
    mut r = commit(cp, v, blind)
    mut r = pt_bytes(com, cp)
    // r_1 .. r_(n-1) at random, r_0 = r - 2 r_1 - ... - 2^(n-1) r_(n-1)
    mut r = sc_set(acc, 0)
    let i: i64 = n - 1
    while i >= 1 {
        mut r = sc_random(rs[8 * i..8 * i + 8])
        mut r = sc_add(acc, acc, acc)
        mut r = sc_add(acc, acc, rs[8 * i..8 * i + 8])
        mut i = i - 1
    }
    mut r = sc_add(acc, acc, acc)
    mut r = sc_sub(rs[0..8], blind, acc)
    let tr: i64 = tr_new("alang zkp: range")
    mut r = tr_number(tr, n)
    mut r = buf_add(tr, com)
    for j in 0..n {
        let b: i64 = (v >> j) & 1
        if j == n - 1 {
            mut b = v >> j
        }
        let q: [u8] = proof[192 * j..192 * j + 192]
        let rj: [i64] = rs[8 * j..8 * j + 8]
        let kj: [i64] = ks[8 * j..8 * j + 8]
        // C_i = b B + r_i H, P1 = C_i - B
        mut r = commit(ci, b, rj)
        mut r = pt_sub(p1, ci, g_base)
        mut r = pt_bytes(q[0..32], ci)
        mut r = sc_random(kj)
        mut r = sc_random(c0[8 * j..8 * j + 8])
        mut r = sc_random(s0[8 * j..8 * j + 8])
        mut r = sc_random(c1[8 * j..8 * j + 8])
        mut r = sc_random(s1[8 * j..8 * j + 8])
        // R0: k H when b is 0, else simulated
        if b == 0 {
            mut r = pt_mul(rp, g_hgen, kj)
        } else {
            mut r = simulate(rp, ci, c0[8 * j..8 * j + 8], s0[8 * j..8 * j + 8])
        }
        mut r = pt_bytes(q[32..64], rp)
        // R1: k H when b is 1, else simulated
        if b == 1 {
            mut r = pt_mul(rp, g_hgen, kj)
        } else {
            mut r = simulate(rp, p1, c1[8 * j..8 * j + 8], s1[8 * j..8 * j + 8])
        }
        mut r = pt_bytes(q[64..96], rp)
        mut r = buf_add(tr, q[0..96])
    }
    mut r = tr_challenge(c, tr)
    // the responses: the branch that is true gets the rest of c
    for j in 0..n {
        let b: i64 = (v >> j) & 1
        if j == n - 1 {
            mut b = v >> j
        }
        let q: [u8] = proof[192 * j..192 * j + 192]
        let rj: [i64] = rs[8 * j..8 * j + 8]
        let kj: [i64] = ks[8 * j..8 * j + 8]
        let c0j: [i64] = c0[8 * j..8 * j + 8]
        let s0j: [i64] = s0[8 * j..8 * j + 8]
        let s1j: [i64] = s1[8 * j..8 * j + 8]
        if b == 0 {
            // c0 = c - c1, s0 = k + c0 r_i
            mut r = sc_sub(c0j, c, c1[8 * j..8 * j + 8])
            mut r = sc_mul(s0j, c0j, rj)
            mut r = sc_add(s0j, s0j, kj)
        }
        if b == 1 {
            // c1 = c - c0, s1 = k + c1 r_i
            mut r = sc_sub(acc, c, c0j)
            mut r = sc_mul(s1j, acc, rj)
            mut r = sc_add(s1j, s1j, kj)
        }
        // a digit of 2 or more: both branches were simulated, and
        // c0 + c1 = c holds only by a chance of 1 in l
        mut r = sc_bytes(q[96..128], c0j)
        mut r = sc_bytes(q[128..160], s0j)
        mut r = sc_bytes(q[160..192], s1j)
    }
    mut r = 0
}

// === The verifier ===

// 1 when proof shows that the commitment com (32 bytes) is to a number
// of n bits (1 to 64).
fn range_verify(com: [u8], proof: [u8], n: i64) (r: i64) {
    let m: i64 = __alloca(1600)
    let cp: [i64] = view([i64], m, 40)
    let ci: [i64] = view([i64], m + 320, 40)
    let r0: [i64] = view([i64], m + 640, 40)
    let r1: [i64] = view([i64], m + 960, 40)
    let sum: [i64] = view([i64], m + 1280, 40)
    let c: [i64] = sc_new()
    let c0: [i64] = sc_new()
    let c1: [i64] = sc_new()
    let s0: [i64] = sc_new()
    let s1: [i64] = sc_new()
    mut r = 0
    if n >= 1 && n <= 64 && com.len == 32 && proof.len == 192 * n {
        mut r = pt_read(cp, com)
    }
    if r == 1 {
        // the challenge, from the bytes as they are
        let tr: i64 = tr_new("alang zkp: range")
        let e: i64 = tr_number(tr, n)
        mut e = buf_add(tr, com)
        for j in 0..n {
            mut e = buf_add(tr, proof[192 * j..192 * j + 96])
        }
        mut e = tr_challenge(c, tr)
        // from the highest bit, so that sum ends as the sum of 2^i C_i
        mut e = pt_zero(sum)
        let j: i64 = n - 1
        while j >= 0 {
            let q: [u8] = proof[192 * j..192 * j + 192]
            mut r = r & pt_read(ci, q[0..32]) & pt_read(r0, q[32..64]) & pt_read(r1, q[64..96])
            mut r = r & sc_read(c0, q[96..128]) & sc_read(s0, q[128..160]) & sc_read(s1, q[160..192])
            mut e = pt_add(sum, sum, sum)
            mut e = pt_add(sum, sum, ci)
            // C_i = r_i H, or C_i - B = r_i H
            mut e = sc_sub(c1, c, c0)
            mut r = r & sigma_check(ci, r0, c0, s0)
            mut e = pt_sub(ci, ci, g_base)
            mut r = r & sigma_check(ci, r1, c1, s1)
            mut j = j - 1
        }
        mut r = r & pt_eq(sum, cp)
    }
}

// === The demo ===

fn line(label: string, p: [u8]) (r: i64) {
    let b: i64 = new_buf()
    mut r = buf_str(b, label)
    mut r = hex_add(b, p)
    mut r = say(b)
    mut r = buf_free(b)
}

fn verdict(label: string, ok: i64) (r: i64) {
    let b: i64 = new_buf()
    mut r = buf_str(b, label)
    if ok == 1 {
        mut r = buf_str(b, "valid")
    } else {
        mut r = buf_str(b, "invalid")
    }
    mut r = say(b)
    mut r = buf_free(b)
}

fn demo() (r: i64) {
    let a: [i64] = pt_new()
    let b: [i64] = pt_new()
    let s: [i64] = pt_new()
    let ra: [i64] = sc_new()
    let rb: [i64] = sc_new()
    let bytes: [u8] = make([u8], 32)
    let com: [u8] = make([u8], 32)
    let proof: [u8] = make([u8], 192 * 8)
    __print_str_ln("Range proofs: Pedersen commitments and an OR proof for each bit")
    __print_str_ln("")
    __print_str_ln("1. A commitment C = v B + r H hides v: two commitments to 5")
    mut r = sc_random(ra)
    mut r = commit(a, 5, ra)
    mut r = pt_bytes(bytes, a)
    mut r = line("   C  = ", bytes)
    mut r = sc_random(rb)
    mut r = commit(b, 5, rb)
    mut r = pt_bytes(bytes, b)
    mut r = line("   C' = ", bytes)
    __print_str_ln("   and they add up: C(5, r) + C(7, r') = C(12, r + r')")
    mut r = commit(b, 7, rb)
    mut r = pt_add(s, a, b)
    mut r = sc_add(ra, ra, rb)
    mut r = commit(a, 12, ra)
    if pt_eq(s, a) == 1 {
        __print_str_ln("   the same point")
    } else {
        __print_str_ln("   not the same point")
    }
    __print_str_ln("")

    __print_str_ln("2. A proof that the number in C is from 0 to 255 (8 bits, 1536 bytes)")
    mut r = range_prove(proof, com, ra, 200, 8)
    mut r = line("   C = ", com)
    mut r = verdict("   v = 200: ", range_verify(com, proof, 8))
    mut r = range_prove(proof, com, ra, 0, 8)
    mut r = verdict("   v = 0: ", range_verify(com, proof, 8))
    mut r = range_prove(proof, com, ra, 255, 8)
    mut r = verdict("   v = 255: ", range_verify(com, proof, 8))
    __print_str_ln("")

    __print_str_ln("3. A prover that cheats: v = 256 = 2 * 2^7, a digit 2 where a bit")
    __print_str_ln("   should be; it can only simulate both halves of that OR proof.")
    mut r = range_prove(proof, com, ra, 256, 8)
    mut r = verdict("   v = 256: ", range_verify(com, proof, 8))
    mut r = range_prove(proof, com, ra, 383, 8)
    mut r = verdict("   v = 383: ", range_verify(com, proof, 8))
    __print_str_ln("")

    __print_str_ln("4. A proof is for its commitment and its bits alone.")
    mut r = range_prove(proof, com, ra, 77, 8)
    mut r = verdict("   v = 77: ", range_verify(com, proof, 8))
    mut proof[192 * 3 + 100] = proof[192 * 3 + 100] ^ 4
    mut r = verdict("   a bit of c0 of bit 3 changed: ", range_verify(com, proof, 8))
    mut proof[192 * 3 + 100] = proof[192 * 3 + 100] ^ 4
    mut r = verdict("   checked as a proof of 7 bits: ", range_verify(com, proof[0..192 * 7], 7))
    mut r = commit(a, 78, ra)
    mut r = pt_bytes(bytes, a)
    mut r = verdict("   for a commitment to 78: ", range_verify(bytes, proof, 8))
    mut r = 0
}

// === Commands ===

fn main(argc: i32, argv: i64) (r: i32) {
    let e: i64 = group_setup()
    let argn: i64 = argc
    let com: [u8] = make([u8], 32)
    let blind: [i64] = sc_new()
    let b: i64 = new_buf()
    mut r = 2
    if argn >= 2 {
        let what: [u8] = arg(argv, 1)
        if text_is(what, "demo") == 1 && argn == 2 {
            mut e = demo()
            mut r = 0
        }
        let cheat: i64 = text_is(what, "forge")
        if (text_is(what, "prove") == 1 || cheat == 1) && argn == 4 {
            let v: i64 = number(arg(argv, 2))
            let n: i64 = number(arg(argv, 3))
            if v >= 0 && n >= 1 && n <= 62 {
                if cheat == 0 && v >= (1 << n) {
                    __print_str_ln("the value does not fit in the bits")
                    mut r = 1
                } else {
                    let proof: [u8] = make([u8], 192 * n)
                    mut e = range_prove(proof, com, blind, v, n)
                    mut e = hex_add(b, com)
                    mut e = buf_byte(b, ' ')
                    mut e = sc_bytes(com, blind)
                    mut e = hex_add(b, com)
                    mut e = buf_byte(b, ' ')
                    mut e = hex_add(b, proof)
                    mut e = say(b)
                    mut r = 0
                }
            }
        }
        if text_is(what, "verify") == 1 && argn == 5 {
            let n: i64 = number(arg(argv, 2))
            let text: [u8] = arg(argv, 4)
            let ok: i64 = hex_read(com, arg(argv, 3))
            if n >= 1 && n <= 64 && text.len == 384 * n {
                let proof: [u8] = make([u8], 192 * n)
                mut ok = ok & hex_read(proof, text)
                if ok == 1 {
                    mut ok = range_verify(com, proof, n)
                }
            } else {
                mut ok = 0
            }
            if ok == 1 {
                __print_str_ln("valid")
                mut r = 0
            } else {
                __print_str_ln("invalid")
                mut r = 1
            }
        }
    }
    if r == 2 {
        __print_str_ln("usage: range_proof demo | prove VALUE BITS | forge VALUE BITS | verify BITS C PROOF")
    }
}
