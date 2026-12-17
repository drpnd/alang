// examples/zkp/group.al: the group in which the zero-knowledge proofs of
// examples/zkp compute, and what else they share.
//
// The group is the one of Ed25519 (RFC 8032): the points of the curve
// edwards25519, -x^2 + y^2 = 1 + d x^2 y^2 with numbers modulo
// p = 2^255 - 19, that are multiples of its base point B.  It has a prime
// number of elements, l = 2^252 + 27742317777372353535851937790883648493,
// and nobody knows how to find x from x B (the discrete logarithm of x B)
// in much fewer than 2^126 steps.  The numbers modulo p are those of
// X25519 in lib/secure.al.
//
// A point is 40 words: X, Y, Z and T, 10 digits each (extended
// coordinates: x = X / Z, y = Y / Z, x y = T / Z).  A scalar, a number
// modulo l, is 8 words, the digits of 32 bits, the lowest first.  As
// bytes a point is 32 (y, and the lowest bit of x in the highest bit)
// and a scalar 32 (the lowest byte first), as in Ed25519.
//
// The parts: Bytes and words, Numbers modulo p, Points, Scalars, Hashes,
// Setup.  group_setup() must run before anything else.
//
// These are examples to learn from, not reviewed cryptography: the time
// that the functions here take depends on the secrets.
//
// Import it as import "examples/zkp/group.al" (from the top of the
// repository).

import "lib/secure.al"

let g_d2: [i64]           // 2 d
let g_dd: [i64]           // d
let g_sqrtm1: [i64]       // a square root of -1
let g_exp_inv: [u8]       // p - 2: f^(p - 2) is 1 / f
let g_exp_root: [u8]      // (p - 5) / 8, for square roots
let g_ell: [i64]          // l, as the digits of a scalar
let g_one: [i64]          // the scalar 1
let g_base: [i64]         // the base point B
let g_hgen: [i64]         // H, a second generator (Hashes)

// === Bytes and words ===

// The value of the hexadecimal digit c, or -1.
fn hex_digit(c: i64) (r: i64) {
    mut r = 0 - 1
    if c >= '0' && c <= '9' {
        mut r = c - '0'
    }
    if c >= 'a' && c <= 'f' {
        mut r = c - 'a' + 10
    }
    if c >= 'A' && c <= 'F' {
        mut r = c - 'A' + 10
    }
}

// The hexadecimal text s into the bytes out: 1, or 0 when s is not
// 2 * out.len digits.
fn hex_read(out: [u8], s: [u8]) (r: i64) {
    mut r = 0
    if s.len == out.len * 2 {
        mut r = 1
        for i in 0..out.len {
            let hi: i64 = hex_digit(s[2 * i])
            let lo: i64 = hex_digit(s[2 * i + 1])
            if hi < 0 || lo < 0 {
                mut r = 0
            }
            mut out[i] = ((hi << 4) | lo) & 255
        }
    }
}

// The bytes p as hexadecimal digits at the end of the buffer b.
fn hex_add(b: i64, p: [u8]) (r: i64) {
    mut r = buf_room(b, p.len * 2)
    for i in 0..p.len {
        mut r = buf_hex(b, p[i], 2)
    }
}

// Write the buffer b and a line end to the standard output, and empty b.
fn say(b: i64) (r: i64) {
    mut r = buf_byte(b, 10)
    mut r = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = buf_clear(b)
}

// A new buffer (lib/buf.al) at 24 bytes of its own: buf_free(b) gives
// back its bytes, __release(b, 24) the 24.
fn new_buf() (r: i64) {
    mut r = __malloc(24)
    let e: i64 = buf_init(r, 256)
}

// Argument i of the program.
fn arg(argv: i64, i: i64) (r: [u8]) {
    let p: i64 = __mem_load(argv + i * 8)
    mut r = view([u8], p, buf_cstr_len(p))
}

// 1 when the bytes s are the text t (a string).
fn text_is(s: [u8], t: string) (r: i64) {
    mut r = 0
    if s.len == buf_cstr_len(t) {
        mut r = 1
        for i in 0..s.len {
            if s[i] != __byte_load(t, i) {
                mut r = 0
            }
        }
    }
}

