// Test early return patterns (using if/else chains instead)
fn classify(n: i64) (r: i64) {
    if n == 0 {
        mut r = 0
    } else {
        if n < 10 {
            mut r = 1
        } else {
            mut r = 2
        }
    }
}

fn main() (r: i64) {
    let c2 = classify(0)      // 0
    let c3 = classify(7)      // 1
    let c4 = classify(100)    // 2
    // 0 + 1 + 2 = 3
    mut r = c2 + c3 + c4
}
