// lib/p256.al: the curve P-256 (NIST secp256r1, FIPS 186-5) and ECDSA
// with SHA-256, for the certificates of TLS (lib/tls.al).
//
//   let pk: [u8] = make([u8], 65)
//   let e: i64 = p256_public(pk, d)            // 04 || x || y of the key d
//   let sig: [u8] = make([u8], 64)
//   mut e = p256_sign(sig, d, digest)          // r || s, 32 bytes each
//   let ok: i64 = p256_verify(pk, digest, sig) // 1 when right
//
// and the key exchange ECDH (secp256r1 in TLS):
//
//   let e: i64 = p256_keys_at(d.ptr, pk.ptr)    // a new key pair
//   let ok: i64 = p256_ecdh_at(shared.ptr, d.ptr, peer.ptr)
//
// d is a secret key of 32 bytes, digest the 32 bytes of SHA-256 of the
// message, all numbers big-endian as in the standards.  The nonce of a
// signature comes from the key and the digest (RFC 6979), so no random
// bytes are needed and none can leak the key.
//
// A number modulo p or n is 10 digits of 26 bits, the lowest first, in
// the form of Montgomery (times 2^260); the kernels below multiply, add
// and subtract them in a time that does not depend on the numbers.
// Points are projective (X : Y : Z) and added with the complete formulas
// of Renes, Costello and Batina (2016, algorithm 4 for a = -3), which
// also double; a scalar multiplies by a ladder that swaps with masks.
// Signing takes the same time for every key and digest.
//
// Each operation works in a workspace of p256_size() bytes on the stack
// of its caller, which is wiped at the end.  The workspace at w, in slots
// of 96 bytes:
//   0 p, 1 n, 2 2^520 mod p, 3 2^520 mod n, 4 b, 5 6 the x and y of the
//   base point G, 7 1 (all mod p, in the form of Montgomery, but p and n),
//   8 1 mod n, 9 the scratch of a product (12 words), 10 to 17 the
//   temporaries of an addition, 18 to 32 five points of 3 slots, 33 to 35
//   the x and y of p256_affine, 36 to 39 helpers of p256_nonce, p256_inv
//   and p256_out, 40 to 49 the numbers of a verification and of a public
//   key (p256_load).
//
// Import it as import "lib/p256.al" (it imports lib/sha256.al and
// lib/buf.al).

import "lib/buf.al"
import "lib/sha256.al"

fn p256_size() (r: i64) {
    mut r = 4800
}

// --- numbers modulo p and n -------------------------------------------

// The number of slot i of the workspace w.
fn p256_el(w: i64, i: i64) (r: [i64]) {
    mut r = view([i64], w + i * 96, 10)
}

// The number at address a.
fn p256_at(a: i64) (r: [i64]) {
    mut r = view([i64], a, 10)
}

fn p256_put(w: i64, i: i64, a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, j: i64, k: i64) (r: i64) {
    let p: i64 = w + i * 96
    __mem_store(p, a)
    __mem_store(p + 8, b)
    __mem_store(p + 16, c)
    __mem_store(p + 24, d)
    __mem_store(p + 32, e)
    __mem_store(p + 40, f)
    __mem_store(p + 48, g)
    __mem_store(p + 56, h)
    __mem_store(p + 64, j)
    __mem_store(p + 72, k)
    mut r = 0
}