// The decimal number s, or -1 when it is none (or above 2^63 - 1).
fn number(s: [u8]) (r: i64) {
    let ok: i64 = 0
    mut r = 0
    if s.len > 0 && s.len <= 19 {
        mut ok = 1
        for i in 0..s.len {
            let d: i64 = s[i] - '0'
            if d < 0 || d > 9 {
                mut ok = 0
                mut d = 0
            }
            if r > (9223372036854775807 - d) / 10 {
                mut ok = 0
                mut r = 0
            }
            mut r = r * 10 + d
        }
    }
    if ok == 0 {
        mut r = 0 - 1
    }
}

// 1 when the bytes p and q are the same.
fn same_bytes(p: [u8], q: [u8]) (r: i64) {
    mut r = 0
    if p.len == q.len {
        mut r = 1
        for i in 0..p.len {
            if p[i] != q[i] {
                mut r = 0
            }
        }
    }
}

// n random bytes into p; the program stops when there are none.
fn random_bytes(p: [u8]) (r: i64) {
    mut r = secure_random(p.ptr, p.len)
    if r == 0 {
        __print_str_ln("no random bytes (/dev/urandom)")
        __os_exit(2)
    }
}

// A random number from 0 to n - 1 (n > 0), without bias.
fn random_below(n: i64) (r: i64) {
    let b: [u8] = view([u8], __alloca(8), 8)
    // the multiple of n below 2^62 above which numbers are drawn again
    let top: i64 = 4611686018427387904 - 4611686018427387904 % n
    mut r = top
    while r >= top {
        mut r = random_bytes(b)
        mut r = 0
        for i in 0..8 {
            mut r = r | (b[i] << (8 * i))
        }
        mut r = r & 4611686018427387903
    }
    mut r = r % n
}

// === Numbers modulo p ===
//
// Ten digits with a sign (lib/secure.al, "X25519").  Every function
// gives digits with carries, which the next multiplication may take.

// h = f g
fn fe_mul(h: [i64], f: [i64], g: [i64]) (r: i64) {
    let m: i64 = __alloca(80)
    mut r = x25519_mul(h, f, g, view([i64], m, 10))
}

// h = f + g
fn fe_add(h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = x25519_add(h, f, g, 1)
    mut r = x25519_carry(h, h)
}

// h = f - g
fn fe_sub(h: [i64], f: [i64], g: [i64]) (r: i64) {
    mut r = x25519_add(h, f, g, 0 - 1)
    mut r = x25519_carry(h, h)
}

// h = -f
fn fe_neg(h: [i64], f: [i64]) (r: i64) {
    for i in 0..10 {
        mut h[i] = 0 - f[i]
    }
    mut r = 0
}

// h = v, a small number
fn fe_set(h: [i64], v: i64) (r: i64) {
    for i in 0..10 {
        mut h[i] = 0
    }
    mut h[0] = v
    mut r = 0
}

fn fe_copy(h: [i64], f: [i64]) (r: i64) {
    for i in 0..10 {
        mut h[i] = f[i]
    }
    mut r = 0
}

// f as 32 bytes, from 0 to p - 1.
fn fe_bytes(out: [u8], f: [i64]) (r: i64) {
    let t: [i64] = view([i64], __alloca(80), 10)
    mut r = fe_copy(t, f)
    mut r = x25519_write(t, out)
}

// 1 when f = g modulo p.
fn fe_eq(f: [i64], g: [i64]) (r: i64) {
    let a: [u8] = view([u8], __alloca(32), 32)
    let b: [u8] = view([u8], __alloca(32), 32)
    mut r = fe_bytes(a, f)
    mut r = fe_bytes(b, g)
    mut r = same_bytes(a, b)
}

// The lowest bit of f (from 0 to p - 1): 1 when RFC 8032 calls f
// negative.
fn fe_odd(f: [i64]) (r: i64) {
    let a: [u8] = view([u8], __alloca(32), 32)
    mut r = fe_bytes(a, f)
    mut r = a[0] & 1
}

