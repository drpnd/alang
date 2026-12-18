// examples/test_float_convert.al in the form that the bootstrap compiler knows, for
// bootstrap/tests/run_examples.sh.
// Whole numbers and floats together: a comparison converts the whole
// number, an assignment to a global converts like an assignment to a
// local, and a let without a type takes the float type of its value.
// Exit status 42; a wrong comparison adds 100.
let g_f: f64 = 0.0
let g_n: i64 = 0

fn half(x: f64) (y: f64)
{
    mut y = x / 2.0
}

fn main() (r: i64)
{
    let ok: i64 = 0
    let x: f64 = 2.5
    let two: f64 = 2.0
    let k: i64 = 3
    let m: i64 = 0 - 3

    // Comparisons of a float with a whole number, on either side: 8
    if x < k { mut ok = ok + 1 }
    if k > x { mut ok = ok + 1 }
    if k < x { mut ok = ok + 100 }
    if x > k { mut ok = ok + 100 }
    if x >= 2 { mut ok = ok + 1 }
    if x <= 2 { mut ok = ok + 100 }
    if x != 2 { mut ok = ok + 1 }
    if x == 2 { mut ok = ok + 100 }
    if m < x { mut ok = ok + 1 }
    if x > m { mut ok = ok + 1 }
    if two == 2 { mut ok = ok + 1 }
    if 2 == two { mut ok = ok + 1 }

    // A whole number assigned to a float global: 3.0 * 2.5 = 7.5, 7
    mut g_f = k
    let h: f64 = g_f * 2.5
    let n: i64 = h
    mut ok = ok + n

    // A float assigned to an integer global: 5
    mut g_n = x * 2.0
    mut ok = ok + g_n

    // let without a type: the result of a function, 2.5 * 4.0 = 10
    let w = half(5.0)
    let d: f64 = w * 4.0
    let e: i64 = d
    mut ok = ok + e

    // let without a type: a float literal, 1.5 * 8.0 = 12
    let q = 1.5
    let s: f64 = q * 8.0
    let t: i64 = s
    mut ok = ok + t

    mut r = ok
}
