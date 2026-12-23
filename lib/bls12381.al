// lib/bls12381.al: the curve BLS12-381: the fields, the groups G1 and G2,
// the pairing, and hashing to G1 (RFC 9380), for the signatures of
// lib/bbs.al.
//
//   let b: i64 = bls_new()                   // a context: the constants
//   let k: i64 = bls_fr_new(b)               // a scalar (mod r)
//   let e: i64 = bls_fr_from_bytes(b, k, bytes)   // big-endian, mod r
//   let pt: i64 = bls_g1_new(b)              // a point of G1
//   mut e = bls_g1_mul(b, pt, bls_g1_base(b), k)  // pt = k G1, in a time
//                                                 // that does not depend
//                                                 // on k
//   mut e = bls_g1_to_bytes(b, out48, pt)    // compressed, 48 bytes
//   mut e = bls_g1_from_bytes(b, pt, in48)   // 0, or -1 for bytes that
//                                            // are no point of G1
//   let one: i64 = bls_pairing_check(b, ps, qs)   // 1 when the product of
//                                                 // the pairings e(ps[i],
//                                                 // qs[i]) is 1
//   bls_free(b)
//
// The same for G2 (bls_g2_*, 96 bytes compressed).  Hashing:
// bls_hash_to_g1(b, pt, msg, dst) is BLS12381G1_XMD:SHA-256_SSWU_RO_, and
// bls_expand_xmd(out, msg, dst) expand_message_xmd with SHA-256.
//
// Numbers.  An element of Fp (p of 381 bits) is 15 digits of 26 bits, the
// lowest first, in the form of Montgomery (times R = 2^390), always below
// p; a scalar of Fr (r of 255 bits, the order of the groups) is 10
// digits, times 2^260.  The kernels below multiply, add, subtract and
// choose with masks in a time that does not depend on the numbers.  Fp2 is
// Fp[u] / (u^2 + 1), Fp6 = Fp2[v] / (v^3 - (1 + u)), Fp12 = Fp6[w] / (w^2
// - v); an element is its two (three) parts one after the other.
//
// Points are projective (X : Y : Z), the point at infinity (0 : 1 : 0),
// added and doubled with the complete formulas of Renes, Costello and
// Batina (2016, algorithms 7 and 9, for a = 0), which need no test of
// the points.  A scalar multiplies in windows of 4 bits whose multiples
// are chosen with masks (bls_g1_msm, bls_g2_msm: a sum of products), so
// the time does not depend on the scalars; scalars are marked secret.
// The pairing is the optimal ate pairing, the Miller loop over the twist
// in projective coordinates and the final exponentiation to exactly
// (p^12 - 1) / r, so that a value is the same as other implementations
// give.  A point read from bytes is checked to lie in its group (r P is
// the point at infinity).
//
// Serialization is that of ZCash, which the BBS draft takes: x
// big-endian (for G2 x1 then x0), and in the top bits of the first byte
// 0x80 compressed, 0x40 the point at infinity, 0x20 y is the larger of y
// and -y.
//
// A context holds the constants that bls_new works out; nothing writes to
// it afterwards (the kernels take their scratch on the stack), so threads
// may share one.  Points, scalars and elements are memory the caller gives
// (bls_g1_new and the others take it from the heap; give it back with
// bls_drop(a, size)): bls_g1_size() is 360 bytes, bls_g2_size() 720,
// bls_fr_size() 80, bls_gt_size() 1440.  The pairing and the reading of
// points take public points: whether bytes are a point, and whether a
// point is the point at infinity, may show in the time.
//
// Checked by lib/tests/bls12381_check.py against a second implementation
// in Python (lib/tests/bls12381_ref.py) and the vectors of RFC 9380.  The
// products of Fp and Fr are kernels that lib/tests/bls12381_gen.py writes
// out.
//
// Import it as import "lib/bls12381.al" (it imports lib/sha256.al).

import "lib/sha256.al"

// The context: constants and scratch, at these byte offsets.
const BLS_P = 0             // the 15 digits of p
const BLS_R = 120           // the 10 digits of r
const BLS_T = 200           // (unused: the kernels take scratch on the
                            // stack, so that no secret comes into the
                            // context)
const BLS_ONE = 520         // 1 in Fp: R mod p
const BLS_R2P = 640         // R^2 mod p
const BLS_R3P = 760         // R^3 mod p
const BLS_ONER = 880        // 1 in Fr: 2^260 mod r
const BLS_R2R = 960         // 2^520 mod r
const BLS_R3R = 1040        // 2^780 mod r
const BLS_B3G1 = 1120       // 3 b of G1: 12
const BLS_B3G2 = 1240       // 3 b' of G2: 12 + 12 u
const BLS_INV2 = 1480       // 1 / 2
const BLS_FROB1 = 1600      // (1 + u)^(e (p - 1) / 6), e = 0 to 5
const BLS_FROB2 = 3040      // (1 + u)^(e (p^2 - 1) / 6)
const BLS_ISO = 4480        // the 53 numbers of the 11-isogeny (RFC 9380,
                            // E.2): x_num 12, x_den 10, y_num 16, y_den 15
const BLS_SSWU = 10840      // A', B', Z, -B' / A', B' / (Z A')
const BLS_G1 = 11440        // the generator of G1
const BLS_G2 = 11800        // the generator of G2
const BLS_EXP = 12520       // exponents, 64-bit words, the lowest first:
                            // p - 2 (6), (p + 1) / 4 (6), (p - 3) / 4 (6),
                            // (p - 1) / 2 (6), r - 2 (4), (x - 1)^2 / 3 (2),
                            // r (4)
const BLS_PSI = 12792       // beta (a cube root of 1, for G1), and the two
                            // numbers of Fp2 of psi (for G2)
const BLS_X2 = 13392        // x^2, two words
const BLS_SIZE = 13408

const BLS_FE = 120          // the bytes of an element of Fp
const BLS_FE2 = 240         // Fp2
const BLS_FE6 = 720         // Fp6
const BLS_FE12 = 1440       // Fp12
const BLS_FR = 80           // a scalar
const BLS_X = 0xd201000000010000    // -x, the seed of the curve
const BLS_H_EFF = 0xd201000000010001    // the cofactor of hashing to G1

// --- kernels ------------------------------------------------------------

// >>> kernels written by lib/tests/bls12381_gen.py (do not edit)
// h = f g / 2^390 modulo p (Montgomery's product), in the order of the
// columns of the product: column k adds the products f_i g_j and u_i m_j
// with i + j = k and takes the multiple u_k of p that makes it 0 modulo
// 2^26 (k below 15), or gives digit k - 15 of the result.  f below
// 2^390, g below p; h below p, chosen with a mask.  h may be f or g.
kernel fn bls_mont_p(h: [i64], f: [i64], g: [i64]) (r: i64) {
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
    let f10: i64 = f[10]
    let f11: i64 = f[11]
    let f12: i64 = f[12]
    let f13: i64 = f[13]
    let f14: i64 = f[14]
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
    let g10: i64 = g[10]
    let g11: i64 = g[11]
    let g12: i64 = g[12]
    let g13: i64 = g[13]
    let g14: i64 = g[14]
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
    let u10: i64 = 0
    let u11: i64 = 0
    let u12: i64 = 0
    let u13: i64 = 0
    let u14: i64 = 0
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
    let d10: i64 = 0
    let d11: i64 = 0
    let d12: i64 = 0
    let d13: i64 = 0
    let d14: i64 = 0
    mut acc = c + f0 * g0
    mut u0 = (acc * 66912253) & 67108863
    mut acc = acc + u0 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g1
    mut acc = acc + f1 * g0
    mut acc = acc + u0 * 62914559
    mut u1 = (acc * 66912253) & 67108863
    mut acc = acc + u1 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g2
    mut acc = acc + f1 * g1
    mut acc = acc + f2 * g0
    mut acc = acc + u0 * 67107743
    mut acc = acc + u1 * 62914559
    mut u2 = (acc * 66912253) & 67108863
    mut acc = acc + u2 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g3
    mut acc = acc + f1 * g2
    mut acc = acc + f2 * g1
    mut acc = acc + f3 * g0
    mut acc = acc + u0 * 66766159
    mut acc = acc + u1 * 67107743
    mut acc = acc + u2 * 62914559
    mut u3 = (acc * 66912253) & 67108863
    mut acc = acc + u3 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g4
    mut acc = acc + f1 * g3
    mut acc = acc + f2 * g2
    mut acc = acc + f3 * g1
    mut acc = acc + f4 * g0
    mut acc = acc + u0 * 2010111
    mut acc = acc + u1 * 66766159
    mut acc = acc + u2 * 67107743
    mut acc = acc + u3 * 62914559
    mut u4 = (acc * 66912253) & 67108863
    mut acc = acc + u4 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g5
    mut acc = acc + f1 * g4
    mut acc = acc + f2 * g3
    mut acc = acc + f3 * g2
    mut acc = acc + f4 * g1
    mut acc = acc + f5 * g0
    mut acc = acc + u0 * 28065161
    mut acc = acc + u1 * 2010111
    mut acc = acc + u2 * 66766159
    mut acc = acc + u3 * 67107743
    mut acc = acc + u4 * 62914559
    mut u5 = (acc * 66912253) & 67108863
    mut acc = acc + u5 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g6
    mut acc = acc + f1 * g5
    mut acc = acc + f2 * g4
    mut acc = acc + f3 * g3
    mut acc = acc + f4 * g2
    mut acc = acc + f5 * g1
    mut acc = acc + f6 * g0
    mut acc = acc + u0 * 51194383
    mut acc = acc + u1 * 28065161
    mut acc = acc + u2 * 2010111
    mut acc = acc + u3 * 66766159
    mut acc = acc + u4 * 67107743
    mut acc = acc + u5 * 62914559
    mut u6 = (acc * 66912253) & 67108863
    mut acc = acc + u6 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g7
    mut acc = acc + f1 * g6
    mut acc = acc + f2 * g5
    mut acc = acc + f3 * g4
    mut acc = acc + f4 * g3
    mut acc = acc + f5 * g2
    mut acc = acc + f6 * g1
    mut acc = acc + f7 * g0
    mut acc = acc + u0 * 4914588
    mut acc = acc + u1 * 51194383
    mut acc = acc + u2 * 28065161
    mut acc = acc + u3 * 2010111
    mut acc = acc + u4 * 66766159
    mut acc = acc + u5 * 67107743
    mut acc = acc + u6 * 62914559
    mut u7 = (acc * 66912253) & 67108863
    mut acc = acc + u7 * 67087019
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
    mut acc = acc + u0 * 59044741
    mut acc = acc + u1 * 4914588
    mut acc = acc + u2 * 51194383
    mut acc = acc + u3 * 28065161
    mut acc = acc + u4 * 2010111
    mut acc = acc + u5 * 66766159
    mut acc = acc + u6 * 67107743
    mut acc = acc + u7 * 62914559
    mut u8 = (acc * 66912253) & 67108863
    mut acc = acc + u8 * 67087019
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
    mut acc = acc + u0 * 31006162
    mut acc = acc + u1 * 59044741
    mut acc = acc + u2 * 4914588
    mut acc = acc + u3 * 51194383
    mut acc = acc + u4 * 28065161
    mut acc = acc + u5 * 2010111
    mut acc = acc + u6 * 66766159
    mut acc = acc + u7 * 67107743
    mut acc = acc + u8 * 62914559
    mut u9 = (acc * 66912253) & 67108863
    mut acc = acc + u9 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g10
    mut acc = acc + f1 * g9
    mut acc = acc + f2 * g8
    mut acc = acc + f3 * g7
    mut acc = acc + f4 * g6
    mut acc = acc + f5 * g5
    mut acc = acc + f6 * g4
    mut acc = acc + f7 * g3
    mut acc = acc + f8 * g2
    mut acc = acc + f9 * g1
    mut acc = acc + f10 * g0
    mut acc = acc + u0 * 3455693
    mut acc = acc + u1 * 31006162
    mut acc = acc + u2 * 59044741
    mut acc = acc + u3 * 4914588
    mut acc = acc + u4 * 51194383
    mut acc = acc + u5 * 28065161
    mut acc = acc + u6 * 2010111
    mut acc = acc + u7 * 66766159
    mut acc = acc + u8 * 67107743
    mut acc = acc + u9 * 62914559
    mut u10 = (acc * 66912253) & 67108863
    mut acc = acc + u10 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g11
    mut acc = acc + f1 * g10
    mut acc = acc + f2 * g9
    mut acc = acc + f3 * g8
    mut acc = acc + f4 * g7
    mut acc = acc + f5 * g6
    mut acc = acc + f6 * g5
    mut acc = acc + f7 * g4
    mut acc = acc + f8 * g3
    mut acc = acc + f9 * g2
    mut acc = acc + f10 * g1
    mut acc = acc + f11 * g0
    mut acc = acc + u0 * 7249625
    mut acc = acc + u1 * 3455693
    mut acc = acc + u2 * 31006162
    mut acc = acc + u3 * 59044741
    mut acc = acc + u4 * 4914588
    mut acc = acc + u5 * 51194383
    mut acc = acc + u6 * 28065161
    mut acc = acc + u7 * 2010111
    mut acc = acc + u8 * 66766159
    mut acc = acc + u9 * 67107743
    mut acc = acc + u10 * 62914559
    mut u11 = (acc * 66912253) & 67108863
    mut acc = acc + u11 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g12
    mut acc = acc + f1 * g11
    mut acc = acc + f2 * g10
    mut acc = acc + f3 * g9
    mut acc = acc + f4 * g8
    mut acc = acc + f5 * g7
    mut acc = acc + f6 * g6
    mut acc = acc + f7 * g5
    mut acc = acc + f8 * g4
    mut acc = acc + f9 * g3
    mut acc = acc + f10 * g2
    mut acc = acc + f11 * g1
    mut acc = acc + f12 * g0
    mut acc = acc + u0 * 65444427
    mut acc = acc + u1 * 7249625
    mut acc = acc + u2 * 3455693
    mut acc = acc + u3 * 31006162
    mut acc = acc + u4 * 59044741
    mut acc = acc + u5 * 4914588
    mut acc = acc + u6 * 51194383
    mut acc = acc + u7 * 28065161
    mut acc = acc + u8 * 2010111
    mut acc = acc + u9 * 66766159
    mut acc = acc + u10 * 67107743
    mut acc = acc + u11 * 62914559
    mut u12 = (acc * 66912253) & 67108863
    mut acc = acc + u12 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g13
    mut acc = acc + f1 * g12
    mut acc = acc + f2 * g11
    mut acc = acc + f3 * g10
    mut acc = acc + f4 * g9
    mut acc = acc + f5 * g8
    mut acc = acc + f6 * g7
    mut acc = acc + f7 * g6
    mut acc = acc + f8 * g5
    mut acc = acc + f9 * g4
    mut acc = acc + f10 * g3
    mut acc = acc + f11 * g2
    mut acc = acc + f12 * g1
    mut acc = acc + f13 * g0
    mut acc = acc + u0 * 8031839
    mut acc = acc + u1 * 65444427
    mut acc = acc + u2 * 7249625
    mut acc = acc + u3 * 3455693
    mut acc = acc + u4 * 31006162
    mut acc = acc + u5 * 59044741
    mut acc = acc + u6 * 4914588
    mut acc = acc + u7 * 51194383
    mut acc = acc + u8 * 28065161
    mut acc = acc + u9 * 2010111
    mut acc = acc + u10 * 66766159
    mut acc = acc + u11 * 67107743
    mut acc = acc + u12 * 62914559
    mut u13 = (acc * 66912253) & 67108863
    mut acc = acc + u13 * 67087019
    mut c = acc >> 26
    mut acc = c + f0 * g14
    mut acc = acc + f1 * g13
    mut acc = acc + f2 * g12
    mut acc = acc + f3 * g11
    mut acc = acc + f4 * g10
    mut acc = acc + f5 * g9
    mut acc = acc + f6 * g8
    mut acc = acc + f7 * g7
    mut acc = acc + f8 * g6
    mut acc = acc + f9 * g5
    mut acc = acc + f10 * g4
    mut acc = acc + f11 * g3
    mut acc = acc + f12 * g2
    mut acc = acc + f13 * g1
    mut acc = acc + f14 * g0
    mut acc = acc + u0 * 106513
    mut acc = acc + u1 * 8031839
    mut acc = acc + u2 * 65444427
    mut acc = acc + u3 * 7249625
    mut acc = acc + u4 * 3455693
    mut acc = acc + u5 * 31006162
    mut acc = acc + u6 * 59044741
    mut acc = acc + u7 * 4914588
    mut acc = acc + u8 * 51194383
    mut acc = acc + u9 * 28065161
    mut acc = acc + u10 * 2010111
    mut acc = acc + u11 * 66766159
    mut acc = acc + u12 * 67107743
    mut acc = acc + u13 * 62914559
    mut u14 = (acc * 66912253) & 67108863
    mut acc = acc + u14 * 67087019
    mut c = acc >> 26
    mut acc = c + f1 * g14
    mut acc = acc + f2 * g13
    mut acc = acc + f3 * g12
    mut acc = acc + f4 * g11
    mut acc = acc + f5 * g10
    mut acc = acc + f6 * g9
    mut acc = acc + f7 * g8
    mut acc = acc + f8 * g7
    mut acc = acc + f9 * g6
    mut acc = acc + f10 * g5
    mut acc = acc + f11 * g4
    mut acc = acc + f12 * g3
    mut acc = acc + f13 * g2
    mut acc = acc + f14 * g1
    mut acc = acc + u1 * 106513
    mut acc = acc + u2 * 8031839
    mut acc = acc + u3 * 65444427
    mut acc = acc + u4 * 7249625
    mut acc = acc + u5 * 3455693
    mut acc = acc + u6 * 31006162
    mut acc = acc + u7 * 59044741
    mut acc = acc + u8 * 4914588
    mut acc = acc + u9 * 51194383
    mut acc = acc + u10 * 28065161
    mut acc = acc + u11 * 2010111
    mut acc = acc + u12 * 66766159
    mut acc = acc + u13 * 67107743
    mut acc = acc + u14 * 62914559
    mut d0 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f2 * g14
    mut acc = acc + f3 * g13
    mut acc = acc + f4 * g12
    mut acc = acc + f5 * g11
    mut acc = acc + f6 * g10
    mut acc = acc + f7 * g9
    mut acc = acc + f8 * g8
    mut acc = acc + f9 * g7
    mut acc = acc + f10 * g6
    mut acc = acc + f11 * g5
    mut acc = acc + f12 * g4
    mut acc = acc + f13 * g3
    mut acc = acc + f14 * g2
    mut acc = acc + u2 * 106513
    mut acc = acc + u3 * 8031839
    mut acc = acc + u4 * 65444427
    mut acc = acc + u5 * 7249625
    mut acc = acc + u6 * 3455693
    mut acc = acc + u7 * 31006162
    mut acc = acc + u8 * 59044741
    mut acc = acc + u9 * 4914588
    mut acc = acc + u10 * 51194383
    mut acc = acc + u11 * 28065161
    mut acc = acc + u12 * 2010111
    mut acc = acc + u13 * 66766159
    mut acc = acc + u14 * 67107743
    mut d1 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f3 * g14
    mut acc = acc + f4 * g13
    mut acc = acc + f5 * g12
    mut acc = acc + f6 * g11
    mut acc = acc + f7 * g10
    mut acc = acc + f8 * g9
    mut acc = acc + f9 * g8
    mut acc = acc + f10 * g7
    mut acc = acc + f11 * g6
    mut acc = acc + f12 * g5
    mut acc = acc + f13 * g4
    mut acc = acc + f14 * g3
    mut acc = acc + u3 * 106513
    mut acc = acc + u4 * 8031839
    mut acc = acc + u5 * 65444427
    mut acc = acc + u6 * 7249625
    mut acc = acc + u7 * 3455693
    mut acc = acc + u8 * 31006162
    mut acc = acc + u9 * 59044741
    mut acc = acc + u10 * 4914588
    mut acc = acc + u11 * 51194383
    mut acc = acc + u12 * 28065161
    mut acc = acc + u13 * 2010111
    mut acc = acc + u14 * 66766159
    mut d2 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f4 * g14
    mut acc = acc + f5 * g13
    mut acc = acc + f6 * g12
    mut acc = acc + f7 * g11
    mut acc = acc + f8 * g10
    mut acc = acc + f9 * g9
    mut acc = acc + f10 * g8
    mut acc = acc + f11 * g7
    mut acc = acc + f12 * g6
    mut acc = acc + f13 * g5
    mut acc = acc + f14 * g4
    mut acc = acc + u4 * 106513
    mut acc = acc + u5 * 8031839
    mut acc = acc + u6 * 65444427
    mut acc = acc + u7 * 7249625
    mut acc = acc + u8 * 3455693
    mut acc = acc + u9 * 31006162
    mut acc = acc + u10 * 59044741
    mut acc = acc + u11 * 4914588
    mut acc = acc + u12 * 51194383
    mut acc = acc + u13 * 28065161
    mut acc = acc + u14 * 2010111
    mut d3 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f5 * g14
    mut acc = acc + f6 * g13
    mut acc = acc + f7 * g12
    mut acc = acc + f8 * g11
    mut acc = acc + f9 * g10
    mut acc = acc + f10 * g9
    mut acc = acc + f11 * g8
    mut acc = acc + f12 * g7
    mut acc = acc + f13 * g6
    mut acc = acc + f14 * g5
    mut acc = acc + u5 * 106513
    mut acc = acc + u6 * 8031839
    mut acc = acc + u7 * 65444427
    mut acc = acc + u8 * 7249625
    mut acc = acc + u9 * 3455693
    mut acc = acc + u10 * 31006162
    mut acc = acc + u11 * 59044741
    mut acc = acc + u12 * 4914588
    mut acc = acc + u13 * 51194383
    mut acc = acc + u14 * 28065161
    mut d4 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f6 * g14
    mut acc = acc + f7 * g13
    mut acc = acc + f8 * g12
    mut acc = acc + f9 * g11
    mut acc = acc + f10 * g10
    mut acc = acc + f11 * g9
    mut acc = acc + f12 * g8
    mut acc = acc + f13 * g7
    mut acc = acc + f14 * g6
    mut acc = acc + u6 * 106513
    mut acc = acc + u7 * 8031839
    mut acc = acc + u8 * 65444427
    mut acc = acc + u9 * 7249625
    mut acc = acc + u10 * 3455693
    mut acc = acc + u11 * 31006162
    mut acc = acc + u12 * 59044741
    mut acc = acc + u13 * 4914588
    mut acc = acc + u14 * 51194383
    mut d5 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f7 * g14
    mut acc = acc + f8 * g13
    mut acc = acc + f9 * g12
    mut acc = acc + f10 * g11
    mut acc = acc + f11 * g10
    mut acc = acc + f12 * g9
    mut acc = acc + f13 * g8
    mut acc = acc + f14 * g7
    mut acc = acc + u7 * 106513
    mut acc = acc + u8 * 8031839
    mut acc = acc + u9 * 65444427
    mut acc = acc + u10 * 7249625
    mut acc = acc + u11 * 3455693
    mut acc = acc + u12 * 31006162
    mut acc = acc + u13 * 59044741
    mut acc = acc + u14 * 4914588
    mut d6 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f8 * g14
    mut acc = acc + f9 * g13
    mut acc = acc + f10 * g12
    mut acc = acc + f11 * g11
    mut acc = acc + f12 * g10
    mut acc = acc + f13 * g9
    mut acc = acc + f14 * g8
    mut acc = acc + u8 * 106513
    mut acc = acc + u9 * 8031839
    mut acc = acc + u10 * 65444427
    mut acc = acc + u11 * 7249625
    mut acc = acc + u12 * 3455693
    mut acc = acc + u13 * 31006162
    mut acc = acc + u14 * 59044741
    mut d7 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f9 * g14
    mut acc = acc + f10 * g13
    mut acc = acc + f11 * g12
    mut acc = acc + f12 * g11
    mut acc = acc + f13 * g10
    mut acc = acc + f14 * g9
    mut acc = acc + u9 * 106513
    mut acc = acc + u10 * 8031839
    mut acc = acc + u11 * 65444427
    mut acc = acc + u12 * 7249625
    mut acc = acc + u13 * 3455693
    mut acc = acc + u14 * 31006162
    mut d8 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f10 * g14
    mut acc = acc + f11 * g13
    mut acc = acc + f12 * g12
    mut acc = acc + f13 * g11
    mut acc = acc + f14 * g10
    mut acc = acc + u10 * 106513
    mut acc = acc + u11 * 8031839
    mut acc = acc + u12 * 65444427
    mut acc = acc + u13 * 7249625
    mut acc = acc + u14 * 3455693
    mut d9 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f11 * g14
    mut acc = acc + f12 * g13
    mut acc = acc + f13 * g12
    mut acc = acc + f14 * g11
    mut acc = acc + u11 * 106513
    mut acc = acc + u12 * 8031839
    mut acc = acc + u13 * 65444427
    mut acc = acc + u14 * 7249625
    mut d10 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f12 * g14
    mut acc = acc + f13 * g13
    mut acc = acc + f14 * g12
    mut acc = acc + u12 * 106513
    mut acc = acc + u13 * 8031839
    mut acc = acc + u14 * 65444427
    mut d11 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f13 * g14
    mut acc = acc + f14 * g13
    mut acc = acc + u13 * 106513
    mut acc = acc + u14 * 8031839
    mut d12 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f14 * g14
    mut acc = acc + u14 * 106513
    mut d13 = acc & 67108863
    mut c = acc >> 26
    mut d14 = c
    // minus the modulus where that is not below 0
    let b: i64 = 0
    let v0: i64 = d0 - 67087019 - b
    mut b = (v0 >> 26) & 1
    let v1: i64 = d1 - 62914559 - b
    mut b = (v1 >> 26) & 1
    let v2: i64 = d2 - 67107743 - b
    mut b = (v2 >> 26) & 1
    let v3: i64 = d3 - 66766159 - b
    mut b = (v3 >> 26) & 1
    let v4: i64 = d4 - 2010111 - b
    mut b = (v4 >> 26) & 1
    let v5: i64 = d5 - 28065161 - b
    mut b = (v5 >> 26) & 1
    let v6: i64 = d6 - 51194383 - b
    mut b = (v6 >> 26) & 1
    let v7: i64 = d7 - 4914588 - b
    mut b = (v7 >> 26) & 1
    let v8: i64 = d8 - 59044741 - b
    mut b = (v8 >> 26) & 1
    let v9: i64 = d9 - 31006162 - b
    mut b = (v9 >> 26) & 1
    let v10: i64 = d10 - 3455693 - b
    mut b = (v10 >> 26) & 1
    let v11: i64 = d11 - 7249625 - b
    mut b = (v11 >> 26) & 1
    let v12: i64 = d12 - 65444427 - b
    mut b = (v12 >> 26) & 1
    let v13: i64 = d13 - 8031839 - b
    mut b = (v13 >> 26) & 1
    let v14: i64 = d14 - 106513 - b
    mut b = (v14 >> 26) & 1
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
    mut h[10] = (v10 & 67108863) ^ (((v10 & 67108863) ^ d10) & keep)
    mut h[11] = (v11 & 67108863) ^ (((v11 & 67108863) ^ d11) & keep)
    mut h[12] = (v12 & 67108863) ^ (((v12 & 67108863) ^ d12) & keep)
    mut h[13] = (v13 & 67108863) ^ (((v13 & 67108863) ^ d13) & keep)
    mut h[14] = (v14 & 67108863) ^ (((v14 & 67108863) ^ d14) & keep)
    mut r = 0
}

