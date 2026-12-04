// Test builtins without __ prefix: byte_store, byte_load, mem_store, mem_load
fn main() (r: i64) {
    let buf: i64 = 0
    mem_store(buf, 0, 42)
    let x = mem_load(buf, 0)
    mut r = x
}
