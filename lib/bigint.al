// lib/bigint.al: whole numbers of any size for public keys, which the
// checks of RSA (lib/rsa.al) and ECDSA with P-384 (lib/p384.al) need.
//
// A number is a slice of i64, each element a digit of 32 bits, the lowest
// first ([i64] of n digits: 0 <= x < 2^(32 n)).  Arithmetic modulo an odd
// m goes through the form of Montgomery, x R modulo m with R = 2^(32 n),
// in a BnMod that bn_mod_new makes for m:
//
//   let m: *BnMod = bn_mod_new(modulus)      // [i64], odd, the top digit
//                                            // not 0
//   let x: [i64] = bn_new(m.n)
//   let e: i64 = bn_from_bytes(bytes, x)     // big-endian bytes: 0, or -1
//                                            // when they do not fit
//   mut e = bn_mod_exp(m, x, exponent, y)    // y = x^exponent modulo m,
//                                            // the exponent big-endian
//                                            // bytes; x below m
//   mut e = bn_to_bytes(y, out)              // big-endian, out.len bytes
//
// Only for public numbers: the time of the operations depends on the
// numbers (the exponent of bn_mod_exp is read bit by bit), which is right
// for checking signatures and wrong for secrets.
//
// Import it as import "lib/bigint.al" (it imports nothing).

struct BnMod {
    n: i64,             // digits
    m: [i64],           // the modulus
    minv: i64,          // -1 / m modulo 2^32
    rr: [i64],          // R^2 modulo m
    one: [i64],         // R modulo m: 1 in the form of Montgomery
    t: [i64],           // the scratch of a product, n + 2 digits
    a: [i64],           // scratch numbers of n digits
    b: [i64]
}

// A number of n digits, 0.
fn bn_new(n: i64) (r: [i64]) {
    mut r = make([i64], n)
    for i in 0..n {
        mut r[i] = 0
    }
}

fn bn_copy(a: [i64], out: [i64]) (r: i64) {
    for i in 0..out.len {
        if i < a.len { mut out[i] = a[i] } else { mut out[i] = 0 }
    }
    mut r = 0
}

fn bn_set(out: [i64], v: i64) (r: i64) {
    for i in 0..out.len {
        mut out[i] = 0
    }
    mut out[0] = v & 4294967295
    if out.len > 1 { mut out[1] = (v >> 32) & 4294967295 }
    mut r = 0
}

// The big-endian bytes p as the number out: 0, or -1 when they do not fit
// in its digits.
fn bn_from_bytes(p: [u8], out: [i64]) (r: i64) {
    mut r = 0
    for i in 0..out.len {
        mut out[i] = 0
    }
    for k in 0..p.len {
        // byte k from the end
        let v: i64 = p[p.len - 1 - k]
        let d: i64 = k / 4
        if d < out.len {
            mut out[d] = out[d] | (v << (8 * (k % 4)))
        } else {
            if v != 0 { mut r = 0 - 1 }
        }
    }
}

// The number a as out.len big-endian bytes: 0, or -1 when it does not fit.
fn bn_to_bytes(a: [i64], out: [u8]) (r: i64) {
    mut r = 0
    for k in 0..out.len {
        let d: i64 = k / 4
        let v: i64 = 0
        if d < a.len { mut v = (a[d] >> (8 * (k % 4))) & 255 }
        mut out[out.len - 1 - k] = u8(v)
    }
    for k in out.len..a.len * 4 {
        if ((a[k / 4] >> (8 * (k % 4))) & 255) != 0 { mut r = 0 - 1 }
    }
}

// -1, 0 or 1 as a is below, equal to or above b (of the same length).
fn bn_cmp(a: [i64], b: [i64]) (r: i64) {
    mut r = 0
    let i: i64 = a.len - 1
    while i >= 0 && r == 0 {
        if a[i] < b[i] { mut r = 0 - 1 }
        if a[i] > b[i] { mut r = 1 }
        mut i = i - 1
    }
}

