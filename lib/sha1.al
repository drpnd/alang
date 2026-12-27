// lib/sha1.al: SHA-1 (FIPS 180-4) and HMAC-SHA1 (RFC 2104), for the
// protocols that still name them: the one-time passwords of HOTP and
// TOTP (lib/totp.al), whose apps use HMAC-SHA1 unless told otherwise.
// SHA-1 is broken for collisions (two inputs with one digest can be
// made); HMAC-SHA1 is not, as it does not rest on that.  Do not use
// SHA-1 for anything new: lib/sha256.al.
//
//   let d: [u8] = make([u8], 20)
//   let e: i64 = sha1(data, d)            // the 20 bytes of the digest
//   mut e = hmac_sha1(key, message, mac)  // the 20 bytes of HMAC-SHA1
//
// A message in pieces, in a state the caller keeps (sha1_size() bytes;
// nothing is allocated):
//
//   let st: i64 = __alloca(sha1_size())
//   let e: i64 = sha1_init(st)
//   mut e = sha1_add(st, p, n)            // as often as needed
//   mut e = sha1_end(st, out)             // 20 bytes at out
//
// hmac_sha1_init(st, key, kn) (a state of hmac_sha1_size() bytes),
// hmac_sha1_add and hmac_sha1_end give HMAC-SHA1 in pieces, with a key of
// any length; its state holds the key and is wiped at the end.  The
// library keeps nothing between calls, so threads hash at the same time,
// each with a state of its own, and the time does not depend on the
// bytes of the key or of the message.
//
// Import it as import "lib/sha1.al".

// x, a number of 32 bits, rotated left by n.
fn sha1_rol(x: i64, n: i64) (r: i64) {
    mut r = ((x << n) | (x >> (32 - n))) & 4294967295
}

// The 64 bytes of p go into the state h; w has room for 80 numbers.
fn sha1_block(p: [u8], h: [u32], w: [u32]) (r: i64) {
    for t in 0..16 {
        let q: i64 = t * 4
        mut w[t] = (p[q] << 24) | (p[q + 1] << 16) | (p[q + 2] << 8) | p[q + 3]
    }
    for t in 16..80 {
        mut w[t] = sha1_rol(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16], 1)
    }
    let a: i64 = h[0]
    let b: i64 = h[1]
    let c: i64 = h[2]
    let d: i64 = h[3]
    let e: i64 = h[4]
    for t in 0..80 {
        // the function and the constant of the round go by t alone
        let f: i64 = b ^ c ^ d
        let k: i64 = 0xCA62C1D6
        if t < 20 {
            mut f = (b & c) | ((b ^ 4294967295) & d)
            mut k = 0x5A827999
        } else if t < 40 {
            mut k = 0x6ED9EBA1
        } else if t < 60 {
            mut f = (b & c) | (b & d) | (c & d)
            mut k = 0x8F1BBCDC
        }
        let x: i64 = (sha1_rol(a, 5) + f + e + k + w[t]) & 4294967295
        mut e = d
        mut d = c
        mut c = sha1_rol(b, 30)
        mut b = a
        mut a = x
    }
    mut h[0] = (h[0] + a) & 4294967295
    mut h[1] = (h[1] + b) & 4294967295
    mut h[2] = (h[2] + c) & 4294967295
    mut h[3] = (h[3] + d) & 4294967295
    mut h[4] = (h[4] + e) & 4294967295
    mut r = 0
}

// The state of SHA-1 in pieces, at st:
//   0     5 words of 4 bytes   the hash so far
//   32    80 words of 4 bytes  the schedule
//   352   64 bytes             the block being filled
//   416   a word               the bytes in it
//   424   a word               the bytes taken in all
fn sha1_size() (r: i64) {
    mut r = 432
}

fn sha1_init(st: i64) (r: i64) {
    let h: [u32] = view([u32], st, 5)
    mut h[0] = 0x67452301
    mut h[1] = 0xEFCDAB89
    mut h[2] = 0x98BADCFE
    mut h[3] = 0x10325476
    mut h[4] = 0xC3D2E1F0
    __mem_store(st + 416, 0)
    __mem_store(st + 424, 0)
    mut r = 0
}

