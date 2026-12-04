// Test nested loops: multiplication table
fn main() (r: i64) {
    let sum = 0
    let i = 1
    while i <= 3 {
        let j = 1
        while j <= 3 {
            mut sum = sum + i * j
            mut j = j + 1
        }
        mut i = i + 1
    }
    // (1+2+3) + (2+4+6) + (3+6+9) = 6 + 12 + 18 = 36
    mut r = sum
}
