// lib/p384.al: the curve P-384 (NIST secp384r1, FIPS 186-5) and ECDSA,
// for certificates and TLS (lib/x509.al, lib/tls.al).
//
//   let pk: [u8] = make([u8], 97)
//   let e: i64 = p384_public(pk, d)            // 04 || x || y of the key d
//   let sig: [u8] = make([u8], 96)
//   mut e = p384_sign(sig, d, digest)          // r || s, 48 bytes each
//   let ok: bool = p384_verify(pk, digest, sig)
//
// d is a secret key of 48 bytes (1 to n - 1), digest the 48 bytes of
// SHA-384 of the message (p384_verify takes other hashes too: of a longer
// one the first 48 bytes count), sig r || s, all numbers big-endian as in
// the standards.
//
// The secret key: p384_public and p384_sign say secret d, as do
// p384_public_at(pk, d) and p384_sign_at(sig, d, h), which take addresses
// (d a *u8; 1, or 0 for a key that is not one), and they take the same
// time for every key and digest.  The nonce of a signature comes
// from the key and the digest (RFC 6979 with HMAC-SHA384), so no random
// bytes are needed and none can leak the key, and the signatures are
// those of RFC 6979.  A number modulo p or n is 15 digits of 26 bits, the
// lowest first, in the form of Montgomery (times 2^390); the kernels below
// multiply, add and subtract them in a time that does not depend on the
// numbers.  Points are projective (X : Y : Z) and added with the complete
// formulas of Renes, Costello and Batina (2016, algorithm 4 for a = -3),
// which also double; a scalar multiplies by a ladder that swaps with
// masks.  Each operation works in a workspace of p384_size() bytes on the
// stack of its caller, which is wiped at the end, as are the nonce and
// the states of HMAC.  The workspace at w, in slots of 128 bytes:
//   0 p, 1 n, 2 2^780 mod p, 3 2^780 mod n, 4 b, 5 6 the x and y of the
//   base point G, 7 1 (all mod p, in the form of Montgomery, but p and n),
//   8 1 mod n, 9 the scratch of a product (16 words), 10 to 17 the
//   temporaries of an addition, 18 to 32 five points of 3 slots, 33 to 35
//   the x and y of p384_affine and 1 / Z, 36 to 39 helpers of p384_nonce,
//   p384_inv and p384_out.
//
// The check of a signature: only public numbers, and its time depends on
// them, as it may when a signature is checked.  It uses the numbers of
// lib/bigint.al, modulo p and n in the form of Montgomery; points are
// Jacobian (X : Y : Z), Z = 0 the point at infinity, and u1 G + u2 Q is
// one pass over the bits of both (Shamir).
//
// Import it as import "lib/p384.al" (it imports lib/bigint.al,
// lib/sha512.al and lib/buf.al).

import "lib/bigint.al"
import "lib/sha512.al"
import "lib/buf.al"

struct EcPt { x: [i64], y: [i64], z: [i64] }

struct EcCurve {
    p: *BnMod,
    n: *BnMod,
    b: [i64],           // b, in the form of Montgomery
    gx: [i64],
    gy: [i64],
    len: i64,           // bytes of a number
    t: [[i64]]          // 12 scratch numbers of the formulas
}

fn ec_num(c: *EcCurve, hex: string) (r: [i64]) {
    let n: i64 = str_len(hex) / 2
    let b: [u8] = make([u8], n)
    for i in 0..n {
        let h: i64 = str_at(hex, 2 * i)
        let l: i64 = str_at(hex, 2 * i + 1)
        let v: i64 = 0
        if h >= 97 { mut v = (h - 87) * 16 } else { mut v = (h - 48) * 16 }
        if l >= 97 { mut v = v + l - 87 } else { mut v = v + l - 48 }
        mut b[i] = u8(v)
    }
    mut r = bn_new((n + 3) / 4)
    let e: i64 = bn_from_bytes(b, r)
    free(b)
}

// The curve P-384.
fn p384_curve() (r: *EcCurve) {
    let c = make(EcCurve)
    mut c.len = 48
    let p: [i64] = ec_num(c, "fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffeffffffff0000000000000000ffffffff")
    let n: [i64] = ec_num(c, "ffffffffffffffffffffffffffffffffffffffffffffffffc7634d81f4372ddf581a0db248b0a77aecec196accc52973")
    mut c.p = bn_mod_new(p)
    mut c.n = bn_mod_new(n)
    free(p)
    free(n)
    let b: [i64] = ec_num(c, "b3312fa7e23ee7e4988e056be3f82d19181d9c6efe8141120314088f5013875ac656398d8a2ed19d2a85c8edd3ec2aef")
    let gx: [i64] = ec_num(c, "aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7")
    let gy: [i64] = ec_num(c, "3617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f")
    mut c.b = bn_new(12)
    mut c.gx = bn_new(12)
    mut c.gy = bn_new(12)
    let e: i64 = bn_to_mont(c.p, b, c.b)
    mut e = bn_to_mont(c.p, gx, c.gx)
    mut e = bn_to_mont(c.p, gy, c.gy)
    free(b)
    free(gx)
    free(gy)
    mut c.t = make([[i64]], 12)
    for i in 0..12 {
        mut c.t[i] = bn_new(12)
    }
    mut r = c
}

