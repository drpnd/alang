// lib/sha256.al: SHA-256 (FIPS 180-4).
//
//   let d: [u8] = make([u8], 32)
//   let e: i64 = sha256(data, d)          // the 32 bytes of the digest
//   let e: i64 = sha256_hex(data, h)      // 64 digits as text
//
// Import it as import "lib/sha256.al".

let g_sha256_k: i64 = 0     // the 64 constants, 4 bytes each

fn sha256_k4(i: i64, a: i64, b: i64) (r: i64) {
    __mem_store(g_sha256_k + i * 4, ((a >> 32) & 4294967295) | ((a & 4294967295) << 32))
    __mem_store(g_sha256_k + i * 4 + 8, ((b >> 32) & 4294967295) | ((b & 4294967295) << 32))
    mut r = 0
}

// The constants, the first time: two of them in each number.
fn sha256_setup() (r: i64) {
    mut r = 0
    if g_sha256_k == 0 {
        mut g_sha256_k = __malloc(256)
        mut r = sha256_k4(0, 0x428A2F9871374491, 0xB5C0FBCFE9B5DBA5)
        mut r = sha256_k4(4, 0x3956C25B59F111F1, 0x923F82A4AB1C5ED5)
        mut r = sha256_k4(8, 0xD807AA9812835B01, 0x243185BE550C7DC3)
        mut r = sha256_k4(12, 0x72BE5D7480DEB1FE, 0x9BDC06A7C19BF174)
        mut r = sha256_k4(16, 0xE49B69C1EFBE4786, 0x0FC19DC6240CA1CC)
        mut r = sha256_k4(20, 0x2DE92C6F4A7484AA, 0x5CB0A9DC76F988DA)
        mut r = sha256_k4(24, 0x983E5152A831C66D, 0xB00327C8BF597FC7)
        mut r = sha256_k4(28, 0xC6E00BF3D5A79147, 0x06CA635114292967)
        mut r = sha256_k4(32, 0x27B70A852E1B2138, 0x4D2C6DFC53380D13)
        mut r = sha256_k4(36, 0x650A7354766A0ABB, 0x81C2C92E92722C85)
        mut r = sha256_k4(40, 0xA2BFE8A1A81A664B, 0xC24B8B70C76C51A3)
        mut r = sha256_k4(44, 0xD192E819D6990624, 0xF40E3585106AA070)
        mut r = sha256_k4(48, 0x19A4C1161E376C08, 0x2748774C34B0BCB5)
        mut r = sha256_k4(52, 0x391C0CB34ED8AA4A, 0x5B9CCA4F682E6FF3)
        mut r = sha256_k4(56, 0x748F82EE78A5636F, 0x84C878148CC70208)
        mut r = sha256_k4(60, 0x90BEFFFAA4506CEB, 0xBEF9A3F7C67178F2)
    }
}

// x, a number of 32 bits, rotated right by n.
fn sha256_rot(x: i64, n: i64) (r: i64) {
    mut r = ((x >> n) | (x << (32 - n))) & 4294967295
}

// The 64 bytes of p at i go into the state h; w has room for 64 numbers.
fn sha256_block(p: [u8], i: i64, h: [u32], w: [u32]) (r: i64) {
    let k: [u32] = view([u32], g_sha256_k, 64)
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

// The digest of s into the 32 bytes of out.
fn sha256(s: [u8], out: [u8]) (r: i64) {
    let mem: i64 = __malloc(448)
    let h: [u32] = view([u32], mem, 8)
    let w: [u32] = view([u32], mem + 32, 64)
    let end: [u8] = view([u8], mem + 288, 128)
    let i: i64 = 0
    let n: i64 = 0
    mut r = sha256_setup()
    mut h[0] = 0x6A09E667
    mut h[1] = 0xBB67AE85
    mut h[2] = 0x3C6EF372
    mut h[3] = 0xA54FF53A
    mut h[4] = 0x510E527F
    mut h[5] = 0x9B05688C
    mut h[6] = 0x1F83D9AB
    mut h[7] = 0x5BE0CD19
    while i + 64 <= s.len {
        mut r = sha256_block(s, i, h, w)
        mut i = i + 64
    }
    // the rest, the bit 1, zeros, and the length in bits
    while i < s.len {
        mut end[n] = s[i]
        mut n = n + 1
        mut i = i + 1
    }
    mut end[n] = 128
    let size: i64 = 64
    if n >= 56 {
        mut size = 128
    }
    mut i = 0
    while i < 8 {
        mut end[size - 1 - i] = ((s.len * 8) >> (i * 8)) & 255
        mut i = i + 1
    }
    mut r = sha256_block(end, 0, h, w)
    if size == 128 {
        mut r = sha256_block(end, 64, h, w)
    }
    mut i = 0
    while i < 32 {
        mut out[i] = (h[i / 4] >> (24 - (i & 3) * 8)) & 255
        mut i = i + 1
    }
    mut r = __release(mem, 448)
    mut r = 0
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
        mut hi = hi + 48 + (hi / 10) * 39
        mut lo = lo + 48 + (lo / 10) * 39
        mut out[i * 2] = hi
        mut out[i * 2 + 1] = lo
        mut i = i - 1
    }
    mut r = 64
}
