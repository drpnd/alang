// Standard library demo: import stdlib and use its functions
import "examples/lang/modules/stdlib.al"

fn main() {
    // Math utilities
    __print_str_ln(__str_cat("abs(-5) = ", __str_fmt_int(abs(-5))))
    __print_str_ln(__str_cat("max(3, 7) = ", __str_fmt_int(max(3, 7))))
    __print_str_ln(__str_cat("min(3, 7) = ", __str_fmt_int(min(3, 7))))
    __print_str_ln(__str_cat("pow(2, 10) = ", __str_fmt_int(pow(2, 10))))
    __print_str_ln(__str_cat("gcd(48, 18) = ", __str_fmt_int(gcd(48, 18))))

    // Array utilities
    let arr = __malloc(80)
    mut arr[0] = 3
    mut arr[1] = 1
    mut arr[2] = 4
    mut arr[3] = 1
    mut arr[4] = 5
    let n = 5
    __print_str_ln(__str_cat("sum = ", __str_fmt_int(arr_sum(arr, n))))
    __print_str_ln(__str_cat("max = ", __str_fmt_int(arr_max(arr, n))))

    // String utilities
    __print_str_ln(__str_cat("strlen of Hello = ", __str_fmt_int(strlen("Hello"))))

    // I/O utilities
    println_str("Using stdlib println_str!")
    println_int(42)
}