fn ec_curve_free(c: *EcCurve) {
    bn_mod_free(c.p)
    bn_mod_free(c.n)
    free(c.b)
    free(c.gx)
    free(c.gy)
    for i in 0..12 {
        free(c.t[i])
    }
    free(c.t)
    free(c)
}

fn ec_pt(n: i64) (r: *EcPt) {
    let q = make(EcPt)
    mut q.x = bn_new(n)
    mut q.y = bn_new(n)
    mut q.z = bn_new(n)
    mut r = q
}

fn ec_pt_free(q: *EcPt) {
    free(q.x)
    free(q.y)
    free(q.z)
    free(q)
}

fn ec_copy(a: *EcPt, out: *EcPt) (r: i64) {
    mut r = bn_copy(a.x, out.x)
    mut r = bn_copy(a.y, out.y)
    mut r = bn_copy(a.z, out.z)
}

// out = 2 a, with a = -3 (dbl-2001-b).  out may be a.
fn ec_double(c: *EcCurve, a: *EcPt, out: *EcPt) (r: i64) {
    let m: *BnMod = c.p
    mut r = 0
    if bn_is_zero(a.z) {
        mut r = ec_copy(a, out)
        return
    }
    let delta: [i64] = c.t[0]
    let gamma: [i64] = c.t[1]
    let beta: [i64] = c.t[2]
    let alpha: [i64] = c.t[3]
    let u: [i64] = c.t[4]
    let v: [i64] = c.t[5]
    mut r = bn_mont(m, a.z, a.z, delta)
    mut r = bn_mont(m, a.y, a.y, gamma)
    mut r = bn_mont(m, a.x, gamma, beta)
    // alpha = 3 (X - delta)(X + delta)
    mut r = bn_mod_sub(m, a.x, delta, u)
    mut r = bn_mod_add(m, a.x, delta, v)
    mut r = bn_mont(m, u, v, alpha)
    mut r = bn_mod_add(m, alpha, alpha, u)
    mut r = bn_mod_add(m, u, alpha, alpha)
    // Z3 = (Y + Z)^2 - gamma - delta, before Y and Z change
    mut r = bn_mod_add(m, a.y, a.z, u)
    mut r = bn_mont(m, u, u, u)
    mut r = bn_mod_sub(m, u, gamma, u)
    mut r = bn_mod_sub(m, u, delta, out.z)
    // X3 = alpha^2 - 8 beta
    mut r = bn_mod_add(m, beta, beta, beta)
    mut r = bn_mod_add(m, beta, beta, beta)
    mut r = bn_mont(m, alpha, alpha, u)
    mut r = bn_mod_sub(m, u, beta, u)
    mut r = bn_mod_sub(m, u, beta, out.x)
    // Y3 = alpha (4 beta - X3) - 8 gamma^2
    mut r = bn_mod_sub(m, beta, out.x, u)
    mut r = bn_mont(m, alpha, u, u)
    mut r = bn_mont(m, gamma, gamma, v)
    mut r = bn_mod_add(m, v, v, v)
    mut r = bn_mod_add(m, v, v, v)
    mut r = bn_mod_add(m, v, v, v)
    mut r = bn_mod_sub(m, u, v, out.y)
}

// out = a + b (add-2007-bl), also when a = b or one is at infinity.  out
// may be a, not b.
fn ec_add(c: *EcCurve, a: *EcPt, b: *EcPt, out: *EcPt) (r: i64) {
    let m: *BnMod = c.p
    mut r = 0
    if bn_is_zero(b.z) {
        mut r = ec_copy(a, out)
        return
    }
    if bn_is_zero(a.z) {
        mut r = ec_copy(b, out)
        return
    }
    let z1z1: [i64] = c.t[6]
    let z2z2: [i64] = c.t[7]
    let u1: [i64] = c.t[8]
    let s1: [i64] = c.t[9]
    let h: [i64] = c.t[10]
    let rr: [i64] = c.t[11]
    let u: [i64] = c.t[4]
    let v: [i64] = c.t[5]
    mut r = bn_mont(m, a.z, a.z, z1z1)
    mut r = bn_mont(m, b.z, b.z, z2z2)
    mut r = bn_mont(m, a.x, z2z2, u1)
    mut r = bn_mont(m, b.x, z1z1, u)
    mut r = bn_mod_sub(m, u, u1, h)
    mut r = bn_mont(m, a.y, b.z, s1)
    mut r = bn_mont(m, s1, z2z2, s1)
    mut r = bn_mont(m, b.y, a.z, v)
    mut r = bn_mont(m, v, z1z1, v)
    mut r = bn_mod_sub(m, v, s1, rr)
    mut r = bn_mod_add(m, rr, rr, rr)
    if bn_is_zero(h) {
        if bn_is_zero(rr) {
            mut r = ec_double(c, a, out)
        } else {
            mut r = bn_set(out.z, 0)
        }
        return
    }
    // Z3 = ((Z1 + Z2)^2 - Z1Z1 - Z2Z2) H, before Z1 changes
    mut r = bn_mod_add(m, a.z, b.z, u)
    mut r = bn_mont(m, u, u, u)
    mut r = bn_mod_sub(m, u, z1z1, u)
    mut r = bn_mod_sub(m, u, z2z2, u)
    mut r = bn_mont(m, u, h, out.z)
    // I = (2H)^2, J = H I, V = U1 I
    let i: [i64] = z1z1
    let j: [i64] = z2z2
    mut r = bn_mod_add(m, h, h, i)
    mut r = bn_mont(m, i, i, i)
    mut r = bn_mont(m, h, i, j)
    mut r = bn_mont(m, u1, i, v)
    // X3 = r^2 - J - 2 V
    mut r = bn_mont(m, rr, rr, u)
    mut r = bn_mod_sub(m, u, j, u)
    mut r = bn_mod_sub(m, u, v, u)
    mut r = bn_mod_sub(m, u, v, out.x)
    // Y3 = r (V - X3) - 2 S1 J
    mut r = bn_mod_sub(m, v, out.x, u)
    mut r = bn_mont(m, rr, u, u)
    mut r = bn_mont(m, s1, j, v)
    mut r = bn_mod_add(m, v, v, v)
    mut r = bn_mod_sub(m, u, v, out.y)
}

