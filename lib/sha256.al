// lib/sha256.al: SHA-256 (FIPS 180-4), HMAC-SHA256 (RFC 2104) and
// HKDF-SHA256 (RFC 5869).
//
//   let d: [u8] = make([u8], 32)
//   let e: i64 = sha256(data, d)          // the 32 bytes of the digest
//   let e: i64 = sha256_hex(data, h)      // 64 digits as text
//
// A message in pieces, in a state the caller keeps (sha256_size() bytes;
// nothing is allocated):
//
//   let st: i64 = __alloca(sha256_size())
//   let e: i64 = sha256_init(st)
//   mut e = sha256_add(st, p, n)          // as often as needed
//   mut e = sha256_end(st, out)           // 32 bytes at out
//
// HMAC with a key of any length, in pieces (hmac_sha256_size() bytes) or
// at once, and HKDF:
//
//   mut e = hmac_sha256(key, message, mac)        // 32 bytes into mac
//   mut e = hkdf_sha256(salt, ikm, info, okm)     // okm.len bytes, at most
//                                                 // 8160; 0, or -1
//
// The states of HMAC and HKDF hold keys and are wiped (sha256_wipe) at the
// end.  SHA-256 in pieces, HMAC and HKDF came from the project Links.
//
// Import it as import "lib/sha256.al".

// The library keeps nothing between calls (its constants are written on
// the stack of the call that needs them), so threads hash at the same
// time, each with a state of its own.

fn sha256_k4(k: i64, i: i64, a: i64, b: i64) (r: i64) {
    __mem_store(k + i * 4, ((a >> 32) & 4294967295) | ((a & 4294967295) << 32))
    __mem_store(k + i * 4 + 8, ((b >> 32) & 4294967295) | ((b & 4294967295) << 32))
    mut r = 0
}

// The 64 constants, 4 bytes each, into the 256 bytes at k: two of them in
// each number.
fn sha256_consts(k: i64) (r: i64) {
    mut r = 0
    if k != 0 {
        mut r = sha256_k4(k, 0, 0x428A2F9871374491, 0xB5C0FBCFE9B5DBA5)
        mut r = sha256_k4(k, 4, 0x3956C25B59F111F1, 0x923F82A4AB1C5ED5)
        mut r = sha256_k4(k, 8, 0xD807AA9812835B01, 0x243185BE550C7DC3)
        mut r = sha256_k4(k, 12, 0x72BE5D7480DEB1FE, 0x9BDC06A7C19BF174)
        mut r = sha256_k4(k, 16, 0xE49B69C1EFBE4786, 0x0FC19DC6240CA1CC)
        mut r = sha256_k4(k, 20, 0x2DE92C6F4A7484AA, 0x5CB0A9DC76F988DA)
        mut r = sha256_k4(k, 24, 0x983E5152A831C66D, 0xB00327C8BF597FC7)
        mut r = sha256_k4(k, 28, 0xC6E00BF3D5A79147, 0x06CA635114292967)
        mut r = sha256_k4(k, 32, 0x27B70A852E1B2138, 0x4D2C6DFC53380D13)
        mut r = sha256_k4(k, 36, 0x650A7354766A0ABB, 0x81C2C92E92722C85)
        mut r = sha256_k4(k, 40, 0xA2BFE8A1A81A664B, 0xC24B8B70C76C51A3)
        mut r = sha256_k4(k, 44, 0xD192E819D6990624, 0xF40E3585106AA070)
        mut r = sha256_k4(k, 48, 0x19A4C1161E376C08, 0x2748774C34B0BCB5)
        mut r = sha256_k4(k, 52, 0x391C0CB34ED8AA4A, 0x5B9CCA4F682E6FF3)
        mut r = sha256_k4(k, 56, 0x748F82EE78A5636F, 0x84C878148CC70208)
        mut r = sha256_k4(k, 60, 0x90BEFFFAA4506CEB, 0xBEF9A3F7C67178F2)
    }
}

// x, a number of 32 bits, rotated right by n.
fn sha256_rot(x: i64, n: i64) (r: i64) {
    mut r = ((x >> n) | (x << (32 - n))) & 4294967295
}

