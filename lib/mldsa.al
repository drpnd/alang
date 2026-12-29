// lib/mldsa.al: ML-DSA-65 (FIPS 204), signatures that a quantum computer
// does not break either, as far as is known; the certificates of
// lib/tls.al (draft-ietf-tls-mldsa) use it.
//
//   let e: i64 = mldsa_keys(seed, pk, sk)       // 32 random bytes; 1952
//                                               // and 4032 bytes
//   mut e = mldsa_sign(sig, sk, msg, ctx, rnd)  // 3309 bytes; ctx at most
//                                               // 255 bytes; rnd 32 random
//                                               // bytes (32 zeros: the
//                                               // deterministic variant)
//   let ok: i64 = mldsa_verify(pk, msg, ctx, sig)   // 1 when right
//
// The names are those of the standard: pk is the public key, sk the
// secret one in its expanded form of 4032 bytes, seed the 32 bytes xi that
// make both.  A polynomial is 256 words from 0 to q - 1 (q = 8380417).
// Products and sums are kernels without branches on the numbers; a
// signature takes a number of rounds that depends on the key and the
// message (FIPS 204 allows it), and each round the same time.
//
// Import it as import "lib/mldsa.al" (it imports lib/sha3.al).

import "lib/sha3.al"

let g_mldsa_z: i64 = 0      // the 256 powers of 1753 of the transform

fn mldsa_setup() (r: i64) {
    mut r = sha3_setup()
    if g_mldsa_z == 0 {
        let z: [i64] = view([i64], __malloc(256 * 8), 256)
        for i in 0..256 {
            // the 8 bits of i in the other order
            let k: i64 = 0
            for j in 0..8 {
                mut k = k | (((i >> j) & 1) << (7 - j))
            }
            let a: i64 = 1
            for j in 0..k {
                mut a = a * 1753 % 8380417
            }
            mut z[i] = a
        }
        mut g_mldsa_z = z.ptr
    }
}

// === Polynomials ===
//
// A remainder of q without a division: for 0 <= x < 2^48, three times
// x = (x >> 23) * 8191 + (x & (2^23 - 1)), since 2^23 is 8191 modulo q,
// leaves x below 2q, and q goes off once where that is not below 0.

// The transform (NTT) of w.
kernel fn mldsa_ntt(w: [i64], z: [i64]) (r: i64) {
    let m: i64 = 0
    let len: i64 = 128
    while len >= 1 {
        let start: i64 = 0
        while start < 256 {
            mut m = m + 1
            let zeta: i64 = z[m]
            let j: i64 = start
            let end: i64 = start + len
            while j < end {
                let t: i64 = zeta * w[j + len]
                mut t = ((t >> 23) * 8191) + (t & 8388607)
                mut t = ((t >> 23) * 8191) + (t & 8388607)
                mut t = ((t >> 23) * 8191) + (t & 8388607)
                mut t = t - 8380417
                mut t = t + ((t >> 63) & 8380417)
                let a: i64 = w[j]
                let d: i64 = a - t
                mut w[j + len] = d + ((d >> 63) & 8380417)
                let s: i64 = a + t - 8380417
                mut w[j] = s + ((s >> 63) & 8380417)
                mut j = j + 1
            }
            mut start = end + len
        }
        mut len = len >> 1
    }
    mut r = 0
}