// The n bytes at p, after those that came before.
fn sha1_add(st: i64, p: i64, n: i64) (r: i64) {
    let h: [u32] = view([u32], st, 5)
    let w: [u32] = view([u32], st + 32, 80)
    let blk: [u8] = view([u8], st + 352, 64)
    // how many bytes went in is no secret (the state may hold one)
    let have: i64 = public(__mem_load(st + 416))
    let i: i64 = 0
    mut r = 0
    __mem_store(st + 424, __mem_load(st + 424) + n)
    while i < n {
        if have == 0 && n - i >= 64 {
            mut r = sha1_block(view([u8], p + i, 64), h, w)
            mut i = i + 64
        } else {
            mut blk[have] = __byte_load(p, i)
            mut have = have + 1
            mut i = i + 1
            if have == 64 {
                mut r = sha1_block(blk, h, w)
                mut have = 0
            }
        }
    }
    __mem_store(st + 416, have)
    mut r = 0
}

// The 20 bytes of the digest at out.  The state is used up.
fn sha1_end(st: i64, out: i64) (r: i64) {
    let h: [u32] = view([u32], st, 5)
    let w: [u32] = view([u32], st + 32, 80)
    let blk: [u8] = view([u8], st + 352, 64)
    let bits: i64 = public(__mem_load(st + 424)) * 8
    let have: i64 = public(__mem_load(st + 416))
    mut r = 0
    mut blk[have] = 128
    mut have = have + 1
    if have > 56 {
        while have < 64 {
            mut blk[have] = 0
            mut have = have + 1
        }
        mut r = sha1_block(blk, h, w)
        mut have = 0
    }
    while have < 56 {
        mut blk[have] = 0
        mut have = have + 1
    }
    for b in 0..8 {
        mut blk[56 + b] = (bits >> (56 - 8 * b)) & 255
    }
    mut r = sha1_block(blk, h, w)
    for i in 0..20 {
        __byte_store(out, i, (h[i / 4] >> (24 - (i & 3) * 8)) & 255)
    }
    mut r = 0
}

// The digest of s into the 20 bytes of out.
fn sha1(s: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(432)
    mut r = sha1_init(st)
    mut r = sha1_add(st, s.ptr, s.len)
    mut r = sha1_end(st, out.ptr)
}

// n zero bytes at p, for keys that are no longer needed.
fn sha1_wipe(p: i64, n: i64) (r: i64) {
    for i in 0..n {
        __byte_store(p, i, 0)
    }
    mut r = 0
}

// === HMAC ===

// The state of HMAC-SHA1: that of the inner hash, then that of the outer
// one.
fn hmac_sha1_size() (r: i64) {
    mut r = 864
}

// A state for the key of kn bytes at key (any length; a longer key than 64
// bytes is hashed first).
fn hmac_sha1_init(st: i64, key: i64, kn: i64) (r: i64) {
    let k: i64 = __alloca(64)
    let pad: i64 = __alloca(64)
    mut r = sha1_wipe(k, 64)
    if kn > 64 {
        mut r = sha1_init(st)
        mut r = sha1_add(st, key, kn)
        mut r = sha1_end(st, k)
    } else {
        for i in 0..kn {
            __byte_store(k, i, __byte_load(key, i))
        }
    }
    for i in 0..64 {
        __byte_store(pad, i, __byte_load(k, i) ^ 54)
    }
    mut r = sha1_init(st)
    mut r = sha1_add(st, pad, 64)
    for i in 0..64 {
        __byte_store(pad, i, __byte_load(k, i) ^ 92)
    }
    mut r = sha1_init(st + 432)
    mut r = sha1_add(st + 432, pad, 64)
    mut r = sha1_wipe(k, 64)
    mut r = sha1_wipe(pad, 64)
}

fn hmac_sha1_add(st: i64, p: i64, n: i64) (r: i64) {
    mut r = sha1_add(st, p, n)
}

// The 20 bytes of the code at out; the state is wiped.
fn hmac_sha1_end(st: i64, out: i64) (r: i64) {
    let inner: i64 = __alloca(20)
    mut r = sha1_end(st, inner)
    mut r = sha1_add(st + 432, inner, 20)
    mut r = sha1_end(st + 432, out)
    mut r = sha1_wipe(st, 864)
    mut r = sha1_wipe(inner, 20)
}

// The code of message under key into the 20 bytes of out.
fn hmac_sha1(key: [u8], message: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(864)
    mut r = hmac_sha1_init(st, key.ptr, key.len)
    mut r = hmac_sha1_add(st, message.ptr, message.len)
    mut r = hmac_sha1_end(st, out.ptr)
}
