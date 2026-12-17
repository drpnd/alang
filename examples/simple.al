// The first forms of the language: a function, a coroutine, literals.

// x + y, as a coroutine that gives its value when it is resumed
coro add_later(x: i32, y: i32) (z: i32)
{
    yield x + y
    mut z = 0
}

fn add(x: i32, y: i32) (z: i32)
{
    mut z = x + y
}

fn main() (r: i32)
{
    let a: f64 = 16.0
    let b: f64 = .125
    let c: f64 = 2.
    let d: i32 = 0x1234
    let e: i32 = 0b1011
    let f: i32 = 1234
    let g: string = "abcd\"\012\x0a"
    __print_str(g)
    __fprint(a * b + c)         // the whole part: 4
    println(add(d, e))          // 4671
    let later = __coro_create(add_later, f, 1)
    println(__coro_resume(later))   // 1235
    mut r = 0
}
