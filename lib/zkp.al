// lib/zkp.al: zero-knowledge proofs over a group of prime order the caller
// names, ristretto255 (lib/ristretto255.al) or G1 of BLS12-381
// (lib/bls12381.al): Pedersen commitments, proofs of linear relations
// (Schnorr: one secret, several, the same secret in two relations), and
// the range proofs of Bulletproofs for 8, 16, 32 and 64 bits.  Every
// challenge comes from a transcript that the caller starts with bytes of
// its own (a binding: the hash of a post, the id of a request).
//
//   let z: i64 = zkp_new(ZKP_RISTRETTO)      // or ZKP_BLS12381_G1
//   let t: i64 = zkp_transcript_new(label)   // the caller's bytes
//   let e: i64 = zkp_commit(z, cv, v, r)     // cv = v G + r H, encoded
//   mut e = zkp_range_prove(z, t, proof, v64, r, bits, rand)
//   let ok: i64 = zkp_range_verify(z, t2, proof, cv, bits)   // 1 when right
//   mut e = zkp_schnorr_prove(z, t, proof, x, b, y)          // y = x b
//   mut ok = zkp_schnorr_verify(z, t2, proof, b, y)
//   zkp_transcript_free(t)
//   zkp_free(z)
//
// Points are their encodings (zkp_point_bytes(z): 32 bytes for
// ristretto255, 48 for G1), scalars 32 bytes in the order of the group
// (little-endian for ristretto255, as RFC 9496 has them, big-endian for
// BLS12-381) and below its order.  G is the generator of the group; H,
// the second generator of the commitments, and the generators of
// Bulletproofs are hashed to the group from their names
// ("zkp/pedersen/H", "zkp/bulletproofs/G" and an index, ...), so nobody
// knows a relation between them.  rand is 64 random bytes for each
// random scalar a proof needs, or empty for the system's.
//
// A proof of a linear relation shows knowledge of scalars x_1 .. x_n with
// Y_j = sum_i x_i B_(j,i) for each statement j (a base 0 is no term): a
// challenge c and responses s_i = k_i + c x_i (k_i random), and the
// verifier computes T_j = sum_i s_i B_(j,i) - c Y_j again.  The three
// steps are open (zkp_lin_commit, zkp_lin_respond, zkp_lin_recommit), so
// a caller can take the challenge of another proof: with the same k for
// a hidden message of a BBS proof (its m~, lib/bbs.al) and its challenge,
// the response is that of the BBS proof, which binds the two.
//
// The secrets (the numbers of commitments, their blindings, the x_i, the
// random scalars) are marked secret, and the products with them take the
// same time for every value.  A context holds the group, H, U and the
// generators of Bulletproofs made so far: one per thread.
//
// Checked by lib/tests/zkp_check.py against a second implementation in
// Python (zkp_ref.py), with provers that cheat.
//
// Import it as import "lib/zkp.al" (it imports lib/ristretto255.al,
// lib/bls12381.al and lib/sha512.al).

import "lib/ristretto255.al"
import "lib/bls12381.al"
import "lib/sha512.al"

const ZKP_RISTRETTO = 1
const ZKP_BLS12381_G1 = 2
const ZKP_SC = 80           // a scalar in memory
const ZKP_PT = 360          // room for a point of either group
// the context:
//   +0 the kind, +8 the context of the group, +16 the bytes of an encoded
//   point, +24 the generators G_i, H_i made so far (memory), +32 how many
//   pairs, +40 the room for pairs, +64 H, +424 U
const ZKP_SIZE = 784
const ZKP_DST = "ALANG-ZKP-V01-CS01-with-BLS12381G1_XMD:SHA-256_SSWU_RO_"

// --- the group ----------------------------------------------------------------

fn zkp_new(kind: i64) (r: i64) {
    mut r = __malloc(ZKP_SIZE)
    for i in 0..ZKP_SIZE / 8 { __mem_store(r + i * 8, 0) }
    __mem_store(r, kind)
    if kind == ZKP_RISTRETTO {
        __mem_store(r + 8, r255_new())
        __mem_store(r + 16, 32)
    } else {
        __mem_store(r + 8, bls_new())
        __mem_store(r + 16, 48)
    }
    let e: i64 = zkp_hash_name(r, r + 64, "zkp/pedersen/H", -1)
    mut e = zkp_hash_name(r, r + 424, "zkp/bulletproofs/U", -1)
}

fn zkp_free(z: i64) (r: i64) {
    if __mem_load(z + 40) > 0 {
        __release(__mem_load(z + 24), __mem_load(z + 40) * 2 * ZKP_PT)
    }
    if __mem_load(z) == ZKP_RISTRETTO {
        mut r = r255_free(__mem_load(z + 8))
    } else {
        mut r = bls_free(__mem_load(z + 8))
    }
    __release(z, ZKP_SIZE)
    mut r = 0
}

// The bytes of an encoded point of the group of z.
fn zkp_point_bytes(z: i64) (r: i64) {
    mut r = __mem_load(z + 16)
}

fn zg_r255(z: i64) (r: bool) {
    mut r = __mem_load(z) == ZKP_RISTRETTO
}

fn zg_zero(z: i64, h: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_zero(h) } else { mut r = bls_g1_zero(__mem_load(z + 8), h) }
}

fn zg_copy(z: i64, h: i64, f: i64) (r: i64) {
    for i in 0..ZKP_PT / 8 { __mem_store(h + i * 8, __mem_load(f + i * 8)) }
    mut r = 0
}

fn zg_add(z: i64, h: i64, p: i64, q: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_add(__mem_load(z + 8), h, p, q) } else { mut r = bls_g1_add(__mem_load(z + 8), h, p, q) }
}

fn zg_neg(z: i64, h: i64, p: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_neg(__mem_load(z + 8), h, p) } else { mut r = bls_g1_neg(__mem_load(z + 8), h, p) }
}

fn zg_eq(z: i64, p: i64, q: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_eq(__mem_load(z + 8), p, q) } else { mut r = bls_g1_eq(__mem_load(z + 8), p, q) }
}

fn zg_base(z: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_base(__mem_load(z + 8)) } else { mut r = bls_g1_base(__mem_load(z + 8)) }
}

// h = k1 p1 + ... + kn pn: the points ZKP_PT bytes apart from pts on, the
// scalars ZKP_SC bytes apart from ks on, in a time that does not depend
// on the scalars
fn zg_msm(z: i64, h: i64, pts: i64, ks: *u8, n: i64) (r: i64) secret ks {
    let c: i64 = __mem_load(z + 8)
    if zg_r255(z) {
        // r255_msm takes points 320 bytes apart
        let ps: i64 = __malloc(n * 320 + 8)
        for i in 0..n {
            mut r = r255_copy(ps + i * 320, pts + i * ZKP_PT)
        }
        mut r = r255_msm(c, h, ps, ks, n)
        __release(ps, n * 320 + 8)
    } else {
        mut r = bls_g1_msm(c, h, pts, ks, n)
    }
}