fn fe_is_zero(f: [i64]) (r: i64) {
    let a: [u8] = view([u8], __alloca(32), 32)
    mut r = fe_bytes(a, f)
    mut r = 1
    for i in 0..32 {
        if a[i] != 0 {
            mut r = 0
        }
    }
}

// h = f^e, where the 32 bytes e (the lowest first) are below 2^255.
fn fe_pow(h: [i64], f: [i64], e: [u8]) (r: i64) {
    let a: [i64] = view([i64], __alloca(80), 10)
    let i: i64 = 254
    mut r = fe_set(a, 1)
    while i >= 0 {
        mut r = fe_mul(a, a, a)
        if ((e[i >> 3] >> (i & 7)) & 1) == 1 {
            mut r = fe_mul(a, a, f)
        }
        mut i = i - 1
    }
    mut r = fe_copy(h, a)
}

// A number from 64 hexadecimal digits, the lowest byte first.
fn fe_hex(s: string) (r: [i64]) {
    let b: [u8] = make([u8], 32)
    mut r = make([i64], 10)
    let e: i64 = hex_read(b, view([u8], s, 64))
    mut e = x25519_read(r, b)
}

// === Points ===
//
// p[0..10] is X, p[10..20] Y, p[20..30] Z and p[30..40] T.

// A point that lives as long as the program.
fn pt_new() (r: [i64]) {
    mut r = make([i64], 40)
}

// The neutral element, 0 B: x = 0, y = 1.
fn pt_zero(p: [i64]) (r: i64) {
    for i in 0..40 {
        mut p[i] = 0
    }
    mut p[10] = 1
    mut p[20] = 1
    mut r = 0
}

fn pt_copy(p: [i64], q: [i64]) (r: i64) {
    for i in 0..40 {
        mut p[i] = q[i]
    }
    mut r = 0
}

// s = p + q, also when p = q: the formula holds for any two points of
// the curve (add-2008-hwcd-3 for a = -1, as in RFC 8032).
fn pt_add(s: [i64], p: [i64], q: [i64]) (r: i64) {
    let m: i64 = __alloca(720)
    let a: [i64] = view([i64], m, 10)
    let b: [i64] = view([i64], m + 80, 10)
    let c: [i64] = view([i64], m + 160, 10)
    let d: [i64] = view([i64], m + 240, 10)
    let e: [i64] = view([i64], m + 320, 10)
    let f: [i64] = view([i64], m + 400, 10)
    let g: [i64] = view([i64], m + 480, 10)
    let h: [i64] = view([i64], m + 560, 10)
    let u: [i64] = view([i64], m + 640, 10)
    // a = (Y1 - X1)(Y2 - X2), b = (Y1 + X1)(Y2 + X2)
    mut r = fe_sub(a, p[10..20], p[0..10])
    mut r = fe_sub(u, q[10..20], q[0..10])
    mut r = fe_mul(a, a, u)
    mut r = fe_add(b, p[10..20], p[0..10])
    mut r = fe_add(u, q[10..20], q[0..10])
    mut r = fe_mul(b, b, u)
    // c = 2 d T1 T2, d = 2 Z1 Z2
    mut r = fe_mul(c, p[30..40], g_d2)
    mut r = fe_mul(c, c, q[30..40])
    mut r = fe_mul(d, p[20..30], q[20..30])
    mut r = fe_add(d, d, d)
    mut r = fe_sub(e, b, a)
    mut r = fe_sub(f, d, c)
    mut r = fe_add(g, d, c)
    mut r = fe_add(h, b, a)
    // s may be p or q: it is written only now
    mut r = fe_mul(s[0..10], e, f)
    mut r = fe_mul(s[10..20], g, h)
    mut r = fe_mul(s[20..30], f, g)
    mut r = fe_mul(s[30..40], e, h)
}

// s = -p
fn pt_neg(s: [i64], p: [i64]) (r: i64) {
    mut r = pt_copy(s, p)
    mut r = fe_neg(s[0..10], p[0..10])
    mut r = fe_neg(s[30..40], p[30..40])
}

