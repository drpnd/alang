// Test recursive functions: factorial, fibonacci, gcd
fn factorial(n: i64) (r: i64) {
    if n <= 1 {
        mut r = 1
    } else {
        mut r = n * factorial(n - 1)
    }
}

fn gcd(a: i64, b: i64) (r: i64) {
    if b == 0 {
        mut r = a
    } else {
        mut r = gcd(b, a % b)
    }
}

fn main() (r: i64) {
    let f5 = factorial(5)   // 120
    let g = gcd(48, 18)     // 6
    // Return: 120 + 6 = 126
    mut r = f5 + g
}
