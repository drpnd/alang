// Small functions that return a constant.  The bootstrap's optimizer puts
// the body of such a function in place of the call; the constant has to
// arrive in the caller.  Exit status 42.
fn four() (r: i64)
{
    mut r = 4
}

fn base() (r: i64)
{
    mut r = 20
}

fn main() (r: i64)
{
    let a: i64 = four()
    mut r = a + base() + four() * 2 + 10
}
