// lib/bbs.al: BBS signatures and their proofs, as
// draft-irtf-cfrg-bbs-signatures-14 (29 October 2026) has them, with the
// ciphersuite BLS12-381-SHA-256 (lib/bls12381.al).
//
// An issuer signs a list of messages once; the holder then makes any
// number of proofs, each showing the messages it chooses and hiding the
// rest and the signature, and no two proofs can be related.
//
//   let c: i64 = bbs_new()                         // a context: one for
//                                                  // each thread
//   let e: i64 = bbs_keygen(c, sk, material, info, dst)  // sk 32 bytes
//   mut e = bbs_public_key(c, pk, sk)              // pk 96 bytes
//   mut e = bbs_messages(c, ms, msgs)              // the messages ([[u8]])
//                                                  // as scalars, 32 bytes
//                                                  // each
//   mut e = bbs_sign(c, sig, sk, pk, header, ms)   // sig 80 bytes
//   let ok: i64 = bbs_verify(c, pk, sig, header, ms)    // 1 when right
//   let proof: [u8] = make([u8], bbs_proof_size(hidden))
//   mut e = bbs_proof_gen(c, proof, pk, sig, header, ph, ms, shown, rand)
//   mut ok = bbs_proof_verify(c, pk, proof, header, ph, shown_ms, shown)
//   bbs_free(c)
//
// Messages.  Every operation takes the messages as scalars, 32 bytes each,
// big-endian and below r, so that a number can be a message as it is (a
// range can then be proven about it); bbs_message and bbs_messages make
// the scalar of a message of bytes as the draft does
// (MAP_MSG_TO_SCALAR_AS_HASH_).  shown is the indexes of the messages a
// proof shows, in ascending order, and shown_ms their scalars.
//
// The proof.  rand is 48 bytes for each of the random scalars of
// ProofInit, in its order (r1, r2, e~, r1~, r3~, then m~ of each hidden
// message), each the scalar of its bytes modulo r; empty, the system's
// random bytes.  A caller that wants the same response for a hidden
// message in this proof and in a proof of its own beside it (a range, a
// pseudonym) picks that m~ (16 zero bytes and the scalar), puts the
// commitments of its own proof into ph, so that the challenge covers
// them, and uses the challenge and the response of the proof: they are
// at bbs_proof_challenge(proof) and bbs_proof_response(proof, k) (the k-th
// hidden message), for the verifier too.  The presentation header ph is
// the place for the binding of a showing (the hash of a post).
//
// The secret key, the signature, the messages and rand are marked secret
// in the proof, and the products with them take the same time for every
// value (lib/bls12381.al).  A context holds the generators made so far; a
// thread uses a context of its own.  Results: 0, or -1 for inputs that
// are not right (the lengths, an index, a point or a scalar out of range).
//
// Checked by lib/tests/bbs_check.py against every vector of the draft for
// the ciphersuite and a second implementation in Python (bbs_ref.py).
//
// Import it as import "lib/bbs.al" (it imports lib/bls12381.al).

import "lib/bls12381.al"

const BBS_API = "BBS_BLS12381G1_XMD:SHA-256_SSWU_RO_H2G_HM2S_"
const BBS_API_LEN = 44
const BBS_P1 = "a8ce256102840821a3e94ea9025e4662b205762f9776b3a766c872b948f1fd225e7c59698588e70d11406d161b4e28c9"

// The context at c:
//   +0   the context of lib/bls12381.al
//   +8   the generators made so far (Q_1, H_1, ...), 360 bytes each
//   +16  how many, +24 how many fit
//   +32  the last v of create_generators, 48 bytes
//   +80  the point P1 of the ciphersuite, 360 bytes
const BBS_SIZE = 440

fn bbs_new() (r: i64) {
    mut r = __malloc(BBS_SIZE)
    let b: i64 = bls_new()
    __mem_store(r, b)
    __mem_store(r + 8, 0)
    __mem_store(r + 16, 0)
    __mem_store(r + 24, 0)
    let s: [u8] = make([u8], 48)
    let e: i64 = bbs_unhex(s, BBS_P1)
    mut e = bls_g1_from_bytes(b, r + 80, s.ptr)
    free(s)
}

fn bbs_free(c: i64) (r: i64) {
    if __mem_load(c + 24) > 0 {
        mut r = bls_drop(__mem_load(c + 8), __mem_load(c + 24) * 360)
    }
    mut r = bls_free(__mem_load(c))
    __release(c, BBS_SIZE)
    mut r = 0
}

