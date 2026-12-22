// Generic functions: the compiler makes one copy of a generic function for
// each list of types that it is called with (identity<i64>,
// identity<string>, max_val<f64>, ...), and checks each copy as a function
// of its own.  A constraint says what a type parameter has: < for
// Comparable, + for Numeric.

fn identity<T>(x: T) (r: T) {
    mut r = x
}

fn max_val<T: Comparable>(a: T, b: T) (r: T) {
    if a > b { mut r = a } else { mut r = b }
}

fn add_values<T: Numeric>(a: T, b: T) (r: T) {
    mut r = a + b
}

fn main() (r: i32) {
    let x = identity(42)
    println(str_cat("identity(42) = ", str_of_int(x)))
    println(str_cat("identity(\"text\") = ", identity("text")))

    let m = max_val(10, 20)
    println(str_cat("max(10, 20) = ", str_of_int(m)))
    println(str_cat("max(2.5, 1.5) = ", str_of_f64(max_val(2.5, 1.5))))

    let s = add_values(15, 27)
    println(str_cat("add(15, 27) = ", str_of_int(s)))
    println(str_cat("add(0.25, 0.5) = ", str_of_f64(add_values(0.25, 0.5))))

    println("generics test passed")
    mut r = 0
}