// The encoding of p at out
fn zg_encode(z: i64, out: i64, p: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_encode(__mem_load(z + 8), out, p) } else { mut r = bls_g1_to_bytes(__mem_load(z + 8), out, p) }
}

// The point of the encoding at s: 0, or -1 when it is none
fn zg_decode(z: i64, p: i64, s: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_decode(__mem_load(z + 8), p, s) } else { mut r = bls_g1_from_bytes(__mem_load(z + 8), p, s) }
}

// h = the point of the bytes msg: ristretto255, the element of
// SHA-512("zkp/ristretto255" || msg); G1, hash_to_curve with ZKP_DST.
fn zg_hash(z: i64, h: i64, msg: [u8]) (r: i64) {
    if zg_r255(z) {
        let st: i64 = __alloca(sha512_size())
        let d: i64 = __alloca(64)
        mut r = sha512_init(st)
        mut r = sha512_add(st, "zkp/ristretto255" + 0, 16)
        mut r = sha512_add(st, msg.ptr, msg.len)
        mut r = sha512_end(st, d)
        mut r = r255_derive(__mem_load(z + 8), h, d)
    } else {
        let dst: [u8] = view([u8], ZKP_DST, 55)
        mut r = bls_hash_to_g1(__mem_load(z + 8), h, msg, dst)
    }
}

// h = the point of the name s (and the index i, 8 bytes big-endian, when
// it is not negative)
fn zkp_hash_name(z: i64, h: i64, s: string, i: i64) (r: i64) {
    let n: i64 = str_len(s)
    let m: [u8] = make([u8], n + 8)
    for k in 0..n { mut m[k] = __byte_load(s, k) }
    let len: i64 = n
    if i >= 0 {
        for k in 0..8 { mut m[n + k] = (i >> (56 - 8 * k)) & 255 }
        mut len = n + 8
    }
    mut r = zg_hash(z, h, m[0..len])
    free(m)
}

// --- scalars ------------------------------------------------------------------

fn zs_add(z: i64, h: i64, f: i64, g: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_add(0, h, f, g) } else { mut r = bls_fr_add(0, h, f, g) }
}

fn zs_sub(z: i64, h: i64, f: i64, g: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_sub(0, h, f, g) } else { mut r = bls_fr_sub(0, h, f, g) }
}

fn zs_mul(z: i64, h: i64, f: i64, g: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_mul(0, h, f, g) } else { mut r = bls_fr_mul(0, h, f, g) }
}

fn zs_inv(z: i64, h: i64, f: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_inv(__mem_load(z + 8), h, f) } else { mut r = bls_fr_inv(__mem_load(z + 8), h, f) }
}

fn zs_neg(z: i64, h: i64, f: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_neg(0, h, f) } else { mut r = bls_fr_neg(0, h, f) }
}

fn zs_one(z: i64, h: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_one(__mem_load(z + 8), h) } else { mut r = bls_fr_one(__mem_load(z + 8), h) }
}

fn zs_copy(h: i64, f: i64) (r: i64) {
    for i in 0..10 { __mem_store(h + i * 8, __mem_load(f + i * 8)) }
    mut r = 0
}

fn zs_zero(h: i64) (r: i64) {
    for i in 0..10 { __mem_store(h + i * 8, 0) }
    mut r = 0
}

fn zs_eq(z: i64, f: i64, g: i64) (r: i64) {
    mut r = r255_sc_eq(f, g)
}

// The small number v (below 2^26) as a scalar
fn zs_small(z: i64, h: i64, v: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_small(__mem_load(z + 8), h, v) } else { mut r = bls_fr_small(__mem_load(z + 8), h, v) }
}

// The 64 bytes at p modulo the order (little-endian for ristretto255,
// big-endian for BLS12-381)
fn zs_uniform(z: i64, h: i64, p: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_from_bytes(__mem_load(z + 8), h, p, 64) } else { mut r = bls_fr_from_bytes(__mem_load(z + 8), h, p, 64) }
}

// The scalar of 32 bytes at p: 0, or -1 when they are not below the order
fn zs_read(z: i64, h: i64, p: *u8) (r: i64) {
    let c: i64 = __mem_load(z + 8)
    mut r = 0
    if zg_r255(z) {
        mut r = r255_sc_from_bytes(c, h, p + 0, 32)
        if public(r255_sc_canonical(c, p + 0)) == 0 { mut r = -1 } else { mut r = 0 }
    } else {
        let d: i64 = __alloca(80)
        mut r = bls_fr_from_bytes(c, h, p + 0, 32)
        mut r = bls_digits(d, 10, p + 0, 32)
        if public(bls_below(view([i64], d, 10), view([i64], c + BLS_R, 10))) == 0 { mut r = -1 } else { mut r = 0 }
    }
}

// The scalar f as 32 bytes at out
fn zs_write(z: i64, out: i64, f: i64) (r: i64) {
    if zg_r255(z) { mut r = r255_sc_to_bytes(__mem_load(z + 8), out, f) } else { mut r = bls_fr_to_bytes(__mem_load(z + 8), out, f) }
}

// The kernel gave no random bytes: the program ends (status 101) and
// says so.  A proof made with numbers that are not random gives away
// what it is to keep secret, and the functions that make proofs have no
// way to say that they made none.
fn zkp_no_random() {
    let text: string = "error: the kernel gives no random bytes for a proof (lib/zkp.al)\n"
    let e: i64 = __os_write(2, text, __str_len(text))
    __os_exit(101)
}

// n random scalars from ks on: from rand (64 bytes each) or the system
fn zs_random(z: i64, ks: i64, n: i64, rand: [u8]) (r: i64) secret rand {
    let b: i64 = __alloca(64)
    for i in 0..n {
        if rand.len == 0 {
            if __random(b, 64) != 0 { zkp_no_random() }
        } else {
            for k in 0..64 { __byte_store(b, k, rand[64 * i + k]) }
        }
        mut r = zs_uniform(z, ks + i * ZKP_SC, b)
    }
    for k in 0..64 { __byte_store(b, k, 0) }
    mut r = 0
}

// --- the transcript -----------------------------------------------------------

// A transcript: the state of SHA-512 over what went in, each piece with
// its label and its length.  label: the caller's bytes it starts with.
fn zkp_transcript_new(label: [u8]) (r: i64) {
    mut r = __malloc(sha512_size())
    let e: i64 = sha512_init(r)
    mut e = zkp_absorb(r, "zkp/v1", label.ptr, label.len)
}

fn zkp_transcript_free(t: i64) (r: i64) {
    __release(t, sha512_size())
    mut r = 0
}

// The n bytes at p into the transcript t under the label s
fn zkp_absorb(t: i64, s: string, p: i64, n: i64) (r: i64) {
    let w: i64 = __alloca(16)
    let len: i64 = str_len(s)
    __byte_store(w, 0, len)
    mut r = sha512_add(t, w, 1)
    mut r = sha512_add(t, s + 0, len)
    for k in 0..8 { __byte_store(w, k, (n >> (56 - 8 * k)) & 255) }
    mut r = sha512_add(t, w, 8)
    mut r = sha512_add(t, p, n)
}