// s = p - q
fn pt_sub(s: [i64], p: [i64], q: [i64]) (r: i64) {
    let t: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_neg(t, q)
    mut r = pt_add(s, p, t)
}

// s = k p, k a scalar (8 digits, any number below 2^256): double and
// add, from the highest bit.
fn pt_mul(s: [i64], p: [i64], k: [i64]) (r: i64) {
    let acc: [i64] = view([i64], __alloca(320), 40)
    let i: i64 = 255
    mut r = pt_zero(acc)
    while i >= 0 {
        mut r = pt_add(acc, acc, acc)
        if ((k[i >> 5] >> (i & 31)) & 1) == 1 {
            mut r = pt_add(acc, acc, p)
        }
        mut i = i - 1
    }
    mut r = pt_copy(s, acc)
}

// s = k B
fn pt_mul_base(s: [i64], k: [i64]) (r: i64) {
    mut r = pt_mul(s, g_base, k)
}

// 1 when p and q are the same point: X1 / Z1 = X2 / Z2, Y1 / Z1 = Y2 / Z2.
fn pt_eq(p: [i64], q: [i64]) (r: i64) {
    let a: [i64] = view([i64], __alloca(80), 10)
    let b: [i64] = view([i64], __alloca(80), 10)
    mut r = fe_mul(a, p[0..10], q[20..30])
    mut r = fe_mul(b, q[0..10], p[20..30])
    let same_x: i64 = fe_eq(a, b)
    mut r = fe_mul(a, p[10..20], q[20..30])
    mut r = fe_mul(b, q[10..20], p[20..30])
    mut r = same_x & fe_eq(a, b)
}

fn pt_is_zero(p: [i64]) (r: i64) {
    let z: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_zero(z)
    mut r = pt_eq(p, z)
}

// p as 32 bytes: y, and in the highest bit the lowest bit of x.
fn pt_bytes(out: [u8], p: [i64]) (r: i64) {
    let zi: [i64] = view([i64], __alloca(80), 10)
    let x: [i64] = view([i64], __alloca(80), 10)
    let y: [i64] = view([i64], __alloca(80), 10)
    mut r = fe_pow(zi, p[20..30], g_exp_inv)
    mut r = fe_mul(x, p[0..10], zi)
    mut r = fe_mul(y, p[10..20], zi)
    mut r = fe_bytes(out, y)
    mut out[31] = out[31] | (fe_odd(x) << 7)
}

// The point of the curve with the 32 bytes s: 1, or 0 when there is
// none.  It may be outside the group (pt_read checks that).
//
// x^2 = (y^2 - 1) / (d y^2 + 1) = u / v, and a root of u / v is
// u v^3 (u v^7)^((p - 5) / 8) or that times the root of -1 (RFC 8032,
// 5.1.3).
fn pt_read_curve(p: [i64], s: [u8]) (r: i64) {
    let m: i64 = __alloca(480)
    let y: [i64] = view([i64], m, 10)
    let u: [i64] = view([i64], m + 80, 10)
    let v: [i64] = view([i64], m + 160, 10)
    let w: [i64] = view([i64], m + 240, 10)
    let x: [i64] = view([i64], m + 320, 10)
    let t: [i64] = view([i64], m + 400, 10)
    let sign: i64 = s[31] >> 7
    mut r = x25519_read(y, s)
    mut r = fe_mul(t, y, y)
    mut r = fe_set(u, 1)
    mut r = fe_sub(u, t, u)                 // u = y^2 - 1
    mut r = fe_mul(v, t, g_dd)
    mut r = fe_set(t, 1)
    mut r = fe_add(v, v, t)                 // v = d y^2 + 1
    mut r = fe_mul(w, v, v)
    mut r = fe_mul(w, w, v)                 // v^3
    mut r = fe_mul(x, u, w)                 // u v^3
    mut r = fe_mul(t, w, w)
    mut r = fe_mul(t, t, v)
    mut r = fe_mul(t, t, u)                 // u v^7
    mut r = fe_pow(t, t, g_exp_root)
    mut r = fe_mul(x, x, t)
    // v x^2 is u, or -u (then x times the root of -1), or the point is
    // not on the curve
    mut r = fe_mul(t, x, x)
    mut r = fe_mul(t, t, v)
    mut r = 1
    if fe_eq(t, u) == 0 {
        mut r = fe_neg(u, u)
        if fe_eq(t, u) == 1 {
            mut r = fe_mul(x, x, g_sqrtm1)
            mut r = 1
        } else {
            mut r = 0
        }
    }
    // x = 0 has no sign
    if fe_is_zero(x) == 1 && sign == 1 {
        mut r = 0
    }
    let e: i64 = 0
    if fe_odd(x) != sign {
        mut e = fe_neg(x, x)
    }
    if r == 1 {
        mut e = fe_copy(p[0..10], x)
        mut e = fe_copy(p[10..20], y)
        mut e = fe_set(p[20..30], 1)
        mut e = fe_mul(p[30..40], x, y)
    }
}

