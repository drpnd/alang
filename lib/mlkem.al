// lib/mlkem.al: ML-KEM-768 (FIPS 203), a key exchange that a quantum
// computer does not break either, as far as is known.
//
// One side makes a pair of keys and sends the public one; the other side
// makes a secret of 32 bytes and wraps it for this key; the first one
// unwraps it.
//
//   let e: i64 = mlkem_keys(seed, ek, dk)       // 64 random bytes; 1184
//                                               // and 2400 bytes
//   let ok: i64 = mlkem_wrap(ek, m, text, key)  // 32 random bytes; 1088
//                                               // and 32 bytes
//   let e: i64 = mlkem_unwrap(dk, text, key)
//
// A text that was changed unwraps to another key, not to an error.  The
// time that these functions take does not depend on the secrets.
//
// The names are those of the standard: ek is the public key, dk the
// secret one.  A polynomial is 256 words from 0 to 3328.
//
// Import it as import "lib/mlkem.al" (it imports lib/sha3.al).

import "lib/sha3.al"

let g_mlkem_z: i64 = 0      // 128 powers of 17 for the transform, and 128
                            // for the products

fn mlkem_setup() (r: i64) {
    mut r = sha3_setup()
    if g_mlkem_z == 0 {
        let z: [i64] = view([i64], __malloc(256 * 8), 256)
        for i in 0..128 {
            // the 7 bits of i in the other order
            let k: i64 = 0
            for j in 0..7 {
                mut k = k | (((i >> j) & 1) << (6 - j))
            }
            let a: i64 = 1
            for j in 0..k {
                mut a = a * 17 % 3329
            }
            mut z[i] = a
            mut z[128 + i] = a * a % 3329 * 17 % 3329
        }
        mut g_mlkem_z = z.ptr
    }
}

// === Polynomials ===
//
// A remainder of 3329 without a division, whose time may depend on the
// number: for 0 <= x < 23419515, x - (x * 5039 >> 24) * 3329 is from 0 to
// below 2 * 3329, and then 3329 goes off once more where that is not
// below 0.  (The largest x is in mlkem_back, (3328 + 3329) * 3289 =
// 21894873, which is above 2^24; the first x for which the remainder is
// 2 * 3329 or more is 23419515.)

// The transform (NTT) of p.
kernel fn mlkem_ntt(p: [i64], z: [i64]) (r: i64)
    requires p.len == 256 && z.len == 256
{
    let len: i64 = 128
    let k: i64 = 1
    while len >= 2 {
        let start: i64 = 0
        while start < 256 {
            let zeta: i64 = z[k]
            let j: i64 = start
            let end: i64 = start + len
            while j < end {
                let t: i64 = p[j + len] * zeta
                mut t = t - ((t * 5039) >> 24) * 3329
                mut t = t - 3329
                mut t = t + ((t >> 63) & 3329)
                let a: i64 = p[j]
                let d: i64 = a - t
                mut p[j + len] = d + ((d >> 63) & 3329)
                mut a = a + t - 3329
                mut p[j] = a + ((a >> 63) & 3329)
                mut j = j + 1
            }
            mut k = k + 1
            mut start = end + len
        }
        mut len = len >> 1
    }
    mut r = 0
}

// And back, with the factor 1 / 128.
kernel fn mlkem_back(p: [i64], z: [i64]) (r: i64)
    requires p.len == 256 && z.len == 256
{
    let len: i64 = 2
    let k: i64 = 127
    while len <= 128 {
        let start: i64 = 0
        while start < 256 {
            let zeta: i64 = z[k]
            let j: i64 = start
            let end: i64 = start + len
            while j < end {
                let a: i64 = p[j]
                let b: i64 = p[j + len]
                let t: i64 = (b - a + 3329) * zeta
                mut t = t - ((t * 5039) >> 24) * 3329
                mut t = t - 3329
                mut p[j + len] = t + ((t >> 63) & 3329)
                mut a = a + b - 3329
                mut p[j] = a + ((a >> 63) & 3329)
                mut j = j + 1
            }
            mut k = k - 1
            mut start = end + len
        }
        mut len = len << 1
    }
    let i: i64 = 0
    while i < 256 {
        let t: i64 = p[i] * 3303
        mut t = t - ((t * 5039) >> 24) * 3329
        mut t = t - 3329
        mut p[i] = t + ((t >> 63) & 3329)
        mut i = i + 1
    }
    mut r = 0
}