// The hex digits s into the bytes out.
fn bbs_unhex(out: [u8], s: string) (r: i64) {
    for i in 0..out.len {
        let hi: i64 = __byte_load(s, 2 * i)
        let lo: i64 = __byte_load(s, 2 * i + 1)
        mut hi = hi - 48 - (39 & (0 - (((57 - hi) >> 63) & 1)))
        mut lo = lo - 48 - (39 & (0 - (((57 - lo) >> 63) & 1)))
        mut out[i] = (hi << 4) | lo
    }
    mut r = 0
}

// The bytes of the api id and the suffix s (n bytes): a domain of hashing.
fn bbs_dst(s: string, n: i64) (r: [u8]) {
    mut r = make([u8], BBS_API_LEN + n)
    for i in 0..BBS_API_LEN {
        mut r[i] = __byte_load(BBS_API, i)
    }
    for i in 0..n {
        mut r[BBS_API_LEN + i] = __byte_load(s, i)
    }
}

// v as 8 bytes big-endian at p
fn bbs_put8(p: i64, v: i64) (r: i64) {
    for i in 0..8 {
        __byte_store(p, i, (v >> (56 - 8 * i)) & 255)
    }
    mut r = 0
}

// The scalar h of msg in the domain dst (hash_to_scalar: 48 bytes of
// expand_message_xmd, modulo r).
fn bbs_h2s(b: i64, h: i64, msg: [u8], dst: [u8]) (r: i64) {
    let u: [u8] = make([u8], 48)
    mut r = bls_expand_xmd(u, msg, dst)
    mut r = bls_fr_from_bytes(b, h, u.ptr, 48)
    free(u)
}

// The generators Q_1, H_1, ..., H_(n-1) (create_generators): their memory,
// made as far as needed.
fn bbs_gens(c: i64, n: i64) (r: i64) {
    let b: i64 = __mem_load(c)
    if n > __mem_load(c + 24) {
        let room: i64 = n + 8
        let g: i64 = bls_mem(room * 360)
        let had: i64 = __mem_load(c + 16)
        for i in 0..had * 45 {
            __mem_store(g + i * 8, __mem_load(__mem_load(c + 8) + i * 8))
        }
        if __mem_load(c + 24) > 0 {
            mut r = bls_drop(__mem_load(c + 8), __mem_load(c + 24) * 360)
        }
        __mem_store(c + 8, g)
        __mem_store(c + 24, room)
    }
    let seed_dst: [u8] = bbs_dst("SIG_GENERATOR_SEED_", 19)
    let gen_dst: [u8] = bbs_dst("SIG_GENERATOR_DST_", 18)
    let v: [u8] = make([u8], 56)
    let i: i64 = __mem_load(c + 16)
    if i == 0 {
        let seed: [u8] = bbs_dst("MESSAGE_GENERATOR_SEED", 22)
        mut r = bls_expand_xmd(v[0..48], seed, seed_dst)
        free(seed)
    } else {
        for k in 0..48 { mut v[k] = __byte_load(c + 32, k) }
    }
    while i < n {
        mut r = bbs_put8(v.ptr + 48, i + 1)
        let w: [u8] = make([u8], 48)
        mut r = bls_expand_xmd(w, v, seed_dst)
        for k in 0..48 { mut v[k] = w[k] }
        free(w)
        mut r = bls_hash_to_g1(b, __mem_load(c + 8) + i * 360, v[0..48], gen_dst)
        mut i = i + 1
    }
    for k in 0..48 { __byte_store(c + 32, k, v[k]) }
    __mem_store(c + 16, i)
    free(v)
    free(seed_dst)
    free(gen_dst)
    mut r = __mem_load(c + 8)
}

// The scalar of the message msg (32 bytes at out).
fn bbs_message(c: i64, out: [u8], msg: [u8]) (r: i64) {
    let b: i64 = __mem_load(c)
    let dst: [u8] = bbs_dst("MAP_MSG_TO_SCALAR_AS_HASH_", 26)
    let s: i64 = bls_fr_new(b)
    mut r = bbs_h2s(b, s, msg, dst)
    mut r = bls_fr_to_bytes(b, out.ptr, s)
    mut r = bls_drop(s, BLS_FR)
    free(dst)
}

