// Edge case: a match of an enum where no listed variant fits: the arm _
// takes it (a match needs an arm for every variant, or _)
enum Opt {
    A,
    B,
    C
}

fn main() (r: i32)
{
    let x = C
    mut r = 1
    match x {
        A => mut r = 1,
        B => mut r = 2,
        _ => mut r = 42
    }
}
