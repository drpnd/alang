// Test string builtins: __str_eq, __str_len
fn main() (r: i64)
{
    let len: i64 = 0
    mut len = __str_len("hello")
    let eq: i64 = 0
    mut eq = __str_eq("hello", "hello")
    let ne: i64 = 0
    mut ne = __str_eq("hello", "world")
    mut r = len + eq + ne
}