// The constants of the workspace.
fn p256_setup(w: i64) (r: i64) {
    mut r = p256_put(w, 0, 67108863, 67108863, 67108863, 262143, 0, 0, 0, 1024, 67043328, 4194303)
    mut r = p256_put(w, 1, 6497617, 41070783, 32001851, 45522014, 62711546, 67108863, 67108863, 1023, 67043328, 4194303)
    mut r = p256_put(w, 2, 768, 0, 66060288, 67108863, 67108859, 67108799, 67108863, 66584575, 16777215, 1)
    mut r = p256_put(w, 3, 40747962, 24314746, 64528516, 6596633, 22376891, 50009688, 52662966, 8325398, 22665558, 3689317)
    mut r = p256_put(w, 4, 4972029, 58558631, 9492636, 53092620, 47120476, 8698714, 35695607, 34407784, 31279220, 3194904)
    mut r = p256_put(w, 5, 43074497, 12800098, 33651175, 51641197, 56338783, 25728065, 57879415, 24222334, 57365365, 2244989)
    mut r = p256_put(w, 6, 22372520, 21847866, 6086130, 17729145, 11840398, 8899734, 8816861, 56710330, 25843845, 1427452)
    mut r = p256_put(w, 7, 16, 0, 0, 62914560, 67108863, 67108863, 67108863, 67092479, 1048575, 0)
    mut r = p256_put(w, 8, 30255856, 13956110, 24841286, 9845272, 3248213, 1, 0, 67092480, 1048575, 0)
}

// h = f g / 2^260 modulo m (Montgomery), for f and g below m; minv is
// -1 / m modulo 2^26, t has room for 11 digits.  h may be f or g.
kernel fn p256_mont(h: [i64], f: [i64], g: [i64], m: [i64], t: [i64], minv: i64) (r: i64) {
    let i: i64 = 0
    while i < 11 {
        mut t[i] = 0
        mut i = i + 1
    }
    mut i = 0
    while i < 10 {
        let a: i64 = f[i]
        let j: i64 = 0
        while j < 10 {
            mut t[j] = t[j] + a * g[j]
            mut j = j + 1
        }
        // a multiple of m that makes the lowest digit 0
        let u: i64 = (t[0] * minv) & 67108863
        mut j = 0
        while j < 10 {
            mut t[j] = t[j] + u * m[j]
            mut j = j + 1
        }
        let c: i64 = t[0] >> 26
        mut j = 0
        while j < 10 {
            mut t[j] = t[j + 1]
            mut j = j + 1
        }
        mut t[10] = 0
        mut t[0] = t[0] + c
        mut i = i + 1
    }
    // the digits, below 2m
    let c: i64 = 0
    mut i = 0
    while i < 10 {
        let v: i64 = t[i] + c
        mut t[i] = v & 67108863
        mut c = v >> 26
        mut i = i + 1
    }
    // minus m where that is not below 0, chosen with a mask
    let b: i64 = 0
    mut i = 0
    while i < 10 {
        let v: i64 = t[i] - m[i] - b
        mut h[i] = v & 67108863
        mut b = (v >> 26) & 1
        mut i = i + 1
    }
    let keep: i64 = 0 - b
    mut i = 0
    while i < 10 {
        mut h[i] = h[i] ^ ((h[i] ^ t[i]) & keep)
        mut i = i + 1
    }
    mut r = 0
}

// h = f + g (k 1) or f - g (k -1) modulo m, f and g below m; t has room
// for 10 digits.  h may be f or g.
kernel fn p256_addk(h: [i64], f: [i64], g: [i64], m: [i64], t: [i64], k: i64) (r: i64) {
    // f + g, or f - g + m: from 0 to 2m
    let i: i64 = 0
    let c: i64 = 0
    let back: i64 = (1 - k) >> 1
    while i < 10 {
        let v: i64 = f[i] + k * g[i] + (m[i] & (0 - back)) + c
        mut t[i] = v & 67108863
        mut c = v >> 26
        mut i = i + 1
    }
    let b: i64 = 0
    mut i = 0
    while i < 10 {
        let v: i64 = t[i] - m[i] - b
        mut h[i] = v & 67108863
        mut b = (v >> 26) & 1
        mut i = i + 1
    }
    let keep: i64 = 0 - b
    mut i = 0
    while i < 10 {
        mut h[i] = h[i] ^ ((h[i] ^ t[i]) & keep)
        mut i = i + 1
    }
    mut r = 0
}

