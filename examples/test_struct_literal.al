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