// h = f + g (k 1) or f - g (k -1) modulo p, f and g below p.  h may
// be f or g.
kernel fn bls_add_p(h: [i64], f: [i64], g: [i64], k: i64) (r: i64) {
    // f + g, or f - g + the modulus: from 0 to twice it
    let back: i64 = 0 - ((1 - k) >> 1)
    let c: i64 = 0
    let w0: i64 = f[0] + k * g[0] + (67087019 & back) + c
    let d0: i64 = w0 & 67108863
    mut c = w0 >> 26
    let w1: i64 = f[1] + k * g[1] + (62914559 & back) + c
    let d1: i64 = w1 & 67108863
    mut c = w1 >> 26
    let w2: i64 = f[2] + k * g[2] + (67107743 & back) + c
    let d2: i64 = w2 & 67108863
    mut c = w2 >> 26
    let w3: i64 = f[3] + k * g[3] + (66766159 & back) + c
    let d3: i64 = w3 & 67108863
    mut c = w3 >> 26
    let w4: i64 = f[4] + k * g[4] + (2010111 & back) + c
    let d4: i64 = w4 & 67108863
    mut c = w4 >> 26
    let w5: i64 = f[5] + k * g[5] + (28065161 & back) + c
    let d5: i64 = w5 & 67108863
    mut c = w5 >> 26
    let w6: i64 = f[6] + k * g[6] + (51194383 & back) + c
    let d6: i64 = w6 & 67108863
    mut c = w6 >> 26
    let w7: i64 = f[7] + k * g[7] + (4914588 & back) + c
    let d7: i64 = w7 & 67108863
    mut c = w7 >> 26
    let w8: i64 = f[8] + k * g[8] + (59044741 & back) + c
    let d8: i64 = w8 & 67108863
    mut c = w8 >> 26
    let w9: i64 = f[9] + k * g[9] + (31006162 & back) + c
    let d9: i64 = w9 & 67108863
    mut c = w9 >> 26
    let w10: i64 = f[10] + k * g[10] + (3455693 & back) + c
    let d10: i64 = w10 & 67108863
    mut c = w10 >> 26
    let w11: i64 = f[11] + k * g[11] + (7249625 & back) + c
    let d11: i64 = w11 & 67108863
    mut c = w11 >> 26
    let w12: i64 = f[12] + k * g[12] + (65444427 & back) + c
    let d12: i64 = w12 & 67108863
    mut c = w12 >> 26
    let w13: i64 = f[13] + k * g[13] + (8031839 & back) + c
    let d13: i64 = w13 & 67108863
    mut c = w13 >> 26
    let w14: i64 = f[14] + k * g[14] + (106513 & back) + c
    let d14: i64 = w14 & 67108863
    mut c = w14 >> 26
    // minus the modulus where that is not below 0
    let b: i64 = 0
    let v0: i64 = d0 - 67087019 - b
    mut b = (v0 >> 26) & 1
    let v1: i64 = d1 - 62914559 - b
    mut b = (v1 >> 26) & 1
    let v2: i64 = d2 - 67107743 - b
    mut b = (v2 >> 26) & 1
    let v3: i64 = d3 - 66766159 - b
    mut b = (v3 >> 26) & 1
    let v4: i64 = d4 - 2010111 - b
    mut b = (v4 >> 26) & 1
    let v5: i64 = d5 - 28065161 - b
    mut b = (v5 >> 26) & 1
    let v6: i64 = d6 - 51194383 - b
    mut b = (v6 >> 26) & 1
    let v7: i64 = d7 - 4914588 - b
    mut b = (v7 >> 26) & 1
    let v8: i64 = d8 - 59044741 - b
    mut b = (v8 >> 26) & 1
    let v9: i64 = d9 - 31006162 - b
    mut b = (v9 >> 26) & 1
    let v10: i64 = d10 - 3455693 - b
    mut b = (v10 >> 26) & 1
    let v11: i64 = d11 - 7249625 - b
    mut b = (v11 >> 26) & 1
    let v12: i64 = d12 - 65444427 - b
    mut b = (v12 >> 26) & 1
    let v13: i64 = d13 - 8031839 - b
    mut b = (v13 >> 26) & 1
    let v14: i64 = d14 - 106513 - b
    mut b = (v14 >> 26) & 1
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
    mut h[10] = (v10 & 67108863) ^ (((v10 & 67108863) ^ d10) & keep)
    mut h[11] = (v11 & 67108863) ^ (((v11 & 67108863) ^ d11) & keep)
    mut h[12] = (v12 & 67108863) ^ (((v12 & 67108863) ^ d12) & keep)
    mut h[13] = (v13 & 67108863) ^ (((v13 & 67108863) ^ d13) & keep)
    mut h[14] = (v14 & 67108863) ^ (((v14 & 67108863) ^ d14) & keep)
    mut r = 0
}

