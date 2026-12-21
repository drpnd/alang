// lib/blake2b.al: the hash BLAKE2b (RFC 7693), with a key or without, for
// outputs of 1 to 64 bytes; lib/argon2.al stands on it.
//
//   let d: [u8] = make([u8], 32)
//   let e: i64 = blake2b(d, key, msg)      // d.len bytes of the hash; the key
//                                          // of 0 to 64 bytes (empty: none);
//                                          // 0, or -1 for lengths that are
//                                          // not right
//
// A message in pieces, in a state the caller keeps (blake2b_size() bytes):
//
//   let st: i64 = __alloca(blake2b_size())
//   let e: i64 = blake2b_init(st, 32, key.ptr, key.len)   // outlen 1 to 64
//   mut e = blake2b_add(st, p, n)          // as often as needed
//   mut e = blake2b_end(st, out)           // outlen bytes at out; the state
//                                          // is wiped
//
// The key is marked secret, so the compiler checks that the time does not
// depend on it (SYNTAX.md, "Secrets and time"); a program that prints the
// hash of a key says public(...) where it may be known.
//
// The state at st:
//   0      8 words   the hash so far
//   64     128       the block being filled
//   192    word      the bytes in it
//   200    word      the bytes that went into the hash before this block
//   208    word      the length of the output
//
// Import it as import "lib/blake2b.al" (it imports nothing).

fn blake2b_size() (r: i64) {
    mut r = 216
}

