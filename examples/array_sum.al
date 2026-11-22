// Array operations: fill array with squares, compute sum
// Demonstrates array indexing, loops, and accumulation
fn main() {
    let n = 10
    let arr = __malloc(n * 8)
    let i = 0
    while i < n {
        mut arr[i] = i * i
        mut i = i + 1
    }
    let sum = 0
    let i2 = 0
    while i2 < n {
        let val = arr[i2]
        mut sum = sum + val
        mut i2 = i2 + 1
    }
    __print_str(__str_cat("Sum of squares 0-9: ", __str_fmt_int(sum)))
    println(sum)
}
