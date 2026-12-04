// Test nested struct field access with correct offsets
struct Point {
    x: i64,
    y: i64
}
struct Rect {
    tl: Point,
    br: Point
}
fn main() (r: i64) {
    let r1: Rect = 0
    mut r1.tl.x = 1
    mut r1.tl.y = 2
    mut r1.br.x = 3
    mut r1.br.y = 4
    mut r = r1.tl.x + r1.tl.y + r1.br.x + r1.br.y
}
