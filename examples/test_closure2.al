// Test closure: counter function
fn make_counter() (r: fn(i64) (i64)) {
    let count: i64 = 0
    mut r = |x: i64| (r: i64) {
        mut count = count + x
        mut r = count
    }
}

fn main() (r: i64) {
    let c = make_counter()
    mut r = c(10) + c(20) + c(12)
    // 10 + 30 + 42 = 82
}