// And back, with the factor 1 / 256.
kernel fn mldsa_back(w: [i64], z: [i64]) (r: i64) {
    let m: i64 = 256
    let len: i64 = 1
    while len < 256 {
        let start: i64 = 0
        while start < 256 {
            mut m = m - 1
            let zeta: i64 = 8380417 - z[m]
            let j: i64 = start
            let end: i64 = start + len
            while j < end {
                let a: i64 = w[j]
                let b: i64 = w[j + len]
                let s: i64 = a + b - 8380417
                mut w[j] = s + ((s >> 63) & 8380417)
                let t: i64 = (a - b + 8380417) * zeta
                mut t = ((t >> 23) * 8191) + (t & 8388607)
                mut t = ((t >> 23) * 8191) + (t & 8388607)
                mut t = ((t >> 23) * 8191) + (t & 8388607)
                mut t = t - 8380417
                mut w[j + len] = t + ((t >> 63) & 8380417)
                mut j = j + 1
            }
            mut start = end + len
        }
        mut len = len << 1
    }
    let i: i64 = 0
    while i < 256 {
        let t: i64 = w[i] * 8347681
        mut t = ((t >> 23) * 8191) + (t & 8388607)
        mut t = ((t >> 23) * 8191) + (t & 8388607)
        mut t = ((t >> 23) * 8191) + (t & 8388607)
        mut t = t - 8380417
        mut w[i] = t + ((t >> 63) & 8380417)
        mut i = i + 1
    }
    mut r = 0
}

// o = o + a * b (add 1) or a * b (add 0), all of them transformed.
kernel fn mldsa_mul(o: [i64], a: [i64], b: [i64], add: i64) (r: i64) {
    let i: i64 = 0
    let keep: i64 = 0 - add
    while i < 256 {
        let t: i64 = a[i] * b[i]
        mut t = ((t >> 23) * 8191) + (t & 8388607)
        mut t = ((t >> 23) * 8191) + (t & 8388607)
        mut t = ((t >> 23) * 8191) + (t & 8388607)
        mut t = t - 8380417
        mut t = t + ((t >> 63) & 8380417)
        mut t = t + (o[i] & keep) - 8380417
        mut o[i] = t + ((t >> 63) & 8380417)
        mut i = i + 1
    }
    mut r = 0
}

// o = a + b (k 1) or a - b (k -1).
kernel fn mldsa_addk(o: [i64], a: [i64], b: [i64], k: i64) (r: i64) {
    let i: i64 = 0
    while i < 256 {
        let t: i64 = a[i] + k * b[i]
        mut t = t + ((t >> 63) & 8380417) - 8380417
        mut o[i] = t + ((t >> 63) & 8380417)
        mut i = i + 1
    }
    mut r = 0
}

// Polynomial i of the workspace at w.
fn mldsa_poly(w: i64, i: i64) (r: [i64]) {
    mut r = view([i64], w + i * 2048, 256)
}

fn mldsa_copy(o: [i64], a: [i64]) (r: i64) {
    for i in 0..256 {
        mut o[i] = a[i]
    }
    mut r = 0
}

// The number x (0 to q - 1) between -(q - 1) / 2 and (q - 1) / 2.
fn mldsa_signed(x: i64) (r: i64) {
    mut r = x - (8380417 & ((4190208 - x) >> 63))
}

// The largest |x| of the polynomial.
fn mldsa_norm(a: [i64]) (r: i64) {
    mut r = 0
    for i in 0..256 {
        let v: i64 = mldsa_signed(a[i])
        let m: i64 = v >> 63
        mut v = (v ^ m) - m
        let d: i64 = r - v
        mut r = r - (d & (d >> 63))
    }
}

// HighBits and LowBits of a number from 0 to q - 1 (gamma2 = (q - 1) / 32).
fn mldsa_high(a: i64) (r: i64) {
    let a1: i64 = (a + 127) >> 7
    mut a1 = (a1 * 1025 + (1 << 21)) >> 22
    mut r = a1 & 15
}

fn mldsa_low(a: i64) (r: i64) {
    mut r = a - mldsa_high(a) * 523776
    mut r = r - (((4190208 - r) >> 63) & 8380417)
}

// --- bytes ---

// The 256 numbers of a, b bits each, the lowest bit first, at out.
fn mldsa_put(out: i64, a: [i64], b: i64) (r: i64) {
    let acc: i64 = 0
    let have: i64 = 0
    let at: i64 = 0
    for i in 0..256 {
        mut acc = acc | (a[i] << have)
        mut have = have + b
        while have >= 8 {
            __byte_store(out, at, acc & 255)
            mut acc = acc >> 8
            mut have = have - 8
            mut at = at + 1
        }
    }
    mut r = at
}

