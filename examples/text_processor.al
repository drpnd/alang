// Text processor: read integers from a buffer, filter, transform, and format output
// Simulates a data processing pipeline without file I/O
// Tests: arrays, loops, conditionals, string formatting, closures
fn is_even(n: i64) (r: i64) {
    mut r = 0
    if n % 2 == 0 { mut r = 1 }
}

fn main() {
    let data = __malloc(80)
    mut data[0] = 15
    mut data[1] = 8
    mut data[2] = 23
    mut data[3] = 42
    mut data[4] = 7
    let n = 5
    let even_count = 0
    let odd_count = 0
    let even_sum = 0
    let odd_sum = 0
    let i = 0
    while i < n {
        let v = data[i]
        if is_even(v) == 1 {
            mut even_count = even_count + 1
            mut even_sum = even_sum + v
            __print_str_ln(__str_cat("even: ", __str_fmt_int(v)))
        } else {
            mut odd_count = odd_count + 1
            mut odd_sum = odd_sum + v
            __print_str_ln(__str_cat("odd: ", __str_fmt_int(v)))
        }
        mut i = i + 1
    }
    __print_str_ln(__str_cat("even count: ", __str_fmt_int(even_count)))
    __print_str_ln(__str_cat("odd count: ", __str_fmt_int(odd_count)))
    __print_str_ln(__str_cat("even sum: ", __str_fmt_int(even_sum)))
    __print_str_ln(__str_cat("odd sum: ", __str_fmt_int(odd_sum)))
    __print_str_ln(__str_cat("total: ", __str_fmt_int(even_sum + odd_sum)))
}