// The compression of BLAKE2b: the block m (16 words, little-endian) into
// h, with t the bytes hashed up to its end and last -1 for the last block,
// else 0.  The time does not depend on the numbers.
kernel fn blake2b_k(h: [i64], m: [i64], t: i64, last: i64) (r: i64) {
    let v0: i64 = h[0]
    let v1: i64 = h[1]
    let v2: i64 = h[2]
    let v3: i64 = h[3]
    let v4: i64 = h[4]
    let v5: i64 = h[5]
    let v6: i64 = h[6]
    let v7: i64 = h[7]
    let v8: i64 = 0x6a09e667f3bcc908
    let v9: i64 = 0xbb67ae8584caa73b
    let v10: i64 = 0x3c6ef372fe94f82b
    let v11: i64 = 0xa54ff53a5f1d36f1
    let v12: i64 = 0x510e527fade682d1
    let v13: i64 = 0x9b05688c2b3e6c1f
    let v14: i64 = 0x1f83d9abfb41bd6b
    let v15: i64 = 0x5be0cd19137e2179
    mut v12 = v12 ^ t
    mut v14 = v14 ^ last
    let rd: i64 = 0
    while rd < 12 {
        // the order of the words in this round (SIGMA): 16 numbers of 4
        // bits, the first lowest; rounds 10 and 11 take those of 0 and 1
        let s: i64 = 0xfedcba9876543210
        if rd == 1 || rd == 11 { mut s = 0x357b20c16df984ae }
        if rd == 2 { mut s = 0x491763eadf250c8b }
        if rd == 3 { mut s = 0x8f04a562ebcd1397 }
        if rd == 4 { mut s = 0xd386cb1efa427509 }
        if rd == 5 { mut s = 0x91ef57d438b0a6c2 }
        if rd == 6 { mut s = 0xb8293670a4def15c }
        if rd == 7 { mut s = 0xa2684f05931ce7bd }
        if rd == 8 { mut s = 0x5a417d2c803b9ef6 }
        if rd == 9 { mut s = 0x0dc3e9bf5167482a }
        let x0: i64 = m[(s >> 0) & 15]
        let y0: i64 = m[(s >> 4) & 15]
        mut v0 = v0 + v4 + x0
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 32) & 0xffffffff) | (v12 << 32)
        mut v8 = v8 + v12
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 24) & 0xffffffffff) | (v4 << 40)
        mut v0 = v0 + v4 + y0
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) & 0xffffffffffff) | (v12 << 48)
        mut v8 = v8 + v12
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 63) & 0x1) | (v4 << 1)
        let x1: i64 = m[(s >> 8) & 15]
        let y1: i64 = m[(s >> 12) & 15]
        mut v1 = v1 + v5 + x1
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 32) & 0xffffffff) | (v13 << 32)
        mut v9 = v9 + v13
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 24) & 0xffffffffff) | (v5 << 40)
        mut v1 = v1 + v5 + y1
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) & 0xffffffffffff) | (v13 << 48)
        mut v9 = v9 + v13
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 63) & 0x1) | (v5 << 1)
        let x2: i64 = m[(s >> 16) & 15]
        let y2: i64 = m[(s >> 20) & 15]
        mut v2 = v2 + v6 + x2
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 32) & 0xffffffff) | (v14 << 32)
        mut v10 = v10 + v14
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 24) & 0xffffffffff) | (v6 << 40)
        mut v2 = v2 + v6 + y2
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) & 0xffffffffffff) | (v14 << 48)
        mut v10 = v10 + v14
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 63) & 0x1) | (v6 << 1)
        let x3: i64 = m[(s >> 24) & 15]
        let y3: i64 = m[(s >> 28) & 15]
        mut v3 = v3 + v7 + x3
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 32) & 0xffffffff) | (v15 << 32)
        mut v11 = v11 + v15
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 24) & 0xffffffffff) | (v7 << 40)
        mut v3 = v3 + v7 + y3
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) & 0xffffffffffff) | (v15 << 48)
        mut v11 = v11 + v15
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 63) & 0x1) | (v7 << 1)
        let x4: i64 = m[(s >> 32) & 15]
        let y4: i64 = m[(s >> 36) & 15]
        mut v0 = v0 + v5 + x4
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 32) & 0xffffffff) | (v15 << 32)
        mut v10 = v10 + v15
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 24) & 0xffffffffff) | (v5 << 40)
        mut v0 = v0 + v5 + y4
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) & 0xffffffffffff) | (v15 << 48)
        mut v10 = v10 + v15
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 63) & 0x1) | (v5 << 1)
        let x5: i64 = m[(s >> 40) & 15]
        let y5: i64 = m[(s >> 44) & 15]
        mut v1 = v1 + v6 + x5
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 32) & 0xffffffff) | (v12 << 32)
        mut v11 = v11 + v12
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 24) & 0xffffffffff) | (v6 << 40)
        mut v1 = v1 + v6 + y5
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) & 0xffffffffffff) | (v12 << 48)
        mut v11 = v11 + v12
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 63) & 0x1) | (v6 << 1)
        let x6: i64 = m[(s >> 48) & 15]
        let y6: i64 = m[(s >> 52) & 15]
        mut v2 = v2 + v7 + x6
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 32) & 0xffffffff) | (v13 << 32)
        mut v8 = v8 + v13
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 24) & 0xffffffffff) | (v7 << 40)
        mut v2 = v2 + v7 + y6
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) & 0xffffffffffff) | (v13 << 48)
        mut v8 = v8 + v13
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 63) & 0x1) | (v7 << 1)
        let x7: i64 = m[(s >> 56) & 15]
        let y7: i64 = m[(s >> 60) & 15]
        mut v3 = v3 + v4 + x7
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 32) & 0xffffffff) | (v14 << 32)
        mut v9 = v9 + v14
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 24) & 0xffffffffff) | (v4 << 40)
        mut v3 = v3 + v4 + y7
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) & 0xffffffffffff) | (v14 << 48)
        mut v9 = v9 + v14
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 63) & 0x1) | (v4 << 1)
        mut rd = rd + 1
    }
    mut h[0] = h[0] ^ v0 ^ v8
    mut h[1] = h[1] ^ v1 ^ v9
    mut h[2] = h[2] ^ v2 ^ v10
    mut h[3] = h[3] ^ v3 ^ v11
    mut h[4] = h[4] ^ v4 ^ v12
    mut h[5] = h[5] ^ v5 ^ v13
    mut h[6] = h[6] ^ v6 ^ v14
    mut h[7] = h[7] ^ v7 ^ v15
    mut r = 0
}

