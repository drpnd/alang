// Test constant folding
fn main() (r: i64) {
    let x: i64 = 10 + 20
    let y: i64 = 5 * 3
    mut r = x + y
    // 30 + 15 = 45
}
