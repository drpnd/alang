// __store_bf16 through addresses that live in every kind of place: the
// six parameters, later variables and variables on the stack.  The
// bootstrap's x86-64 code used EAX as its scratch register, which holds
// the first value of the function, so that value was lost (and a store
// through it went to a wrong address).  The check does not depend on
// where in its cell the bf16 lands: the four bytes of every cell must
// add up to 0xC0 + 0x3F (the bf16 1.5).  Exit status 42.
// This file is not in examples/ because the self-hosting compiler has no
// __store_bf16.
fn fill(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64) (r: i64)
{
    let g: i64 = a + 48
    let h: i64 = a + 56
    let i: i64 = a + 64
    let j: i64 = a + 72
    let k: i64 = a + 80
    let l: i64 = a + 88
    let m: i64 = a + 96
    let n: i64 = a + 104
    let o: i64 = a + 112
    let p: i64 = a + 120
    __store_bf16(b, 1.5)
    __store_bf16(a, 1.5)
    __store_bf16(c, 1.5)
    __store_bf16(d, 1.5)
    __store_bf16(e, 1.5)
    __store_bf16(f, 1.5)
    __store_bf16(g, 1.5)
    __store_bf16(h, 1.5)
    __store_bf16(i, 1.5)
    __store_bf16(j, 1.5)
    __store_bf16(k, 1.5)
    __store_bf16(l, 1.5)
    __store_bf16(m, 1.5)
    __store_bf16(n, 1.5)
    __store_bf16(o, 1.5)
    __store_bf16(p, 1.5)
    mut r = a + b + c + d + e + f + g + h + i + j + k + l + m + n + o + p
}

// The same with the variables one place further on, so that the
// addresses use the registers in between.
fn fill2(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64) (r: i64)
{
    let q: i64 = a
    let g: i64 = a + 48
    let h: i64 = a + 56
    let i: i64 = a + 64
    __store_bf16(q, 1.5)
    __store_bf16(g, 1.5)
    __store_bf16(h, 1.5)
    __store_bf16(i, 1.5)
    mut r = a + b + c + d + e + f + q + g + h + i
}

fn main() (r: i64)
{
    let buf: i64 = __malloc(256)
    let i: i64 = 0
    while i < 136 {
        __byte_store(buf, i, 0)
        mut i = i + 1
    }
    let s: i64 = fill(buf, buf + 8, buf + 16, buf + 24, buf + 32, buf + 40)
    // the sixteen addresses are buf + 0, 8, ... 120: their sum
    let want: i64 = buf * 16 + 960
    let bad: i64 = 0
    if s != want { mut bad = 100 }
    let cell: i64 = 0
    while cell < 16 {
        let t: i64 = __byte_load(buf, cell * 8) + __byte_load(buf, cell * 8 + 1) + __byte_load(buf, cell * 8 + 2) + __byte_load(buf, cell * 8 + 3)
        if t != 255 { mut bad = bad + 1 }
        let u: i64 = __byte_load(buf, cell * 8 + 4) + __byte_load(buf, cell * 8 + 5) + __byte_load(buf, cell * 8 + 6) + __byte_load(buf, cell * 8 + 7)
        if u != 0 { mut bad = bad + 1 }
        mut cell = cell + 1
    }
    // fill2 writes the cells 0, 6, 7 and 8 again
    let s2: i64 = fill2(buf, buf + 8, buf + 16, buf + 24, buf + 32, buf + 40)
    if s2 != buf * 10 + 288 { mut bad = bad + 100 }
    mut cell = 0
    while cell < 16 {
        let t2: i64 = __byte_load(buf, cell * 8) + __byte_load(buf, cell * 8 + 1) + __byte_load(buf, cell * 8 + 2) + __byte_load(buf, cell * 8 + 3)
        if t2 != 255 { mut bad = bad + 1 }
        mut cell = cell + 1
    }
    mut r = 42 + bad
}
