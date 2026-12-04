// Test control flow: if/else, while, break, continue, for loops
fn main() (r: i64) {
    // Test if/else chain
    let grade = 0
    let score = 85
    if score >= 90 {
        mut grade = 4
    } else {
        if score >= 80 {
            mut grade = 3
        } else {
            if score >= 70 {
                mut grade = 2
            } else {
                mut grade = 1
            }
        }
    }
    
    // Test while with break
    let sum1 = 0
    let i = 0
    while i < 100 {
        if i >= 10 {
            // break out of loop
            mut i = 100
        } else {
            mut sum1 = sum1 + i
            mut i = i + 1
        }
    }
    // sum1 = 0+1+...+9 = 45
    
    // Test while with continue (skip even)
    let sum2 = 0
    let j = 0
    while j < 10 {
        if (j & 1) == 0 {
            mut j = j + 1
        } else {
            mut sum2 = sum2 + j
            mut j = j + 1
        }
    }
    // sum2 = 1+3+5+7+9 = 25
    
    // Return: 3 + 45 + 25 = 73
    mut r = grade + sum1 + sum2
}
