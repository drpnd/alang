// lib/tests/ws_test.al: frames of WebSocket that a page might send, and
// what ws_take of lib/ws.al makes of them.  Prints how many checks
// passed, and ends with status 1 when one failed.

import "lib/ws.al"

let g_checks: i64 = 0
let g_failed: i64 = 0

// A frame of the kind with the masked text t (its first byte also
// fin), with a length of n bytes in the head, at the end of b.
fn frame(b: *Buf, first: i64, t: string, n: i64) (r: i64) {
    let i: i64 = 0
    mut r = buf_byte(b, first)
    if n < 126 {
        mut r = buf_byte(b, 128 | n)
    } else {
        mut r = buf_byte(b, 128 | 126)
        mut r = buf_byte(b, n >> 8)
        mut r = buf_byte(b, n & 255)
    }
    // the mask 1 2 3 4
    while i < 4 {
        mut r = buf_byte(b, i + 1)
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        let c: i64 = 'x'
        if i < buf_cstr_len(t) {
            mut c = __byte_load(t, i)
        }
        mut r = buf_byte(b, c ^ (i % 4 + 1))
        mut i = i + 1
    }
}

fn check(name: string, got: i64, want: i64) (r: i64) {
    mut g_checks = g_checks + 1
    mut r = 0
    if got != want {
        mut g_failed = g_failed + 1
        print("FAIL ")
        print(name)
        print(": ")
        print(got)
        print(", expected ")
        println(want)
    }
}

// What ws_take says of the one frame (first byte, text, length).
fn take(first: i64, t: string, n: i64) (r: i64) {
    let b = make(Buf)
    let e: i64 = buf_init(b, 256)
    mut e = frame(b, first, t, n)
    mut r = ws_take(b, 65536)
    mut e = buf_free(b)
    free(b)
}

fn main() (r: i64) {
    let e: i64 = 0
    // a text and its bytes, unmasked
    let b = make(Buf)
    mut e = buf_init(b, 256)
    mut e = frame(b, 129, "hello", 5)
    mut e = frame(b, 130, "ab", 2)
    mut e = check("text", ws_take(b, 65536), 1)
    mut e = check("text where", g_ws_at * 100 + g_ws_len, 605)
    mut e = check("text bytes", __byte_load(buf_ptr(b), 6) * 256 + __byte_load(buf_ptr(b), 10), 104 * 256 + 111)
    mut e = ws_drop(b)
    mut e = check("bytes", ws_take(b, 65536), 2)
    mut e = ws_drop(b)
    mut e = check("empty", ws_take(b, 65536), 0)
    // half a frame: more must come
    mut e = frame(b, 129, "hello", 5)
    mut e = buf_cut(b, 7)
    mut e = check("half", ws_take(b, 65536), 0)
    mut e = buf_free(b)
    free(b)
    mut e = check("end", take(136, "", 0), 8)
    mut e = check("ping", take(137, "p", 1), 9)
    mut e = check("pong", take(138, "p", 1), 10)
    // a continuation, which ws_take took for "more must come", and
    // kinds that RFC 6455 does not have
    mut e = check("continuation", take(128, "more", 4), 0 - 1)
    mut e = check("kind 3", take(131, "x", 1), 0 - 1)
    mut e = check("kind 7", take(135, "x", 1), 0 - 1)
    mut e = check("kind 11", take(139, "x", 1), 0 - 1)
    mut e = check("kind 15", take(143, "x", 1), 0 - 1)
    // a ping of more than 125 bytes, a frame that is not the last one,
    // and one with an extension
    mut e = check("long ping", take(137, "p", 200), 0 - 1)
    mut e = check("not last", take(1, "x", 1), 0 - 1)
    mut e = check("extension", take(193, "x", 1), 0 - 1)
    mut e = check("long text", take(129, "t", 200), 1)
    print("ws: ")
    print(g_checks - g_failed)
    print(" of ")
    print(g_checks)
    println(" checks passed")
    mut r = 0
    if g_failed > 0 {
        mut r = 1
    }
}
