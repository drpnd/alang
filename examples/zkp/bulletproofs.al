// examples/zkp/bulletproofs.al: the range proof of Bulletproofs (Bunz,
// Bootle, Boneh, Poelstra, Wuille and Maxwell, 2018): that the number v
// of a commitment V = v B + gamma H lies in 0 .. 2^n - 1, in
// 2 log2(n) + 9 numbers instead of the 6 n of range_proof.al.
//
//   bulletproofs demo                      sizes, cheats, changed proofs
//   bulletproofs prove VALUE BITS          V, its blinding gamma and a
//                                          proof (BITS: 1, 2, 4 ... 64)
//   bulletproofs forge VALUE BITS          the same from a prover that
//                                          cheats on a VALUE of 2^BITS or
//                                          more
//   bulletproofs verify BITS V PROOF       "valid" (status 0) or
//                                          "invalid" (status 1)
//
// The commitment is the one of range_proof.al.  Beside B and H there are
// 2 n + 1 more generators G_i, H_i and U, made from hashes as H is
// (group.al), so that nobody knows a relation between any of them.
//
// The idea: the bits of v are a vector a_L with
//
//   <a_L, 2^n> = v,   a_L o a_R = 0,   a_R = a_L - 1
//
// (2^n is the vector 1, 2, 4 ...; o multiplies element by element).  With
// challenges y and z the three become one equation of inner products,
// and with blindings s_L, s_R and a challenge x the prover reveals only
// the two vectors l = l(x), r = r(x) of a polynomial whose inner product
// t(x) = <l(x), r(x)> it has committed to (T1, T2):
//
//   l(x) = a_L - z 1 + s_L x
//   r(x) = y^n o (a_R + z 1 + s_R x) + z^2 2^n
//   t(x) = t0 + t1 x + t2 x^2,  t0 = z^2 v + delta(y, z)
//   delta(y, z) = (z - z^2) <1, y^n> - z^3 <1, 2^n>
//
// The verifier checks
//
//   t B + tau_x H = z^2 V + delta(y, z) B + x T1 + x^2 T2        (1)
//
// (t, the claimed t(x), is right for v and V only when the bits are
// bits) and that l and r are made of what A and S committed to, with
// inner product t:
//
//   P = A + x S - z <1, G> + <z y^n + z^2 2^n, H'> - mu H + t Q    (2)
//     = <l, G> + <r, H'> + <l, r> Q
//
// where H'_i = y^-i H_i and Q = w U for one more challenge w.  The
// vectors l and r would be 2 n numbers; the inner-product argument
// proves (2) instead with log2(n) pairs of points L, R and two numbers:
// each round halves the vectors and the generators, folded with a
// challenge u,
//
//   a' = a_lo u + a_hi / u      G' = G_lo / u + G_hi u
//   b' = b_lo / u + b_hi u      H' = H_lo u + H_hi / u
//   P' = u^2 L + P + R / u^2
//
// where L and R are the cross terms (<a_lo, G_hi> + <b_hi, H_lo> +
// <a_lo, b_hi> Q, and the other way round), until a and b are numbers
// and the verifier checks P = a G + b H + a b Q.
//
// A proof is A, S, T1, T2, tau_x, mu, t, then L and R of each round, then
// a and b: 32 (2 log2 n + 9) bytes.  The challenges come from one
// transcript that grows (Fiat-Shamir): y, z after V, A and S; x after
// T1 and T2; w after tau_x, mu and t; each u after its L and R.
//
// The verifier here folds the generators as the prover does, which is
// the easiest to follow; a fast one computes the folded generators as one
// sum of the G_i and H_i (tests/zkp_ref.py does that).
//
// An example to learn from, not reviewed cryptography (group.al).

import "examples/zkp/group.al"

let g_bp_n: i64           // how many G_i and H_i there are
let g_gv: [i64]           // G_0 .. G_(n-1), 40 words each
let g_hv: [i64]           // H_0 .. H_(n-1)
let g_upt: [i64]          // U
let g_why: i64            // why the last check failed: see bp_verify