// r = r + a * b, all of them transformed.
kernel fn mlkem_mul_add(o: [i64], a: [i64], b: [i64], z: [i64]) (r: i64)
    requires o.len == 256 && a.len == 256 && b.len == 256 && z.len == 256
{
    let i: i64 = 0
    while i < 128 {
        let a0: i64 = a[2 * i]
        let a1: i64 = a[2 * i + 1]
        let b0: i64 = b[2 * i]
        let b1: i64 = b[2 * i + 1]
        let t: i64 = a1 * b1
        mut t = t - ((t * 5039) >> 24) * 3329
        mut t = t - 3329
        mut t = t + ((t >> 63) & 3329)
        // below 3329 * 3329 + 3328 < 2^24, and so are the two halves of c1
        mut t = t * z[128 + i]
        mut t = t - ((t * 5039) >> 24) * 3329
        let u: i64 = a0 * b0
        mut u = u - ((u * 5039) >> 24) * 3329
        mut t = t + u + o[2 * i]
        mut t = t - ((t * 5039) >> 24) * 3329
        mut t = t - 3329
        mut o[2 * i] = t + ((t >> 63) & 3329)
        mut t = a0 * b1
        mut t = t - ((t * 5039) >> 24) * 3329
        mut u = a1 * b0
        mut u = u - ((u * 5039) >> 24) * 3329
        mut t = t + u + o[2 * i + 1]
        mut t = t - ((t * 5039) >> 24) * 3329
        mut t = t - 3329
        mut o[2 * i + 1] = t + ((t >> 63) & 3329)
        mut i = i + 1
    }
    mut r = 0
}

// o = o + a, or o = a - o with back 1.
kernel fn mlkem_add(o: [i64], a: [i64], back: i64) (r: i64) {
    let i: i64 = 0
    while i < 256 {
        let t: i64 = 0
        if back == 1 {
            mut t = a[i] - o[i]
        } else {
            mut t = o[i] + a[i] - 3329
        }
        mut o[i] = t + ((t >> 63) & 3329)
        mut i = i + 1
    }
    mut r = 0
}

// 256 numbers of bits bits from the words of p into bytes.
kernel fn mlkem_pack(p: [i64], bits: i64, o: [u8]) (r: i64) {
    let i: i64 = 0
    let n: i64 = 0
    let have: i64 = 0
    let v: i64 = 0
    while i < 256 {
        mut v = v | (p[i] << have)
        mut have = have + bits
        while have >= 8 {
            mut o[n] = v & 255
            mut n = n + 1
            mut v = v >> 8
            mut have = have - 8
        }
        mut i = i + 1
    }
    mut r = n
}

kernel fn mlkem_unpack(p: [i64], bits: i64, s: [u8]) (r: i64) {
    let i: i64 = 0
    let n: i64 = 0
    let have: i64 = 0
    let v: i64 = 0
    while i < 256 {
        while have < bits {
            mut v = v | (s[n] << have)
            mut n = n + 1
            mut have = have + 8
        }
        mut p[i] = v & ((1 << bits) - 1)
        mut v = v >> bits
        mut have = have - bits
        mut i = i + 1
    }
    mut r = n
}

// Every number of p with bits bits only, rounded: 2^bits / 3329 times it.
// A division by 3329 is a product with 2^40 / 3329.
kernel fn mlkem_round(p: [i64], bits: i64) (r: i64) {
    let i: i64 = 0
    while i < 256 {
        mut p[i] = ((((p[i] << bits) + 1664) * 330282857) >> 40) & ((1 << bits) - 1)
        mut i = i + 1
    }
    mut r = 0
}

