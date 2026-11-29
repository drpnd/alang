// Test __prefetch builtin
fn main() (r: i32) {
    let buf = __malloc(4096)
    __prefetch(buf)
    __prefetch(buf + 64)
    __prefetch(buf + 128)
    __print_str_ln("prefetch test passed")
    mut r = 0
}
