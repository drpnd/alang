// lib/sha512.al: SHA-512 (FIPS 180-4), which Ed25519 (lib/ed25519.al)
// needs, SHA-384, HMAC-SHA384 (TLS_AES_256_GCM_SHA384 of lib/tls.al) and
// HMAC-SHA512 (one-time passwords of lib/totp.al).
//
//   let d: [u8] = make([u8], 64)
//   let e: i64 = sha512(data, d)          // the 64 bytes of the digest
//   mut e = sha384(data, d)               // the 48 bytes of SHA-384
//   mut e = hmac_sha384(key, data, d)     // the 48 bytes of HMAC-SHA384
//   mut e = hmac_sha512(key, data, d)     // the 64 bytes of HMAC-SHA512
//
// A message in pieces, in a state the caller keeps (sha512_size() bytes,
// which hold the constants too, so no global is shared):
//
//   let st: i64 = __alloca(sha512_size())
//   let e: i64 = sha512_init(st)
//   mut e = sha512_add(st, p, n)          // as often as needed
//   mut e = sha512_end(st, out)           // 64 bytes at out
//
// sha384_init and sha384_end in place of sha512_init and sha512_end give
// SHA-384; hmac_sha384_init (a state of hmac_sha384_size() bytes),
// hmac_sha384_add and hmac_sha384_end give HMAC-SHA384 in pieces, and
// hmac_sha512_init, _add and _end (hmac_sha512_size()) HMAC-SHA512.
//
// The state at st:
//   0      8 words   the hash so far
//   64     128       the block being filled
//   192    word      the bytes in it
//   200    word      the bytes taken in all
//   208    80 words  the constants
//   848    80 words  the schedule of one block
//
// From the project Links.  Import it as import "lib/sha512.al".

fn sha512_size() (r: i64) {
    mut r = 1488
}

// x >> n without the sign, for 0 <= n < 64.
fn sha512_shr(x: i64, n: i64) (r: i64) {
    mut r = x
    if n > 0 {
        mut r = (x >> n) & ((1 << (64 - n)) - 1)
    }
}

fn sha512_rotr(x: i64, n: i64) (r: i64) {
    mut r = sha512_shr(x, n) | (x << (64 - n))
}

fn sha512_k2(k: i64, i: i64, a: i64, b: i64) (r: i64) {
    __mem_store(k + i * 8, a)
    __mem_store(k + i * 8 + 8, b)
    mut r = 0
}