// And back from the bytes at p.
fn mldsa_get(p: i64, a: [i64], b: i64) (r: i64) {
    let acc: i64 = 0
    let have: i64 = 0
    let at: i64 = 0
    let mask: i64 = (1 << b) - 1
    for i in 0..256 {
        while have < b {
            mut acc = acc | (__byte_load(p, at) << have)
            mut have = have + 8
            mut at = at + 1
        }
        mut a[i] = acc & mask
        mut acc = acc >> b
        mut have = have - b
    }
    mut r = at
}

// a[i] = c - a[i] modulo q (to and from the forms eta - s, 2^12 - t0 and
// gamma1 - z of the standard; the same function both ways).
fn mldsa_flip(a: [i64], c: i64) (r: i64) {
    for i in 0..256 {
        let t: i64 = c - a[i]
        mut a[i] = t + ((t >> 63) & 8380417)
        mut a[i] = a[i] - (8380417 & ((8380416 - a[i]) >> 63))
    }
    mut r = 0
}

// The same for numbers that are signed (a[i] - c is to be from 0 on).
fn mldsa_unflip(a: [i64], c: i64) (r: i64) {
    for i in 0..256 {
        let t: i64 = mldsa_signed(a[i])
        mut a[i] = c - t
    }
    mut r = 0
}

// --- sampling ---

// A polynomial of the matrix A (RejNTTPoly of rho || s || r), with
// SHAKE128.
fn mldsa_matrix(a: [i64], rho: i64, s: i64, rr: i64) (r: i64) {
    let seed: [u8] = view([u8], __alloca(40), 34)
    let st: [i64] = view([i64], __alloca(200), 25)
    let blk: [u8] = view([u8], __alloca(168), 168)
    for i in 0..32 {
        mut seed[i] = __byte_load(rho, i)
    }
    mut seed[32] = s
    mut seed[33] = rr
    mut r = sha3_absorb(st, seed, 168, 31)
    let n: i64 = 0
    while n < 256 {
        mut r = sha3_squeeze(st, blk)
        let i: i64 = 0
        while i < 168 && n < 256 {
            let v: i64 = blk[i] | (blk[i + 1] << 8) | ((blk[i + 2] & 127) << 16)
            if v < 8380417 {
                mut a[n] = v
                mut n = n + 1
            }
            mut i = i + 3
        }
    }
}

// A polynomial with numbers from -4 to 4 (RejBoundedPoly of seed ||
// index), with SHAKE256; the seed has 64 bytes.
fn mldsa_small(a: [i64], seed: i64, index: i64) (r: i64) {
    let s: [u8] = view([u8], __alloca(72), 66)
    let st: [i64] = view([i64], __alloca(200), 25)
    let blk: [u8] = view([u8], __alloca(136), 136)
    for i in 0..64 {
        mut s[i] = __byte_load(seed, i)
    }
    mut s[64] = index & 255
    mut s[65] = index >> 8
    mut r = sha3_absorb(st, s, 136, 31)
    let n: i64 = 0
    while n < 256 {
        mut r = sha3_squeeze(st, blk)
        let i: i64 = 0
        while i < 136 && n < 256 {
            let lo: i64 = blk[i] & 15
            let hi: i64 = blk[i] >> 4
            // whether a number of the hash is passed over (too large) may
            // be known: the numbers that are taken are not, and the next
            // try is another part of the hash (FIPS 204, 3.6.3)
            if public(lo < 9) {
                mut a[n] = 4 - lo
                mut n = n + 1
            }
            if public(hi < 9) && n < 256 {
                mut a[n] = 4 - hi
                mut n = n + 1
            }
            mut i = i + 1
        }
    }
    // -4 to 4, modulo q
    for i in 0..256 {
        mut a[i] = a[i] + ((a[i] >> 63) & 8380417)
    }
    // the seed of the secret vectors, and the state of SHAKE that took it
    // in, stay nowhere
    mut r = buf8wipe(s.ptr, 66)
    mut r = buf8wipe(st.ptr, 200)
    mut r = buf8wipe(blk.ptr, 136)
}

