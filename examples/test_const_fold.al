// Test constant folding: 3 + 4 * 5 should compile to a single MOVZ (23)
fn main() (r: i64) {
    let x = 3 + 4
    let y = x * 2
    mut r = y
}
