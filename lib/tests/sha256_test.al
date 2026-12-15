// lib/tests/sha256_test.al: prints the SHA-256 of the first k bytes of a
// pattern for k from 0 to 299, and of 100000 bytes of it, for
// lib/tests/sha256_check.py.

import "lib/sha256.al"

fn main() (r: i32) {
    let data: [u8] = make([u8], 100000)
    let out: [u8] = make([u8], 65)
    let e: i64 = 0
    for i in 0..data.len {
        mut data[i] = (i * 7 + i / 3) & 255
    }
    for k in 0..300 {
        mut e = sha256_hex(data[..k], out)
        __print_str_ln(out.ptr)
    }
    mut e = sha256_hex(data, out)
    __print_str_ln(out.ptr)
    mut r = 0
}
