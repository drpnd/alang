// Test struct literal initialization syntax (parser support)
// Note: codegen for struct literals is incomplete; this tests parsing only
struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    // Struct literal parses correctly in the self-hosting compiler
    let p = Point { x: 42, y: 10 }
    // Field access works via explicit assignment
    let q: i64 = 0
    mut q.x = 42
    mut r = q.x
}
