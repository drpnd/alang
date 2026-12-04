// Test global variables and arrays
let g_counter: i64 = 0
let g_factor: i64 = 3

fn increment() (r: i64) {
    mut g_counter = g_counter + 1
    mut r = g_counter
}

fn compute(x: i64) (r: i64) {
    mut r = x * g_factor + g_counter
}

fn main() (r: i64) {
    let c1 = increment()    // g_counter = 1, c1 = 1
    let c2 = increment()    // g_counter = 2, c2 = 2
    let c3 = increment()    // g_counter = 3, c3 = 3
    let v1 = compute(10)    // 10*3 + 3 = 33
    // Return: 1 + 2 + 3 + 33 = 39
    mut r = c1 + c2 + c3 + v1
}
