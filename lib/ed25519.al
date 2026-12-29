// lib/ed25519.al: Ed25519 signatures (RFC 8032).
//
//   let pk: [u8] = make([u8], 32)
//   let sig: [u8] = make([u8], 64)
//   let e: i64 = ed25519_public(pk, secret)     // a secret of 32 bytes
//   mut e = ed25519_sign(sig, secret, message)
//   let ok: i64 = ed25519_verify(pk, message, sig)   // 1 when right
//
// ed25519_sign2(sig, secret, a, m) and ed25519_verify2(pk, a, m, sig) are
// the same for the message a || m, without joining them (a: a label such
// as "app/statement/1").  ed25519_sign_pk(sig, pk, secret, message) and
// ed25519_sign2_pk give the public key with the signature, which a
// signature works out anyway.  The secret is 32 random bytes (__random).
//
// Verification refuses a public key or R that does not decode, an S that
// is not below the order L, and takes no cofactor: [S]B = R + [k]A, as the
// reference code of RFC 8032 checks.
//
// The field is that of X25519 in lib/secure.al (ten digits of 26 and 25
// bits, kernels whose time does not depend on the numbers).  Points are
// extended coordinates (X, Y, Z, T) added with the complete formulas of
// Hisil, Wong, Carter and Dawson (2008), so that adding and doubling are
// one function; a scalar multiplies by a ladder that swaps points with
// masks, so its time does not depend on the scalar.  Scalars modulo L are
// reduced one bit at a time with a masked subtraction.  Signing takes the
// same time for every secret and message of the same length; it works on
// the web too.
//
// Each operation works in a workspace of ed25519_size() bytes on the
// stack of its caller; secrets in it are wiped at the end.
//
// The compiler checks the time of the secrets (SYNTAX.md, "Secrets and
// time"): the secret of ed25519_public, ed25519_sign, ed25519_sign2 and
// their _at forms is marked secret.  The constants of the workspace (and
// the base point, which ed25519_setup decodes with tests on its bytes)
// are set up before any secret comes there, with the workspace given as
// public; the public key and the signature are public where they are
// written.
//
// The workspace at w:
//   0       16 field elements (80 bytes each); 15 is the scratch of a product
//   1280    4 points (320 bytes each)
//   2560    the numbers of the scalars: r, t and L (16 digits of 16 bits),
//           a product (32 digits), two buffers of 64 bytes
//   3328    d, 2d, the square root of -1 (field elements)
//   3568    the base point B
//
// From the project Links.  Import it as import "lib/ed25519.al" (it
// imports lib/secure.al and lib/sha512.al).

import "lib/secure.al"
import "lib/sha512.al"

// 1 when the n bytes at a and b are the same, else 0, in a time that
// depends on n only.
fn ed25519_equal(a: i64, b: i64, n: i64) (r: i64) {
    let d: i64 = 0
    for i in 0..n {
        mut d = d | (__byte_load(a, i) ^ __byte_load(b, i))
    }
    mut r = 1 & ((d - 1) >> 8)
}

// n zero bytes at p.
fn ed25519_wipe(p: i64, n: i64) (r: i64) {
    for i in 0..n {
        __byte_store(p, i, 0)
    }
    mut r = 0
}

// The 32 bytes written as 64 hex digits in text, to out.
fn ed25519_hex(text: string, out: i64) (r: i64) {
    let p: i64 = i64(text)
    for i in 0..64 {
        let c: i64 = __byte_load(p, i)
        let v: i64 = c - '0'
        if c >= 'a' { mut v = c - 87 }
        if (i & 1) == 0 {
            __byte_store(out, i / 2, v << 4)
        } else {
            __byte_store(out, i / 2, __byte_load(out, i / 2) | v)
        }
    }
    mut r = 0
}

fn ed25519_size() (r: i64) {
    mut r = 4096
}

// --- the field ------------------------------------------------------------

// Field element i of the workspace.
fn ed25519_fe(w: i64, i: i64) (r: [i64]) {
    mut r = view([i64], w + i * 80, 10)
}

