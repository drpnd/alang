// lib/secure.al: an encrypted connection between two programs that share
// a secret.
//
// The handshake is Noise_NNpsk0+hfs_25519+MLKEM768_ChaChaPoly_SHA256, that
// is NNpsk0 of the Noise Protocol Framework (revision 34) with the
// modifier hfs of the draft for hybrid forward secrecy: for this
// connection alone, each side makes a key pair of X25519 (RFC 7748), and the side
// that connects one of ML-KEM-768 (FIPS 203), with which the other side
// wraps a secret.  Each proves with its first bytes that it knows the
// shared secret.  Then both send records that are encrypted and
// authenticated with ChaCha20-Poly1305 (RFC 8439).
//
// Who listens learns how much is sent and when; who does not know the
// shared secret can neither read nor change anything, nor take the place
// of one side.  What was recorded stays secret when the shared secret
// becomes known later, as long as one of the two key exchanges holds:
// X25519, which a large quantum computer would break, or ML-KEM, which is
// young.
//
// The shared secret must be one that nobody can guess, such as 32 random
// bytes: a word that somebody has thought up can be found by trying words
// on a recorded first message.
//
// On the wire: the side that connects sends the 8 bytes "dfvm-n1\n" (or
// "dfvm-n2\n", secure_new2, which the digest takes in, so that the two
// kinds never meet) and the first message of the handshake (1248 bytes: its key of X25519, its
// key of ML-KEM with 16 bytes that authenticate it, and 16 more), the
// other side answers with the second (1152 bytes: its key, the wrapped
// secret and 16, and 16).  A record is its length in 2 bytes, the
// higher first, and as many bytes: the encrypted text, at most 65519
// bytes, and 16 bytes that authenticate it.  A record without text says
// only that the other side is still there.
//
//   let s: i64 = secure_new(1, secret, hello)       // 1: this side connects
//   ... when the socket is ready to read:
//   let n: i64 = secure_recv(s, fd, b)              // appends to buffer b
//   ... and to send:
//   let n: i64 = secure_send(s, fd, p, len)         // how much it took
//   while secure_left(s) > 0 { ... secure_push(s, fd) ... }
//   secure_hash(s)                                  // 32 bytes, once ready
//
// The compiler checks that the time all this takes does not depend on the
// keys (secret, and public where the protocol lets a value be known:
// SYNTAX.md, "Secrets and time").
//
// Nothing here waits: the sockets are without blocking (lib/net.al).  The
// kernel functions below run on the web too (as WebAssembly), so x25519,
// secure_seal, secure_open and the other pieces work in a page; only the
// connections need sockets.
//
// Import it as import "lib/secure.al" (it imports lib/buf.al, lib/net.al,
// lib/mlkem.al, lib/sha3.al and lib/sha256.al).

import "lib/buf.al"
import "lib/net.al"
import "lib/mlkem.al"
import "lib/sha256.al"

// === X25519 ===
//
// A number modulo 2^255 - 19 is 10 words, the digits for 2^0, 2^26, 2^51,
// 2^77, 2^102, 2^128, 2^153, 2^179, 2^204 and 2^230: 26 and 25 bits in
// turn, with a sign.  The time that a function takes does not depend on
// the numbers.

// The digits t, which may have up to 62 bits, with carries, into h.
kernel fn x25519_carry(h: [i64], t: [i64]) (r: i64) {
    let i: i64 = 0
    let c: i64 = 0
    while i < 10 {
        // 26 bits at even places, 25 at odd ones
        let bits: i64 = 26 - (i & 1)
        let v: i64 = t[i] + c
        mut c = (v + (1 << (bits - 1))) >> bits
        mut h[i] = v - (c << bits)
        mut i = i + 1
    }
    // 2^255 is 19
    let a: i64 = h[0] + c * 19
    mut c = (a + 33554432) >> 26
    mut h[0] = a - (c << 26)
    mut h[1] = h[1] + c
    mut r = 0
}

