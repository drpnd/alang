// Test shift and bitwise operators individually
fn main() (r: i64) {
    let a = 1 << 3        // 8
    let b = 256 >> 2      // 64
    // Sum: 8 + 64 = 72
    mut r = a + b
}