// 1 when p is in the group: l p = 0.  The curve has 8 l points; the
// others have a part of order 2, 4 or 8 that could let a cheat through.
fn pt_in_group(p: [i64]) (r: i64) {
    let t: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul(t, p, g_ell)
    mut r = pt_is_zero(t)
}

// The element of the group with the 32 bytes s: 1, or 0 when s are not
// the bytes of one (not on the curve, not written as pt_bytes writes, or
// outside the group).
fn pt_read(p: [i64], s: [u8]) (r: i64) {
    let back: [u8] = view([u8], __alloca(32), 32)
    mut r = 0
    if s.len == 32 {
        mut r = pt_read_curve(p, s)
    }
    if r == 1 {
        mut r = pt_bytes(back, p)
        mut r = same_bytes(back, s)
    }
    if r == 1 {
        mut r = pt_in_group(p)
    }
}

// === Scalars ===
//
// 8 digits of 32 bits, the lowest first, from 0 to l - 1.

fn sc_new() (r: [i64]) {
    mut r = make([i64], 8)
}

// s = v, a number from 0 to 2^63 - 1
fn sc_set(s: [i64], v: i64) (r: i64) {
    for i in 0..8 {
        mut s[i] = 0
    }
    mut s[0] = v & 4294967295
    mut s[1] = v >> 32
    mut r = 0
}

fn sc_copy(s: [i64], a: [i64]) (r: i64) {
    for i in 0..8 {
        mut s[i] = a[i]
    }
    mut r = 0
}

fn sc_eq(a: [i64], b: [i64]) (r: i64) {
    mut r = 1
    for i in 0..8 {
        if a[i] != b[i] {
            mut r = 0
        }
    }
}

// 1 when the digits s are l or more.
fn sc_big(s: [i64]) (r: i64) {
    let i: i64 = 7
    let go: i64 = 1
    mut r = 1
    while go == 1 && i >= 0 {
        // the highest digit that differs decides
        if s[i] != g_ell[i] {
            mut r = 0
            if s[i] > g_ell[i] {
                mut r = 1
            }
            mut go = 0
        }
        mut i = i - 1
    }
}

// s = s - l when s is l or more.
fn sc_reduce(s: [i64]) (r: i64) {
    mut r = 0
    if sc_big(s) == 1 {
        let borrow: i64 = 0
        for i in 0..8 {
            let v: i64 = s[i] - g_ell[i] - borrow
            mut borrow = 0
            if v < 0 {
                mut v = v + 4294967296
                mut borrow = 1
            }
            mut s[i] = v
        }
    }
}

// s = a + b
fn sc_add(s: [i64], a: [i64], b: [i64]) (r: i64) {
    let c: i64 = 0
    for i in 0..8 {
        let v: i64 = a[i] + b[i] + c
        mut s[i] = v & 4294967295
        mut c = v >> 32
    }
    mut r = sc_reduce(s)
}

// s = -a
fn sc_neg(s: [i64], a: [i64]) (r: i64) {
    let borrow: i64 = 0
    for i in 0..8 {
        let v: i64 = g_ell[i] - a[i] - borrow
        mut borrow = 0
        if v < 0 {
            mut v = v + 4294967296
            mut borrow = 1
        }
        mut s[i] = v
    }
    // l - 0 is l
    mut r = sc_reduce(s)
}