// The encoding of the point p into t
fn zkp_absorb_point(z: i64, t: i64, s: string, p: i64) (r: i64) {
    let b: i64 = __alloca(48)
    mut r = zg_encode(z, b, p)
    mut r = zkp_absorb(t, s, b, zkp_point_bytes(z))
}

// The scalar f into t
fn zkp_absorb_scalar(z: i64, t: i64, s: string, f: i64) (r: i64) {
    let b: i64 = __alloca(32)
    mut r = zs_write(z, b, f)
    mut r = zkp_absorb(t, s, b, 32)
}

// The challenge h of t under the label s: SHA-512 of what went in and the
// label, modulo the order; the 64 bytes go into t too.
fn zkp_challenge(z: i64, t: i64, s: string, h: i64) (r: i64) {
    let st: i64 = __alloca(sha512_size())
    let d: i64 = __alloca(64)
    for i in 0..sha512_size() / 8 { __mem_store(st + i * 8, __mem_load(t + i * 8)) }
    mut r = zkp_absorb(st, s, d, 0)
    mut r = sha512_end(st, d)
    mut r = zs_uniform(z, h, d)
    mut r = zkp_absorb(t, "challenge", d, 64)
}

// --- Pedersen commitments -----------------------------------------------------

// cv = v G + r H (encoded), v and r scalars of 32 bytes: 0, or -1 when one
// is not below the order
fn zkp_commit(z: i64, cv: [u8], v: [u8], rb: [u8]) (r: i64) secret v, rb {
    mut r = -1
    if cv.len != zkp_point_bytes(z) || v.len != 32 || rb.len != 32 { return }
    let pts: i64 = __malloc(2 * ZKP_PT)
    let ks: i64 = __malloc(2 * ZKP_SC)
    let p: i64 = __alloca(ZKP_PT)
    let bad: i64 = zs_read(z, ks, v.ptr) | zs_read(z, ks + ZKP_SC, rb.ptr)
    mut r = zg_copy(z, pts, zg_base(z))
    mut r = zg_copy(z, pts + ZKP_PT, z + 64)
    mut r = zg_msm(z, p, pts, ks, 2)
    mut r = zg_encode(z, public(cv.ptr), p)
    mut r = zs_zero(ks)
    mut r = zs_zero(ks + ZKP_SC)
    __release(pts, 2 * ZKP_PT)
    __release(ks, 2 * ZKP_SC)
    mut r = public(bad)
}

// The encoding of the second generator H at out
fn zkp_h(z: i64, out: [u8]) (r: i64) {
    mut r = zg_encode(z, out.ptr, z + 64)
}

// --- linear relations ------------------------------------------------------------
//
// A statement: m relations Y_j = sum_i x_i B_(j,i) of n secrets.  bases
// holds the m n encoded bases (row by row, zkp_point_bytes each; all zero
// bytes: no term), ys the m encoded Y_j.

// The points of the bases and the Ys into pts (m n of them) and yp (m):
// 0, or -1 for an encoding that is no point.  A base of zero bytes is the
// point at infinity (no term).
fn zkp_lin_points(z: i64, pts: i64, yp: i64, bases: [u8], ys: [u8], m: i64, n: i64) (r: i64) {
    let es: i64 = zkp_point_bytes(z)
    mut r = 0
    for k in 0..m * n {
        let any: i64 = 0
        for i in 0..es { mut any = any | bases[k * es + i] }
        if any == 0 {
            let e: i64 = zg_zero(z, pts + k * ZKP_PT)
        } else if zg_decode(z, pts + k * ZKP_PT, bases.ptr + k * es) != 0 {
            mut r = -1
        }
    }
    // (no Ys: the commitments only)
    if ys.len > 0 {
        for j in 0..m {
            if zg_decode(z, yp + j * ZKP_PT, ys.ptr + j * es) != 0 { mut r = -1 }
        }
    }
}

// The commitments T_j = sum_i k_i B_(j,i) (encoded, m of them) of the n
// scalars ks (32 bytes each): 0, or -1.
fn zkp_lin_commit(z: i64, ts: [u8], bases: [u8], ks: [u8], m: i64, n: i64) (r: i64) secret ks {
    let es: i64 = zkp_point_bytes(z)
    mut r = -1
    if ts.len != m * es || bases.len != m * n * es || ks.len != 32 * n { return }
    let pts: i64 = __malloc(m * n * ZKP_PT + 8)
    let yp: i64 = __malloc(ZKP_PT)
    let kk: i64 = __malloc(n * ZKP_SC + 8)
    let p: i64 = __alloca(ZKP_PT)
    let bad: i64 = 0
    for i in 0..n { mut bad = bad | zs_read(z, kk + i * ZKP_SC, ks.ptr + 32 * i) }
    let ok: i64 = zkp_lin_points(z, pts, yp, bases, ts[0..0], m, n)
    for j in 0..m {
        mut r = zg_msm(z, p, pts + j * n * ZKP_PT, kk, n)
        mut r = zg_encode(z, public(ts.ptr + j * es), p)
    }
    for i in 0..n * 10 { __mem_store(kk + i * 8, 0) }
    __release(pts, m * n * ZKP_PT + 8)
    __release(yp, ZKP_PT)
    __release(kk, n * ZKP_SC + 8)
    mut r = public(bad) | ok
}

// The responses s_i = k_i + c x_i (32 bytes each) of the n secrets xs and
// the scalars ks under the challenge c (32 bytes): 0, or -1.
fn zkp_lin_respond(z: i64, ss: [u8], xs: [u8], ks: [u8], c: [u8], n: i64) (r: i64) secret xs, ks {
    mut r = -1
    if ss.len != 32 * n || xs.len != 32 * n || ks.len != 32 * n || c.len != 32 { return }
    let a: i64 = __alloca(ZKP_SC)
    let b: i64 = __alloca(ZKP_SC)
    let cc: i64 = __alloca(ZKP_SC)
    let bad: i64 = zs_read(z, cc, c.ptr)
    for i in 0..n {
        mut bad = bad | zs_read(z, a, xs.ptr + 32 * i) | zs_read(z, b, ks.ptr + 32 * i)
        mut r = zs_mul(z, a, a, cc)
        mut r = zs_add(z, a, a, b)
        mut r = zs_write(z, public(ss.ptr + 32 * i), a)
    }
    mut r = zs_zero(a)
    mut r = zs_zero(b)
    mut r = public(bad)
}