// The polynomial c of the challenge (SampleInBall of ct, 48 bytes): 49
// numbers 1 or q - 1, the rest 0.
fn mldsa_ball(c: [i64], ct: i64) (r: i64) {
    let st: [i64] = view([i64], __alloca(200), 25)
    let blk: [u8] = view([u8], __alloca(136), 136)
    mut r = sha3_absorb(st, view([u8], ct, 48), 136, 31)
    mut r = sha3_squeeze(st, blk)
    let signs: i64 = 0
    for i in 0..8 {
        mut signs = signs | (blk[i] << (8 * i))
    }
    let at: i64 = 8
    for i in 0..256 {
        mut c[i] = 0
    }
    let i: i64 = 256 - 49
    while i < 256 {
        let j: i64 = 256
        while j > i {
            if at == 136 {
                mut r = sha3_squeeze(st, blk)
                mut at = 0
            }
            mut j = blk[at]
            mut at = at + 1
        }
        mut c[i] = c[j]
        mut c[j] = 1 + (8380415 & (0 - (signs & 1)))
        mut signs = (signs >> 1) & 9223372036854775807
        mut i = i + 1
    }
}

// SHAKE256 of the n bytes at p into the m bytes at out.
fn mldsa_h(p: i64, n: i64, out: i64, m: i64) (r: i64) {
    mut r = shake256(view([u8], p, n), view([u8], out, m))
}

// === Keys, signatures ===
//
// The workspace of 100 polynomials: 0 to 29 the matrix A (row i, column j
// at 5 i + j), 30 to 34 s1, 35 to 40 s2, 41 to 46 t0 (all transformed),
// 47 to 51 y, 52 to 57 w, 58 to 62 z, 63 to 68 cs2, 69 to 74 ct0, 75 c,
// 76 to 81 the hints, 82 to 86 the transform of y, 87 a sum.

fn mldsa_expand_a(w: i64, rho: i64) (r: i64) {
    for i in 0..6 {
        for j in 0..5 {
            mut r = mldsa_matrix(mldsa_poly(w, 5 * i + j), rho, j, i)
        }
    }
}

// Row i of A times the 5 transformed polynomials from from on, back from
// the transform, into o.
fn mldsa_row(w: i64, i: i64, from: i64, o: [i64]) (r: i64) {
    let z: [i64] = view([i64], g_mldsa_z, 256)
    mut r = mldsa_mul(o, mldsa_poly(w, 5 * i), mldsa_poly(w, from), 0)
    for j in 1..5 {
        mut r = mldsa_mul(o, mldsa_poly(w, 5 * i + j), mldsa_poly(w, from + j), 1)
    }
    mut r = mldsa_back(o, z)
}