// The point 04 || x || y of pk into q (Z = 1): true, or false when it is
// not a point of the curve.
fn ec_load(c: *EcCurve, pk: [u8], q: *EcPt) (r: bool) {
    mut r = false
    let k: i64 = c.len
    if pk.len != 2 * k + 1 || pk[0] != 4 { return }
    let m: *BnMod = c.p
    let x: [i64] = c.t[0]
    let y: [i64] = c.t[1]
    let e: i64 = bn_from_bytes(pk[1..1 + k], x)
    mut e = bn_from_bytes(pk[1 + k..1 + 2 * k], y)
    if bn_cmp(x, m.m) >= 0 || bn_cmp(y, m.m) >= 0 { return }
    mut e = bn_to_mont(m, x, q.x)
    mut e = bn_to_mont(m, y, q.y)
    mut e = bn_copy(m.one, q.z)
    // y^2 = x^3 - 3 x + b
    let l: [i64] = c.t[2]
    let rhs: [i64] = c.t[3]
    mut e = bn_mont(m, q.y, q.y, l)
    mut e = bn_mont(m, q.x, q.x, rhs)
    mut e = bn_mont(m, rhs, q.x, rhs)
    mut e = bn_mod_sub(m, rhs, q.x, rhs)
    mut e = bn_mod_sub(m, rhs, q.x, rhs)
    mut e = bn_mod_sub(m, rhs, q.x, rhs)
    mut e = bn_mod_add(m, rhs, c.b, rhs)
    mut r = bn_cmp(l, rhs) == 0
}

// ECDSA: true when sig (r || s) is a signature of the digest by the key
// pk on the curve c.
fn ec_verify(c: *EcCurve, pk: [u8], digest: [u8], sig: [u8]) (r: bool) {
    mut r = false
    let k: i64 = c.len
    if sig.len != 2 * k || digest.len == 0 { return }
    let nm: *BnMod = c.n
    let dn: i64 = nm.n
    let rs: [i64] = bn_new(dn)
    let ss: [i64] = bn_new(dn)
    let e: [i64] = bn_new(dn)
    let w: [i64] = bn_new(dn)
    let u1: [i64] = bn_new(dn)
    let u2: [i64] = bn_new(dn)
    let q = ec_pt(dn)
    let g = ec_pt(dn)
    let gq = ec_pt(dn)
    let acc = ec_pt(dn)
    let x: i64 = bn_from_bytes(sig[0..k], rs)
    mut x = bn_from_bytes(sig[k..2 * k], ss)
    // the first k bytes of the digest count (the bits of n are 8 k)
    let dl: i64 = digest.len
    if dl > k { mut dl = k }
    mut x = bn_from_bytes(digest[0..dl], e)
    if bn_cmp(e, nm.m) >= 0 { mut x = bn_sub(e, nm.m, e) }
    let ok: bool = !bn_is_zero(rs) && !bn_is_zero(ss) && bn_cmp(rs, nm.m) < 0 && bn_cmp(ss, nm.m) < 0
    if ok { mut ok = ec_load(c, pk, q) }
    if ok {
        // u1 = e / s, u2 = r / s modulo n
        mut x = bn_mod_inv(nm, ss, w)
        mut x = bn_to_mont(nm, w, w)
        mut x = bn_mont(nm, e, w, u1)
        mut x = bn_mont(nm, rs, w, u2)
        let b1: [u8] = make([u8], k)
        let b2: [u8] = make([u8], k)
        mut x = bn_to_bytes(u1, b1)
        mut x = bn_to_bytes(u2, b2)
        mut x = bn_copy(c.gx, g.x)
        mut x = bn_copy(c.gy, g.y)
        mut x = bn_copy(c.p.one, g.z)
        mut x = ec_add(c, g, q, gq)
        mut x = bn_set(acc.z, 0)
        for i in 0..8 * k {
            let bit1: i64 = (b1[i / 8] >> (7 - i % 8)) & 1
            let bit2: i64 = (b2[i / 8] >> (7 - i % 8)) & 1
            mut x = ec_double(c, acc, acc)
            if bit1 == 1 && bit2 == 1 { mut x = ec_add(c, acc, gq, acc) }
            if bit1 == 1 && bit2 == 0 { mut x = ec_add(c, acc, g, acc) }
            if bit1 == 0 && bit2 == 1 { mut x = ec_add(c, acc, q, acc) }
        }
        free(b1)
        free(b2)
        if bn_is_zero(acc.z) {
            mut ok = false
        } else {
            // x = X / Z^2, then modulo n
            let pm: *BnMod = c.p
            let zi: [i64] = c.t[0]
            let ax: [i64] = c.t[1]
            mut x = bn_from_mont(pm, acc.z, zi)
            mut x = bn_mod_inv(pm, zi, zi)
            mut x = bn_to_mont(pm, zi, zi)
            mut x = bn_mont(pm, zi, zi, zi)
            mut x = bn_mont(pm, acc.x, zi, ax)
            mut x = bn_from_mont(pm, ax, ax)
            if bn_cmp(ax, nm.m) >= 0 { mut x = bn_sub(ax, nm.m, ax) }
            mut ok = bn_cmp(ax, rs) == 0
        }
    }
    free(rs)
    free(ss)
    free(e)
    free(w)
    free(u1)
    free(u2)
    ec_pt_free(q)
    ec_pt_free(g)
    ec_pt_free(gq)
    ec_pt_free(acc)
    mut r = ok
}

