// Fibonacci sequence: first 20 numbers
// Demonstrates functions, iteration, and string formatting
fn fib_iter(n: i64) (r: i64) {
    let a = 0
    let b = 1
    let i = 0
    while i < n {
        let tmp = a + b
        mut a = b
        mut b = tmp
        mut i = i + 1
    }
    mut r = a
}

fn main() {
    let i = 0
    while i < 20 {
        let v = fib_iter(i)
        println(v)
        mut i = i + 1
    }
}