// Change the n digits at f and g for each other when bit is 1.
kernel fn p256_swap(f: [i64], g: [i64], bit: i64) (r: i64) {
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
fn p256_mul(w: i64, q: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    if q == 0 {
        mut r = p256_mont(h, f, g, p256_el(w, 0), view([i64], w + 9 * 96, 12), 1)
    } else {
        mut r = p256_mont(h, f, g, p256_el(w, 1), view([i64], w + 9 * 96, 12), 33602639)
    }
}

fn p256_add(w: i64, q: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = p256_addk(h, f, g, p256_el(w, q), view([i64], w + 9 * 96, 12), 1)
}

fn p256_sub(w: i64, q: i64, h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = p256_addk(h, f, g, p256_el(w, q), view([i64], w + 9 * 96, 12), -1)
}

fn p256_copy(h: [i64], f: [i64]) (r: i64) {
    for i in 0..10 {
        mut h[i] = f[i]
    }
    mut r = 0
}

// The 32 bytes at s (big-endian) as digits, and back.  The number is
// below 2^256 and is not reduced.
fn p256_read(h: [i64], s: i64) (r: i64) {
    for i in 0..10 {
        mut h[i] = 0
    }
    for k in 0..256 {
        let bit: i64 = (__byte_load(s, 31 - k / 8) >> (k % 8)) & 1
        mut h[k / 26] = h[k / 26] | (bit << (k % 26))
    }
    mut r = 0
}

fn p256_write(out: i64, f: [i64]) (r: i64) {
    for i in 0..32 {
        __byte_store(out, i, 0)
    }
    for k in 0..256 {
        let bit: i64 = (f[k / 26] >> (k % 26)) & 1
        __byte_store(out, 31 - k / 8, __byte_load(out, 31 - k / 8) | (bit << (k % 8)))
    }
    mut r = 0
}

// Into the form of Montgomery and out of it.
fn p256_in(w: i64, q: i64, h: [i64], f: [i64]) (r: i64) {
    mut r = p256_mul(w, q, h, f, p256_el(w, 2 + q))
}

fn p256_out(w: i64, q: i64, h: [i64], f: [i64]) (r: i64) {
    let one: [i64] = p256_el(w, 39)
    mut r = p256_copy(one, p256_el(w, 7))
    for i in 0..10 {
        mut one[i] = 0
    }
    mut one[0] = 1
    mut r = p256_mul(w, q, h, f, one)
}

// h = f to the power m - 2, 1 / f (0 for 0), in a time that does not
// depend on f; slots 37 and 38.
fn p256_inv(w: i64, q: i64, h: [i64], f: [i64]) (r: i64) {
    let acc: [i64] = p256_el(w, 37)
    let base: [i64] = p256_el(w, 38)
    let m: [i64] = p256_el(w, q)
    mut r = p256_copy(base, f)
    mut r = p256_copy(acc, p256_el(w, 7 + q))
    let k: i64 = 255
    while k >= 0 {
        // the bits of m - 2: m minus 2 in its lowest digit (m ends in an
        // odd digit above 2)
        // the modulus is no secret
        let e: i64 = public(m[k / 26])
        if k < 26 { mut e = e - 2 }
        let bit: i64 = (e >> (k % 26)) & 1
        mut r = p256_mul(w, q, acc, acc, acc)
        if bit == 1 {
            mut r = p256_mul(w, q, acc, acc, base)
        }
        mut k = k - 1
    }
    mut r = p256_copy(h, acc)
}

// 1 when the number f below 2^256 is below m (q 0 p, 1 n).
fn p256_below(w: i64, q: i64, f: [i64]) (r: i64) {
    let m: [i64] = p256_el(w, q)
    let b: i64 = 0
    for i in 0..10 {
        let v: i64 = f[i] - m[i] - b
        mut b = (v >> 26) & 1
    }
    mut r = b
}

// 1 when f is 0.
fn p256_zero(f: [i64]) (r: i64) {
    let d: i64 = 0
    for i in 0..10 {
        mut d = d | f[i]
    }
    mut r = 1 & ((d - 1) >> 32)
}

// --- points -------------------------------------------------------------

fn p256_pt(w: i64, i: i64) (r: i64) {
    mut r = w + (18 + 3 * i) * 96
}

// The coordinate c (0 X, 1 Y, 2 Z) of the point at p.
fn p256_co(p: i64, c: i64) (r: [i64]) {
    mut r = view([i64], p + c * 96, 10)
}

// The point at infinity (0 : 1 : 0).
fn p256_infinity(w: i64, p: i64) (r: i64) {
    let x: [i64] = p256_co(p, 0)
    let z: [i64] = p256_co(p, 2)
    for i in 0..10 {
        mut x[i] = 0
        mut z[i] = 0
    }
    mut r = p256_copy(p256_co(p, 1), p256_el(w, 7))
}

fn p256_copy_pt(q: i64, p: i64) (r: i64) {
    for c in 0..3 {
        mut r = p256_copy(p256_co(q, c), p256_co(p, c))
    }
}

// rp = p + q for any points, also p + p (Renes, Costello and Batina,
// algorithm 4); slots 10 to 17.  rp may be p or q.
fn p256_padd(w: i64, rp: i64, p: i64, q: i64) (r: i64) {
    let t0: [i64] = p256_el(w, 10)
    let t1: [i64] = p256_el(w, 11)
    let t2: [i64] = p256_el(w, 12)
    let t3: [i64] = p256_el(w, 13)
    let t4: [i64] = p256_el(w, 14)
    let x3: [i64] = p256_el(w, 15)
    let y3: [i64] = p256_el(w, 16)
    let z3: [i64] = p256_el(w, 17)
    let x1: [i64] = p256_co(p, 0)
    let y1: [i64] = p256_co(p, 1)
    let z1: [i64] = p256_co(p, 2)
    let x2: [i64] = p256_co(q, 0)
    let y2: [i64] = p256_co(q, 1)
    let z2: [i64] = p256_co(q, 2)
    let b: [i64] = p256_el(w, 4)
    mut r = p256_mul(w, 0, t0, x1, x2)
    mut r = p256_mul(w, 0, t1, y1, y2)
    mut r = p256_mul(w, 0, t2, z1, z2)
    mut r = p256_add(w, 0, t3, x1, y1)
    mut r = p256_add(w, 0, t4, x2, y2)
    mut r = p256_mul(w, 0, t3, t3, t4)
    mut r = p256_add(w, 0, t4, t0, t1)
    mut r = p256_sub(w, 0, t3, t3, t4)
    mut r = p256_add(w, 0, t4, y1, z1)
    mut r = p256_add(w, 0, x3, y2, z2)
    mut r = p256_mul(w, 0, t4, t4, x3)
    mut r = p256_add(w, 0, x3, t1, t2)
    mut r = p256_sub(w, 0, t4, t4, x3)
    mut r = p256_add(w, 0, x3, x1, z1)
    mut r = p256_add(w, 0, y3, x2, z2)
    mut r = p256_mul(w, 0, x3, x3, y3)
    mut r = p256_add(w, 0, y3, t0, t2)
    mut r = p256_sub(w, 0, y3, x3, y3)
    mut r = p256_mul(w, 0, z3, b, t2)
    mut r = p256_sub(w, 0, x3, y3, z3)
    mut r = p256_add(w, 0, z3, x3, x3)
    mut r = p256_add(w, 0, x3, x3, z3)
    mut r = p256_sub(w, 0, z3, t1, x3)
    mut r = p256_add(w, 0, x3, t1, x3)
    mut r = p256_mul(w, 0, y3, b, y3)
    mut r = p256_add(w, 0, t1, t2, t2)
    mut r = p256_add(w, 0, t2, t1, t2)
    mut r = p256_sub(w, 0, y3, y3, t2)
    mut r = p256_sub(w, 0, y3, y3, t0)
    mut r = p256_add(w, 0, t1, y3, y3)
    mut r = p256_add(w, 0, y3, t1, y3)
    mut r = p256_add(w, 0, t1, t0, t0)
    mut r = p256_add(w, 0, t0, t1, t0)
    mut r = p256_sub(w, 0, t0, t0, t2)
    mut r = p256_mul(w, 0, t1, t4, y3)
    mut r = p256_mul(w, 0, t2, t0, y3)
    mut r = p256_mul(w, 0, y3, x3, z3)
    mut r = p256_add(w, 0, y3, y3, t2)
    mut r = p256_mul(w, 0, x3, t3, x3)
    mut r = p256_sub(w, 0, x3, x3, t1)
    mut r = p256_mul(w, 0, z3, t4, z3)
    mut r = p256_mul(w, 0, t1, t3, t0)
    mut r = p256_add(w, 0, z3, z3, t1)
    mut r = p256_copy(p256_co(rp, 0), x3)
    mut r = p256_copy(p256_co(rp, 1), y3)
    mut r = p256_copy(p256_co(rp, 2), z3)
}

// rp = [s] p for the 32 bytes of s (big-endian, all 256 bits), in a time
// that does not depend on s; points 0 and 1 of the workspace.
fn p256_smul(w: i64, rp: i64, s: i64, p: i64) (r: i64) {
    let r0: i64 = p256_pt(w, 0)
    let r1: i64 = p256_pt(w, 1)
    mut r = p256_infinity(w, r0)
    mut r = p256_copy_pt(r1, p)
    let k: i64 = 255
    while k >= 0 {
        let bit: i64 = (__byte_load(s, 31 - k / 8) >> (k % 8)) & 1
        mut r = p256_swap(view([i64], r0, 36), view([i64], r1, 36), bit)
        mut r = p256_padd(w, r1, r0, r1)
        mut r = p256_padd(w, r0, r0, r0)
        mut r = p256_swap(view([i64], r0, 36), view([i64], r1, 36), bit)
        mut k = k - 1
    }
    mut r = p256_copy_pt(rp, r0)
}

// The base point G as point i.
fn p256_base(w: i64, i: i64) (r: i64) {
    let g: i64 = p256_pt(w, i)
    mut r = p256_copy(p256_co(g, 0), p256_el(w, 5))
    mut r = p256_copy(p256_co(g, 1), p256_el(w, 6))
    mut r = p256_copy(p256_co(g, 2), p256_el(w, 7))
    mut r = g
}

// x and y (not in the form of Montgomery) of the point p into slots 33
// and 34; 1, or 0 for the point at infinity.
fn p256_affine(w: i64, p: i64) (r: i64) {
    let zi: [i64] = p256_el(w, 35)
    let x: [i64] = p256_el(w, 33)
    let y: [i64] = p256_el(w, 34)
    mut r = p256_inv(w, 0, zi, p256_co(p, 2))
    mut r = p256_mul(w, 0, x, p256_co(p, 0), zi)
    mut r = p256_mul(w, 0, y, p256_co(p, 1), zi)
    mut r = p256_out(w, 0, x, x)
    mut r = p256_out(w, 0, y, y)
    mut r = 1 - p256_zero(p256_co(p, 2))
}

// --- keys and signatures ---------------------------------------------

// The public key of the secret d (32 bytes) at pk: 65 bytes, 04, x and y.
fn p256_public_at(pk: i64, d: i64) (r: i64) {
    let w: i64 = __alloca(4800)
    mut r = p256_setup(w)
    let q: i64 = p256_pt(w, 3)
    mut r = p256_smul(w, q, d, p256_base(w, 2))
    mut r = p256_affine(w, q)
    __byte_store(pk, 0, 4)
    mut r = p256_write(pk + 1, p256_el(w, 33))
    mut r = p256_write(pk + 33, p256_el(w, 34))
    mut r = sha256_wipe(w, 4800)
}

// The nonce k of RFC 6979 (HMAC-SHA256) for the key d and the digest h,
// all 32 bytes; slot 36 helps.
fn p256_nonce(w: i64, k: i64, d: i64, h: i64) (r: i64) {
    let v: i64 = __alloca(32)
    let key: i64 = __alloca(32)
    let m: i64 = __alloca(97)
    let hn: i64 = __alloca(32)
    let st: i64 = __alloca(736)
    let f: [i64] = p256_el(w, 36)
    // bits2octets(h): h modulo n, below 2n
    mut r = p256_read(f, h)
    let sub: [i64] = p256_el(w, 39)
    mut r = p256_copy(sub, f)
    let b: i64 = 0
    for i in 0..10 {
        let x: i64 = sub[i] - p256_el(w, 1)[i] - b
        mut sub[i] = x & 67108863
        mut b = (x >> 26) & 1
    }
    let keep: i64 = 0 - b
    for i in 0..10 {
        mut f[i] = sub[i] ^ ((f[i] ^ sub[i]) & keep)
    }
    mut r = p256_write(hn, f)
    for i in 0..32 {
        __byte_store(v, i, 1)
        __byte_store(key, i, 0)
    }
    for round in 0..2 {
        // K = HMAC_K(V || round || d || h mod n); V = HMAC_K(V)
        mut r = buf_copy(m, v, 32)
        __byte_store(m, 32, round)
        mut r = buf_copy(m + 33, d, 32)
        mut r = buf_copy(m + 65, hn, 32)
        mut r = hmac_sha256_init(st, key, 32)
        mut r = hmac_sha256_add(st, m, 97)
        mut r = hmac_sha256_end(st, key)
        mut r = hmac_sha256_init(st, key, 32)
        mut r = hmac_sha256_add(st, v, 32)
        mut r = hmac_sha256_end(st, v)
    }
    let found: i64 = 0
    while found == 0 {
        mut r = hmac_sha256_init(st, key, 32)
        mut r = hmac_sha256_add(st, v, 32)
        mut r = hmac_sha256_end(st, v)
        mut r = p256_read(f, v)
        // whether a candidate is passed over (0, or not below n: about one
        // in 2^32) may be known; the nonce that is taken is not
        if public((p256_zero(f) == 0) & (p256_below(w, 1, f) == 1)) {
            mut found = 1
        } else {
            mut r = buf_copy(m, v, 32)
            __byte_store(m, 32, 0)
            mut r = hmac_sha256_init(st, key, 32)
            mut r = hmac_sha256_add(st, m, 33)
            mut r = hmac_sha256_end(st, key)
            mut r = hmac_sha256_init(st, key, 32)
            mut r = hmac_sha256_add(st, v, 32)
            mut r = hmac_sha256_end(st, v)
        }
    }
    mut r = buf_copy(k, v, 32)
    mut r = sha256_wipe(v, 32)
    mut r = sha256_wipe(key, 32)
    mut r = sha256_wipe(m, 97)
}

// The signature (r || s, 64 bytes at sig) of the digest h (32 bytes) with
// the key d (32 bytes, 1 to n - 1).
fn p256_sign_at(sig: i64, d: i64, h: i64) (r: i64) {
    let w: i64 = __alloca(4800)
    let k: i64 = __alloca(32)
    mut r = p256_setup(w)
    mut r = p256_nonce(w, k, d, h)
    // R = [k] G; r = its x modulo n
    let q: i64 = p256_pt(w, 3)
    mut r = p256_smul(w, q, k, p256_base(w, 2))
    mut r = p256_affine(w, q)
    let rr: [i64] = p256_el(w, 33)
    let sub: [i64] = p256_el(w, 39)
    let b: i64 = 0
    for i in 0..10 {
        let x: i64 = rr[i] - p256_el(w, 1)[i] - b
        mut sub[i] = x & 67108863
        mut b = (x >> 26) & 1
    }
    let keep: i64 = 0 - b
    for i in 0..10 {
        mut rr[i] = sub[i] ^ ((rr[i] ^ sub[i]) & keep)
    }
    mut r = p256_write(sig, rr)
    // s = (h + r d) / k modulo n, in the form of Montgomery
    let hm: [i64] = p256_el(w, 34)
    let dm: [i64] = p256_el(w, 35)
    let km: [i64] = p256_el(w, 36)
    mut r = p256_in(w, 1, rr, rr)
    mut r = p256_read(dm, d)
    mut r = p256_in(w, 1, dm, dm)
    mut r = p256_read(hm, h)
    // h below 2^256 < 2n: minus n where that is not below 0
    mut b = 0
    for i in 0..10 {
        let x: i64 = hm[i] - p256_el(w, 1)[i] - b
        mut sub[i] = x & 67108863
        mut b = (x >> 26) & 1
    }
    mut keep = 0 - b
    for i in 0..10 {
        mut hm[i] = sub[i] ^ ((hm[i] ^ sub[i]) & keep)
    }
    mut r = p256_in(w, 1, hm, hm)
    mut r = p256_read(km, k)
    mut r = p256_in(w, 1, km, km)
    mut r = p256_inv(w, 1, km, km)
    mut r = p256_mul(w, 1, dm, dm, rr)
    mut r = p256_add(w, 1, hm, hm, dm)
    mut r = p256_mul(w, 1, hm, hm, km)
    mut r = p256_out(w, 1, hm, hm)
    mut r = p256_write(sig + 32, hm)
    mut r = sha256_wipe(w, 4800)
    mut r = sha256_wipe(k, 32)
}

// The public key pk (65 bytes: 04, x, y) as point i of the workspace, in
// the form of Montgomery: 1, or 0 when it is no point of the curve (x or
// y not below p, or y^2 is not x^3 - 3x + b); slots 42 to 45 help.
fn p256_load(w: i64, i: i64, pk: i64) (r: i64) {
    mut r = 0
    let x: [i64] = p256_el(w, 42)
    let y: [i64] = p256_el(w, 43)
    let a: [i64] = p256_el(w, 44)
    let c: [i64] = p256_el(w, 45)
    let pq: i64 = p256_pt(w, i)
    let e: i64 = p256_read(x, pk + 1)
    mut e = p256_read(y, pk + 33)
    if public((__byte_load(pk, 0) != 4) | (p256_below(w, 0, x) == 0) | (p256_below(w, 0, y) == 0)) {
        return
    }
    mut e = p256_in(w, 0, p256_co(pq, 0), x)
    mut e = p256_in(w, 0, p256_co(pq, 1), y)
    mut e = p256_copy(p256_co(pq, 2), p256_el(w, 7))
    mut e = p256_mul(w, 0, a, p256_co(pq, 1), p256_co(pq, 1))
    mut e = p256_mul(w, 0, c, p256_co(pq, 0), p256_co(pq, 0))
    mut e = p256_mul(w, 0, c, c, p256_co(pq, 0))
    mut e = p256_sub(w, 0, c, c, p256_co(pq, 0))
    mut e = p256_sub(w, 0, c, c, p256_co(pq, 0))
    mut e = p256_sub(w, 0, c, c, p256_co(pq, 0))
    mut e = p256_add(w, 0, c, c, p256_el(w, 4))
    mut e = p256_sub(w, 0, a, a, c)
    // whether the key of the other side is a point may be known
    mut r = public(p256_zero(a))
}

// 1 when sig (r || s) is a signature of the digest h by the public key pk
// (65 bytes, 04, x and y), else 0.
fn p256_verify_at(pk: i64, h: i64, sig: i64) (r: i64) {
    let w: i64 = __alloca(4800)
    let u1: i64 = __alloca(32)
    let u2: i64 = __alloca(32)
    mut r = 0
    let e: i64 = p256_setup(w)
    let rr: [i64] = p256_el(w, 40)
    let ss: [i64] = p256_el(w, 41)
    mut e = p256_read(rr, sig)
    mut e = p256_read(ss, sig + 32)
    if p256_zero(rr) == 1 || p256_zero(ss) == 1 || p256_below(w, 1, rr) == 0 || p256_below(w, 1, ss) == 0 {
        return
    }
    let pq: i64 = p256_pt(w, 2)
    if p256_load(w, 2, pk) == 0 {
        return
    }
    // u1 = h / s, u2 = r / s modulo n
    let hm: [i64] = p256_el(w, 46)
    let si: [i64] = p256_el(w, 47)
    let rm: [i64] = p256_el(w, 48)
    mut e = p256_read(hm, h)
    if p256_below(w, 1, hm) == 0 {
        mut e = p256_sub(w, 1, hm, hm, p256_el(w, 1))
    }
    mut e = p256_in(w, 1, hm, hm)
    mut e = p256_in(w, 1, si, ss)
    mut e = p256_inv(w, 1, si, si)
    mut e = p256_in(w, 1, rm, rr)
    mut e = p256_mul(w, 1, hm, hm, si)
    mut e = p256_out(w, 1, hm, hm)
    mut e = p256_write(u1, hm)
    mut e = p256_mul(w, 1, rm, rm, si)
    mut e = p256_out(w, 1, rm, rm)
    mut e = p256_write(u2, rm)
    // [u1] G + [u2] Q, whose x modulo n must be r
    let a1: i64 = p256_pt(w, 3)
    let a2: i64 = p256_pt(w, 4)
    mut e = p256_smul(w, a2, u2, pq)
    mut e = p256_smul(w, a1, u1, p256_base(w, 2))
    mut e = p256_padd(w, a1, a1, a2)
    if p256_affine(w, a1) == 0 {
        return
    }
    let xr: [i64] = p256_el(w, 33)
    if p256_below(w, 1, xr) == 0 {
        mut e = p256_sub(w, 1, xr, xr, p256_el(w, 1))
    }
    let d: i64 = 0
    for i in 0..10 {
        mut d = d | (xr[i] ^ rr[i])
    }
    if d == 0 { mut r = 1 }
}

// ECDH: the x of [d] Q (32 bytes at out) for the secret d (32 bytes) and
// the public key q of the other side (65 bytes: 04, x, y): 1, or 0 when q
// is no point of the curve.  The time does not depend on d.
fn p256_ecdh_at(out: i64, d: i64, q: i64) (r: i64) {
    let w: i64 = __alloca(4800)
    let e: i64 = p256_setup(w)
    mut r = p256_load(w, 2, q)
    if r == 1 {
        let s: i64 = p256_pt(w, 3)
        mut e = p256_smul(w, s, d, p256_pt(w, 2))
        // whether it is the point at infinity may be known
        mut r = public(p256_affine(w, s))
        mut e = p256_write(out, p256_el(w, 33))
    }
    mut e = sha256_wipe(w, 4800)
}

// A new secret key (32 random bytes, from 1 to n - 1) at d and its public
// key (65 bytes) at pk: 1, or 0 without random bytes.
fn p256_keys_at(d: i64, pk: i64) (r: i64) {
    let w: i64 = __alloca(4800)
    let f: [i64] = p256_el(w, 36)
    let e: i64 = p256_setup(w)
    mut r = 0
    let tries: i64 = 0
    while r == 0 && tries < 64 {
        if __random(d, 32) == 0 {
            mut e = p256_read(f, d)
            // a number that is not below n comes once in 2^32 times: that
            // another try was needed may be known
            if public((p256_zero(f) == 0) & (p256_below(w, 1, f) == 1)) { mut r = 1 }
        }
        mut tries = tries + 1
    }
    mut e = sha256_wipe(w, 4800)
    if r == 1 { mut e = p256_public_at(pk, d) }
}

// --- with slices ---

// The public key (65 bytes: 04, x, y) of the secret d (32 bytes): 0, or
// -1 when a slice is too short.
fn p256_public(pk: [u8], d: [u8]) (r: i64) {
    mut r = -1
    if pk.len >= 65 && d.len == 32 {
        mut r = p256_public_at(pk.ptr, d.ptr)
        mut r = 0
    }
}

// The signature r || s (64 bytes) of the digest (32 bytes) with the key d
// (32 bytes): 0, or -1 when a slice is too short.
fn p256_sign(sig: [u8], d: [u8], digest: [u8]) (r: i64) {
    mut r = -1
    if sig.len >= 64 && d.len == 32 && digest.len == 32 {
        mut r = p256_sign_at(sig.ptr, d.ptr, digest.ptr)
        mut r = 0
    }
}

// 1 when sig (64 bytes) is a signature of the digest (32 bytes) by pk (65
// bytes), else 0.
fn p256_verify(pk: [u8], digest: [u8], sig: [u8]) (r: i64) {
    mut r = 0
    if pk.len == 65 && digest.len == 32 && sig.len == 64 {
        mut r = p256_verify_at(pk.ptr, digest.ptr, sig.ptr)
    }
}