// h = f g / 2^260 modulo r (Montgomery's product), in the order of the
// columns of the product: column k adds the products f_i g_j and u_i m_j
// with i + j = k and takes the multiple u_k of r that makes it 0 modulo
// 2^26 (k below 10), or gives digit k - 10 of the result.  f below
// 2^260, g below r; h below r, chosen with a mask.  h may be f or g.
kernel fn bls_mont_r(h: [i64], f: [i64], g: [i64]) (r: i64) {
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
    mut u0 = (acc * 67108863) & 67108863
    mut acc = acc + u0 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g1
    mut acc = acc + f1 * g0
    mut acc = acc + u0 * 67108800
    mut u1 = (acc * 67108863) & 67108863
    mut acc = acc + u1 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g2
    mut acc = acc + f1 * g1
    mut acc = acc + f2 * g0
    mut acc = acc + u0 * 29356031
    mut acc = acc + u1 * 67108800
    mut u2 = (acc * 67108863) & 67108863
    mut acc = acc + u2 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g3
    mut acc = acc + f1 * g2
    mut acc = acc + f2 * g1
    mut acc = acc + f3 * g0
    mut acc = acc + u0 * 786425
    mut acc = acc + u1 * 29356031
    mut acc = acc + u2 * 67108800
    mut u3 = (acc * 67108863) & 67108863
    mut acc = acc + u3 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g4
    mut acc = acc + f1 * g3
    mut acc = acc + f2 * g2
    mut acc = acc + f3 * g1
    mut acc = acc + f4 * g0
    mut acc = acc + u0 * 22265252
    mut acc = acc + u1 * 786425
    mut acc = acc + u2 * 29356031
    mut acc = acc + u3 * 67108800
    mut u4 = (acc * 67108863) & 67108863
    mut acc = acc + u4 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g5
    mut acc = acc + f1 * g4
    mut acc = acc + f2 * g3
    mut acc = acc + f3 * g2
    mut acc = acc + f4 * g1
    mut acc = acc + f5 * g0
    mut acc = acc + u0 * 40400385
    mut acc = acc + u1 * 22265252
    mut acc = acc + u2 * 786425
    mut acc = acc + u3 * 29356031
    mut acc = acc + u4 * 67108800
    mut u5 = (acc * 67108863) & 67108863
    mut acc = acc + u5 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g6
    mut acc = acc + f1 * g5
    mut acc = acc + f2 * g4
    mut acc = acc + f3 * g3
    mut acc = acc + f4 * g2
    mut acc = acc + f5 * g1
    mut acc = acc + f6 * g0
    mut acc = acc + u0 * 60653696
    mut acc = acc + u1 * 40400385
    mut acc = acc + u2 * 22265252
    mut acc = acc + u3 * 786425
    mut acc = acc + u4 * 29356031
    mut acc = acc + u5 * 67108800
    mut u6 = (acc * 67108863) & 67108863
    mut acc = acc + u6 * 1
    mut c = acc >> 26
    mut acc = c + f0 * g7
    mut acc = acc + f1 * g6
    mut acc = acc + f2 * g5
    mut acc = acc + f3 * g4
    mut acc = acc + f4 * g3
    mut acc = acc + f5 * g2
    mut acc = acc + f6 * g1
    mut acc = acc + f7 * g0
    mut acc = acc + u0 * 32841932
    mut acc = acc + u1 * 60653696
    mut acc = acc + u2 * 40400385
    mut acc = acc + u3 * 22265252
    mut acc = acc + u4 * 786425
    mut acc = acc + u5 * 29356031
    mut acc = acc + u6 * 67108800
    mut u7 = (acc * 67108863) & 67108863
    mut acc = acc + u7 * 1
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
    mut acc = acc + u0 * 55781789
    mut acc = acc + u1 * 32841932
    mut acc = acc + u2 * 60653696
    mut acc = acc + u3 * 40400385
    mut acc = acc + u4 * 22265252
    mut acc = acc + u5 * 786425
    mut acc = acc + u6 * 29356031
    mut acc = acc + u7 * 67108800
    mut u8 = (acc * 67108863) & 67108863
    mut acc = acc + u8 * 1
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
    mut acc = acc + u0 * 1899369
    mut acc = acc + u1 * 55781789
    mut acc = acc + u2 * 32841932
    mut acc = acc + u3 * 60653696
    mut acc = acc + u4 * 40400385
    mut acc = acc + u5 * 22265252
    mut acc = acc + u6 * 786425
    mut acc = acc + u7 * 29356031
    mut acc = acc + u8 * 67108800
    mut u9 = (acc * 67108863) & 67108863
    mut acc = acc + u9 * 1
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
    mut acc = acc + u1 * 1899369
    mut acc = acc + u2 * 55781789
    mut acc = acc + u3 * 32841932
    mut acc = acc + u4 * 60653696
    mut acc = acc + u5 * 40400385
    mut acc = acc + u6 * 22265252
    mut acc = acc + u7 * 786425
    mut acc = acc + u8 * 29356031
    mut acc = acc + u9 * 67108800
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
    mut acc = acc + u2 * 1899369
    mut acc = acc + u3 * 55781789
    mut acc = acc + u4 * 32841932
    mut acc = acc + u5 * 60653696
    mut acc = acc + u6 * 40400385
    mut acc = acc + u7 * 22265252
    mut acc = acc + u8 * 786425
    mut acc = acc + u9 * 29356031
    mut d1 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f3 * g9
    mut acc = acc + f4 * g8
    mut acc = acc + f5 * g7
    mut acc = acc + f6 * g6
    mut acc = acc + f7 * g5
    mut acc = acc + f8 * g4
    mut acc = acc + f9 * g3
    mut acc = acc + u3 * 1899369
    mut acc = acc + u4 * 55781789
    mut acc = acc + u5 * 32841932
    mut acc = acc + u6 * 60653696
    mut acc = acc + u7 * 40400385
    mut acc = acc + u8 * 22265252
    mut acc = acc + u9 * 786425
    mut d2 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f4 * g9
    mut acc = acc + f5 * g8
    mut acc = acc + f6 * g7
    mut acc = acc + f7 * g6
    mut acc = acc + f8 * g5
    mut acc = acc + f9 * g4
    mut acc = acc + u4 * 1899369
    mut acc = acc + u5 * 55781789
    mut acc = acc + u6 * 32841932
    mut acc = acc + u7 * 60653696
    mut acc = acc + u8 * 40400385
    mut acc = acc + u9 * 22265252
    mut d3 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f5 * g9
    mut acc = acc + f6 * g8
    mut acc = acc + f7 * g7
    mut acc = acc + f8 * g6
    mut acc = acc + f9 * g5
    mut acc = acc + u5 * 1899369
    mut acc = acc + u6 * 55781789
    mut acc = acc + u7 * 32841932
    mut acc = acc + u8 * 60653696
    mut acc = acc + u9 * 40400385
    mut d4 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f6 * g9
    mut acc = acc + f7 * g8
    mut acc = acc + f8 * g7
    mut acc = acc + f9 * g6
    mut acc = acc + u6 * 1899369
    mut acc = acc + u7 * 55781789
    mut acc = acc + u8 * 32841932
    mut acc = acc + u9 * 60653696
    mut d5 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f7 * g9
    mut acc = acc + f8 * g8
    mut acc = acc + f9 * g7
    mut acc = acc + u7 * 1899369
    mut acc = acc + u8 * 55781789
    mut acc = acc + u9 * 32841932
    mut d6 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f8 * g9
    mut acc = acc + f9 * g8
    mut acc = acc + u8 * 1899369
    mut acc = acc + u9 * 55781789
    mut d7 = acc & 67108863
    mut c = acc >> 26
    mut acc = c + f9 * g9
    mut acc = acc + u9 * 1899369
    mut d8 = acc & 67108863
    mut c = acc >> 26
    mut d9 = c
    // minus the modulus where that is not below 0
    let b: i64 = 0
    let v0: i64 = d0 - 1 - b
    mut b = (v0 >> 26) & 1
    let v1: i64 = d1 - 67108800 - b
    mut b = (v1 >> 26) & 1
    let v2: i64 = d2 - 29356031 - b
    mut b = (v2 >> 26) & 1
    let v3: i64 = d3 - 786425 - b
    mut b = (v3 >> 26) & 1
    let v4: i64 = d4 - 22265252 - b
    mut b = (v4 >> 26) & 1
    let v5: i64 = d5 - 40400385 - b
    mut b = (v5 >> 26) & 1
    let v6: i64 = d6 - 60653696 - b
    mut b = (v6 >> 26) & 1
    let v7: i64 = d7 - 32841932 - b
    mut b = (v7 >> 26) & 1
    let v8: i64 = d8 - 55781789 - b
    mut b = (v8 >> 26) & 1
    let v9: i64 = d9 - 1899369 - b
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

// h = f + g (k 1) or f - g (k -1) modulo r, f and g below r.  h may
// be f or g.
kernel fn bls_add_r(h: [i64], f: [i64], g: [i64], k: i64) (r: i64) {
    // f + g, or f - g + the modulus: from 0 to twice it
    let back: i64 = 0 - ((1 - k) >> 1)
    let c: i64 = 0
    let w0: i64 = f[0] + k * g[0] + (1 & back) + c
    let d0: i64 = w0 & 67108863
    mut c = w0 >> 26
    let w1: i64 = f[1] + k * g[1] + (67108800 & back) + c
    let d1: i64 = w1 & 67108863
    mut c = w1 >> 26
    let w2: i64 = f[2] + k * g[2] + (29356031 & back) + c
    let d2: i64 = w2 & 67108863
    mut c = w2 >> 26
    let w3: i64 = f[3] + k * g[3] + (786425 & back) + c
    let d3: i64 = w3 & 67108863
    mut c = w3 >> 26
    let w4: i64 = f[4] + k * g[4] + (22265252 & back) + c
    let d4: i64 = w4 & 67108863
    mut c = w4 >> 26
    let w5: i64 = f[5] + k * g[5] + (40400385 & back) + c
    let d5: i64 = w5 & 67108863
    mut c = w5 >> 26
    let w6: i64 = f[6] + k * g[6] + (60653696 & back) + c
    let d6: i64 = w6 & 67108863
    mut c = w6 >> 26
    let w7: i64 = f[7] + k * g[7] + (32841932 & back) + c
    let d7: i64 = w7 & 67108863
    mut c = w7 >> 26
    let w8: i64 = f[8] + k * g[8] + (55781789 & back) + c
    let d8: i64 = w8 & 67108863
    mut c = w8 >> 26
    let w9: i64 = f[9] + k * g[9] + (1899369 & back) + c
    let d9: i64 = w9 & 67108863
    mut c = w9 >> 26
    // minus the modulus where that is not below 0
    let b: i64 = 0
    let v0: i64 = d0 - 1 - b
    mut b = (v0 >> 26) & 1
    let v1: i64 = d1 - 67108800 - b
    mut b = (v1 >> 26) & 1
    let v2: i64 = d2 - 29356031 - b
    mut b = (v2 >> 26) & 1
    let v3: i64 = d3 - 786425 - b
    mut b = (v3 >> 26) & 1
    let v4: i64 = d4 - 22265252 - b
    mut b = (v4 >> 26) & 1
    let v5: i64 = d5 - 40400385 - b
    mut b = (v5 >> 26) & 1
    let v6: i64 = d6 - 60653696 - b
    mut b = (v6 >> 26) & 1
    let v7: i64 = d7 - 32841932 - b
    mut b = (v7 >> 26) & 1
    let v8: i64 = d8 - 55781789 - b
    mut b = (v8 >> 26) & 1
    let v9: i64 = d9 - 1899369 - b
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

// h = f where bit is 1 (h stays where it is 0), over the length of h.
kernel fn bls_cmov(h: [i64], f: [i64], bit: i64) (r: i64) {
    let mask: i64 = 0 - bit
    let i: i64 = 0
    while i < h.len {
        mut h[i] = h[i] ^ ((h[i] ^ f[i]) & mask)
        mut i = i + 1
    }
    mut r = 0
}

// 1 when f and g hold the same words, else 0.
kernel fn bls_same(f: [i64], g: [i64]) (r: i64) {
    let d: i64 = 0
    let i: i64 = 0
    while i < f.len {
        mut d = d | (f[i] ^ g[i])
        mut i = i + 1
    }
    // 0 for d 0, else 1: d | -d has its top bit set for every d but 0
    mut r = 1 - (((d | (0 - d)) >> 63) & 1)
}

// The borrow of f - g over their digits of 26 bits: 1 when f is below g.
kernel fn bls_below(f: [i64], g: [i64]) (r: i64) {
    let b: i64 = 0
    let i: i64 = 0
    while i < f.len {
        mut b = ((f[i] - g[i] - b) >> 26) & 1
        mut i = i + 1
    }
    mut r = b
}

// --- the context ----------------------------------------------------------

// The hex digits s (big-endian, as many as there are) as n digits of 26
// bits at a.
fn bls_hex(a: i64, n: i64, s: string) (r: i64) {
    for i in 0..n {
        __mem_store(a + i * 8, 0)
    }
    let len: i64 = str_len(s)
    for k in 0..len {
        // hex digit k from the end is 4 bits at 4 k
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

// The number of the hex digits s into Fp at a, in the form of Montgomery.
fn bls_fp_hex(b: i64, a: i64, s: string) (r: i64) {
    mut r = bls_hex(a, 15, s)
    mut r = bls_fp_mul(b, a, a, b + BLS_R2P)
}

// The hex digits s as n words of 64 bits at a.
fn bls_words(a: i64, n: i64, s: string) (r: i64) {
    for i in 0..n {
        __mem_store(a + i * 8, 0)
    }
    let len: i64 = str_len(s)
    for k in 0..len {
        let c: i64 = __byte_load(s, len - 1 - k)
        let v: i64 = c - 48
        if c >= 97 { mut v = c - 87 }
        let w: i64 = (4 * k) / 64
        __mem_store(a + w * 8, __mem_load(a + w * 8) | (v << ((4 * k) % 64)))
    }
    mut r = 0
}

// A new context, from the heap; bls_free gives it back.
fn bls_new() (r: i64) {
    let b: i64 = __malloc(BLS_SIZE)
    mut r = b
    let e: i64 = bls_consts(b)
}

fn bls_free(b: i64) (r: i64) {
    for i in 0..BLS_SIZE / 8 {
        __mem_store(b + i * 8, 0)
    }
    __release(b, BLS_SIZE)
    mut r = 0
}

// Memory of n bytes for points, scalars and elements, from the heap; give
// it back with bls_drop.
fn bls_mem(n: i64) (r: i64) {
    mut r = __malloc(n)
    for i in 0..n / 8 {
        __mem_store(r + i * 8, 0)
    }
}

fn bls_drop(a: i64, n: i64) (r: i64) {
    for i in 0..n / 8 {
        __mem_store(a + i * 8, 0)
    }
    __release(a, n)
    mut r = 0
}

// --- Fp -------------------------------------------------------------------

fn bls_fp_mul(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_mont_p(view([i64], h, 15), view([i64], f, 15), view([i64], g, 15))
}

fn bls_fp_sqr(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_mont_p(view([i64], h, 15), view([i64], f, 15), view([i64], f, 15))
}

fn bls_fp_add(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_add_p(view([i64], h, 15), view([i64], f, 15), view([i64], g, 15), 1)
}

fn bls_fp_sub(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_add_p(view([i64], h, 15), view([i64], f, 15), view([i64], g, 15), 0 - 1)
}

// h = -f: 0 - f
fn bls_fp_neg(b: i64, h: i64, f: i64) (r: i64) {
    let z: i64 = __alloca(BLS_FE)
    mut r = bls_fp_zero(z)
    mut r = bls_fp_sub(b, h, z, f)
}

fn bls_fp_zero(h: i64) (r: i64) {
    for i in 0..15 {
        __mem_store(h + i * 8, 0)
    }
    mut r = 0
}

fn bls_fp_one(b: i64, h: i64) (r: i64) {
    mut r = bls_fp_copy(h, b + BLS_ONE)
}

fn bls_fp_copy(h: i64, f: i64) (r: i64) {
    for i in 0..15 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn bls_fp_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = bls_cmov(view([i64], h, 15), view([i64], f, 15), bit)
}

fn bls_fp_eq(f: i64, g: i64) (r: i64) {
    mut r = bls_same(view([i64], f, 15), view([i64], g, 15))
}

fn bls_fp_is_zero(f: i64) (r: i64) {
    let z: i64 = __alloca(BLS_FE)
    mut r = bls_fp_zero(z)
    mut r = bls_same(view([i64], f, 15), view([i64], z, 15))
}

// h = f^e, e the n words of 64 bits at e (a public number: the time
// depends on its bits, not on f).  h may be f.
fn bls_fp_pow(b: i64, h: i64, f: i64, e: i64, n: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE)
    let x: i64 = __alloca(BLS_FE)
    mut r = bls_fp_copy(x, f)
    mut r = bls_fp_one(b, a)
    let i: i64 = n * 64 - 1
    while i >= 0 {
        mut r = bls_fp_sqr(b, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_fp_mul(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_fp_copy(h, a)
}

// h = 1 / f (0 for 0)
fn bls_fp_inv(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_fp_pow(b, h, f, b + BLS_EXP, 6)
}

// h = a square root of f, and 1 when it is one (h^2 = f), else 0.
fn bls_fp_sqrt(b: i64, h: i64, f: i64) (r: i64) {
    let s: i64 = __alloca(BLS_FE)
    let t: i64 = __alloca(BLS_FE)
    let e: i64 = bls_fp_pow(b, s, f, b + BLS_EXP + 48, 6)
    mut e = bls_fp_sqr(b, t, s)
    mut r = bls_fp_eq(t, f)
    mut e = bls_fp_copy(h, s)
}

// f out of the form of Montgomery, as 15 digits at h.
fn bls_fp_out(b: i64, h: i64, f: i64) (r: i64) {
    let one: i64 = __alloca(BLS_FE)
    mut r = bls_fp_zero(one)
    __mem_store(one, 1)
    mut r = bls_mont_p(view([i64], h, 15), view([i64], f, 15), view([i64], one, 15))
}

// The parity of f (sgn0 of RFC 9380).
fn bls_fp_sgn0(b: i64, f: i64) (r: i64) {
    let c: i64 = __alloca(BLS_FE)
    mut r = bls_fp_out(b, c, f)
    mut r = __mem_load(c) & 1
}

// 1 when f is above (p - 1) / 2 (of the two numbers f and -f the larger).
fn bls_fp_large(b: i64, f: i64) (r: i64) {
    let c: i64 = __alloca(BLS_FE)
    let n: i64 = __alloca(BLS_FE)
    let e: i64 = bls_fp_out(b, c, f)
    // (p - 1) / 2 below f: the words of (p - 1) / 2 as digits
    mut e = bls_fp_zero(n)
    for i in 0..15 {
        let lo: i64 = __mem_load(b + BLS_P + i * 8) >> 1
        let hi: i64 = 0
        if i < 14 { mut hi = (__mem_load(b + BLS_P + i * 8 + 8) & 1) << 25 }
        __mem_store(n + i * 8, lo | hi)
    }
    mut r = bls_below(view([i64], n, 15), view([i64], c, 15))
}

// The 48 bytes big-endian at s as a number below p in Fp: 0, or -1 when it
// is not below p.  t has room for 15 digits.
fn bls_fp_read(b: i64, h: i64, s: i64) (r: i64) {
    let e: i64 = bls_digits(h, 15, s, 48)
    mut r = 0
    // whether bytes are a number of Fp is no secret
    if public(bls_below(view([i64], h, 15), view([i64], b + BLS_P, 15))) == 0 {
        mut r = 0 - 1
    }
    mut e = bls_fp_mul(b, h, h, b + BLS_R2P)
}

// f as 48 bytes big-endian at out.
fn bls_fp_write(b: i64, out: i64, f: i64) (r: i64) {
    let c: i64 = __alloca(BLS_FE)
    mut r = bls_fp_out(b, c, f)
    mut r = bls_bytes(out, 48, c, 15)
}

// n bytes big-endian at s as nd digits of 26 bits at h (the bits above
// 26 nd are left out).
fn bls_digits(h: i64, nd: i64, s: i64, n: i64) (r: i64) {
    for i in 0..nd {
        __mem_store(h + i * 8, 0)
    }
    for k in 0..n {
        let v: i64 = __byte_load(s, n - 1 - k)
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

// The nd digits of 26 bits at f as n bytes big-endian at out.
fn bls_bytes(out: i64, n: i64, f: i64, nd: i64) (r: i64) {
    for k in 0..n {
        let bit: i64 = 8 * k
        let d: i64 = bit / 26
        let sh: i64 = bit % 26
        let v: i64 = 0
        if d < nd {
            mut v = __mem_load(f + d * 8) >> sh
            if sh > 18 && d + 1 < nd {
                mut v = v | (__mem_load(f + d * 8 + 8) << (26 - sh))
            }
        }
        __byte_store(out, n - 1 - k, v & 255)
    }
    mut r = 0
}

// --- Fr: scalars modulo r -------------------------------------------------

fn bls_fr_mul(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_mont_r(view([i64], h, 10), view([i64], f, 10), view([i64], g, 10))
}

fn bls_fr_add(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_add_r(view([i64], h, 10), view([i64], f, 10), view([i64], g, 10), 1)
}

fn bls_fr_sub(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_add_r(view([i64], h, 10), view([i64], f, 10), view([i64], g, 10), 0 - 1)
}

fn bls_fr_copy(h: i64, f: i64) (r: i64) {
    for i in 0..10 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn bls_fr_zero(h: i64) (r: i64) {
    for i in 0..10 {
        __mem_store(h + i * 8, 0)
    }
    mut r = 0
}

fn bls_fr_one(b: i64, h: i64) (r: i64) {
    mut r = bls_fr_copy(h, b + BLS_ONER)
}

fn bls_fr_neg(b: i64, h: i64, f: i64) (r: i64) {
    let z: i64 = __alloca(BLS_FR)
    mut r = bls_fr_zero(z)
    mut r = bls_fr_sub(b, h, z, f)
}

fn bls_fr_eq(f: i64, g: i64) (r: i64) {
    mut r = bls_same(view([i64], f, 10), view([i64], g, 10))
}

fn bls_fr_is_zero(f: i64) (r: i64) {
    let z: i64 = __alloca(BLS_FR)
    mut r = bls_fr_zero(z)
    mut r = bls_same(view([i64], f, 10), view([i64], z, 10))
}

fn bls_fr_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = bls_cmov(view([i64], h, 10), view([i64], f, 10), bit)
}

// h = 1 / f (0 for 0), in a time that does not depend on f.
fn bls_fr_inv(b: i64, h: i64, f: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FR)
    let x: i64 = __alloca(BLS_FR)
    let e: i64 = b + BLS_EXP + 192
    mut r = bls_fr_copy(x, f)
    mut r = bls_fr_one(b, a)
    let i: i64 = 255
    while i >= 0 {
        mut r = bls_fr_mul(b, a, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_fr_mul(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_fr_copy(h, a)
}

// n bytes big-endian at s (at most 64) modulo r into the scalar h.
fn bls_fr_from_bytes(b: i64, h: i64, s: i64, n: i64) (r: i64) {
    // the number in 20 digits: the low 10 and the high 10 (2^260 apart),
    // each into the form of Montgomery (times 2^260): lo R + hi R R
    let d: i64 = __alloca(160)
    mut r = bls_digits(d, 20, s, n)
    let hi: i64 = __alloca(BLS_FR)
    mut r = bls_fr_mul(b, h, d, b + BLS_R2R)
    mut r = bls_fr_mul(b, hi, d + 80, b + BLS_R3R)
    mut r = bls_fr_add(b, h, h, hi)
    mut r = bls_fr_zero(d)
    mut r = bls_fr_zero(d + 80)
}

// The scalar f as 32 bytes big-endian at out.
fn bls_fr_to_bytes(b: i64, out: i64, f: i64) (r: i64) {
    let c: i64 = __alloca(BLS_FR)
    mut r = bls_fr_out(b, c, f)
    mut r = bls_bytes(out, 32, c, 10)
    mut r = bls_fr_zero(c)
}

// f out of the form of Montgomery, as 10 digits at h.
fn bls_fr_out(b: i64, h: i64, f: i64) (r: i64) {
    let one: i64 = __alloca(BLS_FR)
    mut r = bls_fr_zero(one)
    __mem_store(one, 1)
    mut r = bls_mont_r(view([i64], h, 10), view([i64], f, 10), view([i64], one, 10))
}

// The small number v (below 2^26) as a scalar.
fn bls_fr_small(b: i64, h: i64, v: i64) (r: i64) {
    mut r = bls_fr_zero(h)
    __mem_store(h, v)
    mut r = bls_fr_mul(b, h, h, b + BLS_R2R)
}

// --- Fp2 ------------------------------------------------------------------

fn bls_f2_add(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_fp_add(b, h, f, g)
    mut r = bls_fp_add(b, h + BLS_FE, f + BLS_FE, g + BLS_FE)
}

fn bls_f2_sub(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_fp_sub(b, h, f, g)
    mut r = bls_fp_sub(b, h + BLS_FE, f + BLS_FE, g + BLS_FE)
}

fn bls_f2_neg(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_fp_neg(b, h, f)
    mut r = bls_fp_neg(b, h + BLS_FE, f + BLS_FE)
}

fn bls_f2_copy(h: i64, f: i64) (r: i64) {
    mut r = bls_fp_copy(h, f)
    mut r = bls_fp_copy(h + BLS_FE, f + BLS_FE)
}

fn bls_f2_zero(h: i64) (r: i64) {
    mut r = bls_fp_zero(h)
    mut r = bls_fp_zero(h + BLS_FE)
}

fn bls_f2_one(b: i64, h: i64) (r: i64) {
    mut r = bls_fp_one(b, h)
    mut r = bls_fp_zero(h + BLS_FE)
}

fn bls_f2_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = bls_cmov(view([i64], h, 30), view([i64], f, 30), bit)
}

fn bls_f2_eq(f: i64, g: i64) (r: i64) {
    mut r = bls_same(view([i64], f, 30), view([i64], g, 30))
}

fn bls_f2_is_zero(f: i64) (r: i64) {
    mut r = bls_fp_is_zero(f) & bls_fp_is_zero(f + BLS_FE)
}

// h = f g: (f0 g0 - f1 g1) + ((f0 + f1)(g0 + g1) - f0 g0 - f1 g1) u.  h may
// be f or g.
fn bls_f2_mul(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE)
    let t1: i64 = __alloca(BLS_FE)
    let s0: i64 = __alloca(BLS_FE)
    let s1: i64 = __alloca(BLS_FE)
    mut r = bls_fp_mul(b, t0, f, g)
    mut r = bls_fp_mul(b, t1, f + BLS_FE, g + BLS_FE)
    mut r = bls_fp_add(b, s0, f, f + BLS_FE)
    mut r = bls_fp_add(b, s1, g, g + BLS_FE)
    mut r = bls_fp_mul(b, s0, s0, s1)
    mut r = bls_fp_sub(b, s0, s0, t0)
    mut r = bls_fp_sub(b, h + BLS_FE, s0, t1)
    mut r = bls_fp_sub(b, h, t0, t1)
}

// h = f^2: (f0 + f1)(f0 - f1) + 2 f0 f1 u
fn bls_f2_sqr(b: i64, h: i64, f: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE)
    let c: i64 = __alloca(BLS_FE)
    let d: i64 = __alloca(BLS_FE)
    mut r = bls_fp_add(b, a, f, f + BLS_FE)
    mut r = bls_fp_sub(b, c, f, f + BLS_FE)
    mut r = bls_fp_mul(b, d, f, f + BLS_FE)
    mut r = bls_fp_mul(b, h, a, c)
    mut r = bls_fp_add(b, h + BLS_FE, d, d)
}

// h = f times the element g of Fp
fn bls_f2_mul_fp(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    mut r = bls_fp_mul(b, h, f, g)
    mut r = bls_fp_mul(b, h + BLS_FE, f + BLS_FE, g)
}

// h = f (1 + u) = (f0 - f1) + (f0 + f1) u
fn bls_f2_mul_xi(b: i64, h: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE)
    mut r = bls_fp_sub(b, t, f, f + BLS_FE)
    mut r = bls_fp_add(b, h + BLS_FE, f, f + BLS_FE)
    mut r = bls_fp_copy(h, t)
}

// h = the conjugate f0 - f1 u
fn bls_f2_conj(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_fp_copy(h, f)
    mut r = bls_fp_neg(b, h + BLS_FE, f + BLS_FE)
}

// h = 1 / f = conj(f) / (f0^2 + f1^2)
fn bls_f2_inv(b: i64, h: i64, f: i64) (r: i64) {
    let n: i64 = __alloca(BLS_FE)
    let t: i64 = __alloca(BLS_FE)
    mut r = bls_fp_sqr(b, n, f)
    mut r = bls_fp_sqr(b, t, f + BLS_FE)
    mut r = bls_fp_add(b, n, n, t)
    mut r = bls_fp_inv(b, n, n)
    mut r = bls_fp_mul(b, h, f, n)
    mut r = bls_fp_mul(b, t, f + BLS_FE, n)
    mut r = bls_fp_neg(b, h + BLS_FE, t)
}

// h = f^e for the public exponent of n words at e
fn bls_f2_pow(b: i64, h: i64, f: i64, e: i64, n: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE2)
    let x: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_copy(x, f)
    mut r = bls_f2_one(b, a)
    let i: i64 = n * 64 - 1
    while i >= 0 {
        mut r = bls_f2_sqr(b, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_f2_mul(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_f2_copy(h, a)
}

// h = a square root of f (algorithm 9 of Adj and Rodriguez-Henriquez), and
// 1 when it is one, else 0.
fn bls_f2_sqrt(b: i64, h: i64, f: i64) (r: i64) {
    let a1: i64 = __alloca(BLS_FE2)
    let al: i64 = __alloca(BLS_FE2)
    let x0: i64 = __alloca(BLS_FE2)
    let t: i64 = __alloca(BLS_FE2)
    let m1: i64 = __alloca(BLS_FE2)
    let e: i64 = bls_f2_pow(b, a1, f, b + BLS_EXP + 96, 6)
    mut e = bls_f2_sqr(b, al, a1)
    mut e = bls_f2_mul(b, al, al, f)
    mut e = bls_f2_mul(b, x0, a1, f)
    // alpha = -1: x = u x0 = -x0_1 + x0_0 u
    mut e = bls_f2_one(b, m1)
    mut e = bls_f2_neg(b, m1, m1)
    let minus: i64 = bls_f2_eq(al, m1)
    mut e = bls_fp_neg(b, h, x0 + BLS_FE)
    mut e = bls_fp_copy(h + BLS_FE, x0)
    // else x = (1 + alpha)^((p - 1) / 2) x0
    mut e = bls_f2_one(b, t)
    mut e = bls_f2_add(b, t, t, al)
    mut e = bls_f2_pow(b, t, t, b + BLS_EXP + 144, 6)
    mut e = bls_f2_mul(b, t, t, x0)
    mut e = bls_f2_cmov(h, t, 1 - minus)
    mut e = bls_f2_sqr(b, t, h)
    mut r = bls_f2_eq(t, f)
}

// 1 when y is the larger of y and -y: by y1, or by y0 when y1 is 0.
fn bls_f2_large(b: i64, f: i64) (r: i64) {
    let z: i64 = bls_fp_is_zero(f + BLS_FE)
    mut r = (z & bls_fp_large(b, f)) | ((1 - z) & bls_fp_large(b, f + BLS_FE))
}

// --- Fp6 and Fp12 ----------------------------------------------------------

fn bls_f6_add(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    for i in 0..3 {
        mut r = bls_f2_add(b, h + i * BLS_FE2, f + i * BLS_FE2, g + i * BLS_FE2)
    }
}

fn bls_f6_sub(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    for i in 0..3 {
        mut r = bls_f2_sub(b, h + i * BLS_FE2, f + i * BLS_FE2, g + i * BLS_FE2)
    }
}

fn bls_f6_neg(b: i64, h: i64, f: i64) (r: i64) {
    for i in 0..3 {
        mut r = bls_f2_neg(b, h + i * BLS_FE2, f + i * BLS_FE2)
    }
}

fn bls_f6_copy(h: i64, f: i64) (r: i64) {
    for i in 0..90 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn bls_f6_zero(h: i64) (r: i64) {
    for i in 0..90 {
        __mem_store(h + i * 8, 0)
    }
    mut r = 0
}

// h = f g (Karatsuba over the three parts, v^3 = 1 + u).  h may be f or g.
fn bls_f6_mul(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE2)
    let t1: i64 = __alloca(BLS_FE2)
    let t2: i64 = __alloca(BLS_FE2)
    let s: i64 = __alloca(BLS_FE2)
    let u: i64 = __alloca(BLS_FE2)
    let c0: i64 = __alloca(BLS_FE2)
    let c1: i64 = __alloca(BLS_FE2)
    let f1: i64 = f + BLS_FE2
    let f2: i64 = f + 2 * BLS_FE2
    let g1: i64 = g + BLS_FE2
    let g2: i64 = g + 2 * BLS_FE2
    mut r = bls_f2_mul(b, t0, f, g)
    mut r = bls_f2_mul(b, t1, f1, g1)
    mut r = bls_f2_mul(b, t2, f2, g2)
    // c0 = t0 + xi ((f1 + f2)(g1 + g2) - t1 - t2)
    mut r = bls_f2_add(b, s, f1, f2)
    mut r = bls_f2_add(b, u, g1, g2)
    mut r = bls_f2_mul(b, s, s, u)
    mut r = bls_f2_sub(b, s, s, t1)
    mut r = bls_f2_sub(b, s, s, t2)
    mut r = bls_f2_mul_xi(b, s, s)
    mut r = bls_f2_add(b, c0, t0, s)
    // c1 = (f0 + f1)(g0 + g1) - t0 - t1 + xi t2
    mut r = bls_f2_add(b, s, f, f1)
    mut r = bls_f2_add(b, u, g, g1)
    mut r = bls_f2_mul(b, s, s, u)
    mut r = bls_f2_sub(b, s, s, t0)
    mut r = bls_f2_sub(b, s, s, t1)
    mut r = bls_f2_mul_xi(b, u, t2)
    mut r = bls_f2_add(b, c1, s, u)
    // c2 = (f0 + f2)(g0 + g2) - t0 - t2 + t1
    mut r = bls_f2_add(b, s, f, f2)
    mut r = bls_f2_add(b, u, g, g2)
    mut r = bls_f2_mul(b, s, s, u)
    mut r = bls_f2_sub(b, s, s, t0)
    mut r = bls_f2_sub(b, s, s, t2)
    mut r = bls_f2_add(b, h + 2 * BLS_FE2, s, t1)
    mut r = bls_f2_copy(h, c0)
    mut r = bls_f2_copy(h + BLS_FE2, c1)
}

// h = f v = xi f2 + f0 v + f1 v^2.  h may be f.
fn bls_f6_mul_v(b: i64, h: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_mul_xi(b, t, f + 2 * BLS_FE2)
    mut r = bls_f2_copy(h + 2 * BLS_FE2, f + BLS_FE2)
    mut r = bls_f2_copy(h + BLS_FE2, f)
    mut r = bls_f2_copy(h, t)
}

// h = 1 / f
fn bls_f6_inv(b: i64, h: i64, f: i64) (r: i64) {
    let c0: i64 = __alloca(BLS_FE2)
    let c1: i64 = __alloca(BLS_FE2)
    let c2: i64 = __alloca(BLS_FE2)
    let t: i64 = __alloca(BLS_FE2)
    let s: i64 = __alloca(BLS_FE2)
    let f1: i64 = f + BLS_FE2
    let f2: i64 = f + 2 * BLS_FE2
    // c0 = f0^2 - xi f1 f2, c1 = xi f2^2 - f0 f1, c2 = f1^2 - f0 f2
    mut r = bls_f2_sqr(b, c0, f)
    mut r = bls_f2_mul(b, t, f1, f2)
    mut r = bls_f2_mul_xi(b, t, t)
    mut r = bls_f2_sub(b, c0, c0, t)
    mut r = bls_f2_sqr(b, c1, f2)
    mut r = bls_f2_mul_xi(b, c1, c1)
    mut r = bls_f2_mul(b, t, f, f1)
    mut r = bls_f2_sub(b, c1, c1, t)
    mut r = bls_f2_sqr(b, c2, f1)
    mut r = bls_f2_mul(b, t, f, f2)
    mut r = bls_f2_sub(b, c2, c2, t)
    // t = f0 c0 + xi (f2 c1 + f1 c2)
    mut r = bls_f2_mul(b, t, f2, c1)
    mut r = bls_f2_mul(b, s, f1, c2)
    mut r = bls_f2_add(b, t, t, s)
    mut r = bls_f2_mul_xi(b, t, t)
    mut r = bls_f2_mul(b, s, f, c0)
    mut r = bls_f2_add(b, t, t, s)
    mut r = bls_f2_inv(b, t, t)
    mut r = bls_f2_mul(b, h, c0, t)
    mut r = bls_f2_mul(b, h + BLS_FE2, c1, t)
    mut r = bls_f2_mul(b, h + 2 * BLS_FE2, c2, t)
}

fn bls_f12_copy(h: i64, f: i64) (r: i64) {
    for i in 0..180 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

fn bls_f12_one(b: i64, h: i64) (r: i64) {
    for i in 0..180 {
        __mem_store(h + i * 8, 0)
    }
    mut r = bls_fp_one(b, h)
}

fn bls_f12_eq(f: i64, g: i64) (r: i64) {
    mut r = bls_same(view([i64], f, 180), view([i64], g, 180))
}

// h = f g = (a c + v b d) + ((a + b)(c + d) - a c - b d) w.  h may be f or g.
fn bls_f12_mul(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE6)
    let t1: i64 = __alloca(BLS_FE6)
    let s: i64 = __alloca(BLS_FE6)
    let u: i64 = __alloca(BLS_FE6)
    mut r = bls_f6_mul(b, t0, f, g)
    mut r = bls_f6_mul(b, t1, f + BLS_FE6, g + BLS_FE6)
    mut r = bls_f6_add(b, s, f, f + BLS_FE6)
    mut r = bls_f6_add(b, u, g, g + BLS_FE6)
    mut r = bls_f6_mul(b, s, s, u)
    mut r = bls_f6_sub(b, s, s, t0)
    mut r = bls_f6_sub(b, h + BLS_FE6, s, t1)
    mut r = bls_f6_mul_v(b, t1, t1)
    mut r = bls_f6_add(b, h, t0, t1)
}

// h = f^2 = ((a + b)(a + v b) - t - v t) + 2 t w with t = a b
fn bls_f12_sqr(b: i64, h: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE6)
    let s: i64 = __alloca(BLS_FE6)
    let u: i64 = __alloca(BLS_FE6)
    mut r = bls_f6_mul(b, t, f, f + BLS_FE6)
    mut r = bls_f6_add(b, s, f, f + BLS_FE6)
    mut r = bls_f6_mul_v(b, u, f + BLS_FE6)
    mut r = bls_f6_add(b, u, u, f)
    mut r = bls_f6_mul(b, s, s, u)
    mut r = bls_f6_sub(b, s, s, t)
    mut r = bls_f6_mul_v(b, u, t)
    mut r = bls_f6_sub(b, h, s, u)
    mut r = bls_f6_add(b, h + BLS_FE6, t, t)
}

// h = a - b w (the power p^6)
fn bls_f12_conj(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_f6_copy(h, f)
    mut r = bls_f6_neg(b, h + BLS_FE6, f + BLS_FE6)
}

// h = 1 / f = (a - b w) / (a^2 - v b^2)
fn bls_f12_inv(b: i64, h: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE6)
    let s: i64 = __alloca(BLS_FE6)
    mut r = bls_f6_mul(b, t, f, f)
    mut r = bls_f6_mul(b, s, f + BLS_FE6, f + BLS_FE6)
    mut r = bls_f6_mul_v(b, s, s)
    mut r = bls_f6_sub(b, t, t, s)
    mut r = bls_f6_inv(b, t, t)
    mut r = bls_f6_mul(b, h, f, t)
    mut r = bls_f6_mul(b, h + BLS_FE6, f + BLS_FE6, t)
    mut r = bls_f6_neg(b, h + BLS_FE6, h + BLS_FE6)
}

// h = f^p (k 1) or f^(p^2) (k 2): the part of w^e (e = 2 i + j, i of v)
// conjugated (k 1) and times the constant of e.
fn bls_f12_frob(b: i64, h: i64, f: i64, k: i64) (r: i64) {
    let c: i64 = b + BLS_FROB1
    if k == 2 { mut c = b + BLS_FROB2 }
    for j in 0..2 {
        for i in 0..3 {
            let a: i64 = j * BLS_FE6 + i * BLS_FE2
            if k == 1 {
                mut r = bls_f2_conj(b, h + a, f + a)
                mut r = bls_f2_mul(b, h + a, h + a, c + (2 * i + j) * BLS_FE2)
            } else {
                mut r = bls_f2_mul(b, h + a, f + a, c + (2 * i + j) * BLS_FE2)
            }
        }
    }
}

// h = f^e for the public exponent of n words at e.  h may be f.
fn bls_f12_pow(b: i64, h: i64, f: i64, e: i64, n: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE12)
    let x: i64 = __alloca(BLS_FE12)
    mut r = bls_f12_copy(x, f)
    mut r = bls_f12_one(b, a)
    let top: i64 = n * 64 - 1
    while top > 0 && ((__mem_load(e + (top >> 6) * 8) >> (top & 63)) & 1) == 0 {
        mut top = top - 1
    }
    let i: i64 = top
    while i >= 0 {
        mut r = bls_f12_sqr(b, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_f12_mul(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_f12_copy(h, a)
}

// h = f^x for x the seed of the curve (negative: the conjugate of f^|x|,
// for f in the cyclotomic subgroup)
fn bls_f12_expx(b: i64, h: i64, f: i64) (r: i64) {
    let e: i64 = __alloca(8)
    __mem_store(e, BLS_X)
    mut r = bls_f12_cpow(b, h, f, e, 1)
    mut r = bls_f12_conj(b, h, h)
}

// h = f (a0 + a1 v), for a0, a1 of Fp2 (a line): 5 products of Fp2.
// h may be f.
fn bls_f6_mul01(b: i64, h: i64, f: i64, a0: i64, a1: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE2)
    let t1: i64 = __alloca(BLS_FE2)
    let s: i64 = __alloca(BLS_FE2)
    let u: i64 = __alloca(BLS_FE2)
    let c0: i64 = __alloca(BLS_FE2)
    let f1: i64 = f + BLS_FE2
    let f2: i64 = f + 2 * BLS_FE2
    mut r = bls_f2_mul(b, t0, f, a0)
    mut r = bls_f2_mul(b, t1, f1, a1)
    // c0 = f0 a0 + xi f2 a1
    mut r = bls_f2_mul(b, s, f2, a1)
    mut r = bls_f2_mul_xi(b, s, s)
    mut r = bls_f2_add(b, c0, t0, s)
    // c1 = (f0 + f1)(a0 + a1) - f0 a0 - f1 a1
    mut r = bls_f2_add(b, s, f, f1)
    mut r = bls_f2_add(b, u, a0, a1)
    mut r = bls_f2_mul(b, s, s, u)
    mut r = bls_f2_sub(b, s, s, t0)
    mut r = bls_f2_sub(b, s, s, t1)
    // c2 = f1 a1 + f2 a0
    mut r = bls_f2_mul(b, u, f2, a0)
    mut r = bls_f2_add(b, h + 2 * BLS_FE2, t1, u)
    mut r = bls_f2_copy(h + BLS_FE2, s)
    mut r = bls_f2_copy(h, c0)
}

// h = f (b1 v) = xi f2 b1 + f0 b1 v + f1 b1 v^2.  h may be f.
fn bls_f6_mul1(b: i64, h: i64, f: i64, b1: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_mul(b, t, f + 2 * BLS_FE2, b1)
    mut r = bls_f2_mul_xi(b, t, t)
    mut r = bls_f2_mul(b, h + 2 * BLS_FE2, f + BLS_FE2, b1)
    mut r = bls_f2_mul(b, h + BLS_FE2, f, b1)
    mut r = bls_f2_copy(h, t)
}

// h = f (A + B w) for the line A = a0 + a1 v, B = b1 v: (f0 A + v f1 B) +
// ((f0 + f1)(A + B) - f0 A - f1 B) w.  h may be f.
fn bls_f12_mul_line(b: i64, h: i64, f: i64, a0: i64, a1: i64, b1: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE6)
    let t1: i64 = __alloca(BLS_FE6)
    let s: i64 = __alloca(BLS_FE6)
    let ab: i64 = __alloca(BLS_FE2)
    mut r = bls_f6_mul01(b, t0, f, a0, a1)
    mut r = bls_f6_mul1(b, t1, f + BLS_FE6, b1)
    mut r = bls_f6_add(b, s, f, f + BLS_FE6)
    mut r = bls_f2_add(b, ab, a1, b1)
    mut r = bls_f6_mul01(b, s, s, a0, ab)
    mut r = bls_f6_sub(b, s, s, t0)
    mut r = bls_f6_sub(b, h + BLS_FE6, s, t1)
    mut r = bls_f6_mul_v(b, t1, t1)
    mut r = bls_f6_add(b, h, t0, t1)
}

// The coefficient of w^e of f (e = 2 i + j: i of v, j of w), an Fp2.
fn bls_f12_at(f: i64, e: i64) (r: i64) {
    mut r = f + (e & 1) * BLS_FE6 + (e >> 1) * BLS_FE2
}

// (x + y s)^2 = (x^2 + xi y^2) + 2 x y s in Fp4 = Fp2[s] / (s^2 - xi), into
// hx, hy
fn bls_f4_sqr(b: i64, hx: i64, hy: i64, x: i64, y: i64) (r: i64) {
    let x2: i64 = __alloca(BLS_FE2)
    let y2: i64 = __alloca(BLS_FE2)
    let t: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_sqr(b, x2, x)
    mut r = bls_f2_sqr(b, y2, y)
    mut r = bls_f2_add(b, t, x, y)
    mut r = bls_f2_sqr(b, t, t)
    mut r = bls_f2_sub(b, t, t, x2)
    mut r = bls_f2_sub(b, hy, t, y2)
    mut r = bls_f2_mul_xi(b, y2, y2)
    mut r = bls_f2_add(b, hx, x2, y2)
}

// h = 3 t + 2 k a (k 1, -1) of three numbers of Fp2
fn bls_f2_3t2a(b: i64, h: i64, t: i64, a: i64, k: i64) (r: i64) {
    let s: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_add(b, s, t, t)
    mut r = bls_f2_add(b, s, s, t)
    if k == 1 {
        mut r = bls_f2_add(b, s, s, a)
        mut r = bls_f2_add(b, h, s, a)
    } else {
        mut r = bls_f2_sub(b, s, s, a)
        mut r = bls_f2_sub(b, h, s, a)
    }
}

// h = f^2 for f in the cyclotomic subgroup (Granger and Scott): with Fp12 =
// Fp4[w] / (w^3 - s) and f = A0 + A1 w + A2 w^2, f^2 = (3 A0^2 - 2 conj(A0))
// + (3 s A2^2 + 2 conj(A1)) w + (3 A1^2 - 2 conj(A2)) w^2.  h may be f.
fn bls_f12_cyc_sqr(b: i64, h: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(6 * BLS_FE2)
    let o: i64 = __alloca(BLS_FE12)
    // the squares of A0 = (c0, c3), A1 = (c1, c4), A2 = (c2, c5)
    for i in 0..3 {
        mut r = bls_f4_sqr(b, t + 2 * i * BLS_FE2, t + (2 * i + 1) * BLS_FE2, bls_f12_at(f, i), bls_f12_at(f, i + 3))
    }
    // A0: 3 t0 - 2 conj(A0)
    mut r = bls_f2_3t2a(b, bls_f12_at(o, 0), t, bls_f12_at(f, 0), 0 - 1)
    mut r = bls_f2_3t2a(b, bls_f12_at(o, 3), t + BLS_FE2, bls_f12_at(f, 3), 1)
    // A1: 3 s t2 + 2 conj(A1), s (x + y s) = xi y + x s
    let st: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_mul_xi(b, st, t + 5 * BLS_FE2)
    mut r = bls_f2_3t2a(b, bls_f12_at(o, 1), st, bls_f12_at(f, 1), 1)
    mut r = bls_f2_3t2a(b, bls_f12_at(o, 4), t + 4 * BLS_FE2, bls_f12_at(f, 4), 0 - 1)
    // A2: 3 t1 - 2 conj(A2)
    mut r = bls_f2_3t2a(b, bls_f12_at(o, 2), t + 2 * BLS_FE2, bls_f12_at(f, 2), 0 - 1)
    mut r = bls_f2_3t2a(b, bls_f12_at(o, 5), t + 3 * BLS_FE2, bls_f12_at(f, 5), 1)
    mut r = bls_f12_copy(h, o)
}

// h = f^e in the cyclotomic subgroup, for the public exponent of n words
// at e.  h may be f.
fn bls_f12_cpow(b: i64, h: i64, f: i64, e: i64, n: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE12)
    let x: i64 = __alloca(BLS_FE12)
    mut r = bls_f12_copy(x, f)
    mut r = bls_f12_one(b, a)
    let top: i64 = n * 64 - 1
    while top > 0 && ((__mem_load(e + (top >> 6) * 8) >> (top & 63)) & 1) == 0 {
        mut top = top - 1
    }
    let i: i64 = top
    while i >= 0 {
        mut r = bls_f12_cyc_sqr(b, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_f12_mul(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_f12_copy(h, a)
}

// --- the group G1 ----------------------------------------------------------
// A point is (X : Y : Z) of Fp, 3 BLS_FE bytes.

fn bls_g1_size() (r: i64) {
    mut r = 3 * BLS_FE
}

// A new point of G1 from the heap, the point at infinity.
fn bls_g1_new(b: i64) (r: i64) {
    mut r = bls_mem(3 * BLS_FE)
    let e: i64 = bls_g1_zero(b, r)
}

// The generator of G1 (in the context: do not change it).
fn bls_g1_base(b: i64) (r: i64) {
    mut r = b + BLS_G1
}

// h = the point at infinity (0 : 1 : 0)
fn bls_g1_zero(b: i64, h: i64) (r: i64) {
    mut r = bls_fp_zero(h)
    mut r = bls_fp_one(b, h + BLS_FE)
    mut r = bls_fp_zero(h + 2 * BLS_FE)
}

fn bls_g1_copy(h: i64, f: i64) (r: i64) {
    for i in 0..3 * 15 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

// h = f where bit is 1
fn bls_g1_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = bls_cmov(view([i64], h, 3 * 15), view([i64], f, 3 * 15), bit)
}

fn bls_g1_neg(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_fp_copy(h, f)
    mut r = bls_fp_neg(b, h + BLS_FE, f + BLS_FE)
    mut r = bls_fp_copy(h + 2 * BLS_FE, f + 2 * BLS_FE)
}

// 1 when f is the point at infinity
fn bls_g1_is_zero(f: i64) (r: i64) {
    mut r = bls_fp_is_zero(f + 2 * BLS_FE)
}

// 1 when f and g are the same point: X1 Z2 = X2 Z1 and Y1 Z2 = Y2 Z1
fn bls_g1_eq(b: i64, f: i64, g: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE)
    let c: i64 = __alloca(BLS_FE)
    mut r = bls_fp_mul(b, a, f, g + 2 * BLS_FE)
    mut r = bls_fp_mul(b, c, g, f + 2 * BLS_FE)
    let one: i64 = bls_fp_eq(a, c)
    mut r = bls_fp_mul(b, a, f + BLS_FE, g + 2 * BLS_FE)
    mut r = bls_fp_mul(b, c, g + BLS_FE, f + 2 * BLS_FE)
    mut r = one & bls_fp_eq(a, c)
}

// h = f + g (Renes, Costello and Batina, algorithm 7: complete, a = 0).
// h may be f or g.
fn bls_g1_add(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE)
    let t1: i64 = __alloca(BLS_FE)
    let t2: i64 = __alloca(BLS_FE)
    let t3: i64 = __alloca(BLS_FE)
    let t4: i64 = __alloca(BLS_FE)
    let x3: i64 = __alloca(BLS_FE)
    let y3: i64 = __alloca(BLS_FE)
    let z3: i64 = __alloca(BLS_FE)
    let b3: i64 = b + BLS_B3G1
    let x1: i64 = f
    let y1: i64 = f + BLS_FE
    let z1: i64 = f + 2 * BLS_FE
    let x2: i64 = g
    let y2: i64 = g + BLS_FE
    let z2: i64 = g + 2 * BLS_FE
    mut r = bls_fp_mul(b, t0, x1, x2)
    mut r = bls_fp_mul(b, t1, y1, y2)
    mut r = bls_fp_mul(b, t2, z1, z2)
    mut r = bls_fp_add(b, t3, x1, y1)
    mut r = bls_fp_add(b, t4, x2, y2)
    mut r = bls_fp_mul(b, t3, t3, t4)
    mut r = bls_fp_add(b, t4, t0, t1)
    mut r = bls_fp_sub(b, t3, t3, t4)
    mut r = bls_fp_add(b, t4, y1, z1)
    mut r = bls_fp_add(b, x3, y2, z2)
    mut r = bls_fp_mul(b, t4, t4, x3)
    mut r = bls_fp_add(b, x3, t1, t2)
    mut r = bls_fp_sub(b, t4, t4, x3)
    mut r = bls_fp_add(b, x3, x1, z1)
    mut r = bls_fp_add(b, y3, x2, z2)
    mut r = bls_fp_mul(b, x3, x3, y3)
    mut r = bls_fp_add(b, y3, t0, t2)
    mut r = bls_fp_sub(b, y3, x3, y3)
    mut r = bls_fp_add(b, x3, t0, t0)
    mut r = bls_fp_add(b, t0, x3, t0)
    mut r = bls_fp_mul(b, t2, b3, t2)
    mut r = bls_fp_add(b, z3, t1, t2)
    mut r = bls_fp_sub(b, t1, t1, t2)
    mut r = bls_fp_mul(b, y3, b3, y3)
    mut r = bls_fp_mul(b, x3, t4, y3)
    mut r = bls_fp_mul(b, t2, t3, t1)
    mut r = bls_fp_sub(b, x3, t2, x3)
    mut r = bls_fp_mul(b, y3, y3, t0)
    mut r = bls_fp_mul(b, t1, t1, z3)
    mut r = bls_fp_add(b, y3, t1, y3)
    mut r = bls_fp_mul(b, t0, t0, t3)
    mut r = bls_fp_mul(b, z3, z3, t4)
    mut r = bls_fp_add(b, z3, z3, t0)
    mut r = bls_fp_copy(h, x3)
    mut r = bls_fp_copy(h + BLS_FE, y3)
    mut r = bls_fp_copy(h + 2 * BLS_FE, z3)
}

// h = 2 f (algorithm 9).  h may be f.
fn bls_g1_dbl(b: i64, h: i64, f: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE)
    let t1: i64 = __alloca(BLS_FE)
    let t2: i64 = __alloca(BLS_FE)
    let x3: i64 = __alloca(BLS_FE)
    let y3: i64 = __alloca(BLS_FE)
    let z3: i64 = __alloca(BLS_FE)
    let b3: i64 = b + BLS_B3G1
    let x: i64 = f
    let y: i64 = f + BLS_FE
    let z: i64 = f + 2 * BLS_FE
    mut r = bls_fp_mul(b, t0, y, y)
    mut r = bls_fp_add(b, z3, t0, t0)
    mut r = bls_fp_add(b, z3, z3, z3)
    mut r = bls_fp_add(b, z3, z3, z3)
    mut r = bls_fp_mul(b, t1, y, z)
    mut r = bls_fp_mul(b, t2, z, z)
    mut r = bls_fp_mul(b, t2, b3, t2)
    mut r = bls_fp_mul(b, x3, t2, z3)
    mut r = bls_fp_add(b, y3, t0, t2)
    mut r = bls_fp_mul(b, z3, t1, z3)
    mut r = bls_fp_add(b, t1, t2, t2)
    mut r = bls_fp_add(b, t2, t1, t2)
    mut r = bls_fp_sub(b, t0, t0, t2)
    mut r = bls_fp_mul(b, y3, t0, y3)
    mut r = bls_fp_add(b, y3, x3, y3)
    mut r = bls_fp_mul(b, t1, x, y)
    mut r = bls_fp_mul(b, x3, t0, t1)
    mut r = bls_fp_add(b, x3, x3, x3)
    mut r = bls_fp_copy(h, x3)
    mut r = bls_fp_copy(h + BLS_FE, y3)
    mut r = bls_fp_copy(h + 2 * BLS_FE, z3)
}

// x = X / Z, y = Y / Z (0 and 0 for the point at infinity)
fn bls_g1_affine(b: i64, x: i64, y: i64, f: i64) (r: i64) {
    let zi: i64 = __alloca(BLS_FE)
    mut r = bls_fp_inv(b, zi, f + 2 * BLS_FE)
    mut r = bls_fp_mul(b, x, f, zi)
    mut r = bls_fp_mul(b, y, f + BLS_FE, zi)
}

// h = e f for the public number e of n words at e (a time that depends on
// e): the cofactor and the order of the group
fn bls_g1_mul_raw(b: i64, h: i64, f: i64, e: i64, n: i64) (r: i64) {
    let a: i64 = __alloca(3 * BLS_FE)
    let x: i64 = __alloca(3 * BLS_FE)
    mut r = bls_g1_copy(x, f)
    mut r = bls_g1_zero(b, a)
    let i: i64 = n * 64 - 1
    while i >= 0 {
        mut r = bls_g1_dbl(b, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_g1_add(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_g1_copy(h, a)
}

// 1 when the point f of the curve lies in the group of order r: phi(f) =
// -x^2 f with phi(x, y) = (beta x, y) (Scott 2021), for a point of E
fn bls_g1_in_group(b: i64, f: i64) (r: i64) {
    let a: i64 = __alloca(3 * BLS_FE)
    let c: i64 = __alloca(3 * BLS_FE)
    mut r = bls_g1_mul_raw(b, a, f, b + BLS_X2, 2)
    mut r = bls_g1_neg(b, a, a)
    mut r = bls_fp_mul(b, c, f, b + BLS_PSI)
    mut r = bls_fp_copy(c + BLS_FE, f + BLS_FE)
    mut r = bls_fp_copy(c + 2 * BLS_FE, f + 2 * BLS_FE)
    mut r = bls_g1_eq(b, a, c)
}

// h = k1 P1 + ... + kn Pn: the n points one after the other from pts on,
// the n scalars (80 bytes each) from ks on.  In windows of 4 bits; each
// multiple of a point is chosen from all 16 with masks, so the time does
// not depend on the scalars.  h may be one of the points.
fn bls_g1_msm(b: i64, h: i64, pts: i64, ks: *u8, n: i64) (r: i64) secret ks {
    let ps: i64 = 3 * BLS_FE
    let tab: i64 = __malloc(n * 16 * ps)
    let dig: i64 = __malloc(n * 80)
    let acc: i64 = __alloca(3 * BLS_FE)
    let sel: i64 = __alloca(3 * BLS_FE)
    for i in 0..n {
        let t: i64 = tab + i * 16 * ps
        mut r = bls_g1_zero(b, t)
        for j in 1..16 {
            mut r = bls_g1_add(b, t + j * ps, t + (j - 1) * ps, pts + i * ps)
        }
        mut r = bls_fr_out(b, dig + i * 80, ks + i * 80)
    }
    mut r = bls_g1_zero(b, acc)
    let w: i64 = 63
    while w >= 0 {
        if w < 63 {
            for k in 0..4 {
                mut r = bls_g1_dbl(b, acc, acc)
            }
        }
        // the digit of window w: bits 4 w to 4 w + 3
        let q: i64 = 4 * w
        let d: i64 = q / 26
        let sh: i64 = q % 26
        for i in 0..n {
            let v: i64 = __mem_load(dig + i * 80 + d * 8) >> sh
            if sh > 22 && d < 9 {
                mut v = v | (__mem_load(dig + i * 80 + d * 8 + 8) << (26 - sh))
            }
            mut v = v & 15
            let t: i64 = tab + i * 16 * ps
            mut r = bls_g1_copy(sel, t)
            for j in 1..16 {
                // 1 when j is v: j ^ v is 0
                let x: i64 = j ^ v
                mut r = bls_g1_cmov(sel, t + j * ps, 1 - (((x | (0 - x)) >> 63) & 1))
            }
            mut r = bls_g1_add(b, acc, acc, sel)
        }
        mut w = w - 1
    }
    mut r = bls_g1_copy(h, acc)
    for i in 0..n * 10 {
        __mem_store(dig + i * 8, 0)
    }
    for i in 0..n * 16 * ps / 8 {
        __mem_store(tab + i * 8, 0)
    }
    __release(dig, n * 80)
    __release(tab, n * 16 * ps)
}

// h = k f for the scalar k, in a time that does not depend on k
fn bls_g1_mul(b: i64, h: i64, f: i64, k: *u8) (r: i64) secret k {
    mut r = bls_g1_msm(b, h, f, k, 1)
}

// --- the group G2 ----------------------------------------------------------
// A point is (X : Y : Z) of Fp2, 3 BLS_FE2 bytes.

fn bls_g2_size() (r: i64) {
    mut r = 3 * BLS_FE2
}

// A new point of G2 from the heap, the point at infinity.
fn bls_g2_new(b: i64) (r: i64) {
    mut r = bls_mem(3 * BLS_FE2)
    let e: i64 = bls_g2_zero(b, r)
}

// The generator of G2 (in the context: do not change it).
fn bls_g2_base(b: i64) (r: i64) {
    mut r = b + BLS_G2
}

// h = the point at infinity (0 : 1 : 0)
fn bls_g2_zero(b: i64, h: i64) (r: i64) {
    mut r = bls_f2_zero(h)
    mut r = bls_f2_one(b, h + BLS_FE2)
    mut r = bls_f2_zero(h + 2 * BLS_FE2)
}

fn bls_g2_copy(h: i64, f: i64) (r: i64) {
    for i in 0..3 * 30 {
        __mem_store(h + i * 8, __mem_load(f + i * 8))
    }
    mut r = 0
}

// h = f where bit is 1
fn bls_g2_cmov(h: i64, f: i64, bit: i64) (r: i64) {
    mut r = bls_cmov(view([i64], h, 3 * 30), view([i64], f, 3 * 30), bit)
}

fn bls_g2_neg(b: i64, h: i64, f: i64) (r: i64) {
    mut r = bls_f2_copy(h, f)
    mut r = bls_f2_neg(b, h + BLS_FE2, f + BLS_FE2)
    mut r = bls_f2_copy(h + 2 * BLS_FE2, f + 2 * BLS_FE2)
}

// 1 when f is the point at infinity
fn bls_g2_is_zero(f: i64) (r: i64) {
    mut r = bls_f2_is_zero(f + 2 * BLS_FE2)
}

// 1 when f and g are the same point: X1 Z2 = X2 Z1 and Y1 Z2 = Y2 Z1
fn bls_g2_eq(b: i64, f: i64, g: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE2)
    let c: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_mul(b, a, f, g + 2 * BLS_FE2)
    mut r = bls_f2_mul(b, c, g, f + 2 * BLS_FE2)
    let one: i64 = bls_f2_eq(a, c)
    mut r = bls_f2_mul(b, a, f + BLS_FE2, g + 2 * BLS_FE2)
    mut r = bls_f2_mul(b, c, g + BLS_FE2, f + 2 * BLS_FE2)
    mut r = one & bls_f2_eq(a, c)
}

// h = f + g (Renes, Costello and Batina, algorithm 7: complete, a = 0).
// h may be f or g.
fn bls_g2_add(b: i64, h: i64, f: i64, g: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE2)
    let t1: i64 = __alloca(BLS_FE2)
    let t2: i64 = __alloca(BLS_FE2)
    let t3: i64 = __alloca(BLS_FE2)
    let t4: i64 = __alloca(BLS_FE2)
    let x3: i64 = __alloca(BLS_FE2)
    let y3: i64 = __alloca(BLS_FE2)
    let z3: i64 = __alloca(BLS_FE2)
    let b3: i64 = b + BLS_B3G2
    let x1: i64 = f
    let y1: i64 = f + BLS_FE2
    let z1: i64 = f + 2 * BLS_FE2
    let x2: i64 = g
    let y2: i64 = g + BLS_FE2
    let z2: i64 = g + 2 * BLS_FE2
    mut r = bls_f2_mul(b, t0, x1, x2)
    mut r = bls_f2_mul(b, t1, y1, y2)
    mut r = bls_f2_mul(b, t2, z1, z2)
    mut r = bls_f2_add(b, t3, x1, y1)
    mut r = bls_f2_add(b, t4, x2, y2)
    mut r = bls_f2_mul(b, t3, t3, t4)
    mut r = bls_f2_add(b, t4, t0, t1)
    mut r = bls_f2_sub(b, t3, t3, t4)
    mut r = bls_f2_add(b, t4, y1, z1)
    mut r = bls_f2_add(b, x3, y2, z2)
    mut r = bls_f2_mul(b, t4, t4, x3)
    mut r = bls_f2_add(b, x3, t1, t2)
    mut r = bls_f2_sub(b, t4, t4, x3)
    mut r = bls_f2_add(b, x3, x1, z1)
    mut r = bls_f2_add(b, y3, x2, z2)
    mut r = bls_f2_mul(b, x3, x3, y3)
    mut r = bls_f2_add(b, y3, t0, t2)
    mut r = bls_f2_sub(b, y3, x3, y3)
    mut r = bls_f2_add(b, x3, t0, t0)
    mut r = bls_f2_add(b, t0, x3, t0)
    mut r = bls_f2_mul(b, t2, b3, t2)
    mut r = bls_f2_add(b, z3, t1, t2)
    mut r = bls_f2_sub(b, t1, t1, t2)
    mut r = bls_f2_mul(b, y3, b3, y3)
    mut r = bls_f2_mul(b, x3, t4, y3)
    mut r = bls_f2_mul(b, t2, t3, t1)
    mut r = bls_f2_sub(b, x3, t2, x3)
    mut r = bls_f2_mul(b, y3, y3, t0)
    mut r = bls_f2_mul(b, t1, t1, z3)
    mut r = bls_f2_add(b, y3, t1, y3)
    mut r = bls_f2_mul(b, t0, t0, t3)
    mut r = bls_f2_mul(b, z3, z3, t4)
    mut r = bls_f2_add(b, z3, z3, t0)
    mut r = bls_f2_copy(h, x3)
    mut r = bls_f2_copy(h + BLS_FE2, y3)
    mut r = bls_f2_copy(h + 2 * BLS_FE2, z3)
}

// h = 2 f (algorithm 9).  h may be f.
fn bls_g2_dbl(b: i64, h: i64, f: i64) (r: i64) {
    let t0: i64 = __alloca(BLS_FE2)
    let t1: i64 = __alloca(BLS_FE2)
    let t2: i64 = __alloca(BLS_FE2)
    let x3: i64 = __alloca(BLS_FE2)
    let y3: i64 = __alloca(BLS_FE2)
    let z3: i64 = __alloca(BLS_FE2)
    let b3: i64 = b + BLS_B3G2
    let x: i64 = f
    let y: i64 = f + BLS_FE2
    let z: i64 = f + 2 * BLS_FE2
    mut r = bls_f2_mul(b, t0, y, y)
    mut r = bls_f2_add(b, z3, t0, t0)
    mut r = bls_f2_add(b, z3, z3, z3)
    mut r = bls_f2_add(b, z3, z3, z3)
    mut r = bls_f2_mul(b, t1, y, z)
    mut r = bls_f2_mul(b, t2, z, z)
    mut r = bls_f2_mul(b, t2, b3, t2)
    mut r = bls_f2_mul(b, x3, t2, z3)
    mut r = bls_f2_add(b, y3, t0, t2)
    mut r = bls_f2_mul(b, z3, t1, z3)
    mut r = bls_f2_add(b, t1, t2, t2)
    mut r = bls_f2_add(b, t2, t1, t2)
    mut r = bls_f2_sub(b, t0, t0, t2)
    mut r = bls_f2_mul(b, y3, t0, y3)
    mut r = bls_f2_add(b, y3, x3, y3)
    mut r = bls_f2_mul(b, t1, x, y)
    mut r = bls_f2_mul(b, x3, t0, t1)
    mut r = bls_f2_add(b, x3, x3, x3)
    mut r = bls_f2_copy(h, x3)
    mut r = bls_f2_copy(h + BLS_FE2, y3)
    mut r = bls_f2_copy(h + 2 * BLS_FE2, z3)
}

// x = X / Z, y = Y / Z (0 and 0 for the point at infinity)
fn bls_g2_affine(b: i64, x: i64, y: i64, f: i64) (r: i64) {
    let zi: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_inv(b, zi, f + 2 * BLS_FE2)
    mut r = bls_f2_mul(b, x, f, zi)
    mut r = bls_f2_mul(b, y, f + BLS_FE2, zi)
}

// h = e f for the public number e of n words at e (a time that depends on
// e): the cofactor and the order of the group
fn bls_g2_mul_raw(b: i64, h: i64, f: i64, e: i64, n: i64) (r: i64) {
    let a: i64 = __alloca(3 * BLS_FE2)
    let x: i64 = __alloca(3 * BLS_FE2)
    mut r = bls_g2_copy(x, f)
    mut r = bls_g2_zero(b, a)
    let i: i64 = n * 64 - 1
    while i >= 0 {
        mut r = bls_g2_dbl(b, a, a)
        if ((__mem_load(e + (i >> 6) * 8) >> (i & 63)) & 1) == 1 {
            mut r = bls_g2_add(b, a, a, x)
        }
        mut i = i - 1
    }
    mut r = bls_g2_copy(h, a)
}

// 1 when the point f of the twist lies in the group of order r: psi(f) =
// x f (Scott 2021), psi(X : Y : Z) = (conj(X) cx : conj(Y) cy : conj(Z))
fn bls_g2_in_group(b: i64, f: i64) (r: i64) {
    let a: i64 = __alloca(3 * BLS_FE2)
    let c: i64 = __alloca(3 * BLS_FE2)
    let e: i64 = __alloca(8)
    __mem_store(e, BLS_X)
    mut r = bls_g2_mul_raw(b, a, f, e, 1)
    mut r = bls_g2_neg(b, a, a)
    mut r = bls_f2_conj(b, c, f)
    mut r = bls_f2_mul(b, c, c, b + BLS_PSI + BLS_FE)
    mut r = bls_f2_conj(b, c + BLS_FE2, f + BLS_FE2)
    mut r = bls_f2_mul(b, c + BLS_FE2, c + BLS_FE2, b + BLS_PSI + 3 * BLS_FE)
    mut r = bls_f2_conj(b, c + 2 * BLS_FE2, f + 2 * BLS_FE2)
    mut r = bls_g2_eq(b, a, c)
}

// h = k1 P1 + ... + kn Pn: the n points one after the other from pts on,
// the n scalars (80 bytes each) from ks on.  In windows of 4 bits; each
// multiple of a point is chosen from all 16 with masks, so the time does
// not depend on the scalars.  h may be one of the points.
fn bls_g2_msm(b: i64, h: i64, pts: i64, ks: *u8, n: i64) (r: i64) secret ks {
    let ps: i64 = 3 * BLS_FE2
    let tab: i64 = __malloc(n * 16 * ps)
    let dig: i64 = __malloc(n * 80)
    let acc: i64 = __alloca(3 * BLS_FE2)
    let sel: i64 = __alloca(3 * BLS_FE2)
    for i in 0..n {
        let t: i64 = tab + i * 16 * ps
        mut r = bls_g2_zero(b, t)
        for j in 1..16 {
            mut r = bls_g2_add(b, t + j * ps, t + (j - 1) * ps, pts + i * ps)
        }
        mut r = bls_fr_out(b, dig + i * 80, ks + i * 80)
    }
    mut r = bls_g2_zero(b, acc)
    let w: i64 = 63
    while w >= 0 {
        if w < 63 {
            for k in 0..4 {
                mut r = bls_g2_dbl(b, acc, acc)
            }
        }
        // the digit of window w: bits 4 w to 4 w + 3
        let q: i64 = 4 * w
        let d: i64 = q / 26
        let sh: i64 = q % 26
        for i in 0..n {
            let v: i64 = __mem_load(dig + i * 80 + d * 8) >> sh
            if sh > 22 && d < 9 {
                mut v = v | (__mem_load(dig + i * 80 + d * 8 + 8) << (26 - sh))
            }
            mut v = v & 15
            let t: i64 = tab + i * 16 * ps
            mut r = bls_g2_copy(sel, t)
            for j in 1..16 {
                // 1 when j is v: j ^ v is 0
                let x: i64 = j ^ v
                mut r = bls_g2_cmov(sel, t + j * ps, 1 - (((x | (0 - x)) >> 63) & 1))
            }
            mut r = bls_g2_add(b, acc, acc, sel)
        }
        mut w = w - 1
    }
    mut r = bls_g2_copy(h, acc)
    for i in 0..n * 10 {
        __mem_store(dig + i * 8, 0)
    }
    for i in 0..n * 16 * ps / 8 {
        __mem_store(tab + i * 8, 0)
    }
    __release(dig, n * 80)
    __release(tab, n * 16 * ps)
}

// h = k f for the scalar k, in a time that does not depend on k
fn bls_g2_mul(b: i64, h: i64, f: i64, k: *u8) (r: i64) secret k {
    mut r = bls_g2_msm(b, h, f, k, 1)
}

// --- the constants ----------------------------------------------------------

// The constants of the context b, from their numbers (hex, as the texts
// give them).  The order matters: p and R^2 first, through which the others
// go into the form of Montgomery.
fn bls_consts(b: i64) (r: i64) {
    // p, r and the powers of R that the form of Montgomery needs
    mut r = bls_hex(b + BLS_P, 15, "1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab")
    mut r = bls_hex(b + BLS_R, 10, "73eda753299d7d483339d80809a1d80553bda402fffe5bfeffffffff00000001")
    mut r = bls_hex(b + BLS_R2P, 15, "f696ee04acd918c979001772d32f70a41442921eed21b145efee07b1df507af6ea66ec3a0132243aec641c34510070f")
    mut r = bls_hex(b + BLS_R3P, 15, "6d0af4b214edfb8f0b8f746db6d32b00b666cace6939edd0bf2d7bf411214bbdeae32d695b027ceab0865331347c98d")
    mut r = bls_hex(b + BLS_R2R, 10, "9ff646cc0273c829f7715f1ba1c0ed631138b57927663d999e99103f29c6cf0")
    mut r = bls_hex(b + BLS_R3R, 10, "2ca7c03904e9e992485ec248eeb950b6c1b00b331f8a6b96c180836db73ae0cc")
    mut r = bls_hex(b + BLS_ONE, 15, "15de9967f3e804b29f1457663c4a5eec26c26d0b683dcf80dd9a7e0e882431c84b803379b4800ac4676000000d1ff2e")
    mut r = bls_hex(b + BLS_ONER, 10, "26821fa14f77df20ff1776e6aedf77458d12939700396c2300000022ffffffdd")
    // 3 b of the curves, 1 / 2
    mut r = bls_fp_hex(b, b + BLS_B3G1, "c")
    mut r = bls_fp_hex(b, b + BLS_B3G2, "c")
    mut r = bls_fp_hex(b, b + BLS_B3G2 + BLS_FE, "c")
    mut r = bls_fp_hex(b, b + BLS_INV2, "d0088f51cbff34d258dd3db21a5d66bb23ba5c279c2895fb39869507b587b120f55ffff58a9ffffdcff7fffffffd556")
    // the Frobenius maps: (1 + u)^(e (p - 1) / 6) and (1 + u)^(e (p^2 - 1) / 6)
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 0, "1")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 120, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 240, "1904d3bf02bb0667c231beb4202c0d1f0fd603fd3cbd5f4f7b2443d784bab9c4f67ea53d63e7813d8d0775ed92235fb8")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 360, "fc3e2b36c4e03288e9e902231f9fb854a14787b6c7b36fec0c8ec971f63c5f282d5ac14d6c7ec22cf78a126ddc4af3")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 480, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 600, "1a0111ea397fe699ec02408663d4de85aa0d857d89759ad4897d29650fb85f9b409427eb4f49fffd8bfd00000000aaac")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 720, "6af0e0437ff400b6831e36d6bd17ffe48395dabc2d3435e77f76e17009241c5ee67992f72ec05f4c81084fbede3cc09")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 840, "6af0e0437ff400b6831e36d6bd17ffe48395dabc2d3435e77f76e17009241c5ee67992f72ec05f4c81084fbede3cc09")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 960, "1a0111ea397fe699ec02408663d4de85aa0d857d89759ad4897d29650fb85f9b409427eb4f49fffd8bfd00000000aaad")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 1080, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 1200, "5b2cfd9013a5fd8df47fa6b48b1e045f39816240c0b8fee8beadf4d8e9c0566c63a3e6e257f87329b18fae980078116")
    mut r = bls_fp_hex(b, b + BLS_FROB1 + 1320, "144e4211384586c16bd3ad4afa99cc9170df3560e77982d0db45f3536814f0bd5871c1908bd478cd1ee605167ff82995")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 0, "1")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 120, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 240, "5f19672fdf76ce51ba69c6076a0f77eaddb3a93be6f89688de17d813620a00022e01fffffffeffff")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 360, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 480, "5f19672fdf76ce51ba69c6076a0f77eaddb3a93be6f89688de17d813620a00022e01fffffffefffe")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 600, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 720, "1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaaa")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 840, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 960, "1a0111ea397fe699ec02408663d4de85aa0d857d89759ad4897d29650fb85f9b409427eb4f49fffd8bfd00000000aaac")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 1080, "0")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 1200, "1a0111ea397fe699ec02408663d4de85aa0d857d89759ad4897d29650fb85f9b409427eb4f49fffd8bfd00000000aaad")
    mut r = bls_fp_hex(b, b + BLS_FROB2 + 1320, "0")
    // the 11-isogeny of RFC 9380, E.2: k_(1,0..11), k_(2,0..9), k_(3,0..15), k_(4,0..14)
    mut r = bls_fp_hex(b, b + BLS_ISO + 0, "11a05f2b1e833340b809101dd99815856b303e88a2d7005ff2627b56cdb4e2c85610c2d5f2e62d6eaeac1662734649b7")
    mut r = bls_fp_hex(b, b + BLS_ISO + 120, "17294ed3e943ab2f0588bab22147a81c7c17e75b2f6a8417f565e33c70d1e86b4838f2a6f318c356e834eef1b3cb83bb")
    mut r = bls_fp_hex(b, b + BLS_ISO + 240, "d54005db97678ec1d1048c5d10a9a1bce032473295983e56878e501ec68e25c958c3e3d2a09729fe0179f9dac9edcb0")
    mut r = bls_fp_hex(b, b + BLS_ISO + 360, "1778e7166fcc6db74e0609d307e55412d7f5e4656a8dbf25f1b33289f1b330835336e25ce3107193c5b388641d9b6861")
    mut r = bls_fp_hex(b, b + BLS_ISO + 480, "e99726a3199f4436642b4b3e4118e5499db995a1257fb3f086eeb65982fac18985a286f301e77c451154ce9ac8895d9")
    mut r = bls_fp_hex(b, b + BLS_ISO + 600, "1630c3250d7313ff01d1201bf7a74ab5db3cb17dd952799b9ed3ab9097e68f90a0870d2dcae73d19cd13c1c66f652983")
    mut r = bls_fp_hex(b, b + BLS_ISO + 720, "d6ed6553fe44d296a3726c38ae652bfb11586264f0f8ce19008e218f9c86b2a8da25128c1052ecaddd7f225a139ed84")
    mut r = bls_fp_hex(b, b + BLS_ISO + 840, "17b81e7701abdbe2e8743884d1117e53356de5ab275b4db1a682c62ef0f2753339b7c8f8c8f475af9ccb5618e3f0c88e")
    mut r = bls_fp_hex(b, b + BLS_ISO + 960, "80d3cf1f9a78fc47b90b33563be990dc43b756ce79f5574a2c596c928c5d1de4fa295f296b74e956d71986a8497e317")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1080, "169b1f8e1bcfa7c42e0c37515d138f22dd2ecb803a0c5c99676314baf4bb1b7fa3190b2edc0327797f241067be390c9e")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1200, "10321da079ce07e272d8ec09d2565b0dfa7dccdde6787f96d50af36003b14866f69b771f8c285decca67df3f1605fb7b")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1320, "6e08c248e260e70bd1e962381edee3d31d79d7e22c837bc23c0bf1bc24c6b68c24b1b80b64d391fa9c8ba2e8ba2d229")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1440, "8ca8d548cff19ae18b2e62f4bd3fa6f01d5ef4ba35b48ba9c9588617fc8ac62b558d681be343df8993cf9fa40d21b1c")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1560, "12561a5deb559c4348b4711298e536367041e8ca0cf0800c0126c2588c48bf5713daa8846cb026e9e5c8276ec82b3bff")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1680, "b2962fe57a3225e8137e629bff2991f6f89416f5a718cd1fca64e00b11aceacd6a3d0967c94fedcfcc239ba5cb83e19")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1800, "3425581a58ae2fec83aafef7c40eb545b08243f16b1655154cca8abc28d6fd04976d5243eecf5c4130de8938dc62cd8")
    mut r = bls_fp_hex(b, b + BLS_ISO + 1920, "13a8e162022914a80a6f1d5f43e7a07dffdfc759a12062bb8d6b44e833b306da9bd29ba81f35781d539d395b3532a21e")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2040, "e7355f8e4e667b955390f7f0506c6e9395735e9ce9cad4d0a43bcef24b8982f7400d24bc4228f11c02df9a29f6304a5")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2160, "772caacf16936190f3e0c63e0596721570f5799af53a1894e2e073062aede9cea73b3538f0de06cec2574496ee84a3a")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2280, "14a7ac2a9d64a8b230b3f5b074cf01996e7f63c21bca68a81996e1cdf9822c580fa5b9489d11e2d311f7d99bbdcc5a5e")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2400, "a10ecf6ada54f825e920b3dafc7a3cce07f8d1d7161366b74100da67f39883503826692abba43704776ec3a79a1d641")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2520, "95fc13ab9e92ad4476d6e3eb3a56680f682b4ee96f7d03776df533978f31c1593174e4b4b7865002d6384d168ecdd0a")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2640, "90d97c81ba24ee0259d1f094980dcfa11ad138e48a869522b52af6c956543d3cd0c7aee9b3ba3c2be9845719707bb33")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2760, "134996a104ee5811d51036d776fb46831223e96c254f383d0f906343eb67ad34d6c56711962fa8bfe097e75a2e41c696")
    mut r = bls_fp_hex(b, b + BLS_ISO + 2880, "cc786baa966e66f4a384c86a3b49942552e2d658a31ce2c344be4b91400da7d26d521628b00523b8dfe240c72de1f6")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3000, "1f86376e8981c217898751ad8746757d42aa7b90eeb791c09e4a3ec03251cf9de405aba9ec61deca6355c77b0e5f4cb")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3120, "8cc03fdefe0ff135caf4fe2a21529c4195536fbe3ce50b879833fd221351adc2ee7f8dc099040a841b6daecf2e8fedb")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3240, "16603fca40634b6a2211e11db8f0a6a074a7d0d4afadb7bd76505c3d3ad5544e203f6326c95a807299b23ab13633a5f0")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3360, "4ab0b9bcfac1bbcb2c977d027796b3ce75bb8ca2be184cb5231413c4d634f3747a87ac2460f415ec961f8855fe9d6f2")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3480, "987c8d5333ab86fde9926bd2ca6c674170a05bfe3bdd81ffd038da6c26c842642f64550fedfe935a15e4ca31870fb29")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3600, "9fc4018bd96684be88c9e221e4da1bb8f3abd16679dc26c1e8b6e6a1f20cabe69d65201c78607a360370e577bdba587")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3720, "e1bba7a1186bdb5223abde7ada14a23c42a0ca7915af6fe06985e7ed1e4d43b9b3f7055dd4eba6f2bafaaebca731c30")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3840, "19713e47937cd1be0dfd0b8f1d43fb93cd2fcbcb6caf493fd1183e416389e61031bf3a5cce3fbafce813711ad011c132")
    mut r = bls_fp_hex(b, b + BLS_ISO + 3960, "18b46a908f36f6deb918c143fed2edcc523559b8aaf0c2462e6bfe7f911f643249d9cdf41b44d606ce07c8a4d0074d8e")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4080, "b182cac101b9399d155096004f53f447aa7b12a3426b08ec02710e807b4633f06c851c1919211f20d4c04f00b971ef8")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4200, "245a394ad1eca9b72fc00ae7be315dc757b3b080d4c158013e6632d3c40659cc6cf90ad1c232a6442d9d3f5db980133")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4320, "5c129645e44cf1102a159f748c4a3fc5e673d81d7e86568d9ab0f5d396a7ce46ba1049b6579afb7866b1e715475224b")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4440, "15e6be4e990f03ce4ea50b3b42df2eb5cb181d8f84965a3957add4fa95af01b2b665027efec01c7704b456be69c8b604")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4560, "16112c4c3a9c98b252181140fad0eae9601a6de578980be6eec3232b5be72e7a07f3688ef60c206d01479253b03663c1")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4680, "1962d75c2381201e1a0cbd6c43c348b885c84ff731c4d59ca4a10356f453e01f78a4260763529e3532f6102c2e49a03d")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4800, "58df3306640da276faaae7d6e8eb15778c4855551ae7f310c35a5dd279cd2eca6757cd636f96f891e2538b53dbf67f2")
    mut r = bls_fp_hex(b, b + BLS_ISO + 4920, "16b7d288798e5395f20d23bf89edb4d1d115c5dbddbcd30e123da489e726af41727364f2c28297ada8d26d98445f5416")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5040, "be0e079545f43e4b00cc912f8228ddcc6d19c9f0f69bbb0542eda0fc9dec916a20b15dc0fd2ededda39142311a5001d")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5160, "8d9e5297186db2d9fb266eaac783182b70152c65550d881c5ecd87b6f0f5a6449f38db9dfa9cce202c6477faaf9b7ac")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5280, "166007c08a99db2fc3ba8734ace9824b5eecfdfa8d0cf8ef5dd365bc400a0051d5fa9c01a58b1fb93d1a1399126a775c")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5400, "16a3ef08be3ea7ea03bcddfabba6ff6ee5a4375efa1f4fd7feb34fd206357132b920f5b00801dee460ee415a15812ed9")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5520, "1866c8ed336c61231a1be54fd1d74cc4f9fb0ce4c6af5920abc5750c4bf39b4852cfe2f7bb9248836b233d9d55535d4a")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5640, "167a55cda70a6e1cea820597d94a84903216f763e13d87bb5308592e7ea7d4fbc7385ea3d529b35e346ef48bb8913f55")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5760, "4d2f259eea405bd48f010a01ad2911d9c6dd039bb61a6290e591b36e636a5c871a5c29f4f83060400f8b49cba8f6aa8")
    mut r = bls_fp_hex(b, b + BLS_ISO + 5880, "accbb67481d033ff5852c1e48c50c477f94ff8aefce42d28c0f9a88cea7913516f968986f7ebbea9684b529e2561092")
    mut r = bls_fp_hex(b, b + BLS_ISO + 6000, "ad6b9514c767fe3c3613144b45f1496543346d98adf02267d5ceef9a00d9b8693000763e3b90ac11e99b138573345cc")
    mut r = bls_fp_hex(b, b + BLS_ISO + 6120, "2660400eb2e4f3b628bdd0d53cd76f2bf565b94e72927c1cb748df27942480e420517bd8714cc80d1fadc1326ed06f7")
    mut r = bls_fp_hex(b, b + BLS_ISO + 6240, "e0fa1d816ddc03e6b24255e0d7819c171c40f65e273b853324efcd6356caa205ca2f570f13497804415473a1d634b8f")
    // the simplified SWU map to E': A', B', Z, -B' / A', B' / (Z A')
    mut r = bls_fp_hex(b, b + BLS_SSWU + 0, "144698a3b8e9433d693a02c96d4982b0ea985383ee66a8d8e8981aefd881ac98936f8da0e0f97f5cf428082d584c1d")
    mut r = bls_fp_hex(b, b + BLS_SSWU + 120, "12e2908d11688030018b12e8753eee3b2016c1f0f24f4070a0b9c14fcef35ef55a23215a316ceaa5d1cc48e98e172be0")
    mut r = bls_fp_hex(b, b + BLS_SSWU + 240, "b")
    mut r = bls_fp_hex(b, b + BLS_SSWU + 360, "793154fd85631d966ef2470460c78f6a928ad9f5bdbfac21df39753aa278ba751bdfcf95a84188e29d670675e4c9c7c")
    mut r = bls_fp_hex(b, b + BLS_SSWU + 480, "123939a31626a32de772bc7a591ea140683bca0c62efb105310d5ce1d27d1aadf79a5d5cbe8e2c4ff7d4816af76d2814")
    // the generators, Z = 1
    mut r = bls_fp_hex(b, b + BLS_G1, "17f1d3a73197d7942695638c4fa9ac0fc3688c4f9774b905a14e3a3f171bac586c55e83ff97a1aeffb3af00adb22c6bb")
    mut r = bls_fp_hex(b, b + BLS_G1 + BLS_FE, "8b3f481e3aaa0f1a09e30ed741d8ae4fcf5e095d5d00af600db18cb2c04b3edd03cc744a2888ae40caa232946c5e7e1")
    mut r = bls_fp_one(b, b + BLS_G1 + 2 * BLS_FE)
    mut r = bls_fp_hex(b, b + BLS_G2 + 0, "24aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8")
    mut r = bls_fp_hex(b, b + BLS_G2 + 120, "13e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e")
    mut r = bls_fp_hex(b, b + BLS_G2 + 240, "ce5d527727d6e118cc9cdc6da2e351aadfd9baa8cbdd3a76d429a695160d12c923ac9cc3baca289e193548608b82801")
    mut r = bls_fp_hex(b, b + BLS_G2 + 360, "606c4a02ea734cc32acd2b02bc28b99cb3e287e85a763af267492ab572e99ab3f370d275cec1da1aaa9075ff05f79be")
    mut r = bls_f2_one(b, b + BLS_G2 + 2 * BLS_FE2)
    // the exponents: p - 2, (p + 1) / 4, (p - 3) / 4, (p - 1) / 2, r - 2, (x - 1)^2 / 3, r
    mut r = bls_words(b + BLS_EXP + 0, 6, "1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaa9")
    mut r = bls_words(b + BLS_EXP + 48, 6, "680447a8e5ff9a692c6e9ed90d2eb35d91dd2e13ce144afd9cc34a83dac3d8907aaffffac54ffffee7fbfffffffeaab")
    mut r = bls_words(b + BLS_EXP + 96, 6, "680447a8e5ff9a692c6e9ed90d2eb35d91dd2e13ce144afd9cc34a83dac3d8907aaffffac54ffffee7fbfffffffeaaa")
    mut r = bls_words(b + BLS_EXP + 144, 6, "d0088f51cbff34d258dd3db21a5d66bb23ba5c279c2895fb39869507b587b120f55ffff58a9ffffdcff7fffffffd555")
    mut r = bls_words(b + BLS_EXP + 192, 4, "73eda753299d7d483339d80809a1d80553bda402fffe5bfefffffffeffffffff")
    mut r = bls_words(b + BLS_EXP + 224, 2, "396c8c005555e1568c00aaab0000aaab")
    mut r = bls_words(b + BLS_EXP + 240, 4, "73eda753299d7d483339d80809a1d80553bda402fffe5bfeffffffff00000001")
    // the tests of the groups (Scott 2021): beta, and psi (x, y) =
    // (conj(x) / (1 + u)^((p - 1) / 3), conj(y) / (1 + u)^((p - 1) / 2))
    mut r = bls_fp_hex(b, b + BLS_PSI, "5f19672fdf76ce51ba69c6076a0f77eaddb3a93be6f89688de17d813620a00022e01fffffffefffe")
    mut r = bls_fp_zero(b + BLS_PSI + BLS_FE)
    mut r = bls_fp_hex(b, b + BLS_PSI + 2 * BLS_FE, "1a0111ea397fe699ec02408663d4de85aa0d857d89759ad4897d29650fb85f9b409427eb4f49fffd8bfd00000000aaad")
    mut r = bls_fp_hex(b, b + BLS_PSI + 3 * BLS_FE, "135203e60180a68ee2e9c448d77a2cd91c3dedd930b1cf60ef396489f61eb45e304466cf3e67fa0af1ee7b04121bdea2")
    mut r = bls_fp_hex(b, b + BLS_PSI + 4 * BLS_FE, "6af0e0437ff400b6831e36d6bd17ffe48395dabc2d3435e77f76e17009241c5ee67992f72ec05f4c81084fbede3cc09")
    mut r = bls_words(b + BLS_X2, 2, "ac45a4010001a4020000000100000000")
}

