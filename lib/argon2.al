// lib/argon2.al: Argon2id (RFC 9106, version 0x13), which stretches a
// password into a key with as much memory as the caller says, so that
// each guess of the password needs that memory too.
//
//   let work: [u8] = make([u8], argon2_work(m, p))    // m KiB, about
//   let e: i64 = argon2id(tag, pass, salt, secret, ad, m, t, p, work)
//   free(work)
//
// tag gets tag.len bytes (4 or more; 32 for a key), from the password, the
// salt (8 bytes or more; 16 random bytes), a secret and associated data
// (both may be empty), with m KiB of memory (8 p or more), t passes and p
// lanes.  0, or a negative number when a parameter is outside the bounds
// of the RFC or work is too short: -1 the tag, -2 the salt, -3 p, -4 m, -5
// t, -6 work, -7 an input of 4 GiB or more.  RFC 9106 recommends m = 2 GiB
// with t = 1, or m = 64 MiB with t = 3, and p = 4.
//
// The caller gives the memory (argon2_work(m, p) bytes: 1024 for each of
// the 4 p floor(m / 4 p) blocks; 0 for an m or p that is not right), so a
// program decides what happens when there is none; argon2id wipes it
// before it returns.  The lanes are computed one after the other, so the
// tag and the time are the same on every target, the web included (p
// changes the tag, not the speed).
//
// The password, the secret and the tag are marked secret, and the
// compiler checks the time (SYNTAX.md, "Secrets and time").  One step is
// public by design: after the first half of the first pass Argon2id
// chooses the block it reads next by the data of the block before (RFC
// 9106, section 3.4), which is what makes it cost memory; the first half
// chooses them by a counter, so that what the cache shows there says
// nothing of the password.
//
// Import it as import "lib/argon2.al" (it imports lib/blake2b.al).

import "lib/blake2b.al"

// The bytes of work for m KiB and p lanes, or 0 when m or p is not right.
fn argon2_work(m: i64, p: i64) (r: i64) {
    mut r = 0
    if p >= 1 && p <= 16777215 && m >= 8 * p && m <= 4294967295 {
        mut r = 4 * p * (m / (4 * p)) * 1024
    }
}