// === Vectors ===
//
// A vector of points is 40 n words, one of scalars 8 n.

fn pv(v: [i64], i: i64) (r: [i64]) {
    v[40 * i..40 * i + 40]
}

fn sv(v: [i64], i: i64) (r: [i64]) {
    v[8 * i..8 * i + 8]
}

// out = s_0 P_0 + ... + s_(n-1) P_(n-1)
fn msm(out: [i64], s: [i64], p: [i64], n: i64) (r: i64) {
    let t: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_zero(out)
    for i in 0..n {
        mut r = pt_mul(t, pv(p, i), sv(s, i))
        mut r = pt_add(out, out, t)
    }
}

// c = <a, b> = a_0 b_0 + ... + a_(n-1) b_(n-1)
fn inner(c: [i64], a: [i64], b: [i64], n: i64) (r: i64) {
    let t: [i64] = view([i64], __alloca(64), 8)
    mut r = sc_set(c, 0)
    for i in 0..n {
        mut r = sc_mul(t, sv(a, i), sv(b, i))
        mut r = sc_add(c, c, t)
    }
}

// v = 1, x, x^2, ... x^(n-1)
fn powers(v: [i64], x: [i64], n: i64) (r: i64) {
    mut r = sc_set(sv(v, 0), 1)
    for i in 1..n {
        mut r = sc_mul(sv(v, i), sv(v, i - 1), x)
    }
}

// The generator NAME i (U is "U" 0): the point of the bytes of the text
// "alang zkp bulletproofs: NAME" and of i (8 bytes).
fn generator(p: [i64], name: string, i: i64) (r: i64) {
    let t: i64 = new_buf()
    mut r = buf_str(t, "alang zkp bulletproofs: ")
    mut r = buf_str(t, name)
    mut r = tr_number(t, i)
    mut r = pt_hash(p, buf_view(t))
    mut r = buf_free(t)
    mut r = __release(t, 24)
}

// The generators for up to n bits, the first time.
fn bp_setup(n: i64) (r: i64) {
    mut r = 0
    if g_bp_n < n {
        mut g_gv = make([i64], 40 * n)
        mut g_hv = make([i64], 40 * n)
        mut g_upt = pt_new()
        for i in 0..n {
            mut r = generator(pv(g_gv, i), "G", i)
            mut r = generator(pv(g_hv, i), "H", i)
        }
        mut r = generator(g_upt, "U", 0)
        mut g_bp_n = n
    }
}

// log2 n when n is 1, 2, 4 ... 64, else -1.
fn log2_bits(n: i64) (r: i64) {
    mut r = 0 - 1
    for k in 0..7 {
        if n == (1 << k) {
            mut r = k
        }
    }
}

// 32 (2 log2 n + 9), the bytes of a proof for n bits.
fn bp_size(n: i64) (r: i64) {
    mut r = 32 * (2 * log2_bits(n) + 9)
}

// === The inner-product argument ===

