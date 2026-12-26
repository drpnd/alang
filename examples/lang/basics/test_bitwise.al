// Test bitwise operations
fn main() (r: i64) {
    let a: i64 = 12
    let b: i64 = 10
    let c: i64 = 0
    mut c = a & b
    let d: i64 = 0
    mut d = a | b
    let e: i64 = 0
    mut e = a ^ b
    mut r = c + d + e
    // 12 & 10 = 8, 12 | 10 = 14, 12 ^ 10 = 6
    // 8 + 14 + 6 = 28
}