// The keys of the seed xi (32 bytes): pk (1952 bytes) and sk (4032): 0, or
// -1 when a slice is too short.
fn mldsa_keys(seed: [u8], pk: [u8], sk: [u8]) (r: i64) secret seed {
    mut r = -1
    if seed.len != 32 || pk.len < 1952 || sk.len < 4032 { return }
    let e: i64 = mldsa_setup()
    let z: [i64] = view([i64], g_mldsa_z, 256)
    let w: i64 = __malloc(100 * 2048)
    let h: i64 = __alloca(136)
    mut e = buf8(h, seed.ptr, 32)
    __byte_store(h, 32, 6)
    __byte_store(h, 33, 5)
    // rho, rho' and K
    mut e = mldsa_h(h, 34, h, 128)
    // rho is a part of the public key: the matrix of it is public
    mut e = mldsa_expand_a(w, public(h))
    for i in 0..5 {
        mut e = mldsa_small(mldsa_poly(w, 30 + i), h + 32, i)
    }
    for i in 0..6 {
        mut e = mldsa_small(mldsa_poly(w, 35 + i), h + 32, 5 + i)
    }
    // pk = rho, t1; sk = rho, K, tr, s1, s2, t0.  The public key is
    // public.
    mut e = buf8(public(pk.ptr), h, 32)
    mut e = buf8(sk.ptr, h, 32)
    mut e = buf8(sk.ptr + 32, h + 96, 32)
    for i in 0..5 {
        let s: [i64] = mldsa_poly(w, 82)
        mut e = mldsa_copy(s, mldsa_poly(w, 30 + i))
        mut e = mldsa_unflip(s, 4)
        mut e = mldsa_put(sk.ptr + 128 + 128 * i, s, 4)
        mut e = mldsa_ntt(mldsa_poly(w, 30 + i), z)
    }
    for i in 0..6 {
        let s: [i64] = mldsa_poly(w, 82)
        mut e = mldsa_copy(s, mldsa_poly(w, 35 + i))
        mut e = mldsa_unflip(s, 4)
        mut e = mldsa_put(sk.ptr + 768 + 128 * i, s, 4)
    }
    for i in 0..6 {
        let t: [i64] = mldsa_poly(w, 87)
        mut e = mldsa_row(w, i, 30, t)
        mut e = mldsa_addk(t, t, mldsa_poly(w, 35 + i), 1)
        // Power2Round: t1 = (t + 2^12 - 1) >> 13, t0 = t - t1 2^13
        let t1: [i64] = mldsa_poly(w, 88)
        let t0: [i64] = mldsa_poly(w, 89)
        for k in 0..256 {
            mut t1[k] = (t[k] + 4095) >> 13
            mut t0[k] = 4096 - (t[k] - (t1[k] << 13))
        }
        mut e = mldsa_put(public(pk.ptr + 32 + 320 * i), t1, 10)
        mut e = mldsa_put(sk.ptr + 1536 + 416 * i, t0, 13)
    }
    // tr = H(pk, 64)
    mut e = mldsa_h(public(pk.ptr), 1952, sk.ptr + 64, 64)
    mut e = buf8wipe(w, 100 * 2048)
    mut e = __release(w, 100 * 2048)
    mut e = buf8wipe(h, 136)
    mut r = 0
}

// n bytes from s to d, and n zero bytes at d.
fn buf8(d: i64, s: i64, n: i64) (r: i64) {
    for i in 0..n {
        __byte_store(d, i, __byte_load(s, i))
    }
    mut r = 0
}

fn buf8wipe(d: i64, n: i64) (r: i64) {
    for i in 0..n / 8 {
        __mem_store(d + i * 8, 0)
    }
    for i in (n / 8) * 8..n {
        __byte_store(d, i, 0)
    }
    mut r = 0
}

// mu = H(tr || M', 64) with M' = 0 || |ctx| || ctx || msg; tr at t (64
// bytes), mu to out.
fn mldsa_mu(t: i64, msg: [u8], ctx: [u8], out: i64) (r: i64) {
    let n: i64 = 64 + 2 + ctx.len + msg.len
    let m: i64 = __malloc(n)
    mut r = buf8(m, t, 64)
    __byte_store(m, 64, 0)
    __byte_store(m, 65, ctx.len)
    mut r = buf8(m + 66, ctx.ptr, ctx.len)
    mut r = buf8(m + 66 + ctx.len, msg.ptr, msg.len)
    mut r = mldsa_h(m, n, out, 64)
    mut r = __release(m, n)
}