// The proof that P = <a, g> + <b, h> + <a, b> q for the vectors a, b of n
// scalars, into out: L and R of each round, then a and b.  It folds a,
// b, g and h in place.
fn ipa_prove(out: [u8], tr: i64, g: [i64], h: [i64], q: [i64], a: [i64], b: [i64], n: i64) (r: i64) {
    let m: i64 = __alloca(1120)
    let lp: [i64] = view([i64], m, 40)
    let rp: [i64] = view([i64], m + 320, 40)
    let t: [i64] = view([i64], m + 640, 40)
    let cl: [i64] = view([i64], m + 960, 8)
    let cr: [i64] = view([i64], m + 1024, 8)
    let u: [i64] = sc_new()
    let ui: [i64] = sc_new()
    let x: [i64] = sc_new()
    let y: [i64] = sc_new()
    let size: i64 = n
    let j: i64 = 0
    mut r = 0
    while size > 1 {
        let half: i64 = size / 2
        let alo: [i64] = a[0..8 * half]
        let ahi: [i64] = a[8 * half..8 * size]
        let blo: [i64] = b[0..8 * half]
        let bhi: [i64] = b[8 * half..8 * size]
        let glo: [i64] = g[0..40 * half]
        let ghi: [i64] = g[40 * half..40 * size]
        let hlo: [i64] = h[0..40 * half]
        let hhi: [i64] = h[40 * half..40 * size]
        // L = <a_lo, G_hi> + <b_hi, H_lo> + <a_lo, b_hi> Q, R the other way
        mut r = inner(cl, alo, bhi, half)
        mut r = inner(cr, ahi, blo, half)
        mut r = msm(lp, alo, ghi, half)
        mut r = msm(t, bhi, hlo, half)
        mut r = pt_add(lp, lp, t)
        mut r = pt_mul(t, q, cl)
        mut r = pt_add(lp, lp, t)
        mut r = msm(rp, ahi, glo, half)
        mut r = msm(t, blo, hhi, half)
        mut r = pt_add(rp, rp, t)
        mut r = pt_mul(t, q, cr)
        mut r = pt_add(rp, rp, t)
        mut r = pt_bytes(out[64 * j..64 * j + 32], lp)
        mut r = pt_bytes(out[64 * j + 32..64 * j + 64], rp)
        mut r = buf_add(tr, out[64 * j..64 * j + 64])
        mut r = tr_draw(u, tr)
        mut r = sc_inv(ui, u)
        for i in 0..half {
            // a_i = a_i u + a_(half+i) / u, b_i = b_i / u + b_(half+i) u
            mut r = sc_mul(x, sv(alo, i), u)
            mut r = sc_mul(y, sv(ahi, i), ui)
            mut r = sc_add(sv(alo, i), x, y)
            mut r = sc_mul(x, sv(blo, i), ui)
            mut r = sc_mul(y, sv(bhi, i), u)
            mut r = sc_add(sv(blo, i), x, y)
            // G_i = G_i / u + G_(half+i) u, H_i = H_i u + H_(half+i) / u
            mut r = fold(pv(glo, i), pv(ghi, i), ui, u)
            mut r = fold(pv(hlo, i), pv(hhi, i), u, ui)
        }
        mut size = half
        mut j = j + 1
    }
    mut r = sc_bytes(out[64 * j..64 * j + 32], sv(a, 0))
    mut r = sc_bytes(out[64 * j + 32..64 * j + 64], sv(b, 0))
}

// p = s p + t q
fn fold(p: [i64], q: [i64], s: [i64], t: [i64]) (r: i64) {
    let x: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul(x, q, t)
    mut r = pt_mul(p, p, s)
    mut r = pt_add(p, p, x)
}

// 1 when the bytes out of ipa_prove show that p = <a, g> + <b, h> +
// <a, b> q for some a and b.  It changes p, g and h.
fn ipa_verify(proof: [u8], tr: i64, g: [i64], h: [i64], q: [i64], p: [i64], n: i64) (r: i64) {
    let m: i64 = __alloca(960)
    let lp: [i64] = view([i64], m, 40)
    let rp: [i64] = view([i64], m + 320, 40)
    let t: [i64] = view([i64], m + 640, 40)
    let u: [i64] = sc_new()
    let ui: [i64] = sc_new()
    let a: [i64] = sc_new()
    let b: [i64] = sc_new()
    let size: i64 = n
    let j: i64 = 0
    let e: i64 = 0
    mut r = 1
    while size > 1 {
        let half: i64 = size / 2
        mut r = r & pt_read(lp, proof[64 * j..64 * j + 32]) & pt_read(rp, proof[64 * j + 32..64 * j + 64])
        mut e = buf_add(tr, proof[64 * j..64 * j + 64])
        mut e = tr_draw(u, tr)
        mut e = sc_inv(ui, u)
        // P = u^2 L + P + R / u^2
        mut e = sc_mul(a, u, u)
        mut e = pt_mul(t, lp, a)
        mut e = pt_add(p, p, t)
        mut e = sc_mul(a, ui, ui)
        mut e = pt_mul(t, rp, a)
        mut e = pt_add(p, p, t)
        for i in 0..half {
            mut e = fold(pv(g, i), pv(g, half + i), ui, u)
            mut e = fold(pv(h, i), pv(h, half + i), u, ui)
        }
        mut size = half
        mut j = j + 1
    }
    mut r = r & sc_read(a, proof[64 * j..64 * j + 32]) & sc_read(b, proof[64 * j + 32..64 * j + 64])
    // P = a G + b H + a b Q
    mut e = pt_mul(lp, pv(g, 0), a)
    mut e = pt_mul(t, pv(h, 0), b)
    mut e = pt_add(lp, lp, t)
    mut e = sc_mul(u, a, b)
    mut e = pt_mul(t, q, u)
    mut e = pt_add(lp, lp, t)
    mut r = r & pt_eq(lp, p)
}

