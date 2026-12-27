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
    
    println(__str_cat("min = ", str_of_int(arr_min(arr, n))))
    println(__str_cat("max = ", str_of_int(arr_max(arr, n))))
    println(__str_cat("sum = ", str_of_int(arr_sum(arr, n))))
    println(__str_cat("contains 8: ", str_of_int(arr_contains(arr, n, 8))))
    println(__str_cat("contains 7: ", str_of_int(arr_contains(arr, n, 7))))
    println(__str_cat("index of 8: ", str_of_int(arr_index(arr, n, 8))))
    
    // Test sort
    mut r = bubble_sort(arr, n)
    print("sorted: ")
    let i = 0
    while i < n {
        print(__str_cat(str_of_int(arr[i]), " "))
        mut i = i + 1
    }
    println("")
    
    // Test binary search
    println(__str_cat("binary_search(8) = ", str_of_int(binary_search(arr, n, 8))))
    println(__str_cat("binary_search(7) = ", str_of_int(binary_search(arr, n, 7))))
    
    // Test reverse
    mut r = arr_reverse(arr, n)
    print("reversed: ")
    mut i = 0
    while i < n {
        print(__str_cat(str_of_int(arr[i]), " "))
        mut i = i + 1
    }
    println("")
    
    // Test string utilities
    println(__str_cat("contains 'ell' in 'hello': ", str_of_int(str_contains("hello", "ell"))))
    println(__str_cat("starts_with 'hel': ", str_of_int(str_starts_with("hello", "hel"))))
    println(__str_cat("ends_with 'llo': ", str_of_int(str_ends_with("hello", "llo"))))
    
    // Test math utilities
    println(__str_cat("clamp(15, 0, 10) = ", str_of_int(clamp(15, 0, 10))))
    println(__str_cat("clamp(-5, 0, 10) = ", str_of_int(clamp(-5, 0, 10))))
    println(__str_cat("factorial(5) = ", str_of_int(factorial(5))))
    println(__str_cat("isqrt(16) = ", str_of_int(isqrt(16))))
    println(__str_cat("isqrt(17) = ", str_of_int(isqrt(17))))
    
    println("stdlib extended test passed")
    mut r = 0
}
