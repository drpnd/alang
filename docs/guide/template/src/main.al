// main.al: count the lines, words and bytes of the standard input and
// print them as JSON.
//
//   build/wc < file
//   {"lines":3,"words":7,"bytes":42}

import "lib/buf.al"
import "lib/json.al"
import "src/count.al"

fn main() (r: i64) {
    let buf: i64 = __malloc(65536)
    let lines: i64 = 0
    let words: i64 = 0
    let bytes: i64 = 0
    let inside: i64 = 0
    let n: i64 = __os_read(0, buf, 65536)
    while n > 0 {
        let (l, w, i) = count_text(buf, n, inside)
        mut lines = lines + l
        mut words = words + w
        mut inside = i
        mut bytes = bytes + n
        mut n = __os_read(0, buf, 65536)
    }
    mut r = 0
    if n < 0 {
        let w: i64 = __os_write(2, "wc: cannot read the standard input\n", 35)
        mut r = 1
        return
    }
    let out: i64 = __malloc(24)
    let e: i64 = buf_init(out, 256)
    mut e = buf_str(out, "{")
    mut e = json_put_key(out, "lines")
    mut e = buf_num(out, lines)
    mut e = buf_str(out, ",")
    mut e = json_put_key(out, "words")
    mut e = buf_num(out, words)
    mut e = buf_str(out, ",")
    mut e = json_put_key(out, "bytes")
    mut e = buf_num(out, bytes)
    mut e = buf_str(out, "}\n")
    mut e = __os_write(1, buf_ptr(out), buf_len(out))
}
