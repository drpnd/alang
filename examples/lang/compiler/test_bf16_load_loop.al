// __mem_load_bf16 in a function with many variables.  The bootstrap's
// aarch64 code used a register that holds one of the variables as its
// scratch register, and its x86-64 code did not store a result that
// lives on the stack.  Every 2-byte cell holds the bf16 2.0 (0x4000), so
// the sum of six loads is 12.  Exit status 42.
fn mix(b: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    let c1: i64 = 1
    let c2: i64 = 2
    let c3: i64 = 3
    let c4: i64 = 4
    let c5: i64 = 5
    let c6: i64 = 6
    let c7: i64 = 7
    let c8: i64 = 8
    let s: f64 = 0.0
    while i < n {
        let y: f64 = 0.0
        mut y = __mem_load_bf16(b + i * 2)
        mut s = s + y
        mut c1 = c1 + 1
        mut c2 = c2 + 1
        mut c3 = c3 + 1
        mut c4 = c4 + 1
        mut c5 = c5 + 1
        mut c6 = c6 + 1
        mut c7 = c7 + 1
        mut c8 = c8 + 1
        mut i = i + 1
    }
    let t: i64 = 0
    if s > 11.5 {
        if s < 12.5 { mut t = 12 }
    }
    mut r = t + c1 + c2 + c3 + c4 + c5 + c6 + c7 + c8 - 54
}

fn main() (r: i64)
{
    let b: i64 = __malloc(64)
    let i: i64 = 0
    while i < 8 {
        __byte_store(b, i * 2, 0)
        __byte_store(b, i * 2 + 1, 64)
        mut i = i + 1
    }
    mut r = mix(b, 6)
}
