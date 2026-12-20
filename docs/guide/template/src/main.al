// main.al: count the lines, words and bytes of the standard input and
// print them as JSON.
//
//   build/wc < file
//   {"lines":3,"words":7,"bytes":42}

import "lib/buf.al"
import "lib/json.al"
import "lib/os.al"
import "count.al"

fn main() (r: i64) {
    let buf = make([u8], 65536)
    let lines: i64 = 0
    let words: i64 = 0
    let bytes: i64 = 0
    let inside = false
    let n: i64 = os_read(os_stdin(), buf)
    while n > 0 {
        let (l, w, i) = count_text(buf[0..n], inside)
        mut lines = lines + l
        mut words = words + w
        mut inside = i
        mut bytes = bytes + n
        mut n = os_read(os_stdin(), buf)
    }
    mut r = 0
    if n < 0 {
        os_eprintln("wc: cannot read the standard input")
        mut r = 1
        return
    }
    let out = make(Buf)
    buf_init(out, 256)
    buf_str(out, "{")
    json_put_key(out, "lines")
    buf_num(out, lines)
    buf_str(out, ",")
    json_put_key(out, "words")
    buf_num(out, words)
    buf_str(out, ",")
    json_put_key(out, "bytes")
    buf_num(out, bytes)
    buf_str(out, "}\n")
    os_write(os_stdout(), buf_view(out))
}
