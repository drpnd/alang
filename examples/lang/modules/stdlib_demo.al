// Standard library demo: import stdlib and use its functions
import "examples/lang/modules/stdlib.al"

fn main() {
    // Math utilities
    println(__str_cat("abs(-5) = ", str_of_int(abs(-5))))
    println(__str_cat("max(3, 7) = ", str_of_int(max(3, 7))))
    println(__str_cat("min(3, 7) = ", str_of_int(min(3, 7))))
    println(__str_cat("pow(2, 10) = ", str_of_int(pow(2, 10))))
    println(__str_cat("gcd(48, 18) = ", str_of_int(gcd(48, 18))))

    // Array utilities
    let arr = __malloc(80)
    mut arr[0] = 3
    mut arr[1] = 1
    mut arr[2] = 4
    mut arr[3] = 1
    mut arr[4] = 5
    let n = 5
    println(__str_cat("sum = ", str_of_int(arr_sum(arr, n))))
    println(__str_cat("max = ", str_of_int(arr_max(arr, n))))

    // String utilities
    println(__str_cat("strlen of Hello = ", str_of_int(strlen("Hello"))))

    // I/O utilities
    println_str("Using stdlib println_str!")
    println_int(42)
}
