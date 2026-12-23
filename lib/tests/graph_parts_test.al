// What graph_parts_check.py runs: the parts of lib/graph.al (map, filter,
// reduce, broadcast, merge, concat, split, route, sink, scan, delay) and
// routes of the program as nodes of a graph, and loops of edges that
// start with first values.  Its arguments are
//
//   0  how many numbers every chain gets
//   1  what goes wrong: 1 two nodes wait for ever, and a merge with them;
//      2 the function of route(F) names an edge that is not there
//
// Every chain ends in one number, to which it adds its own multiple of
// 10^15, so that the lines of the output tell which chain gave them; the
// chain of floats prints a float.

import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

coro halves(out: chan<f64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, f64(i) * 0.5) != 1 { break }
    }
}

// the running sum of what comes, with what the loop brings back
coro accum(from: chan<i64>, acc: chan<i64>, sum: chan<i64>, back: chan<i64>) {
    for v in from {
        let s: i64 = v + __chan_recv_b(acc)
        if __chan_send_b(sum, s) != 1 { break }
        if __chan_send_b(back, s) != 1 { break }
    }
}

fn square(x: i64) (r: i64) { mut r = x * x }
fn add(v: i64, sum: i64) (r: i64) { mut r = v + sum }
fn even(x: i64) (r: bool) { mut r = x % 2 == 0 }
// The order of the values counts.
fn chain(v: i64, before: i64) (r: i64) { mut r = (before * 31 + v) % 1000003 }
fn narrow(x: i64) (r: i32) { mut r = i32(x % 1000) }

// The handlers of the routes.
fn small(x: i64) (r: i64) { mut r = 1000000 + x }
fn middle(x: i64) (r: i64) { mut r = 2000000 + x }
fn large(x: i64) (r: i64) { mut r = 3000000 + x }

route size {
    v if v < 10 => small,
    v if v < 100 => middle,
    _ => large
}

// Without an arm for the other values: they are dropped.
route low {
    v if v < 5 => small
}

// A number as a message of 16 bytes: the number and its square.
coro pack(from: chan<i64>, to: chan<msg>) {
    for v in from {
        let m: msg = msg_new(16)
        let w: [i64] = msg_i64s(m)
        mut w[0] = v
        mut w[1] = v * v
        if __chan_send_b(to, m) != 1 { break }
    }
}

fn swap(m: msg) (r: msg) {
    let w: [i64] = msg_i64s(m)
    let v: i64 = w[0]
    mut w[0] = w[1]
    mut w[1] = v
    mut r = m
}

fn third(m: msg) (r: bool) {
    let w: [i64] = msg_i64s(m)
    mut r = w[1] % 3 == 0
}

coro unpack(from: chan<msg>, to: chan<i64>) {
    for m in from {
        let w: [i64] = msg_i64s(m)
        let e: i64 = __chan_send_b(to, w[0] - w[1])
        mut e = msg_free(m)
    }
}

// Waits for a value that never comes when how is 1.
coro hold(from: chan<i64>, to: chan<i64>, how: i64) {
    if how == 1 {
        let v: i64 = __chan_recv_b(from)
        let e: i64 = __chan_send_b(to, v)
    }
}

// v when how is k, else 0.
fn when(how: i64, k: i64, v: i64) (r: i64) {
    mut r = 0
    if how == k { mut r = v }
}

// Parts in a graph that stands in the graph, with copies, a function that
// it gets and a closure that takes a parameter of the graph.
graph scaled(from: chan<i64>, to: chan<i64>, k: i64, f: i64) {
    let twice: i64 = k * 2
    from |> map[2](f) |> filter[3](|x| x % k == 0) |> map(|x| x / k + twice) |> to
}