fn sha512_init(st: i64) (r: i64) {
    __mem_store(st + 0, 0x6A09E667F3BCC908)
    __mem_store(st + 8, 0xBB67AE8584CAA73B)
    __mem_store(st + 16, 0x3C6EF372FE94F82B)
    __mem_store(st + 24, 0xA54FF53A5F1D36F1)
    __mem_store(st + 32, 0x510E527FADE682D1)
    __mem_store(st + 40, 0x9B05688C2B3E6C1F)
    __mem_store(st + 48, 0x1F83D9ABFB41BD6B)
    __mem_store(st + 56, 0x5BE0CD19137E2179)
    __mem_store(st + 192, 0)
    __mem_store(st + 200, 0)
    let k: i64 = st + 208
    let e: i64 = 0
    mut e = sha512_k2(k, 0, 0x428A2F98D728AE22, 0x7137449123EF65CD)
    mut e = sha512_k2(k, 2, 0xB5C0FBCFEC4D3B2F, 0xE9B5DBA58189DBBC)
    mut e = sha512_k2(k, 4, 0x3956C25BF348B538, 0x59F111F1B605D019)
    mut e = sha512_k2(k, 6, 0x923F82A4AF194F9B, 0xAB1C5ED5DA6D8118)
    mut e = sha512_k2(k, 8, 0xD807AA98A3030242, 0x12835B0145706FBE)
    mut e = sha512_k2(k, 10, 0x243185BE4EE4B28C, 0x550C7DC3D5FFB4E2)
    mut e = sha512_k2(k, 12, 0x72BE5D74F27B896F, 0x80DEB1FE3B1696B1)
    mut e = sha512_k2(k, 14, 0x9BDC06A725C71235, 0xC19BF174CF692694)
    mut e = sha512_k2(k, 16, 0xE49B69C19EF14AD2, 0xEFBE4786384F25E3)
    mut e = sha512_k2(k, 18, 0x0FC19DC68B8CD5B5, 0x240CA1CC77AC9C65)
    mut e = sha512_k2(k, 20, 0x2DE92C6F592B0275, 0x4A7484AA6EA6E483)
    mut e = sha512_k2(k, 22, 0x5CB0A9DCBD41FBD4, 0x76F988DA831153B5)
    mut e = sha512_k2(k, 24, 0x983E5152EE66DFAB, 0xA831C66D2DB43210)
    mut e = sha512_k2(k, 26, 0xB00327C898FB213F, 0xBF597FC7BEEF0EE4)
    mut e = sha512_k2(k, 28, 0xC6E00BF33DA88FC2, 0xD5A79147930AA725)
    mut e = sha512_k2(k, 30, 0x06CA6351E003826F, 0x142929670A0E6E70)
    mut e = sha512_k2(k, 32, 0x27B70A8546D22FFC, 0x2E1B21385C26C926)
    mut e = sha512_k2(k, 34, 0x4D2C6DFC5AC42AED, 0x53380D139D95B3DF)
    mut e = sha512_k2(k, 36, 0x650A73548BAF63DE, 0x766A0ABB3C77B2A8)
    mut e = sha512_k2(k, 38, 0x81C2C92E47EDAEE6, 0x92722C851482353B)
    mut e = sha512_k2(k, 40, 0xA2BFE8A14CF10364, 0xA81A664BBC423001)
    mut e = sha512_k2(k, 42, 0xC24B8B70D0F89791, 0xC76C51A30654BE30)
    mut e = sha512_k2(k, 44, 0xD192E819D6EF5218, 0xD69906245565A910)
    mut e = sha512_k2(k, 46, 0xF40E35855771202A, 0x106AA07032BBD1B8)
    mut e = sha512_k2(k, 48, 0x19A4C116B8D2D0C8, 0x1E376C085141AB53)
    mut e = sha512_k2(k, 50, 0x2748774CDF8EEB99, 0x34B0BCB5E19B48A8)
    mut e = sha512_k2(k, 52, 0x391C0CB3C5C95A63, 0x4ED8AA4AE3418ACB)
    mut e = sha512_k2(k, 54, 0x5B9CCA4F7763E373, 0x682E6FF3D6B2B8A3)
    mut e = sha512_k2(k, 56, 0x748F82EE5DEFB2FC, 0x78A5636F43172F60)
    mut e = sha512_k2(k, 58, 0x84C87814A1F0AB72, 0x8CC702081A6439EC)
    mut e = sha512_k2(k, 60, 0x90BEFFFA23631E28, 0xA4506CEBDE82BDE9)
    mut e = sha512_k2(k, 62, 0xBEF9A3F7B2C67915, 0xC67178F2E372532B)
    mut e = sha512_k2(k, 64, 0xCA273ECEEA26619C, 0xD186B8C721C0C207)
    mut e = sha512_k2(k, 66, 0xEADA7DD6CDE0EB1E, 0xF57D4F7FEE6ED178)
    mut e = sha512_k2(k, 68, 0x06F067AA72176FBA, 0x0A637DC5A2C898A6)
    mut e = sha512_k2(k, 70, 0x113F9804BEF90DAE, 0x1B710B35131C471B)
    mut e = sha512_k2(k, 72, 0x28DB77F523047D84, 0x32CAAB7B40C72493)
    mut e = sha512_k2(k, 74, 0x3C9EBE0A15C9BEBC, 0x431D67C49C100D4C)
    mut e = sha512_k2(k, 76, 0x4CC5D4BECB3E42B6, 0x597F299CFC657E2A)
    mut e = sha512_k2(k, 78, 0x5FCB6FAB3AD6FAEC, 0x6C44198C4A475817)
    mut r = 0
}

// The 128 bytes at p into the hash.
fn sha512_block(st: i64, p: i64) (r: i64) {
    let k: i64 = st + 208
    let w: i64 = st + 848
    for t in 0..16 {
        let v: i64 = 0
        for j in 0..8 {
            mut v = (v << 8) | __byte_load(p, t * 8 + j)
        }
        __mem_store(w + t * 8, v)
    }
    for t in 16..80 {
        let x: i64 = __mem_load(w + (t - 15) * 8)
        let y: i64 = __mem_load(w + (t - 2) * 8)
        let s0: i64 = sha512_rotr(x, 1) ^ sha512_rotr(x, 8) ^ sha512_shr(x, 7)
        let s1: i64 = sha512_rotr(y, 19) ^ sha512_rotr(y, 61) ^ sha512_shr(y, 6)
        __mem_store(w + t * 8, __mem_load(w + (t - 16) * 8) + s0 + __mem_load(w + (t - 7) * 8) + s1)
    }
    let a: i64 = __mem_load(st)
    let b: i64 = __mem_load(st + 8)
    let c: i64 = __mem_load(st + 16)
    let d: i64 = __mem_load(st + 24)
    let e: i64 = __mem_load(st + 32)
    let f: i64 = __mem_load(st + 40)
    let g: i64 = __mem_load(st + 48)
    let h: i64 = __mem_load(st + 56)
    for t in 0..80 {
        let s1: i64 = sha512_rotr(e, 14) ^ sha512_rotr(e, 18) ^ sha512_rotr(e, 41)
        let ch: i64 = (e & f) ^ ((e ^ (-1)) & g)
        let t1: i64 = h + s1 + ch + __mem_load(k + t * 8) + __mem_load(w + t * 8)
        let s0: i64 = sha512_rotr(a, 28) ^ sha512_rotr(a, 34) ^ sha512_rotr(a, 39)
        let maj: i64 = (a & b) ^ (a & c) ^ (b & c)
        mut h = g
        mut g = f
        mut f = e
        mut e = d + t1
        mut d = c
        mut c = b
        mut b = a
        mut a = t1 + s0 + maj
    }
    __mem_store(st, __mem_load(st) + a)
    __mem_store(st + 8, __mem_load(st + 8) + b)
    __mem_store(st + 16, __mem_load(st + 16) + c)
    __mem_store(st + 24, __mem_load(st + 24) + d)
    __mem_store(st + 32, __mem_load(st + 32) + e)
    __mem_store(st + 40, __mem_load(st + 40) + f)
    __mem_store(st + 48, __mem_load(st + 48) + g)
    __mem_store(st + 56, __mem_load(st + 56) + h)
    mut r = 0
}

