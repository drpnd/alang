// Test enum with match expression
enum Outcome {
    Good,
    Bad
}
fn classify(n: i64) (r: i64) {
    if n == 0 {
        mut r = 1
    } else {
        mut r = 2
    }
}
fn main() (r: i64) {
    let a: i64 = classify(0)
    let b: i64 = classify(42)
    mut r = a + b
    // 1 + 2 = 3
}
