// Test struct field access (a struct without a first value is all zeros)
struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let p: Point
    mut p.x = 42
    mut r = p.x
}
