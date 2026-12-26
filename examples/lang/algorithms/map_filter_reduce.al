// Data processing: map (double), filter (>5), reduce (sum)
// Demonstrates arrays, closures, and pipeline patterns
fn main() {
    let arr = __malloc(80)
    mut arr[0] = 1
    mut arr[1] = 2
    mut arr[2] = 3
    mut arr[3] = 4
    mut arr[4] = 5
    let sum = 0
    let i = 0
    while i < 5 {
        let v = arr[i] * 2
        if v > 5 {
            __print_str_ln(str_cat("keep: ", str_of_int(v)))
            mut sum = sum + v
        } else {
            __print_str_ln(str_cat("drop: ", str_of_int(v)))
        }
        mut i = i + 1
    }
    __print_str_ln(str_cat("sum: ", str_of_int(sum)))
}