// The scalars of the messages msgs, 32 bytes each, into out.
fn bbs_messages(c: i64, out: [u8], msgs: [[u8]]) (r: i64) {
    mut r = -1
    if out.len != 32 * msgs.len { return }
    for i in 0..msgs.len {
        mut r = bbs_message(c, out[32 * i..32 * i + 32], msgs[i])
    }
    mut r = 0
}

// KeyGen: the secret key (32 bytes at sk) from at least 32 bytes of key
// material, the key info and the domain dst (empty: the api id and
// KEYGEN_DST_).
fn bbs_keygen(c: i64, sk: [u8], material: [u8], info: [u8], dst: [u8]) (r: i64) secret sk, material {
    let b: i64 = __mem_load(c)
    mut r = -1
    if sk.len != 32 || material.len < 32 || info.len > 65535 { return }
    let input: [u8] = make([u8], material.len + 2 + info.len)
    for i in 0..material.len { mut input[i] = material[i] }
    mut input[material.len] = info.len >> 8
    mut input[material.len + 1] = info.len & 255
    for i in 0..info.len { mut input[material.len + 2 + i] = info[i] }
    let d: [u8] = dst
    let own: i64 = 0
    if dst.len == 0 {
        mut d = bbs_dst("KEYGEN_DST_", 11)
        mut own = 1
    }
    let s: i64 = bls_fr_new(b)
    mut r = bbs_h2s(b, s, input, d)
    mut r = bls_fr_to_bytes(b, sk.ptr, s)
    mut r = bls_drop(s, BLS_FR)
    for i in 0..input.len { mut input[i] = 0 }
    free(input)
    if own == 1 { free(d) }
    mut r = 0
}

// SkToPk: the public key (96 bytes) of the secret key sk.
fn bbs_public_key(c: i64, pk: [u8], sk: [u8]) (r: i64) secret sk {
    let b: i64 = __mem_load(c)
    mut r = -1
    if pk.len != 96 || sk.len != 32 { return }
    let s: i64 = bls_fr_new(b)
    let w: i64 = bls_g2_new(b)
    mut r = bls_fr_from_bytes(b, s, sk.ptr, 32)
    mut r = bls_g2_mul(b, w, bls_g2_base(b), s)
    mut r = bls_g2_to_bytes(b, public(pk.ptr), w)
    mut r = bls_drop(s, BLS_FR)
    mut r = bls_drop(w, 720)
    mut r = 0
}

// The n scalars (32 bytes each) from ms on into the scalars (80 bytes
// each) from h on: 0, or -1 when one is not below r.
fn bbs_scalars(b: i64, h: i64, ms: *u8, n: i64) (r: i64) {
    let bad: i64 = 0
    let rr: i64 = __alloca(BLS_FR)
    let d: i64 = __alloca(BLS_FR)
    for i in 0..n {
        mut r = bls_fr_from_bytes(b, h + i * BLS_FR, ms + 32 * i, 32)
        // below r: the digits of the bytes against those of r
        mut r = bls_digits(d, 10, ms + 32 * i, 32)
        mut bad = bad | (1 - bls_below(view([i64], d, 10), view([i64], b + BLS_R, 10)))
    }
    mut r = 0 - public(bad)
}

// calculate_domain: the scalar h of the public key pk, the n generators
// at gens and the header.
fn bbs_domain(b: i64, h: i64, pk: [u8], gens: i64, n: i64, header: [u8]) (r: i64) {
    let len: i64 = 96 + 8 + 48 * n + BBS_API_LEN + 8 + header.len
    let s: [u8] = make([u8], len)
    for i in 0..96 { mut s[i] = pk[i] }
    mut r = bbs_put8(s.ptr + 96, n - 1)
    for i in 0..n {
        mut r = bls_g1_to_bytes(b, s.ptr + 104 + 48 * i, gens + i * 360)
    }
    let at: i64 = 104 + 48 * n
    for i in 0..BBS_API_LEN { mut s[at + i] = __byte_load(BBS_API, i) }
    mut r = bbs_put8(s.ptr + at + BBS_API_LEN, header.len)
    for i in 0..header.len { mut s[at + BBS_API_LEN + 8 + i] = header[i] }
    let dst: [u8] = bbs_dst("H2S_", 4)
    mut r = bbs_h2s(b, h, s, dst)
    free(dst)
    free(s)
}

