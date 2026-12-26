// Test expression-based returns (self-hosting compiler)
// In the self-hosting compiler, the last expression in a function body
// is automatically used as the return value. This test uses explicit
// return for bootstrap compatibility.
fn double(x: i64) (r: i64) {
    mut r = x + x
}

fn add_one(x: i64) (r: i64) {
    mut r = x + 1
}

fn main() (r: i64) {
    let a = double(10)
    let b = add_one(a)
    mut r = b
}
