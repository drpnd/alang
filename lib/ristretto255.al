// lib/ristretto255.al: the group ristretto255 (RFC 9496): a group of prime
// order l built on edwards25519, whose elements have one encoding of 32
// bytes, so that the cofactor of the curve cannot be used against a
// protocol (lib/zkp.al stands on it).
//
//   let c: i64 = r255_new()                  // the constants (read only:
//                                            // threads may share them)
//   let p: i64 = r255_point_new(c)           // a point, 320 bytes
//   let k: i64 = r255_sc_new(c)              // a scalar mod l, 80 bytes
//   let e: i64 = r255_sc_from_bytes(c, k, bytes, n)   // n bytes (up to
//                                                     // 64) little-endian
//   mut e = r255_mul(c, p, r255_base(c), k)  // p = k B, in a time that does
//                                            // not depend on k
//   mut e = r255_encode(c, out32, p)
//   mut e = r255_decode(c, p, in32)          // 0, or -1 for bytes that are
//                                            // no element
//   mut e = r255_derive(c, p, in64)          // the element of 64 uniform
//                                            // bytes (4.3.4)
//   r255_free(c)
//
// Field elements are those of X25519 in lib/secure.al (10 digits, kernels
// whose time does not depend on the numbers); points are extended
// coordinates (X : Y : Z : T) of edwards25519, added with the complete
// formulas of Hisil, Wong, Carter and Dawson; scalars modulo l are 10
// digits of 26 bits in the form of Montgomery (kernels written by
// lib/tests/bls12381_gen.py).  r255_msm, a sum of products, chooses the
// multiples of each point in windows of 4 bits with masks; scalars are
// marked secret.  Encoding, decoding, equality and the derivation of
// elements follow section 4 of RFC 9496 with masks; whether bytes are an
// element is public.
//
// Checked by lib/tests/ristretto255_check.py against the vectors of RFC
// 9496 and a second implementation in Python (ristretto255_ref.py).
//
// Import it as import "lib/ristretto255.al" (it imports lib/secure.al).

import "lib/secure.al"

const R255_FE = 80          // a field element
const R255_PT = 320         // a point: X, Y, Z, T
const R255_SC = 80          // a scalar
// the context: constants at these byte offsets
const R255_D = 0
const R255_D2 = 80
const R255_SQRT_M1 = 160
const R255_SQRT_AD1 = 240
const R255_INVSQRT_AMD = 320
const R255_ONE_MINUS_D2 = 400
const R255_D_MINUS_ONE2 = 480
const R255_BASE = 560       // the generator, 320 bytes
const R255_L = 880          // the 10 digits of l
const R255_R2L = 960        // 2^520 mod l
const R255_R3L = 1040       // 2^780 mod l
const R255_ONEL = 1120      // 1 as a scalar: 2^260 mod l
const R255_LM2 = 1200       // l - 2, four words of 64 bits
const R255_SIZE = 1232

