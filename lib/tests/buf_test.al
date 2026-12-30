// Tests of lib/buf.al at its edges: a buffer that is asked for more room
// than any memory has, and a number in more hexadecimal digits than the
// block that they are written in.  The program checks itself: it prints
// what is wrong and ends with status 1, or prints one line and ends with 0.
//
//   parser lib/tests/buf_test.al t.dfasm && dfvm-as t.dfasm t --exec && ./t

import "lib/buf.al"

let g_checks: i64 = 0
let g_failed: i64 = 0

fn check(what: string, ok: bool) {
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(format("FAIL buf: {what}"))
    }
}

fn is_text(b: *Buf, want: string) (r: bool) {
    let s: [u8] = buf_view(b)
    let n: i64 = __str_len(want)
    mut r = s.len == n
    let i: i64 = 0
    while r && i < n {
        if s[i] != __byte_load(want, i) {
            mut r = false
        }
        mut i = i + 1
    }
}

fn main() (r: i64) {
    let b = make(Buf)
    let e: i64 = buf_init(b, 64)
    mut e = buf_str(b, "abc")

    // more than any memory: 0 at once, and the buffer as it was.  (The
    // size used to be doubled until it was 0, for ever; and where the sum
    // of the length and the count wrapped around the answer was 1 with no
    // room made, for a caller that then wrote behind the buffer.)
    check("room for 2^62 bytes", buf_room(b, 0x4000000000000000) == 0)
    check("room for 2^63 - 1 bytes", buf_room(b, 0x7fffffffffffffff) == 0)
    check("room for 2^63 - 2 bytes", buf_room(b, 0x7ffffffffffffffe) == 0)
    check("room for 2^47 bytes", buf_room(b, BUF_MOST) == 0)
    check("the buffer is as it was", b.cap == 64 && is_text(b, "abc"))
    // no bytes, and fewer than none, need no room
    check("room for 0 bytes", buf_room(b, 0) == 1)
    check("room for -1 bytes", buf_room(b, -1) == 1 && b.cap == 64)
    // and what fits is made
    check("room for 1000 bytes", buf_room(b, 1000) == 1 && b.cap >= 1003 && is_text(b, "abc"))
    check("bytes that no memory holds are not added", buf_bytes(b, "x", 0x7ffffffffffffff0) == 0 && is_text(b, "abc"))

    // hexadecimal digits: as many as asked for, 32 at most
    mut e = buf_clear(b)
    mut e = buf_hex(b, 255, 2)
    mut e = buf_byte(b, ' ')
    mut e = buf_hex(b, 255, 6)
    mut e = buf_byte(b, ' ')
    mut e = buf_hex(b, 0, 1)
    mut e = buf_byte(b, ' ')
    mut e = buf_hex(b, 0x7fffffffffffffff, 4)
    check("hex", is_text(b, "ff 0000ff 0 7fffffffffffffff"))
    mut e = buf_clear(b)
    let guard: i64 = 0x1122334455667788
    mut e = buf_hex(b, 0xabc, 40)
    check("hex with 40 digits writes 32", is_text(b, "00000000000000000000000000000abc"))
    check("and nothing in front of its block", guard == 0x1122334455667788)

    mut e = buf_free(b)
    free(b)
    if g_failed == 0 {
        println(format("buf: all {g_checks} checks passed"))
    } else {
        println(format("buf: {g_failed} of {g_checks} checks failed"))
        mut r = 1
    }
}