// The commitments again, from the responses: T_j = sum_i s_i B_(j,i) - c
// Y_j (encoded): 0, or -1.
fn zkp_lin_recommit(z: i64, ts: [u8], bases: [u8], ys: [u8], ss: [u8], c: [u8], m: i64, n: i64) (r: i64) {
    let es: i64 = zkp_point_bytes(z)
    mut r = -1
    if ts.len != m * es || bases.len != m * n * es || ys.len != m * es || ss.len != 32 * n || c.len != 32 { return }
    let pts: i64 = __malloc((m * n + m) * ZKP_PT + 8)
    let yp: i64 = __malloc(m * ZKP_PT + 8)
    let kk: i64 = __malloc((n + 1) * ZKP_SC + 8)
    let row: i64 = __malloc((n + 1) * ZKP_PT + 8)
    let p: i64 = __alloca(ZKP_PT)
    let bad: i64 = zkp_lin_points(z, pts, yp, bases, ys, m, n)
    for i in 0..n { mut bad = bad | zs_read(z, kk + i * ZKP_SC, ss.ptr + 32 * i) }
    mut bad = bad | zs_read(z, kk + n * ZKP_SC, c.ptr)
    mut r = zs_neg(z, kk + n * ZKP_SC, kk + n * ZKP_SC)
    if bad == 0 {
        for j in 0..m {
            for i in 0..n { mut r = zg_copy(z, row + i * ZKP_PT, pts + (j * n + i) * ZKP_PT) }
            mut r = zg_copy(z, row + n * ZKP_PT, yp + j * ZKP_PT)
            mut r = zg_msm(z, p, row, kk, n + 1)
            mut r = zg_encode(z, ts.ptr + j * es, p)
        }
    }
    __release(pts, (m * n + m) * ZKP_PT + 8)
    __release(yp, m * ZKP_PT + 8)
    __release(kk, (n + 1) * ZKP_SC + 8)
    __release(row, (n + 1) * ZKP_PT + 8)
    mut r = bad
}

// The statement into the transcript: the bases, the Ys and the Ts
fn zkp_lin_absorb(z: i64, t: i64, bases: [u8], ys: [u8], ts: [u8]) (r: i64) {
    mut r = zkp_absorb(t, "lin/bases", bases.ptr, bases.len)
    mut r = zkp_absorb(t, "lin/ys", ys.ptr, ys.len)
    mut r = zkp_absorb(t, "lin/ts", ts.ptr, ts.len)
}

// A proof (32 (n + 1) bytes: c, then s_1 .. s_n) of the n secrets xs (32
// bytes each) of the statement, in the transcript t: 0, or -1.
fn zkp_lin_prove(z: i64, t: i64, proof: [u8], bases: [u8], ys: [u8], xs: [u8], m: i64, n: i64, rand: [u8]) (r: i64) secret xs, rand {
    let es: i64 = zkp_point_bytes(z)
    mut r = -1
    if proof.len != 32 * (n + 1) || xs.len != 32 * n || ys.len != m * es || (rand.len != 0 && rand.len != 64 * n) { return }
    // the random k_i, as bytes
    let kk: i64 = __malloc(n * ZKP_SC + 8)
    let kb: [u8] = make([u8], 32 * n)
    mut r = zs_random(z, kk, n, rand)
    for i in 0..n { mut r = zs_write(z, kb.ptr + 32 * i, kk + i * ZKP_SC) }
    let ts: [u8] = make([u8], m * es)
    let bad: i64 = zkp_lin_commit(z, ts, bases, kb, m, n)
    mut r = zkp_lin_absorb(z, t, bases, ys, ts)
    let c: i64 = __alloca(ZKP_SC)
    mut r = zkp_challenge(z, t, "lin/c", c)
    mut r = zs_write(z, public(proof.ptr), c)
    mut bad = bad | zkp_lin_respond(z, proof[32..32 * (n + 1)], xs, kb, proof[0..32], n)
    for i in 0..kb.len { mut kb[i] = 0 }
    for i in 0..n * 10 { __mem_store(kk + i * 8, 0) }
    free(kb)
    free(ts)
    __release(kk, n * ZKP_SC + 8)
    mut r = bad
}

// 1 when proof shows the statement in the transcript t, else 0
fn zkp_lin_verify(z: i64, t: i64, proof: [u8], bases: [u8], ys: [u8], m: i64, n: i64) (r: i64) {
    let es: i64 = zkp_point_bytes(z)
    mut r = 0
    if proof.len != 32 * (n + 1) || ys.len != m * es || bases.len != m * n * es { return }
    let ts: [u8] = make([u8], m * es)
    if zkp_lin_recommit(z, ts, bases, ys, proof[32..32 * (n + 1)], proof[0..32], m, n) == 0 {
        mut r = zkp_lin_absorb(z, t, bases, ys, ts)
        let c: i64 = __alloca(ZKP_SC)
        let c2: i64 = __alloca(ZKP_SC)
        mut r = zkp_challenge(z, t, "lin/c", c)
        let e: i64 = zs_read(z, c2, proof.ptr)
        // whether a proof holds is public
        mut r = public(zs_eq(z, c, c2))
    }
    free(ts)
}

// Schnorr: knowledge of x with y = x b (64 bytes)
fn zkp_schnorr_prove(z: i64, t: i64, proof: [u8], x: [u8], b: [u8], y: [u8], rand: [u8]) (r: i64) secret x, rand {
    mut r = zkp_lin_prove(z, t, proof, b, y, x, 1, 1, rand)
}

fn zkp_schnorr_verify(z: i64, t: i64, proof: [u8], b: [u8], y: [u8]) (r: i64) {
    mut r = zkp_lin_verify(z, t, proof, b, y, 1, 1)
}

// The same x in y1 = x b1 and y2 = x b2 (64 bytes)
fn zkp_eq_prove(z: i64, t: i64, proof: [u8], x: [u8], bs: [u8], ys: [u8], rand: [u8]) (r: i64) secret x, rand {
    mut r = zkp_lin_prove(z, t, proof, bs, ys, x, 2, 1, rand)
}

fn zkp_eq_verify(z: i64, t: i64, proof: [u8], bs: [u8], ys: [u8]) (r: i64) {
    mut r = zkp_lin_verify(z, t, proof, bs, ys, 2, 1)
}

// --- range proofs (Bulletproofs) ---------------------------------------------
//
// That the number v of V = v G + gamma H lies in 0 .. 2^n - 1, n 8, 16, 32
// or 64 (Bunz, Bootle, Boneh, Poelstra, Wuille and Maxwell, 2018), with
// the generators G_i, H_i (n of each) and U hashed from their names.  The
// bits of v are a_L, a_R = a_L - 1; with challenges y and z the conditions
// become one inner product, and the prover shows l(x) and r(x) only
// through the inner-product argument, log2 n rounds that halve them:
//
//   l(x) = a_L - z 1 + s_L x
//   r(x) = y^n o (a_R + z 1 + s_R x) + z^2 2^n
//   t = <l, r> = t0 + t1 x + t2 x^2,  T_k = t_k G + tau_k H
//
// The verifier checks t G + tau_x H = z^2 V + delta G + x T1 + x^2 T2,
// delta = (z - z^2) <1, y^n> - z^3 <1, 2^n>, and the argument as one sum
// of products that must be the identity:
//
//   A + x S - mu H + w (t - a b) U + sum_j (u_j^2 L_j + u_j^-2 R_j)
//     + sum_i (-z - a s_i) G_i + sum_i (z + (z^2 2^i - b / s_i) y^-i) H_i
//
// where s_i is the product of u_j (u_j^-1) over the rounds j in which i
// was in the upper (lower) half.  The transcript gets V and n, A and S
// (then y, z), T1 and T2 (x), tau_x, mu and t (w), each L and R (u).
//
// A proof: A, S, T1, T2, tau_x, mu, t, then L and R of each round, then a
// and b: zkp_range_size(z, n) bytes (672 for 64 bits on ristretto255).

