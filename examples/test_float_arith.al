// Test float arithmetic without __ builtins (using +, -, *, / directly)
// Self-hosting compiler dispatches to FADD/FSUB/FMUL/FDIV for f64 operands
fn main() (r: i64) {
    let a: f64 = 10.5
    let b: f64 = 2.0
    let sum: f64 = a + b
    let diff: f64 = a - b
    let prod: f64 = a * b
    let quot: f64 = a / b
    // Verify compilation and execution succeed
    mut r = 0
}