// And back.
kernel fn mlkem_wide(p: [i64], bits: i64) (r: i64) {
    let i: i64 = 0
    while i < 256 {
        mut p[i] = (p[i] * 3329 + (1 << (bits - 1))) >> bits
        mut i = i + 1
    }
    mut r = 0
}

// === Random polynomials ===

// The element in row i and column j of the public matrix of the seed rho
// (32 bytes at address rho), transformed.
fn mlkem_matrix(p: [i64], rho: i64, i: i64, j: i64) (r: i64) {
    let m: i64 = __alloca(408)
    let s: [i64] = view([i64], m, 25)
    let b: [u8] = view([u8], m + 200, 168)
    let head: [u8] = view([u8], m + 368, 34)
    let n: i64 = 0
    let k: i64 = 0
    while k < 32 {
        mut head[k] = __byte_load(rho, k)
        mut k = k + 1
    }
    mut head[32] = j
    mut head[33] = i
    mut r = sha3_absorb(s, head, 168, 31)
    while n < 256 {
        mut r = sha3_squeeze(s, b)
        mut k = 0
        while k < 168 && n < 256 {
            let d1: i64 = b[k] | ((b[k + 1] & 15) << 8)
            let d2: i64 = (b[k + 1] >> 4) | (b[k + 2] << 4)
            if d1 < 3329 {
                mut p[n] = d1
                mut n = n + 1
            }
            if d2 < 3329 && n < 256 {
                mut p[n] = d2
                mut n = n + 1
            }
            mut k = k + 3
        }
    }
    mut r = 0
}

// Small numbers from -2 to 2 from the 32 secret bytes at address seed and
// the number n.
fn mlkem_small(p: [i64], seed: i64, n: i64) (r: i64) {
    let m: i64 = __alloca(168)
    let b: [u8] = view([u8], m, 128)
    let head: [u8] = view([u8], m + 128, 33)
    let k: i64 = 0
    while k < 32 {
        mut head[k] = __byte_load(seed, k)
        mut k = k + 1
    }
    mut head[32] = n
    mut r = shake256(head, b)
    mut k = 0
    while k < 256 {
        let v: i64 = b[k / 2] >> ((k & 1) * 4)
        let t: i64 = (v & 1) + ((v >> 1) & 1) - ((v >> 2) & 1) - ((v >> 3) & 1)
        mut p[k] = t + ((t >> 63) & 3329)
        mut k = k + 1
    }
    mut k = 0
    while k < 21 {
        __mem_store(m + k * 8, 0)
        mut k = k + 1
    }
    mut r = 0
}

// === Keys ===

// Polynomial i of the working memory.
fn mlkem_poly(mem: i64, i: i64) (r: [i64]) {
    mut r = view([i64], mem + i * 2048, 256)
}

fn mlkem_clear(p: [i64]) (r: i64) {
    let i: i64 = 0
    while i < p.len {
        mut p[i] = 0
        mut i = i + 1
    }
    mut r = 0
}