// >>> kernels written by lib/tests/bls12381_gen.py (do not edit)
// h = f g / 2^260 modulo l (Montgomery's product), in the order of the
// columns of the product: column k adds the products f_i g_j and u_i m_j
// with i + j = k and takes the multiple u_k of l that makes it 0 modulo
// 2^26 (k below 10), or gives digit k - 10 of the result.  f below
// 2^260, g below l; h below l, chosen with a mask.  h may be f or g.
kernel fn r255_mont_l(h: [i64], f: [i64], g: [i64]) (r: i64) {
    let f0: i64 = f[0]
    let f1: i64 = f[1]
    let f2: i64 = f[2]
    let f3: i64 = f[3]
    let f4: i64 = f[4]
    let f5: i64 = f[5]
    let f6: i64 = f[6]
    let f7: i64 = f[7]
    let f8: i64 = f[8]
    let f9: i64 = f[9]
    let g0: i64 = g[0]
    let g1: i64 = g[1]
    let g2: i64 = g[2]
    let g3: i64 = g[3]
    let g4: i64 = g[4]
    let g5: i64 = g[5]
    let g6: i64 = g[6]
    let g7: i64 = g[7]
    let g8: i64 = g[8]
    let g9: i64 = g[9]
    let acc: i64 = 0
    let c: i64 = 0
    let u0: i64 = 0
    let u1: i64 = 0
    let u2: i64 = 0
    let u3: i64 = 0
    let u4: i64 = 0
    let u5: i64 = 0
    let u6: i64 = 0
    let u7: i64 = 0
    let u8: i64 = 0
    let u9: i64 = 0
    let d0: i64 = 0
    let d1: i64 = 0
    let d2: i64 = 0
    let d3: i64 = 0
    let d4: i64 = 0
    let d5: i64 = 0
    let d6: i64 = 0
    let d7: i64 = 0
    let d8: i64 = 0
    let d9: i64 = 0
    mut acc = c + f0 * g0
    mut u0 = (acc * 39091739) & 67108863
    mut acc = acc + u0 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g1
    mut acc = acc + f1 * g0
    mut acc = acc + u0 * 10012311
    mut u1 = (acc * 39091739) & 67108863
    mut acc = acc + u1 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g2
    mut acc = acc + f1 * g1
    mut acc = acc + f2 * g0
    mut acc = acc + u0 * 30238081
    mut acc = acc + u1 * 10012311
    mut u2 = (acc * 39091739) & 67108863
    mut acc = acc + u2 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g3
    mut acc = acc + f1 * g2
    mut acc = acc + f2 * g1
    mut acc = acc + f3 * g0
    mut acc = acc + u0 * 58362846
    mut acc = acc + u1 * 30238081
    mut acc = acc + u2 * 10012311
    mut u3 = (acc * 39091739) & 67108863
    mut acc = acc + u3 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g4
    mut acc = acc + f1 * g3
    mut acc = acc + f2 * g2
    mut acc = acc + f3 * g1
    mut acc = acc + f4 * g0
    mut acc = acc + u0 * 1367801
    mut acc = acc + u1 * 58362846
    mut acc = acc + u2 * 30238081
    mut acc = acc + u3 * 10012311
    mut u4 = (acc * 39091739) & 67108863
    mut acc = acc + u4 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g5
    mut acc = acc + f1 * g4
    mut acc = acc + f2 * g3
    mut acc = acc + f3 * g2
    mut acc = acc + f4 * g1
    mut acc = acc + f5 * g0
    mut acc = acc + u1 * 1367801
    mut acc = acc + u2 * 58362846
    mut acc = acc + u3 * 30238081
    mut acc = acc + u4 * 10012311
    mut u5 = (acc * 39091739) & 67108863
    mut acc = acc + u5 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g6
    mut acc = acc + f1 * g5
    mut acc = acc + f2 * g4
    mut acc = acc + f3 * g3
    mut acc = acc + f4 * g2
    mut acc = acc + f5 * g1
    mut acc = acc + f6 * g0
    mut acc = acc + u2 * 1367801
    mut acc = acc + u3 * 58362846
    mut acc = acc + u4 * 30238081
    mut acc = acc + u5 * 10012311
    mut u6 = (acc * 39091739) & 67108863
    mut acc = acc + u6 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g7
    mut acc = acc + f1 * g6
    mut acc = acc + f2 * g5
    mut acc = acc + f3 * g4
    mut acc = acc + f4 * g3
    mut acc = acc + f5 * g2
    mut acc = acc + f6 * g1
    mut acc = acc + f7 * g0
    mut acc = acc + u3 * 1367801
    mut acc = acc + u4 * 58362846
    mut acc = acc + u5 * 30238081
    mut acc = acc + u6 * 10012311
    mut u7 = (acc * 39091739) & 67108863
    mut acc = acc + u7 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g8
    mut acc = acc + f1 * g7
    mut acc = acc + f2 * g6
    mut acc = acc + f3 * g5
    mut acc = acc + f4 * g4
    mut acc = acc + f5 * g3
    mut acc = acc + f6 * g2
    mut acc = acc + f7 * g1
    mut acc = acc + f8 * g0
    mut acc = acc + u4 * 1367801
    mut acc = acc + u5 * 58362846
    mut acc = acc + u6 * 30238081
    mut acc = acc + u7 * 10012311
    mut u8 = (acc * 39091739) & 67108863
    mut acc = acc + u8 * 16110573
    mut c = acc >> 26
    mut acc = c + f0 * g9
    mut acc = acc + f1 * g8
    mut acc = acc + f2 * g7
    mut acc = acc + f3 * g6
    mut acc = acc + f4 * g5
    mut acc = acc + f5 * g4
    mut acc = acc + f6 * g3
    mut acc = acc + f7 * g2
    mut acc = acc + f8 * g1
    mut acc = acc + f9 * g0
    mut acc = acc + u0 * 262144
    mut acc = acc + u5 * 1367801
    mut acc = acc + u6 * 58362846
    mut acc = acc + u7 * 30238081
    mut acc = acc + u8 * 10012311
    mut u9 = (acc * 39091739) & 67108863
    mut acc = acc + u9 * 16110573
    mut c = acc >> 26
    mut acc = c + f1 * g9
    mut acc = acc + f2 * g8
    mut acc = acc + f3 * g7
    mut acc = acc + f4 * g6
    mut acc = acc + f5 * g5
    mut acc = acc + f6 * g4
    mut acc = acc + f7 * g3
    mut acc = acc + f8 * g2
    mut acc = acc + f9 * g1
    mut acc = acc + u1 * 262144
    mut acc = acc + u6 * 1367801
    mut acc = acc + u7 * 58362846
    mut acc = acc + u8 * 30238081
    mut acc = acc + u9 * 10012311
    mut d0 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f2 * g9
    mut acc = acc + f3 * g8
    mut acc = acc + f4 * g7
    mut acc = acc + f5 * g6
    mut acc = acc + f6 * g5
    mut acc = acc + f7 * g4
    mut acc = acc + f8 * g3
    mut acc = acc + f9 * g2
    mut acc = acc + u2 * 262144
    mut acc = acc + u7 * 1367801
    mut acc = acc + u8 * 58362846
    mut acc = acc + u9 * 30238081
    mut d1 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f3 * g9
    mut acc = acc + f4 * g8
    mut acc = acc + f5 * g7
    mut acc = acc + f6 * g6
    mut acc = acc + f7 * g5
    mut acc = acc + f8 * g4
    mut acc = acc + f9 * g3
    mut acc = acc + u3 * 262144
    mut acc = acc + u8 * 1367801
    mut acc = acc + u9 * 58362846
    mut d2 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f4 * g9
    mut acc = acc + f5 * g8
    mut acc = acc + f6 * g7
    mut acc = acc + f7 * g6
    mut acc = acc + f8 * g5
    mut acc = acc + f9 * g4
    mut acc = acc + u4 * 262144
    mut acc = acc + u9 * 1367801
    mut d3 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f5 * g9
    mut acc = acc + f6 * g8
    mut acc = acc + f7 * g7
    mut acc = acc + f8 * g6
    mut acc = acc + f9 * g5
    mut acc = acc + u5 * 262144
    mut d4 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f6 * g9
    mut acc = acc + f7 * g8
    mut acc = acc + f8 * g7
    mut acc = acc + f9 * g6
    mut acc = acc + u6 * 262144
    mut d5 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f7 * g9
    mut acc = acc + f8 * g8
    mut acc = acc + f9 * g7
    mut acc = acc + u7 * 262144
    mut d6 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f8 * g9
    mut acc = acc + f9 * g8
    mut acc = acc + u8 * 262144
    mut d7 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f9 * g9
    mut acc = acc + u9 * 262144
    mut d8 = acc & 67108863
    mut c = acc >> 26
    mut d9 = c
    // minus the modulus where that is not below 0
    let b: i64 = 0
    let v0: i64 = d0 - 16110573 - b
    mut b = (v0 >> 26) & 1
    let v1: i64 = d1 - 10012311 - b
    mut b = (v1 >> 26) & 1
    let v2: i64 = d2 - 30238081 - b
    mut b = (v2 >> 26) & 1
    let v3: i64 = d3 - 58362846 - b
    mut b = (v3 >> 26) & 1
    let v4: i64 = d4 - 1367801 - b
    mut b = (v4 >> 26) & 1
    let v5: i64 = d5 - 0 - b
    mut b = (v5 >> 26) & 1
    let v6: i64 = d6 - 0 - b
    mut b = (v6 >> 26) & 1
    let v7: i64 = d7 - 0 - b
    mut b = (v7 >> 26) & 1
    let v8: i64 = d8 - 0 - b
    mut b = (v8 >> 26) & 1
    let v9: i64 = d9 - 262144 - b
    mut b = (v9 >> 26) & 1
    let keep: i64 = 0 - b
    mut h[0] = (v0 & 67108863) ^ (((v0 & 67108863) ^ d0) & keep)
    mut h[1] = (v1 & 67108863) ^ (((v1 & 67108863) ^ d1) & keep)
    mut h[2] = (v2 & 67108863) ^ (((v2 & 67108863) ^ d2) & keep)
    mut h[3] = (v3 & 67108863) ^ (((v3 & 67108863) ^ d3) & keep)
    mut h[4] = (v4 & 67108863) ^ (((v4 & 67108863) ^ d4) & keep)
    mut h[5] = (v5 & 67108863) ^ (((v5 & 67108863) ^ d5) & keep)
    mut h[6] = (v6 & 67108863) ^ (((v6 & 67108863) ^ d6) & keep)
    mut h[7] = (v7 & 67108863) ^ (((v7 & 67108863) ^ d7) & keep)
    mut h[8] = (v8 & 67108863) ^ (((v8 & 67108863) ^ d8) & keep)
    mut h[9] = (v9 & 67108863) ^ (((v9 & 67108863) ^ d9) & keep)
    mut r = 0
}