// The element at address a (a point's coordinates are four of them).
fn ed25519_at(a: i64) (r: [i64]) {
    mut r = view([i64], a, 10)
}

fn ed25519_copy(h: [i64], f: [i64]) (r: i64) {
    for i in 0..10 {
        mut h[i] = f[i]
    }
    mut r = 0
}

fn ed25519_set(h: [i64], v: i64) (r: i64) {
    for i in 0..10 {
        mut h[i] = 0
    }
    mut h[0] = v
    mut r = 0
}

fn ed25519_add_fe(h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = x25519_add(h, f, g, 1)
    mut r = x25519_carry(h, h)
}

fn ed25519_sub_fe(h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = x25519_add(h, f, g, -1)
    mut r = x25519_carry(h, h)
}

fn ed25519_mul_fe(w: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = x25519_mul(h, f, g, ed25519_fe(w, 15))
}

// f to the power 2^n.
fn ed25519_sq_n(w: i64, h: [i64], f: [i64], n: i64) (r: i64) {
    mut r = x25519_squares(h, f, n, ed25519_fe(w, 15))
}

// z to the power 2^250 - 1 into t0, with z^11 left in t11; uses slots 12 to 14.
fn ed25519_pow250(w: i64, t0: [i64], t11: [i64], z: [i64]) (r: i64) {
    let a: [i64] = ed25519_fe(w, 12)
    let b: [i64] = ed25519_fe(w, 13)
    let c: [i64] = ed25519_fe(w, 14)
    mut r = ed25519_sq_n(w, a, z, 1)          // z^2
    mut r = ed25519_sq_n(w, b, a, 2)          // z^8
    mut r = ed25519_mul_fe(w, b, z, b)        // z^9
    mut r = ed25519_mul_fe(w, t11, a, b)      // z^11
    mut r = ed25519_sq_n(w, a, t11, 1)        // z^22
    mut r = ed25519_mul_fe(w, b, b, a)        // z^(2^5 - 1)
    mut r = ed25519_sq_n(w, a, b, 5)
    mut r = ed25519_mul_fe(w, b, a, b)        // 2^10 - 1
    mut r = ed25519_sq_n(w, a, b, 10)
    mut r = ed25519_mul_fe(w, a, a, b)        // 2^20 - 1
    mut r = ed25519_sq_n(w, c, a, 20)
    mut r = ed25519_mul_fe(w, a, c, a)        // 2^40 - 1
    mut r = ed25519_sq_n(w, a, a, 10)
    mut r = ed25519_mul_fe(w, b, a, b)        // 2^50 - 1
    mut r = ed25519_sq_n(w, a, b, 50)
    mut r = ed25519_mul_fe(w, a, a, b)        // 2^100 - 1
    mut r = ed25519_sq_n(w, c, a, 100)
    mut r = ed25519_mul_fe(w, a, c, a)        // 2^200 - 1
    mut r = ed25519_sq_n(w, a, a, 50)
    mut r = ed25519_mul_fe(w, t0, a, b)       // 2^250 - 1
}

// h = 1 / z (z to the power p - 2 = 2^255 - 21); slots 10 to 14.
fn ed25519_invert(w: i64, h: [i64], z: [i64]) (r: i64) {
    let t0: [i64] = ed25519_fe(w, 10)
    let t11: [i64] = ed25519_fe(w, 11)
    mut r = ed25519_pow250(w, t0, t11, z)
    mut r = ed25519_sq_n(w, t0, t0, 5)        // 2^255 - 32
    mut r = ed25519_mul_fe(w, h, t0, t11)     // 2^255 - 21
}

// h = z to the power (p - 5) / 8 = 2^252 - 3; slots 10 to 14.
fn ed25519_pow22523(w: i64, h: [i64], z: [i64]) (r: i64) {
    let t0: [i64] = ed25519_fe(w, 10)
    let t11: [i64] = ed25519_fe(w, 11)
    mut r = ed25519_pow250(w, t0, t11, z)
    mut r = ed25519_sq_n(w, t0, t0, 2)        // 2^252 - 4
    mut r = ed25519_mul_fe(w, h, t0, z)       // 2^252 - 3
}

