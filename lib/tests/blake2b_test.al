// lib/tests/blake2b_test.al: lib/blake2b.al by commands on the standard
// input, one per line, the bytes in hex ("-" for none), for
// lib/tests/blake2b_check.py.  Each prints one line:
//
//   hash OUTLEN KEY MSG     BLAKE2b of MSG with KEY, OUTLEN bytes: at once
//                           and in three pieces, which must agree; or the
//                           negative result of blake2b for lengths that are
//                           not right

import "lib/blake2b.al"
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 23)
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
