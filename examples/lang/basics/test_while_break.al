// Test while loop with break
fn main() (r: i64) {
    let i: i64 = 0
    mut i = 0
    let sum: i64 = 0
    mut sum = 0
    while i < 100 {
        if i >= 10 {
            break
        }
        mut sum = sum + i
        mut i = i + 1
    }
    mut r = sum
    // 0+1+2+...+9 = 45
}