// The 32 bytes of f, reduced; f is not changed (slot 9 holds a copy).
fn ed25519_bytes(w: i64, out: i64, f: [i64]) (r: i64) {
    let t: [i64] = ed25519_fe(w, 9)
    mut r = ed25519_copy(t, f)
    mut r = x25519_write(t, view([u8], out, 32))
}

// 1 when f is 0.
fn ed25519_is_zero(w: i64, f: [i64]) (r: i64) {
    let b: i64 = w + 3200
    let e: i64 = ed25519_bytes(w, b, f)
    let d: i64 = 0
    for i in 0..32 {
        mut d = d | __byte_load(b, i)
    }
    mut r = 1 & ((d - 1) >> 8)
}

// The lowest bit of f, reduced.
fn ed25519_is_odd(w: i64, f: [i64]) (r: i64) {
    let b: i64 = w + 3200
    let e: i64 = ed25519_bytes(w, b, f)
    mut r = __byte_load(b, 0) & 1
}

// --- points ---------------------------------------------------------------

fn ed25519_pt(w: i64, i: i64) (r: i64) {
    mut r = w + 1280 + i * 320
}

fn ed25519_identity(p: i64) (r: i64) {
    mut r = ed25519_set(ed25519_at(p), 0)
    mut r = ed25519_set(ed25519_at(p + 80), 1)
    mut r = ed25519_set(ed25519_at(p + 160), 1)
    mut r = ed25519_set(ed25519_at(p + 240), 0)
}

fn ed25519_copy_pt(q: i64, p: i64) (r: i64) {
    for i in 0..40 {
        __mem_store(q + i * 8, __mem_load(p + i * 8))
    }
    mut r = 0
}

// r = p + q, for any points, also r = p + p; slots 0 to 8.  r may be p or q.
fn ed25519_add(w: i64, rp: i64, p: i64, q: i64) (r: i64) {
    let a: [i64] = ed25519_fe(w, 0)
    let b: [i64] = ed25519_fe(w, 1)
    let c: [i64] = ed25519_fe(w, 2)
    let d: [i64] = ed25519_fe(w, 3)
    let u: [i64] = ed25519_fe(w, 4)
    let v: [i64] = ed25519_fe(w, 5)
    let e: [i64] = ed25519_fe(w, 6)
    let f: [i64] = ed25519_fe(w, 7)
    let g: [i64] = ed25519_fe(w, 8)
    let d2: [i64] = ed25519_at(w + 3328 + 80)
    // A = (Y1 - X1)(Y2 - X2), B = (Y1 + X1)(Y2 + X2)
    mut r = ed25519_sub_fe(u, ed25519_at(p + 80), ed25519_at(p))
    mut r = ed25519_sub_fe(v, ed25519_at(q + 80), ed25519_at(q))
    mut r = ed25519_mul_fe(w, a, u, v)
    mut r = ed25519_add_fe(u, ed25519_at(p + 80), ed25519_at(p))
    mut r = ed25519_add_fe(v, ed25519_at(q + 80), ed25519_at(q))
    mut r = ed25519_mul_fe(w, b, u, v)
    // C = 2d T1 T2, D = 2 Z1 Z2
    mut r = ed25519_mul_fe(w, u, ed25519_at(p + 240), ed25519_at(q + 240))
    mut r = ed25519_mul_fe(w, c, u, d2)
    mut r = ed25519_mul_fe(w, u, ed25519_at(p + 160), ed25519_at(q + 160))
    mut r = ed25519_add_fe(d, u, u)
    // E = B - A, F = D - C, G = D + C, H = B + A
    mut r = ed25519_sub_fe(e, b, a)
    mut r = ed25519_sub_fe(f, d, c)
    mut r = ed25519_add_fe(g, d, c)
    mut r = ed25519_add_fe(u, b, a)
    // X3 = E F, Y3 = G H, Z3 = F G, T3 = E H
    mut r = ed25519_mul_fe(w, ed25519_at(rp), e, f)
    mut r = ed25519_mul_fe(w, ed25519_at(rp + 80), g, u)
    mut r = ed25519_mul_fe(w, ed25519_at(rp + 160), f, g)
    mut r = ed25519_mul_fe(w, ed25519_at(rp + 240), e, u)
}

