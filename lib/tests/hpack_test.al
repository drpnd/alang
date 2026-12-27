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
import "lib/tests/input.al"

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
                        } else if i + 1 < p.len { mut e = buf_add(text, str_bytes(" | ")) }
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
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