// The signature (3309 bytes) of msg with the context ctx (at most 255
// bytes) and the 32 bytes rnd: 0, or -1 when a slice is too short.
fn mldsa_sign(sig: [u8], sk: [u8], msg: [u8], ctx: [u8], rnd: [u8]) (r: i64) secret sk, rnd {
    mut r = -1
    if sig.len < 3309 || sk.len != 4032 || ctx.len > 255 || rnd.len != 32 { return }
    let e: i64 = mldsa_setup()
    let z: [i64] = view([i64], g_mldsa_z, 256)
    let w: i64 = __malloc(100 * 2048)
    let mu: i64 = __alloca(64)
    let rho2: i64 = __alloca(64)
    let k: i64 = __alloca(136)
    let w1: i64 = __alloca(64 + 768)
    let skp: i64 = sk.ptr
    // rho, the first 32 bytes of sk, is a part of the public key
    mut e = mldsa_expand_a(w, public(skp))
    for i in 0..5 {
        let s: [i64] = mldsa_poly(w, 30 + i)
        mut e = mldsa_get(skp + 128 + 128 * i, s, 4)
        mut e = mldsa_flip(s, 4)
        mut e = mldsa_ntt(s, z)
    }
    for i in 0..6 {
        let s: [i64] = mldsa_poly(w, 35 + i)
        mut e = mldsa_get(skp + 768 + 128 * i, s, 4)
        mut e = mldsa_flip(s, 4)
        mut e = mldsa_ntt(s, z)
        let t: [i64] = mldsa_poly(w, 41 + i)
        mut e = mldsa_get(skp + 1536 + 416 * i, t, 13)
        mut e = mldsa_flip(t, 4096)
        mut e = mldsa_ntt(t, z)
    }
    mut e = mldsa_mu(skp + 64, msg, ctx, mu)
    // rho'' = H(K || rnd || mu, 64)
    mut e = buf8(k, skp + 32, 32)
    mut e = buf8(k + 32, rnd.ptr, 32)
    mut e = buf8(k + 64, mu, 64)
    mut e = mldsa_h(k, 128, rho2, 64)
    let kappa: i64 = 0
    let done: i64 = 0
    let c: [i64] = mldsa_poly(w, 75)
    // made once: __alloca in the loops would take new memory of the stack
    // for every try
    let seed: i64 = __alloca(72)
    let bytes: i64 = __alloca(640)
    while done == 0 && kappa < 5 * 1000 {
        // y, and w = A y
        for j in 0..5 {
            let y: [i64] = mldsa_poly(w, 47 + j)
            mut e = buf8(seed, rho2, 64)
            __byte_store(seed, 64, (kappa + j) & 255)
            __byte_store(seed, 65, (kappa + j) >> 8)
            mut e = mldsa_h(seed, 66, bytes, 640)
            mut e = mldsa_get(bytes, y, 20)
            mut e = mldsa_flip(y, 524288)
            mut e = mldsa_copy(mldsa_poly(w, 82 + j), y)
            mut e = mldsa_ntt(mldsa_poly(w, 82 + j), z)
        }
        for i in 0..6 {
            let wi: [i64] = mldsa_poly(w, 52 + i)
            mut e = mldsa_row(w, i, 82, wi)
            let hb: [i64] = mldsa_poly(w, 87)
            for t in 0..256 {
                mut hb[t] = mldsa_high(wi[t])
            }
            mut e = mldsa_put(w1 + 64 + 128 * i, hb, 4)
        }
        // the challenge
        mut e = buf8(w1, mu, 64)
        // the challenge is a part of the signature
        let ct: i64 = sig.ptr
        mut e = mldsa_h(w1, 64 + 768, public(ct), 48)
        // so is the polynomial c of it, which a verifier makes again
        mut e = mldsa_ball(public(c), public(ct))
        mut e = mldsa_ntt(c, z)
        // z = y + c s1, r0 = LowBits(w - c s2)
        let ok: i64 = 1
        for j in 0..5 {
            let zj: [i64] = mldsa_poly(w, 58 + j)
            mut e = mldsa_mul(zj, c, mldsa_poly(w, 30 + j), 0)
            mut e = mldsa_back(zj, z)
            mut e = mldsa_addk(zj, zj, mldsa_poly(w, 47 + j), 1)
            // whether a try is refused may be known (FIPS 204, 3.6.3)
            if public(mldsa_norm(zj) >= 524288 - 196) { mut ok = 0 }
        }
        for i in 0..6 {
            let cs2: [i64] = mldsa_poly(w, 63 + i)
            mut e = mldsa_mul(cs2, c, mldsa_poly(w, 35 + i), 0)
            mut e = mldsa_back(cs2, z)
            mut e = mldsa_addk(cs2, mldsa_poly(w, 52 + i), cs2, -1)
            let low: i64 = 0
            for t in 0..256 {
                let v: i64 = mldsa_low(cs2[t])
                let m: i64 = v >> 63
                mut v = (v ^ m) - m
                mut low = low | (((261888 - 196 - 1 - v) >> 63) & 1)
            }
            if public(low == 1) { mut ok = 0 }
            let ct0: [i64] = mldsa_poly(w, 69 + i)
            mut e = mldsa_mul(ct0, c, mldsa_poly(w, 41 + i), 0)
            mut e = mldsa_back(ct0, z)
            if public(mldsa_norm(ct0) >= 261888) { mut ok = 0 }
        }
        // the hints only in a try that passed the other checks (FIPS 204,
        // Algorithm 7): a try that is thrown away makes none, and branches
        // on none
        let hints: i64 = 0
        if ok == 1 {
            for i in 0..6 {
                // HighBits(w - c s2 + c t0) != HighBits(w - c s2)
                let cs2: [i64] = mldsa_poly(w, 63 + i)
                let h: [i64] = mldsa_poly(w, 76 + i)
                let sum: [i64] = mldsa_poly(w, 87)
                mut e = mldsa_addk(sum, cs2, mldsa_poly(w, 69 + i), 1)
                for t in 0..256 {
                    mut h[t] = 0
                    // the hints are a part of the signature
                    if public(mldsa_high(sum[t]) != mldsa_high(cs2[t])) {
                        mut h[t] = 1
                        mut hints = hints + 1
                    }
                }
            }
        }
        if hints > 55 { mut ok = 0 }
        if ok == 1 { mut done = 1 } else { mut kappa = kappa + 5 }
    }
    if done == 1 {
        // c~ is in place; z, then the hints
        for j in 0..5 {
            let zj: [i64] = mldsa_poly(w, 58 + j)
            mut e = mldsa_unflip(zj, 524288)
            // z is a part of the signature
            mut e = mldsa_put(public(sig.ptr + 48 + 640 * j), zj, 20)
        }
        let y: i64 = sig.ptr + 48 + 3200
        for i in 0..61 {
            __byte_store(y, i, 0)
        }
        let index: i64 = 0
        for i in 0..6 {
            let h: [i64] = mldsa_poly(w, 76 + i)
            for t in 0..256 {
                // the places of the hints are a part of the signature
                if public(h[t] == 1) {
                    __byte_store(y, index, t)
                    mut index = index + 1
                }
            }
            __byte_store(y, 55 + i, index)
        }
        mut r = 0
    }
    mut e = buf8wipe(w, 100 * 2048)
    mut e = __release(w, 100 * 2048)
    mut e = buf8wipe(rho2, 64)
    mut e = buf8wipe(k, 136)
    // rho'' with the counter, and the bytes of the last mask y: with the
    // signature either gives the secret vector
    mut e = buf8wipe(seed, 72)
    mut e = buf8wipe(bytes, 640)
}

