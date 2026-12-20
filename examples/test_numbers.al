// Whole numbers of every width, u64, floats, and strings: what their
// types say is what happens, on every processor and on the web.

let g_byte: u8 = 250

fn half(x: f64) (r: f64) { mut r = x / 2 }
fn low(x: u8) (r: i64) { mut r = x }
fn narrow(x: i64) (r: i8) { mut r = i8(x) }
fn call(f: i64, x: i64) (r: i64) { mut r = __call_fn(f, x) }
// the same numbers, but the compiler does not know them
fn same(x: i64) (r: i64) { mut r = x }
fn real(x: f64) (r: f64) { mut r = x }

// A value that goes into a narrow place with TYPE(x) keeps its low bits
// there, and so does arithmetic of a narrow type when it is stored.
fn widths() (r: i64)
{
    let a: u8 = u8(same(300))
    let b: i8 = i8(same(200))
    let c: i16 = i16(same(40000))
    let d: u16 = u16(same(0 - 1))
    let e: i32 = i32(same(3000000000))
    let f: u32 = u32(same(0 - 1))
    println(a) println(b) println(c) println(d) println(e) println(f)
    mut a = a + 250
    println(a)
    mut g_byte = g_byte + 10
    println(g_byte)
    println(narrow(130))
    println(low(u8(same(513))))
    println(call(low, 513))
    println(i8(same(128)) + 1)
    let g = |x: u8| x + 1
    println(call(g, 256))
    mut r = 0
}

// u64: the numbers from 0 to 2^64 - 1.
fn unsigned() (r: i64)
{
    let big: u64 = 18446744073709551615
    let top: u64 = same(1 << 63)
    let two: u64 = 2
    println(big) println(top)
    println(big / 10) println(big % 10) println(top / 3) println(big / top)
    println(big / two) println(two / big) println(two % big) println(top % big)
    println(big >> 60) println(i64(big) >> 60)
    println(big > two) println(two < big) println(big <= two) println(top >= two)
    println(big == 18446744073709551615)
    println(big + 2)
    println(i64(big))
    println(f64(big)) println(f64(top)) println(f64(two))
    println(u64(real(1e19))) println(u64(real(-5.0))) println(u64(real(1e30)))
    println(__str_fmt_u64(top))
    print(big) print(" ") print(two) println("")
    mut r = 0
}

// The lowest number of 64 bits, divided by -1: the result has no place,
// and is the lowest number again.
fn signed() (r: i64)
{
    let m: i64 = same(1 << 63)
    let one: i64 = same(0 - 1)
    println(m) println(m / one) println(m % one)
    println(same(-7) / 2) println(same(-7) % 2) println(same(7) / one)
    println(same(-16) >> 2)
    mut r = 0
}

// A float is written with the fewest digits that give it back.
fn floats() (r: i64)
{
    println(0.1) println(0.1 + 0.2) println(real(1.0) / 3) println(2.0)
    println(half(5)) println(real(1e15)) println(real(1e16))
    println(123456789.125) println(real(1e100)) println(real(1.5e-7))
    println(0.0001) println(0.00001) println(0.000001)
    println(1.7976931348623157e308) println(real(5e-324))
    println(real(2.2250738585072014e-308)) println(9007199254740993.0)
    let z: f64 = real(0.0)
    println(1 / z) println(-1 / z) println(z / z) println(-z)
    let s: f32 = 0.1
    let t: f32 = 16777216
    println(s) println(f64(s)) println(s * 3) println(t) println(f32(1) / 3)
    println(__str_cat("pi is about ", __str_fmt_f64(3.14159)))
    println(__str_fmt_f32(s))
    print(1.5) print(" ") print(s) println("")
    println(__f64_bits(1.0)) println(__f64_from_bits(4611686018427387904))
    mut r = 0
}

// 0.0 is -0.0, and NaN is nothing: not less, not greater, not the same.
fn compare() (r: i64)
{
    let z: f64 = real(0.0)
    let inf: f64 = 1 / z
    let nan: f64 = z / z
    println(z == -z) println(-z < z) println(inf == inf) println(inf <= inf)
    println(-inf < inf) println(inf > 1e308) println(inf < inf)
    println(nan == nan) println(nan != nan) println(nan < 1) println(nan > 1)
    println(nan <= 1) println(nan >= 1) println(1 < nan) println(!(nan < 1))
    println(real(-2.0) < real(-1.0)) println(real(1.0) >= real(1.0))
    let s: f32 = 0.3
    println(s == 0.3) println(s < 0.5)
    if nan < 1 { println("wrong") } else { println("right") }
    mut r = 0
}

// A float that becomes a whole number loses what is behind the point.
fn whole() (r: i64)
{
    println(i64(real(2.9))) println(i64(real(-2.9)))
    println(i64(real(1e300))) println(i64(real(-1e300)))
    println(i64(real(0.0) / real(0.0)))
    println(i64(real(-9223372036854775808.0)))
    println(u8(real(200.5))) println(i32(real(-7.5)))
    mut r = 0
}

// Two strings are the same when their bytes are; 0 is no string.
fn strings() (r: i64)
{
    let a: string = __str_cat("data", "flow")
    let b: string = "dataflow"
    let none: string = 0
    println(a == b) println(a != b) println(a == "dataflo") println(a == "dataflow!")
    println(a == a) println(none == 0) println(none == a) println(a != 0)
    println(none == none) println("" == none) println("" == "")
    match a { "data" => println(1), "dataflow" => println(2), _ => println(3) }
    println(a)
    mut r = 0
}

coro source(a: chan<f64>, b: chan<bool>, c: chan<u64>)
{
    __chan_send_b(a, 1)
    __chan_send_b(a, same(7))
    __chan_send_b(a, 2.5)
    __chan_send_b(b, same(3) < 4)
    __chan_send_b(c, 18446744073709551615)
    __chan_close(a)
    __chan_close(b)
    __chan_close(c)
}

coro sink(a: chan<f64>, b: chan<bool>, c: chan<u64>)
{
    for x in a { println(x / 2) }
    for x in b { if x { println("yes") } }
    for x in c { println(x / 3) }
}

// Values keep their type on their way through a channel.
fn channels() (r: i64)
{
    let q: i64 = __sched_create()
    let a: chan<f64> = __chan_create(2)
    let b: chan<bool> = __chan_create(2)
    let c: chan<u64> = __chan_create(2)
    __sched_spawn(q, __coro_create(source, a, b, c))
    __sched_spawn(q, __coro_create(sink, a, b, c))
    __sched_run(q)
    mut r = 0
}

fn main() (r: i64)
{
    println("widths") widths()
    println("unsigned") unsigned()
    println("signed") signed()
    println("floats") floats()
    println("compare") compare()
    println("whole") whole()
    println("strings") strings()
    println("channels") channels()
    mut r = 0
}