// The generators G_i, H_i (i below n, pairs ZKP_PT apart) made as far as
// needed: their memory.
fn zkp_gens(z: i64, n: i64) (r: i64) {
    if n > __mem_load(z + 40) {
        let g: i64 = __malloc(n * 2 * ZKP_PT)
        let had: i64 = __mem_load(z + 32)
        for i in 0..had * 2 * ZKP_PT / 8 {
            __mem_store(g + i * 8, __mem_load(__mem_load(z + 24) + i * 8))
        }
        if __mem_load(z + 40) > 0 {
            __release(__mem_load(z + 24), __mem_load(z + 40) * 2 * ZKP_PT)
        }
        __mem_store(z + 24, g)
        __mem_store(z + 40, n)
    }
    let i: i64 = __mem_load(z + 32)
    let g: i64 = __mem_load(z + 24)
    while i < n {
        mut r = zkp_hash_name(z, g + 2 * i * ZKP_PT, "zkp/bulletproofs/G", i)
        mut r = zkp_hash_name(z, g + (2 * i + 1) * ZKP_PT, "zkp/bulletproofs/H", i)
        mut i = i + 1
    }
    if n > __mem_load(z + 32) { __mem_store(z + 32, n) }
    mut r = g
}

fn zkp_log2(n: i64) (r: i64) {
    mut r = 0
    while (1 << r) < n { mut r = r + 1 }
}

// The bytes of a range proof of n bits.
fn zkp_range_size(z: i64, n: i64) (r: i64) {
    mut r = (4 + 2 * zkp_log2(n)) * zkp_point_bytes(z) + 5 * 32
}

// <f, g> of two vectors of n scalars into h
fn zs_inner(z: i64, h: i64, f: i64, g: i64, n: i64) (r: i64) {
    let t: i64 = __alloca(ZKP_SC)
    mut r = zs_zero(h)
    for i in 0..n {
        mut r = zs_mul(z, t, f + i * ZKP_SC, g + i * ZKP_SC)
        mut r = zs_add(z, h, h, t)
    }
}