// The compression G of Argon2 (RFC 9106, 3.5): out = P(x xor y) xor x xor
// y, and with keep -1 also xor what out held (the passes after the first);
// blocks of 128 words, t a scratch block.  out may be y.  P is the round of
// BLAKE2b with multiplications (BlaMka), on the eight rows of 16 words and
// then on the eight columns of pairs of words.  The time does not depend
// on the numbers.
//
// A round is eight quarter rounds, each on four words a, b, c, d, so that
// few values are in use at once (x86-64 has six registers for them): once
// for the rows, once more with the places of the columns.  The blocks are
// added (xor) eight words of 32 bits at a time: out, x, y and t32 are the
// blocks as 256 such words, t is the block of t32 as 128 words of 64 bits.
kernel fn argon2_g(out: [u32], x: [u32], y: [u32], t32: [u32], t: [i64], keep: i64) (r: i64) {
    let i: i64 = 0
    if keep == 0 {
        while i + 8 <= x.len && i + 8 <= y.len && i + 8 <= t32.len && i + 8 <= out.len {
            let v: i32x8 = load(i32x8, x, i) ^ load(i32x8, y, i)
            store(t32, i, v)
            store(out, i, v)
            mut i = i + 8
        }
    } else {
        while i + 8 <= x.len && i + 8 <= y.len && i + 8 <= t32.len && i + 8 <= out.len {
            let w: i32x8 = load(i32x8, x, i) ^ load(i32x8, y, i)
            store(t32, i, w)
            store(out, i, load(i32x8, out, i) ^ w)
            mut i = i + 8
        }
    }
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    // the rows: the 16 words from o on
    let o: i64 = 0
    while o + 16 <= t.len {
        mut a = t[o + 0]
        mut b = t[o + 4]
        mut c = t[o + 8]
        mut d = t[o + 12]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 0] = a
        mut t[o + 4] = b
        mut t[o + 8] = c
        mut t[o + 12] = d
        mut a = t[o + 1]
        mut b = t[o + 5]
        mut c = t[o + 9]
        mut d = t[o + 13]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 1] = a
        mut t[o + 5] = b
        mut t[o + 9] = c
        mut t[o + 13] = d
        mut a = t[o + 2]
        mut b = t[o + 6]
        mut c = t[o + 10]
        mut d = t[o + 14]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 2] = a
        mut t[o + 6] = b
        mut t[o + 10] = c
        mut t[o + 14] = d
        mut a = t[o + 3]
        mut b = t[o + 7]
        mut c = t[o + 11]
        mut d = t[o + 15]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 3] = a
        mut t[o + 7] = b
        mut t[o + 11] = c
        mut t[o + 15] = d
        mut a = t[o + 0]
        mut b = t[o + 5]
        mut c = t[o + 10]
        mut d = t[o + 15]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 0] = a
        mut t[o + 5] = b
        mut t[o + 10] = c
        mut t[o + 15] = d
        mut a = t[o + 1]
        mut b = t[o + 6]
        mut c = t[o + 11]
        mut d = t[o + 12]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 1] = a
        mut t[o + 6] = b
        mut t[o + 11] = c
        mut t[o + 12] = d
        mut a = t[o + 2]
        mut b = t[o + 7]
        mut c = t[o + 8]
        mut d = t[o + 13]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 2] = a
        mut t[o + 7] = b
        mut t[o + 8] = c
        mut t[o + 13] = d
        mut a = t[o + 3]
        mut b = t[o + 4]
        mut c = t[o + 9]
        mut d = t[o + 14]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 3] = a
        mut t[o + 4] = b
        mut t[o + 9] = c
        mut t[o + 14] = d
        mut o = o + 16
    }
    // the columns: word w of a round is at 16 (w / 2) + w % 2 from o on
    mut o = 0
    while o + 114 <= t.len {
        mut a = t[o + 0]
        mut b = t[o + 32]
        mut c = t[o + 64]
        mut d = t[o + 96]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 0] = a
        mut t[o + 32] = b
        mut t[o + 64] = c
        mut t[o + 96] = d
        mut a = t[o + 1]
        mut b = t[o + 33]
        mut c = t[o + 65]
        mut d = t[o + 97]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 1] = a
        mut t[o + 33] = b
        mut t[o + 65] = c
        mut t[o + 97] = d
        mut a = t[o + 16]
        mut b = t[o + 48]
        mut c = t[o + 80]
        mut d = t[o + 112]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 16] = a
        mut t[o + 48] = b
        mut t[o + 80] = c
        mut t[o + 112] = d
        mut a = t[o + 17]
        mut b = t[o + 49]
        mut c = t[o + 81]
        mut d = t[o + 113]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 17] = a
        mut t[o + 49] = b
        mut t[o + 81] = c
        mut t[o + 113] = d
        mut a = t[o + 0]
        mut b = t[o + 33]
        mut c = t[o + 80]
        mut d = t[o + 113]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 0] = a
        mut t[o + 33] = b
        mut t[o + 80] = c
        mut t[o + 113] = d
        mut a = t[o + 1]
        mut b = t[o + 48]
        mut c = t[o + 81]
        mut d = t[o + 96]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 1] = a
        mut t[o + 48] = b
        mut t[o + 81] = c
        mut t[o + 96] = d
        mut a = t[o + 16]
        mut b = t[o + 49]
        mut c = t[o + 64]
        mut d = t[o + 97]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 16] = a
        mut t[o + 49] = b
        mut t[o + 64] = c
        mut t[o + 97] = d
        mut a = t[o + 17]
        mut b = t[o + 32]
        mut c = t[o + 65]
        mut d = t[o + 112]
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 32) & 0xffffffff) | (d << 32)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 24) & 0xffffffffff) | (b << 40)
        mut a = a + b + (((a & 4294967295) * (b & 4294967295)) << 1)
        mut d = d ^ a
        mut d = ((d >> 16) & 0xffffffffffff) | (d << 48)
        mut c = c + d + (((c & 4294967295) * (d & 4294967295)) << 1)
        mut b = b ^ c
        mut b = ((b >> 63) & 0x1) | (b << 1)
        mut t[o + 17] = a
        mut t[o + 32] = b
        mut t[o + 65] = c
        mut t[o + 112] = d
        mut o = o + 2
    }
    mut i = 0
    while i + 8 <= t32.len && i + 8 <= out.len {
        store(out, i, load(i32x8, out, i) ^ load(i32x8, t32, i))
        mut i = i + 8
    }
    mut r = 0
}

// Zeros over b.
kernel fn argon2_zero(b: [i64]) (r: i64) {
    let i: i64 = 0
    while i < b.len {
        mut b[i] = 0
        mut i = i + 1
    }
    mut r = 0
}

// The number v as 4 bytes, little-endian, at p.
fn argon2_le32(p: i64, v: i64) (r: i64) {
    __byte_store(p, 0, v & 255)
    __byte_store(p, 1, (v >> 8) & 255)
    __byte_store(p, 2, (v >> 16) & 255)
    __byte_store(p, 3, (v >> 24) & 255)
    mut r = 0
}

