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

fn main() (r: i32) {
    let i = 0
    while i < 20 {
        let v = fib_iter(i)
        __print_str_ln(__str_cat(__str_fmt_int(i), __str_cat(": ", __str_fmt_int(v))))
        mut i = i + 1
    }
    mut r = 0
}
