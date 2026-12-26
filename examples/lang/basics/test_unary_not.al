// Unary !, as in Rust: the logical not of a bool and the bitwise not of an
// integer.  There is no ~ operator.
// The compilers go by what the source declares.  A bool is true or false, a
// comparison, an && or an ||, the ! of a bool, a name or a function result
// declared bool, or a let without a type that holds one of these.
// Everything else is an integer.
// Expected exit code: 1 + 2 + 4 + 8 + 16 + 32 = 63
fn small(a: i64) (r: bool)
{
    mut r = a < 10
}

fn main() (r: i64)
{
    let z: i64 = 0
    let five: i64 = 5
    let t: bool = true
    let u = five > 3
    let s: i64 = 0
    // bool: the logical not
    if !(z > five) { mut s = s + 1 }
    if !t { mut s = s + 64 }
    if !u { mut s = s + 64 }
    if !small(50) { mut s = s + 2 }
    if !!t { mut s = s + 4 }
    // integer: the bitwise not
    if !z == 0 - 1 { mut s = s + 8 }
    if !five == 0 - 6 { mut s = s + 16 }
    if five & !(1 << 2) == 1 { mut s = s + 32 }
    mut r = s
}