fn bn_is_zero(a: [i64]) (r: bool) {
    mut r = true
    for i in 0..a.len {
        if a[i] != 0 { mut r = false }
    }
}

// The number of bits of a (0 for 0).
fn bn_bits(a: [i64]) (r: i64) {
    mut r = 0
    for i in 0..a.len {
        let v: i64 = a[i]
        let k: i64 = 0
        while v != 0 {
            mut v = v >> 1
            mut k = k + 1
        }
        if k > 0 { mut r = 32 * i + k }
    }
}

// out = a + b, the carry out of the top digit (0 or 1).  out may be a or b.
fn bn_add(a: [i64], b: [i64], out: [i64]) (r: i64) {
    let c: i64 = 0
    for i in 0..out.len {
        let s: i64 = a[i] + b[i] + c
        mut out[i] = s & 4294967295
        mut c = s >> 32
    }
    mut r = c
}

// out = a - b, the borrow out of the top digit (0 or 1).
fn bn_sub(a: [i64], b: [i64], out: [i64]) (r: i64) {
    let c: i64 = 0
    for i in 0..out.len {
        let s: i64 = a[i] - b[i] - c
        mut out[i] = s & 4294967295
        mut c = (s >> 32) & 1
    }
    mut r = c
}

// t = a b / R modulo m (Montgomery's product, digit by digit), for a and
// b below m; t has n + 2 digits and gets the result in its first n.
kernel fn bn_mont_k(t: [i64], a: [i64], b: [i64], m: [i64], minv: i64, n: i64) (r: i64) {
    let i: i64 = 0
    while i < n + 2 {
        mut t[i] = 0
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        let bi: i64 = b[i]
        let c: i64 = 0
        let j: i64 = 0
        while j < n {
            // below 2^64 as a number without a sign
            let s: i64 = t[j] + a[j] * bi + c
            mut t[j] = s & 4294967295
            mut c = (s >> 32) & 4294967295
            mut j = j + 1
        }
        let s2: i64 = t[n] + c
        mut t[n] = s2 & 4294967295
        mut t[n + 1] = (s2 >> 32) & 4294967295
        let u: i64 = (t[0] * minv) & 4294967295
        let s3: i64 = t[0] + u * m[0]
        mut c = (s3 >> 32) & 4294967295
        mut j = 1
        while j < n {
            let s4: i64 = t[j] + u * m[j] + c
            mut t[j - 1] = s4 & 4294967295
            mut c = (s4 >> 32) & 4294967295
            mut j = j + 1
        }
        let s5: i64 = t[n] + c
        mut t[n - 1] = s5 & 4294967295
        mut t[n] = t[n + 1] + ((s5 >> 32) & 4294967295)
        mut i = i + 1
    }
    // below 2 m: once more m off when it is at least m
    let big: i64 = t[n]
    if big == 0 {
        mut big = 1
        mut i = n - 1
        let go: i64 = 1
        while i >= 0 && go == 1 {
            if t[i] < m[i] {
                mut big = 0
                mut go = 0
            }
            if t[i] > m[i] { mut go = 0 }
            mut i = i - 1
        }
    }
    if big != 0 {
        let c: i64 = 0
        mut i = 0
        while i < n {
            let s: i64 = t[i] - m[i] - c
            mut t[i] = s & 4294967295
            mut c = (s >> 32) & 1
            mut i = i + 1
        }
    }
    mut r = 0
}

// out = a b / R modulo m.  out may be a or b.
fn bn_mont(m: *BnMod, a: [i64], b: [i64], out: [i64]) (r: i64) {
    mut r = bn_mont_k(m.t, a, b, m.m, m.minv, m.n)
    for i in 0..m.n {
        mut out[i] = m.t[i]
    }
}

