// examples/test_arith_ops.al in the form that the bootstrap compiler knows, for
// bootstrap/tests/run_examples.sh.
// Test all arithmetic and comparison operators
fn main() (r: i64) {
    // Arithmetic
    let a = 10 + 3   // 13
    let b = 10 - 3   // 7
    let c = 10 * 3   // 30
    let d = 10 / 3   // 3
    let e = 10 % 3   // 1
    
    // Bitwise
    let f = 12 & 10  // 8
    let g = 12 | 10  // 14
    let h = 12 ^ 10  // 6
    
    // Comparisons (1=true, 0=false)
    let i = 10 > 3   // 1
    let j = 3 < 10   // 1
    let k = 10 == 10 // 1
    let l = 10 != 3  // 1
    
    // Sum: 13+7+30+3+1+8+14+6+1+1+1+1 = 86
    mut r = a + b + c + d + e + f + g + h + i + j + k + l
}
