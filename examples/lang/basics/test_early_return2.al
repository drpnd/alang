// Test early return with bare 'return' statement
fn find_positive(a: i64, b: i64) (r: i64) {
    if a > 0 {
        mut r = a
        return
    }
    if b > 0 {
        mut r = b
        return
    }
    mut r = 0
}

fn main() (r: i64) {
    let r1 = find_positive(5, 10)   // returns 5
    let r2 = find_positive(0 - 1, 7) // returns 7
    let r3 = find_positive(0 - 1, 0 - 1) // returns 0
    // 5 + 7 + 0 = 12
    mut r = r1 + r2 + r3
}
