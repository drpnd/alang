// lib/tests/aes_test.al: lib/aes.al by commands on the standard input, one
// per line, the bytes in hex ("-" for none), for lib/tests/aes_check.py.
//
//   block KEY P                  P (16 bytes) encrypted
//   seal KEY IV AAD P            the cipher text, then the tag (two lines)
//   open KEY IV AAD C TAG        the plain text, or "fail"

import "lib/aes.al"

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
    let ctx: i64 = __malloc(aes_size())
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "block") {
            mut e = aes_key(ctx, bytes())
            let p: [u8] = bytes()
            let out: [u8] = make([u8], 16)
            // the test shows what the key made of the block
            mut e = aes_block(ctx, p.ptr, public(out.ptr))
            mut e = line(out)
        }
        if is(c, "seal") {
            mut e = aes_key(ctx, bytes())
            let iv: [u8] = bytes()
            let aad: [u8] = bytes()
            let p: [u8] = bytes()
            let tag: [u8] = make([u8], 16)
            // in place
            mut e = aes_gcm_seal(ctx, iv, aad, p.ptr, p.len, p.ptr, tag.ptr)
            mut e = line(p)
            mut e = line(tag)
        }
        if is(c, "open") {
            mut e = aes_key(ctx, bytes())
            let iv: [u8] = bytes()
            let aad: [u8] = bytes()
            let p: [u8] = bytes()
            let tag: [u8] = bytes()
            let out: [u8] = make([u8], p.len + 1)
            if aes_gcm_open(ctx, iv, aad, p.ptr, p.len, out.ptr, tag.ptr) == 1 {
                mut e = line(out[0..p.len])
            } else {
                println("fail")
            }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut e = aes_wipe(ctx)
    mut r = 0
}