// The 64 bytes of p at i go into the state h; w has room for 64 numbers.
// k is the table of sha256_consts.
fn sha256_block(p: [u8], i: i64, h: [u32], w: [u32], k: [u32]) (r: i64) {
    let t: i64 = 0
    while t < 16 {
        let q: i64 = i + t * 4
        mut w[t] = (p[q] << 24) | (p[q + 1] << 16) | (p[q + 2] << 8) | p[q + 3]
        mut t = t + 1
    }
    while t < 64 {
        let x: i64 = w[t - 15]
        let y: i64 = w[t - 2]
        let s0: i64 = sha256_rot(x, 7) ^ sha256_rot(x, 18) ^ (x >> 3)
        let s1: i64 = sha256_rot(y, 17) ^ sha256_rot(y, 19) ^ (y >> 10)
        mut w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & 4294967295
        mut t = t + 1
    }
    let a: i64 = h[0]
    let b: i64 = h[1]
    let c: i64 = h[2]
    let d: i64 = h[3]
    let e: i64 = h[4]
    let f: i64 = h[5]
    let g: i64 = h[6]
    let m: i64 = h[7]
    mut t = 0
    while t < 64 {
        let s1: i64 = sha256_rot(e, 6) ^ sha256_rot(e, 11) ^ sha256_rot(e, 25)
        let ch: i64 = (e & f) ^ ((e ^ 4294967295) & g)
        let t1: i64 = m + s1 + ch + k[t] + w[t]
        let s0: i64 = sha256_rot(a, 2) ^ sha256_rot(a, 13) ^ sha256_rot(a, 22)
        let maj: i64 = (a & b) ^ (a & c) ^ (b & c)
        mut m = g
        mut g = f
        mut f = e
        mut e = (d + t1) & 4294967295
        mut d = c
        mut c = b
        mut b = a
        mut a = (t1 + s0 + maj) & 4294967295
        mut t = t + 1
    }
    mut h[0] = (h[0] + a) & 4294967295
    mut h[1] = (h[1] + b) & 4294967295
    mut h[2] = (h[2] + c) & 4294967295
    mut h[3] = (h[3] + d) & 4294967295
    mut h[4] = (h[4] + e) & 4294967295
    mut h[5] = (h[5] + f) & 4294967295
    mut h[6] = (h[6] + g) & 4294967295
    mut h[7] = (h[7] + m) & 4294967295
    mut r = 0
}

// The state of SHA-256 in pieces, at st:
//   0     8 words of 4 bytes   the hash so far
//   32    64 words of 4 bytes  the schedule
//   288   64 bytes             the block being filled
//   352   a word               the bytes in it
//   360   a word               the bytes taken in all
fn sha256_size() (r: i64) {
    mut r = 368
}

fn sha256_init(st: i64) (r: i64) {
    let h: [u32] = view([u32], st, 8)
    mut h[0] = 0x6A09E667
    mut h[1] = 0xBB67AE85
    mut h[2] = 0x3C6EF372
    mut h[3] = 0xA54FF53A
    mut h[4] = 0x510E527F
    mut h[5] = 0x9B05688C
    mut h[6] = 0x1F83D9AB
    mut h[7] = 0x5BE0CD19
    __mem_store(st + 352, 0)
    __mem_store(st + 360, 0)
    mut r = 0
}

// The n bytes at p, after those that came before.
fn sha256_add(st: i64, p: i64, n: i64) (r: i64) {
    let h: [u32] = view([u32], st, 8)
    let w: [u32] = view([u32], st + 32, 64)
    let blk: [u8] = view([u8], st + 288, 64)
    let kt: i64 = __alloca(256)
    let k: [u32] = view([u32], kt, 64)
    mut r = sha256_consts(kt)
    // how many bytes went in is no secret (the state may hold one)
    let have: i64 = public(__mem_load(st + 352))
    let i: i64 = 0
    __mem_store(st + 360, __mem_load(st + 360) + n)
    while i < n {
        if have == 0 && n - i >= 64 {
            mut r = sha256_block(view([u8], p + i, 64), 0, h, w, k)
            mut i = i + 64
        } else {
            mut blk[have] = __byte_load(p, i)
            mut have = have + 1
            mut i = i + 1
            if have == 64 {
                mut r = sha256_block(blk, 0, h, w, k)
                mut have = 0
            }
        }
    }
    __mem_store(st + 352, have)
    mut r = 0
}

// The 32 bytes of the digest at out.  The state is used up.
fn sha256_end(st: i64, out: i64) (r: i64) {
    let h: [u32] = view([u32], st, 8)
    let w: [u32] = view([u32], st + 32, 64)
    let blk: [u8] = view([u8], st + 288, 64)
    let kt: i64 = __alloca(256)
    let k: [u32] = view([u32], kt, 64)
    mut r = sha256_consts(kt)
    let bits: i64 = public(__mem_load(st + 360)) * 8
    let have: i64 = public(__mem_load(st + 352))
    mut blk[have] = 128
    mut have = have + 1
    if have > 56 {
        while have < 64 {
            mut blk[have] = 0
            mut have = have + 1
        }
        mut r = sha256_block(blk, 0, h, w, k)
        mut have = 0
    }
    while have < 56 {
        mut blk[have] = 0
        mut have = have + 1
    }
    for b in 0..8 {
        mut blk[56 + b] = (bits >> (56 - 8 * b)) & 255
    }
    mut r = sha256_block(blk, 0, h, w, k)
    for i in 0..32 {
        __byte_store(out, i, (h[i / 4] >> (24 - (i & 3) * 8)) & 255)
    }
    mut r = 0
}

// The digest of s into the 32 bytes of out.
fn sha256(s: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(368)
    mut r = sha256_init(st)
    mut r = sha256_add(st, s.ptr, s.len)
    mut r = sha256_end(st, out.ptr)
}

