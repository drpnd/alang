// What graph_yield_check.py runs: coroutines that yield as nodes of a
// graph (SYNTAX.md, "Coroutines that yield"), with numbers, floats,
// structs, strings and slices, several results, copies, small edges, a
// graph with parameters, a node that yields once for each value that
// comes in, and coroutines and a graph with ports (parameters stream<T>
// and results stream<T>).  Its argument is how many values every chain gets.  Every
// chain ends in one number, to which it adds its own multiple of 10^15.
//
// It has no import: a program with a graph gets lib/graph.al from the
// compiler.

struct Point { x: i64, y: i64 }

// a source: the numbers 0 .. n-1
coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

// the numbers for ever: the node ends when nobody reads its edge
coro naturals() (r: stream<i64>) {
    let i: i64 = 0
    loop {
        yield i
        mut i = i + 1
    }
}

// two results of two types
coro classify(from: chan<i64>, half: i64) (small: stream<i64>, big: stream<Point>) {
    for v in from {
        if v < half {
            yield small <- v
        } else {
            yield big <- Point { x: v, y: v * 2 }
        }
    }
}

// a plain yield goes on the edge of the port used last
coro thirds(from: chan<i64>) (a: stream<i64>, b: stream<i64>) {
    for v in from {
        if v % 3 == 0 {
            yield a <- v
        } else {
            if v % 3 == 1 {
                yield b <- v
            } else {
                yield v
            }
        }
    }
}

// one value in, two out
coro twice(from: chan<i64>) (r: stream<i64>) {
    for v in from {
        yield v
        yield v
    }
}

coro double(from: chan<i64>) (r: stream<i64>) {
    for v in from { yield v * 2 }
}

// for each value that comes in, the next of 1, 2, 3, ... in its place
coro stamps() (r: stream<i64>) {
    let i: i64 = 1
    loop {
        yield i
        mut i = i + 1
    }
}

// the same, k times, then it has finished
coro few(k: i64) (r: stream<i64>) {
    for i in 0..k { yield 100 + i }
}

coro words(n: i64) (r: stream<string>) {
    for i in 0..n { yield __str_fmt_int(i * 3) }
}

coro rows(n: i64) (r: stream<[i64]>) {
    for i in 0..n {
        let s: [i64] = make([i64], i % 4 + 1)
        for j in 0..s.len { mut s[j] = i + j }
        yield s
    }
}

coro halves(n: i64) (r: stream<f64>) {
    for i in 0..n { yield f64(i) / 2.0 }
}

// the first k values, then it has finished
coro first(from: chan<i64>, to: chan<i64>, k: i64) {
    let sum: i64 = 0
    let got: i64 = 0
    while got < k && __chan_wait_recv(from) == 1 {
        mut sum = sum + __chan_recv(from)
        mut got = got + 1
    }
    let s: i64 = __chan_send_b(to, sum)
}

graph doubled(from: chan<i64>, to: chan<i64>) {
    from |> double |> to
}

// ports: the edges it reads are its parameters stream<T>, those it writes
// its results, and the other parameters its arguments, in any order
coro squares(from: stream<i64>) (to: stream<i64>) {
    for v in from { yield v * v }
}

coro scaled(k: i64, from: stream<i64>) (to: stream<Point>) {
    for v in from { yield Point { x: v, y: v * k } }
}

coro zip2(a: stream<i64>, b: stream<i64>) (s: stream<i64>) {
    while __chan_wait_recv(a) == 1 && __chan_wait_recv(b) == 1 {
        yield __chan_recv(a) + __chan_recv(b)
    }
}

graph staged(from: stream<i64>, k: i64) (to: stream<Point>) {
    from |> scaled(k) |> to
}

fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }
fn add(p: Point, s: Point) (r: Point) { mut r = Point { x: s.x + p.x, y: s.y + p.y } }
fn width(s: [i64]) (r: i64) {
    mut r = 0
    for v in s { mut r = r + v }
}

graph yields {
    let n: i64 = graph_num(0, 100)
    let t: i64 = 1000000000000000
    results = chan<i64>(4)

    // a source and two results of two types
    small = chan<i64>(2)
    big = chan<Point>(2)
    count(n) |> classify(n / 2) |> (small, big)
    small |> reduce(plus, 0) |> map(|v| v + t) |> results
    big |> reduce(add, Point { x: 0, y: 0 }) |> map(|p| (r: i64) { mut r = p.x * 3 + p.y + 2 * t }) |> results

    // ports by name and by the last one used
    a = chan<i64>(2)
    b = chan<i64>(2)
    count(n) |> thirds |> (a, b)
    a |> reduce(plus, 0) |> map(|v| v + 3 * t) |> results
    b |> reduce(plus, 0) |> map(|v| v + 4 * t) |> results

    // edges of one value: the coroutines wait for values and for room
    e1 = chan<i64>(1)
    e2 = chan<i64>(1)
    count(n) |> e1 |> twice |> e2 |> twice |> reduce(plus, 0) |> map(|v| v + 5 * t) |> results

    // copies, and a graph with parameters
    count(n) |> double[3] |> reduce(plus, 0) |> map(|v| v + 6 * t) |> results
    count(n) |> doubled |> doubled |> reduce(plus, 0) |> map(|v| v + 7 * t) |> results

    // one value for each value that comes in
    count(n) |> stamps |> reduce(plus, 0) |> map(|v| v + 8 * t) |> results
    count(n) |> few(3) |> reduce(plus, 0) |> map(|v| v + 9 * t) |> results

    // strings, slices and floats
    words(n) |> map(|s| __str_len(s)) |> reduce(plus, 0) |> map(|v| v + 10 * t) |> results
    rows(n) |> width |> reduce(plus, 0) |> map(|v| v + 11 * t) |> results
    halves(n) |> map(|x| (r: i64) { mut r = i64(x * 4.0) }) |> reduce(plus, 0) |> map(|v| v + 12 * t) |> results

    // a source that does not end, and a node that stops reading it
    naturals() |> first(5) |> map(|v| v + 13 * t) |> results

    // ports: copies of a coroutine with ports, a graph with ports, and a
    // coroutine that reads two edges
    count(n) |> squares[3] |> reduce(plus, 0) |> map(|v| v + 14 * t) |> results
    count(n) |> staged(3) |> reduce(add, Point { x: 0, y: 0 }) |> map(|p| (r: i64) { mut r = p.x + p.y + 15 * t }) |> results
    za = chan<i64>(64)
    zb = chan<i64>(64)
    count(n) |> broadcast |> (za, zb)
    (za, zb) |> zip2 |> reduce(plus, 0) |> map(|v| v + 16 * t) |> results

    results |> sink("stdout")
}
