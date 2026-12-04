// Test continue in while loop
fn main() (r: i64) {
    let i: i64 = 0
    mut i = 0
    let sum: i64 = 0
    mut sum = 0
    while i < 20 {
        mut i = i + 1
        if i % 2 == 0 {
            continue
        }
        mut sum = sum + i
    }
    mut r = sum
    // 1+3+5+7+9+11+13+15+17+19 = 100
}
