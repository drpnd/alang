// lib/tests/ristretto255_test.al: lib/ristretto255.al by commands on the
// standard input, one per line, bytes in hex ("-" for none), for
// lib/tests/ristretto255_check.py.  Each prints one line:
//
//   mul K          K (little-endian, mod l) times the generator, encoded
//   add A B        A + B of two encodings
//   neg A          -A
//   dec S          the element again, or -1 when S is no encoding
//   derive I       the element of 64 bytes
//   msm A K B L    A K + B L + ...
//   eq A B         1 when A and B decode to the same element
//   sc K / scinv K / scmul K L     K mod l, 1 / K, K L (32 bytes)
//   time           microseconds of each operation

import "lib/ristretto255.al"
import "lib/os.al"
import "lib/time.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 87 }
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn line(p: [u8]) (r: i64) {
    let out: [u8] = make([u8], p.len * 2 + 2)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + 48 + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + 48 + ((v & 15) / 10) * 39
    }
    __print_str_ln(out.ptr)
    free(out)
    mut r = 0
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

fn count_words() (r: i64) {
    let at: i64 = g_at
    mut r = 0
    while g_at < g_in.len && g_in[g_at] != '\n' {
        while g_at < g_in.len && g_in[g_at] == ' ' { mut g_at = g_at + 1 }
        if g_at < g_in.len && g_in[g_at] != '\n' {
            mut r = r + 1
            while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' { mut g_at = g_at + 1 }
        }
    }
    mut g_at = at
}

fn us(t0: i64, n: i64) (r: i64) {
    mut r = (time_clock_ns() - t0) / n / 1000
}

fn main() (r: i64) {
    let cap: i64 = 1 << 22
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = os_read(os_stdin(), g_in[n..cap])
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let c: i64 = r255_new()
    let e: i64 = 0
    let o: [u8] = make([u8], 32)
    let s: i64 = r255_sc_new(c)
    let t: i64 = r255_sc_new(c)
    let p: i64 = r255_point_new(c)
    let q: i64 = r255_point_new(c)
    while g_at < g_in.len {
        let w: [u8] = word()
        if is(w, "mul") {
            let kb: [u8] = bytes()
            mut e = r255_sc_from_bytes(c, s, kb.ptr, kb.len)
            mut e = r255_mul(c, public(p), r255_base(c), s)
            mut e = r255_encode(c, o.ptr, p)
            mut e = line(o)
        }
        if is(w, "add") || is(w, "eq") {
            let a: [u8] = bytes()
            let b: [u8] = bytes()
            let ok: i64 = r255_decode(c, p, a.ptr) | r255_decode(c, q, b.ptr)
            if ok != 0 {
                println(ok)
            } else if is(w, "add") {
                mut e = r255_add(c, p, p, q)
                mut e = r255_encode(c, o.ptr, p)
                mut e = line(o)
            } else {
                println(r255_eq(c, p, q))
            }
        }
        if is(w, "neg") {
            let a: [u8] = bytes()
            mut e = r255_decode(c, p, a.ptr)
            mut e = r255_neg(c, p, p)
            mut e = r255_encode(c, o.ptr, p)
            mut e = line(o)
        }
        if is(w, "dec") {
            let a: [u8] = bytes()
            let ok: i64 = -1
            if a.len == 32 { mut ok = r255_decode(c, p, a.ptr) }
            if ok != 0 {
                println(ok)
            } else {
                mut e = r255_encode(c, o.ptr, p)
                mut e = line(o)
            }
        }
        if is(w, "derive") {
            let a: [u8] = bytes()
            mut e = r255_derive(c, p, a.ptr)
            mut e = r255_encode(c, o.ptr, p)
            mut e = line(o)
        }
        if is(w, "msm") {
            let m: i64 = count_words() / 2
            let ps: i64 = __malloc(m * 320 + 8)
            let ks: i64 = __malloc(m * 80 + 8)
            let ok: i64 = 0
            for i in 0..m {
                let a: [u8] = bytes()
                let kb: [u8] = bytes()
                mut ok = ok | r255_decode(c, ps + i * 320, a.ptr)
                mut e = r255_sc_from_bytes(c, ks + i * 80, kb.ptr, kb.len)
            }
            mut e = r255_msm(c, public(p), ps, ks, m)
            if ok != 0 {
                println(ok)
            } else {
                mut e = r255_encode(c, o.ptr, p)
                mut e = line(o)
            }
            __release(ps, m * 320 + 8)
            __release(ks, m * 80 + 8)
        }
        if is(w, "sc") || is(w, "scinv") || is(w, "scmul") {
            let kb: [u8] = bytes()
            mut e = r255_sc_from_bytes(c, t, kb.ptr, kb.len)
            if is(w, "scinv") { mut e = r255_sc_inv(c, t, t) }
            if is(w, "scmul") {
                let lb: [u8] = bytes()
                let u: i64 = r255_sc_new(c)
                mut e = r255_sc_from_bytes(c, u, lb.ptr, lb.len)
                mut e = r255_sc_mul(c, t, t, u)
            }
            mut e = r255_sc_to_bytes(c, o.ptr, t)
            mut e = line(o)
        }
        if is(w, "time") {
            let kb: [u8] = make([u8], 32)
            for i in 0..31 { mut kb[i] = i * 7 + 3 }
            mut e = r255_sc_from_bytes(c, s, kb.ptr, 32)
            let t0: i64 = time_clock_ns()
            for i in 0..10 { mut e = r255_mul(c, public(p), r255_base(c), s) }
            print("mul ")
            print(us(t0, 10))
            mut t0 = time_clock_ns()
            for i in 0..10 { mut e = r255_encode(c, o.ptr, p) }
            print(" us, encode ")
            print(us(t0, 10))
            mut t0 = time_clock_ns()
            for i in 0..10 { mut e = r255_decode(c, q, o.ptr) }
            print(" us, decode ")
            print(us(t0, 10))
            println(" us")
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut e = r255_free(c)
    mut r = 0
}
