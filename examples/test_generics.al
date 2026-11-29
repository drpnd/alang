// Test generic functions (type erasure: T -> i64)
// Generic type parameters are erased at compile time — T becomes i64

fn identity<T>(x: T) (r: T) {
    mut r = x
}

fn max_val<T>(a: T, b: T) (r: T) {
    if a > b { mut r = a } else { mut r = b }
}

fn add_values<T>(a: T, b: T) (r: T) {
    mut r = a + b
}

fn main() (r: i32) {
    let x = identity(42)
    __print_str_ln(__str_cat("identity(42) = ", __str_fmt_int(x)))

    let m = max_val(10, 20)
    __print_str_ln(__str_cat("max(10, 20) = ", __str_fmt_int(m)))

    let s = add_values(15, 27)
    __print_str_ln(__str_cat("add(15, 27) = ", __str_fmt_int(s)))

    __print_str_ln("generics test passed")
    mut r = 0
}
