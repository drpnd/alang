// Closure demo: anonymous functions with |param| expr syntax
fn main() (r: i32) {
    // Single-param closure
    let double = |x| x * 2
    let result1 = __call_fn(double, 21)
    println(result1)

    // Multi-param closure
    let add = |x, y| x + y
    let result2 = __call_fn(add, 15, 27)
    println(result2)

    // Zero-param closure
    let answer = || 42
    let result3 = __call_fn(answer)
    println(result3)

    // Three-param closure
    let combine = |a, b, c| a * 100 + b * 10 + c
    let result4 = __call_fn(combine, 1, 2, 3)
    println(result4)

    // Multiple calls to same closure
    let square = |x| x * x
    let r1 = __call_fn(square, 5)
    let r2 = __call_fn(square, 10)
    println(r1)
    println(r2)

    mut r = 0
}