// h = f + g (k 1) or f - g (k -1) modulo l, f and g below l.  h may
// be f or g.
kernel fn r255_add_l(h: [i64], f: [i64], g: [i64], k: i64) (r: i64) {
    // f + g, or f - g + the modulus: from 0 to twice it
    let back: i64 = 0 - ((1 - k) >> 1)
    let c: i64 = 0
    let w0: i64 = f[0] + k * g[0] + (16110573 & back) + c
    let d0: i64 = w0 & 67108863
    mut c = w0 >> 26
    let w1: i64 = f[1] + k * g[1] + (10012311 & back) + c
    let d1: i64 = w1 & 67108863
    mut c = w1 >> 26
    let w2: i64 = f[2] + k * g[2] + (30238081 & back) + c
    let d2: i64 = w2 & 67108863
    mut c = w2 >> 26
    let w3: i64 = f[3] + k * g[3] + (58362846 & back) + c
    let d3: i64 = w3 & 67108863
    mut c = w3 >> 26
    let w4: i64 = f[4] + k * g[4] + (1367801 & back) + c
    let d4: i64 = w4 & 67108863
    mut c = w4 >> 26
    let w5: i64 = f[5] + k * g[5] + (0 & back) + c
    let d5: i64 = w5 & 67108863
    mut c = w5 >> 26
    let w6: i64 = f[6] + k * g[6] + (0 & back) + c
    let d6: i64 = w6 & 67108863
    mut c = w6 >> 26
    let w7: i64 = f[7] + k * g[7] + (0 & back) + c
    let d7: i64 = w7 & 67108863
    mut c = w7 >> 26
    let w8: i64 = f[8] + k * g[8] + (0 & back) + c
    let d8: i64 = w8 & 67108863
    mut c = w8 >> 26
    let w9: i64 = f[9] + k * g[9] + (262144 & back) + c
    let d9: i64 = w9 & 67108863
    mut c = w9 >> 26
    // minus the modulus where that is not below 0
    let b: i64 = 0
    let v0: i64 = d0 - 16110573 - b
    mut b = (v0 >> 26) & 1
    let v1: i64 = d1 - 10012311 - b
    mut b = (v1 >> 26) & 1
    let v2: i64 = d2 - 30238081 - b
    mut b = (v2 >> 26) & 1
    let v3: i64 = d3 - 58362846 - b
    mut b = (v3 >> 26) & 1
    let v4: i64 = d4 - 1367801 - b
    mut b = (v4 >> 26) & 1
    let v5: i64 = d5 - 0 - b
    mut b = (v5 >> 26) & 1
    let v6: i64 = d6 - 0 - b
    mut b = (v6 >> 26) & 1
    let v7: i64 = d7 - 0 - b
    mut b = (v7 >> 26) & 1
    let v8: i64 = d8 - 0 - b
    mut b = (v8 >> 26) & 1
    let v9: i64 = d9 - 262144 - b
    mut b = (v9 >> 26) & 1
    let keep: i64 = 0 - b
    mut h[0] = (v0 & 67108863) ^ (((v0 & 67108863) ^ d0) & keep)
    mut h[1] = (v1 & 67108863) ^ (((v1 & 67108863) ^ d1) & keep)
    mut h[2] = (v2 & 67108863) ^ (((v2 & 67108863) ^ d2) & keep)
    mut h[3] = (v3 & 67108863) ^ (((v3 & 67108863) ^ d3) & keep)
    mut h[4] = (v4 & 67108863) ^ (((v4 & 67108863) ^ d4) & keep)
    mut h[5] = (v5 & 67108863) ^ (((v5 & 67108863) ^ d5) & keep)
    mut h[6] = (v6 & 67108863) ^ (((v6 & 67108863) ^ d6) & keep)
    mut h[7] = (v7 & 67108863) ^ (((v7 & 67108863) ^ d7) & keep)
    mut h[8] = (v8 & 67108863) ^ (((v8 & 67108863) ^ d8) & keep)
    mut h[9] = (v9 & 67108863) ^ (((v9 & 67108863) ^ d9) & keep)
    mut r = 0
}
// <<<

// h = f where bit is 1, over the length of h
kernel fn r255_cmov_k(h: [i64], f: [i64], bit: i64) (r: i64) {
    let mask: i64 = 0 - bit
    let i: i64 = 0
    while i < h.len {
        mut h[i] = h[i] ^ ((h[i] ^ f[i]) & mask)
        mut i = i + 1
    }
    mut r = 0
}

// 1 when f and g hold the same words
kernel fn r255_same_k(f: [i64], g: [i64]) (r: i64) {
    let d: i64 = 0
    let i: i64 = 0
    while i < f.len {
        mut d = d | (f[i] ^ g[i])
        mut i = i + 1
    }
    mut r = 1 - (((d | (0 - d)) >> 63) & 1)
}

// The borrow of f - g over digits of 26 bits: 1 when f is below g.
kernel fn r255_below_k(f: [i64], g: [i64]) (r: i64) {
    let b: i64 = 0
    let i: i64 = 0
    while i < f.len {
        mut b = ((f[i] - g[i] - b) >> 26) & 1
        mut i = i + 1
    }
    mut r = b
}