// A state for an output of outlen bytes (1 to 64) and the key of kn bytes
// at key (0 to 64; 0: no key): 0, or -1 for lengths that are not right.
fn blake2b_init(st: i64, outlen: i64, key: *u8, kn: i64) (r: i64) secret key {
    mut r = 0 - 1
    if outlen < 1 || outlen > 64 || kn < 0 || kn > 64 { return }
    __mem_store(st, 0x6a09e667f3bcc908 ^ 0x01010000 ^ (kn << 8) ^ outlen)
    __mem_store(st + 8, 0xbb67ae8584caa73b)
    __mem_store(st + 16, 0x3c6ef372fe94f82b)
    __mem_store(st + 24, 0xa54ff53a5f1d36f1)
    __mem_store(st + 32, 0x510e527fade682d1)
    __mem_store(st + 40, 0x9b05688c2b3e6c1f)
    __mem_store(st + 48, 0x1f83d9abfb41bd6b)
    __mem_store(st + 56, 0x5be0cd19137e2179)
    for i in 0..16 {
        __mem_store(st + 64 + i * 8, 0)
    }
    __mem_store(st + 192, 0)
    __mem_store(st + 200, 0)
    __mem_store(st + 208, outlen)
    // the key is the first block, filled with zeros
    if kn > 0 {
        for i in 0..kn {
            __byte_store(st + 64, i, __byte_load(key, i))
        }
        __mem_store(st + 192, 128)
    }
    mut r = 0
}

// The n bytes at p, after those that came before.
fn blake2b_add(st: i64, p: i64, n: i64) (r: i64) {
    // how many bytes went in is no secret (the state may hold a key)
    let have: i64 = public(__mem_load(st + 192))
    let total: i64 = public(__mem_load(st + 200))
    let h: [i64] = view([i64], st, 8)
    let i: i64 = 0
    while i < n {
        if have == 128 {
            // the block is full and more comes, so it is not the last one
            mut total = total + 128
            mut r = blake2b_k(h, view([i64], st + 64, 16), total, 0)
            mut have = 0
        }
        if have == 0 && n - i > 128 {
            // whole blocks from where they are, but never the last bytes
            mut total = total + 128
            mut r = blake2b_k(h, view([i64], p + i, 16), total, 0)
            mut i = i + 128
        } else {
            __byte_store(st + 64, have, __byte_load(p, i))
            mut have = have + 1
            mut i = i + 1
        }
    }
    __mem_store(st + 192, have)
    __mem_store(st + 200, total)
    mut r = 0
}

// The bytes of the hash (as many as blake2b_init was told) at out.  The
// state is wiped.
fn blake2b_end(st: i64, out: i64) (r: i64) {
    let have: i64 = public(__mem_load(st + 192))
    let total: i64 = public(__mem_load(st + 200)) + have
    let outlen: i64 = public(__mem_load(st + 208))
    for i in have..128 {
        __byte_store(st + 64, i, 0)
    }
    mut r = blake2b_k(view([i64], st, 8), view([i64], st + 64, 16), total, 0 - 1)
    for i in 0..outlen {
        __byte_store(out, i, (__mem_load(st + (i >> 3) * 8) >> (8 * (i & 7))) & 255)
    }
    for i in 0..27 {
        __mem_store(st + i * 8, 0)
    }
    mut r = 0
}

// The out.len bytes (1 to 64) of BLAKE2b of msg, with the key (0 to 64
// bytes; empty: none), into out: 0, or -1 for lengths that are not right.
fn blake2b(out: [u8], key: [u8], msg: [u8]) (r: i64) secret key {
    let st: i64 = __alloca(216)
    mut r = blake2b_init(st, out.len, key.ptr, key.len)
    if r == 0 {
        mut r = blake2b_add(st, msg.ptr, msg.len)
        mut r = blake2b_end(st, out.ptr)
    }
}