// === The range proof ===

// V = v B + gamma H
fn commit(p: [i64], v: [i64], gamma: [i64]) (r: i64) {
    let t: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul_base(p, v)
    mut r = pt_mul(t, g_hgen, gamma)
    mut r = pt_add(p, p, t)
}

// A proof (bp_size(n) bytes) that the commitment to v, written into com
// with its blinding gamma into blind, is to a number of n bits (1, 2,
// 4 ... 64).  Digit i is bit i of v, but the highest is v >> (n - 1):
// when v is 2^n or more that digit is neither 0 nor 1, and the prover
// cheats.
fn bp_prove(proof: [u8], com: [u8], blind: [i64], v: i64, n: i64) (r: i64) {
    let k: i64 = log2_bits(n)
    let al: [i64] = make([i64], 8 * n)      // a_L, then l
    let ar: [i64] = make([i64], 8 * n)      // a_R, then r
    let sl: [i64] = make([i64], 8 * n)
    let sr: [i64] = make([i64], 8 * n)
    let yn: [i64] = make([i64], 8 * n)
    let tn: [i64] = make([i64], 8 * n)
    let gs: [i64] = make([i64], 40 * n)     // G, folded by the argument
    let hs: [i64] = make([i64], 40 * n)     // H'
    let pts: [i64] = make([i64], 40 * 4)
    let pa: [i64] = pv(pts, 0)
    let ps: [i64] = pv(pts, 1)
    let pq: [i64] = pv(pts, 2)
    let pt: [i64] = pv(pts, 3)
    let scs: [i64] = make([i64], 8 * 16)
    let alpha: [i64] = sv(scs, 0)
    let rho: [i64] = sv(scs, 1)
    let tau1: [i64] = sv(scs, 2)
    let tau2: [i64] = sv(scs, 3)
    let y: [i64] = sv(scs, 4)
    let z: [i64] = sv(scs, 5)
    let x: [i64] = sv(scs, 6)
    let w: [i64] = sv(scs, 7)
    let t1: [i64] = sv(scs, 8)
    let t2: [i64] = sv(scs, 9)
    let tt: [i64] = sv(scs, 10)
    let taux: [i64] = sv(scs, 11)
    let mu: [i64] = sv(scs, 12)
    let z2: [i64] = sv(scs, 13)
    let c: [i64] = sv(scs, 14)
    let d: [i64] = sv(scs, 15)
    mut r = bp_setup(n)
    // V
    mut r = sc_random(blind)
    mut r = sc_set(c, v)
    mut r = commit(pt, c, blind)
    mut r = pt_bytes(com, pt)
    // a_L and a_R = a_L - 1
    for i in 0..n {
        let digit: i64 = (v >> i) & 1
        if i == n - 1 {
            mut digit = v >> i
        }
        mut r = sc_set(sv(al, i), digit)
        mut r = sc_sub(sv(ar, i), sv(al, i), g_one)
        mut r = sc_random(sv(sl, i))
        mut r = sc_random(sv(sr, i))
    }
    // A = alpha H + <a_L, G> + <a_R, H>, S = rho H + <s_L, G> + <s_R, H>
    mut r = sc_random(alpha)
    mut r = sc_random(rho)
    mut r = pt_mul(pa, g_hgen, alpha)
    mut r = msm(pt, al, g_gv, n)
    mut r = pt_add(pa, pa, pt)
    mut r = msm(pt, ar, g_hv, n)
    mut r = pt_add(pa, pa, pt)
    mut r = pt_mul(ps, g_hgen, rho)
    mut r = msm(pt, sl, g_gv, n)
    mut r = pt_add(ps, ps, pt)
    mut r = msm(pt, sr, g_hv, n)
    mut r = pt_add(ps, ps, pt)
    mut r = pt_bytes(proof[0..32], pa)
    mut r = pt_bytes(proof[32..64], ps)
    let tr: i64 = tr_new("alang zkp: bulletproofs")
    mut r = tr_number(tr, n)
    mut r = buf_add(tr, com)
    mut r = buf_add(tr, proof[0..64])
    mut r = tr_draw(y, tr)
    mut r = tr_draw(z, tr)
    // l(x) = l0 + l1 x, r(x) = r0 + r1 x: l0 = a_L - z, l1 = s_L,
    // r0 = y^n o (a_R + z) + z^2 2^n, r1 = y^n o s_R
    mut r = powers(yn, y, n)
    mut r = sc_set(c, 2)
    mut r = powers(tn, c, n)
    mut r = sc_mul(z2, z, z)
    for i in 0..n {
        mut r = sc_sub(sv(al, i), sv(al, i), z)
        mut r = sc_add(c, sv(ar, i), z)
        mut r = sc_mul(c, c, sv(yn, i))
        mut r = sc_mul(d, z2, sv(tn, i))
        mut r = sc_add(sv(ar, i), c, d)
        mut r = sc_mul(sv(sr, i), sv(sr, i), sv(yn, i))
    }
    // t1 = <l0, r1> + <l1, r0>, t2 = <l1, r1>
    mut r = inner(t1, al, sr, n)
    mut r = inner(c, sl, ar, n)
    mut r = sc_add(t1, t1, c)
    mut r = inner(t2, sl, sr, n)
    // T1 = t1 B + tau1 H, T2 = t2 B + tau2 H
    mut r = sc_random(tau1)
    mut r = sc_random(tau2)
    mut r = commit(pt, t1, tau1)
    mut r = pt_bytes(proof[64..96], pt)
    mut r = commit(pt, t2, tau2)
    mut r = pt_bytes(proof[96..128], pt)
    mut r = buf_add(tr, proof[64..128])
    mut r = tr_draw(x, tr)
    // l = l0 + l1 x, r = r0 + r1 x, t = <l, r>
    for i in 0..n {
        mut r = sc_mul(c, sv(sl, i), x)
        mut r = sc_add(sv(al, i), sv(al, i), c)
        mut r = sc_mul(c, sv(sr, i), x)
        mut r = sc_add(sv(ar, i), sv(ar, i), c)
    }
    mut r = inner(tt, al, ar, n)
    // tau_x = tau2 x^2 + tau1 x + z^2 gamma, mu = alpha + rho x
    mut r = sc_mul(taux, tau2, x)
    mut r = sc_add(taux, taux, tau1)
    mut r = sc_mul(taux, taux, x)
    mut r = sc_mul(c, z2, blind)
    mut r = sc_add(taux, taux, c)
    mut r = sc_mul(mu, rho, x)
    mut r = sc_add(mu, mu, alpha)
    mut r = sc_bytes(proof[128..160], taux)
    mut r = sc_bytes(proof[160..192], mu)
    mut r = sc_bytes(proof[192..224], tt)
    mut r = buf_add(tr, proof[128..224])
    mut r = tr_draw(w, tr)
    // Q = w U, H'_i = y^-i H_i
    mut r = pt_mul(pq, g_upt, w)
    mut r = sc_inv(c, y)
    mut r = powers(yn, c, n)
    for i in 0..n {
        mut r = pt_copy(pv(gs, i), pv(g_gv, i))
        mut r = pt_mul(pv(hs, i), pv(g_hv, i), sv(yn, i))
    }
    mut r = ipa_prove(proof[224..224 + 64 * k + 64], tr, gs, hs, pq, al, ar, n)
    mut r = buf_free(tr)
    mut r = __release(tr, 24)
}

