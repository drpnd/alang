// The program of web_host_test.js: functions of JavaScript that alang
// calls (extern fn) and functions of alang that JavaScript calls (export
// fn), with every type.

extern fn h_ints(a: i8, b: u8, c: i16, d: u16, e: i32, f: u32, g: i64, h: u64) (r: string)
extern fn h_floats(a: f32, b: f64) (r: f64)
extern fn h_f32(a: f32) (r: f32)
extern fn h_bool(a: bool) (r: bool)
extern fn h_upper(s: string) (r: string)
extern fn h_i8(a: i64) (r: i8)
extern fn h_u8(a: i64) (r: u8)
extern fn h_i32(a: i64) (r: i32)
extern fn h_u32(a: i64) (r: u32)
extern fn h_i64(a: i64) (r: i64)
extern fn h_sum(xs: [f32], ys: [i64], zs: [u8]) (r: f64)
extern fn h_double(xs: [i32])
extern fn h_range(n: i64) (r: [i16])
extern fn h_call(f: i64, x: i64) (r: i64)
extern fn h_nothing()
// never called, so the module does not ask for it
extern fn h_missing(a: i64)

let g_count: i64 = 0

export fn ints() (r: string)
{
    mut r = h_ints(0 - 5, 250, 0 - 300, 65000, 0 - 70000, 4000000000, 9007199254740993, u64(0 - 1))
}

export fn floats(a: f32, b: f64) (r: f64)
{
    mut r = h_floats(a, b) + h_f32(0.1)
}

export fn truth(a: bool) (r: bool)
{
    mut r = !h_bool(a)
}

export fn shout(s: string) (r: string)
{
    mut r = __str_cat(h_upper(s), "!")
}

// What a host function gives is cut to the type of its result.
export fn narrow(v: i64) (r: i64)
{
    println(h_i8(v))
    println(h_u8(v))
    println(h_i32(v))
    println(h_u32(v))
    mut r = h_i64(v)
}

export fn e_small(a: i8, b: u8, c: i16, d: u16, e: i32, f: u32) (r: i64)
{
    println(a)
    println(b)
    println(c)
    println(d)
    println(e)
    println(f)
    mut r = a + b + c + d + e + f
}

export fn e_u64(a: u64) (r: u64)
{
    mut r = a
}

export fn slices() (r: f64)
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
    h_double(is)
    for v in is {
        println(v)
    }
    let empty: [f32] = xs[1..1]
    mut r = h_sum(xs, ys, zs) + h_sum(empty, ys[0..1], zs[0..0])
}

// JavaScript's array, changed in place and returned in part.
export fn scale(xs: [f64], k: f64) (r: [f64])
{
    for i in 0..xs.len {
        mut xs[i] = xs[i] * k
    }
    mut r = xs[1..]
}

export fn total(n: i64) (r: i64)
{
    for v in h_range(n) {
        mut r = r + v
    }
}

export fn count() (r: i64)
{
    h_nothing()
    mut g_count = g_count + 1
    mut r = g_count
}

// A closure goes to JavaScript as a number and comes back to be called.
export fn back(x: i64) (r: i64)
{
    let k: i64 = 100
    mut r = h_call(|y| y * 2 + k, x)
}

export fn call(f: i64, x: i64) (r: i64)
{
    mut r = __call_fn(f, x)
}

export fn leave(status: i64)
{
    print("leaving")
    let r: i64 = __os_exit(status)
}

export fn out_of_range(i: i64) (r: i64)
{
    let a: [i32] = make([i32], 4)
    mut r = a[i]
}

export fn slow_coro() (r: i64)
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

fn main(argc: i32, argv: i64) (r: i32)
{
    for i in 0..argc {
        __print_str_ln(__mem_load(argv + i * 8))
    }
    println("grüße")
    mut r = 7
}