graph parts {
    let n: i64 = graph_num(0, 100)
    let how: i64 = graph_num(1, 0)
    let t: i64 = 1000000000000000
    let stuck: i64 = when(how, 1, 1)
    let bad: i64 = when(how, 2, 5)
    results = chan<i64>(4)

    // functions and closures
    numbers(n) |> map(square) |> filter(even) |> reduce(add, 0) |> map(|x| x + t) |> results
    numbers(n) |> map(|x| x * 3) |> filter(|x| x % 2 == 1) |> reduce(|v, sum| v + sum, 5) |> map(|x| x + 2 * t) |> results

    // every value to each edge, and all edges into one
    b1 = chan<i64>(2)
    b2 = chan<i64>(2)
    b3 = chan<i64>(2)
    numbers(n) |> broadcast |> (b1, b2, b3)
    (b1, b2, b3) |> merge |> reduce(add, 0) |> map(|x| x + 3 * t) |> results

    // the values that fit and the others, one edge behind the other
    yes = chan<i64>(n + 1)
    no = chan<i64>(n + 1)
    numbers(n) |> split(even) |> (yes, no)
    (yes, no) |> concat |> reduce(chain, 7) |> map(|x| x + 4 * t) |> results

    // the function names the edge, and -1 none
    r0 = chan<i64>(2)
    r1 = chan<i64>(2)
    r2 = chan<i64>(2)
    numbers(n) |> route(|x| x % 4 - 1 + bad) |> (r0, r1, r2)
    r0 |> reduce(add, 0) |> map(|x| x + 5 * t) |> results
    r1 |> reduce(add, 0) |> map(|x| x + 6 * t) |> results
    r2 |> reduce(add, 0) |> map(|x| x + 7 * t) |> results

    // a route of the program: an edge for each arm, one edge, no default
    s = chan<i64>(2)
    m = chan<i64>(2)
    l = chan<i64>(2)
    numbers(n) |> size |> (s, m, l)
    s |> reduce(add, 0) |> map(|x| x + 8 * t) |> results
    m |> reduce(add, 0) |> map(|x| x + 9 * t) |> results
    l |> reduce(add, 0) |> map(|x| x + 10 * t) |> results
    numbers(n) |> size |> reduce(add, 0) |> map(|x| x + 11 * t) |> results
    numbers(n) |> low |> reduce(add, 0) |> map(|x| x + 12 * t) |> results

    // a graph of parts in the graph, twice
    numbers(n) |> scaled[2](7, square) |> reduce(add, 0) |> map(|x| x + 13 * t) |> results

    // messages: each edge of a broadcast gets its own
    m1 = chan<msg>(2)
    m2 = chan<msg>(2)
    numbers(n) |> pack |> broadcast |> (m1, m2)
    m1 |> map(swap) |> unpack |> reduce(add, 0) |> map(|x| x + 14 * t) |> results
    m2 |> filter(third) |> unpack |> reduce(add, 0) |> map(|x| x + 15 * t) |> results

    // other types: 32 bits, and floats to a sink of their own
    numbers(n) |> map(narrow) |> filter(|x| x > 2) |> reduce(|v, sum| v + sum, 0) |> map(|x| i64(x) + 16 * t) |> results
    halves(n) |> map(|x| x * 3.0) |> filter(|x| x > 2.0) |> reduce(|v, sum| v + sum, 0.25) |> sink("stdout")

    // scan, and loops that start with a first value: one on the edge, and
    // one from delay
    numbers(n) |> scan(add, 0) |> reduce(add, 0) |> map(|x| x + 18 * t) |> results
    f1 = chan<i64>(4)
    back1 = chan<i64>(1, first: [100])
    sums1 = chan<i64>(4)
    numbers(n) |> f1
    (f1, back1) |> accum |> (sums1, back1)
    sums1 |> reduce(add, 0) |> map(|x| x + 19 * t) |> results
    f2 = chan<i64>(4)
    acc2 = chan<i64>(2)
    back2 = chan<i64>(2)
    sums2 = chan<i64>(4)
    numbers(n) |> f2
    (f2, acc2) |> accum |> (sums2, back2)
    back2 |> delay(7) |> acc2
    sums2 |> reduce(add, 0) |> map(|x| x + 20 * t) |> results

    // what goes wrong
    a = chan<i64>(2)
    b = chan<i64>(2)
    w = chan<i64>(2)
    numbers(3) |> a
    w |> hold(stuck) |> w
    w |> hold(stuck) |> b
    (a, b) |> merge |> reduce(add, 0) |> map(|x| x + 17 * t) |> results

    results |> sink("stdout")
}
