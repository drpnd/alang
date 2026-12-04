// Test multi-field struct access (x and y at different offsets)
struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let p: Point = 0
    mut p.x = 10
    mut p.y = 32
    mut r = p.x + p.y
}