// ECDSA on P-384: true when sig (r || s, 96 bytes) is a signature of the
// digest by the key pk (97 bytes).
fn p384_verify(pk: [u8], digest: [u8], sig: [u8]) (r: bool) {
    let c: *EcCurve = p384_curve()
    mut r = ec_verify(c, pk, digest, sig)
    ec_curve_free(c)
}

// --- keys and signatures in constant time: numbers modulo p and n ------

fn p384_size() (r: i64) {
    mut r = 5120
}

// The number of slot i of the workspace w.
fn p384_el(w: i64, i: i64) (r: [i64]) {
    mut r = view([i64], w + i * 128, 15)
}

// Digits j to j + 4 of slot i.
fn p384_put(w: i64, i: i64, j: i64, a: i64, b: i64, c: i64, d: i64, e: i64) (r: i64) {
    let p: i64 = w + i * 128 + j * 8
    __mem_store(p, a)
    __mem_store(p + 8, b)
    __mem_store(p + 16, c)
    __mem_store(p + 24, d)
    __mem_store(p + 32, e)
    mut r = 0
}

// The constants of the workspace.
fn p384_setup(w: i64) (r: i64) {
    mut r = p384_put(w, 0, 0, 67108863, 63, 0, 66846720, 50331647)
    mut r = p384_put(w, 0, 5, 67108863, 67108863, 67108863, 67108863, 67108863)
    mut r = p384_put(w, 0, 10, 67108863, 67108863, 67108863, 67108863, 1048575)
    mut r = p384_put(w, 1, 0, 12921203, 50748083, 41397966, 46736066, 56105485)
    mut r = p384_put(w, 1, 5, 17681271, 37017631, 67108637, 67108863, 67108863)
    mut r = p384_put(w, 1, 10, 67108863, 67108863, 67108863, 67108863, 1048575)
    mut r = p384_put(w, 2, 0, 4096, 66584576, 16777215, 0, 32)
    mut r = p384_put(w, 2, 5, 0, 66977792, 4194303, 0, 8)
    mut r = p384_put(w, 2, 10, 256, 0, 0, 0, 0)
    mut r = p384_put(w, 3, 0, 43134504, 60394193, 61644819, 44269818, 50578346)
    mut r = p384_put(w, 3, 5, 31337053, 49423435, 24100987, 11186636, 3482717)
    mut r = p384_put(w, 3, 10, 40408532, 48138761, 34863877, 11331324, 323073)
    mut r = p384_put(w, 4, 0, 4944691, 8850708, 61874246, 21384242, 13265782)
    mut r = p384_put(w, 4, 5, 33563388, 8547428, 48396274, 61154530, 36926654)
    mut r = p384_put(w, 4, 10, 557651, 52556831, 67005834, 11928827, 270405)
    mut r = p384_put(w, 5, 0, 2968083, 55992284, 14743361, 49075918, 54058552)
    mut r = p384_put(w, 5, 5, 28628710, 15462736, 50300828, 18245827, 38094952)
    mut r = p384_put(w, 5, 10, 20674733, 66528097, 21291083, 2267617, 322231)
    mut r = p384_put(w, 6, 0, 15286154, 64672304, 45124624, 61060265, 40888879)
    mut r = p384_put(w, 6, 5, 3867916, 60643514, 64588717, 39468351, 7091489)
    mut r = p384_put(w, 6, 10, 27697411, 140857, 24803168, 2466140, 909999)
    mut r = p384_put(w, 7, 0, 64, 67104768, 67108863, 16777215, 0)
    mut r = p384_put(w, 7, 5, 16, 0, 0, 0, 0)
    mut r = p384_put(w, 7, 10, 0, 0, 0, 0, 0)
    mut r = p384_put(w, 8, 0, 45458240, 40457011, 34884687, 28790616, 33127571)
    mut r = p384_put(w, 8, 5, 9249290, 46790703, 14492, 0, 0)
    mut r = p384_put(w, 8, 10, 0, 0, 0, 0, 0)
}