fn ed25519_swap(p: i64, q: i64, bit: i64) (r: i64) {
    for i in 0..4 {
        mut r = x25519_swap(ed25519_at(p + i * 80), ed25519_at(q + i * 80), bit)
    }
}

// rp = [s] p for the 32 bytes of s, little-endian, all 256 bits, in a time
// that does not depend on s; points 0 and 1 of the workspace.
fn ed25519_mul(w: i64, rp: i64, s: i64, p: i64) (r: i64) {
    let r0: i64 = ed25519_pt(w, 0)
    let r1: i64 = ed25519_pt(w, 1)
    mut r = ed25519_identity(r0)
    mut r = ed25519_copy_pt(r1, p)
    let i: i64 = 255
    while i >= 0 {
        let bit: i64 = (__byte_load(s, i / 8) >> (i % 8)) & 1
        mut r = ed25519_swap(r0, r1, bit)
        mut r = ed25519_add(w, r1, r0, r1)
        mut r = ed25519_add(w, r0, r0, r0)
        mut r = ed25519_swap(r0, r1, bit)
        mut i = i - 1
    }
    mut r = ed25519_copy_pt(rp, r0)
}

// The 32 bytes of the point p; slots 9 to 14.
fn ed25519_encode(w: i64, out: i64, p: i64) (r: i64) {
    let zi: [i64] = ed25519_fe(w, 4)
    let x: [i64] = ed25519_fe(w, 5)
    let y: [i64] = ed25519_fe(w, 6)
    mut r = ed25519_invert(w, zi, ed25519_at(p + 160))
    mut r = ed25519_mul_fe(w, x, ed25519_at(p), zi)
    mut r = ed25519_mul_fe(w, y, ed25519_at(p + 80), zi)
    let odd: i64 = ed25519_is_odd(w, x)
    mut r = ed25519_bytes(w, out, y)
    __byte_store(out, 31, __byte_load(out, 31) | (odd << 7))
}

