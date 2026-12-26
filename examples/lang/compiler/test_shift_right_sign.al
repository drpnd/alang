// A shift to the right keeps the sign of the number.  The bootstrap's
// aarch64 code shifted zeros in, so (0 - 12) >> 1 was a huge positive
// number there and -6 from the x86-64 code and from the self-hosting
// compiler.  Exit status 42.
fn shr(a: i64, n: i64) (r: i64)
{
    mut r = a >> n
}

fn main() (r: i64)
{
    let ok: i64 = 0
    let a: i64 = 0 - 12
    let one: i64 = 1
    let lowest: i64 = 0 - 9223372036854775807 - 1
    if a >> 1 == 0 - 6 { mut ok = ok + 1 }
    if a >> one == 0 - 6 { mut ok = ok + 1 }
    if shr(a, 2) == 0 - 3 { mut ok = ok + 1 }
    if shr(0 - 1, 63) == 0 - 1 { mut ok = ok + 1 }
    if shr(0 - 13, 1) == 0 - 7 { mut ok = ok + 1 }
    if shr(lowest, 62) == 0 - 2 { mut ok = ok + 1 }
    if shr(lowest, 63) == 0 - 1 { mut ok = ok + 1 }
    // numbers that are not negative are as before
    if shr(12, 1) == 6 { mut ok = ok + 1 }
    if shr(9223372036854775807, 62) == 1 { mut ok = ok + 1 }
    if shr(4277009103, 8) & 255 == 250 { mut ok = ok + 1 }
    // a shift to the left and back
    if (a << 4) >> 4 == a { mut ok = ok + 1 }
    mut r = ok + 31
}