// --- the field: 2^255 - 19 -------------------------------------------------

fn r255_v(a: i64) (r: [i64]) {
    mut r = view([i64], a, 10)
}

fn r255_fmul(h: i64, f: i64, g: i64) (r: i64) {
    let t: i64 = __alloca(R255_FE)
    mut r = x25519_mul(r255_v(h), r255_v(f), r255_v(g), r255_v(t))
}

fn r255_fadd(h: i64, f: i64, g: i64) (r: i64) {
    mut r = x25519_add(r255_v(h), r255_v(f), r255_v(g), 1)
    mut r = x25519_carry(r255_v(h), r255_v(h))
}

fn r255_fsub(h: i64, f: i64, g: i64) (r: i64) {
    mut r = x25519_add(r255_v(h), r255_v(f), r255_v(g), 0 - 1)
    mut r = x25519_carry(r255_v(h), r255_v(h))
}

fn r255_fset(h: i64, v: i64) (r: i64) {
    for i in 0..10 {
        __mem_store(h + i * 8, 0)
    }
    __mem_store(h, v)
    mut r = 0
}

fn r255_fcopy(h: i64, f: i64) (r: i64) {
    for i in 0..10 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn r255_fneg(h: i64, f: i64) (r: i64) {
    let z: i64 = __alloca(R255_FE)
    mut r = r255_fset(z, 0)
    mut r = r255_fsub(h, z, f)
}

fn r255_fcmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = r255_cmov_k(r255_v(h), r255_v(f), bit)
}

// f to the power 2^n
fn r255_fsqn(h: i64, f: i64, n: i64) (r: i64) {
    let t: i64 = __alloca(R255_FE)
    mut r = x25519_squares(r255_v(h), r255_v(f), n, r255_v(t))
}

// The 32 bytes of f, reduced, at out (f is not changed).
fn r255_fbytes(out: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(R255_FE)
    mut r = r255_fcopy(t, f)
    mut r = x25519_write(r255_v(t), view([u8], out, 32))
}

// 1 when f is 0
fn r255_fis_zero(f: i64) (r: i64) {
    let b: i64 = __alloca(32)
    mut r = r255_fbytes(b, f)
    let d: i64 = 0
    for i in 0..32 {
        mut d = d | __byte_load(b, i)
    }
    mut r = 1 & ((d - 1) >> 8)
}

// 1 when f is negative: its lowest bit, reduced (IS_NEGATIVE)
fn r255_fis_neg(f: i64) (r: i64) {
    let b: i64 = __alloca(32)
    mut r = r255_fbytes(b, f)
    mut r = __byte_load(b, 0) & 1
}

// 1 when f and g are the same number
fn r255_feq(f: i64, g: i64) (r: i64) {
    let t: i64 = __alloca(R255_FE)
    mut r = r255_fsub(t, f, g)
    mut r = r255_fis_zero(t)
}

// h = |f| (CT_ABS): -f where f is negative
fn r255_fabs(h: i64, f: i64) (r: i64) {
    let n: i64 = __alloca(R255_FE)
    mut r = r255_fneg(n, f)
    mut r = r255_fcopy(h, f)
    mut r = r255_fcmov(h, n, r255_fis_neg(f))
}

// h = z^(2^252 - 3) = z^((p - 5) / 8)
fn r255_pow22523(h: i64, z: i64) (r: i64) {
    let a: i64 = __alloca(R255_FE)
    let b: i64 = __alloca(R255_FE)
    let c: i64 = __alloca(R255_FE)
    let t11: i64 = __alloca(R255_FE)
    mut r = r255_fsqn(a, z, 1)          // z^2
    mut r = r255_fsqn(b, a, 2)          // z^8
    mut r = r255_fmul(b, z, b)          // z^9
    mut r = r255_fmul(t11, a, b)        // z^11
    mut r = r255_fsqn(a, t11, 1)        // z^22
    mut r = r255_fmul(b, b, a)          // 2^5 - 1
    mut r = r255_fsqn(a, b, 5)
    mut r = r255_fmul(b, a, b)          // 2^10 - 1
    mut r = r255_fsqn(a, b, 10)
    mut r = r255_fmul(a, a, b)          // 2^20 - 1
    mut r = r255_fsqn(c, a, 20)
    mut r = r255_fmul(a, c, a)          // 2^40 - 1
    mut r = r255_fsqn(a, a, 10)
    mut r = r255_fmul(b, a, b)          // 2^50 - 1
    mut r = r255_fsqn(a, b, 50)
    mut r = r255_fmul(a, a, b)          // 2^100 - 1
    mut r = r255_fsqn(c, a, 100)
    mut r = r255_fmul(a, c, a)          // 2^200 - 1
    mut r = r255_fsqn(a, a, 50)
    mut r = r255_fmul(a, a, b)          // 2^250 - 1
    mut r = r255_fsqn(a, a, 2)          // 2^252 - 4
    mut r = r255_fmul(h, a, z)          // 2^252 - 3
}

// SQRT_RATIO_M1 (RFC 9496, 4.2): h = the nonnegative root of u / v (or of
// SQRT_M1 u / v when that is no square); 1 when u / v was a square.
fn r255_sqrt_ratio(c: i64, h: i64, u: i64, v: i64) (r: i64) {
    let v3: i64 = __alloca(R255_FE)
    let v7: i64 = __alloca(R255_FE)
    let t: i64 = __alloca(R255_FE)
    let rr: i64 = __alloca(R255_FE)
    let chk: i64 = __alloca(R255_FE)
    let nu: i64 = __alloca(R255_FE)
    // r = (u v^3) (u v^7)^((p - 5) / 8)
    mut r = r255_fmul(v3, v, v)
    mut r = r255_fmul(v3, v3, v)
    mut r = r255_fmul(v7, v3, v3)
    mut r = r255_fmul(v7, v7, v)
    mut r = r255_fmul(t, u, v7)
    mut r = r255_pow22523(t, t)
    mut r = r255_fmul(rr, u, v3)
    mut r = r255_fmul(rr, rr, t)
    // check = v r^2
    mut r = r255_fmul(chk, rr, rr)
    mut r = r255_fmul(chk, chk, v)
    let correct: i64 = r255_feq(chk, u)
    mut r = r255_fneg(nu, u)
    let flipped: i64 = r255_feq(chk, nu)
    mut r = r255_fmul(nu, nu, c + R255_SQRT_M1)
    let flipped_i: i64 = r255_feq(chk, nu)
    mut r = r255_fmul(t, rr, c + R255_SQRT_M1)
    mut r = r255_fcmov(rr, t, flipped | flipped_i)
    mut r = r255_fabs(h, rr)
    mut r = correct | flipped
}