fn mlkem_keys(seed: [u8], ek: [u8], dk: [u8]) (r: i64) secret seed {
    // polynomials: 0 to 2 s, 3 to 5 e, then the sum, 6 one of the matrix
    let mem: i64 = __malloc(7 * 2048)
    let g: [u8] = view([u8], __alloca(104), 64)
    let head: [u8] = view([u8], g.ptr + 64, 33)
    let i: i64 = 0
    let j: i64 = 0
    mut r = mlkem_setup()
    let z: [i64] = view([i64], g_mlkem_z, 256)
    while i < 32 {
        mut head[i] = seed[i]
        mut i = i + 1
    }
    mut head[32] = 3
    mut r = sha3_512(head, g)
    mut i = 0
    while i < 6 {
        mut r = mlkem_small(mlkem_poly(mem, i), g.ptr + 32, i)
        mut r = mlkem_ntt(mlkem_poly(mem, i), z)
        mut i = i + 1
    }
    mut i = 0
    while i < 3 {
        mut j = 0
        while j < 3 {
            // rho, the first half of g, is public; sigma is not
            mut r = mlkem_matrix(mlkem_poly(mem, 6), public(g.ptr), i, j)
            mut r = mlkem_mul_add(mlkem_poly(mem, 3 + i), mlkem_poly(mem, 6), mlkem_poly(mem, j), z)
            mut j = j + 1
        }
        // the public key
        mut r = mlkem_pack(mlkem_poly(mem, 3 + i), 12, public(ek[i * 384..i * 384 + 384]))
        mut r = mlkem_pack(mlkem_poly(mem, i), 12, dk[i * 384..i * 384 + 384])
        mut i = i + 1
    }
    mut i = 0
    while i < 32 {
        mut ek[1152 + i] = public(g[i])
        mut i = i + 1
    }
    // the secret key has the public one in it, its digest, and z
    mut i = 0
    while i < 1184 {
        mut dk[1152 + i] = ek[i]
        mut i = i + 1
    }
    mut r = sha3_256(ek[..1184], dk[2336..2368])
    mut i = 0
    while i < 32 {
        mut dk[2368 + i] = seed[32 + i]
        mut i = i + 1
    }
    mut i = 0
    while i < 13 {
        __mem_store(g.ptr + i * 8, 0)
        mut i = i + 1
    }
    mut r = mlkem_clear(view([i64], mem, 7 * 256))
    mut r = __release(mem, 7 * 2048)
    mut r = 1
}

// The message m (32 bytes) for the public key ek with the randomness
// coins (32 bytes at an address) into the 1088 bytes of text.
fn mlkem_encrypt(ek: [u8], m: [u8], coins: i64, text: [u8]) (r: i64) {
    // polynomials: 0 to 2 y, 3 the sum, 4 one of the matrix, 5 an error
    let mem: i64 = __malloc(6 * 2048)
    let z: [i64] = view([i64], g_mlkem_z, 256)
    let sum: [i64] = mlkem_poly(mem, 3)
    let a: [i64] = mlkem_poly(mem, 4)
    let e: [i64] = mlkem_poly(mem, 5)
    let i: i64 = 0
    let j: i64 = 0
    while i < 3 {
        mut r = mlkem_small(mlkem_poly(mem, i), coins, i)
        mut r = mlkem_ntt(mlkem_poly(mem, i), z)
        mut i = i + 1
    }
    mut i = 0
    while i < 4 {
        // rows 0 to 2: the matrix, the other way round; 3: the key
        mut r = mlkem_clear(sum)
        mut j = 0
        while j < 3 {
            if i < 3 {
                // the public key is public, also as a part of the secret one
                mut r = mlkem_matrix(a, public(ek.ptr + 1152), j, i)
            } else {
                mut r = mlkem_unpack(a, 12, ek[j * 384..j * 384 + 384])
            }
            mut r = mlkem_mul_add(sum, a, mlkem_poly(mem, j), z)
            mut j = j + 1
        }
        mut r = mlkem_back(sum, z)
        mut r = mlkem_small(e, coins, 3 + i)
        mut r = mlkem_add(sum, e, 0)
        if i < 3 {
            mut r = mlkem_round(sum, 10)
            // the encrypted text is sent
            mut r = mlkem_pack(sum, 10, public(text[i * 320..i * 320 + 320]))
        } else {
            mut r = mlkem_unpack(e, 1, m)
            mut r = mlkem_wide(e, 1)
            mut r = mlkem_add(sum, e, 0)
            mut r = mlkem_round(sum, 4)
            mut r = mlkem_pack(sum, 4, public(text[960..1088]))
        }
        mut i = i + 1
    }
    mut r = mlkem_clear(view([i64], mem, 6 * 256))
    mut r = __release(mem, 6 * 2048)
}