// 1 when proof shows that the commitment com (32 bytes) is to a number
// of n bits (1, 2, 4 ... 64).  When it does not, g_why says why: 1 the
// bytes are no proof (points outside the group, numbers of l or more, a
// wrong size), 2 check (1) of t fails, 3 check (2) of the inner products.
fn bp_verify(com: [u8], proof: [u8], n: i64) (r: i64) {
    let k: i64 = log2_bits(n)
    let gs: [i64] = make([i64], 40 * n)
    let hs: [i64] = make([i64], 40 * n)
    let co: [i64] = make([i64], 8 * n)
    let yn: [i64] = make([i64], 8 * n)
    let tn: [i64] = make([i64], 8 * n)
    let pts: [i64] = make([i64], 40 * 8)
    let vp: [i64] = pv(pts, 0)
    let pa: [i64] = pv(pts, 1)
    let ps: [i64] = pv(pts, 2)
    let pt1: [i64] = pv(pts, 3)
    let pt2: [i64] = pv(pts, 4)
    let pq: [i64] = pv(pts, 5)
    let pl: [i64] = pv(pts, 6)
    let pt: [i64] = pv(pts, 7)
    let scs: [i64] = make([i64], 8 * 12)
    let y: [i64] = sv(scs, 0)
    let z: [i64] = sv(scs, 1)
    let x: [i64] = sv(scs, 2)
    let w: [i64] = sv(scs, 3)
    let taux: [i64] = sv(scs, 4)
    let mu: [i64] = sv(scs, 5)
    let tt: [i64] = sv(scs, 6)
    let z2: [i64] = sv(scs, 7)
    let c: [i64] = sv(scs, 8)
    let d: [i64] = sv(scs, 9)
    let e: [i64] = sv(scs, 10)
    mut g_why = 1
    mut r = 0
    if k >= 0 && com.len == 32 {
        if proof.len == bp_size(n) {
            mut r = pt_read(vp, com)
        }
    }
    if r == 1 {
        mut r = pt_read(pa, proof[0..32]) & pt_read(ps, proof[32..64])
        mut r = r & pt_read(pt1, proof[64..96]) & pt_read(pt2, proof[96..128])
        mut r = r & sc_read(taux, proof[128..160]) & sc_read(mu, proof[160..192])
        mut r = r & sc_read(tt, proof[192..224])
    }
    if r == 1 {
        let f: i64 = bp_setup(n)
        let tr: i64 = tr_new("alang zkp: bulletproofs")
        mut f = tr_number(tr, n)
        mut f = buf_add(tr, com)
        mut f = buf_add(tr, proof[0..64])
        mut f = tr_draw(y, tr)
        mut f = tr_draw(z, tr)
        mut f = buf_add(tr, proof[64..128])
        mut f = tr_draw(x, tr)
        mut f = buf_add(tr, proof[128..224])
        mut f = tr_draw(w, tr)
        mut f = powers(yn, y, n)
        mut f = sc_set(c, 2)
        mut f = powers(tn, c, n)
        mut f = sc_mul(z2, z, z)
        // (1): t B + tau_x H = z^2 V + delta B + x T1 + x^2 T2, where
        // delta = (z - z^2) <1, y^n> - z^3 <1, 2^n>
        mut f = commit(pl, tt, taux)
        mut f = sc_set(c, 0)
        mut f = sc_set(d, 0)
        for i in 0..n {
            mut f = sc_add(c, c, sv(yn, i))
            mut f = sc_add(d, d, sv(tn, i))
        }
        mut f = sc_sub(e, z, z2)
        mut f = sc_mul(c, c, e)
        mut f = sc_mul(e, z2, z)
        mut f = sc_mul(d, d, e)
        mut f = sc_sub(c, c, d)
        mut f = pt_mul_base(pt, c)
        mut f = pt_mul(pq, vp, z2)
        mut f = pt_add(pt, pt, pq)
        mut f = pt_mul(pq, pt1, x)
        mut f = pt_add(pt, pt, pq)
        mut f = sc_mul(c, x, x)
        mut f = pt_mul(pq, pt2, c)
        mut f = pt_add(pt, pt, pq)
        mut r = pt_eq(pl, pt)
        mut g_why = 2
        if r == 1 {
            // (2): P = A + x S - z <1, G> + <z y^n + z^2 2^n, H'> - mu H + t Q,
            // with H'_i = y^-i H_i, so <z y^n + z^2 2^n, H'> is
            // <z + z^2 2^i y^-i, H>
            mut f = sc_inv(c, y)
            mut f = powers(yn, c, n)
            for i in 0..n {
                mut f = pt_copy(pv(gs, i), pv(g_gv, i))
                mut f = pt_mul(pv(hs, i), pv(g_hv, i), sv(yn, i))
                mut f = sc_mul(c, z2, sv(tn, i))
                mut f = sc_mul(c, c, sv(yn, i))
                mut f = sc_add(sv(co, i), c, z)
            }
            mut f = pt_mul(pl, ps, x)
            mut f = pt_add(pl, pl, pa)
            mut f = pt_zero(pt)
            for i in 0..n {
                mut f = pt_add(pt, pt, pv(gs, i))
            }
            mut f = pt_mul(pt, pt, z)
            mut f = pt_sub(pl, pl, pt)
            mut f = msm(pt, co, g_hv, n)
            mut f = pt_add(pl, pl, pt)
            mut f = pt_mul(pt, g_hgen, mu)
            mut f = pt_sub(pl, pl, pt)
            mut f = pt_mul(pq, g_upt, w)
            mut f = pt_mul(pt, pq, tt)
            mut f = pt_add(pl, pl, pt)
            mut r = ipa_verify(proof[224..224 + 64 * k + 64], tr, gs, hs, pq, pl, n)
            mut g_why = 3
        }
        mut f = buf_free(tr)
        mut f = __release(tr, 24)
    }
    if r == 1 {
        mut g_why = 0
    }
}