// B = P1 + Q_1 domain + H_1 m_1 + ... + H_L m_L into the point h: the L
// message scalars (80 bytes each) at m.
fn bbs_b(c: i64, h: i64, gens: i64, domain: i64, m: *u8, l: i64) (r: i64) secret m {
    let b: i64 = __mem_load(c)
    let pts: i64 = bls_mem((l + 2) * 360)
    let ks: i64 = bls_mem((l + 2) * BLS_FR)
    mut r = bls_g1_copy(pts, c + 80)
    for i in 0..l + 1 {
        mut r = bls_g1_copy(pts + (i + 1) * 360, gens + i * 360)
    }
    mut r = bls_fr_one(b, ks)
    mut r = bls_fr_copy(ks + BLS_FR, domain)
    for i in 0..l {
        mut r = bls_fr_copy(ks + (i + 2) * BLS_FR, m + i * BLS_FR)
    }
    mut r = bls_g1_msm(b, h, pts, ks, l + 2)
    mut r = bls_drop(pts, (l + 2) * 360)
    mut r = bls_drop(ks, (l + 2) * BLS_FR)
}

// CoreSign: the signature (A, e), 80 bytes, of the scalars ms (32 bytes
// each) under the secret key sk.
fn bbs_sign(c: i64, sig: [u8], sk: [u8], pk: [u8], header: [u8], ms: [u8]) (r: i64) secret sk, ms {
    let b: i64 = __mem_load(c)
    mut r = -1
    if sig.len != 80 || sk.len != 32 || pk.len != 96 || (ms.len % 32) != 0 { return }
    let l: i64 = ms.len / 32
    let m: i64 = bls_mem(l * BLS_FR + 8)
    if bbs_scalars(b, m, ms.ptr, l) != 0 {
        mut r = bls_drop(m, l * BLS_FR + 8)
        mut r = -1
        return
    }
    let gens: i64 = bbs_gens(c, l + 1)
    let domain: i64 = bls_fr_new(b)
    mut r = bbs_domain(b, domain, pk, gens, l + 1, header)
    // e = hash_to_scalar(serialize((SK, m_1, ..., m_L, domain)))
    let s: [u8] = make([u8], 32 * (l + 2))
    for i in 0..32 { mut s[i] = sk[i] }
    for i in 0..32 * l { mut s[32 + i] = ms[i] }
    mut r = bls_fr_to_bytes(b, s.ptr + 32 * (l + 1), domain)
    let dst: [u8] = bbs_dst("H2S_", 4)
    let e: i64 = bls_fr_new(b)
    mut r = bbs_h2s(b, e, s, dst)
    // A = B / (SK + e)
    let x: i64 = bls_fr_new(b)
    let a: i64 = bls_g1_new(b)
    mut r = bbs_b(c, a, gens, domain, m, l)
    mut r = bls_fr_from_bytes(b, x, sk.ptr, 32)
    mut r = bls_fr_add(b, x, x, e)
    mut r = bls_fr_inv(b, x, x)
    mut r = bls_g1_mul(b, a, a, x)
    mut r = bls_g1_to_bytes(b, public(sig.ptr), a)
    mut r = bls_fr_to_bytes(b, public(sig.ptr + 48), e)
    for i in 0..s.len { mut s[i] = 0 }
    free(s)
    free(dst)
    mut r = bls_drop(m, l * BLS_FR + 8)
    mut r = bls_drop(domain, BLS_FR)
    mut r = bls_drop(e, BLS_FR)
    mut r = bls_drop(x, BLS_FR)
    mut r = bls_drop(a, 360)
    mut r = 0
}

// A scalar of 32 bytes at s into h: 0, or -1 when it is 0 or not below r.
fn bbs_scalar_in(b: i64, h: i64, s: i64) (r: i64) {
    mut r = bbs_scalars(b, h, s, 1)
    // (a scalar of 0 is no part of a right signature or proof)
    if public(bls_fr_is_zero(h)) == 1 { mut r = -1 }
}

