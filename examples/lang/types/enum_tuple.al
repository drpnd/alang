// Test enum with tuple variant: Option<T> of the prelude, which every
// program has
fn main() (r: i32)
{
    let x: Option<i32> = Some(42)
    mut r = 0
    match x {
        Some => mut r = 1,
        None => mut r = 0
    }
}