// The point p of the 32 bytes at s: 0, or -1 when s is not the encoding
// of a point (y not below p, x^2 not a square, x = 0 with the sign 1).
fn ed25519_decode(w: i64, p: i64, s: i64) (r: i64) {
    mut r = -1
    let y: [i64] = ed25519_at(p + 80)
    let x: [i64] = ed25519_at(p)
    let u: [i64] = ed25519_fe(w, 0)
    let v: [i64] = ed25519_fe(w, 1)
    let v3: [i64] = ed25519_fe(w, 2)
    let t: [i64] = ed25519_fe(w, 3)
    let one: [i64] = ed25519_fe(w, 4)
    let d: [i64] = ed25519_at(w + 3328)
    let sign: i64 = (__byte_load(s, 31) >> 7) & 1
    let e: i64 = x25519_read(y, view([u8], s, 32))
    // y must be below p: written again, it gives the same bytes
    let b: i64 = w + 3264
    mut e = ed25519_bytes(w, b, y)
    __byte_store(b, 31, __byte_load(b, 31) | (sign << 7))
    if ed25519_equal(b, s, 32) != 1 {
        return
    }
    mut e = ed25519_set(one, 1)
    mut e = ed25519_set(ed25519_at(p + 160), 1)
    // u = y^2 - 1, v = d y^2 + 1
    mut e = ed25519_mul_fe(w, u, y, y)
    mut e = ed25519_mul_fe(w, v, u, d)
    mut e = ed25519_sub_fe(u, u, one)
    mut e = ed25519_add_fe(v, v, one)
    // x = u v^3 (u v^7)^((p - 5) / 8)
    mut e = ed25519_mul_fe(w, v3, v, v)
    mut e = ed25519_mul_fe(w, v3, v3, v)
    mut e = ed25519_mul_fe(w, x, v3, v3)
    mut e = ed25519_mul_fe(w, x, x, v)
    mut e = ed25519_mul_fe(w, x, x, u)
    mut e = ed25519_pow22523(w, x, x)
    mut e = ed25519_mul_fe(w, x, x, v3)
    mut e = ed25519_mul_fe(w, x, x, u)
    // v x^2 is u, or -u (then x times the root of -1), or x does not exist
    mut e = ed25519_mul_fe(w, t, x, x)
    mut e = ed25519_mul_fe(w, t, t, v)
    mut e = ed25519_sub_fe(v3, t, u)
    if ed25519_is_zero(w, v3) != 1 {
        mut e = ed25519_add_fe(v3, t, u)
        if ed25519_is_zero(w, v3) != 1 {
            return
        }
        mut e = ed25519_mul_fe(w, x, x, ed25519_at(w + 3328 + 160))
    }
    if ed25519_is_zero(w, x) == 1 && sign == 1 {
        return
    }
    if ed25519_is_odd(w, x) != sign {
        mut e = ed25519_set(t, 0)
        mut e = ed25519_sub_fe(x, t, x)
    }
    mut e = ed25519_mul_fe(w, ed25519_at(p + 240), x, y)
    mut r = 0
}

// The constants of the workspace: d, 2d, the root of -1, and B.
fn ed25519_setup(w: i64) (r: i64) {
    let b: i64 = w + 3200
    let e: i64 = ed25519_hex("a3785913ca4deb75abd841414d0a700098e879777940c78c73fe6f2bee6c0352", b)
    mut e = x25519_read(ed25519_at(w + 3328), view([u8], b, 32))
    mut e = ed25519_add_fe(ed25519_at(w + 3408), ed25519_at(w + 3328), ed25519_at(w + 3328))
    mut e = ed25519_hex("b0a00e4a271beec478e42fad0618432fa7d7fb3d99004d2b0bdfc14f8024832b", b)
    mut e = x25519_read(ed25519_at(w + 3488), view([u8], b, 32))
    mut e = ed25519_hex("5866666666666666666666666666666666666666666666666666666666666666", w + 3136)
    mut r = ed25519_decode(w, w + 3568, w + 3136)
}

// --- scalars modulo L -----------------------------------------------------

// The digit i of 16 bits of the scalar area at a.
fn ed25519_dg(a: i64, i: i64) (r: i64) {
    mut r = __mem_load(a + i * 8)
}

// out (32 bytes) = the n bytes at x (little-endian, n at most 64) modulo L,
// one bit at a time from the top: r = 2r + bit, then r - L where that is
// not negative, chosen with a mask.
fn ed25519_reduce(w: i64, out: i64, x: i64, n: i64) (r: i64) {
    let rr: i64 = w + 2560
    let t: i64 = w + 2688
    let l: i64 = w + 2816
    let lb: i64 = w + 3200
    let e: i64 = ed25519_hex("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010", lb)
    for i in 0..16 {
        __mem_store(l + i * 8, __byte_load(lb, 2 * i) | (__byte_load(lb, 2 * i + 1) << 8))
        __mem_store(rr + i * 8, 0)
    }
    let k: i64 = n * 8 - 1
    while k >= 0 {
        let bit: i64 = (__byte_load(x, k / 8) >> (k % 8)) & 1
        // r = 2r + bit
        let c: i64 = bit
        for i in 0..16 {
            let v: i64 = (ed25519_dg(rr, i) << 1) | c
            __mem_store(rr + i * 8, v & 65535)
            mut c = v >> 16
        }
        // t = r - L, and the borrow
        let borrow: i64 = 0
        for i in 0..16 {
            let v: i64 = ed25519_dg(rr, i) - ed25519_dg(l, i) - borrow
            __mem_store(t + i * 8, v & 65535)
            mut borrow = (v >> 16) & 1
        }
        // keep t when there was no borrow
        let keep: i64 = borrow - 1
        for i in 0..16 {
            let a: i64 = ed25519_dg(rr, i)
            __mem_store(rr + i * 8, a ^ ((a ^ ed25519_dg(t, i)) & keep))
        }
        mut k = k - 1
    }
    for i in 0..16 {
        __byte_store(out, 2 * i, ed25519_dg(rr, i) & 255)
        __byte_store(out, 2 * i + 1, ed25519_dg(rr, i) >> 8)
    }
    mut r = ed25519_wipe(rr, 256)
}