// The number v into the hash st, as 4 bytes.
fn argon2_add32(st: i64, v: i64) (r: i64) {
    let w: i64 = __alloca(8)
    mut r = argon2_le32(w, v)
    mut r = blake2b_add(st, w, 4)
}

// The hash H' of n bytes (RFC 9106, 3.3) of the an bytes at a, to out:
// BLAKE2b of the length and the bytes, and for more than 64 bytes a chain
// of hashes of 64 bytes, of each of which 32 go out.
fn argon2_hprime(out: i64, n: i64, a: i64, an: i64) (r: i64) {
    let st: i64 = __alloca(216)
    if n <= 64 {
        mut r = blake2b_init(st, n, 0, 0)
        mut r = argon2_add32(st, n)
        mut r = blake2b_add(st, a, an)
        mut r = blake2b_end(st, out)
    } else {
        let v: i64 = __alloca(64)
        let rounds: i64 = (n + 31) / 32 - 2
        mut r = blake2b_init(st, 64, 0, 0)
        mut r = argon2_add32(st, n)
        mut r = blake2b_add(st, a, an)
        mut r = blake2b_end(st, v)
        for i in 0..rounds {
            if i > 0 {
                mut r = blake2b_init(st, 64, 0, 0)
                mut r = blake2b_add(st, v, 64)
                mut r = blake2b_end(st, v)
            }
            for k in 0..4 {
                __mem_store(out + 32 * i + 8 * k, __mem_load(v + 8 * k))
            }
        }
        mut r = blake2b_init(st, n - 32 * rounds, 0, 0)
        mut r = blake2b_add(st, v, 64)
        mut r = blake2b_end(st, out + 32 * rounds)
        for k in 0..8 {
            __mem_store(v + 8 * k, 0)
        }
    }
    mut r = 0
}