// h = f g / 2^390 modulo m (Montgomery), for f and g below m; minv is
// -1 / m modulo 2^26, t has room for 16 digits.  h may be f or g.  A
// digit of t takes at most 15 turns of two products below 2^52 each, so
// it stays below 2^57.
kernel fn p384_mont(h: [i64], f: [i64], g: [i64], m: [i64], t: [i64], minv: i64) (r: i64) {
    let i: i64 = 0
    while i < 16 {
        mut t[i] = 0
        mut i = i + 1
    }
    mut i = 0
    while i < 15 {
        let a: i64 = f[i]
        let j: i64 = 0
        while j < 15 {
            mut t[j] = t[j] + a * g[j]
            mut j = j + 1
        }
        // a multiple of m that makes the lowest digit 0
        let u: i64 = (t[0] * minv) & 67108863
        mut j = 0
        while j < 15 {
            mut t[j] = t[j] + u * m[j]
            mut j = j + 1
        }
        let c: i64 = t[0] >> 26
        mut j = 0
        while j < 15 {
            mut t[j] = t[j + 1]
            mut j = j + 1
        }
        mut t[15] = 0
        mut t[0] = t[0] + c
        mut i = i + 1
    }
    // the digits, below 2m
    let c: i64 = 0
    mut i = 0
    while i < 15 {
        let v: i64 = t[i] + c
        mut t[i] = v & 67108863
        mut c = v >> 26
        mut i = i + 1
    }
    // minus m where that is not below 0, chosen with a mask
    let b: i64 = 0
    mut i = 0
    while i < 15 {
        let v: i64 = t[i] - m[i] - b
        mut h[i] = v & 67108863
        mut b = (v >> 26) & 1
        mut i = i + 1
    }
    let keep: i64 = 0 - b
    mut i = 0
    while i < 15 {
        mut h[i] = h[i] ^ ((h[i] ^ t[i]) & keep)
        mut i = i + 1
    }
    mut r = 0
}

// h = f + g (k 1) or f - g (k -1) modulo m, f and g below m; t has room
// for 15 digits.  h may be f or g.
kernel fn p384_addk(h: [i64], f: [i64], g: [i64], m: [i64], t: [i64], k: i64) (r: i64) {
    // f + g, or f - g + m: from 0 to 2m
    let i: i64 = 0
    let c: i64 = 0
    let back: i64 = (1 - k) >> 1
    while i < 15 {
        let v: i64 = f[i] + k * g[i] + (m[i] & (0 - back)) + c
        mut t[i] = v & 67108863
        mut c = v >> 26
        mut i = i + 1
    }
    let b: i64 = 0
    mut i = 0
    while i < 15 {
        let v: i64 = t[i] - m[i] - b
        mut h[i] = v & 67108863
        mut b = (v >> 26) & 1
        mut i = i + 1
    }
    let keep: i64 = 0 - b
    mut i = 0
    while i < 15 {
        mut h[i] = h[i] ^ ((h[i] ^ t[i]) & keep)
        mut i = i + 1
    }
    mut r = 0
}

// Change the digits at f and g for each other when bit is 1.
kernel fn p384_swap(f: [i64], g: [i64], bit: i64) (r: i64) {
    let mask: i64 = 0 - bit
    let i: i64 = 0
    while i < f.len {
        let x: i64 = (f[i] ^ g[i]) & mask
        mut f[i] = f[i] ^ x
        mut g[i] = g[i] ^ x
        mut i = i + 1
    }
    mut r = 0
}

// Modulo p (q 0) or n (q 1): products, sums, differences.
fn p384_mul(w: i64, q: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    if q == 0 {
        mut r = p384_mont(h, f, g, p384_el(w, 0), view([i64], w + 9 * 128, 16), 1)
    } else {
        mut r = p384_mont(h, f, g, p384_el(w, 1), view([i64], w + 9 * 128, 16), 9428037)
    }
}

fn p384_add(w: i64, q: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = p384_addk(h, f, g, p384_el(w, q), view([i64], w + 9 * 128, 16), 1)
}

fn p384_sub(w: i64, q: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = p384_addk(h, f, g, p384_el(w, q), view([i64], w + 9 * 128, 16), -1)
}

fn p384_copy(h: [i64], f: [i64]) (r: i64) {
    for i in 0..15 {
        mut h[i] = f[i]
    }
    mut r = 0
}

// The 48 bytes at s (big-endian) as digits, and back.  The number is
// below 2^384 and is not reduced.
fn p384_read(h: [i64], s: i64) (r: i64) {
    for i in 0..15 {
        mut h[i] = 0
    }
    for k in 0..384 {
        let bit: i64 = (__byte_load(s, 47 - k / 8) >> (k % 8)) & 1
        mut h[k / 26] = h[k / 26] | (bit << (k % 26))
    }
    mut r = 0
}

fn p384_write(out: i64, f: [i64]) (r: i64) {
    for i in 0..48 {
        __byte_store(out, i, 0)
    }
    for k in 0..384 {
        let bit: i64 = (f[k / 26] >> (k % 26)) & 1
        __byte_store(out, 47 - k / 8, __byte_load(out, 47 - k / 8) | (bit << (k % 8)))
    }
    mut r = 0
}

// Into the form of Montgomery and out of it.
fn p384_in(w: i64, q: i64, h: [i64], f: [i64]) (r: i64) {
    mut r = p384_mul(w, q, h, f, p384_el(w, 2 + q))
}

fn p384_out(w: i64, q: i64, h: [i64], f: [i64]) (r: i64) {
    let one: [i64] = p384_el(w, 39)
    for i in 0..15 {
        mut one[i] = 0
    }
    mut one[0] = 1
    mut r = p384_mul(w, q, h, f, one)
}

