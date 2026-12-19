// lib/tests/sha256_test.al: prints, for lib/tests/sha256_check.py,
//   - the SHA-256 of the first k bytes of a pattern for k from 0 to 299,
//     and of 100000 bytes of it;
//   - the SHA-256 of some lengths given in two pieces, cut in some places;
//   - HMAC-SHA256 of some keys and messages;
//   - HKDF-SHA256 of the three tests of RFC 5869, and of some lengths, and
//     -1 for 8161 bytes.

import "lib/sha256.al"

// the bytes of p as digits, on one line
fn line(p: [u8]) (r: i64) {
    let out: [u8] = make([u8], p.len * 2 + 2)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + 48 + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + 48 + ((v & 15) / 10) * 39
    }
    if p.len == 0 {
        mut out[0] = 45
    }
    __print_str_ln(out.ptr)
    free(out)
    mut r = 0
}

// the bytes from a to a + n - 1, each its place
fn counting(a: i64, n: i64) (r: [u8]) {
    mut r = make([u8], n)
    for i in 0..n {
        mut r[i] = a + i
    }
}

fn main() (r: i32) {
    let data: [u8] = make([u8], 100000)
    let out: [u8] = make([u8], 65)
    let e: i64 = 0
    for i in 0..data.len {
        mut data[i] = (i * 7 + i / 3) & 255
    }
    for k in 0..300 {
        mut e = sha256_hex(data[..k], out)
        __print_str_ln(out.ptr)
    }
    mut e = sha256_hex(data, out)
    __print_str_ln(out.ptr)

    // in two pieces
    let st: i64 = __alloca(sha256_size())
    let d: [u8] = make([u8], 32)
    let lengths: [i64] = make([i64], 11)
    mut lengths[0] = 0
    mut lengths[1] = 1
    mut lengths[2] = 55
    mut lengths[3] = 56
    mut lengths[4] = 63
    mut lengths[5] = 64
    mut lengths[6] = 65
    mut lengths[7] = 127
    mut lengths[8] = 128
    mut lengths[9] = 1000
    mut lengths[10] = 5000
    for li in 0..lengths.len {
        let n: i64 = lengths[li]
        let cuts: [i64] = make([i64], 6)
        mut cuts[1] = 1
        mut cuts[2] = 63
        mut cuts[3] = 64
        mut cuts[4] = n / 2
        mut cuts[5] = n
        for ci in 0..cuts.len {
            let c: i64 = cuts[ci]
            if c > n { mut c = n }
            mut e = sha256_init(st)
            mut e = sha256_add(st, data.ptr, c)
            mut e = sha256_add(st, data.ptr + c, n - c)
            mut e = sha256_end(st, d.ptr)
            mut e = line(d)
        }
    }

    // HMAC
    let keys: [i64] = make([i64], 8)
    mut keys[1] = 1
    mut keys[2] = 32
    mut keys[3] = 63
    mut keys[4] = 64
    mut keys[5] = 65
    mut keys[6] = 131
    mut keys[7] = 200
    let sizes: [i64] = make([i64], 4)
    mut sizes[1] = 1
    mut sizes[2] = 64
    mut sizes[3] = 1000
    for ki in 0..keys.len {
        for si in 0..sizes.len {
            mut e = hmac_sha256(data[100..100 + keys[ki]], data[300..300 + sizes[si]], d)
            mut e = line(d)
        }
    }

    // HKDF: the tests of RFC 5869, then lengths
    let ikm: [u8] = make([u8], 22)
    for i in 0..22 { mut ikm[i] = 11 }
    let okm: [u8] = make([u8], 82)
    mut e = hkdf_sha256(counting(0, 13), ikm, counting(240, 10), okm[0..42])
    mut e = line(okm[0..42])
    mut e = hkdf_sha256(counting(96, 80), counting(0, 80), counting(176, 80), okm)
    mut e = line(okm)
    mut e = hkdf_sha256(okm[0..0], ikm, okm[0..0], okm[0..42])
    mut e = line(okm[0..42])
    let big: [u8] = make([u8], 8161)
    let outs: [i64] = make([i64], 5)
    mut outs[1] = 1
    mut outs[2] = 32
    mut outs[3] = 33
    mut outs[4] = 8160
    for oi in 0..outs.len {
        mut e = hkdf_sha256(data[0..5], data[5..69], data[69..80], big[0..outs[oi]])
        mut e = line(big[0..outs[oi]])
    }
    println(hkdf_sha256(data[0..5], data[5..69], data[69..80], big))
    mut r = 0
}
