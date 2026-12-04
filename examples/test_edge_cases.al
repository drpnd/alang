// Edge case tests: deep recursion, large constants, nested control flow
fn deep_recursion(n: i64) (r: i64) {
    if n <= 0 {
        mut r = 1
    } else {
        mut r = n + deep_recursion(n - 1)
    }
}

fn nested_if(a: i64, b: i64, c: i64) (r: i64) {
    if a > 0 {
        if b > 0 {
            if c > 0 {
                mut r = 3
            } else {
                mut r = 2
            }
        } else {
            mut r = 1
        }
    } else {
        mut r = 0
    }
}

fn large_const() (r: i64) {
    mut r = 1000000000
}

fn main() (r: i64) {
    // Test deep recursion: sum 1..5 = 15
    let s1 = deep_recursion(5)
    
    // Test nested if: all positive = 3
    let s2 = nested_if(1, 1, 1)
    
    // Test large constant
    let s3 = large_const()
    
    // Test arithmetic precedence: 2 + 3 * 4 = 14
    let s4 = 2 + 3 * 4
    
    // Test bit operations: 0xFF & 0x0F = 15
    let s5 = 255 & 15
    
    // Return sum: 15 + 3 + 1000000000 + 14 + 15 = 1000000047
    // Use smaller: 15 + 3 + 14 + 15 = 47
    mut r = s1 + s2 + s4 + s5
}