// The n bytes at p, after those that came before.
fn sha512_add(st: i64, p: i64, n: i64) (r: i64) {
    // how many bytes went in is no secret (the state may hold one)
    let have: i64 = public(__mem_load(st + 192))
    __mem_store(st + 200, __mem_load(st + 200) + n)
    let i: i64 = 0
    while i < n {
        if have == 0 && n - i >= 128 {
            mut r = sha512_block(st, p + i)
            mut i = i + 128
        } else {
            __byte_store(st + 64, have, __byte_load(p, i))
            mut have = have + 1
            mut i = i + 1
            if have == 128 {
                mut r = sha512_block(st, st + 64)
                mut have = 0
            }
        }
    }
    __mem_store(st + 192, have)
    mut r = 0
}

// The 64 bytes of the digest at out.  The state is used up.
fn sha512_end(st: i64, out: i64) (r: i64) {
    let total: i64 = public(__mem_load(st + 200))
    let have: i64 = public(__mem_load(st + 192))
    __byte_store(st + 64, have, 128)
    mut have = have + 1
    if have > 112 {
        while have < 128 {
            __byte_store(st + 64, have, 0)
            mut have = have + 1
        }
        mut r = sha512_block(st, st + 64)
        mut have = 0
    }
    while have < 112 {
        __byte_store(st + 64, have, 0)
        mut have = have + 1
    }
    // the length in bits, 128 bits, big-endian
    let hi: i64 = sha512_shr(total, 61)
    let lo: i64 = total << 3
    for b in 0..8 {
        __byte_store(st + 64, 112 + b, (hi >> (56 - 8 * b)) & 255)
        __byte_store(st + 64, 120 + b, sha512_shr(lo, 56 - 8 * b) & 255)
    }
    mut r = sha512_block(st, st + 64)
    for i in 0..8 {
        let v: i64 = __mem_load(st + i * 8)
        for b in 0..8 {
            __byte_store(out, i * 8 + b, sha512_shr(v, 56 - 8 * b) & 255)
        }
    }
    mut r = 0
}

// The digest of s into the 64 bytes of out.
fn sha512(s: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(1488)
    mut r = sha512_init(st)
    mut r = sha512_add(st, s.ptr, s.len)
    mut r = sha512_end(st, out.ptr)
    // the text may be a secret (the seed of a key of Ed25519): nothing of
    // it stays on the stack
    mut r = sha512_zero(st, 1488)
    mut r = 0
}

// The state of SHA-384: SHA-512 with other first words.
fn sha384_init(st: i64) (r: i64) {
    mut r = sha512_init(st)
    __mem_store(st + 0, 0xCBBB9D5DC1059ED8)
    __mem_store(st + 8, 0x629A292A367CD507)
    __mem_store(st + 16, 0x9159015A3070DD17)
    __mem_store(st + 24, 0x152FECD8F70E5939)
    __mem_store(st + 32, 0x67332667FFC00B31)
    __mem_store(st + 40, 0x8EB44A8768581511)
    __mem_store(st + 48, 0xDB0C2E0D64F98FA7)
    __mem_store(st + 56, 0x47B5481DBEFA4FA4)
}

// The 48 bytes of SHA-384 at out.  The state is used up.  The digest may
// be a secret (a key of HMAC, the nonce of a signature of P-384): nothing
// of it stays on the stack.
fn sha384_end(st: i64, out: i64) (r: i64) {
    let d: i64 = __alloca(64)
    mut r = sha512_end(st, d)
    for i in 0..48 {
        __byte_store(out, i, __byte_load(d, i))
    }
    mut r = sha512_zero(d, 64)
}

