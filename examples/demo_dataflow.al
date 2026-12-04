// Data flow demo: pipeline of transformations
// Shows how alang handles data flow programming patterns
fn main() (r: i64) {
    // Simulate a data processing pipeline:
    // Input: [3, 1, 4, 1, 5, 9, 2, 6]
    // Stage 1: filter even numbers
    // Stage 2: square each number
    // Stage 3: sum all results
    
    let n = 8
    let sum = 0
    let i = 0
    while i < n {
        let val = i + 1
        // Filter: only even numbers
        if (val & 1) == 0 {
            // Square
            let sq = val * val
            mut sum = sum + sq
        }
        mut i = i + 1
    }
    // 2^2 + 4^2 + 6^2 + 8^2 = 4 + 16 + 36 + 64 = 120
    mut r = sum
}
