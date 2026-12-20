// What graph_check.py runs: a graph with every kind of node and edge
// (lib/graph.al, lib/msg.al).  Its arguments are how many numbers it
// sends, the size of the edges, how many threads it uses (0: as many as
// it wants), and what goes wrong: 1 a node gives up, 2 every node waits.

import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

// reads nothing and writes two edges
coro both(a: chan<f64>, b: chan<i8>, n: i64) {
    for i in 0..n {
        let e: i64 = __chan_send_b(a, __i2f(i) * 0.5)
        mut e = __chan_send_b(b, i8(i % 100 - 50))
    }
}

// a function as a node: one value for each
fn twice(x: i64) (r: i64) { mut r = x * 2 }
fn half(x: f64) (r: f64) { mut r = x * 0.5 }

// a message of n words, where n is the number itself
coro words(from: chan<i64>, to: chan<msg>, copy: i64) {
    for v in from {
        let m: msg = msg_new(8 + v % 300 * 8)
        let w: [i64] = msg_i64s(m)
        mut w[0] = v
        for i in 1..w.len { mut w[i] = v * i }
        let e: i64 = __chan_send_b(to, m)
    }
}

// takes only the first values: the other readers get the rest
coro few(from: chan<i64>, to: chan<msg>, most: i64) {
    let n: i64 = 0
    for v in from {
        let m: msg = msg_new(8)
        let w: [i64] = msg_i64s(m)
        mut w[0] = v
        let e: i64 = __chan_send_b(to, m)
        mut n = n + 1
        if n == most { break }
    }
}

coro add(from: chan<msg>, to: chan<i64>) {
    let sum: i64 = 0
    let count: i64 = 0
    for m in from {
        let w: [i64] = msg_i64s(m)
        for i in 1..w.len {
            if w[i] != w[0] * i { let e: i64 = graph_fail("a message has changed") }
        }
        mut sum = sum + w[0]
        mut count = count + 1
        let e: i64 = msg_free(m)
    }
    let e: i64 = __chan_send_b(to, count)
    mut e = __chan_send_b(to, sum)
}

coro floats(a: chan<f64>, b: chan<i8>, to: chan<i64>) {
    let s: f64 = 0.0
    let t: i64 = 0
    for x in a {
        mut s = s + x
        if __chan_wait_recv(b) == 1 { mut t = t + __chan_recv(b) }
    }
    let e: i64 = __chan_send_b(to, __f2i(s * 4.0))
    mut e = __chan_send_b(to, t)
}

coro hello(to: chan<msg>, name: string) {
    let m: msg = msg_of(view([u8], name, 6))
    let b: [u8] = msg_bytes(m)
    mut b[5] = '\n'
    let e: i64 = __chan_send_b(to, m)
}

coro say(from: chan<msg>) {
    for m in from {
        let e: i64 = __os_write(1, msg_bytes(m).ptr, msg_len(m))
        mut e = msg_free(m)
    }
}

coro copies(to: chan<i64>, n: i64) {
    let e: i64 = __chan_send_b(to, 1 << (n * 4))
}

coro trouble(to: chan<i64>, how: i64) {
    let e: i64 = 0
    if how == 1 { mut e = graph_fail("as asked") }
    if how == 2 {
        let c: chan<i64> = __chan_create(1)
        for v in c { mut e = v }
    }
    for i in 0..100 { if __chan_send_b(to, i) != 1 { break } }
}

coro first(a: chan<i64>) {
    if __chan_wait_recv(a) == 1 { let v: i64 = __chan_recv(a) }
}

fn show(x: i64) { println(x) }

coro thirds(to: chan<f64>) { let e: i64 = __chan_send_b(to, 1.0 / 3.0) }
fn hundreds(x: f64) { if __f2i(x * 600.0) != 100 { let e: i64 = graph_fail("a half is wrong") } }

coro sums(a: chan<i64>, to: chan<i64>) {
    let s: i64 = 0
    for v in a { mut s = s + v }
    let e: i64 = __chan_send_b(to, s)
}

// The results come one behind the other, so that the output is always the
// same.
coro order(a: chan<i64>, b: chan<i64>, c: chan<i64>, to: chan<i64>) {
    let e: i64 = 0
    for v in a { mut e = __chan_send_b(to, v) }
    for v in b { mut e = __chan_send_b(to, v) }
    for v in c { mut e = __chan_send_b(to, v) }
}

graph all {
    let n: i64 = graph_num(0, 1000)
    let size: i64 = graph_num(1, 4)
    let threads: i64 = graph_threads(graph_num(2, 0))
    work = chan<i64>(size)
    msgs = chan<msg>(size)
    halves = chan<f64>(size)
    small = chan<i8>(size)
    sum = chan<i64>(size)
    other = chan<i64>(size)
    ones = chan<i64>
    one = chan<i64>(1)

    numbers(n) |> twice |> work
    work |> @left/words[3](graph_copy()) |> msgs
    work |> @right/few[2](5) |> msgs
    msgs |> add |> sum
    both(n) |> (halves, small) |> @left/floats |> other
    copies[4](graph_copy()) |> ones |> sums |> one
    (sum, other, one) |> order |> show
    thirds() |> half |> hundreds
    hello("hello world") |> say
    trouble(graph_num(3, 0)) |> first
}
