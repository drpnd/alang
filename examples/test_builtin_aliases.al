// Test builtin aliases (without __ prefix)
fn byte_load(ptr: i64, idx: i64) (r: i64) { mut r = __byte_load(ptr, idx) }
fn byte_store(ptr: i64, idx: i64, val: i64) (r: i64) { mut r = __byte_store(ptr, idx, val) }
fn main() (r: i64) {
    let p: i64 = __malloc(16)
    byte_store(p, 0, 42)
    mut r = byte_load(p, 0)
    return r
}