// === The demo ===

// "valid", or "invalid" and why, at the end of the buffer b.
fn verdict_add(b: i64, ok: i64) (r: i64) {
    if ok == 1 {
        mut r = buf_str(b, "valid")
    } else {
        mut r = buf_str(b, "invalid")
        if g_why == 1 {
            mut r = buf_str(b, " (not a proof)")
        }
        if g_why == 2 {
            mut r = buf_str(b, " (check 1, of t, fails)")
        }
        if g_why == 3 {
            mut r = buf_str(b, " (check 2, of the inner products, fails)")
        }
    }
}

fn verdict(label: string, ok: i64) (r: i64) {
    let b: i64 = new_buf()
    mut r = buf_str(b, label)
    mut r = verdict_add(b, ok)
    mut r = say(b)
    mut r = buf_free(b)
}

// Prove v in n bits (forge or not) and check it, as a line.
fn try_line(v: i64, n: i64, com: [u8], proof: [u8]) (r: i64) {
    let b: i64 = new_buf()
    let blind: [i64] = sc_new()
    mut r = bp_prove(proof, com, blind, v, n)
    mut r = buf_str(b, "   v = ")
    mut r = buf_num(b, v)
    mut r = buf_str(b, " in ")
    mut r = buf_num(b, n)
    mut r = buf_str(b, " bits, ")
    mut r = buf_num(b, proof.len)
    mut r = buf_str(b, " bytes (range_proof.al: ")
    mut r = buf_num(b, 192 * n)
    mut r = buf_str(b, "): ")
    mut r = verdict_add(b, bp_verify(com, proof, n))
    mut r = say(b)
    mut r = buf_free(b)
}