// The field element of the 32 bytes of hex s (little-endian) at h.
fn r255_fe_hex(h: i64, s: string) (r: i64) {
    let b: [u8] = make([u8], 32)
    for i in 0..32 {
        let hi: i64 = __byte_load(s, 2 * i)
        let lo: i64 = __byte_load(s, 2 * i + 1)
        mut hi = hi - 48 - (39 & (0 - (((57 - hi) >> 63) & 1)))
        mut lo = lo - 48 - (39 & (0 - (((57 - lo) >> 63) & 1)))
        mut b[i] = (hi << 4) | lo
    }
    mut r = x25519_read(r255_v(h), b)
    free(b)
}

// --- points ---------------------------------------------------------------

fn r255_point_new(c: i64) (r: i64) {
    mut r = __malloc(R255_PT)
    let e: i64 = r255_zero(r)
}

fn r255_base(c: i64) (r: i64) {
    mut r = c + R255_BASE
}

// h = the identity (0 : 1 : 1 : 0)
fn r255_zero(h: i64) (r: i64) {
    mut r = r255_fset(h, 0)
    mut r = r255_fset(h + 80, 1)
    mut r = r255_fset(h + 160, 1)
    mut r = r255_fset(h + 240, 0)
}

fn r255_copy(h: i64, f: i64) (r: i64) {
    for i in 0..40 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn r255_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = r255_cmov_k(view([i64], h, 40), view([i64], f, 40), bit)
}

fn r255_neg(c: i64, h: i64, f: i64) (r: i64) {
    mut r = r255_fneg(h, f)
    mut r = r255_fcopy(h + 80, f + 80)
    mut r = r255_fcopy(h + 160, f + 160)
    mut r = r255_fneg(h + 240, f + 240)
}

// h = p + q (Hisil, Wong, Carter and Dawson: complete for edwards25519).
// h may be p or q.
fn r255_add(c: i64, h: i64, p: i64, q: i64) (r: i64) {
    let a: i64 = __alloca(R255_FE)
    let b: i64 = __alloca(R255_FE)
    let cc: i64 = __alloca(R255_FE)
    let d: i64 = __alloca(R255_FE)
    let u: i64 = __alloca(R255_FE)
    let v: i64 = __alloca(R255_FE)
    let e: i64 = __alloca(R255_FE)
    let f: i64 = __alloca(R255_FE)
    let g: i64 = __alloca(R255_FE)
    // A = (Y1 - X1)(Y2 - X2), B = (Y1 + X1)(Y2 + X2)
    mut r = r255_fsub(u, p + 80, p)
    mut r = r255_fsub(v, q + 80, q)
    mut r = r255_fmul(a, u, v)
    mut r = r255_fadd(u, p + 80, p)
    mut r = r255_fadd(v, q + 80, q)
    mut r = r255_fmul(b, u, v)
    // C = 2d T1 T2, D = 2 Z1 Z2
    mut r = r255_fmul(u, p + 240, q + 240)
    mut r = r255_fmul(cc, u, c + R255_D2)
    mut r = r255_fmul(u, p + 160, q + 160)
    mut r = r255_fadd(d, u, u)
    // E = B - A, F = D - C, G = D + C, H = B + A
    mut r = r255_fsub(e, b, a)
    mut r = r255_fsub(f, d, cc)
    mut r = r255_fadd(g, d, cc)
    mut r = r255_fadd(u, b, a)
    // X3 = E F, Y3 = G H, Z3 = F G, T3 = E H
    mut r = r255_fmul(h, e, f)
    mut r = r255_fmul(h + 80, g, u)
    mut r = r255_fmul(h + 160, f, g)
    mut r = r255_fmul(h + 240, e, u)
}

// 1 when p and q are the same element: x1 y2 = y1 x2 or y1 y2 = x1 x2
fn r255_eq(c: i64, p: i64, q: i64) (r: i64) {
    let a: i64 = __alloca(R255_FE)
    let b: i64 = __alloca(R255_FE)
    mut r = r255_fmul(a, p, q + 80)
    mut r = r255_fmul(b, p + 80, q)
    let one: i64 = r255_feq(a, b)
    mut r = r255_fmul(a, p + 80, q + 80)
    mut r = r255_fmul(b, p, q)
    mut r = one | r255_feq(a, b)
}

// The 32 bytes of the element p (RFC 9496, 4.3.2).
fn r255_encode(c: i64, out: i64, p: i64) (r: i64) {
    let x0: i64 = p
    let y0: i64 = p + 80
    let z0: i64 = p + 160
    let t0: i64 = p + 240
    let u1: i64 = __alloca(R255_FE)
    let u2: i64 = __alloca(R255_FE)
    let t: i64 = __alloca(R255_FE)
    let inv: i64 = __alloca(R255_FE)
    let den1: i64 = __alloca(R255_FE)
    let den2: i64 = __alloca(R255_FE)
    let zinv: i64 = __alloca(R255_FE)
    let ix: i64 = __alloca(R255_FE)
    let iy: i64 = __alloca(R255_FE)
    let ench: i64 = __alloca(R255_FE)
    let x: i64 = __alloca(R255_FE)
    let y: i64 = __alloca(R255_FE)
    let one: i64 = __alloca(R255_FE)
    mut r = r255_fadd(u1, z0, y0)
    mut r = r255_fsub(t, z0, y0)
    mut r = r255_fmul(u1, u1, t)
    mut r = r255_fmul(u2, x0, y0)
    mut r = r255_fmul(t, u2, u2)
    mut r = r255_fmul(t, t, u1)
    mut r = r255_fset(one, 1)
    mut r = r255_sqrt_ratio(c, inv, one, t)
    mut r = r255_fmul(den1, inv, u1)
    mut r = r255_fmul(den2, inv, u2)
    mut r = r255_fmul(zinv, den1, den2)
    mut r = r255_fmul(zinv, zinv, t0)
    mut r = r255_fmul(ix, x0, c + R255_SQRT_M1)
    mut r = r255_fmul(iy, y0, c + R255_SQRT_M1)
    mut r = r255_fmul(ench, den1, c + R255_INVSQRT_AMD)
    mut r = r255_fmul(t, t0, zinv)
    let rotate: i64 = r255_fis_neg(t)
    mut r = r255_fcopy(x, x0)
    mut r = r255_fcopy(y, y0)
    mut r = r255_fcmov(x, iy, rotate)
    mut r = r255_fcmov(y, ix, rotate)
    mut r = r255_fcmov(den2, ench, rotate)
    mut r = r255_fmul(t, x, zinv)
    mut r = r255_fneg(ix, y)
    mut r = r255_fcmov(y, ix, r255_fis_neg(t))
    mut r = r255_fsub(t, z0, y)
    mut r = r255_fmul(t, den2, t)
    mut r = r255_fabs(t, t)
    mut r = r255_fbytes(out, t)
}