// out (32 bytes) = a b + c modulo L, for 32-byte a, b, c.
fn ed25519_muladd(w: i64, out: i64, a: i64, b: i64, c: i64) (r: i64) {
    let prod: i64 = w + 2944
    let bytes: i64 = w + 3264
    for i in 0..32 {
        __mem_store(prod + i * 8, 0)
    }
    for i in 0..16 {
        let ai: i64 = __byte_load(a, 2 * i) | (__byte_load(a, 2 * i + 1) << 8)
        for j in 0..16 {
            let bj: i64 = __byte_load(b, 2 * j) | (__byte_load(b, 2 * j + 1) << 8)
            __mem_store(prod + (i + j) * 8, __mem_load(prod + (i + j) * 8) + ai * bj)
        }
    }
    for i in 0..16 {
        let ci: i64 = __byte_load(c, 2 * i) | (__byte_load(c, 2 * i + 1) << 8)
        __mem_store(prod + i * 8, __mem_load(prod + i * 8) + ci)
    }
    // carries, into 64 bytes
    let carry: i64 = 0
    for i in 0..32 {
        let v: i64 = __mem_load(prod + i * 8) + carry
        __byte_store(bytes, 2 * i, v & 255)
        __byte_store(bytes, 2 * i + 1, (v >> 8) & 255)
        mut carry = v >> 16
    }
    mut r = ed25519_reduce(w, out, bytes, 64)
    mut r = ed25519_wipe(prod, 256)
    mut r = ed25519_wipe(bytes, 64)
}

// 1 when the 32 bytes at s are below L.
fn ed25519_below_l(s: i64) (r: i64) {
    let lb: i64 = __alloca(32)
    let e: i64 = ed25519_hex("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010", lb)
    let borrow: i64 = 0
    for i in 0..32 {
        let v: i64 = __byte_load(s, i) - __byte_load(lb, i) - borrow
        mut borrow = (v >> 8) & 1
    }
    mut r = borrow
}

// --- keys and signatures --------------------------------------------------

// The clamped scalar a (32 bytes at a) and the prefix (32 bytes at prefix)
// of a secret.
fn ed25519_expand(secret: *u8, a: i64, prefix: i64) (r: i64) {
    let h: i64 = __alloca(64)
    mut r = sha512(view([u8], secret, 32), view([u8], h, 64))
    for i in 0..32 {
        __byte_store(a, i, __byte_load(h, i))
        __byte_store(prefix, i, __byte_load(h, 32 + i))
    }
    __byte_store(a, 0, __byte_load(a, 0) & 248)
    __byte_store(a, 31, (__byte_load(a, 31) & 127) | 64)
    mut r = ed25519_wipe(h, 64)
}

// The public key (32 bytes at pk) of the secret (32 bytes): 0.
fn ed25519_public_at(pk: i64, secret: *u8) (r: i64) secret secret {
    let w: i64 = __alloca(4096)
    let a: i64 = __alloca(32)
    let prefix: i64 = __alloca(32)
    // only constants in the workspace yet
    mut r = ed25519_setup(public(w))
    mut r = ed25519_expand(secret, a, prefix)
    let p: i64 = ed25519_pt(w, 2)
    mut r = ed25519_mul(w, p, a, w + 3568)
    // the public key is public
    mut r = ed25519_encode(w, public(pk), p)
    mut r = ed25519_wipe(w, 4096)
    mut r = ed25519_wipe(a, 32)
    mut r = ed25519_wipe(prefix, 32)
    mut r = 0
}