fn demo() (r: i64) {
    let com: [u8] = make([u8], 32)
    let other: [u8] = make([u8], 32)
    let p: [i64] = pt_new()
    let proof: [u8] = make([u8], bp_size(64))
    let k32: [u8] = make([u8], bp_size(32))
    let t: [u8] = make([u8], 32)
    __print_str_ln("Bulletproofs: a range proof in 2 log2(n) + 9 numbers")
    __print_str_ln("")
    __print_str_ln("1. Proofs that the number v of V = v B + gamma H has n bits.")
    mut r = try_line(200, 8, com, proof[0..bp_size(8)])
    mut r = try_line(40000, 16, com, proof[0..bp_size(16)])
    mut r = try_line(9000000000000000000, 64, com, proof)
    mut r = try_line(3000000000, 32, com, k32)
    __print_str_ln("")

    __print_str_ln("2. A prover that cheats: a digit 2 where a bit should be makes")
    __print_str_ln("   a_L o a_R nonzero, and t0 is no longer z^2 v + delta(y, z).")
    mut r = try_line(256, 8, other, proof[0..bp_size(8)])
    mut r = try_line(4294967301, 32, other, proof[0..bp_size(32)])
    __print_str_ln("")

    __print_str_ln("3. Changed proofs (the one of 32 bits above).")
    mut r = verdict("   unchanged: ", bp_verify(com, k32, 32))
    mut k32[193] = k32[193] ^ 1
    mut r = verdict("   a bit of t changed: ", bp_verify(com, k32, 32))
    mut k32[193] = k32[193] ^ 1
    mut k32[161] = k32[161] ^ 1
    mut r = verdict("   a bit of mu changed: ", bp_verify(com, k32, 32))
    mut k32[161] = k32[161] ^ 1
    // L and R of the first round swapped: both still points of the group
    for i in 0..32 {
        mut t[i] = k32[224 + i]
        mut k32[224 + i] = k32[256 + i]
        mut k32[256 + i] = t[i]
    }
    mut r = verdict("   L and R of the first round swapped: ", bp_verify(com, k32, 32))
    for i in 0..32 {
        mut t[i] = k32[224 + i]
        mut k32[224 + i] = k32[256 + i]
        mut k32[256 + i] = t[i]
    }
    mut k32[k32.len - 64] = k32[k32.len - 64] ^ 2
    mut r = verdict("   a bit of the last a changed: ", bp_verify(com, k32, 32))
    mut k32[k32.len - 64] = k32[k32.len - 64] ^ 2
    mut r = verdict("   unchanged again: ", bp_verify(com, k32, 32))
    mut r = pt_read(p, com)
    mut r = pt_add(p, p, g_base)
    mut r = pt_bytes(other, p)
    mut r = verdict("   for V + B, a commitment to v + 1: ", bp_verify(other, k32, 32))
    mut r = verdict("   checked as a proof of 16 bits: ", bp_verify(com, k32, 16))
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
            if v >= 0 && log2_bits(n) >= 0 && (cheat == 0 || n <= 32) {
                if cheat == 0 && n < 64 && (v >> n) != 0 {
                    __print_str_ln("the value does not fit in the bits")
                    mut r = 1
                } else {
                    let proof: [u8] = make([u8], bp_size(n))
                    mut e = bp_prove(proof, com, blind, v, n)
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
            if log2_bits(n) >= 0 && text.len == 2 * bp_size(n) {
                let proof: [u8] = make([u8], bp_size(n))
                mut ok = ok & hex_read(proof, text)
                if ok == 1 {
                    mut ok = bp_verify(com, proof, n)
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
        __print_str_ln("usage: bulletproofs demo | prove VALUE BITS | forge VALUE BITS | verify BITS V PROOF")
    }
}