// Argon2id: tag.len bytes into tag from the password pass, the salt, a
// secret and associated data (both may be empty), with m KiB of memory, t
// passes and p lanes, in the memory work (argon2_work(m, p) bytes or
// more), which is wiped at the end.  0, or -1 a tag below 4 bytes, -2 a
// salt below 8, -3 p below 1 (or above 2^24 - 1), -4 m below 8 p (or
// above 2^32 - 1), -5 t below 1 (or above 2^32 - 1), -6 work too short, -7
// an input of 4 GiB or more.
fn argon2id(tag: [u8], pass: [u8], salt: [u8], secret: [u8], ad: [u8], m: i64, t: i64, p: i64, work: [u8]) (r: i64) secret pass, secret, tag {
    mut r = 0 - 1
    if tag.len < 4 { return }
    mut r = 0 - 2
    if salt.len < 8 { return }
    mut r = 0 - 3
    if p < 1 || p > 16777215 { return }
    mut r = 0 - 4
    if m < 8 * p || m > 4294967295 { return }
    mut r = 0 - 5
    if t < 1 || t > 4294967295 { return }
    mut r = 0 - 6
    if work.len < argon2_work(m, p) { return }
    mut r = 0 - 7
    if tag.len > 4294967295 || pass.len > 4294967295 || salt.len > 4294967295 || secret.len > 4294967295 || ad.len > 4294967295 { return }
    let mm: i64 = 4 * p * (m / (4 * p))     // m': blocks
    let q: i64 = mm / p                     // the columns of a lane
    let seg: i64 = q / 4                    // the columns of a segment
    let b: [i64] = view([i64], work.ptr, mm * 128)
    // H0: the parameters and the inputs, each with its length
    let st: i64 = __alloca(216)
    let h0: i64 = __alloca(72)
    let e: i64 = blake2b_init(st, 64, 0, 0)
    mut e = argon2_add32(st, p)
    mut e = argon2_add32(st, tag.len)
    mut e = argon2_add32(st, m)
    mut e = argon2_add32(st, t)
    mut e = argon2_add32(st, 0x13)
    mut e = argon2_add32(st, 2)
    mut e = argon2_add32(st, pass.len)
    mut e = blake2b_add(st, pass.ptr, pass.len)
    mut e = argon2_add32(st, salt.len)
    mut e = blake2b_add(st, salt.ptr, salt.len)
    mut e = argon2_add32(st, secret.len)
    mut e = blake2b_add(st, secret.ptr, secret.len)
    mut e = argon2_add32(st, ad.len)
    mut e = blake2b_add(st, ad.ptr, ad.len)
    mut e = blake2b_end(st, h0)
    // the first two blocks of every lane
    for l in 0..p {
        mut e = argon2_le32(h0 + 64, 0)
        mut e = argon2_le32(h0 + 68, l)
        mut e = argon2_hprime(work.ptr + l * q * 1024, 1024, h0, 72)
        mut e = argon2_le32(h0 + 64, 1)
        mut e = argon2_hprime(work.ptr + (l * q + 1) * 1024, 1024, h0, 72)
    }
    // blocks of the stack: for the addresses of the first half of the
    // first pass (zero, input, addr and their scratch, which hold no
    // secret), and the scratch of the other blocks
    let zero: [i64] = view([i64], __alloca(1024), 128)
    let input: [i64] = view([i64], __alloca(1024), 128)
    let addr: [i64] = view([i64], __alloca(1024), 128)
    let ta: [i64] = view([i64], __alloca(1024), 128)
    let ts: [i64] = view([i64], __alloca(1024), 128)
    // the same blocks as words of 32 bits, for argon2_g
    let zero32: [u32] = view([u32], zero.ptr, 256)
    let input32: [u32] = view([u32], input.ptr, 256)
    let addr32: [u32] = view([u32], addr.ptr, 256)
    let ta32: [u32] = view([u32], ta.ptr, 256)
    let ts32: [u32] = view([u32], ts.ptr, 256)
    mut e = argon2_zero(zero)
    mut e = argon2_zero(input)
    for pass_no in 0..t {
        for s in 0..4 {
            for l in 0..p {
                let independent: bool = pass_no == 0 && s < 2
                let counter: i64 = 0
                let fresh: bool = true
                let k: i64 = 0
                if pass_no == 0 && s == 0 { mut k = 2 }
                let keep: i64 = 0
                if pass_no > 0 { mut keep = 0 - 1 }
                while k < seg {
                    let j: i64 = s * seg + k
                    let before: i64 = j - 1
                    if j == 0 { mut before = q - 1 }
                    let prev: i64 = (l * q + before) * 128
                    let pseudo: i64 = 0
                    if independent {
                        // 128 addresses from a counter: G(0, G(0, input))
                        if fresh || k % 128 == 0 {
                            mut counter = counter + 1
                            mut input[0] = pass_no
                            mut input[1] = l
                            mut input[2] = s
                            mut input[3] = mm
                            mut input[4] = t
                            mut input[5] = 2
                            mut input[6] = counter
                            mut e = argon2_g(addr32, zero32, input32, ta32, ta, 0)
                            mut e = argon2_g(addr32, zero32, addr32, ta32, ta, 0)
                            mut fresh = false
                        }
                        mut pseudo = addr[k % 128]
                    } else {
                        // public by design: from here on Argon2id chooses
                        // the block to read by the data of the block
                        // before it (RFC 9106, section 3.4); that the
                        // choice cannot be known ahead is what makes a
                        // guess cost the whole memory
                        mut pseudo = public(b[prev])
                    }
                    let j1: i64 = pseudo & 4294967295
                    let j2: i64 = (pseudo >> 32) & 4294967295
                    // the lane, and how many blocks of it may be read
                    let rl: i64 = l
                    if pass_no != 0 || s != 0 { mut rl = j2 % p }
                    let area: i64 = 0
                    if pass_no == 0 {
                        if rl == l {
                            mut area = j - 1
                        } else {
                            mut area = s * seg
                            if k == 0 { mut area = area - 1 }
                        }
                    } else {
                        if rl == l {
                            mut area = q - seg + k - 1
                        } else {
                            mut area = q - seg
                            if k == 0 { mut area = area - 1 }
                        }
                    }
                    // nearer blocks more often: area - 1 - area j1^2 / 2^64
                    let x: i64 = ((j1 * j1) >> 32) & 4294967295
                    let rel: i64 = area - 1 - (((area * x) >> 32) & 4294967295)
                    let first: i64 = 0
                    if pass_no != 0 && s != 3 { mut first = (s + 1) * seg }
                    let ref: i64 = (rl * q + (first + rel) % q) * 1024
                    let cur: i64 = (l * q + j) * 1024
                    mut e = argon2_g(view([u32], work.ptr + cur, 256), view([u32], work.ptr + prev * 8, 256), view([u32], work.ptr + ref, 256), ts32, ts, keep)
                    mut k = k + 1
                }
            }
        }
    }
    // the tag: H' of the last blocks of the lanes, xored
    for i in 0..128 {
        let c: i64 = 0
        for l in 0..p {
            mut c = c ^ b[(l * q + q - 1) * 128 + i]
        }
        mut ts[i] = c
    }
    mut e = argon2_hprime(tag.ptr, tag.len, ts.ptr, 1024)
    mut e = argon2_zero(b)
    mut e = argon2_zero(ts)
    for i in 0..9 {
        __mem_store(h0 + i * 8, 0)
    }
    mut r = 0
}