// The signature (64 bytes at sig) of the an bytes at a and the n bytes at
// m, by the secret (32 bytes): 0.
fn ed25519_sign_at(sig: i64, secret: *u8, a: i64, an: i64, m: i64, n: i64) (r: i64) secret secret {
    mut r = ed25519_sign_pk_at(sig, 0, secret, a, an, m, n)
}

// The same, and the public key of the secret (32 bytes at pk; 0 for none),
// which a signature works out anyway: a public key that a caller gives
// is never used, since with a key that is not the secret's own two
// signatures give the secret away.
fn ed25519_sign_pk_at(sig: i64, pk_out: i64, secret: *u8, a: i64, an: i64, m: i64, n: i64) (r: i64) secret secret {
    let w: i64 = __alloca(4096)
    let sc: i64 = __alloca(32)
    let prefix: i64 = __alloca(32)
    let pk: i64 = __alloca(32)
    let h: i64 = __alloca(64)
    let rs: i64 = __alloca(32)
    let k: i64 = __alloca(32)
    let st: i64 = __alloca(1488)
    // only constants in the workspace yet
    mut r = ed25519_setup(public(w))
    mut r = ed25519_expand(secret, sc, prefix)
    let p: i64 = ed25519_pt(w, 2)
    mut r = ed25519_mul(w, p, sc, w + 3568)
    // the public key, R and S are public
    mut r = ed25519_encode(w, public(pk), p)
    // r = SHA-512(prefix || m) mod L, R = [r]B
    mut r = sha512_init(st)
    mut r = sha512_add(st, prefix, 32)
    mut r = sha512_add(st, a, an)
    mut r = sha512_add(st, m, n)
    mut r = sha512_end(st, h)
    mut r = ed25519_reduce(w, rs, h, 64)
    mut r = ed25519_mul(w, p, rs, w + 3568)
    mut r = ed25519_encode(w, public(sig), p)
    // k = SHA-512(R || A || m) mod L, S = r + k a mod L
    mut r = sha512_init(st)
    mut r = sha512_add(st, sig, 32)
    mut r = sha512_add(st, pk, 32)
    mut r = sha512_add(st, a, an)
    mut r = sha512_add(st, m, n)
    mut r = sha512_end(st, h)
    mut r = ed25519_reduce(w, k, h, 64)
    mut r = ed25519_muladd(w, public(sig + 32), k, sc, rs)
    mut r = ed25519_wipe(w, 4096)
    mut r = ed25519_wipe(sc, 32)
    mut r = ed25519_wipe(prefix, 32)
    mut r = ed25519_wipe(rs, 32)
    mut r = ed25519_wipe(h, 64)
    mut r = ed25519_wipe(st, 1488)
    if pk_out != 0 {
        for i in 0..32 { __byte_store(public(pk_out), i, __byte_load(public(pk), i)) }
    }
    mut r = 0
}

