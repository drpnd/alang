// lib/p384.al: the check of ECDSA signatures on the curve P-384 (NIST
// secp384r1, FIPS 186-5), for certificates and TLS (lib/x509.al,
// lib/tls.al).
//
//   let ok: bool = p384_verify(pk, digest, sig)
//
// pk is the public key (97 bytes: 04, x, y), digest the hash of the
// message (its first 48 bytes count when it is longer), sig r || s (48
// bytes each), all big-endian.  Only public numbers: the time depends on
// them, as it may when a signature is checked.
//
// The numbers are those of lib/bigint.al, modulo p and n in the form of
// Montgomery; points are Jacobian (X : Y : Z), Z = 0 the point at
// infinity, and u1 G + u2 Q is one pass over the bits of both (Shamir).
//
// Import it as import "lib/p384.al" (it imports lib/bigint.al).

import "lib/bigint.al"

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