// s = a - b
fn sc_sub(s: [i64], a: [i64], b: [i64]) (r: i64) {
    let t: [i64] = view([i64], __alloca(64), 8)
    mut r = sc_neg(t, b)
    mut r = sc_add(s, a, t)
}

// s = a b: double and add, from the highest bit of a.
fn sc_mul(s: [i64], a: [i64], b: [i64]) (r: i64) {
    let acc: [i64] = view([i64], __alloca(64), 8)
    let i: i64 = 255
    mut r = sc_set(acc, 0)
    while i >= 0 {
        mut r = sc_add(acc, acc, acc)
        if ((a[i >> 5] >> (i & 31)) & 1) == 1 {
            mut r = sc_add(acc, acc, b)
        }
        mut i = i - 1
    }
    mut r = sc_copy(s, acc)
}

// s = 1 / a = a^(l - 2) (a is not 0).
fn sc_inv(s: [i64], a: [i64]) (r: i64) {
    let acc: [i64] = view([i64], __alloca(64), 8)
    let e: [i64] = view([i64], __alloca(64), 8)
    let i: i64 = 255
    mut r = sc_copy(e, g_ell)
    mut e[0] = e[0] - 2                     // the lowest digit of l is odd and big
    mut r = sc_set(acc, 1)
    while i >= 0 {
        mut r = sc_mul(acc, acc, acc)
        if ((e[i >> 5] >> (i & 31)) & 1) == 1 {
            mut r = sc_mul(acc, acc, a)
        }
        mut i = i - 1
    }
    mut r = sc_copy(s, acc)
}

// s = the number of the bytes w (the lowest first, any length) modulo l:
// twice and the next bit, from the highest.
fn sc_from_bytes(s: [i64], w: [u8]) (r: i64) {
    let i: i64 = w.len * 8 - 1
    mut r = sc_set(s, 0)
    while i >= 0 {
        mut r = sc_add(s, s, s)
        if ((w[i >> 3] >> (i & 7)) & 1) == 1 {
            mut r = sc_add(s, s, g_one)
        }
        mut i = i - 1
    }
}

// The scalar of the 32 bytes w: 1, or 0 when they are l or more (a
// scalar has one way to be written, so that a proof has one too).
fn sc_read(s: [i64], w: [u8]) (r: i64) {
    mut r = 0
    if w.len == 32 {
        for i in 0..8 {
            let at: i64 = i * 4
            mut s[i] = w[at] | (w[at + 1] << 8) | (w[at + 2] << 16) | (w[at + 3] << 24)
        }
        mut r = 1 - sc_big(s)
    }
}

// s as 32 bytes.
fn sc_bytes(out: [u8], s: [i64]) (r: i64) {
    for i in 0..32 {
        mut out[i] = (s[i >> 2] >> ((i & 3) * 8)) & 255
    }
    mut r = 0
}

// A random scalar: 64 random bytes modulo l, as good as uniform.
fn sc_random(s: [i64]) (r: i64) {
    let w: [u8] = view([u8], __alloca(64), 64)
    mut r = random_bytes(w)
    mut r = sc_from_bytes(s, w)
}

// === Hashes ===
//
// The Fiat-Shamir transform turns a proof in which the verifier draws a
// random challenge into one that anybody can check later: the challenge
// is the hash of everything that the prover has said until then (the
// transcript).  The transcripts here are buffers (lib/buf.al) that
// begin with the name of the proof.

// A transcript that begins with the text label.
fn tr_new(label: string) (r: i64) {
    mut r = new_buf()
    let e: i64 = buf_str(r, label)
    mut e = buf_byte(r, 0)
}

// The number v as 8 bytes at the end of the transcript t.
fn tr_number(t: i64, v: i64) (r: i64) {
    let b: [u8] = view([u8], __alloca(8), 8)
    for i in 0..8 {
        mut b[i] = (v >> (8 * i)) & 255
    }
    mut r = buf_add(t, b)
}