// The digest of s as 64 digits (0-9, a-f) into out.
fn sha256_hex(s: [u8], out: [u8]) (r: i64) {
    let i: i64 = 31
    mut r = sha256(s, out)
    // from the end, so that no byte is overwritten before it is read
    while i >= 0 {
        let v: i64 = out[i]
        let hi: i64 = v >> 4
        let lo: i64 = v & 15
        // 39 more from a on: no division, no branch (the digest may be
        // of a secret)
        mut hi = hi + 48 + (((9 - hi) >> 63) & 39)
        mut lo = lo + 48 + (((9 - lo) >> 63) & 39)
        mut out[i * 2] = hi
        mut out[i * 2 + 1] = lo
        mut i = i - 1
    }
    mut r = 64
}

// n zero bytes at p, for keys that are no longer needed.
fn sha256_wipe(p: i64, n: i64) (r: i64) {
    for i in 0..n {
        __byte_store(p, i, 0)
    }
    mut r = 0
}

// === HMAC and HKDF ===

// The state of HMAC-SHA256: that of the inner hash, then that of the outer
// one.
fn hmac_sha256_size() (r: i64) {
    mut r = 736
}

// A state for the key of kn bytes at key (any length; a longer key than 64
// bytes is hashed first).
fn hmac_sha256_init(st: i64, key: i64, kn: i64) (r: i64) {
    let k: i64 = __alloca(64)
    let pad: i64 = __alloca(64)
    mut r = sha256_wipe(k, 64)
    if kn > 64 {
        mut r = sha256_init(st)
        mut r = sha256_add(st, key, kn)
        mut r = sha256_end(st, k)
    } else {
        for i in 0..kn {
            __byte_store(k, i, __byte_load(key, i))
        }
    }
    for i in 0..64 {
        __byte_store(pad, i, __byte_load(k, i) ^ 54)
    }
    mut r = sha256_init(st)
    mut r = sha256_add(st, pad, 64)
    for i in 0..64 {
        __byte_store(pad, i, __byte_load(k, i) ^ 92)
    }
    mut r = sha256_init(st + 368)
    mut r = sha256_add(st + 368, pad, 64)
    mut r = sha256_wipe(k, 64)
    mut r = sha256_wipe(pad, 64)
}

fn hmac_sha256_add(st: i64, p: i64, n: i64) (r: i64) {
    mut r = sha256_add(st, p, n)
}

// The 32 bytes of the code at out; the state is wiped.
fn hmac_sha256_end(st: i64, out: i64) (r: i64) {
    let inner: i64 = __alloca(32)
    mut r = sha256_end(st, inner)
    mut r = sha256_add(st + 368, inner, 32)
    mut r = sha256_end(st + 368, out)
    mut r = sha256_wipe(st, 736)
    mut r = sha256_wipe(inner, 32)
}

// The code of message under key into the 32 bytes of out.
fn hmac_sha256(key: [u8], message: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(736)
    mut r = hmac_sha256_init(st, key.ptr, key.len)
    mut r = hmac_sha256_add(st, message.ptr, message.len)
    mut r = hmac_sha256_end(st, out.ptr)
}

// HKDF-SHA256 (RFC 5869): out.len bytes of key from the secret ikm, with
// salt (an empty salt is 32 zero bytes, as the RFC says) and info.  0, or
// -1 for more than 255 * 32 bytes.
fn hkdf_sha256(salt: [u8], ikm: [u8], info: [u8], out: [u8]) (r: i64) {
    let prk: i64 = __alloca(32)
    let t: i64 = __alloca(32)
    let one: i64 = __alloca(8)
    let st: i64 = __alloca(736)
    let done: i64 = 0
    let i: i64 = 1
    mut r = 0 - 1
    if out.len <= 8160 {
        // extract: PRK = HMAC(salt, IKM); expand: T(i) = HMAC(PRK, T(i - 1)
        // || info || i)
        mut r = hmac_sha256_init(st, salt.ptr, salt.len)
        mut r = hmac_sha256_add(st, ikm.ptr, ikm.len)
        mut r = hmac_sha256_end(st, prk)
        while done < out.len {
            mut r = hmac_sha256_init(st, prk, 32)
            if i > 1 {
                mut r = hmac_sha256_add(st, t, 32)
            }
            mut r = hmac_sha256_add(st, info.ptr, info.len)
            __byte_store(one, 0, i)
            mut r = hmac_sha256_add(st, one, 1)
            mut r = hmac_sha256_end(st, t)
            let k: i64 = 32
            if out.len - done < 32 {
                mut k = out.len - done
            }
            for j in 0..k {
                mut out[done + j] = __byte_load(t, j)
            }
            mut done = done + k
            mut i = i + 1
        }
        mut r = sha256_wipe(prk, 32)
        mut r = sha256_wipe(t, 32)
        mut r = 0
    }
}