// --- points as bytes ----------------------------------------------------------

// f as 48 bytes at out (compressed)
fn bls_g1_to_bytes(b: i64, out: i64, f: i64) (r: i64) {
    let x: i64 = __alloca(BLS_FE)
    let y: i64 = __alloca(BLS_FE)
    let inf: i64 = bls_g1_is_zero(f)
    mut r = bls_g1_affine(b, x, y, f)
    mut r = bls_fp_write(b, out, x)
    let top: i64 = __byte_load(out, 0) | 128 | (32 * bls_fp_large(b, y))
    // the point at infinity: 0xc0 and zeros
    for i in 0..48 {
        __byte_store(out, i, __byte_load(out, i) & (inf - 1))
    }
    __byte_store(out, 0, (top & (inf - 1)) | (192 & (0 - inf)))
    mut r = 0
}

// The 48 bytes at s into the point h of G1: 0, or -1 when they are no
// point of G1 (not compressed, x not below p, not on the curve, not in the
// group, a bad point at infinity).
fn bls_g1_from_bytes(b: i64, h: i64, s: i64) (r: i64) {
    let top: i64 = __byte_load(s, 0)
    let c: i64 = __alloca(48)
    let x: i64 = __alloca(BLS_FE)
    let y: i64 = __alloca(BLS_FE)
    let t: i64 = __alloca(BLS_FE)
    mut r = 0 - 1
    // the bits of the format are no secret
    let flags: i64 = public(top & 192)
    if (flags & 128) == 0 { return }
    if (flags & 64) != 0 {
        // the point at infinity: 0xc0 and zeros
        let any: i64 = top - 192
        for i in 1..48 { mut any = any | __byte_load(s, i) }
        if public(any) == 0 {
            mut r = bls_g1_zero(b, h)
            mut r = 0
        }
        return
    }
    for i in 0..48 { __byte_store(c, i, __byte_load(s, i)) }
    __byte_store(c, 0, top & 31)
    if public(bls_fp_read(b, x, c)) != 0 { return }
    // y^2 = x^3 + 4
    let e: i64 = bls_fp_sqr(b, t, x)
    mut e = bls_fp_mul(b, t, t, x)
    mut e = bls_fp_add(b, t, t, b + BLS_B3G1)
    mut e = bls_fp_sub(b, t, t, b + BLS_B3G1)
    let four: i64 = __alloca(BLS_FE)
    mut e = bls_fp_hex(b, four, "4")
    mut e = bls_fp_add(b, t, t, four)
    // whether the bytes are a point is no secret; which y is, with a mask
    if public(bls_fp_sqrt(b, y, t)) == 0 { return }
    mut e = bls_fp_neg(b, t, y)
    mut e = bls_fp_cmov(y, t, bls_fp_large(b, y) ^ ((top >> 5) & 1))
    mut e = bls_fp_copy(h, x)
    mut e = bls_fp_copy(h + BLS_FE, y)
    mut e = bls_fp_one(b, h + 2 * BLS_FE)
    if public(bls_g1_in_group(b, h)) == 0 { return }
    mut r = 0
}

