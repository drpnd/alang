// lib/tests/bls12381_test.al: lib/bls12381.al by commands on the standard
// input, one per line, numbers and bytes in hex ("-" for none), for
// lib/tests/bls12381_check.py.  Each prints one line:
//
//   g1mul K / g2mul K       K (a scalar, bytes mod r) times the generator,
//                           compressed
//   g1add A B / g2add A B   A + B of two compressed points
//   g1msm A K B L ...       A K + B L + ... (G1)
//   g2msm A K ...
//   g1dec S / g2dec S       the point again, or -1 when S is no point
//   h2c MSG DST             hash_to_curve to G1, compressed
//   xmd N MSG DST           expand_message_xmd, N bytes
//   pair P Q                e(P, Q) as 12 numbers of Fp (576 bytes)
//   pcheck P Q P Q ...      1 when the product of the pairings is 1
//   fr K                    K mod r (32 bytes)
//   frinv K / frmul K L     1 / K, K L mod r
//   time                    milliseconds of each operation

import "lib/bls12381.al"
import "lib/os.al"
import "lib/time.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == 32 {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != 32 && g_in[g_at] != 10 {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - 48
    if c >= 97 { mut r = c - 87 }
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

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - 48
    }
}

// the rest of the line as words of hex: how many
fn count_words() (r: i64) {
    let at: i64 = g_at
    mut r = 0
    while g_at < g_in.len && g_in[g_at] != 10 {
        while g_at < g_in.len && g_in[g_at] == 32 { mut g_at = g_at + 1 }
        if g_at < g_in.len && g_in[g_at] != 10 {
            mut r = r + 1
            while g_at < g_in.len && g_in[g_at] != 32 && g_in[g_at] != 10 { mut g_at = g_at + 1 }
        }
    }
    mut g_at = at
}

fn put(b: i64, out: [u8], k: i64) (r: i64) {
    if k < 0 {
        println(k)
    } else {
        mut r = line(out)
    }
}