// CoreVerify: 1 when sig is a signature of the scalars ms under the public
// key pk and the header, else 0.
fn bbs_verify(c: i64, pk: [u8], sig: [u8], header: [u8], ms: [u8]) (r: i64) {
    let b: i64 = __mem_load(c)
    mut r = 0
    if sig.len != 80 || pk.len != 96 || (ms.len % 32) != 0 { return }
    let l: i64 = ms.len / 32
    let ps: i64 = bls_mem(2 * 360)
    let qs: i64 = bls_mem(2 * 720)
    let e: i64 = bls_fr_new(b)
    let m: i64 = bls_mem(l * BLS_FR + 8)
    let ok: i64 = 0
    // A: a point of G1, not the point at infinity; e: 0 < e < r; W: a
    // point of G2, not the point at infinity
    if public(bls_g1_from_bytes(b, ps, sig.ptr)) == 0 && public(bls_g1_is_zero(ps)) == 0 && public(bbs_scalar_in(b, e, sig.ptr + 48)) == 0 {
        if public(bls_g2_from_bytes(b, qs, pk.ptr)) == 0 && public(bls_g2_is_zero(qs)) == 0 && public(bbs_scalars(b, m, ms.ptr, l)) == 0 {
            mut ok = 1
        }
    }
    if ok == 1 {
        let gens: i64 = bbs_gens(c, l + 1)
        let domain: i64 = bls_fr_new(b)
        let bb: i64 = bls_g1_new(b)
        mut r = bbs_domain(b, domain, pk, gens, l + 1, header)
        mut r = bbs_b(c, bb, gens, domain, m, l)
        // e(A, W) e(A e - B, BP2) = 1
        mut r = bls_g1_mul(b, ps + 360, ps, e)
        mut r = bls_g1_neg(b, bb, bb)
        mut r = bls_g1_add(b, ps + 360, ps + 360, bb)
        mut r = bls_g2_copy(qs + 720, bls_g2_base(b))
        let one: i64 = bls_pairing_check(b, ps, qs, 2)
        mut r = bls_drop(domain, BLS_FR)
        mut r = bls_drop(bb, 360)
        mut r = one
    }
    mut ok = bls_drop(ps, 720)
    mut ok = bls_drop(qs, 1440)
    mut ok = bls_drop(e, BLS_FR)
    mut ok = bls_drop(m, l * BLS_FR + 8)
}

// The bytes of a proof that hides u messages.
fn bbs_proof_size(u: i64) (r: i64) {
    mut r = 3 * 48 + 32 * (4 + u)
}

// The challenge of a proof (32 bytes), and the response of its k-th hidden
// message.
fn bbs_proof_challenge(proof: [u8]) (r: [u8]) {
    mut r = proof[proof.len - 32..proof.len]
}

fn bbs_proof_response(proof: [u8], k: i64) (r: [u8]) {
    mut r = proof[144 + 96 + 32 * k..144 + 128 + 32 * k]
}

// 1 when the shown indexes are in ascending order and below l
fn bbs_shown_ok(shown: [i64], l: i64) (r: i64) {
    mut r = 1
    for i in 0..shown.len {
        if shown[i] < 0 || shown[i] >= l { mut r = 0 }
        if i > 0 && shown[i] <= shown[i - 1] { mut r = 0 }
    }
}

// 1 when index i is one of the shown ones
fn bbs_is_shown(shown: [i64], i: i64) (r: i64) {
    mut r = 0
    for k in 0..shown.len {
        if shown[k] == i { mut r = 1 }
    }
}

// The challenge (ProofChallengeCalculate) into the scalar h: the shown
// indexes with their scalars (80 bytes each at dm), the points Abar, Bbar,
// D, T1, T2 (at pts, 360 bytes apart), the domain and ph.
fn bbs_challenge(b: i64, h: i64, shown: [i64], dm: i64, pts: i64, domain: i64, ph: [u8]) (r: i64) {
    let n: i64 = shown.len
    let len: i64 = 8 + 40 * n + 5 * 48 + 32 + 8 + ph.len
    let s: [u8] = make([u8], len)
    mut r = bbs_put8(s.ptr, n)
    for i in 0..n {
        mut r = bbs_put8(s.ptr + 8 + 40 * i, shown[i])
        mut r = bls_fr_to_bytes(b, s.ptr + 16 + 40 * i, dm + i * BLS_FR)
    }
    let at: i64 = 8 + 40 * n
    for i in 0..5 {
        mut r = bls_g1_to_bytes(b, s.ptr + at + 48 * i, pts + i * 360)
    }
    mut r = bls_fr_to_bytes(b, s.ptr + at + 240, domain)
    mut r = bbs_put8(s.ptr + at + 272, ph.len)
    for i in 0..ph.len { mut s[at + 280 + i] = ph[i] }
    let dst: [u8] = bbs_dst("H2S_", 4)
    mut r = bbs_h2s(b, h, s, dst)
    free(dst)
    free(s)
}