// h = f to the power m - 2, 1 / f (0 for 0), in a time that does not
// depend on f; slots 37 and 38.
fn p384_inv(w: i64, q: i64, h: [i64], f: [i64]) (r: i64) {
    let acc: [i64] = p384_el(w, 37)
    let base: [i64] = p384_el(w, 38)
    let m: [i64] = p384_el(w, q)
    mut r = p384_copy(base, f)
    mut r = p384_copy(acc, p384_el(w, 7 + q))
    let k: i64 = 383
    while k >= 0 {
        // the bits of m - 2: m minus 2 in its lowest digit (that of p and
        // that of n are above 2); the modulus is no secret
        let e: i64 = public(m[k / 26])
        if k < 26 { mut e = e - 2 }
        let bit: i64 = (e >> (k % 26)) & 1
        mut r = p384_mul(w, q, acc, acc, acc)
        if bit == 1 {
            mut r = p384_mul(w, q, acc, acc, base)
        }
        mut k = k - 1
    }
    mut r = p384_copy(h, acc)
}

// 1 when the number f below 2^384 is below m (q 0 p, 1 n).
fn p384_below(w: i64, q: i64, f: [i64]) (r: i64) {
    let m: [i64] = p384_el(w, q)
    let b: i64 = 0
    for i in 0..15 {
        let v: i64 = f[i] - m[i] - b
        mut b = (v >> 26) & 1
    }
    mut r = b
}

// f minus n where that is not below 0, for f below 2n.
fn p384_less_n(w: i64, f: [i64]) (r: i64) {
    let sub: [i64] = p384_el(w, 39)
    let n: [i64] = p384_el(w, 1)
    let b: i64 = 0
    for i in 0..15 {
        let x: i64 = f[i] - n[i] - b
        mut sub[i] = x & 67108863
        mut b = (x >> 26) & 1
    }
    let keep: i64 = 0 - b
    for i in 0..15 {
        mut f[i] = sub[i] ^ ((f[i] ^ sub[i]) & keep)
    }
    mut r = 0
}

// 1 when f is 0.
fn p384_zero(f: [i64]) (r: i64) {
    let d: i64 = 0
    for i in 0..15 {
        mut d = d | f[i]
    }
    mut r = 1 & ((d - 1) >> 32)
}

// --- points -------------------------------------------------------------

fn p384_pt(w: i64, i: i64) (r: i64) {
    mut r = w + (18 + 3 * i) * 128
}

// The coordinate c (0 X, 1 Y, 2 Z) of the point at p.
fn p384_co(p: i64, c: i64) (r: [i64]) {
    mut r = view([i64], p + c * 128, 15)
}

// The point at infinity (0 : 1 : 0).
fn p384_infinity(w: i64, p: i64) (r: i64) {
    let x: [i64] = p384_co(p, 0)
    let z: [i64] = p384_co(p, 2)
    for i in 0..15 {
        mut x[i] = 0
        mut z[i] = 0
    }
    mut r = p384_copy(p384_co(p, 1), p384_el(w, 7))
}

fn p384_copy_pt(q: i64, p: i64) (r: i64) {
    for c in 0..3 {
        mut r = p384_copy(p384_co(q, c), p384_co(p, c))
    }
}

// rp = p + q for any points, also p + p (Renes, Costello and Batina,
// algorithm 4); slots 10 to 17.  rp may be p or q.
fn p384_padd(w: i64, rp: i64, p: i64, q: i64) (r: i64) {
    let t0: [i64] = p384_el(w, 10)
    let t1: [i64] = p384_el(w, 11)
    let t2: [i64] = p384_el(w, 12)
    let t3: [i64] = p384_el(w, 13)
    let t4: [i64] = p384_el(w, 14)
    let x3: [i64] = p384_el(w, 15)
    let y3: [i64] = p384_el(w, 16)
    let z3: [i64] = p384_el(w, 17)
    let x1: [i64] = p384_co(p, 0)
    let y1: [i64] = p384_co(p, 1)
    let z1: [i64] = p384_co(p, 2)
    let x2: [i64] = p384_co(q, 0)
    let y2: [i64] = p384_co(q, 1)
    let z2: [i64] = p384_co(q, 2)
    let b: [i64] = p384_el(w, 4)
    mut r = p384_mul(w, 0, t0, x1, x2)
    mut r = p384_mul(w, 0, t1, y1, y2)
    mut r = p384_mul(w, 0, t2, z1, z2)
    mut r = p384_add(w, 0, t3, x1, y1)
    mut r = p384_add(w, 0, t4, x2, y2)
    mut r = p384_mul(w, 0, t3, t3, t4)
    mut r = p384_add(w, 0, t4, t0, t1)
    mut r = p384_sub(w, 0, t3, t3, t4)
    mut r = p384_add(w, 0, t4, y1, z1)
    mut r = p384_add(w, 0, x3, y2, z2)
    mut r = p384_mul(w, 0, t4, t4, x3)
    mut r = p384_add(w, 0, x3, t1, t2)
    mut r = p384_sub(w, 0, t4, t4, x3)
    mut r = p384_add(w, 0, x3, x1, z1)
    mut r = p384_add(w, 0, y3, x2, z2)
    mut r = p384_mul(w, 0, x3, x3, y3)
    mut r = p384_add(w, 0, y3, t0, t2)
    mut r = p384_sub(w, 0, y3, x3, y3)
    mut r = p384_mul(w, 0, z3, b, t2)
    mut r = p384_sub(w, 0, x3, y3, z3)
    mut r = p384_add(w, 0, z3, x3, x3)
    mut r = p384_add(w, 0, x3, x3, z3)
    mut r = p384_sub(w, 0, z3, t1, x3)
    mut r = p384_add(w, 0, x3, t1, x3)
    mut r = p384_mul(w, 0, y3, b, y3)
    mut r = p384_add(w, 0, t1, t2, t2)
    mut r = p384_add(w, 0, t2, t1, t2)
    mut r = p384_sub(w, 0, y3, y3, t2)
    mut r = p384_sub(w, 0, y3, y3, t0)
    mut r = p384_add(w, 0, t1, y3, y3)
    mut r = p384_add(w, 0, y3, t1, y3)
    mut r = p384_add(w, 0, t1, t0, t0)
    mut r = p384_add(w, 0, t0, t1, t0)
    mut r = p384_sub(w, 0, t0, t0, t2)
    mut r = p384_mul(w, 0, t1, t4, y3)
    mut r = p384_mul(w, 0, t2, t0, y3)
    mut r = p384_mul(w, 0, y3, x3, z3)
    mut r = p384_add(w, 0, y3, y3, t2)
    mut r = p384_mul(w, 0, x3, t3, x3)
    mut r = p384_sub(w, 0, x3, x3, t1)
    mut r = p384_mul(w, 0, z3, t4, z3)
    mut r = p384_mul(w, 0, t1, t3, t0)
    mut r = p384_add(w, 0, z3, z3, t1)
    mut r = p384_copy(p384_co(rp, 0), x3)
    mut r = p384_copy(p384_co(rp, 1), y3)
    mut r = p384_copy(p384_co(rp, 2), z3)
}