// A range proof that the number v (below 2^n) of the commitment cv = v G
// + gamma H lies in 0 .. 2^n - 1, in the transcript t; rand 64 bytes for
// each of 4 + 2 n random scalars, or empty.  0, or -1.  A v of 2^n or
// more gives a proof that does not hold.
fn zkp_range_prove(z: i64, t: i64, proof: [u8], cv: [u8], v: i64, gamma: [u8], n: i64, rand: [u8]) (r: i64) secret v, gamma, rand {
    let es: i64 = zkp_point_bytes(z)
    let k: i64 = zkp_log2(n)
    mut r = -1
    if (n != 8 && n != 16 && n != 32 && n != 64) || proof.len != zkp_range_size(z, n) || gamma.len != 32 || cv.len != es { return }
    if rand.len != 0 && rand.len != 64 * (4 + 2 * n) { return }
    let gens: i64 = zkp_gens(z, n)
    let ss: i64 = __malloc((12 * n + 32) * ZKP_SC)
    let al: i64 = ss
    let ar: i64 = ss + n * ZKP_SC
    let sl: i64 = ss + 2 * n * ZKP_SC
    let sr: i64 = ss + 3 * n * ZKP_SC
    let l0: i64 = ss + 4 * n * ZKP_SC
    let r0: i64 = ss + 5 * n * ZKP_SC
    let r1: i64 = ss + 6 * n * ZKP_SC
    let yn: i64 = ss + 7 * n * ZKP_SC
    let ks: i64 = ss + 8 * n * ZKP_SC     // scalars of the products, 2 n + 1
    let rs: i64 = ss + 11 * n * ZKP_SC    // alpha, rho, tau1, tau2 and more
    let pts: i64 = __malloc((4 * n + 8) * ZKP_PT)
    let gv: i64 = pts                     // the G_i, then folded
    let hv: i64 = pts + n * ZKP_PT        // y^-i H_i, then folded
    let ms: i64 = pts + 2 * n * ZKP_PT    // the points of a product, 2 n + 1
    let p: i64 = __alloca(ZKP_PT)
    let sc: i64 = __alloca(16 * ZKP_SC)
    let y: i64 = sc
    let zz: i64 = sc + ZKP_SC
    let x: i64 = sc + 2 * ZKP_SC
    let w: i64 = sc + 3 * ZKP_SC
    let u: i64 = sc + 4 * ZKP_SC
    let ui: i64 = sc + 5 * ZKP_SC
    let a1: i64 = sc + 6 * ZKP_SC
    let a2: i64 = sc + 7 * ZKP_SC
    let a3: i64 = sc + 8 * ZKP_SC
    let one: i64 = sc + 9 * ZKP_SC
    let g: i64 = sc + 10 * ZKP_SC
    let t1: i64 = sc + 11 * ZKP_SC
    let t2: i64 = sc + 12 * ZKP_SC
    let z2: i64 = sc + 13 * ZKP_SC
    let bad: i64 = zs_read(z, g, gamma.ptr)
    // alpha, rho, tau1, tau2 (rs), then s_L and s_R
    let rnd: i64 = __malloc((4 + 2 * n) * ZKP_SC)
    mut r = zs_random(z, rnd, 4 + 2 * n, rand)
    for i in 0..4 { mut r = zs_copy(rs + i * ZKP_SC, rnd + i * ZKP_SC) }
    for i in 0..n {
        mut r = zs_copy(sl + i * ZKP_SC, rnd + (4 + i) * ZKP_SC)
        mut r = zs_copy(sr + i * ZKP_SC, rnd + (4 + n + i) * ZKP_SC)
    }
    mut r = zs_one(z, one)
    // a_L: the bits of v; a_R = a_L - 1
    for i in 0..n {
        mut r = zs_small(z, al + i * ZKP_SC, (v >> i) & 1)
        mut r = zs_sub(z, ar + i * ZKP_SC, al + i * ZKP_SC, one)
    }
    // A = alpha H + <a_L, G> + <a_R, H>, S = rho H + <s_L, G> + <s_R, H>
    for i in 0..n {
        mut r = zg_copy(z, ms + i * ZKP_PT, gens + 2 * i * ZKP_PT)
        mut r = zg_copy(z, ms + (n + i) * ZKP_PT, gens + (2 * i + 1) * ZKP_PT)
    }
    mut r = zg_copy(z, ms + 2 * n * ZKP_PT, z + 64)
    for i in 0..n {
        mut r = zs_copy(ks + i * ZKP_SC, al + i * ZKP_SC)
        mut r = zs_copy(ks + (n + i) * ZKP_SC, ar + i * ZKP_SC)
    }
    mut r = zs_copy(ks + 2 * n * ZKP_SC, rs)
    mut r = zg_msm(z, p, ms, ks, 2 * n + 1)
    mut r = zg_encode(z, public(proof.ptr), p)
    for i in 0..n {
        mut r = zs_copy(ks + i * ZKP_SC, sl + i * ZKP_SC)
        mut r = zs_copy(ks + (n + i) * ZKP_SC, sr + i * ZKP_SC)
    }
    mut r = zs_copy(ks + 2 * n * ZKP_SC, rs + ZKP_SC)
    mut r = zg_msm(z, p, ms, ks, 2 * n + 1)
    mut r = zg_encode(z, public(proof.ptr + es), p)
    // y, z
    let nb: i64 = __alloca(8)
    for i in 0..8 { __byte_store(nb, i, (n >> (56 - 8 * i)) & 255) }
    mut r = zkp_absorb(t, "range/V", cv.ptr, es)
    mut r = zkp_absorb(t, "range/n", nb, 8)
    mut r = zkp_absorb(t, "range/A", proof.ptr, es)
    mut r = zkp_absorb(t, "range/S", proof.ptr + es, es)
    mut r = zkp_challenge(z, t, "range/y", y)
    mut r = zkp_challenge(z, t, "range/z", zz)
    mut r = zs_mul(z, z2, zz, zz)
    // l0 = a_L - z, r0 = y^i (a_R + z) + z^2 2^i, r1 = y^i s_R
    mut r = zs_copy(a1, one)            // y^i
    mut r = zs_copy(a2, one)            // 2^i
    for i in 0..n {
        mut r = zs_copy(yn + i * ZKP_SC, a1)
        mut r = zs_sub(z, l0 + i * ZKP_SC, al + i * ZKP_SC, zz)
        mut r = zs_add(z, a3, ar + i * ZKP_SC, zz)
        mut r = zs_mul(z, a3, a3, a1)
        mut r = zs_mul(z, r0 + i * ZKP_SC, z2, a2)
        mut r = zs_add(z, r0 + i * ZKP_SC, r0 + i * ZKP_SC, a3)
        mut r = zs_mul(z, r1 + i * ZKP_SC, sr + i * ZKP_SC, a1)
        mut r = zs_mul(z, a1, a1, y)
        mut r = zs_add(z, a2, a2, a2)
    }
    // t1 = <l0, r1> + <s_L, r0>, t2 = <s_L, r1>
    mut r = zs_inner(z, t1, l0, r1, n)
    mut r = zs_inner(z, a3, sl, r0, n)
    mut r = zs_add(z, t1, t1, a3)
    mut r = zs_inner(z, t2, sl, r1, n)
    // T1 = t1 G + tau1 H, T2 = t2 G + tau2 H
    mut r = zg_copy(z, ms, zg_base(z))
    mut r = zg_copy(z, ms + ZKP_PT, z + 64)
    mut r = zs_copy(ks, t1)
    mut r = zs_copy(ks + ZKP_SC, rs + 2 * ZKP_SC)
    mut r = zg_msm(z, p, ms, ks, 2)
    mut r = zg_encode(z, public(proof.ptr + 2 * es), p)
    mut r = zs_copy(ks, t2)
    mut r = zs_copy(ks + ZKP_SC, rs + 3 * ZKP_SC)
    mut r = zg_msm(z, p, ms, ks, 2)
    mut r = zg_encode(z, public(proof.ptr + 3 * es), p)
    mut r = zkp_absorb(t, "range/T1", proof.ptr + 2 * es, es)
    mut r = zkp_absorb(t, "range/T2", proof.ptr + 3 * es, es)
    mut r = zkp_challenge(z, t, "range/x", x)
    // l = l0 + s_L x (into l0), r = r0 + r1 x (into r0)
    for i in 0..n {
        mut r = zs_mul(z, a3, sl + i * ZKP_SC, x)
        mut r = zs_add(z, l0 + i * ZKP_SC, l0 + i * ZKP_SC, a3)
        mut r = zs_mul(z, a3, r1 + i * ZKP_SC, x)
        mut r = zs_add(z, r0 + i * ZKP_SC, r0 + i * ZKP_SC, a3)
    }
    // tau_x = tau2 x^2 + tau1 x + z^2 gamma, mu = alpha + rho x, t = <l, r>
    let at: i64 = 4 * es
    mut r = zs_mul(z, a1, rs + 3 * ZKP_SC, x)
    mut r = zs_add(z, a1, a1, rs + 2 * ZKP_SC)
    mut r = zs_mul(z, a1, a1, x)
    mut r = zs_mul(z, a2, z2, g)
    mut r = zs_add(z, a1, a1, a2)
    mut r = zs_write(z, public(proof.ptr + at), a1)
    mut r = zs_mul(z, a1, rs + ZKP_SC, x)
    mut r = zs_add(z, a1, a1, rs)
    mut r = zs_write(z, public(proof.ptr + at + 32), a1)
    mut r = zs_inner(z, a1, l0, r0, n)
    mut r = zs_write(z, public(proof.ptr + at + 64), a1)
    mut r = zkp_absorb(t, "range/scalars", proof.ptr + at, 96)
    mut r = zkp_challenge(z, t, "range/w", w)
    // Q = w U (public), the generators G_i and y^-i H_i
    let q: i64 = __alloca(ZKP_PT)
    mut r = zs_inv(z, a2, y)
    mut r = zs_copy(a1, one)
    for i in 0..n {
        mut r = zg_copy(z, gv + i * ZKP_PT, gens + 2 * i * ZKP_PT)
        mut r = zg_msm(z, hv + i * ZKP_PT, gens + (2 * i + 1) * ZKP_PT, a1, 1)
        mut r = zs_mul(z, a1, a1, a2)
    }
    mut r = zg_msm(z, q, z + 424, w, 1)
    // the inner-product argument on a = l, b = r
    let m: i64 = n
    let pos: i64 = at + 96
    for j in 0..k {
        mut m = m / 2
        // L = <a_lo, G_hi> + <b_hi, H_lo> + <a_lo, b_hi> Q
        for i in 0..m {
            mut r = zg_copy(z, ms + i * ZKP_PT, gv + (m + i) * ZKP_PT)
            mut r = zg_copy(z, ms + (m + i) * ZKP_PT, hv + i * ZKP_PT)
            mut r = zs_copy(ks + i * ZKP_SC, l0 + i * ZKP_SC)
            mut r = zs_copy(ks + (m + i) * ZKP_SC, r0 + (m + i) * ZKP_SC)
        }
        mut r = zg_copy(z, ms + 2 * m * ZKP_PT, q)
        mut r = zs_inner(z, ks + 2 * m * ZKP_SC, l0, r0 + m * ZKP_SC, m)
        mut r = zg_msm(z, p, ms, ks, 2 * m + 1)
        mut r = zg_encode(z, public(proof.ptr + pos), p)
        // R = <a_hi, G_lo> + <b_lo, H_hi> + <a_hi, b_lo> Q
        for i in 0..m {
            mut r = zg_copy(z, ms + i * ZKP_PT, gv + i * ZKP_PT)
            mut r = zg_copy(z, ms + (m + i) * ZKP_PT, hv + (m + i) * ZKP_PT)
            mut r = zs_copy(ks + i * ZKP_SC, l0 + (m + i) * ZKP_SC)
            mut r = zs_copy(ks + (m + i) * ZKP_SC, r0 + i * ZKP_SC)
        }
        mut r = zg_copy(z, ms + 2 * m * ZKP_PT, q)
        mut r = zs_inner(z, ks + 2 * m * ZKP_SC, l0 + m * ZKP_SC, r0, m)
        mut r = zg_msm(z, p, ms, ks, 2 * m + 1)
        mut r = zg_encode(z, public(proof.ptr + pos + es), p)
        mut r = zkp_absorb(t, "range/L", proof.ptr + pos, es)
        mut r = zkp_absorb(t, "range/R", proof.ptr + pos + es, es)
        mut r = zkp_challenge(z, t, "range/u", u)
        mut r = zs_inv(z, ui, u)
        mut pos = pos + 2 * es
        // a' = a_lo u + a_hi / u, b' = b_lo / u + b_hi u, G' = G_lo / u +
        // G_hi u, H' = H_lo u + H_hi / u
        for i in 0..m {
            mut r = zs_mul(z, a1, l0 + i * ZKP_SC, u)
            mut r = zs_mul(z, a2, l0 + (m + i) * ZKP_SC, ui)
            mut r = zs_add(z, l0 + i * ZKP_SC, a1, a2)
            mut r = zs_mul(z, a1, r0 + i * ZKP_SC, ui)
            mut r = zs_mul(z, a2, r0 + (m + i) * ZKP_SC, u)
            mut r = zs_add(z, r0 + i * ZKP_SC, a1, a2)
            mut r = zg_copy(z, ms, gv + i * ZKP_PT)
            mut r = zg_copy(z, ms + ZKP_PT, gv + (m + i) * ZKP_PT)
            mut r = zs_copy(ks, ui)
            mut r = zs_copy(ks + ZKP_SC, u)
            mut r = zg_msm(z, gv + i * ZKP_PT, ms, ks, 2)
            mut r = zg_copy(z, ms, hv + i * ZKP_PT)
            mut r = zg_copy(z, ms + ZKP_PT, hv + (m + i) * ZKP_PT)
            mut r = zs_copy(ks, u)
            mut r = zs_copy(ks + ZKP_SC, ui)
            mut r = zg_msm(z, hv + i * ZKP_PT, ms, ks, 2)
        }
    }
    mut r = zs_write(z, public(proof.ptr + pos), l0)
    mut r = zs_write(z, public(proof.ptr + pos + 32), r0)
    for i in 0..(12 * n + 32) * 10 { __mem_store(ss + i * 8, 0) }
    for i in 0..(4 + 2 * n) * 10 { __mem_store(rnd + i * 8, 0) }
    for i in 0..16 * 10 { __mem_store(sc + i * 8, 0) }
    __release(ss, (12 * n + 32) * ZKP_SC)
    __release(rnd, (4 + 2 * n) * ZKP_SC)
    __release(pts, (4 * n + 8) * ZKP_PT)
    mut r = public(bad)
}