// The element of the 32 bytes at s into p (RFC 9496, 4.3.1): 0, or -1
// when they are no encoding of an element.
fn r255_decode(c: i64, p: i64, s: i64) (r: i64) {
    let sf: i64 = __alloca(R255_FE)
    let b: i64 = __alloca(32)
    let ss: i64 = __alloca(R255_FE)
    let u1: i64 = __alloca(R255_FE)
    let u2: i64 = __alloca(R255_FE)
    let u22: i64 = __alloca(R255_FE)
    let v: i64 = __alloca(R255_FE)
    let t: i64 = __alloca(R255_FE)
    let inv: i64 = __alloca(R255_FE)
    let dx: i64 = __alloca(R255_FE)
    let dy: i64 = __alloca(R255_FE)
    let one: i64 = __alloca(R255_FE)
    mut r = 0 - 1
    // s below p (the bytes again as they came) and not negative
    let e: i64 = x25519_read(r255_v(sf), view([u8], s, 32))
    mut e = r255_fbytes(b, sf)
    let d: i64 = 0
    for i in 0..32 {
        mut d = d | (__byte_load(b, i) ^ __byte_load(s, i))
    }
    mut d = d | (__byte_load(s, 0) & 1)
    // whether bytes are an element is no secret
    if public(d) != 0 { return }
    mut e = r255_fset(one, 1)
    mut e = r255_fmul(ss, sf, sf)
    mut e = r255_fsub(u1, one, ss)
    mut e = r255_fadd(u2, one, ss)
    mut e = r255_fmul(u22, u2, u2)
    // v = -(D u1^2) - u2^2
    mut e = r255_fmul(v, u1, u1)
    mut e = r255_fmul(v, v, c + R255_D)
    mut e = r255_fneg(v, v)
    mut e = r255_fsub(v, v, u22)
    mut e = r255_fmul(t, v, u22)
    let sq: i64 = r255_sqrt_ratio(c, inv, one, t)
    mut e = r255_fmul(dx, inv, u2)
    mut e = r255_fmul(dy, inv, dx)
    mut e = r255_fmul(dy, dy, v)
    // x = |2 s den_x|, y = u1 den_y, t = x y
    mut e = r255_fadd(t, sf, sf)
    mut e = r255_fmul(t, t, dx)
    mut e = r255_fabs(p, t)
    mut e = r255_fmul(p + 80, u1, dy)
    mut e = r255_fset(p + 160, 1)
    mut e = r255_fmul(p + 240, p, p + 80)
    if public(sq) == 0 || public(r255_fis_neg(p + 240)) == 1 || public(r255_fis_zero(p + 80)) == 1 { return }
    mut r = 0
}

// MAP of RFC 9496 (4.3.4) of the 32 bytes at b into the point h.
fn r255_map(c: i64, h: i64, b: i64) (r: i64) {
    let t: i64 = __alloca(R255_FE)
    let rr: i64 = __alloca(R255_FE)
    let u: i64 = __alloca(R255_FE)
    let v: i64 = __alloca(R255_FE)
    let s: i64 = __alloca(R255_FE)
    let sp: i64 = __alloca(R255_FE)
    let cc: i64 = __alloca(R255_FE)
    let n: i64 = __alloca(R255_FE)
    let w0: i64 = __alloca(R255_FE)
    let w1: i64 = __alloca(R255_FE)
    let w2: i64 = __alloca(R255_FE)
    let w3: i64 = __alloca(R255_FE)
    let one: i64 = __alloca(R255_FE)
    let x: i64 = __alloca(R255_FE)
    // t: the bytes with the top bit masked, modulo p
    mut r = x25519_read(r255_v(t), view([u8], b, 32))
    mut r = r255_fset(one, 1)
    // r = SQRT_M1 t^2, u = (r + 1) ONE_MINUS_D_SQ, v = (-1 - r D)(r + D)
    mut r = r255_fmul(rr, t, t)
    mut r = r255_fmul(rr, rr, c + R255_SQRT_M1)
    mut r = r255_fadd(u, rr, one)
    mut r = r255_fmul(u, u, c + R255_ONE_MINUS_D2)
    mut r = r255_fmul(x, rr, c + R255_D)
    mut r = r255_fadd(x, x, one)
    mut r = r255_fneg(x, x)
    mut r = r255_fadd(v, rr, c + R255_D)
    mut r = r255_fmul(v, x, v)
    let sq: i64 = r255_sqrt_ratio(c, s, u, v)
    // s' = -|s t|; s = s' and c = r where it was no square, else c = -1
    mut r = r255_fmul(sp, s, t)
    mut r = r255_fabs(sp, sp)
    mut r = r255_fneg(sp, sp)
    mut r = r255_fcmov(s, sp, 1 - sq)
    mut r = r255_fneg(cc, one)
    mut r = r255_fcmov(cc, rr, 1 - sq)
    // N = c (r - 1) D_MINUS_ONE_SQ - v
    mut r = r255_fsub(n, rr, one)
    mut r = r255_fmul(n, n, cc)
    mut r = r255_fmul(n, n, c + R255_D_MINUS_ONE2)
    mut r = r255_fsub(n, n, v)
    // w0 = 2 s v, w1 = N SQRT_AD_MINUS_ONE, w2 = 1 - s^2, w3 = 1 + s^2
    mut r = r255_fadd(w0, s, s)
    mut r = r255_fmul(w0, w0, v)
    mut r = r255_fmul(w1, n, c + R255_SQRT_AD1)
    mut r = r255_fmul(x, s, s)
    mut r = r255_fsub(w2, one, x)
    mut r = r255_fadd(w3, one, x)
    mut r = r255_fmul(h, w0, w3)
    mut r = r255_fmul(h + 80, w2, w1)
    mut r = r255_fmul(h + 160, w1, w3)
    mut r = r255_fmul(h + 240, w0, w2)
}