// The digest of SHA-384 of s into the 48 bytes of out.
fn sha384(s: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(1488)
    mut r = sha384_init(st)
    mut r = sha512_add(st, s.ptr, s.len)
    mut r = sha384_end(st, out.ptr)
    mut r = sha512_zero(st, 1488)
    mut r = 0
}

fn hmac_sha384_size() (r: i64) {
    mut r = 2976
}

fn sha512_zero(p: i64, n: i64) (r: i64) {
    for i in 0..n {
        __byte_store(p, i, 0)
    }
    mut r = 0
}

// A state of HMAC-SHA384 for the key of kn bytes at key (any length; a
// key longer than 128 bytes is hashed first).
fn hmac_sha384_init(st: i64, key: i64, kn: i64) (r: i64) {
    let k: i64 = __alloca(128)
    let pad: i64 = __alloca(128)
    mut r = sha512_zero(k, 128)
    if kn > 128 {
        mut r = sha384_init(st)
        mut r = sha512_add(st, key, kn)
        mut r = sha384_end(st, k)
    } else {
        for i in 0..kn {
            __byte_store(k, i, __byte_load(key, i))
        }
    }
    for i in 0..128 {
        __byte_store(pad, i, __byte_load(k, i) ^ 54)
    }
    mut r = sha384_init(st)
    mut r = sha512_add(st, pad, 128)
    for i in 0..128 {
        __byte_store(pad, i, __byte_load(k, i) ^ 92)
    }
    mut r = sha384_init(st + 1488)
    mut r = sha512_add(st + 1488, pad, 128)
    mut r = sha512_zero(k, 128)
    mut r = sha512_zero(pad, 128)
}

fn hmac_sha384_add(st: i64, p: i64, n: i64) (r: i64) {
    mut r = sha512_add(st, p, n)
}

// The 48 bytes of the code at out; the state is wiped.
fn hmac_sha384_end(st: i64, out: i64) (r: i64) {
    let inner: i64 = __alloca(48)
    mut r = sha384_end(st, inner)
    mut r = sha512_add(st + 1488, inner, 48)
    mut r = sha384_end(st + 1488, out)
    mut r = sha512_zero(st, 2976)
    mut r = sha512_zero(inner, 48)
}

// The code of message under key into the 48 bytes of out.
fn hmac_sha384(key: [u8], message: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(2976)
    mut r = hmac_sha384_init(st, key.ptr, key.len)
    mut r = hmac_sha384_add(st, message.ptr, message.len)
    mut r = hmac_sha384_end(st, out.ptr)
}

// === HMAC-SHA512 ===

fn hmac_sha512_size() (r: i64) {
    mut r = 2976
}

// A state of HMAC-SHA512 for the key of kn bytes at key (any length; a
// key longer than 128 bytes is hashed first).
fn hmac_sha512_init(st: i64, key: i64, kn: i64) (r: i64) {
    let k: i64 = __alloca(128)
    let pad: i64 = __alloca(128)
    mut r = sha512_zero(k, 128)
    if kn > 128 {
        mut r = sha512_init(st)
        mut r = sha512_add(st, key, kn)
        mut r = sha512_end(st, k)
    } else {
        for i in 0..kn {
            __byte_store(k, i, __byte_load(key, i))
        }
    }
    for i in 0..128 {
        __byte_store(pad, i, __byte_load(k, i) ^ 54)
    }
    mut r = sha512_init(st)
    mut r = sha512_add(st, pad, 128)
    for i in 0..128 {
        __byte_store(pad, i, __byte_load(k, i) ^ 92)
    }
    mut r = sha512_init(st + 1488)
    mut r = sha512_add(st + 1488, pad, 128)
    mut r = sha512_zero(k, 128)
    mut r = sha512_zero(pad, 128)
}

fn hmac_sha512_add(st: i64, p: i64, n: i64) (r: i64) {
    mut r = sha512_add(st, p, n)
}

// The 64 bytes of the code at out; the state is wiped.
fn hmac_sha512_end(st: i64, out: i64) (r: i64) {
    let inner: i64 = __alloca(64)
    mut r = sha512_end(st, inner)
    mut r = sha512_add(st + 1488, inner, 64)
    mut r = sha512_end(st + 1488, out)
    mut r = sha512_zero(st, 2976)
    mut r = sha512_zero(inner, 64)
}

// The code of message under key into the 64 bytes of out.
fn hmac_sha512(key: [u8], message: [u8], out: [u8]) (r: i64) {
    let st: i64 = __alloca(2976)
    mut r = hmac_sha512_init(st, key.ptr, key.len)
    mut r = hmac_sha512_add(st, message.ptr, message.len)
    mut r = hmac_sha512_end(st, out.ptr)
}
