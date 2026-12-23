// The test program of lib/sse.al (lib/tests/sse_check.py).
//
//   sse_test read N      the stream on the standard input, fed N bytes at
//                        a time: for every event a line "event NAME LEN",
//                        its data and a line feed; at the end "id ID" and
//                        "retry N"
//   sse_test write       events of the standard input, each a line with
//                        the name, a line with the length of the data, and
//                        the data: written as a stream

import "lib/sse.al"
import "lib/os.al"
import "lib/str.al"

fn number(s: [u8]) (r: i64) {
    mut r = 0
    for c in s {
        if c >= '0' && c <= '9' { mut r = r * 10 + c - '0' }
    }
}

// All of the standard input.
fn input() (r: [u8]) {
    let b = make(Buf)
    let piece: [u8] = make([u8], 65536)
    let n: i64 = os_read(os_stdin(), piece)
    while n > 0 {
        buf_add(b, piece[0..n])
        mut n = os_read(os_stdin(), piece)
    }
    mut r = buf_view(b)
}

fn read(step: i64) {
    let all: [u8] = input()
    let s = Sse::new()
    let out = make(Buf)
    let at: i64 = 0
    while at < all.len {
        let end: i64 = at + step
        if end > all.len { mut end = all.len }
        s.feed(all[at..end])
        mut at = end
        while s.next() {
            buf_str(out, "event ")
            buf_add(out, s.name())
            buf_byte(out, ' ')
            buf_num(out, s.data().len)
            buf_byte(out, '\n')
            buf_add(out, s.data())
            buf_byte(out, '\n')
        }
    }
    buf_str(out, "id ")
    buf_add(out, s.id())
    buf_str(out, "\nretry ")
    buf_num(out, s.retry)
    buf_byte(out, '\n')
    os_write_all(os_stdout(), buf_view(out))
    s.free()
}

fn write() {
    let all: [u8] = input()
    let out = make(Buf)
    let at: i64 = 0
    while at < all.len {
        let e: i64 = at
        while all[e] != '\n' { mut e = e + 1 }
        let name: string = str_from(all[at..e])
        mut at = e + 1
        mut e = at
        while all[e] != '\n' { mut e = e + 1 }
        let n: i64 = number(all[at..e])
        mut at = e + 1
        sse_put(out, name, all[at..at + n])
        mut at = at + n
    }
    os_write_all(os_stdout(), buf_view(out))
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len == 3 && args[1] == "read" {
        read(number(str_bytes(args[2])))
        mut r = 0
    } else if args.len == 2 && args[1] == "write" {
        write()
        mut r = 0
    }
}