// The element of the 64 bytes at b (MAP of each half, added).
fn r255_derive(c: i64, h: i64, b: i64) (r: i64) {
    let q: i64 = __alloca(R255_PT)
    mut r = r255_map(c, h, b)
    mut r = r255_map(c, q, b + 32)
    mut r = r255_add(c, h, h, q)
}

// --- scalars modulo l -------------------------------------------------------

fn r255_sc_new(c: i64) (r: i64) {
    mut r = __malloc(R255_SC)
    for i in 0..10 {
        __mem_store(r + i * 8, 0)
    }
}

fn r255_sc_mul(c: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = r255_mont_l(view([i64], h, 10), view([i64], f, 10), view([i64], g, 10))
}

fn r255_sc_add(c: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = r255_add_l(view([i64], h, 10), view([i64], f, 10), view([i64], g, 10), 1)
}

fn r255_sc_sub(c: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = r255_add_l(view([i64], h, 10), view([i64], f, 10), view([i64], g, 10), 0 - 1)
}

fn r255_sc_copy(h: i64, f: i64) (r: i64) {
    for i in 0..10 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn r255_sc_zero(h: i64) (r: i64) {
    for i in 0..10 {
        __mem_store(h + i * 8, 0)
    }
    mut r = 0
}

fn r255_sc_one(c: i64, h: i64) (r: i64) {
    mut r = r255_sc_copy(h, c + R255_ONEL)
}

fn r255_sc_neg(c: i64, h: i64, f: i64) (r: i64) {
    let z: i64 = __alloca(R255_SC)
    mut r = r255_sc_zero(z)
    mut r = r255_sc_sub(c, h, z, f)
}

fn r255_sc_eq(f: i64, g: i64) (r: i64) {
    mut r = r255_same_k(view([i64], f, 10), view([i64], g, 10))
}

fn r255_sc_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = r255_cmov_k(view([i64], h, 10), view([i64], f, 10), bit)
}

