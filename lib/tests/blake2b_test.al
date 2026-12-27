// lib/tests/blake2b_test.al: lib/blake2b.al by commands on the standard
// input, one per line, the bytes in hex ("-" for none), for
// lib/tests/blake2b_check.py.  Each prints one line:
//
//   hash OUTLEN KEY MSG     BLAKE2b of MSG with KEY, OUTLEN bytes: at once
//                           and in three pieces, which must agree; or the
//                           negative result of blake2b for lengths that are
//                           not right

import "lib/blake2b.al"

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

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - '0'
    }
}

fn main() (r: i64) {
    let cap: i64 = 1 << 23
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "hash") {
            let outlen: i64 = num()
            let key: [u8] = bytes()
            let m: [u8] = bytes()
            if outlen < 1 || outlen > 64 || key.len > 64 {
                let none: [u8] = make([u8], outlen)
                println(blake2b(public(none), key, m))
            } else {
                // the tests print the hash of a key: it may be known
                let d: [u8] = make([u8], outlen)
                let d2: [u8] = make([u8], outlen)
                mut e = blake2b(public(d), key, m)
                let st: i64 = __malloc(blake2b_size())
                mut e = blake2b_init(st, outlen, key.ptr, key.len)
                let a: i64 = m.len / 3
                let b: i64 = m.len - m.len / 5
                mut e = blake2b_add(st, m.ptr, a)
                mut e = blake2b_add(st, m.ptr + a, b - a)
                mut e = blake2b_add(st, m.ptr + b, m.len - b)
                mut e = blake2b_end(st, public(d2.ptr))
                let same: i64 = 1
                for i in 0..outlen {
                    if d[i] != d2[i] { mut same = 0 }
                }
                // the state is wiped
                for i in 0..blake2b_size() {
                    if __byte_load(public(st), i) != 0 { mut same = 2 }
                }
                if same == 1 { mut e = line(d) }
                if same == 0 { println("pieces differ") }
                if same == 2 { println("the state is not wiped") }
            }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
