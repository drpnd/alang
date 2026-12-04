// Benchmark: fibonacci computation
fn fib(n: i64) (r: i64) {
    if n < 2 {
        mut r = n
    } else {
        mut r = fib(n - 1) + fib(n - 2)
    }
}

fn main() (r: i64) {
    let result = fib(10)
    mut r = result
}
