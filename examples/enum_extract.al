// Test extracting data from tuple variant in match: Option<T> of the
// prelude, which every program has
fn main() (r: i32)
{
    let x: Option<i32> = Some(42)
    mut r = 0
    match x {
        Some(v) => mut r = v,
        None => mut r = 0
    }
}
