// examples/test_struct_literal.al in the form that the bootstrap compiler knows, for
// bootstrap/tests/run_examples.sh.
// Test struct field access (single field, bootstrap-compatible)
struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let p: i64 = 0
    mut p.x = 42
    mut r = p.x
}