// f as 96 bytes at out (compressed: x1, then x0)
fn bls_g2_to_bytes(b: i64, out: i64, f: i64) (r: i64) {
    let x: i64 = __alloca(BLS_FE2)
    let y: i64 = __alloca(BLS_FE2)
    let inf: i64 = bls_g2_is_zero(f)
    mut r = bls_g2_affine(b, x, y, f)
    mut r = bls_fp_write(b, out, x + BLS_FE)
    mut r = bls_fp_write(b, out + 48, x)
    let top: i64 = __byte_load(out, 0) | 128 | (32 * bls_f2_large(b, y))
    for i in 0..96 {
        __byte_store(out, i, __byte_load(out, i) & (inf - 1))
    }
    __byte_store(out, 0, (top & (inf - 1)) | (192 & (0 - inf)))
    mut r = 0
}

// The 96 bytes at s into the point h of G2: 0, or -1 (as bls_g1_from_bytes).
fn bls_g2_from_bytes(b: i64, h: i64, s: i64) (r: i64) {
    let top: i64 = __byte_load(s, 0)
    let c: i64 = __alloca(48)
    let x: i64 = __alloca(BLS_FE2)
    let y: i64 = __alloca(BLS_FE2)
    let t: i64 = __alloca(BLS_FE2)
    mut r = 0 - 1
    // the bits of the format are no secret
    let flags: i64 = public(top & 192)
    if (flags & 128) == 0 { return }
    if (flags & 64) != 0 {
        // the point at infinity: 0xc0 and zeros
        let any: i64 = top - 192
        for i in 1..96 { mut any = any | __byte_load(s, i) }
        if public(any) == 0 {
            mut r = bls_g2_zero(b, h)
            mut r = 0
        }
        return
    }
    for i in 0..48 { __byte_store(c, i, __byte_load(s, i)) }
    __byte_store(c, 0, top & 31)
    if public(bls_fp_read(b, x + BLS_FE, c)) != 0 { return }
    if public(bls_fp_read(b, x, s + 48)) != 0 { return }
    // y^2 = x^3 + 4 (1 + u)
    let e: i64 = bls_f2_sqr(b, t, x)
    mut e = bls_f2_mul(b, t, t, x)
    let bb: i64 = __alloca(BLS_FE2)
    mut e = bls_fp_hex(b, bb, "4")
    mut e = bls_fp_copy(bb + BLS_FE, bb)
    mut e = bls_f2_add(b, t, t, bb)
    // whether the bytes are a point is no secret; which y is, with a mask
    if public(bls_f2_sqrt(b, y, t)) == 0 { return }
    mut e = bls_f2_neg(b, t, y)
    mut e = bls_f2_cmov(y, t, bls_f2_large(b, y) ^ ((top >> 5) & 1))
    mut e = bls_f2_copy(h, x)
    mut e = bls_f2_copy(h + BLS_FE2, y)
    mut e = bls_f2_one(b, h + 2 * BLS_FE2)
    if public(bls_g2_in_group(b, h)) == 0 { return }
    mut r = 0
}