// CoreProofGen: a proof (bbs_proof_size(hidden) bytes) of the signature
// sig of the scalars ms under pk and the header, showing the messages of
// the indexes shown (ascending), bound to ph; rand as above.
fn bbs_proof_gen(c: i64, proof: [u8], pk: [u8], sig: [u8], header: [u8], ph: [u8], ms: [u8], shown: [i64], rand: [u8]) (r: i64) secret sig, ms, rand {
    let b: i64 = __mem_load(c)
    mut r = -1
    if sig.len != 80 || pk.len != 96 || (ms.len % 32) != 0 { return }
    let l: i64 = ms.len / 32
    let u: i64 = l - shown.len
    if bbs_shown_ok(shown, l) == 0 || u < 0 || proof.len != bbs_proof_size(u) { return }
    if rand.len != 0 && rand.len != 48 * (5 + u) { return }
    let a: i64 = bls_g1_new(b)
    let e: i64 = bls_fr_new(b)
    let m: i64 = bls_mem(l * BLS_FR + 8)
    if bls_g1_from_bytes(b, a, sig.ptr) != 0 || public(bls_g1_is_zero(a)) == 1 || bbs_scalar_in(b, e, sig.ptr + 48) != 0 || bbs_scalars(b, m, ms.ptr, l) != 0 {
        mut r = bls_drop(a, 360)
        mut r = bls_drop(e, BLS_FR)
        mut r = bls_drop(m, l * BLS_FR + 8)
        mut r = -1
        return
    }
    // the random scalars: r1, r2, e~, r1~, r3~, m~_j
    let rs: i64 = bls_mem((5 + u) * BLS_FR)
    let rb: [u8] = make([u8], 48 * (5 + u))
    if rand.len == 0 {
        // a proof made with numbers that are not random gives away the
        // signature: no proof then
        if __random(rb.ptr, rb.len) != 0 {
            let text: string = "error: the kernel gives no random bytes for a proof (lib/bbs.al)\n"
            mut r = __os_write(2, text, __str_len(text))
            __os_exit(101)
        }
    } else {
        for i in 0..rb.len { mut rb[i] = rand[i] }
    }
    for i in 0..5 + u {
        mut r = bls_fr_from_bytes(b, rs + i * BLS_FR, rb.ptr + 48 * i, 48)
    }
    let gens: i64 = bbs_gens(c, l + 1)
    let domain: i64 = bls_fr_new(b)
    mut r = bbs_domain(b, domain, pk, gens, l + 1, header)
    // the points Abar, Bbar, D, T1, T2, and B
    let pts: i64 = bls_mem(6 * 360)
    let abar: i64 = pts
    let bbar: i64 = pts + 360
    let d: i64 = pts + 720
    let t1: i64 = pts + 1080
    let t2: i64 = pts + 1440
    let bb: i64 = pts + 1800
    let k: i64 = bls_mem(2 * BLS_FR)
    let two: i64 = bls_mem(2 * 360)
    mut r = bbs_b(c, bb, gens, domain, m, l)
    // D = B r2, Abar = A (r1 r2)
    mut r = bls_g1_mul(b, d, bb, rs + BLS_FR)
    mut r = bls_fr_mul(b, k, rs, rs + BLS_FR)
    mut r = bls_g1_mul(b, abar, a, k)
    // Bbar = D r1 + Abar (-e)
    mut r = bls_g1_copy(two, d)
    mut r = bls_g1_copy(two + 360, abar)
    mut r = bls_fr_copy(k, rs)
    mut r = bls_fr_neg(b, k + BLS_FR, e)
    mut r = bls_g1_msm(b, bbar, two, k, 2)
    // T1 = Abar e~ + D r1~
    mut r = bls_g1_copy(two, abar)
    mut r = bls_g1_copy(two + 360, d)
    mut r = bls_fr_copy(k, rs + 2 * BLS_FR)
    mut r = bls_fr_copy(k + BLS_FR, rs + 3 * BLS_FR)
    mut r = bls_g1_msm(b, t1, two, k, 2)
    // T2 = D r3~ + H_j1 m~_j1 + ...
    let tp: i64 = bls_mem((u + 1) * 360)
    let tk: i64 = bls_mem((u + 1) * BLS_FR)
    mut r = bls_g1_copy(tp, d)
    mut r = bls_fr_copy(tk, rs + 4 * BLS_FR)
    let j: i64 = 0
    for i in 0..l {
        if bbs_is_shown(shown, i) == 0 {
            mut j = j + 1
            mut r = bls_g1_copy(tp + j * 360, gens + (i + 1) * 360)
            mut r = bls_fr_copy(tk + j * BLS_FR, rs + (4 + j) * BLS_FR)
        }
    }
    mut r = bls_g1_msm(b, t2, tp, tk, u + 1)
    // the challenge: the shown scalars, the points, the domain, ph
    let dm: i64 = bls_mem(shown.len * BLS_FR + 8)
    for i in 0..shown.len {
        mut r = bls_fr_copy(dm + i * BLS_FR, m + shown[i] * BLS_FR)
    }
    let ch: i64 = bls_fr_new(b)
    mut r = bbs_challenge(b, ch, shown, dm, public(pts), domain, ph)
    // the responses: e^ = e~ + e c, r1^ = r1~ - r1 c, r3^ = r3~ - c / r2,
    // m^_j = m~_j + m_j c
    let t: i64 = bls_fr_new(b)
    mut r = bls_g1_to_bytes(b, public(proof.ptr), abar)
    mut r = bls_g1_to_bytes(b, public(proof.ptr + 48), bbar)
    mut r = bls_g1_to_bytes(b, public(proof.ptr + 96), d)
    mut r = bls_fr_mul(b, t, e, ch)
    mut r = bls_fr_add(b, t, t, rs + 2 * BLS_FR)
    mut r = bls_fr_to_bytes(b, public(proof.ptr + 144), t)
    mut r = bls_fr_mul(b, t, rs, ch)
    mut r = bls_fr_sub(b, t, rs + 3 * BLS_FR, t)
    mut r = bls_fr_to_bytes(b, public(proof.ptr + 176), t)
    mut r = bls_fr_inv(b, t, rs + BLS_FR)
    mut r = bls_fr_mul(b, t, t, ch)
    mut r = bls_fr_sub(b, t, rs + 4 * BLS_FR, t)
    mut r = bls_fr_to_bytes(b, public(proof.ptr + 208), t)
    mut j = 0
    for i in 0..l {
        if bbs_is_shown(shown, i) == 0 {
            mut r = bls_fr_mul(b, t, m + i * BLS_FR, ch)
            mut r = bls_fr_add(b, t, t, rs + (5 + j) * BLS_FR)
            mut r = bls_fr_to_bytes(b, public(proof.ptr + 240 + 32 * j), t)
            mut j = j + 1
        }
    }
    mut r = bls_fr_to_bytes(b, public(proof.ptr + 240 + 32 * u), ch)
    for i in 0..rb.len { mut rb[i] = 0 }
    free(rb)
    mut r = bls_drop(a, 360)
    mut r = bls_drop(e, BLS_FR)
    mut r = bls_drop(m, l * BLS_FR + 8)
    mut r = bls_drop(rs, (5 + u) * BLS_FR)
    mut r = bls_drop(domain, BLS_FR)
    mut r = bls_drop(pts, 6 * 360)
    mut r = bls_drop(k, 2 * BLS_FR)
    mut r = bls_drop(two, 2 * 360)
    mut r = bls_drop(tp, (u + 1) * 360)
    mut r = bls_drop(tk, (u + 1) * BLS_FR)
    mut r = bls_drop(dm, shown.len * BLS_FR + 8)
    mut r = bls_drop(ch, BLS_FR)
    mut r = bls_drop(t, BLS_FR)
    mut r = 0
}