fn ed25519_verify_at(pk: i64, a: i64, an: i64, m: i64, n: i64, sig: i64) (r: i64) {
    mut r = 0
    let w: i64 = __alloca(4096)
    let h: i64 = __alloca(64)
    let k: i64 = __alloca(32)
    let enc: i64 = __alloca(32)
    let st: i64 = __alloca(1488)
    let e: i64 = ed25519_setup(w)
    if ed25519_below_l(sig + 32) != 1 {
        return
    }
    // A and R must decode
    let pa: i64 = ed25519_pt(w, 3)
    if ed25519_decode(w, ed25519_pt(w, 2), sig) != 0 || ed25519_decode(w, pa, pk) != 0 {
        return
    }
    // k = SHA-512(R || A || m) mod L
    mut e = sha512_init(st)
    mut e = sha512_add(st, sig, 32)
    mut e = sha512_add(st, pk, 32)
    mut e = sha512_add(st, a, an)
    mut e = sha512_add(st, m, n)
    mut e = sha512_end(st, h)
    mut e = ed25519_reduce(w, k, h, 64)
    // [S]B - [k]A must be R
    let t: [i64] = ed25519_fe(w, 0)
    mut e = ed25519_set(t, 0)
    mut e = ed25519_sub_fe(ed25519_at(pa), t, ed25519_at(pa))
    mut e = ed25519_set(t, 0)
    mut e = ed25519_sub_fe(ed25519_at(pa + 240), t, ed25519_at(pa + 240))
    let ka: i64 = ed25519_pt(w, 2)
    mut e = ed25519_mul(w, ka, k, pa)
    mut e = ed25519_mul(w, pa, sig + 32, w + 3568)
    mut e = ed25519_add(w, pa, pa, ka)
    mut e = ed25519_encode(w, enc, pa)
    mut r = ed25519_equal(enc, sig, 32)
}

// --- with slices ---

// The public key (32 bytes) of the secret of 32 bytes: 0, or -1 when a
// slice is too short.
fn ed25519_public(pk: [u8], secret: [u8]) (r: i64) secret secret {
    mut r = -1
    if pk.len >= 32 && secret.len == 32 {
        mut r = ed25519_public_at(pk.ptr, secret.ptr)
    }
}

// The signature (64 bytes) of message: 0, or -1 when a slice is too short.
fn ed25519_sign(sig: [u8], secret: [u8], message: [u8]) (r: i64) secret secret {
    mut r = -1
    if sig.len >= 64 && secret.len == 32 {
        mut r = ed25519_sign_at(sig.ptr, secret.ptr, message.ptr, 0, message.ptr, message.len)
    }
}

// 1 when sig is a signature of message by the key pk, else 0.
fn ed25519_verify(pk: [u8], message: [u8], sig: [u8]) (r: i64) {
    mut r = 0
    if pk.len == 32 && sig.len == 64 {
        mut r = ed25519_verify_at(pk.ptr, message.ptr, 0, message.ptr, message.len, sig.ptr)
    }
}

// The signature and the public key (32 bytes) of the secret at once: as
// ed25519_sign and ed25519_public, with one multiplication of the base
// point less.  0, or -1 when a slice is too short.
fn ed25519_sign_pk(sig: [u8], pk: [u8], secret: [u8], message: [u8]) (r: i64) secret secret {
    mut r = -1
    if sig.len >= 64 && pk.len >= 32 && secret.len == 32 {
        mut r = ed25519_sign_pk_at(sig.ptr, pk.ptr, secret.ptr, message.ptr, 0, message.ptr, message.len)
    }
}

// The same for the message a || m.
fn ed25519_sign2_pk(sig: [u8], pk: [u8], secret: [u8], a: [u8], m: [u8]) (r: i64) secret secret {
    mut r = -1
    if sig.len >= 64 && pk.len >= 32 && secret.len == 32 {
        mut r = ed25519_sign_pk_at(sig.ptr, pk.ptr, secret.ptr, a.ptr, a.len, m.ptr, m.len)
    }
}

// The same for the message a || m.
fn ed25519_sign2(sig: [u8], secret: [u8], a: [u8], m: [u8]) (r: i64) secret secret {
    mut r = -1
    if sig.len >= 64 && secret.len == 32 {
        mut r = ed25519_sign_at(sig.ptr, secret.ptr, a.ptr, a.len, m.ptr, m.len)
    }
}

fn ed25519_verify2(pk: [u8], a: [u8], m: [u8], sig: [u8]) (r: i64) {
    mut r = 0
    if pk.len == 32 && sig.len == 64 {
        mut r = ed25519_verify_at(pk.ptr, a.ptr, a.len, m.ptr, m.len, sig.ptr)
    }
}
