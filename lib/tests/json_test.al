// lib/tests/json_test.al FILE: the JSON texts of FILE (separated by zero
// bytes), each read by lib/json.al and written again on a line of its own,
// or "error -1" / "error -2"; then a line with the nodes, and for the
// first node that is a number its float times 10^6.  lib/tests/run.sh
// compares the lines with what Python's json module reads.

import "lib/json.al"

fn main(args: [string]) (r: i64) {
    let path: string = args[1]
    let fd: i64 = __os_open(path, 0)
    let size: i64 = __os_seek(fd, 0, 2)
    let m: [u8] = make([u8], 0)
    if size > 0 {
        mut m = view([u8], __os_map_file(fd, size), size)
    }
    mut r = __os_close(fd)
    let b = make(Buf)
    mut r = buf_init(b, 4096)
    let tape: [i64] = make([i64], json_tape_words(size))
    let s: i64 = 0
    let i: i64 = 0
    while i <= size {
        let end: i64 = 0
        if i == size {
            mut end = 1
        } else {
            if m[i] == 0 {
                mut end = 1
            }
        }
        if end == 1 {
            let t: [u8] = m[s..i]
            let n: i64 = json_parse(t, tape)
            if n < 0 {
                mut r = buf_str(b, "error ")
                mut r = buf_num(b, n)
                // where reading stopped, for a text that is not JSON
                if n == -1 {
                    mut r = buf_str(b, " at ")
                    mut r = buf_num(b, json_where(tape))
                }
            } else {
                mut r = json_put_node(b, t, tape, 0)
                mut r = buf_str(b, "\nnodes ")
                mut r = buf_num(b, n)
                let k: i64 = 0
                while k < n {
                    if json_kind(tape, k) == 4 {
                        mut r = buf_str(b, " num ")
                        mut r = buf_num(b, __f2i(json_f64(t, tape, k) * 1000000.0))
                        mut r = buf_str(b, " int ")
                        mut r = buf_num(b, json_int(t, tape, k))
                        mut k = n
                    }
                    mut k = k + 1
                }
            }
            mut r = buf_byte(b, 10)
            mut s = i + 1
        }
        mut i = i + 1
    }
    mut r = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = 0
}