// h = 1 / f (0 for 0), f^(l - 2), in a time that does not depend on f
fn r255_sc_inv(c: i64, h: i64, f: i64) (r: i64) {
    let a: i64 = __alloca(R255_SC)
    let x: i64 = __alloca(R255_SC)
    mut r = r255_sc_copy(x, f)
    mut r = r255_sc_one(c, a)
    let i: i64 = 252
    while i >= 0 {
        mut r = r255_sc_mul(c, a, a, a)
        if ((__mem_load(c + R255_LM2 + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = r255_sc_mul(c, a, a, x)
        }
        mut i = i - 1
    }
    mut r = r255_sc_copy(h, a)
}

// n bytes little-endian at s as nd digits of 26 bits at h
fn r255_digits(h: i64, nd: i64, s: i64, n: i64) (r: i64) {
    for i in 0..nd {
        __mem_store(h + i * 8, 0)
    }
    for k in 0..n {
        let v: i64 = __byte_load(s, k)
        let bit: i64 = 8 * k
        let d: i64 = bit / 26
        let sh: i64 = bit % 26
        if d < nd {
            __mem_store(h + d * 8, __mem_load(h + d * 8) | ((v << sh) & 67108863))
            if sh > 18 && d + 1 < nd {
                __mem_store(h + d * 8 + 8, __mem_load(h + d * 8 + 8) | (v >> (26 - sh)))
            }
        }
    }
    mut r = 0
}

// The n bytes little-endian at s (at most 64) modulo l into the scalar h.
fn r255_sc_from_bytes(c: i64, h: i64, s: i64, n: i64) (r: i64) {
    let d: i64 = __alloca(160)
    let hi: i64 = __alloca(R255_SC)
    mut r = r255_digits(d, 20, s, n)
    mut r = r255_sc_mul(c, h, d, c + R255_R2L)
    mut r = r255_sc_mul(c, hi, d + 80, c + R255_R3L)
    mut r = r255_sc_add(c, h, h, hi)
    mut r = r255_sc_zero(d)
    mut r = r255_sc_zero(d + 80)
}

// 1 when the 32 bytes little-endian at s are below l
fn r255_sc_canonical(c: i64, s: i64) (r: i64) {
    let d: i64 = __alloca(R255_SC)
    mut r = r255_digits(d, 10, s, 32)
    mut r = r255_below_k(view([i64], d, 10), view([i64], c + R255_L, 10))
}

// f out of the form of Montgomery, as 10 digits at h
fn r255_sc_out(c: i64, h: i64, f: i64) (r: i64) {
    let one: i64 = __alloca(R255_SC)
    mut r = r255_sc_zero(one)
    __mem_store(one, 1)
    mut r = r255_mont_l(view([i64], h, 10), view([i64], f, 10), view([i64], one, 10))
}

// The scalar f as 32 bytes little-endian at out.
fn r255_sc_to_bytes(c: i64, out: i64, f: i64) (r: i64) {
    let d: i64 = __alloca(R255_SC)
    mut r = r255_sc_out(c, d, f)
    for k in 0..32 {
        let bit: i64 = 8 * k
        let i: i64 = bit / 26
        let sh: i64 = bit % 26
        let v: i64 = __mem_load(d + i * 8) >> sh
        if sh > 18 && i < 9 {
            mut v = v | (__mem_load(d + i * 8 + 8) << (26 - sh))
        }
        __byte_store(out, k, v & 255)
    }
    mut r = r255_sc_zero(d)
}

// The small number v (below 2^26) as a scalar.
fn r255_sc_small(c: i64, h: i64, v: i64) (r: i64) {
    mut r = r255_sc_zero(h)
    __mem_store(h, v)
    mut r = r255_sc_mul(c, h, h, c + R255_R2L)
}

// --- products ---------------------------------------------------------------

// h = k1 P1 + ... + kn Pn: n points (320 bytes each) from pts on, n
// scalars (80 bytes each) from ks on; in windows of 4 bits, each multiple
// chosen from all 16 with masks, so the time does not depend on the
// scalars.  h may be one of the points.
fn r255_msm(c: i64, h: i64, pts: i64, ks: *u8, n: i64) (r: i64) secret ks {
    let tab: i64 = __malloc(n * 16 * R255_PT)
    let dig: i64 = __malloc(n * R255_SC)
    let acc: i64 = __alloca(R255_PT)
    let sel: i64 = __alloca(R255_PT)
    for i in 0..n {
        let t: i64 = tab + i * 16 * R255_PT
        mut r = r255_zero(t)
        for j in 1..16 {
            mut r = r255_add(c, t + j * R255_PT, t + (j - 1) * R255_PT, pts + i * R255_PT)
        }
        mut r = r255_sc_out(c, dig + i * R255_SC, ks + i * R255_SC)
    }
    mut r = r255_zero(acc)
    let w: i64 = 63
    while w >= 0 {
        if w < 63 {
            for k in 0..4 {
                mut r = r255_add(c, acc, acc, acc)
            }
        }
        let q: i64 = 4 * w
        let d: i64 = q / 26
        let sh: i64 = q % 26
        for i in 0..n {
            let v: i64 = __mem_load(dig + i * R255_SC + d * 8) >> sh
            if sh > 22 && d < 9 {
                mut v = v | (__mem_load(dig + i * R255_SC + d * 8 + 8) << (26 - sh))
            }
            mut v = v & 15
            let t: i64 = tab + i * 16 * R255_PT
            mut r = r255_copy(sel, t)
            for j in 1..16 {
                let x: i64 = j ^ v
                mut r = r255_cmov(sel, t + j * R255_PT, 1 - (((x | (0 - x)) >> 63) & 1))
            }
            mut r = r255_add(c, acc, acc, sel)
        }
        mut w = w - 1
    }
    mut r = r255_copy(h, acc)
    for i in 0..n * 10 {
        __mem_store(dig + i * 8, 0)
    }
    for i in 0..n * 16 * 40 {
        __mem_store(tab + i * 8, 0)
    }
    __release(dig, n * R255_SC)
    __release(tab, n * 16 * R255_PT)
}

// h = k p, in a time that does not depend on k
fn r255_mul(c: i64, h: i64, p: i64, k: *u8) (r: i64) secret k {
    mut r = r255_msm(c, h, p, k, 1)
}

// --- the context -------------------------------------------------------------

// The hex digits s (big-endian) as n digits of 26 bits at a.
fn r255_hex(a: i64, n: i64, s: string) (r: i64) {
    for i in 0..n {
        __mem_store(a + i * 8, 0)
    }
    let len: i64 = str_len(s)
    for k in 0..len {
        let c: i64 = __byte_load(s, len - 1 - k)
        let v: i64 = c - 48
        if c >= 97 { mut v = c - 87 }
        let bit: i64 = 4 * k
        let d: i64 = bit / 26
        let sh: i64 = bit % 26
        __mem_store(a + d * 8, __mem_load(a + d * 8) | ((v << sh) & 67108863))
        if sh > 22 && d + 1 < n {
            __mem_store(a + d * 8 + 8, __mem_load(a + d * 8 + 8) | (v >> (26 - sh)))
        }
    }
    mut r = 0
}

// A new context (the constants), from the heap; r255_free gives it back.
fn r255_new() (r: i64) {
    let c: i64 = __malloc(R255_SIZE)
    mut r = c
    mut r = r255_fe_hex(c + R255_D, "a3785913ca4deb75abd841414d0a700098e879777940c78c73fe6f2bee6c0352")
    mut r = r255_fe_hex(c + R255_D2, "59f1b226949bd6eb56b183829a14e00030d1f3eef2808e19e7fcdf56dcd90624")
    mut r = r255_fe_hex(c + R255_SQRT_M1, "b0a00e4a271beec478e42fad0618432fa7d7fb3d99004d2b0bdfc14f8024832b")
    mut r = r255_fe_hex(c + R255_SQRT_AD1, "1b2e7b49a0f6977ebd54781b0c8e9daffdd1f531c9fc3c0fac48832bbf316937")
    mut r = r255_fe_hex(c + R255_INVSQRT_AMD, "ea405d80aafdc899be72415a17162f9d40d801fe917bc216a2fcafcf05896c78")
    mut r = r255_fe_hex(c + R255_ONE_MINUS_D2, "76c15f94c1097ce20f355ecd38a1812ce4df70beddab9499d7e0b3b2a8729002")
    mut r = r255_fe_hex(c + R255_D_MINUS_ONE2, "204ded44aa5aad3199191eb02c4a9ed2eb4e9b522fd3dc4c41226cf67ab36859")
    // the generator (its encoding, decoded)
    let b: [u8] = make([u8], 32)
    let e: i64 = 0
    for i in 0..32 {
        let s: string = "e2f2ae0a6abc4e71a884a961c500515f58e30b6aa582dd8db6a65945e08d2d76"
        let hi: i64 = __byte_load(s, 2 * i)
        let lo: i64 = __byte_load(s, 2 * i + 1)
        mut hi = hi - 48 - (39 & (0 - (((57 - hi) >> 63) & 1)))
        mut lo = lo - 48 - (39 & (0 - (((57 - lo) >> 63) & 1)))
        mut b[i] = (hi << 4) | lo
    }
    mut e = r255_decode(c, c + R255_BASE, b.ptr)
    free(b)
    // l, the powers of 2^260 modulo l, l - 2
    mut e = r255_hex(c + R255_L, 10, "1000000000000000000000000000000014def9dea2f79cd65812631a5cf5d3ed")
    mut e = r255_hex(c + R255_R2L, 10, "9411b7c309a3dceec73d217f5be65cb687604d63c715bea69f9d265e952d13b")
    mut e = r255_hex(c + R255_R3L, 10, "b773599cec78065dc6c04ec5b6514d3c593ad71e63305a5534f516a4e30429")
    mut e = r255_hex(c + R255_ONEL, 10, "fffffffffffffffffffffffffffffeb35e51b3bab5ac67e45af48bd6721e6ed")
    __mem_store(c + R255_LM2 + 0, 6346243789798364139)
    __mem_store(c + R255_LM2 + 8, 1503914060200516822)
    __mem_store(c + R255_LM2 + 16, 0)
    __mem_store(c + R255_LM2 + 24, 1152921504606846976)
    mut r = c
}

fn r255_free(c: i64) (r: i64) {
    __release(c, R255_SIZE)
    mut r = 0
}