// rp = [s] p for the 48 bytes of s (big-endian, all 384 bits), in a time
// that does not depend on s; points 0 and 1 of the workspace.
fn p384_smul(w: i64, rp: i64, s: i64, p: i64) (r: i64) {
    let r0: i64 = p384_pt(w, 0)
    let r1: i64 = p384_pt(w, 1)
    mut r = p384_infinity(w, r0)
    mut r = p384_copy_pt(r1, p)
    let k: i64 = 383
    while k >= 0 {
        let bit: i64 = (__byte_load(s, 47 - k / 8) >> (k % 8)) & 1
        mut r = p384_swap(view([i64], r0, 48), view([i64], r1, 48), bit)
        mut r = p384_padd(w, r1, r0, r1)
        mut r = p384_padd(w, r0, r0, r0)
        mut r = p384_swap(view([i64], r0, 48), view([i64], r1, 48), bit)
        mut k = k - 1
    }
    mut r = p384_copy_pt(rp, r0)
}

// The base point G as point i.
fn p384_base(w: i64, i: i64) (r: i64) {
    let g: i64 = p384_pt(w, i)
    mut r = p384_copy(p384_co(g, 0), p384_el(w, 5))
    mut r = p384_copy(p384_co(g, 1), p384_el(w, 6))
    mut r = p384_copy(p384_co(g, 2), p384_el(w, 7))
    mut r = g
}

// x and y (not in the form of Montgomery) of the point p into slots 33
// and 34; 1, or 0 for the point at infinity.
fn p384_affine(w: i64, p: i64) (r: i64) {
    let zi: [i64] = p384_el(w, 35)
    let x: [i64] = p384_el(w, 33)
    let y: [i64] = p384_el(w, 34)
    mut r = p384_inv(w, 0, zi, p384_co(p, 2))
    mut r = p384_mul(w, 0, x, p384_co(p, 0), zi)
    mut r = p384_mul(w, 0, y, p384_co(p, 1), zi)
    mut r = p384_out(w, 0, x, x)
    mut r = p384_out(w, 0, y, y)
    mut r = 1 - p384_zero(p384_co(p, 2))
}

// --- keys and signatures in constant time ---------------------------------

// 1 when the 48 bytes at d are a secret key, from 1 to n - 1; slot 36.
// Whether a key is one may be known.
fn p384_key_ok(w: i64, d: i64) (r: i64) {
    let f: [i64] = p384_el(w, 36)
    mut r = p384_read(f, d)
    mut r = public((p384_zero(f) == 0) & (p384_below(w, 1, f) == 1))
}

// The public key of the secret d (48 bytes) at pk: 97 bytes, 04, x and y.
// 1, or 0 when d is not from 1 to n - 1 (pk is not written then).
fn p384_public_at(pk: i64, d: *u8) (r: i64) secret d {
    let w: i64 = __alloca(5120)
    let dk: i64 = i64(d)
    mut r = p384_setup(w)
    mut r = p384_key_ok(w, dk)
    if r == 1 {
        let q: i64 = p384_pt(w, 3)
        let e: i64 = p384_smul(w, q, dk, p384_base(w, 2))
        mut e = p384_affine(w, q)
        // the public key is public
        __byte_store(public(pk), 0, 4)
        mut e = p384_write(public(pk + 1), p384_el(w, 33))
        mut e = p384_write(public(pk + 49), p384_el(w, 34))
    }
    let e: i64 = sha512_zero(w, 5120)
}