// The challenge of the transcript t so far: the 64 bytes SHA-256(0, t)
// SHA-256(1, t) modulo l.  Its 32 bytes go at the end of t, so that the
// next challenge depends on it.
fn tr_draw(c: [i64], t: i64) (r: i64) {
    let n: i64 = buf_len(t)
    let w: [u8] = view([u8], __alloca(64), 64)
    let m: i64 = __malloc(n + 1)
    mut r = buf_copy(m + 1, buf_ptr(t), n)
    __byte_store(m, 0, 0)
    mut r = sha256(view([u8], m, n + 1), w[0..32])
    __byte_store(m, 0, 1)
    mut r = sha256(view([u8], m, n + 1), w[32..64])
    mut r = __release(m, n + 1)
    mut r = sc_from_bytes(c, w)
    mut r = tr_scalar(t, c)
}

// The 32 bytes of the scalar s at the end of the transcript t.
fn tr_scalar(t: i64, s: [i64]) (r: i64) {
    let b: [u8] = view([u8], __alloca(32), 32)
    mut r = sc_bytes(b, s)
    mut r = buf_add(t, b)
}

// The challenge of the transcript t, which is given back.
fn tr_challenge(c: [i64], t: i64) (r: i64) {
    mut r = tr_draw(c, t)
    mut r = buf_free(t)
    mut r = __release(t, 24)
}

// A point of the group of which nobody knows the discrete logarithm: y
// is SHA-256 of the bytes label and a counter, x the even root, and the
// point times 8 is in the group.  The first counter from 0 for which
// this gives a point other than 0.
fn pt_hash(p: [i64], label: [u8]) (r: i64) {
    let y: [u8] = view([u8], __alloca(32), 32)
    let eight: [i64] = view([i64], __alloca(64), 8)
    let k: i64 = 0
    let go: i64 = 1
    mut r = sc_set(eight, 8)
    while go == 1 {
        let t: i64 = new_buf()
        mut r = buf_add(t, label)
        mut r = buf_byte(t, k)
        mut r = sha256(buf_view(t), y)
        mut r = buf_free(t)
        mut r = __release(t, 24)
        mut y[31] = y[31] & 127
        if pt_read_curve(p, y) == 1 {
            mut r = pt_mul(p, p, eight)
            if pt_is_zero(p) == 0 {
                mut go = 0
            }
        }
        mut k = k + 1
    }
    mut r = k - 1
}

// The same for the text label (a string).
fn pt_from_label(p: [i64], label: string) (r: i64) {
    mut r = pt_hash(p, view([u8], label, buf_cstr_len(label)))
}

// === Setup ===

fn group_setup() (r: i64) {
    let b: [u8] = make([u8], 32)
    mut g_dd = fe_hex("a3785913ca4deb75abd841414d0a700098e879777940c78c73fe6f2bee6c0352")
    mut g_d2 = fe_hex("59f1b226949bd6eb56b183829a14e00030d1f3eef2808e19e7fcdf56dcd90624")
    mut g_sqrtm1 = fe_hex("b0a00e4a271beec478e42fad0618432fa7d7fb3d99004d2b0bdfc14f8024832b")
    mut g_exp_inv = make([u8], 32)
    mut r = hex_read(g_exp_inv, view([u8], "ebffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f", 64))
    mut g_exp_root = make([u8], 32)
    mut r = hex_read(g_exp_root, view([u8], "fdffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff0f", 64))
    mut g_ell = sc_new()
    mut r = hex_read(b, view([u8], "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010", 64))
    for i in 0..8 {
        let at: i64 = i * 4
        mut g_ell[i] = b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24)
    }
    mut g_one = sc_new()
    mut r = sc_set(g_one, 1)
    // B: y = 4/5, x even
    mut g_base = pt_new()
    mut r = hex_read(b, view([u8], "5866666666666666666666666666666666666666666666666666666666666666", 64))
    mut r = pt_read_curve(g_base, b)
    mut g_hgen = pt_new()
    mut r = pt_from_label(g_hgen, "alang zkp examples: the generator H")
    mut r = 0
}
