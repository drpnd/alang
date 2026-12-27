// lib/tests/aes_test.al: lib/aes.al by commands on the standard input, one
// per line, the bytes in hex ("-" for none), for lib/tests/aes_check.py.
//
//   block KEY P                  P (16 bytes) encrypted
//   seal KEY IV AAD P            the cipher text, then the tag (two lines)
//   open KEY IV AAD C TAG        the plain text, or "fail"

import "lib/aes.al"
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 23)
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
