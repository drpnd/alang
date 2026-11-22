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
            __print_str(__str_cat("keep: ", __str_fmt_int(v)))
            println(0)
            mut sum = sum + v
        } else {
            __print_str(__str_cat("drop: ", __str_fmt_int(v)))
            println(0)
        }
        mut i = i + 1
    }
    __print_str(__str_cat("sum: ", __str_fmt_int(sum)))
    println(0)
}