// h = f * g; t has room for 10 digits.
kernel fn x25519_mul_digits(t: [i64], f: [i64], g: [i64]) (r: i64) {
    let i: i64 = 0
    while i < 10 {
        mut t[i] = 0
        mut i = i + 1
    }
    mut i = 0
    while i < 10 {
        let a: i64 = f[i]
        let twice: i64 = a << (i & 1)
        let j: i64 = 0
        while j < 10 {
            let k: i64 = i + j
            let p: i64 = g[j]
            // two odd places: 25.5 + 25.5 bits are written as 26 + 26
            if (j & 1) == 1 {
                mut p = p * twice
            } else {
                mut p = p * a
            }
            if k >= 10 {
                mut k = k - 10
                mut p = p * 19
            }
            mut t[k] = t[k] + p
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

fn x25519_mul(h: [i64], f: [i64], g: [i64], t: [i64]) (r: i64) {
    mut r = x25519_mul_digits(t, f, g)
    mut r = x25519_carry(h, t)
}

// h = f + g * k
kernel fn x25519_add(h: [i64], f: [i64], g: [i64], k: i64) (r: i64) {
    let i: i64 = 0
    while i < 10 {
        mut h[i] = f[i] + g[i] * k
        mut i = i + 1
    }
    mut r = 0
}

// Change f and g for each other when bit is 1.
kernel fn x25519_swap(f: [i64], g: [i64], bit: i64) (r: i64) {
    let mask: i64 = 0 - bit
    let i: i64 = 0
    while i < 10 {
        let x: i64 = (f[i] ^ g[i]) & mask
        mut f[i] = f[i] ^ x
        mut g[i] = g[i] ^ x
        mut i = i + 1
    }
    mut r = 0
}

// The place of digit i in bits: 0 26 51 77 102 128 153 179 204 230.
fn x25519_place(i: i64) (r: i64) {
    mut r = (i * 51 + 1) / 2
}

// The 32 bytes s as a number; the highest bit does not count.
fn x25519_read(h: [i64], s: [u8]) (r: i64) {
    let m: i64 = __alloca(48)
    let i: i64 = 0
    __mem_store(m + 32, 0)
    while i < 32 {
        __byte_store(m, i, s[i])
        mut i = i + 1
    }
    __byte_store(m, 31, s[31] & 127)
    mut i = 0
    while i < 10 {
        let at: i64 = x25519_place(i)
        let w: i64 = __mem_load(m + at / 8) >> (at % 8)
        mut h[i] = w & ((1 << (26 - (i & 1))) - 1)
        mut i = i + 1
    }
    mut r = 0
}

// The number h as 32 bytes, between 0 and 2^255 - 20.  It changes h.
fn x25519_write(h: [i64], out: [u8]) (r: i64) {
    let m: i64 = __alloca(48)
    let i: i64 = 0
    let c: i64 = 0
    let round: i64 = 0
    // digits without a sign: h and q times 2^255 - 19 more, where q is
    // what is above 2^255
    let q: i64 = (h[9] * 19 + 16777216) >> 25
    while i < 10 {
        mut q = (h[i] + q) >> (26 - (i & 1))
        mut i = i + 1
    }
    mut h[0] = h[0] + q * 19
    mut i = 0
    while i < 10 {
        let bits: i64 = 26 - (i & 1)
        let v: i64 = h[i] + c
        mut c = v >> bits
        mut h[i] = v - (c << bits)
        mut i = i + 1
    }
    mut i = 0
    while i < 6 {
        __mem_store(m + i * 8, 0)
        mut i = i + 1
    }
    mut i = 0
    while i < 10 {
        let at: i64 = x25519_place(i)
        // the digit may go over a border of 8 bytes: in two halves
        let lo: i64 = h[i] & 8191
        let hi: i64 = h[i] >> 13
        mut round = at
        __mem_store(m + round / 8, __mem_load(m + round / 8) | (lo << (round % 8)))
        mut round = at + 13
        __mem_store(m + round / 8, __mem_load(m + round / 8) | (hi << (round % 8)))
        mut i = i + 1
    }
    mut i = 0
    while i < 32 {
        mut out[i] = __byte_load(m, i)
        mut i = i + 1
    }
    mut r = 0
}

// f to the power of 2^n, into h.
fn x25519_squares(h: [i64], f: [i64], n: i64, t: [i64]) (r: i64) {
    mut r = x25519_mul(h, f, f, t)
    let i: i64 = 1
    while i < n {
        mut r = x25519_mul(h, h, h, t)
        mut i = i + 1
    }
}

// out = k * u: the secret key k of 32 bytes and the public key u of the
// other side give the secret that both have; u = 9 gives the public key of
// k.  1, or 0 when the result is 0 (u is no proper key).
fn x25519(out: [u8], k: [u8], u: [u8]) (r: i64) secret k {
    let mem: i64 = __malloc(16 * 80)
    let t: [i64] = view([i64], mem, 10)
    let x1: [i64] = view([i64], mem + 80, 10)
    let x2: [i64] = view([i64], mem + 160, 10)
    let z2: [i64] = view([i64], mem + 240, 10)
    let x3: [i64] = view([i64], mem + 320, 10)
    let z3: [i64] = view([i64], mem + 400, 10)
    let a: [i64] = view([i64], mem + 480, 10)
    let aa: [i64] = view([i64], mem + 560, 10)
    let b: [i64] = view([i64], mem + 640, 10)
    let bb: [i64] = view([i64], mem + 720, 10)
    let e: [i64] = view([i64], mem + 800, 10)
    let da: [i64] = view([i64], mem + 880, 10)
    let cb: [i64] = view([i64], mem + 960, 10)
    let i: i64 = 0
    let swap: i64 = 0
    let any: i64 = 0
    while i < 10 {
        mut x2[i] = 0
        mut z2[i] = 0
        mut z3[i] = 0
        mut i = i + 1
    }
    mut x2[0] = 1
    mut z3[0] = 1
    mut r = x25519_read(x1, u)
    mut r = x25519_read(x3, u)
    mut i = 254
    while i >= 0 {
        // the bits that every secret key has: bit 254 is 1, 255 and the
        // last three are 0
        let bit: i64 = (k[i / 8] >> (i & 7)) & 1
        if i == 254 {
            mut bit = 1
        }
        if i < 3 {
            mut bit = 0
        }
        mut swap = swap ^ bit
        mut r = x25519_swap(x2, x3, swap)
        mut r = x25519_swap(z2, z3, swap)
        mut swap = bit
        mut r = x25519_add(a, x2, z2, 1)
        mut r = x25519_mul(aa, a, a, t)
        mut r = x25519_add(b, x2, z2, 0 - 1)
        mut r = x25519_mul(bb, b, b, t)
        mut r = x25519_add(e, aa, bb, 0 - 1)
        mut r = x25519_add(da, x3, z3, 0 - 1)
        mut r = x25519_mul(da, da, a, t)
        mut r = x25519_add(cb, x3, z3, 1)
        mut r = x25519_mul(cb, cb, b, t)
        mut r = x25519_add(x3, da, cb, 1)
        mut r = x25519_mul(x3, x3, x3, t)
        mut r = x25519_add(z3, da, cb, 0 - 1)
        mut r = x25519_mul(z3, z3, z3, t)
        mut r = x25519_mul(z3, z3, x1, t)
        mut r = x25519_mul(x2, aa, bb, t)
        // z2 = e * (aa + 121665 * e)
        mut r = x25519_add(t, aa, e, 121665)
        mut r = x25519_carry(z2, t)
        mut r = x25519_mul(z2, z2, e, t)
        mut i = i - 1
    }
    mut r = x25519_swap(x2, x3, swap)
    mut r = x25519_swap(z2, z3, swap)
    // 1 / z2 = z2 to the power of 2^255 - 21
    mut r = x25519_squares(a, z2, 1, t)             // 2
    mut r = x25519_squares(b, a, 2, t)              // 8
    mut r = x25519_mul(b, b, z2, t)                 // 9
    mut r = x25519_mul(a, a, b, t)                  // 11
    mut r = x25519_squares(e, a, 1, t)              // 22
    mut r = x25519_mul(b, b, e, t)                  // 2^5 - 1
    mut r = x25519_squares(e, b, 5, t)
    mut r = x25519_mul(b, b, e, t)                  // 2^10 - 1
    mut r = x25519_squares(e, b, 10, t)
    mut r = x25519_mul(e, e, b, t)                  // 2^20 - 1
    mut r = x25519_squares(da, e, 20, t)
    mut r = x25519_mul(e, e, da, t)                 // 2^40 - 1
    mut r = x25519_squares(e, e, 10, t)
    mut r = x25519_mul(b, b, e, t)                  // 2^50 - 1
    mut r = x25519_squares(e, b, 50, t)
    mut r = x25519_mul(e, e, b, t)                  // 2^100 - 1
    mut r = x25519_squares(da, e, 100, t)
    mut r = x25519_mul(e, e, da, t)                 // 2^200 - 1
    mut r = x25519_squares(e, e, 50, t)
    mut r = x25519_mul(b, b, e, t)                  // 2^250 - 1
    mut r = x25519_squares(b, b, 5, t)
    mut r = x25519_mul(b, b, a, t)                  // 2^255 - 21
    mut r = x25519_mul(x2, x2, b, t)
    mut r = x25519_write(x2, out)
    mut i = 0
    while i < 32 {
        mut any = any | out[i]
        mut i = i + 1
    }
    mut i = 0
    while i < 160 {
        __mem_store(mem + i * 8, 0)
        mut i = i + 1
    }
    mut r = __release(mem, 16 * 80)
    mut r = 1
    // whether the result is 0 may be known: the handshake stops then
    if public(any == 0) {
        mut r = 0
    }
}

// === ChaCha20-Poly1305 ===

// n blocks of 64 bytes of the key stream with the state st, from the
// counter st[12] on, are added (xor) to src; the result goes to dst.
kernel fn chacha20_blocks(st: [u32], src: [u32], dst: [u32], n: i64) (r: i64) {
    let b: i64 = 0
    while b < n {
        let x0: i64 = st[0]
        let x1: i64 = st[1]
        let x2: i64 = st[2]
        let x3: i64 = st[3]
        let x4: i64 = st[4]
        let x5: i64 = st[5]
        let x6: i64 = st[6]
        let x7: i64 = st[7]
        let x8: i64 = st[8]
        let x9: i64 = st[9]
        let x10: i64 = st[10]
        let x11: i64 = st[11]
        let x12: i64 = (st[12] + b) & 4294967295
        let x13: i64 = st[13]
        let x14: i64 = st[14]
        let x15: i64 = st[15]
        let k: i64 = 0
        while k < 10 {
            mut x0 = (x0 + x4) & 4294967295
            mut x12 = x12 ^ x0
            mut x12 = ((x12 << 16) | (x12 >> 16)) & 4294967295
            mut x8 = (x8 + x12) & 4294967295
            mut x4 = x4 ^ x8
            mut x4 = ((x4 << 12) | (x4 >> 20)) & 4294967295
            mut x0 = (x0 + x4) & 4294967295
            mut x12 = x12 ^ x0
            mut x12 = ((x12 << 8) | (x12 >> 24)) & 4294967295
            mut x8 = (x8 + x12) & 4294967295
            mut x4 = x4 ^ x8
            mut x4 = ((x4 << 7) | (x4 >> 25)) & 4294967295
            mut x1 = (x1 + x5) & 4294967295
            mut x13 = x13 ^ x1
            mut x13 = ((x13 << 16) | (x13 >> 16)) & 4294967295
            mut x9 = (x9 + x13) & 4294967295
            mut x5 = x5 ^ x9
            mut x5 = ((x5 << 12) | (x5 >> 20)) & 4294967295
            mut x1 = (x1 + x5) & 4294967295
            mut x13 = x13 ^ x1
            mut x13 = ((x13 << 8) | (x13 >> 24)) & 4294967295
            mut x9 = (x9 + x13) & 4294967295
            mut x5 = x5 ^ x9
            mut x5 = ((x5 << 7) | (x5 >> 25)) & 4294967295
            mut x2 = (x2 + x6) & 4294967295
            mut x14 = x14 ^ x2
            mut x14 = ((x14 << 16) | (x14 >> 16)) & 4294967295
            mut x10 = (x10 + x14) & 4294967295
            mut x6 = x6 ^ x10
            mut x6 = ((x6 << 12) | (x6 >> 20)) & 4294967295
            mut x2 = (x2 + x6) & 4294967295
            mut x14 = x14 ^ x2
            mut x14 = ((x14 << 8) | (x14 >> 24)) & 4294967295
            mut x10 = (x10 + x14) & 4294967295
            mut x6 = x6 ^ x10
            mut x6 = ((x6 << 7) | (x6 >> 25)) & 4294967295
            mut x3 = (x3 + x7) & 4294967295
            mut x15 = x15 ^ x3
            mut x15 = ((x15 << 16) | (x15 >> 16)) & 4294967295
            mut x11 = (x11 + x15) & 4294967295
            mut x7 = x7 ^ x11
            mut x7 = ((x7 << 12) | (x7 >> 20)) & 4294967295
            mut x3 = (x3 + x7) & 4294967295
            mut x15 = x15 ^ x3
            mut x15 = ((x15 << 8) | (x15 >> 24)) & 4294967295
            mut x11 = (x11 + x15) & 4294967295
            mut x7 = x7 ^ x11
            mut x7 = ((x7 << 7) | (x7 >> 25)) & 4294967295
            mut x0 = (x0 + x5) & 4294967295
            mut x15 = x15 ^ x0
            mut x15 = ((x15 << 16) | (x15 >> 16)) & 4294967295
            mut x10 = (x10 + x15) & 4294967295
            mut x5 = x5 ^ x10
            mut x5 = ((x5 << 12) | (x5 >> 20)) & 4294967295
            mut x0 = (x0 + x5) & 4294967295
            mut x15 = x15 ^ x0
            mut x15 = ((x15 << 8) | (x15 >> 24)) & 4294967295
            mut x10 = (x10 + x15) & 4294967295
            mut x5 = x5 ^ x10
            mut x5 = ((x5 << 7) | (x5 >> 25)) & 4294967295
            mut x1 = (x1 + x6) & 4294967295
            mut x12 = x12 ^ x1
            mut x12 = ((x12 << 16) | (x12 >> 16)) & 4294967295
            mut x11 = (x11 + x12) & 4294967295
            mut x6 = x6 ^ x11
            mut x6 = ((x6 << 12) | (x6 >> 20)) & 4294967295
            mut x1 = (x1 + x6) & 4294967295
            mut x12 = x12 ^ x1
            mut x12 = ((x12 << 8) | (x12 >> 24)) & 4294967295
            mut x11 = (x11 + x12) & 4294967295
            mut x6 = x6 ^ x11
            mut x6 = ((x6 << 7) | (x6 >> 25)) & 4294967295
            mut x2 = (x2 + x7) & 4294967295
            mut x13 = x13 ^ x2
            mut x13 = ((x13 << 16) | (x13 >> 16)) & 4294967295
            mut x8 = (x8 + x13) & 4294967295
            mut x7 = x7 ^ x8
            mut x7 = ((x7 << 12) | (x7 >> 20)) & 4294967295
            mut x2 = (x2 + x7) & 4294967295
            mut x13 = x13 ^ x2
            mut x13 = ((x13 << 8) | (x13 >> 24)) & 4294967295
            mut x8 = (x8 + x13) & 4294967295
            mut x7 = x7 ^ x8
            mut x7 = ((x7 << 7) | (x7 >> 25)) & 4294967295
            mut x3 = (x3 + x4) & 4294967295
            mut x14 = x14 ^ x3
            mut x14 = ((x14 << 16) | (x14 >> 16)) & 4294967295
            mut x9 = (x9 + x14) & 4294967295
            mut x4 = x4 ^ x9
            mut x4 = ((x4 << 12) | (x4 >> 20)) & 4294967295
            mut x3 = (x3 + x4) & 4294967295
            mut x14 = x14 ^ x3
            mut x14 = ((x14 << 8) | (x14 >> 24)) & 4294967295
            mut x9 = (x9 + x14) & 4294967295
            mut x4 = x4 ^ x9
            mut x4 = ((x4 << 7) | (x4 >> 25)) & 4294967295
            mut k = k + 1
        }
        let o: i64 = b * 16
        mut dst[o + 0] = src[o + 0] ^ ((x0 + st[0]) & 4294967295)
        mut dst[o + 1] = src[o + 1] ^ ((x1 + st[1]) & 4294967295)
        mut dst[o + 2] = src[o + 2] ^ ((x2 + st[2]) & 4294967295)
        mut dst[o + 3] = src[o + 3] ^ ((x3 + st[3]) & 4294967295)
        mut dst[o + 4] = src[o + 4] ^ ((x4 + st[4]) & 4294967295)
        mut dst[o + 5] = src[o + 5] ^ ((x5 + st[5]) & 4294967295)
        mut dst[o + 6] = src[o + 6] ^ ((x6 + st[6]) & 4294967295)
        mut dst[o + 7] = src[o + 7] ^ ((x7 + st[7]) & 4294967295)
        mut dst[o + 8] = src[o + 8] ^ ((x8 + st[8]) & 4294967295)
        mut dst[o + 9] = src[o + 9] ^ ((x9 + st[9]) & 4294967295)
        mut dst[o + 10] = src[o + 10] ^ ((x10 + st[10]) & 4294967295)
        mut dst[o + 11] = src[o + 11] ^ ((x11 + st[11]) & 4294967295)
        mut dst[o + 12] = src[o + 12] ^ ((x12 + st[12] + b) & 4294967295)
        mut dst[o + 13] = src[o + 13] ^ ((x13 + st[13]) & 4294967295)
        mut dst[o + 14] = src[o + 14] ^ ((x14 + st[14]) & 4294967295)
        mut dst[o + 15] = src[o + 15] ^ ((x15 + st[15]) & 4294967295)
        mut b = b + 1
    }
    mut r = 0
}

// The same for 8 * n blocks, 8 at a time, with the number in a vector lane
// for each block; t has room for 136 numbers.
kernel fn chacha20_blocks8(st: [u32], src: [u32], dst: [u32], n: i64, t: [u32]) (r: i64) {
    let b: i64 = 0
    while b < 8 {
        mut t[128 + b] = b
        mut b = b + 1
    }
    let c: i32x8 = i32x8(st[12]) + load(i32x8, t, 128)
    mut b = 0
    while b < n {
        let x0: i32x8 = i32x8(st[0])
        let x1: i32x8 = i32x8(st[1])
        let x2: i32x8 = i32x8(st[2])
        let x3: i32x8 = i32x8(st[3])
        let x4: i32x8 = i32x8(st[4])
        let x5: i32x8 = i32x8(st[5])
        let x6: i32x8 = i32x8(st[6])
        let x7: i32x8 = i32x8(st[7])
        let x8: i32x8 = i32x8(st[8])
        let x9: i32x8 = i32x8(st[9])
        let x10: i32x8 = i32x8(st[10])
        let x11: i32x8 = i32x8(st[11])
        let x12: i32x8 = c
        let x13: i32x8 = i32x8(st[13])
        let x14: i32x8 = i32x8(st[14])
        let x15: i32x8 = i32x8(st[15])
        let k: i64 = 0
        while k < 10 {
            mut x0 = x0 + x4
            mut x12 = rotl(x12 ^ x0, 16)
            mut x8 = x8 + x12
            mut x4 = rotl(x4 ^ x8, 12)
            mut x0 = x0 + x4
            mut x12 = rotl(x12 ^ x0, 8)
            mut x8 = x8 + x12
            mut x4 = rotl(x4 ^ x8, 7)
            mut x1 = x1 + x5
            mut x13 = rotl(x13 ^ x1, 16)
            mut x9 = x9 + x13
            mut x5 = rotl(x5 ^ x9, 12)
            mut x1 = x1 + x5
            mut x13 = rotl(x13 ^ x1, 8)
            mut x9 = x9 + x13
            mut x5 = rotl(x5 ^ x9, 7)
            mut x2 = x2 + x6
            mut x14 = rotl(x14 ^ x2, 16)
            mut x10 = x10 + x14
            mut x6 = rotl(x6 ^ x10, 12)
            mut x2 = x2 + x6
            mut x14 = rotl(x14 ^ x2, 8)
            mut x10 = x10 + x14
            mut x6 = rotl(x6 ^ x10, 7)
            mut x3 = x3 + x7
            mut x15 = rotl(x15 ^ x3, 16)
            mut x11 = x11 + x15
            mut x7 = rotl(x7 ^ x11, 12)
            mut x3 = x3 + x7
            mut x15 = rotl(x15 ^ x3, 8)
            mut x11 = x11 + x15
            mut x7 = rotl(x7 ^ x11, 7)
            mut x0 = x0 + x5
            mut x15 = rotl(x15 ^ x0, 16)
            mut x10 = x10 + x15
            mut x5 = rotl(x5 ^ x10, 12)
            mut x0 = x0 + x5
            mut x15 = rotl(x15 ^ x0, 8)
            mut x10 = x10 + x15
            mut x5 = rotl(x5 ^ x10, 7)
            mut x1 = x1 + x6
            mut x12 = rotl(x12 ^ x1, 16)
            mut x11 = x11 + x12
            mut x6 = rotl(x6 ^ x11, 12)
            mut x1 = x1 + x6
            mut x12 = rotl(x12 ^ x1, 8)
            mut x11 = x11 + x12
            mut x6 = rotl(x6 ^ x11, 7)
            mut x2 = x2 + x7
            mut x13 = rotl(x13 ^ x2, 16)
            mut x8 = x8 + x13
            mut x7 = rotl(x7 ^ x8, 12)
            mut x2 = x2 + x7
            mut x13 = rotl(x13 ^ x2, 8)
            mut x8 = x8 + x13
            mut x7 = rotl(x7 ^ x8, 7)
            mut x3 = x3 + x4
            mut x14 = rotl(x14 ^ x3, 16)
            mut x9 = x9 + x14
            mut x4 = rotl(x4 ^ x9, 12)
            mut x3 = x3 + x4
            mut x14 = rotl(x14 ^ x3, 8)
            mut x9 = x9 + x14
            mut x4 = rotl(x4 ^ x9, 7)
            mut k = k + 1
        }
        store(t, 0, x0 + i32x8(st[0]))
        store(t, 8, x1 + i32x8(st[1]))
        store(t, 16, x2 + i32x8(st[2]))
        store(t, 24, x3 + i32x8(st[3]))
        store(t, 32, x4 + i32x8(st[4]))
        store(t, 40, x5 + i32x8(st[5]))
        store(t, 48, x6 + i32x8(st[6]))
        store(t, 56, x7 + i32x8(st[7]))
        store(t, 64, x8 + i32x8(st[8]))
        store(t, 72, x9 + i32x8(st[9]))
        store(t, 80, x10 + i32x8(st[10]))
        store(t, 88, x11 + i32x8(st[11]))
        store(t, 96, x12 + c)
        store(t, 104, x13 + i32x8(st[13]))
        store(t, 112, x14 + i32x8(st[14]))
        store(t, 120, x15 + i32x8(st[15]))
        // lane j of the 16 vectors is block j
        let j: i64 = 0
        let o: i64 = b * 128
        while j < 8 && o + 16 <= src.len && o + 16 <= dst.len {
            mut dst[o + 0] = src[o + 0] ^ t[j + 0]
            mut dst[o + 1] = src[o + 1] ^ t[j + 8]
            mut dst[o + 2] = src[o + 2] ^ t[j + 16]
            mut dst[o + 3] = src[o + 3] ^ t[j + 24]
            mut dst[o + 4] = src[o + 4] ^ t[j + 32]
            mut dst[o + 5] = src[o + 5] ^ t[j + 40]
            mut dst[o + 6] = src[o + 6] ^ t[j + 48]
            mut dst[o + 7] = src[o + 7] ^ t[j + 56]
            mut dst[o + 8] = src[o + 8] ^ t[j + 64]
            mut dst[o + 9] = src[o + 9] ^ t[j + 72]
            mut dst[o + 10] = src[o + 10] ^ t[j + 80]
            mut dst[o + 11] = src[o + 11] ^ t[j + 88]
            mut dst[o + 12] = src[o + 12] ^ t[j + 96]
            mut dst[o + 13] = src[o + 13] ^ t[j + 104]
            mut dst[o + 14] = src[o + 14] ^ t[j + 112]
            mut dst[o + 15] = src[o + 15] ^ t[j + 120]
            mut o = o + 16
            mut j = j + 1
        }
        mut c = c + i32x8(8)
        mut b = b + 1
    }
    mut r = 0
}

// n blocks of 16 bytes of m go into the sum h (5 digits of 26 bits) with
// the key k (5 digits); top is 1 << 24, the bit behind a whole block.
kernel fn poly1305_blocks(h: [i64], k: [i64], m: [i64], n: i64) (r: i64) {
    let r0: i64 = k[0]
    let r1: i64 = k[1]
    let r2: i64 = k[2]
    let r3: i64 = k[3]
    let r4: i64 = k[4]
    let h0: i64 = h[0]
    let h1: i64 = h[1]
    let h2: i64 = h[2]
    let h3: i64 = h[3]
    let h4: i64 = h[4]
    let i: i64 = 0
    while i < n {
        let a: i64 = m[i * 2]
        let b: i64 = m[i * 2 + 1]
        mut h0 = h0 + (a & 67108863)
        mut h1 = h1 + ((a >> 26) & 67108863)
        mut h2 = h2 + (((a >> 52) & 4095) | ((b & 16383) << 12))
        mut h3 = h3 + ((b >> 14) & 67108863)
        mut h4 = h4 + (((b >> 40) & 16777215) | 16777216)
        // what goes over 2^130 comes back five times
        let d0: i64 = h1 * r4 + h2 * r3
        mut d0 = d0 + h3 * r2 + h4 * r1
        mut d0 = d0 * 5 + h0 * r0
        let d1: i64 = h2 * r4 + h3 * r3
        mut d1 = d1 + h4 * r2
        mut d1 = d1 * 5 + h0 * r1
        mut d1 = d1 + h1 * r0
        let d2: i64 = h3 * r4 + h4 * r3
        mut d2 = d2 * 5 + h0 * r2
        mut d2 = d2 + h1 * r1 + h2 * r0
        let d3: i64 = h4 * r4
        mut d3 = d3 * 5 + h0 * r3
        mut d3 = d3 + h1 * r2 + h2 * r1
        mut d3 = d3 + h3 * r0
        let d4: i64 = h0 * r4 + h1 * r3
        mut d4 = d4 + h2 * r2 + h3 * r1
        mut d4 = d4 + h4 * r0
        mut d1 = d1 + (d0 >> 26)
        mut h0 = d0 & 67108863
        mut d2 = d2 + (d1 >> 26)
        mut h1 = d1 & 67108863
        mut d3 = d3 + (d2 >> 26)
        mut h2 = d2 & 67108863
        mut d4 = d4 + (d3 >> 26)
        mut h3 = d3 & 67108863
        mut h0 = h0 + (d4 >> 26) * 5
        mut h4 = d4 & 67108863
        mut h1 = h1 + (h0 >> 26)
        mut h0 = h0 & 67108863
        mut i = i + 1
    }
    mut h[0] = h0
    mut h[1] = h1
    mut h[2] = h2
    mut h[3] = h3
    mut h[4] = h4
    mut r = 0
}

// The sum h modulo 2^130 - 5, plus the 16 bytes at address s, into the 16
// bytes at address out.
fn poly1305_end(h: [i64], s: i64, out: i64) (r: i64) {
    let i: i64 = 0
    let c: i64 = 0
    let round: i64 = 0
    while round < 2 {
        mut i = 0
        while i < 5 {
            mut h[i] = h[i] + c
            mut c = h[i] >> 26
            mut h[i] = h[i] & 67108863
            mut i = i + 1
        }
        mut c = c * 5
        mut round = round + 1
    }
    mut h[0] = h[0] + c
    // h + 5 - 2^130 when that is not below 0
    let five: i64 = __alloca(40)
    let g: [i64] = view([i64], five, 5)
    mut c = 5
    mut i = 0
    while i < 5 {
        mut g[i] = h[i] + c
        mut c = g[i] >> 26
        mut g[i] = g[i] & 67108863
        mut i = i + 1
    }
    let mask: i64 = 0 - (c & 1)
    mut i = 0
    while i < 5 {
        mut h[i] = h[i] ^ ((h[i] ^ g[i]) & mask)
        mut i = i + 1
    }
    // 4 words of 32 bits, and the key added
    let w: [u32] = view([u32], s, 4)
    let o: [u32] = view([u32], out, 4)
    mut c = (h[0] | (h[1] << 26)) & 4294967295
    mut c = c + w[0]
    mut o[0] = c & 4294967295
    mut c = (c >> 32) + (((h[1] >> 6) | (h[2] << 20)) & 4294967295) + w[1]
    mut o[1] = c & 4294967295
    mut c = (c >> 32) + (((h[2] >> 12) | (h[3] << 14)) & 4294967295) + w[2]
    mut o[2] = c & 4294967295
    mut c = (c >> 32) + (((h[3] >> 18) | (h[4] << 8)) & 4294967295) + w[3]
    mut o[3] = c & 4294967295
    mut r = 0
}

// n bytes at address p go into the sum, with zeros up to a multiple of 16.
fn poly1305_add(h: [i64], k: [i64], p: i64, n: i64) (r: i64) {
    let whole: i64 = n / 16
    let last: i64 = __alloca(16)
    mut r = poly1305_blocks(h, k, view([i64], p, whole * 2), whole)
    if n > whole * 16 {
        __mem_store(last, 0)
        __mem_store(last + 8, 0)
        mut r = buf_copy(last, p + whole * 16, n - whole * 16)
        mut r = poly1305_blocks(h, k, view([i64], last, 2), 1)
    }
}

// The 16 bytes that authenticate the encrypted text of n bytes at address
// p and the ad.len bytes of ad, with the state st (counter 0).
fn secure_tag(st: [u32], ad: [u8], p: i64, n: i64, out: i64) (r: i64) {
    let mem: i64 = __alloca(160)
    let key: [i64] = view([i64], mem, 8)
    let h: [i64] = view([i64], mem + 64, 5)
    let k: [i64] = view([i64], mem + 104, 5)
    let i: i64 = 0
    while i < 20 {
        __mem_store(mem + i * 8, 0)
        mut i = i + 1
    }
    mut st[12] = 0
    mut r = chacha20_blocks(st, view([u32], mem, 16), view([u32], mem, 16), 1)
    // some bits of the key of the sum are 0
    let a: i64 = key[0]
    let b: i64 = key[1]
    mut k[0] = a & 0x3ffffff
    mut k[1] = (a >> 26) & 0x3ffff03
    mut k[2] = (((a >> 52) & 4095) | ((b & 16383) << 12)) & 0x3ffc0ff
    mut k[3] = (b >> 14) & 0x3f03fff
    mut k[4] = (b >> 40) & 0xfffff
    mut r = poly1305_add(h, k, ad.ptr, ad.len)
    mut r = poly1305_add(h, k, p, n)
    let lens: i64 = mem + 144
    __mem_store(lens, ad.len)
    __mem_store(lens + 8, n)
    mut r = poly1305_blocks(h, k, view([i64], lens, 2), 1)
    mut r = poly1305_end(h, mem + 16, out)
}

// n bytes from src to dst with the key stream of the state st.
fn secure_stream(st: [u32], src: i64, dst: i64, n: i64) (r: i64) {
    let whole: i64 = n / 64
    let last: i64 = __alloca(64)
    let t: i64 = __alloca(544)
    let i: i64 = 0
    let e: i64 = whole / 8
    mut st[12] = 1
    // what goes to dst is encrypted, or the text that was sent: no secret
    mut r = chacha20_blocks8(st, view([u32], src, e * 128), public(view([u32], dst, e * 128)), e, view([u32], t, 136))
    mut st[12] = 1 + e * 8
    mut e = e * 8
    mut r = chacha20_blocks(st, view([u32], src + e * 64, (whole - e) * 16), public(view([u32], dst + e * 64, (whole - e) * 16)), whole - e)
    if n > whole * 64 {
        while i < 8 {
            __mem_store(last + i * 8, 0)
            mut i = i + 1
        }
        mut r = buf_copy(last, src + whole * 64, n - whole * 64)
        mut st[12] = 1 + whole
        mut r = chacha20_blocks(st, view([u32], last, 16), view([u32], last, 16), 1)
        mut r = buf_copy(public(dst + whole * 64), last, n - whole * 64)
    }
}

// The state at address p for the key of 32 bytes at address key and the
// number nonce, which is used once only with this key.
fn secure_state(p: i64, key: *Key32, nonce: i64) (r: [u32]) {
    mut r = view([u32], p, 16)
    mut r[0] = 0x61707865
    mut r[1] = 0x3320646e
    mut r[2] = 0x79622d32
    mut r[3] = 0x6b206574
    let e: i64 = buf_copy(r.ptr + 16, i64(key), 32)
    mut r[12] = 0
    mut r[13] = 0
    mut r[14] = nonce & 4294967295
    mut r[15] = (nonce >> 32) & 4294967295
}

// Encrypt the n bytes at src into the n + 16 bytes at dst.
fn secure_seal(key: *Key32, nonce: i64, ad: [u8], src: i64, n: i64, dst: i64) (r: i64) secret key {
    let p: i64 = __alloca(64)
    let st: [u32] = secure_state(p, key, nonce)
    mut r = secure_stream(st, src, dst, n)
    // the tag is sent
    mut r = secure_tag(st, ad, dst, n, public(dst + n))
    mut r = n + 16
}

// The text of the n bytes at src, which end with 16 that authenticate
// them, into the n - 16 bytes at dst: 1, or 0 when they are not what the
// other side has sent.
fn secure_open(key: *Key32, nonce: i64, ad: [u8], src: i64, n: i64, dst: i64) (r: i64) secret key {
    let tag: i64 = __alloca(16)
    let p: i64 = __alloca(64)
    mut r = 0
    if n >= 16 {
        let st: [u32] = secure_state(p, key, nonce)
        let e: i64 = secure_tag(st, ad, src, n - 16, tag)
        let a: i64 = __mem_load(tag) ^ __mem_load(src + n - 16)
        let b: i64 = __mem_load(tag + 8) ^ __mem_load(src + n - 8)
        // whether the tag is right may be known: the other side learns it
        if public((a | b) == 0) {
            mut e = secure_stream(st, src, dst, n - 16)
            mut r = 1
        }
    }
}

// === HMAC and HKDF with SHA-256 ===

// The 32 bytes at address out for the key of 32 bytes at address key and
// the a.len bytes of a, and behind them the byte last unless it is 0 (a
// has at most 64 bytes).
fn secure_hmac(key: *Key32, a: [u8], last: i64, out: *Key32) (r: i64) {
    let m: i64 = __alloca(144)
    let i: i64 = 0
    let n: i64 = 64 + a.len
    while i < 64 {
        let c: i64 = 0
        if i < 32 {
            mut c = __byte_load(key, i)
        }
        __byte_store(m, i, c ^ 54)
        mut i = i + 1
    }
    mut r = buf_copy(m + 64, a.ptr, a.len)
    if last != 0 {
        __byte_store(m, n, last)
        mut n = n + 1
    }
    mut r = sha256(view([u8], m, n), view([u8], m + 64, 32))
    mut i = 0
    while i < 64 {
        __byte_store(m, i, __byte_load(m, i) ^ 106)
        mut i = i + 1
    }
    mut r = sha256(view([u8], m, 96), view([u8], out, 32))
}

// === The handshake ===
//
// A key, a digest or a secret: 32 bytes.
struct Key32 { a: i64, b: i64, c: i64, d: i64 }

// A connection.
struct Secure {
    connects: i64,      // 1: this side connects, 0: the other one does
    state: i64,         // 0 this side waits for the first message of the
                        // handshake, or, if it connects, for the second;
                        // 1 records go; 2 it is broken; 3 the handshake has
                        // failed
    sent: i64,          // how many records were sent, and have come
    came: i64,
    chain: Key32,       // the chaining key
    digest: Key32,      // the digest of the handshake
    hs_key: Key32,      // the key of the handshake, and how often it was used
    hs_used: i64,
    own: Key32,         // the secret key of this side, and its public key
    own_pub: Key32,
    out_key: Key32,     // the key for what is sent, and for what comes
    in_key: Key32,
    psk: Key32,         // the shared secret, as a digest
    got: Buf,           // what came and is not read yet
    out: Buf,           // what is to be sent, and how much of it is sent
    out_at: i64,
    last_in: i64,       // when the last record came, and was sent (__clock_ns)
    last_out: i64,
    other_pub: Key32,   // the public key of the other side (on the side that
                        // is called)
    kem: *u8,           // the secret key of ML-KEM (2400 bytes) until the
                        // handshake is done
    greet: i64,         // 2: the greeting is "dfvm-n2\n" (secure_new2), else
                        // "dfvm-n1\n"
    hash: Key32         // the digest of the whole handshake, once it is
                        // done (secure_hash): the same on both sides
}

// The digest of the handshake takes in n bytes at address p.
fn secure_mix_hash(s: *Secure, p: string, n: i64) (r: i64) {
    // n is at most 1200, the encrypted key of ML-KEM
    let m: *Key32 = __alloca(1232)
    mut *m = s.digest
    mut r = buf_copy(m + 32, p, n)
    mut r = sha256(view([u8], m, 32 + n), view([u8], &s.digest, 32))
}

// The chaining key and the key of the handshake take in the 32 bytes at
// address p; with psk 1 the digest does, too.
fn secure_mix_key(s: *Secure, p: *Key32, psk: i64) (r: i64) {
    let t: *Key32 = __alloca(96)
    mut r = secure_hmac(&s.chain, view([u8], p, 32), 0, t)
    mut r = secure_hmac(t, view([u8], t, 0), 1, &s.chain)
    mut r = secure_hmac(t, view([u8], &s.chain, 32), 2, &t[1])
    if psk == 1 {
        mut r = secure_hmac(t, view([u8], &t[1], 32), 3, &t[2])
        mut r = secure_mix_hash(s, i64(&t[1]), 32)
        mut s.hs_key = t[2]
    } else {
        mut s.hs_key = t[1]
    }
    mut s.hs_used = 0
}

// n bytes at address p, encrypted for the handshake, into the n + 16
// bytes at address to.
fn secure_hide(s: *Secure, p: i64, n: i64, to: i64) (r: i64) {
    mut r = secure_seal(&s.hs_key, s.hs_used, view([u8], &s.digest, 32), p, n, to)
    mut s.hs_used += 1
    mut r = secure_mix_hash(s, to, n + 16)
}

// And back: the n + 16 bytes at address p into the n bytes at address to.
// 1, or 0 when they are not right.
fn secure_show(s: *Secure, p: i64, n: i64, to: i64) (r: i64) {
    mut r = secure_open(&s.hs_key, s.hs_used, view([u8], &s.digest, 32), p, n + 16, to)
    mut s.hs_used += 1
    let e: i64 = secure_mix_hash(s, p, n + 16)
}

// How long the message of the handshake is that this side waits for.
fn secure_want(s: *Secure) (r: i64) {
    mut r = 8 + 32 + 1184 + 16 + 16
    if s.connects == 1 {
        mut r = 32 + 1088 + 16 + 16
    }
}

// A message of the handshake: the keys of this side, and what shows that
// this side has computed the same as the other one.  kem is the public
// key of ML-KEM (1184 bytes at an address), for the first message that of
// this side, for the second one that of the other side, with the secret
// of 32 bytes for it behind it.  1, or 0 when that is no key.
fn secure_say(s: *Secure, kem: i64) (r: i64) {
    let m: *Key32 = __malloc(2400)
    let u: i64 = __alloca(32)
    let n: i64 = 1184
    mut *m = s.own_pub
    mut r = 1
    let e: i64 = secure_mix_hash(s, i64(m), 32)
    mut e = secure_mix_key(s, m, 0)
    if s.connects == 1 {
        mut e = secure_hide(s, kem, n, m + 32)
    } else {
        mut n = 1088
        // a key of the other side that gives 0 (a point of small order)
        // is refused, as on the side that connects (secure_hear)
        let dh: i64 = x25519(view([u8], u, 32), view([u8], &s.own, 32), view([u8], &s.other_pub, 32))
        mut e = secure_mix_key(s, u, 0)
        let text: i64 = m + 1200
        mut r = mlkem_wrap(view([u8], kem, 1184), view([u8], kem + 1184, 32), view([u8], text, n), view([u8], u, 32))
        if dh == 0 {
            mut r = 0
        }
        mut e = secure_hide(s, text, n, m + 32)
        mut e = secure_mix_key(s, u, 0)
    }
    mut e = secure_hide(s, i64(m), 0, m + 48 + n)
    if r == 1 {
        mut e = buf_bytes(&s.out, i64(m), n + 64)
    }
    mut e = secure_wipe(u, 32)
    mut e = __release(m, 2400)
}

// The message of the handshake at address m came: 1, or 0 when the other
// side does not have the shared secret.  The key of ML-KEM in the first
// one goes to address kem.
fn secure_hear(s: *Secure, m: *Key32, kem: i64) (r: i64) {
    let u: i64 = __alloca(32)
    let n: i64 = 1184
    let e: i64 = secure_mix_hash(s, i64(m), 32)
    mut e = secure_mix_key(s, m, 0)
    mut r = 1
    if s.connects == 1 {
        mut n = 1088
        mut r = x25519(view([u8], u, 32), view([u8], &s.own, 32), view([u8], m, 32))
        mut e = secure_mix_key(s, u, 0)
        let text: i64 = __malloc(n)
        if secure_show(s, m + 32, n, text) == 0 {
            mut r = 0
        }
        if r == 1 {
            mut e = mlkem_unwrap(view([u8], s.kem, 2400), view([u8], text, n), view([u8], u, 32))
            mut e = secure_mix_key(s, u, 0)
        }
        mut e = __release(text, n)
    } else {
        mut s.other_pub = *m
        if secure_show(s, m + 32, n, kem) == 0 {
            mut r = 0
        }
    }
    if secure_show(s, m + 48 + n, 0, u) == 0 {
        mut r = 0
    }
    mut e = secure_wipe(u, 32)
}

// Zeros over the n bytes at address p, which were a secret.
fn secure_wipe(p: i64, n: i64) (r: i64) {
    let i: i64 = 0
    while i < n {
        __mem_store(p + i, 0)
        mut i = i + 8
    }
    mut r = 0
}

// The keys for the records, after the handshake.
fn secure_split(s: *Secure) (r: i64) {
    let t: *Key32 = __alloca(32)
    let mine = &s.out_key
    let other = &s.in_key
    if s.connects == 0 {
        mut mine = &s.in_key
        mut other = &s.out_key
    }
    mut r = secure_hmac(&s.chain, view([u8], t, 0), 0, t)
    mut r = secure_hmac(t, view([u8], t, 0), 1, mine)
    mut r = secure_hmac(t, view([u8], mine, 32), 2, other)
    mut s.hash = s.digest
    // nothing of the handshake is needed any more
    let none: Key32
    mut s.chain = none
    mut s.digest = none
    mut s.hs_key = none
    mut s.own = none
    mut s.own_pub = none
    mut s.psk = none
    mut r = secure_kem_drop(s)
    mut s.state = 1
    mut s.last_in = __clock_ns()
    mut s.last_out = s.last_in
    mut r = 0
}

// A connection for the shared secret: connects is 1 on the side that has
// connected.  0 without memory or random bytes.
fn secure_new(connects: i64, secret: [u8]) (r: *Secure) secret secret {
    mut r = secure_new_as(connects, secret, 1)
}

// The same with the greeting "dfvm-n2\n", for the nodes of an overlay
// network (lib/overlay.al), which prove who they are after the handshake
// with certificates; the secret is then a name of the network that both
// sides know, so that a connection of another network or another kind
// fails at once.
fn secure_new2(connects: i64, secret: [u8]) (r: *Secure) secret secret {
    mut r = secure_new_as(connects, secret, 2)
}

fn secure_new_as(connects: i64, secret: [u8], greet: i64) (r: *Secure) secret secret {
    mut r = make(Secure)
    if r != 0 {
        mut r.connects = connects
        mut r.greet = greet
        buf_init(&r.got, 4096)
        buf_init(&r.out, 4096)
        sha256(secret, view([u8], &r.psk, 32))
        if secure_begin(r) == 0 {
            secure_free(r)
            mut r = 0
        }
    }
}

// The secret key of ML-KEM is not needed any more.
fn secure_kem_drop(s: *Secure) (r: i64) {
    if s.kem != 0 {
        secure_wipe(i64(s.kem), 2400)
        __release(s.kem, 2400)
        mut s.kem = 0
    }
    mut r = 0
}

// n random bytes of the kernel to address p: 1, or 0 when there are none.
fn secure_random(p: i64, n: i64) (r: i64) {
    mut r = 0
    if __random(p, n) == 0 {
        mut r = 1
    }
}

// A key pair of X25519 for this connection: 1, or 0 without random bytes.
fn secure_keys(s: *Secure) (r: i64) {
    let nine: *Key32 = __alloca(32)
    let ok: i64 = secure_random(i64(&s.own), 32)
    mut *nine = Key32 { a: 9 }
    // the public key is sent
    mut r = x25519(public(view([u8], &s.own_pub, 32)), view([u8], &s.own, 32), view([u8], nine, 32))
    if ok == 0 {
        mut r = 0
    }
}

// What both sides know, and the first message of the side that connects:
// 1, or 0 without random bytes.
fn secure_begin(s: *Secure) (r: i64) {
    mut r = sha256(view([u8], "Noise_NNpsk0+hfs_25519+MLKEM768_ChaChaPoly_SHA256", 49), view([u8], &s.digest, 32))
    mut s.chain = s.digest
    mut r = secure_mix_hash(s, secure_greeting_of(s), 8)
    mut r = secure_mix_key(s, &s.psk, 1)
    if s.connects == 1 {
        mut r = buf_bytes(&s.out, secure_greeting_of(s), 8)
        mut r = secure_keys(s)
        let seed: i64 = __alloca(64)
        if secure_random(seed, 64) == 0 {
            mut r = 0
        }
        if r == 1 {
            let ek: i64 = __malloc(1184)
            mut s.kem = __malloc(2400)
            mut r = mlkem_keys(view([u8], seed, 64), view([u8], ek, 1184), view([u8], s.kem, 2400))
            mut r = secure_wipe(seed, 64)
            mut r = secure_say(s, ek)
            let e: i64 = __release(ek, 1184)
        }
    } else {
        // its keys come with its message: they cost time, and the other
        // side has not shown yet that it has the secret
        mut r = 1
    }
}

fn secure_free(s: *Secure) (r: i64) {
    if s != 0 {
        buf_free(&s.got)
        buf_free(&s.out)
        secure_kem_drop(s)
        mut *s = Secure { state: 2 }
        free(s)
    }
    mut r = 0
}

fn secure_same(p: i64, q: string, n: i64) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while i < n {
        if __byte_load(p, i) != __byte_load(q, i) {
            mut r = 0
        }
        mut i = i + 1
    }
}

// 1 when the n bytes at address p may be the begin of an encrypted
// connection.
fn secure_greeting(p: i64, n: i64) (r: i64) {
    mut r = secure_greeting_is(p, n, "dfvm-n1\n")
}

// The same for a connection of an overlay network (secure_new2).
fn secure_greeting2(p: i64, n: i64) (r: i64) {
    mut r = secure_greeting_is(p, n, "dfvm-n2\n")
}

fn secure_greeting_is(p: i64, n: i64, g: string) (r: i64) {
    let k: i64 = n
    if k > 8 {
        mut k = 8
    }
    mut r = secure_same(p, g, k)
}

// The greeting of the connection s.
fn secure_greeting_of(s: *Secure) (r: string) {
    mut r = "dfvm-n1\n"
    if s.greet == 2 {
        mut r = "dfvm-n2\n"
    }
}

// The 32 bytes of the digest of the handshake, once it is done: the same
// on both sides, and on no other connection, so that a side can sign it
// to show who it is (lib/overlay.al).
fn secure_hash(s: *Secure) (r: [u8]) {
    mut r = view([u8], &s.hash, 32)
}

// === Records ===

// 1 when the handshake is done.
fn secure_ready(s: *Secure) (r: i64) {
    mut r = 0
    if s.state == 1 {
        mut r = 1
    }
}

// 1 when the handshake has failed: the other side has another secret, or
// does not talk this way.  What it has sent is in s.got.
fn secure_refused(s: *Secure) (r: i64) {
    mut r = s.state / 3
}

// How many bytes wait to be sent.
fn secure_left(s: *Secure) (r: i64) {
    mut r = s.out.len - s.out_at
}

// Send what waits: 1 when nothing is left, 0 when the rest must wait for
// room, -1 when the connection is broken.
fn secure_push(s: *Secure, fd: i64) (r: i64) {
    let b = &s.out
    let at: i64 = s.out_at
    let e: i64 = 1
    mut r = 1
    while at < b.len && e > 0 {
        mut e = net_send(fd, b.ptr + at, b.len - at)
        if e > 0 {
            mut at = at + e
        } else {
            mut r = net_again(e) - 1
        }
    }
    if at == b.len {
        mut e = buf_clear(b)
        mut at = 0
    }
    mut s.out_at = at
}

// The n bytes at address p (at most 65519) as a record.
fn secure_record(s: *Secure, p: i64, n: i64) (r: i64) {
    let b = &s.out
    mut r = buf_room(b, n + 18)
    if r == 1 {
        let at: i64 = b.ptr + b.len
        __byte_store(at, 0, (n + 16) >> 8)
        __byte_store(at, 1, (n + 16) & 255)
        let e: i64 = secure_seal(&s.out_key, s.sent, view([u8], 0, 0), p, n, at + 2)
        mut s.sent += 1
        mut b.len += n + 18
        mut s.last_out = __clock_ns()
    }
}

// Encrypt and send the n bytes at address p: how many it took, perhaps
// not all; -1 when there is no room (wait until the socket takes more),
// -2 when the connection is broken.
fn secure_send(s: *Secure, fd: i64, p: i64, n: i64) (r: i64) {
    let k: i64 = secure_push(s, fd)
    mut r = 0
    if k < 0 || s.state >= 2 {
        mut r = 0 - 2
    } else {
        if k == 0 || s.state == 0 {
            mut r = 0 - 1
        } else {
            while r < n && r < 262076 {
                mut k = n - r
                if k > 65519 {
                    mut k = 65519
                }
                if secure_record(s, p + r, k) == 0 {
                    mut n = r
                } else {
                    mut r = r + k
                }
            }
            mut k = secure_push(s, fd)
            if k < 0 {
                mut r = 0 - 2
            }
        }
    }
}

// A record without text when nothing was sent for ns nanoseconds: 1, or 0
// when that was not needed or there is no room.
fn secure_alive(s: *Secure, fd: i64, ns: i64) (r: i64) {
    mut r = 0
    if s.state == 1 && __clock_ns() - s.last_out >= ns {
        if secure_left(s) == 0 {
            mut r = secure_record(s, 0, 0)
            let e: i64 = secure_push(s, fd)
        }
    }
}

// For how many nanoseconds nothing has come.
fn secure_silent(s: *Secure) (r: i64) {
    mut r = __clock_ns() - s.last_in
}

// What is whole of the bytes that came: the text goes to the end of the
// buffer out.  How many bytes of text, or -2 when something is wrong.
fn secure_read(s: *Secure, fd: i64, out: *Buf) (r: i64) {
    let b = &s.got
    let at: i64 = 0
    let go: i64 = 1
    let e: i64 = 0
    mut r = 0
    while go == 1 {
        let p: i64 = b.ptr + at
        let n: i64 = b.len - at
        mut go = 0
        if s.state == 0 {
            // the first message has a greeting in front
            let skip: i64 = 8 - s.connects * 8
            if skip > 0 {
                if secure_greeting_is(p, n, secure_greeting_of(s)) == 0 {
                    mut r = 0 - 2
                }
            } else {
                // an answer of HTTP: the other side does not talk this
                // way, or has another secret (a message of the handshake
                // begins like this once in 2^72 times)
                if n >= 12 {
                    if secure_same(p, "HTTP/1.1 ", 9) == 1 {
                        mut r = 0 - 2
                    }
                }
            }
            if n >= secure_want(s) && r == 0 {
                // the key of ML-KEM from the other side, and a secret for it
                let kem: i64 = __malloc(1216)
                if secure_hear(s, p + skip, kem) == 0 {
                    mut r = 0 - 2
                }
                if skip > 0 && r == 0 {
                    mut e = secure_keys(s) + secure_random(kem + 1184, 32)
                    if e == 2 {
                        mut e = e + secure_say(s, kem)
                    }
                    if e < 3 {
                        mut r = 0 - 2
                    } else {
                        mut e = secure_push(s, fd)
                    }
                }
                mut e = secure_wipe(kem, 1216)
                mut e = __release(kem, 1216)
                if r == 0 {
                    mut at = at + secure_want(s)
                    mut e = secure_split(s)
                    mut go = 1
                }
            }
        } else {
            if n >= 18 {
                let len: i64 = __byte_load(p, 0) * 256 + __byte_load(p, 1)
                if len < 16 {
                    mut r = 0 - 2
                } else {
                if n >= len + 2 {
                    mut e = buf_room(out, len)
                    if e == 1 {
                        mut e = secure_open(&s.in_key, s.came, view([u8], 0, 0), p + 2, len, out.ptr + out.len)
                    }
                    if e == 0 {
                        mut r = 0 - 2
                    } else {
                        mut s.came += 1
                        mut s.last_in = __clock_ns()
                        mut out.len += len - 16
                        mut r = r + len - 16
                        mut at = at + len + 2
                        mut go = 1
                    }
                }
                }
            }
        }
    }
    if at > 0 {
        mut e = buf_drop(b, at)
    }
    if r < 0 {
        mut s.state = 3 - s.state
    }
}

// Read what came on the socket fd: how many bytes of text it added to the
// buffer out; -1 when there is none now (wait until more comes; the
// handshake may be done, so look at secure_ready), 0 when the other side
// has closed the connection, -2 when the connection is broken or the
// other side does not have the shared secret.
fn secure_recv(s: *Secure, fd: i64, out: *Buf) (r: i64) {
    let b = &s.got
    let e: i64 = 0
    mut r = 0 - 2
    if s.state < 2 && buf_room(b, 131072) == 1 {
        mut e = net_recv(fd, b.ptr + b.len, 131072)
        if e > 0 {
            mut b.len += e
            mut r = secure_read(s, fd, out)
            if r == 0 {
                mut r = 0 - 1
            }
        } else {
            mut r = 0
            if e < 0 {
                mut r = net_again(e) - 2
            }
        }
    }
}