fn ms(t0: i64, n: i64) (r: i64) {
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
    let b: i64 = bls_new()
    let e: i64 = 0
    let o1: [u8] = make([u8], 48)
    let o2: [u8] = make([u8], 96)
    let s: i64 = bls_fr_new(b)
    let p1: i64 = bls_g1_new(b)
    let p2: i64 = bls_g1_new(b)
    let q1: i64 = bls_g2_new(b)
    let q2: i64 = bls_g2_new(b)
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "g1mul") || is(c, "g2mul") {
            let kb: [u8] = bytes()
            mut e = bls_fr_from_bytes(b, s, kb.ptr, kb.len)
            if is(c, "g1mul") {
                mut e = bls_g1_mul(b, public(p1), bls_g1_base(b), s)
                mut e = bls_g1_to_bytes(b, o1.ptr, p1)
                mut e = line(public(o1))
            } else {
                mut e = bls_g2_mul(b, public(q1), bls_g2_base(b), s)
                mut e = bls_g2_to_bytes(b, o2.ptr, q1)
                mut e = line(public(o2))
            }
        }
        if is(c, "g1add") {
            let a: [u8] = bytes()
            let d: [u8] = bytes()
            let ok: i64 = bls_g1_from_bytes(b, p1, a.ptr) | bls_g1_from_bytes(b, p2, d.ptr)
            mut e = bls_g1_add(b, p1, p1, p2)
            mut e = bls_g1_to_bytes(b, o1.ptr, p1)
            mut e = put(b, public(o1), ok)
        }
        if is(c, "g2add") {
            let a: [u8] = bytes()
            let d: [u8] = bytes()
            let ok: i64 = bls_g2_from_bytes(b, q1, a.ptr) | bls_g2_from_bytes(b, q2, d.ptr)
            mut e = bls_g2_add(b, q1, q1, q2)
            mut e = bls_g2_to_bytes(b, o2.ptr, q1)
            mut e = put(b, public(o2), ok)
        }
        if is(c, "g1msm") || is(c, "g2msm") {
            let m: i64 = count_words() / 2
            let g2: i64 = 0
            if is(c, "g2msm") { mut g2 = 1 }
            let ps: i64 = bls_mem(m * 720 + 8)
            let ks: i64 = bls_mem(m * 80 + 8)
            let ok: i64 = 0
            for i in 0..m {
                let a: [u8] = bytes()
                let kb: [u8] = bytes()
                if g2 == 0 {
                    mut ok = ok | bls_g1_from_bytes(b, ps + i * 360, a.ptr)
                } else {
                    mut ok = ok | bls_g2_from_bytes(b, ps + i * 720, a.ptr)
                }
                mut e = bls_fr_from_bytes(b, ks + i * 80, kb.ptr, kb.len)
            }
            if g2 == 0 {
                mut e = bls_g1_msm(b, public(p1), ps, ks, m)
                mut e = bls_g1_to_bytes(b, o1.ptr, p1)
                mut e = put(b, public(o1), ok)
            } else {
                mut e = bls_g2_msm(b, public(q1), ps, ks, m)
                mut e = bls_g2_to_bytes(b, o2.ptr, q1)
                mut e = put(b, public(o2), ok)
            }
            mut e = bls_drop(ps, m * 720 + 8)
            mut e = bls_drop(ks, m * 80 + 8)
        }
        if is(c, "g1dec") {
            let a: [u8] = bytes()
            let ok: i64 = 0 - 1
            if a.len == 48 { mut ok = bls_g1_from_bytes(b, p1, a.ptr) }
            mut e = bls_g1_to_bytes(b, o1.ptr, p1)
            mut e = put(b, public(o1), ok)
        }
        if is(c, "g2dec") {
            let a: [u8] = bytes()
            let ok: i64 = 0 - 1
            if a.len == 96 { mut ok = bls_g2_from_bytes(b, q1, a.ptr) }
            mut e = bls_g2_to_bytes(b, o2.ptr, q1)
            mut e = put(b, public(o2), ok)
        }
        if is(c, "h2c") {
            let m: [u8] = bytes()
            let d: [u8] = bytes()
            mut e = bls_hash_to_g1(b, p1, m, d)
            mut e = bls_g1_to_bytes(b, o1.ptr, p1)
            mut e = line(public(o1))
        }
        if is(c, "xmd") {
            let len: i64 = num()
            let m: [u8] = bytes()
            let d: [u8] = bytes()
            let out: [u8] = make([u8], len)
            mut e = bls_expand_xmd(out, m, d)
            mut e = put(b, public(out), e)
            free(out)
        }
        if is(c, "pair") || is(c, "pcheck") {
            let m: i64 = count_words() / 2
            let ps: i64 = bls_mem(m * 360 + 8)
            let qs: i64 = bls_mem(m * 720 + 8)
            let ok: i64 = 0
            for i in 0..m {
                let a: [u8] = bytes()
                let d: [u8] = bytes()
                mut ok = ok | bls_g1_from_bytes(b, ps + i * 360, a.ptr) | bls_g2_from_bytes(b, qs + i * 720, d.ptr)
            }
            if is(c, "pair") {
                let f: i64 = bls_gt_new(b)
                let out: [u8] = make([u8], 576)
                mut e = bls_pairing(b, f, ps, qs, m)
                mut e = bls_gt_to_bytes(b, out.ptr, f)
                mut e = put(b, public(out), ok)
                mut e = bls_drop(f, bls_gt_size())
                free(out)
            } else {
                if ok < 0 { println(ok) } else { println(public(bls_pairing_check(b, ps, qs, m))) }
            }
            mut e = bls_drop(ps, m * 360 + 8)
            mut e = bls_drop(qs, m * 720 + 8)
        }
        if is(c, "fr") || is(c, "frinv") || is(c, "frmul") {
            let kb: [u8] = bytes()
            mut e = bls_fr_from_bytes(b, s, kb.ptr, kb.len)
            if is(c, "frinv") { mut e = bls_fr_inv(b, s, s) }
            if is(c, "frmul") {
                let lb: [u8] = bytes()
                let t: i64 = bls_fr_new(b)
                mut e = bls_fr_from_bytes(b, t, lb.ptr, lb.len)
                mut e = bls_fr_mul(b, s, s, t)
                mut e = bls_drop(t, 80)
            }
            mut e = bls_fr_to_bytes(b, public(o1.ptr), s)
            mut e = line(public(o1[0..32]))
        }
        if is(c, "time") {
            let kb: [u8] = make([u8], 32)
            for i in 0..32 { mut kb[i] = i * 7 + 3 }
            mut e = bls_fr_from_bytes(b, s, kb.ptr, 32)
            let t0: i64 = time_clock_ns()
            for i in 0..5 { mut e = bls_g1_mul(b, public(p1), bls_g1_base(b), s) }
            print("g1 mul ")
            print(ms(t0, 5))
            mut t0 = time_clock_ns()
            for i in 0..3 { mut e = bls_g2_mul(b, public(q1), bls_g2_base(b), s) }
            print(" us, g2 mul ")
            print(ms(t0, 3))
            let f: i64 = bls_gt_new(b)
            mut e = bls_g1_copy(p2, bls_g1_base(b))
            mut e = bls_g2_copy(q2, bls_g2_base(b))
            mut t0 = time_clock_ns()
            for i in 0..3 { mut e = bls_pairing(b, f, p1, q2, 1) }
            print(" us, pairing ")
            print(ms(t0, 3))
            let ps: i64 = bls_mem(720)
            let qs: i64 = bls_mem(1440)
            mut e = bls_g1_copy(ps, p1)
            mut e = bls_g1_copy(ps + 360, p2)
            mut e = bls_g2_copy(qs, q1)
            mut e = bls_g2_copy(qs + 720, q2)
            mut t0 = time_clock_ns()
            for i in 0..3 { mut e = bls_pairing_check(b, ps, qs, 2) }
            print(" us, two pairings ")
            print(ms(t0, 3))
            mut t0 = time_clock_ns()
            for i in 0..3 { mut e = bls_g1_in_group(b, p1) }
            print(" us, g1 check ")
            print(ms(t0, 3))
            mut t0 = time_clock_ns()
            for i in 0..3 { mut e = bls_hash_to_g1(b, p1, kb, kb) }
            print(" us, hash to g1 ")
            print(ms(t0, 3))
            println(" us")
        }
        while g_at < g_in.len && g_in[g_at] != 10 {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut e = bls_free(b)
    mut r = 0
}
