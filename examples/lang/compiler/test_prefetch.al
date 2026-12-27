// Test __prefetch builtin
fn main() (r: i32) {
    let buf = __malloc(4096)
    prefetch(buf)
    prefetch(buf + 64)
    prefetch(buf + 128)
    println("prefetch test passed")
    mut r = 0
}