// 1 when sig (3309 bytes) is a signature of msg with the context ctx by
// the public key pk (1952 bytes), else 0.
fn mldsa_verify(pk: [u8], msg: [u8], ctx: [u8], sig: [u8]) (r: i64) {
    mut r = 0
    if pk.len != 1952 || sig.len != 3309 || ctx.len > 255 { return }
    let e: i64 = mldsa_setup()
    let z: [i64] = view([i64], g_mldsa_z, 256)
    let w: i64 = __malloc(100 * 2048)
    let ok: i64 = 1
    // the hints: indexes that rise in each polynomial, counts that do not
    // fall, zeros behind the last
    let y: i64 = sig.ptr + 48 + 3200
    let index: i64 = 0
    for i in 0..6 {
        let h: [i64] = mldsa_poly(w, 76 + i)
        for t in 0..256 {
            mut h[t] = 0
        }
        let end: i64 = __byte_load(y, 55 + i)
        if end < index || end > 55 { mut ok = 0 }
        let first: i64 = index
        while ok == 1 && index < end {
            if index > first && __byte_load(y, index - 1) >= __byte_load(y, index) { mut ok = 0 }
            mut h[__byte_load(y, index)] = 1
            mut index = index + 1
        }
    }
    if ok == 1 {
        for i in index..55 {
            if __byte_load(y, i) != 0 { mut ok = 0 }
        }
    }
    // z, below gamma1 - beta
    for j in 0..5 {
        let zj: [i64] = mldsa_poly(w, 58 + j)
        mut e = mldsa_get(sig.ptr + 48 + 640 * j, zj, 20)
        mut e = mldsa_flip(zj, 524288)
        if mldsa_norm(zj) >= 524288 - 196 { mut ok = 0 }
        mut e = mldsa_ntt(zj, z)
    }
    if ok == 1 {
        let mu: i64 = __alloca(64)
        let tr: i64 = __alloca(64)
        let w1: i64 = __alloca(64 + 768)
        let ct: i64 = __alloca(48)
        mut e = mldsa_expand_a(w, pk.ptr)
        mut e = mldsa_h(pk.ptr, 1952, tr, 64)
        mut e = mldsa_mu(tr, msg, ctx, mu)
        let c: [i64] = mldsa_poly(w, 75)
        mut e = mldsa_ball(c, sig.ptr)
        mut e = mldsa_ntt(c, z)
        for i in 0..6 {
            // w' = A z - c t1 2^13
            let t1: [i64] = mldsa_poly(w, 87)
            mut e = mldsa_get(pk.ptr + 32 + 320 * i, t1, 10)
            for t in 0..256 {
                mut t1[t] = t1[t] << 13
            }
            mut e = mldsa_ntt(t1, z)
            let acc: [i64] = mldsa_poly(w, 52 + i)
            mut e = mldsa_mul(acc, mldsa_poly(w, 5 * i), mldsa_poly(w, 58), 0)
            for j in 1..5 {
                mut e = mldsa_mul(acc, mldsa_poly(w, 5 * i + j), mldsa_poly(w, 58 + j), 1)
            }
            let ctt: [i64] = mldsa_poly(w, 88)
            mut e = mldsa_mul(ctt, c, t1, 0)
            mut e = mldsa_addk(acc, acc, ctt, -1)
            mut e = mldsa_back(acc, z)
            // UseHint
            let h: [i64] = mldsa_poly(w, 76 + i)
            let hb: [i64] = mldsa_poly(w, 89)
            for t in 0..256 {
                let a1: i64 = mldsa_high(acc[t])
                if h[t] == 1 {
                    if mldsa_low(acc[t]) > 0 {
                        mut a1 = (a1 + 1) & 15
                    } else {
                        mut a1 = (a1 - 1) & 15
                    }
                }
                mut hb[t] = a1
            }
            mut e = mldsa_put(w1 + 64 + 128 * i, hb, 4)
        }
        mut e = buf8(w1, mu, 64)
        mut e = mldsa_h(w1, 64 + 768, ct, 48)
        let d: i64 = 0
        for i in 0..48 {
            mut d = d | (__byte_load(ct, i) ^ __byte_load(sig.ptr, i))
        }
        if d == 0 { mut r = 1 }
    }
    mut e = __release(w, 100 * 2048)
}
