// Edge case: empty string operations
fn main() (r: i32)
{
    let s: string = 0
    mut s = ""
    let len: i64 = 0
    mut len = __str_len(s)
    let eq: i32 = 0
    mut eq = __str_eq("", "")
    mut r = len + eq
}