// The nonce k of RFC 6979 (HMAC-SHA384) for the key d and the digest h,
// all 48 bytes; slot 36 helps.
fn p384_nonce(w: i64, k: i64, d: i64, h: i64) (r: i64) {
    let v: i64 = __alloca(48)
    let key: i64 = __alloca(48)
    let m: i64 = __alloca(145)
    let hn: i64 = __alloca(48)
    let st: i64 = __alloca(2976)
    let f: [i64] = p384_el(w, 36)
    // bits2octets(h): h modulo n (h is below 2^384 < 2n)
    mut r = p384_read(f, h)
    mut r = p384_less_n(w, f)
    mut r = p384_write(hn, f)
    for i in 0..48 {
        __byte_store(v, i, 1)
        __byte_store(key, i, 0)
    }
    for round in 0..2 {
        // K = HMAC_K(V || round || d || h mod n); V = HMAC_K(V)
        mut r = buf_copy(m, v, 48)
        __byte_store(m, 48, round)
        mut r = buf_copy(m + 49, d, 48)
        mut r = buf_copy(m + 97, hn, 48)
        mut r = hmac_sha384_init(st, key, 48)
        mut r = hmac_sha384_add(st, m, 145)
        mut r = hmac_sha384_end(st, key)
        mut r = hmac_sha384_init(st, key, 48)
        mut r = hmac_sha384_add(st, v, 48)
        mut r = hmac_sha384_end(st, v)
    }
    let found: i64 = 0
    while found == 0 {
        mut r = hmac_sha384_init(st, key, 48)
        mut r = hmac_sha384_add(st, v, 48)
        mut r = hmac_sha384_end(st, v)
        mut r = p384_read(f, v)
        // whether a candidate is passed over (0, or not below n: about one
        // in 2^190) may be known; the nonce that is taken is not
        if public((p384_zero(f) == 0) & (p384_below(w, 1, f) == 1)) {
            mut found = 1
        } else {
            mut r = buf_copy(m, v, 48)
            __byte_store(m, 48, 0)
            mut r = hmac_sha384_init(st, key, 48)
            mut r = hmac_sha384_add(st, m, 49)
            mut r = hmac_sha384_end(st, key)
            mut r = hmac_sha384_init(st, key, 48)
            mut r = hmac_sha384_add(st, v, 48)
            mut r = hmac_sha384_end(st, v)
        }
    }
    mut r = buf_copy(k, v, 48)
    mut r = sha512_zero(v, 48)
    mut r = sha512_zero(key, 48)
    mut r = sha512_zero(m, 145)
    mut r = sha512_zero(hn, 48)
}

// The signature (r || s, 96 bytes at sig) of the digest h (48 bytes) with
// the key d (48 bytes): 1, or 0 when d is not from 1 to n - 1 (sig is
// not written then).
fn p384_sign_at(sig: i64, d: *u8, h: i64) (r: i64) secret d {
    let w: i64 = __alloca(5120)
    let k: i64 = __alloca(48)
    let dk: i64 = i64(d)
    mut r = p384_setup(w)
    mut r = p384_key_ok(w, dk)
    if r == 1 {
        let e: i64 = p384_nonce(w, k, dk, h)
        // R = [k] G; r = its x modulo n (x is below p < 2n)
        let q: i64 = p384_pt(w, 3)
        mut e = p384_smul(w, q, k, p384_base(w, 2))
        mut e = p384_affine(w, q)
        let rr: [i64] = p384_el(w, 33)
        mut e = p384_less_n(w, rr)
        // the signature is public
        mut e = p384_write(public(sig), rr)
        // s = (h + r d) / k modulo n, in the form of Montgomery
        let hm: [i64] = p384_el(w, 34)
        let dm: [i64] = p384_el(w, 35)
        let km: [i64] = p384_el(w, 36)
        mut e = p384_in(w, 1, rr, rr)
        mut e = p384_read(dm, dk)
        mut e = p384_in(w, 1, dm, dm)
        mut e = p384_read(hm, h)
        mut e = p384_less_n(w, hm)
        mut e = p384_in(w, 1, hm, hm)
        mut e = p384_read(km, k)
        mut e = p384_in(w, 1, km, km)
        mut e = p384_inv(w, 1, km, km)
        mut e = p384_mul(w, 1, dm, dm, rr)
        mut e = p384_add(w, 1, hm, hm, dm)
        mut e = p384_mul(w, 1, hm, hm, km)
        mut e = p384_out(w, 1, hm, hm)
        mut e = p384_write(public(sig + 48), hm)
    }
    let e: i64 = sha512_zero(w, 5120)
    mut e = sha512_zero(k, 48)
}

// --- with slices ---

// The public key (97 bytes: 04, x, y) of the secret d (48 bytes): 0, or
// -1 when a slice is too short or d is not from 1 to n - 1.
fn p384_public(pk: [u8], d: [u8]) (r: i64) secret d {
    mut r = -1
    if pk.len >= 97 && d.len == 48 {
        if p384_public_at(pk.ptr, d.ptr) == 1 { mut r = 0 }
    }
}

// The signature r || s (96 bytes) of the digest (48 bytes, SHA-384 of
// the message) with the key d (48 bytes): 0, or -1 when a slice is too
// short or d is not from 1 to n - 1.
fn p384_sign(sig: [u8], d: [u8], digest: [u8]) (r: i64) secret d {
    mut r = -1
    if sig.len >= 96 && d.len == 48 && digest.len == 48 {
        if p384_sign_at(sig.ptr, d.ptr, digest.ptr) == 1 { mut r = 0 }
    }
}