// --- hashing to G1 (RFC 9380) -------------------------------------------------

// expand_message_xmd with SHA-256 (RFC 9380, 5.3.1): out.len bytes (at most
// 8160) from msg and the domain dst (a longer one than 255 bytes is
// hashed first).  0, or -1 for an out that is too long.
fn bls_expand_xmd(out: [u8], msg: [u8], dst: [u8]) (r: i64) {
    let n: i64 = out.len
    let ell: i64 = (n + 31) / 32
    mut r = 0 - 1
    if ell > 255 || n > 65535 { return }
    let st: i64 = __alloca(sha256_size())
    let d: i64 = __alloca(288)
    let dn: i64 = dst.len
    let e: i64 = 0
    if dn > 255 {
        mut e = sha256_init(st)
        mut e = sha256_add(st, "H2C-OVERSIZE-DST-" + 0, 17)
        mut e = sha256_add(st, dst.ptr, dn)
        mut e = sha256_end(st, d)
        mut dn = 32
    } else {
        for i in 0..dn { __byte_store(d, i, dst[i]) }
    }
    // DST' = DST || len
    __byte_store(d, dn, dn)
    let b0: i64 = __alloca(32)
    let bi: i64 = __alloca(32)
    let z: i64 = __alloca(64)
    for i in 0..64 { __byte_store(z, i, 0) }
    let w: i64 = __alloca(8)
    mut e = sha256_init(st)
    mut e = sha256_add(st, z, 64)
    mut e = sha256_add(st, msg.ptr, msg.len)
    __byte_store(w, 0, n >> 8)
    __byte_store(w, 1, n & 255)
    __byte_store(w, 2, 0)
    mut e = sha256_add(st, w, 3)
    mut e = sha256_add(st, d, dn + 1)
    mut e = sha256_end(st, b0)
    for i in 0..32 { __byte_store(bi, i, 0) }
    for k in 1..ell + 1 {
        // b_k = H((b0 xor b_(k-1)) || k || DST'), b_0 xor 0 for k 1
        for i in 0..32 { __byte_store(z, i, __byte_load(b0, i) ^ __byte_load(bi, i)) }
        mut e = sha256_init(st)
        mut e = sha256_add(st, z, 32)
        __byte_store(w, 0, k)
        mut e = sha256_add(st, w, 1)
        mut e = sha256_add(st, d, dn + 1)
        mut e = sha256_end(st, bi)
        for i in 0..32 {
            if (k - 1) * 32 + i < n { mut out[(k - 1) * 32 + i] = __byte_load(bi, i) }
        }
    }
    mut r = 0
}

