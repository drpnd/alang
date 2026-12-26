// The initial value of a global is a constant expression: numbers, true
// and false, globals declared earlier, - and !, and the operators with two
// operands.  A value that is not a constant is a compile error.
// Exit status 42.
let g_neg: i64 = -5
let g_sum: i64 = 2 + 3
let g_bits: i64 = (6 << 2) | 1
let g_page: i64 = 4096
let g_size: i64 = g_page * 3 + 8
let g_yes: bool = !(3 > 4)

fn main() (r: i64)
{
    let ok: i64 = 0
    if g_neg == 0 - 5 { mut ok = ok + 1 }
    if g_sum == 5 { mut ok = ok + 2 }
    if g_bits == 25 { mut ok = ok + 4 }
    if g_size == 12296 { mut ok = ok + 8 }
    if g_yes { mut ok = ok + 16 }
    mut r = ok + 11
}
