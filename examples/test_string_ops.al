// Test string operations: strlen, str_eq
fn main() (r: i64) {
    let s1 = "hello"
    let len = __str_len(s1)
    let s2 = "hello"
    let eq = __str_eq(s1, s2)
    let s3 = "world"
    let neq = __str_eq(s1, s3)
    // Return: len + eq + neq = 5 + 1 + 0 = 6
    mut r = len + eq + neq
}