// 1 when proof shows that the number of the commitment cv lies in 0 ..
// 2^n - 1, in the transcript t; else 0.
fn zkp_range_verify(z: i64, t: i64, proof: [u8], cv: [u8], n: i64) (r: i64) {
    let es: i64 = zkp_point_bytes(z)
    let k: i64 = zkp_log2(n)
    mut r = 0
    if (n != 8 && n != 16 && n != 32 && n != 64) || proof.len != zkp_range_size(z, n) || cv.len != es { return }
    let gens: i64 = zkp_gens(z, n)
    let np: i64 = 2 * n + 2 * k + 8
    let pts: i64 = __malloc(np * ZKP_PT)
    let ks: i64 = __malloc((np + 2 * k + 8) * ZKP_SC)
    let us: i64 = ks + np * ZKP_SC       // u_j, then 1 / u_j
    let sc: i64 = __alloca(16 * ZKP_SC)
    let y: i64 = sc
    let zz: i64 = sc + ZKP_SC
    let x: i64 = sc + 2 * ZKP_SC
    let w: i64 = sc + 3 * ZKP_SC
    let a1: i64 = sc + 4 * ZKP_SC
    let a2: i64 = sc + 5 * ZKP_SC
    let a3: i64 = sc + 6 * ZKP_SC
    let one: i64 = sc + 7 * ZKP_SC
    let tx: i64 = sc + 8 * ZKP_SC
    let mu: i64 = sc + 9 * ZKP_SC
    let th: i64 = sc + 10 * ZKP_SC
    let fa: i64 = sc + 11 * ZKP_SC
    let fb: i64 = sc + 12 * ZKP_SC
    let yi: i64 = sc + 13 * ZKP_SC
    let z2: i64 = sc + 14 * ZKP_SC
    let si: i64 = sc + 15 * ZKP_SC
    let p: i64 = __alloca(ZKP_PT)
    let id: i64 = __alloca(ZKP_PT)
    // the points: V, A, S, T1, T2, the Ls and Rs; the scalars
    let ok: i64 = 1
    let at: i64 = 4 * es
    let pos: i64 = at + 96
    if zg_decode(z, pts, cv.ptr) != 0 { mut ok = 0 }
    for i in 0..4 {
        if zg_decode(z, pts + (1 + i) * ZKP_PT, proof.ptr + i * es) != 0 { mut ok = 0 }
    }
    for j in 0..2 * k {
        if zg_decode(z, pts + (5 + j) * ZKP_PT, proof.ptr + pos + j * es) != 0 { mut ok = 0 }
    }
    if zs_read(z, tx, proof.ptr + at) != 0 || zs_read(z, mu, proof.ptr + at + 32) != 0 || zs_read(z, th, proof.ptr + at + 64) != 0 { mut ok = 0 }
    if zs_read(z, fa, proof.ptr + pos + 2 * k * es) != 0 || zs_read(z, fb, proof.ptr + pos + 2 * k * es + 32) != 0 { mut ok = 0 }
    if ok == 1 {
        // the challenges, as the prover had them
        let nb: i64 = __alloca(8)
        for i in 0..8 { __byte_store(nb, i, (n >> (56 - 8 * i)) & 255) }
        mut r = zkp_absorb(t, "range/V", cv.ptr, es)
        mut r = zkp_absorb(t, "range/n", nb, 8)
        mut r = zkp_absorb(t, "range/A", proof.ptr, es)
        mut r = zkp_absorb(t, "range/S", proof.ptr + es, es)
        mut r = zkp_challenge(z, t, "range/y", y)
        mut r = zkp_challenge(z, t, "range/z", zz)
        mut r = zkp_absorb(t, "range/T1", proof.ptr + 2 * es, es)
        mut r = zkp_absorb(t, "range/T2", proof.ptr + 3 * es, es)
        mut r = zkp_challenge(z, t, "range/x", x)
        mut r = zkp_absorb(t, "range/scalars", proof.ptr + at, 96)
        mut r = zkp_challenge(z, t, "range/w", w)
        for j in 0..k {
            mut r = zkp_absorb(t, "range/L", proof.ptr + pos + 2 * j * es, es)
            mut r = zkp_absorb(t, "range/R", proof.ptr + pos + (2 * j + 1) * es, es)
            mut r = zkp_challenge(z, t, "range/u", us + j * ZKP_SC)
            mut r = zs_inv(z, us + (k + j) * ZKP_SC, us + j * ZKP_SC)
        }
        mut r = zs_one(z, one)
        mut r = zs_mul(z, z2, zz, zz)
        // (1): (t - delta) G + tau_x H - z^2 V - x T1 - x^2 T2 = 0, delta =
        // (z - z^2) <1, y^n> - z^3 <1, 2^n>
        let m6: i64 = __malloc(6 * ZKP_PT)
        let k6: i64 = __malloc(6 * ZKP_SC)
        mut r = zs_zero(a1)                 // <1, y^n>
        mut r = zs_zero(a2)                 // <1, 2^n>
        mut r = zs_copy(a3, one)
        mut r = zs_copy(yi, one)
        for i in 0..n {
            mut r = zs_add(z, a1, a1, yi)
            mut r = zs_add(z, a2, a2, a3)
            mut r = zs_mul(z, yi, yi, y)
            mut r = zs_add(z, a3, a3, a3)
        }
        mut r = zs_sub(z, a3, zz, z2)
        mut r = zs_mul(z, a1, a1, a3)
        mut r = zs_mul(z, a3, z2, zz)
        mut r = zs_mul(z, a2, a2, a3)
        mut r = zs_sub(z, a1, a1, a2)        // delta
        mut r = zs_sub(z, k6, th, a1)
        mut r = zs_copy(k6 + ZKP_SC, tx)
        mut r = zs_neg(z, k6 + 2 * ZKP_SC, z2)
        mut r = zs_neg(z, k6 + 3 * ZKP_SC, x)
        mut r = zs_mul(z, a3, x, x)
        mut r = zs_neg(z, k6 + 4 * ZKP_SC, a3)
        mut r = zg_copy(z, m6, zg_base(z))
        mut r = zg_copy(z, m6 + ZKP_PT, z + 64)
        mut r = zg_copy(z, m6 + 2 * ZKP_PT, pts)
        mut r = zg_copy(z, m6 + 3 * ZKP_PT, pts + 3 * ZKP_PT)
        mut r = zg_copy(z, m6 + 4 * ZKP_PT, pts + 4 * ZKP_PT)
        mut r = zg_msm(z, p, m6, k6, 5)
        mut r = zg_zero(z, id)
        let one1: i64 = zg_eq(z, p, id)
        __release(m6, 6 * ZKP_PT)
        __release(k6, 6 * ZKP_SC)
        // (2): A + x S - mu H + w (t - a b) U + sum_j (u_j^2 L_j + u_j^-2
        // R_j) + sum_i (-z - a s_i) G_i + sum_i (z + (z^2 2^i - b / s_i)
        // y^-i) H_i = 0
        let big: i64 = __malloc(np * ZKP_PT)
        let c: i64 = 0
        mut r = zg_copy(z, big, pts + ZKP_PT)
        mut r = zs_copy(ks, one)
        mut r = zg_copy(z, big + ZKP_PT, pts + 2 * ZKP_PT)
        mut r = zs_copy(ks + ZKP_SC, x)
        mut r = zg_copy(z, big + 2 * ZKP_PT, z + 64)
        mut r = zs_neg(z, ks + 2 * ZKP_SC, mu)
        mut r = zg_copy(z, big + 3 * ZKP_PT, z + 424)
        mut r = zs_mul(z, a1, fa, fb)
        mut r = zs_sub(z, a1, th, a1)
        mut r = zs_mul(z, ks + 3 * ZKP_SC, a1, w)
        mut c = 4
        for j in 0..k {
            mut r = zg_copy(z, big + c * ZKP_PT, pts + (5 + 2 * j) * ZKP_PT)
            mut r = zs_mul(z, ks + c * ZKP_SC, us + j * ZKP_SC, us + j * ZKP_SC)
            mut r = zg_copy(z, big + (c + 1) * ZKP_PT, pts + (6 + 2 * j) * ZKP_PT)
            mut r = zs_mul(z, ks + (c + 1) * ZKP_SC, us + (k + j) * ZKP_SC, us + (k + j) * ZKP_SC)
            mut c = c + 2
        }
        mut r = zs_inv(z, a3, y)            // 1 / y
        mut r = zs_copy(yi, one)            // y^-i
        mut r = zs_copy(a2, z2)             // z^2 2^i
        for i in 0..n {
            // s_i: u_j for the rounds in which i was in the upper half
            mut r = zs_copy(si, one)
            for j in 0..k {
                if ((i >> (k - 1 - j)) & 1) == 1 {
                    mut r = zs_mul(z, si, si, us + j * ZKP_SC)
                } else {
                    mut r = zs_mul(z, si, si, us + (k + j) * ZKP_SC)
                }
            }
            mut r = zg_copy(z, big + c * ZKP_PT, gens + 2 * i * ZKP_PT)
            mut r = zs_mul(z, a1, fa, si)
            mut r = zs_add(z, a1, a1, zz)
            mut r = zs_neg(z, ks + c * ZKP_SC, a1)
            mut r = zg_copy(z, big + (c + 1) * ZKP_PT, gens + (2 * i + 1) * ZKP_PT)
            mut r = zs_inv(z, a1, si)
            mut r = zs_mul(z, a1, a1, fb)
            mut r = zs_sub(z, a1, a2, a1)
            mut r = zs_mul(z, a1, a1, yi)
            mut r = zs_add(z, ks + (c + 1) * ZKP_SC, a1, zz)
            mut c = c + 2
            mut r = zs_mul(z, yi, yi, a3)
            mut r = zs_add(z, a2, a2, a2)
        }
        mut r = zg_msm(z, p, big, ks, c)
        let two: i64 = zg_eq(z, p, id)
        __release(big, np * ZKP_PT)
        mut r = public(one1 & two)
    }
    __release(pts, np * ZKP_PT)
    __release(ks, (np + 2 * k + 8) * ZKP_SC)
}
