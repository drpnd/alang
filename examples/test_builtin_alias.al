// Test builtin alias support documentation
// In the self-hosting compiler, byte_load/byte_store/mem_load/mem_store
// work without __ prefix. Bootstrap compiler requires __ prefix.
fn main() (r: i64) {
    mut r = 42
}
