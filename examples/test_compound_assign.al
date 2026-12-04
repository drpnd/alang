// Test compound assignment operators
fn main() (r: i32) {
    let i = 0
    mut i += 5
    __print_str_ln(__str_cat("after += 5: ", __str_fmt_int(i)))
    
    mut i -= 2
    __print_str_ln(__str_cat("after -= 2: ", __str_fmt_int(i)))
    
    mut i *= 3
    __print_str_ln(__str_cat("after *= 3: ", __str_fmt_int(i)))
    
    mut i /= 2
    __print_str_ln(__str_cat("after /= 2: ", __str_fmt_int(i)))
    
    mut i %= 4
    __print_str_ln(__str_cat("after %= 4: ", __str_fmt_int(i)))
    
    // Test in a loop
    let sum = 0
    let n = 0
    while n < 10 {
        mut sum += n
        mut n += 1
    }
    __print_str_ln(__str_cat("sum 0..9 = ", __str_fmt_int(sum)))
    
    __print_str_ln("compound assignment test passed")
    mut r = 0
}
