// Test extended standard library functions
import "examples/lang/modules/stdlib.al"

fn main() (r: i64) {
    // Test array utilities
    let arr = __malloc(80)
    mut arr[0] = 5
    mut arr[1] = 3
    mut arr[2] = 8
    mut arr[3] = 1
    mut arr[4] = 9
    let n = 5
    
    __print_str_ln(__str_cat("min = ", __str_fmt_int(arr_min(arr, n))))
    __print_str_ln(__str_cat("max = ", __str_fmt_int(arr_max(arr, n))))
    __print_str_ln(__str_cat("sum = ", __str_fmt_int(arr_sum(arr, n))))
    __print_str_ln(__str_cat("contains 8: ", __str_fmt_int(arr_contains(arr, n, 8))))
    __print_str_ln(__str_cat("contains 7: ", __str_fmt_int(arr_contains(arr, n, 7))))
    __print_str_ln(__str_cat("index of 8: ", __str_fmt_int(arr_index(arr, n, 8))))
    
    // Test sort
    mut r = bubble_sort(arr, n)
    __print_str("sorted: ")
    let i = 0
    while i < n {
        __print_str(__str_cat(__str_fmt_int(arr[i]), " "))
        mut i = i + 1
    }
    __print_str_ln("")
    
    // Test binary search
    __print_str_ln(__str_cat("binary_search(8) = ", __str_fmt_int(binary_search(arr, n, 8))))
    __print_str_ln(__str_cat("binary_search(7) = ", __str_fmt_int(binary_search(arr, n, 7))))
    
    // Test reverse
    mut r = arr_reverse(arr, n)
    __print_str("reversed: ")
    mut i = 0
    while i < n {
        __print_str(__str_cat(__str_fmt_int(arr[i]), " "))
        mut i = i + 1
    }
    __print_str_ln("")
    
    // Test string utilities
    __print_str_ln(__str_cat("contains 'ell' in 'hello': ", __str_fmt_int(str_contains("hello", "ell"))))
    __print_str_ln(__str_cat("starts_with 'hel': ", __str_fmt_int(str_starts_with("hello", "hel"))))
    __print_str_ln(__str_cat("ends_with 'llo': ", __str_fmt_int(str_ends_with("hello", "llo"))))
    
    // Test math utilities
    __print_str_ln(__str_cat("clamp(15, 0, 10) = ", __str_fmt_int(clamp(15, 0, 10))))
    __print_str_ln(__str_cat("clamp(-5, 0, 10) = ", __str_fmt_int(clamp(-5, 0, 10))))
    __print_str_ln(__str_cat("factorial(5) = ", __str_fmt_int(factorial(5))))
    __print_str_ln(__str_cat("isqrt(16) = ", __str_fmt_int(isqrt(16))))
    __print_str_ln(__str_cat("isqrt(17) = ", __str_fmt_int(isqrt(17))))
    
    __print_str_ln("stdlib extended test passed")
    mut r = 0
}
