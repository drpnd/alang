// lib/tests/charset_test.al: lib/charset.al by lines on the standard
// input, for lib/tests/charset_check.js.  Each prints one line.
//
//   f LABEL          charset_find: the encoding and its name
//   d CS HEX         charset_decode of the bytes: the errors, then the
//                    UTF-8 in hex ("-" for none)

import "lib/charset.al"
import "lib/str.al"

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
    if c >= 'a' { mut r = c - 'a' + 10 }
}

fn main() (r: i64) {
    let cap: i64 = 1 << 26
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let out = make(Buf)
    let e: i64 = buf_init(out, 1 << 20)
    let b = make(Buf)
    mut e = buf_init(b, 4096)
    while g_at < g_in.len {
        let w: [u8] = word()
        if w.len == 1 && w[0] == 'f' {
            // the label is the rest of the line, white space and all
            let s: i64 = g_at + 1
            let t: i64 = s
            while t < g_in.len && g_in[t] != '\n' {
                mut t = t + 1
            }
            let label: [u8] = g_in[s..t]
            // _ stands for a space in a label
            let l: [u8] = make([u8], label.len)
            for i in 0..label.len {
                mut l[i] = label[i]
                if label[i] == '_' && i == 0 { mut l[i] = ' ' }
            }
            let cs: i64 = charset_find(l)
            mut e = buf_num(out, cs)
            mut e = buf_byte(out, ' ')
            mut e = buf_str(out, charset_name(cs))
            mut e = buf_byte(out, '\n')
            mut g_at = t
            free(l)
        } else if w.len == 1 && w[0] == 'd' {
            let cw: [u8] = word()
            let cs: i64 = 0
            for i in 0..cw.len {
                mut cs = cs * 10 + cw[i] - '0'
            }
            let hx: [u8] = word()
            let bytes: [u8] = make([u8], hx.len / 2 + 1)
            for i in 0..hx.len / 2 {
                mut bytes[i] = u8(digit(hx[2 * i]) * 16 + digit(hx[2 * i + 1]))
            }
            if hx.len == 1 { mut hx = hx[0..0] }
            mut e = buf_clear(b)
            let bad: i64 = charset_decode(cs, bytes[0..hx.len / 2], b)
            mut e = buf_num(out, bad)
            mut e = buf_byte(out, ' ')
            if b.len == 0 { mut e = buf_byte(out, '-') }
            for i in 0..b.len {
                mut e = buf_hex(out, __byte_load(b.ptr, i), 2)
            }
            mut e = buf_byte(out, '\n')
            free(bytes)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
        if out.len > 1 << 19 {
            mut e = __os_write(1, out.ptr, out.len)
            mut e = buf_clear(out)
        }
    }
    mut e = __os_write(1, out.ptr, out.len)
    mut r = 0
}