// The 64 bytes at s as a number modulo p into h: the low 390 bits and the
// high bits apart, each into the form of Montgomery (lo R + hi R R).
fn bls_fp_from64(b: i64, h: i64, s: i64) (r: i64) {
    let d: i64 = __alloca(240)
    let hi: i64 = __alloca(BLS_FE)
    mut r = bls_digits(d, 20, s, 64)
    for i in 20..30 { __mem_store(d + i * 8, 0) }
    mut r = bls_fp_mul(b, h, d, b + BLS_R2P)
    mut r = bls_fp_mul(b, hi, d + 120, b + BLS_R3P)
    mut r = bls_fp_add(b, h, h, hi)
}

// count elements of Fp from msg and dst (hash_to_field, m 1, L 64) at h,
// one after the other
fn bls_hash_to_field(b: i64, h: i64, count: i64, msg: [u8], dst: [u8]) (r: i64) {
    let u: [u8] = make([u8], 64 * count)
    mut r = bls_expand_xmd(u, msg, dst)
    for i in 0..count {
        mut r = bls_fp_from64(b, h + i * BLS_FE, u.ptr + 64 * i)
    }
    free(u)
}

// The simplified SWU map of u to the point (x, y) of E' (RFC 9380, 6.6.2),
// with masks.
fn bls_sswu(b: i64, x: i64, y: i64, u: i64) (r: i64) {
    let sw: i64 = b + BLS_SSWU
    let a: i64 = sw
    let bb: i64 = sw + BLS_FE
    let z: i64 = sw + 2 * BLS_FE
    let tv1: i64 = __alloca(BLS_FE)
    let tv2: i64 = __alloca(BLS_FE)
    let x1: i64 = __alloca(BLS_FE)
    let x2: i64 = __alloca(BLS_FE)
    let gx: i64 = __alloca(BLS_FE)
    let y2: i64 = __alloca(BLS_FE)
    // tv1 = 1 / (Z^2 u^4 + Z u^2), 0 for 0
    let e: i64 = bls_fp_sqr(b, tv2, u)
    mut e = bls_fp_mul(b, tv2, tv2, z)
    mut e = bls_fp_sqr(b, tv1, tv2)
    mut e = bls_fp_add(b, tv1, tv1, tv2)
    mut e = bls_fp_inv(b, tv1, tv1)
    let zero: i64 = bls_fp_is_zero(tv1)
    // x1 = (-B / A)(1 + tv1), or B / (Z A) when tv1 is 0
    mut e = bls_fp_add(b, x1, tv1, b + BLS_ONE)
    mut e = bls_fp_mul(b, x1, x1, sw + 3 * BLS_FE)
    mut e = bls_fp_cmov(x1, sw + 4 * BLS_FE, zero)
    // x2 = Z u^2 x1
    mut e = bls_fp_mul(b, x2, tv2, x1)
    // gx1 = x1^3 + A x1 + B, and its root
    mut e = bls_sswu_g(b, gx, x1)
    let sq: i64 = bls_fp_sqrt(b, y, gx)
    mut e = bls_sswu_g(b, gx, x2)
    let ign: i64 = bls_fp_sqrt(b, y2, gx)
    mut e = bls_fp_copy(x, x1)
    mut e = bls_fp_cmov(x, x2, 1 - sq)
    mut e = bls_fp_cmov(y, y2, 1 - sq)
    // the sign of y that of u
    mut e = bls_fp_neg(b, tv1, y)
    mut e = bls_fp_cmov(y, tv1, bls_fp_sgn0(b, u) ^ bls_fp_sgn0(b, y))
    mut r = 0
}

