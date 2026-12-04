// Test struct literal initialization: Point { x: 10, y: 32 }
struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let p: Point = Point { x: 10, y: 32 }
    mut r = p.x + p.y
}