// The context of arithmetic modulo the odd number md (its length is the
// number of digits); 0 when it is even or its top digit is 0.
fn bn_mod_new(md: [i64]) (r: *BnMod) {
    mut r = 0
    let n: i64 = md.len
    if n == 0 || (md[0] & 1) == 0 || md[n - 1] == 0 { return }
    let c = make(BnMod)
    mut c.n = n
    mut c.m = bn_new(n)
    let e: i64 = bn_copy(md, c.m)
    // -1 / m modulo 2^32 by Newton's steps: x = x (2 - m x)
    let x: i64 = 1
    for k in 0..5 {
        mut x = (x * (2 - md[0] * x)) & 4294967295
    }
    mut c.minv = (0 - x) & 4294967295
    mut c.t = bn_new(n + 2)
    mut c.a = bn_new(n)
    mut c.b = bn_new(n)
    // R modulo m and R^2 modulo m by doubling 1
    mut c.one = bn_new(n)
    mut c.rr = bn_new(n)
    let v: [i64] = bn_new(n + 1)
    mut v[0] = 1
    let w: [i64] = bn_new(n + 1)
    let mm: [i64] = bn_new(n + 1)
    mut e = bn_copy(md, mm)
    for k in 0..64 * n {
        mut e = bn_add(v, v, v)
        if bn_cmp(v, mm) >= 0 { mut e = bn_sub(v, mm, v) }
        if k == 32 * n - 1 { mut e = bn_copy(v, c.one) }
    }
    mut e = bn_copy(v, c.rr)
    free(v)
    free(w)
    free(mm)
    mut r = c
}

fn bn_mod_free(m: *BnMod) {
    free(m.m)
    free(m.rr)
    free(m.one)
    free(m.t)
    free(m.a)
    free(m.b)
    free(m)
}

// x R modulo m, for x below m.
fn bn_to_mont(m: *BnMod, x: [i64], out: [i64]) (r: i64) {
    mut r = bn_mont(m, x, m.rr, out)
}

// x / R modulo m: from the form of Montgomery back.
fn bn_from_mont(m: *BnMod, x: [i64], out: [i64]) (r: i64) {
    mut r = bn_set(m.b, 1)
    mut r = bn_mont(m, x, m.b, out)
}

// out = x^e modulo m, for x below m (not in the form of Montgomery) and
// the exponent e in big-endian bytes.
fn bn_mod_exp(m: *BnMod, x: [i64], e: [u8], out: [i64]) (r: i64) {
    let base: [i64] = bn_new(m.n)
    let acc: [i64] = bn_new(m.n)
    mut r = bn_to_mont(m, x, base)
    mut r = bn_copy(m.one, acc)
    for k in 0..e.len * 8 {
        let bit: i64 = (e[k / 8] >> (7 - k % 8)) & 1
        mut r = bn_mont(m, acc, acc, acc)
        if bit == 1 { mut r = bn_mont(m, acc, base, acc) }
    }
    mut r = bn_from_mont(m, acc, out)
    free(base)
    free(acc)
}

// out = a + b modulo m, out = a - b modulo m, for a and b below m (in
// any form).
fn bn_mod_add(m: *BnMod, a: [i64], b: [i64], out: [i64]) (r: i64) {
    let c: i64 = bn_add(a, b, out)
    if c == 1 || bn_cmp(out, m.m) >= 0 { mut c = bn_sub(out, m.m, out) }
    mut r = 0
}

fn bn_mod_sub(m: *BnMod, a: [i64], b: [i64], out: [i64]) (r: i64) {
    let c: i64 = bn_sub(a, b, out)
    if c == 1 { mut c = bn_add(out, m.m, out) }
    mut r = 0
}

// out = 1 / x modulo m for a prime m (x^(m - 2)), x not in the form of
// Montgomery.
fn bn_mod_inv(m: *BnMod, x: [i64], out: [i64]) (r: i64) {
    let two: [i64] = bn_new(m.n)
    let e: [i64] = bn_new(m.n)
    mut r = bn_set(two, 2)
    mut r = bn_sub(m.m, two, e)
    let eb: [u8] = make([u8], m.n * 4)
    mut r = bn_to_bytes(e, eb)
    mut r = bn_mod_exp(m, x, eb, out)
    free(two)
    free(e)
    free(eb)
}
