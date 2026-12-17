// lib/sha3.al: SHA-3 and SHAKE (FIPS 202).
//
//   let e: i64 = sha3_256(data, d)        // 32 bytes into d
//   let e: i64 = sha3_512(data, d)        // 64 bytes
//   let e: i64 = shake256(data, out)      // out.len bytes, any number
//
// and in blocks of 168 bytes, for an output whose length is not known:
//
//   let s: [i64] = make([i64], 25)
//   let e: i64 = sha3_absorb(s, data, 168, 31)      // SHAKE128
//   ... mut e = sha3_squeeze(s, block) ... once for each block
//
// The time that these functions take depends on the length of the data
// only.  Import it as import "lib/sha3.al".

let g_sha3_c: i64 = 0       // 24 round constants, 25 places, 25 rotations

// The constants, the first time; they come from the rules of the standard.
fn sha3_setup() (r: i64) {
    mut r = 0
    if g_sha3_c == 0 {
        let c: [i64] = view([i64], __malloc(74 * 8), 74)
        let l: i64 = 1
        for i in 0..24 {
            let v: i64 = 0
            for j in 0..7 {
                // a shift register of 8 bits
                mut l = ((l << 1) ^ ((l >> 7) * 113)) & 255
                if (l & 2) != 0 {
                    mut v = v ^ (1 << ((1 << j) - 1))
                }
            }
            mut c[i] = v
        }
        // where the word x + 5 y goes to, and how far it is turned
        let x: i64 = 1
        let y: i64 = 0
        mut c[24] = 0
        mut c[49] = 0
        for t in 0..24 {
            let z: i64 = (2 * x + 3 * y) % 5
            mut c[24 + x + 5 * y] = y + 5 * z
            mut c[49 + x + 5 * y] = ((t + 1) * (t + 2) / 2) % 64
            mut x = y
            mut y = z
        }
        mut g_sha3_c = c.ptr
    }
}

// The permutation Keccak-f[1600] of the 25 words of s; c has the
// constants, b has room for 30 words.
kernel fn sha3_permute(s: [i64], c: [i64], b: [i64]) (r: i64) {
    let round: i64 = 0
    while round < 24 {
        let x: i64 = 0
        while x < 5 {
            let v: i64 = s[x] ^ s[x + 5]
            mut v = v ^ s[x + 10] ^ s[x + 15]
            mut b[25 + x] = v ^ s[x + 20]
            mut x = x + 1
        }
        mut x = 0
        while x < 5 {
            let m: i64 = x + 4
            if m >= 5 { mut m = m - 5 }
            let n: i64 = x + 1
            if n >= 5 { mut n = 0 }
            let d: i64 = b[25 + n]
            mut d = (d << 1) | ((d >> 63) & 1)
            mut d = d ^ b[25 + m]
            let y: i64 = x
            while y < 25 {
                // turn the word by k, and put it at its new place
                let v: i64 = s[y] ^ d
                let k: i64 = c[49 + y]
                let w: i64 = v << k
                if k > 0 {
                    mut v = (v >> (64 - k)) & ((1 << k) - 1)
                    mut w = w | v
                }
                let to: i64 = c[24 + y]
                mut b[to] = w
                mut y = y + 5
            }
            mut x = x + 1
        }
        let y: i64 = 0
        while y < 25 {
            let b0: i64 = b[y]
            let b1: i64 = b[y + 1]
            let b2: i64 = b[y + 2]
            let b3: i64 = b[y + 3]
            let b4: i64 = b[y + 4]
            mut s[y] = b0 ^ ((b1 ^ (0 - 1)) & b2)
            mut s[y + 1] = b1 ^ ((b2 ^ (0 - 1)) & b3)
            mut s[y + 2] = b2 ^ ((b3 ^ (0 - 1)) & b4)
            mut s[y + 3] = b3 ^ ((b4 ^ (0 - 1)) & b0)
            mut s[y + 4] = b4 ^ ((b0 ^ (0 - 1)) & b1)
            mut y = y + 5
        }
        mut s[0] = s[0] ^ c[round]
        mut round = round + 1
    }
    mut r = 0
}

fn sha3_mix(s: [i64]) (r: i64) {
    let b: i64 = __alloca(240)
    mut r = sha3_permute(s, view([i64], g_sha3_c, 74), view([i64], b, 30))
}

// The state s takes in the bytes of data, rate bytes at a time; end is 6
// for SHA-3 and 31 for SHAKE.
fn sha3_absorb(s: [i64], data: [u8], rate: i64, end: i64) (r: i64) {
    let i: i64 = 0
    let at: i64 = 0
    let p: [u8] = view([u8], s.ptr, 200)
    mut r = sha3_setup()
    while i < 25 {
        mut s[i] = 0
        mut i = i + 1
    }
    mut i = 0
    while i < data.len {
        mut p[at] = p[at] ^ data[i]
        mut at = at + 1
        if at == rate {
            mut r = sha3_mix(s)
            mut at = 0
        }
        mut i = i + 1
    }
    mut p[at] = p[at] ^ end
    mut p[rate - 1] = p[rate - 1] ^ 128
    mut r = 0
}

// The next out.len bytes (at most the rate) of the state s.
fn sha3_squeeze(s: [i64], out: [u8]) (r: i64) {
    let p: [u8] = view([u8], s.ptr, 200)
    let i: i64 = 0
    mut r = sha3_mix(s)
    while i < out.len {
        mut out[i] = p[i]
        mut i = i + 1
    }
}

fn sha3_all(data: [u8], rate: i64, end: i64, out: [u8]) (r: i64) {
    let m: i64 = __alloca(200)
    let s: [i64] = view([i64], m, 25)
    let at: i64 = 0
    mut r = sha3_absorb(s, data, rate, end)
    while at < out.len {
        let n: i64 = out.len - at
        if n > rate {
            mut n = rate
        }
        mut r = sha3_squeeze(s, out[at..at + n])
        mut at = at + n
    }
    // the data may be a secret
    mut at = 0
    while at < 25 {
        mut s[at] = 0
        mut at = at + 1
    }
    mut r = 0
}

fn sha3_256(data: [u8], out: [u8]) (r: i64) {
    mut r = sha3_all(data, 136, 6, out[..32])
}

fn sha3_512(data: [u8], out: [u8]) (r: i64) {
    mut r = sha3_all(data, 72, 6, out[..64])
}

fn shake128(data: [u8], out: [u8]) (r: i64) {
    mut r = sha3_all(data, 168, 31, out)
}

fn shake256(data: [u8], out: [u8]) (r: i64) {
    mut r = sha3_all(data, 136, 31, out)
}
