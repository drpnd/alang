// Test compound assignment operators
fn main() (r: i64) {
    let x: i64 = 10
    mut x += 5
    mut x -= 3
    mut x *= 2
    mut x /= 4
    mut r = x
    // (10+5-3)*2/4 = 12*2/4 = 24/4 = 6
}
