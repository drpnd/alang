// The program of c_host_test.c: functions of C that alang calls (extern
// fn) and functions of alang that C calls (export fn), with every type
// and with more arguments than registers.  It is assembled with the C
// library (dfvm-as --object --libc, or --target=ios-simulator) and has no
// main: the C program calls it.  run_c_tests.sh builds and runs it.

extern fn c_ints(a: i8, b: u8, c: i16, d: u16, e: i32, f: u32, g: i64, h: u64) (r: string)
extern fn c_many(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, i: i8, j: i16, k: i32, l: i64, m: u8, n: bool) (r: i64)
extern fn c_floats(a: f32, b: f64) (r: f64)
extern fn c_fmany(a: f64, b: f64, c: f64, d: f64, e: f64, f: f64, g: f64, h: f64, i: f32, j: f64, k: f32) (r: f64)
extern fn c_f32(a: f32) (r: f32)
extern fn c_bool(a: bool) (r: bool)
extern fn c_upper(s: string) (r: string)
// Results of fewer bits: C leaves the bits above them as they were (C's
// c_i32 is a bare ret on aarch64), so alang must cut them to the type
// declared here, which is the point of "results are cut".
extern fn c_i8(a: i64) (r: i8)
extern fn c_u8(a: i64) (r: u8)
extern fn c_i16(a: i64) (r: i16)
extern fn c_u16(a: i64) (r: u16)
extern fn c_i32(a: i64) (r: i32)
extern fn c_u32(a: i64) (r: u32)
extern fn c_sum(xs: [f32], ys: [i64], zs: [u8]) (r: f64)
extern fn c_double(xs: [i32])
extern fn c_range(n: i64) (r: [i16])
extern fn c_call(f: i64, x: i64) (r: i64)
extern fn c_nothing()

let g_count: i64 = 0
let g_kept: string = 0

export fn a_ints() (r: string)
{
    mut r = c_ints(0 - 5, 250, 0 - 300, 65000, 0 - 70000, 4000000000, 9007199254740993, u64(0 - 1))
}

// Values outside their types are cut before C sees them.
export fn a_wrap() (r: string)
{
    let a: i64 = 251
    let b: i64 = 40000
    let c: i64 = 2147483648
    let d: i64 = 0 - 1
    mut r = c_ints(i8(a), u8(d - 5), i16(b), u16(d), i32(c), u32(d), 0, 0)
}

// Two calls: the first string stays as it was, though C wrote the second
// one into the same memory.
export fn a_two() (r: string)
{
    let a: string = c_upper("first")
    let b: string = c_upper("second")
    mut r = __str_cat(a, b)
}

export fn a_many() (r: i64)
{
    mut r = c_many(1, 2, 3, 4, 5, 6, 7, 8, 0 - 9, 0 - 1000, 0 - 100000, 12345678901, 200, true)
}

export fn a_floats(a: f32, b: f64) (r: f64)
{
    mut r = c_floats(a, b) + c_f32(0.1)
}

export fn a_fmany() (r: f64)
{
    mut r = c_fmany(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 0.5, 0.25, 0.125)
}

export fn a_truth(a: bool) (r: bool)
{
    mut r = !c_bool(a)
}

export fn a_shout(s: string) (r: string)
{
    mut r = __str_cat(c_upper(s), "!")
}

// A string from C belongs to the program: C may change its own copy.
export fn a_keep(s: string)
{
    mut g_kept = s
}

export fn a_kept() (r: string)
{
    mut r = g_kept
}

// What a function of C gives is cut to the type of its result.
export fn a_narrow(v: i64) (r: i64)
{
    mut r = c_i8(v) + c_u8(v) * 10 + c_i16(v) * 100 + c_u16(v) * 1000 + c_i32(v) * 10000 + c_u32(v) * 100000
}

export fn a_small(a: i8, b: u8, c: i16, d: u16, e: i32, f: u32) (r: i64)
{
    mut r = a + b * 10 + c * 100 + d * 1000 + e * 10000 + f * 100000
}

export fn a_u64(a: u64) (r: u64)
{
    mut r = a
}

export fn a_emany(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, i: i8, j: i16, k: i32, l: i64, m: u8, n: bool, x1: f64, x2: f64, x3: f64, x4: f64, x5: f64, x6: f64, x7: f64, x8: f64, y: f32, z: f64, s: string) (r: f64)
{
    let w: i64 = a + b + c + d + e + f + g + h + i + j + k + l + m + i64(n)
    if __str_len(s) != 3 {
        mut w = 0
    }
    mut r = __i2f(w) + x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8 + y + z
}

export fn a_slices() (r: f64)
{
    let xs: [f32] = make([f32], 3)
    let ys: [i64] = make([i64], 2)
    let zs: [u8] = make([u8], 4)
    mut xs[0] = 0.5
    mut xs[1] = 1.25
    mut xs[2] = 2.0
    mut ys[0] = 10
    mut ys[1] = 9007199254740993
    mut zs[3] = 255
    let is: [i32] = make([i32], 3)
    mut is[0] = 1
    mut is[1] = 0 - 2
    mut is[2] = 3
    c_double(is)
    let t: i64 = is[0] * 100 + is[1] * 10 + is[2]
    let empty: [f32] = xs[1..1]
    mut r = c_sum(xs, ys, zs) + c_sum(empty, ys[0..1], zs[0..0]) + __i2f(t) * 1000.0
}

// C's array, changed in place and returned in part.
export fn a_scale(xs: [f64], k: f64) (r: [f64])
{
    for i in 0..xs.len {
        mut xs[i] = xs[i] * k
    }
    mut r = xs[1..]
}

export fn a_total(n: i64) (r: i64)
{
    for v in c_range(n) {
        mut r = r + v
    }
}

export fn a_count() (r: i64)
{
    c_nothing()
    mut g_count = g_count + 1
    mut r = g_count
}

// A closure goes to C as a number and comes back to be called.
export fn a_back(x: i64) (r: i64)
{
    let k: i64 = 100
    mut r = c_call(|y| y * 2 + k, x)
}

export fn a_call(f: i64, x: i64) (r: i64)
{
    mut r = __call_fn(f, x)
}

export fn a_coro() (r: i64)
{
    let c: i64 = __coro_create(counter, 3)
    while __coro_done(c) == 0 {
        let v: i64 = __coro_resume(c)
        if __coro_done(c) == 0 {
            mut r = r * 10 + v
        }
    }
}

coro counter(n: i64) (r: i64)
{
    for i in 0..n {
        yield i + 1
    }
}

// Threads of alang started from a call of C.
export fn a_threads(n: i64) (r: i64)
{
    let total: i64 = __alloca(8)
    __mem_store(total, 0)
    __par_for(n, |from, to, sum| {
        let mine: i64 = 0
        for i in from..to { mut mine = mine + i }
        __atomic_add(sum, mine)
    }, total)
    mut r = __mem_load(total)
}
