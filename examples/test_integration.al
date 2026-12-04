// Integration test: combines recursion, loops, and arithmetic
fn fib(n: i64) (r: i64) {
    if n < 2 {
        mut r = n
    } else {
        mut r = fib(n - 1) + fib(n - 2)
    }
}

fn main() (r: i64) {
    let f10 = fib(10)
    let sum: i64 = 0
    let i: i64 = 0
    while i < 5 {
        mut sum = sum + i
        mut i = i + 1
    }
    mut r = f10 + sum
}