// CoreProofVerify: 1 when proof shows the scalars dms (32 bytes each) of
// the indexes shown of a signature under pk and the header, bound to ph;
// else 0.
fn bbs_proof_verify(c: i64, pk: [u8], proof: [u8], header: [u8], ph: [u8], dms: [u8], shown: [i64]) (r: i64) {
    let b: i64 = __mem_load(c)
    mut r = 0
    let floor: i64 = bbs_proof_size(0)
    if pk.len != 96 || proof.len < floor || ((proof.len - floor) % 32) != 0 || dms.len != 32 * shown.len { return }
    let u: i64 = (proof.len - floor) / 32
    let l: i64 = u + shown.len
    if bbs_shown_ok(shown, l) == 0 { return }
    // Abar, Bbar, D (not the point at infinity), then T1, T2, Bv
    let pts: i64 = bls_mem(6 * 360)
    let qs: i64 = bls_mem(2 * 720)
    let ss: i64 = bls_mem((4 + u) * BLS_FR)
    let dm: i64 = bls_mem(shown.len * BLS_FR + 8)
    let ok: i64 = 1
    for i in 0..3 {
        if public(bls_g1_from_bytes(b, pts + i * 360, proof.ptr + 48 * i)) != 0 || public(bls_g1_is_zero(pts + i * 360)) == 1 { mut ok = 0 }
    }
    for i in 0..4 + u {
        if public(bbs_scalar_in(b, ss + i * BLS_FR, proof.ptr + 144 + 32 * i)) != 0 { mut ok = 0 }
    }
    if public(bls_g2_from_bytes(b, qs, pk.ptr)) != 0 || public(bls_g2_is_zero(qs)) == 1 { mut ok = 0 }
    if public(bbs_scalars(b, dm, dms.ptr, shown.len)) != 0 { mut ok = 0 }
    if ok == 1 {
        let gens: i64 = bbs_gens(c, l + 1)
        let domain: i64 = bls_fr_new(b)
        mut r = bbs_domain(b, domain, pk, gens, l + 1, header)
        let ch: i64 = ss + (3 + u) * BLS_FR
        // T1 = Bbar c + Abar e^ + D r1^
        let tp: i64 = bls_mem((l + 3) * 360)
        let tk: i64 = bls_mem((l + 3) * BLS_FR)
        mut r = bls_g1_copy(tp, pts + 360)
        mut r = bls_g1_copy(tp + 360, pts)
        mut r = bls_g1_copy(tp + 720, pts + 720)
        mut r = bls_fr_copy(tk, ch)
        mut r = bls_fr_copy(tk + BLS_FR, ss)
        mut r = bls_fr_copy(tk + 2 * BLS_FR, ss + BLS_FR)
        mut r = bls_g1_msm(b, pts + 1080, tp, tk, 3)
        // Bv = P1 + Q_1 domain + H_i m_i (shown)
        mut r = bls_g1_copy(tp, c + 80)
        mut r = bls_g1_copy(tp + 360, gens)
        mut r = bls_fr_one(b, tk)
        mut r = bls_fr_copy(tk + BLS_FR, domain)
        for i in 0..shown.len {
            mut r = bls_g1_copy(tp + (i + 2) * 360, gens + (shown[i] + 1) * 360)
            mut r = bls_fr_copy(tk + (i + 2) * BLS_FR, dm + i * BLS_FR)
        }
        mut r = bls_g1_msm(b, pts + 1800, tp, tk, shown.len + 2)
        // T2 = Bv c + D r3^ + H_j m^_j (hidden)
        mut r = bls_g1_copy(tp, pts + 1800)
        mut r = bls_g1_copy(tp + 360, pts + 720)
        mut r = bls_fr_copy(tk, ch)
        mut r = bls_fr_copy(tk + BLS_FR, ss + 2 * BLS_FR)
        let j: i64 = 0
        for i in 0..l {
            if bbs_is_shown(shown, i) == 0 {
                mut r = bls_g1_copy(tp + (j + 2) * 360, gens + (i + 1) * 360)
                mut r = bls_fr_copy(tk + (j + 2) * BLS_FR, ss + (3 + j) * BLS_FR)
                mut j = j + 1
            }
        }
        mut r = bls_g1_msm(b, pts + 1440, tp, tk, u + 2)
        let c2: i64 = bls_fr_new(b)
        mut r = bbs_challenge(b, c2, shown, dm, pts, domain, ph)
        mut r = 0
        if public(bls_fr_eq(c2, ch)) == 1 {
            // e(Abar, W) e(Bbar, -BP2) = 1
            mut r = bls_g2_neg(b, qs + 720, bls_g2_base(b))
            mut r = bls_g1_copy(tp, pts)
            mut r = bls_g1_copy(tp + 360, pts + 360)
            mut r = bls_pairing_check(b, tp, qs, 2)
        }
        mut ok = bls_drop(domain, BLS_FR)
        mut ok = bls_drop(tp, (l + 3) * 360)
        mut ok = bls_drop(tk, (l + 3) * BLS_FR)
        mut ok = bls_drop(c2, BLS_FR)
    }
    mut ok = bls_drop(pts, 6 * 360)
    mut ok = bls_drop(qs, 1440)
    mut ok = bls_drop(ss, (4 + u) * BLS_FR)
    mut ok = bls_drop(dm, shown.len * BLS_FR + 8)
}
