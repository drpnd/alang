// lib/tests/argon2_test.al: lib/argon2.al by commands on the standard
// input, one per line, the bytes in hex ("-" for none), for
// lib/tests/argon2_check.py.  Each prints one line:
//
//   argon2 TAGLEN M T P PASS SALT SECRET AD [SHORT]
//                           the tag of Argon2id, or the negative result;
//                           "not wiped" when work is not all zeros
//                           afterwards.  SHORT: work is that many bytes
//                           shorter than argon2_work says
//   work M P                argon2_work(M, P)
//   time M T P              the milliseconds of one argon2id (the best of
//                           three)

import "lib/argon2.al"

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
    let cap: i64 = 1 << 22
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
        if is(c, "argon2") {
            let taglen: i64 = num()
            let m: i64 = num()
            let t: i64 = num()
            let p: i64 = num()
            let pass: [u8] = bytes()
            let salt: [u8] = bytes()
            let secret: [u8] = bytes()
            let ad: [u8] = bytes()
            let short: i64 = num()
            let size: i64 = argon2_work(m, p) - short
            if size < 0 { mut size = 0 }
            // 8 bytes more, to see that nothing is written behind work
            let mem: [u8] = make([u8], size + 8)
            for i in 0..size + 8 {
                mut mem[i] = 0x5a
            }
            let tag: [u8] = make([u8], taglen)
            // the tests print the tag: it may be known
            mut e = argon2id(public(tag), pass, salt, secret, ad, m, t, p, public(mem[0..size]))
            if e != 0 {
                println(e)
            } else {
                let clean: bool = true
                for i in 0..size {
                    if mem[i] != 0 { mut clean = false }
                }
                for i in size..size + 8 {
                    if mem[i] != 0x5a { mut clean = false }
                }
                if clean { mut e = line(tag) } else { println("not wiped") }
            }
            free(mem)
        }
        if is(c, "work") {
            let m: i64 = num()
            println(argon2_work(m, num()))
        }
        if is(c, "time") {
            let m: i64 = num()
            let t: i64 = num()
            let p: i64 = num()
            let pass: [u8] = make([u8], 16)
            let salt: [u8] = make([u8], 16)
            let tag: [u8] = make([u8], 32)
            let mem: [u8] = make([u8], argon2_work(m, p))
            let best: i64 = 0
            for i in 0..3 {
                let t0: i64 = __clock_ns()
                mut e = argon2id(public(tag), pass, salt, salt[0..0], salt[0..0], m, t, p, public(mem))
                let ms: i64 = (__clock_ns() - t0) / 1000000
                if i == 0 || ms < best { mut best = ms }
            }
            println(best)
            free(mem)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
