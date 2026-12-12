// Unary ! and ~.
// !x is the logical not: 1 when x is 0, otherwise 0.  ~x flips every bit.
// The bootstrap used to compile both as the bitwise complement, so !0 was
// -1 and `if !(a < b)` was always taken; the self-hosted compiler ignored
// ! and did not know ~.
// Expected exit code: 1 + 8 + 16 + 4*8 = 57
fn main() (r: i32)
{
    let z: i64 = 0
    let five: i64 = 5
    let s: i64 = 0
    if !z { mut s = s + 1 }
    if !five { mut s = s + 2 }
    if !(z < five) { mut s = s + 4 }
    if !!five { mut s = s + 8 }
    if !z == 1 { mut s = s + 16 }
    mut s = s + (~five + 10) * 8
    mut r = s
}