// 1, or 0 when ek is no public key.
fn mlkem_wrap(ek: [u8], m: [u8], text: [u8], key: [u8]) (r: i64) secret m {
    let p: [i64] = view([i64], __malloc(2048), 256)
    let g: i64 = __alloca(128)
    let i: i64 = 0
    let k: i64 = 0
    let e: i64 = mlkem_setup()
    mut r = 1
    // every number of it must be below 3329
    while i < 3 {
        mut e = mlkem_unpack(p, 12, ek[i * 384..i * 384 + 384])
        mut k = 0
        while k < 256 {
            if p[k] >= 3329 {
                mut r = 0
            }
            mut k = k + 1
        }
        mut i = i + 1
    }
    mut e = __release(p.ptr, 2048)
    if r == 1 {
        mut i = 0
        while i < 32 {
            __byte_store(g, i, m[i])
            mut i = i + 1
        }
        mut e = sha3_256(ek[..1184], view([u8], g + 32, 32))
        mut e = sha3_512(view([u8], g, 64), view([u8], g + 64, 64))
        mut e = mlkem_encrypt(ek, m, g + 96, text)
        mut i = 0
        while i < 32 {
            mut key[i] = __byte_load(g + 64, i)
            mut i = i + 1
        }
        mut i = 0
        while i < 16 {
            __mem_store(g + i * 8, 0)
            mut i = i + 1
        }
    }
}

fn mlkem_unwrap(dk: [u8], text: [u8], key: [u8]) (r: i64) secret dk {
    // polynomials: 0 the sum, 1 and 2 pieces; then 1088 bytes for the
    // text once more, and 1120 for z and the text
    let mem: i64 = __malloc(3 * 2048 + 1088 + 1120)
    let g: i64 = __alloca(160)
    let z: [i64] = view([i64], g_mlkem_z, 256)
    let sum: [i64] = mlkem_poly(mem, 0)
    let a: [i64] = mlkem_poly(mem, 1)
    let b: [i64] = mlkem_poly(mem, 2)
    let again: [u8] = view([u8], mem + 3 * 2048, 1088)
    let all: [u8] = view([u8], mem + 3 * 2048 + 1088, 1120)
    let m: [u8] = view([u8], g, 32)
    let i: i64 = 0
    let diff: i64 = 0
    mut r = mlkem_setup()
    mut z = view([i64], g_mlkem_z, 256)
    mut r = mlkem_clear(sum)
    while i < 3 {
        mut r = mlkem_unpack(a, 10, text[i * 320..i * 320 + 320])
        mut r = mlkem_wide(a, 10)
        mut r = mlkem_ntt(a, z)
        mut r = mlkem_unpack(b, 12, dk[i * 384..i * 384 + 384])
        mut r = mlkem_mul_add(sum, a, b, z)
        mut i = i + 1
    }
    mut r = mlkem_back(sum, z)
    mut r = mlkem_unpack(a, 4, text[960..1088])
    mut r = mlkem_wide(a, 4)
    mut r = mlkem_add(sum, a, 1)
    mut r = mlkem_round(sum, 1)
    mut r = mlkem_pack(sum, 1, m)
    // the text that this message gives must be the one that came
    mut i = 0
    while i < 32 {
        __byte_store(g + 32, i, dk[2336 + i])
        mut i = i + 1
    }
    mut r = sha3_512(view([u8], g, 64), view([u8], g + 64, 64))
    mut r = mlkem_encrypt(dk[1152..2336], m, g + 96, again)
    mut i = 0
    while i < 1088 {
        mut diff = diff | (again[i] ^ text[i])
        mut all[32 + i] = text[i]
        mut i = i + 1
    }
    mut i = 0
    while i < 32 {
        mut all[i] = dk[2368 + i]
        mut i = i + 1
    }
    // else the key is one that nobody else can know
    mut r = shake256(all, view([u8], g + 128, 32))
    let mask: i64 = (0 - diff) >> 63
    mut i = 0
    while i < 32 {
        let x: i64 = __byte_load(g + 64, i)
        mut key[i] = x ^ ((x ^ __byte_load(g + 128, i)) & mask)
        mut i = i + 1
    }
    mut i = 0
    while i < 20 {
        __mem_store(g + i * 8, 0)
        mut i = i + 1
    }
    mut r = mlkem_clear(view([i64], mem, 3 * 256 + 276))
    mut r = __release(mem, 3 * 2048 + 1088 + 1120)
}
