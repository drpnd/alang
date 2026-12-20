// lib/tests/hpack_test.al: lib/hpack.al by commands on the standard input,
// one per line, for lib/tests/hpack_check.py.  Each prints one line:
//
//   new LIMIT          a new decoder (its table at most LIMIT bytes): ok
//   decode HEX         the fields of the block, "name: value" joined by
//                      " | ", or "error"
//   encode N F...      the block of N fields, each NAME VALUE SENSITIVE (in
//                      hex, "-" for none; SENSITIVE 0 or 1), in hex

import "lib/hpack.al"
import "lib/str.al"
import "lib/os.al"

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

fn main() (r: i64) {
    let cap: i64 = 1 << 23
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = os_read(0, g_in[n..cap])
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let d: *Hpack = hpack_new(4096)
    let out: *Buf = make(Buf)
    let e: i64 = buf_init(out, 4096)
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "new") {
            mut d = hpack_new(num())
            println("ok")
        }
        if is(c, "decode") {
            mut e = buf_clear(out)
            if hpack_decode(d, bytes(), out) != 0 {
                println("error")
            } else {
                // name 0 value 0 ... as name: value | ...
                let p: [u8] = buf_view(out)
                let text: *Buf = make(Buf)
                mut e = buf_init(text, p.len * 2 + 16)
                let name: bool = true
                for i in 0..p.len {
                    if p[i] == 0 {
                        if name {
                            mut e = buf_add(text, str_bytes(": "))
                        } else {
                            if i + 1 < p.len { mut e = buf_add(text, str_bytes(" | ")) }
                        }
                        mut name = !name
                    } else {
                        mut e = buf_byte(text, p[i])
                    }
                }
                __print_str_ln(str_from(buf_view(text)))
                buf_free(text)
                free(text)
            }
        }
        if is(c, "encode") {
            mut e = buf_clear(out)
            let m: i64 = num()
            for i in 0..m {
                let name: [u8] = bytes()
                let value: [u8] = bytes()
                let s: i64 = num()
                mut e = hpack_put(out, name, value, s == 1)
            }
            mut e = line(buf_view(out))
        }
        while g_at < g_in.len && g_in[g_at] != 10 {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