// h = x^3 + A' x + B'
fn bls_sswu_g(b: i64, h: i64, x: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE)
    mut r = bls_fp_sqr(b, t, x)
    mut r = bls_fp_add(b, t, t, b + BLS_SSWU)
    mut r = bls_fp_mul(b, t, t, x)
    mut r = bls_fp_add(b, h, t, b + BLS_SSWU + BLS_FE)
}

// h = the polynomial of the n numbers from c on (the lowest first), plus
// x^n when top is 1, at x (Horner)
fn bls_iso_poly(b: i64, h: i64, c: i64, n: i64, top: i64, x: i64) (r: i64) {
    let a: i64 = __alloca(BLS_FE)
    mut r = bls_fp_zero(a)
    if top == 1 { mut r = bls_fp_one(b, a) }
    let i: i64 = n - 1
    while i >= 0 {
        mut r = bls_fp_mul(b, a, a, x)
        mut r = bls_fp_add(b, a, a, c + i * BLS_FE)
        mut i = i - 1
    }
    mut r = bls_fp_copy(h, a)
}

// The point (x', y') of E' through the 11-isogeny to h of E, projective:
// (x_num y_den : y' y_num x_den : x_den y_den)
fn bls_iso_map(b: i64, h: i64, x: i64, y: i64) (r: i64) {
    let k: i64 = b + BLS_ISO
    let xn: i64 = __alloca(BLS_FE)
    let xd: i64 = __alloca(BLS_FE)
    let yn: i64 = __alloca(BLS_FE)
    let yd: i64 = __alloca(BLS_FE)
    mut r = bls_iso_poly(b, xn, k, 12, 0, x)
    mut r = bls_iso_poly(b, xd, k + 12 * BLS_FE, 10, 1, x)
    mut r = bls_iso_poly(b, yn, k + 22 * BLS_FE, 16, 0, x)
    mut r = bls_iso_poly(b, yd, k + 38 * BLS_FE, 15, 1, x)
    mut r = bls_fp_mul(b, h, xn, yd)
    mut r = bls_fp_mul(b, h + BLS_FE, yn, xd)
    mut r = bls_fp_mul(b, h + BLS_FE, h + BLS_FE, y)
    mut r = bls_fp_mul(b, h + 2 * BLS_FE, xd, yd)
    // an exceptional case of the map: the point at infinity (0 : 1 : 0)
    let z: i64 = __alloca(3 * BLS_FE)
    mut r = bls_g1_zero(b, z)
    mut r = bls_g1_cmov(h, z, bls_fp_is_zero(h + 2 * BLS_FE))
}

// h = the point of G1 of msg in the domain dst:
// BLS12381G1_XMD:SHA-256_SSWU_RO_ (RFC 9380, 8.8.1).
fn bls_hash_to_g1(b: i64, h: i64, msg: [u8], dst: [u8]) (r: i64) {
    let u: i64 = __alloca(2 * BLS_FE)
    let x: i64 = __alloca(BLS_FE)
    let y: i64 = __alloca(BLS_FE)
    let q: i64 = __alloca(3 * BLS_FE)
    let e: i64 = __alloca(8)
    mut r = bls_hash_to_field(b, u, 2, msg, dst)
    mut r = bls_sswu(b, x, y, u)
    mut r = bls_iso_map(b, h, x, y)
    mut r = bls_sswu(b, x, y, u + BLS_FE)
    mut r = bls_iso_map(b, q, x, y)
    mut r = bls_g1_add(b, h, h, q)
    __mem_store(e, BLS_H_EFF)
    mut r = bls_g1_mul_raw(b, h, h, e, 1)
}

// --- the pairing --------------------------------------------------------------

// h = h times the line c0 + (cx x_P) w^2 + (cy y_P) w^3 (w^2 = v, w^3 = v w)
fn bls_line_mul(b: i64, h: i64, c0: i64, cx: i64, cy: i64, px: i64, py: i64) (r: i64) {
    let a1: i64 = __alloca(BLS_FE2)
    let b1: i64 = __alloca(BLS_FE2)
    mut r = bls_f2_mul_fp(b, a1, cx, px)
    mut r = bls_f2_mul_fp(b, b1, cy, py)
    mut r = bls_f12_mul_line(b, h, h, c0, a1, b1)
}

// The doubling step of the Miller loop: t = 2 t on the twist (projective),
// and f = f times the line of t at P (px, py).
fn bls_dbl_step(b: i64, f: i64, t: i64, px: i64, py: i64) (r: i64) {
    let x: i64 = t
    let y: i64 = t + BLS_FE2
    let z: i64 = t + 2 * BLS_FE2
    let a: i64 = __alloca(BLS_FE2)
    let bq: i64 = __alloca(BLS_FE2)
    let c: i64 = __alloca(BLS_FE2)
    let ee: i64 = __alloca(BLS_FE2)
    let ff: i64 = __alloca(BLS_FE2)
    let g: i64 = __alloca(BLS_FE2)
    let hh: i64 = __alloca(BLS_FE2)
    let s: i64 = __alloca(BLS_FE2)
    let c0: i64 = __alloca(BLS_FE2)
    let cx: i64 = __alloca(BLS_FE2)
    // A = X Y / 2, B = Y^2, C = Z^2, E = 3 b' C, F = 3 E, G = (B + F) / 2,
    // H = (Y + Z)^2 - B - C
    mut r = bls_f2_mul(b, a, x, y)
    mut r = bls_f2_mul_fp(b, a, a, b + BLS_INV2)
    mut r = bls_f2_sqr(b, bq, y)
    mut r = bls_f2_sqr(b, c, z)
    mut r = bls_f2_mul(b, ee, b + BLS_B3G2, c)
    mut r = bls_f2_add(b, ff, ee, ee)
    mut r = bls_f2_add(b, ff, ff, ee)
    mut r = bls_f2_add(b, g, bq, ff)
    mut r = bls_f2_mul_fp(b, g, g, b + BLS_INV2)
    mut r = bls_f2_add(b, hh, y, z)
    mut r = bls_f2_sqr(b, hh, hh)
    mut r = bls_f2_sub(b, hh, hh, bq)
    mut r = bls_f2_sub(b, hh, hh, c)
    // the line: (B - E) + (-3 X^2) x_P w^2 + H y_P w^3
    mut r = bls_f2_sub(b, c0, bq, ee)
    mut r = bls_f2_sqr(b, cx, x)
    mut r = bls_f2_add(b, s, cx, cx)
    mut r = bls_f2_add(b, cx, s, cx)
    mut r = bls_f2_neg(b, cx, cx)
    mut r = bls_line_mul(b, f, c0, cx, hh, px, py)
    // X3 = A (B - F), Y3 = G^2 - 3 E^2, Z3 = B H
    mut r = bls_f2_sub(b, s, bq, ff)
    mut r = bls_f2_mul(b, x, a, s)
    mut r = bls_f2_sqr(b, s, ee)
    mut r = bls_f2_add(b, a, s, s)
    mut r = bls_f2_add(b, a, a, s)
    mut r = bls_f2_sqr(b, y, g)
    mut r = bls_f2_sub(b, y, y, a)
    mut r = bls_f2_mul(b, z, bq, hh)
}

// The addition step: t = t + Q (Q affine: qx, qy), and f = f times the line
// through t and Q at P.
fn bls_add_step(b: i64, f: i64, t: i64, qx: i64, qy: i64, px: i64, py: i64) (r: i64) {
    let x: i64 = t
    let y: i64 = t + BLS_FE2
    let z: i64 = t + 2 * BLS_FE2
    let th: i64 = __alloca(BLS_FE2)
    let la: i64 = __alloca(BLS_FE2)
    let c: i64 = __alloca(BLS_FE2)
    let d: i64 = __alloca(BLS_FE2)
    let ee: i64 = __alloca(BLS_FE2)
    let ff: i64 = __alloca(BLS_FE2)
    let g: i64 = __alloca(BLS_FE2)
    let hh: i64 = __alloca(BLS_FE2)
    let s: i64 = __alloca(BLS_FE2)
    let c0: i64 = __alloca(BLS_FE2)
    let cx: i64 = __alloca(BLS_FE2)
    // theta = Y - y_Q Z, lambda = X - x_Q Z
    mut r = bls_f2_mul(b, s, qy, z)
    mut r = bls_f2_sub(b, th, y, s)
    mut r = bls_f2_mul(b, s, qx, z)
    mut r = bls_f2_sub(b, la, x, s)
    // the line: (theta x_Q - lambda y_Q) + (-theta) x_P w^2 + lambda y_P w^3
    mut r = bls_f2_mul(b, c0, th, qx)
    mut r = bls_f2_mul(b, s, la, qy)
    mut r = bls_f2_sub(b, c0, c0, s)
    mut r = bls_f2_neg(b, cx, th)
    mut r = bls_line_mul(b, f, c0, cx, la, px, py)
    // C = theta^2, D = lambda^2, E = lambda^3, F = Z C, G = X D,
    // H = E + F - 2 G; X3 = lambda H, Y3 = theta (G - H) - Y E, Z3 = Z E
    mut r = bls_f2_sqr(b, c, th)
    mut r = bls_f2_sqr(b, d, la)
    mut r = bls_f2_mul(b, ee, d, la)
    mut r = bls_f2_mul(b, ff, z, c)
    mut r = bls_f2_mul(b, g, x, d)
    mut r = bls_f2_add(b, hh, ee, ff)
    mut r = bls_f2_sub(b, hh, hh, g)
    mut r = bls_f2_sub(b, hh, hh, g)
    mut r = bls_f2_mul(b, x, la, hh)
    mut r = bls_f2_sub(b, s, g, hh)
    mut r = bls_f2_mul(b, s, th, s)
    mut r = bls_f2_mul(b, d, y, ee)
    mut r = bls_f2_sub(b, y, s, d)
    mut r = bls_f2_mul(b, z, z, ee)
}

// f = the product of the Miller loops f_(x, Q_i)(P_i) of the n pairs: the
// points of G1 from ps on, those of G2 from qs on.  A pair with a point at
// infinity counts as 1.
fn bls_miller(b: i64, f: i64, ps: i64, qs: i64, n: i64) (r: i64) {
    // the points, affine: P (x, y) in Fp, Q (x, y) in Fp2, and T, a point
    // of the twist (projective)
    let pa: i64 = __malloc(n * 2 * BLS_FE + 8)
    let qa: i64 = __malloc(n * 2 * BLS_FE2 + 8)
    let ts: i64 = __malloc(n * 3 * BLS_FE2 + 8)
    let on: i64 = __malloc(n * 8 + 8)
    for i in 0..n {
        let p: i64 = ps + i * 3 * BLS_FE
        let q: i64 = qs + i * 3 * BLS_FE2
        // (the points of a pairing are public)
        __mem_store(on + i * 8, public(1 - (bls_g1_is_zero(p) | bls_g2_is_zero(q))))
        mut r = bls_g1_affine(b, pa + i * 2 * BLS_FE, pa + i * 2 * BLS_FE + BLS_FE, p)
        mut r = bls_g2_affine(b, qa + i * 2 * BLS_FE2, qa + i * 2 * BLS_FE2 + BLS_FE2, q)
        mut r = bls_f2_copy(ts + i * 3 * BLS_FE2, qa + i * 2 * BLS_FE2)
        mut r = bls_f2_copy(ts + i * 3 * BLS_FE2 + BLS_FE2, qa + i * 2 * BLS_FE2 + BLS_FE2)
        mut r = bls_f2_one(b, ts + i * 3 * BLS_FE2 + 2 * BLS_FE2)
    }
    mut r = bls_f12_one(b, f)
    // the bits of |x| below its top one
    let k: i64 = 62
    while k >= 0 {
        mut r = bls_f12_sqr(b, f, f)
        for i in 0..n {
            if __mem_load(on + i * 8) == 1 {
                let px: i64 = pa + i * 2 * BLS_FE
                mut r = bls_dbl_step(b, f, ts + i * 3 * BLS_FE2, px, px + BLS_FE)
                if ((BLS_X >> k) & 1) == 1 {
                    let qx: i64 = qa + i * 2 * BLS_FE2
                    mut r = bls_add_step(b, f, ts + i * 3 * BLS_FE2, qx, qx + BLS_FE2, px, px + BLS_FE)
                }
            }
        }
        mut k = k - 1
    }
    // x is negative
    mut r = bls_f12_conj(b, f, f)
    __release(pa, n * 2 * BLS_FE + 8)
    __release(qa, n * 2 * BLS_FE2 + 8)
    __release(ts, n * 3 * BLS_FE2 + 8)
    __release(on, n * 8 + 8)
}

// h = f^((p^12 - 1) / r): f^((p^6 - 1)(p^2 + 1)), then the hard part
// (p^4 - p^2 + 1) / r = (x - 1)^2 / 3 (x + p)(x^2 + p^2 - 1) + 1.
fn bls_final_exp(b: i64, h: i64, f: i64) (r: i64) {
    let t: i64 = __alloca(BLS_FE12)
    let a: i64 = __alloca(BLS_FE12)
    let c: i64 = __alloca(BLS_FE12)
    let d: i64 = __alloca(BLS_FE12)
    // t = conj(f) / f, then t^(p^2) t
    mut r = bls_f12_inv(b, t, f)
    mut r = bls_f12_conj(b, a, f)
    mut r = bls_f12_mul(b, t, a, t)
    mut r = bls_f12_frob(b, a, t, 2)
    mut r = bls_f12_mul(b, t, a, t)
    // a = t^((x - 1)^2 / 3)
    mut r = bls_f12_cpow(b, a, t, b + BLS_EXP + 224, 2)
    // c = a^(x + p) = a^x a^p
    mut r = bls_f12_expx(b, c, a)
    mut r = bls_f12_frob(b, d, a, 1)
    mut r = bls_f12_mul(b, c, c, d)
    // a = c^(x^2 + p^2 - 1) = (c^x)^x c^(p^2) conj(c)
    mut r = bls_f12_expx(b, a, c)
    mut r = bls_f12_expx(b, a, a)
    mut r = bls_f12_frob(b, d, c, 2)
    mut r = bls_f12_mul(b, a, a, d)
    mut r = bls_f12_conj(b, d, c)
    mut r = bls_f12_mul(b, a, a, d)
    mut r = bls_f12_mul(b, h, a, t)
}

// h = the product of the pairings e(P_i, Q_i) of the n pairs (the points
// one after the other from ps and from qs on), an element of Fp12.
fn bls_pairing(b: i64, h: i64, ps: i64, qs: i64, n: i64) (r: i64) {
    let f: i64 = __alloca(BLS_FE12)
    mut r = bls_miller(b, f, ps, qs, n)
    mut r = bls_final_exp(b, h, f)
}

// 1 when the product of the pairings e(P_i, Q_i) is 1, else 0
fn bls_pairing_check(b: i64, ps: i64, qs: i64, n: i64) (r: i64) {
    let f: i64 = __alloca(BLS_FE12)
    let one: i64 = __alloca(BLS_FE12)
    mut r = bls_pairing(b, f, ps, qs, n)
    mut r = bls_f12_one(b, one)
    mut r = bls_f12_eq(f, one)
}

// The element f of Fp12 as 576 bytes at out: its 12 numbers of Fp (for w^0
// and w^1, for v^0 to v^2, c0 and c1), 48 bytes each, big-endian.
fn bls_gt_to_bytes(b: i64, out: i64, f: i64) (r: i64) {
    for i in 0..12 {
        mut r = bls_fp_write(b, out + 48 * i, f + i * BLS_FE)
    }
}

// The sizes of a point, a scalar and an element of Fp12, in bytes.
fn bls_g1_bytes() (r: i64) {
    mut r = 48
}

fn bls_g2_bytes() (r: i64) {
    mut r = 96
}

fn bls_fr_size() (r: i64) {
    mut r = BLS_FR
}

fn bls_gt_size() (r: i64) {
    mut r = BLS_FE12
}

fn bls_fr_new(b: i64) (r: i64) {
    mut r = bls_mem(BLS_FR)
}

fn bls_gt_new(b: i64) (r: i64) {
    mut r = bls_mem(BLS_FE12)
}
