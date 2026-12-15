// Two libraries of alang: the import is loaded when the program is
// compiled.

import "lib/buf.al"
import "lib/json.al"

fn main() (r: i32) {
    let b: i64 = __malloc(32)
    let e: i64 = buf_init(b, 256)
    mut e = buf_byte(b, '{')
    mut e = json_put_key(b, "language")
    mut e = json_put_cstr(b, "alang")
    mut e = buf_byte(b, ',')
    mut e = json_put_key(b, "quote")
    mut e = json_put_cstr(b, "a \"string\"\nwith two lines")
    mut e = buf_byte(b, '}')
    mut e = buf_byte(b, 10)
    mut e = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = 0
}
