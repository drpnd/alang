// What graph_nest_check.py runs: graphs that stand in other graphs
// (lib/graph.al).  Its arguments are how many numbers it sends, how many
// copies of the graph lane it has, and what goes wrong: 1 the two nodes of
// a graph in the graph wait for ever.

import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn square(x: i64) (r: i64) { mut r = x * x }

coro scale(from: chan<i64>, to: chan<i64>, k: i64) {
    for v in from { let e: i64 = __chan_send_b(to, v * k) }
}

// says once which copy it is, and hands every value on
coro tag(from: chan<i64>, to: chan<i64>, marks: chan<i64>, copy: i64) {
    let e: i64 = __chan_send_b(marks, 1 << (copy * 4))
    for v in from { mut e = __chan_send_b(to, v) }
}

coro sums(from: chan<i64>, to: chan<i64>) {
    let s: i64 = 0
    let n: i64 = 0
    for v in from {
        mut s = s + v
        mut n = n + 1
    }
    let e: i64 = __chan_send_b(to, n)
    mut e = __chan_send_b(to, s)
}

fn show(x: i64) { println(x) }

coro trouble(to: chan<i64>, how: i64) {
    if how == 1 {
        let c: chan<i64> = __chan_create(1)
        for v in c { println(v) }
    }
    for i in 0..10 { if __chan_send_b(to, i) != 1 { break } }
}

coro last(from: chan<i64>, how: i64) {
    for v in from {
        if how == 2 && v != 1 { println(v) }
    }
}

// An edge and a value of its own; it reads one edge and writes one.
graph stage(from: chan<i64>, to: chan<i64>, k: i64) {
    let size: i64 = 4
    mid = chan<i64>(size)
    from |> square |> mid |> scale(k) |> to
}

// A graph in a graph in a graph, which reads nothing.
graph feed(to: chan<i64>, n: i64) {
    numbers(n) |> stage(2) |> to
}

// Every copy has nodes and edges of its own, and all copies share the
// edges that the graph gets.  graph_copy() in a let is the number of the
// copy.
graph lane(from: chan<i64>, to: chan<i64>, marks: chan<i64>) {
    let me: i64 = graph_copy()
    inner = chan<i64>(2)
    from |> tag(me) |> (inner, marks)
    inner |> stage(1) |> to
}

// The results come one behind the other, so that the output is always the
// same.
coro order(a: chan<i64>, b: chan<i64>, to: chan<i64>) {
    let e: i64 = 0
    for v in a { mut e = __chan_send_b(to, v) }
    for v in b { mut e = __chan_send_b(to, v) }
}

// A graph that only reads, and one without edges.
graph report(a: chan<i64>, b: chan<i64>) {
    x = chan<i64>
    y = chan<i64>
    a |> sums |> x
    b |> sums |> y
    (x, y) |> order |> show
}
graph risk(how: i64) {
    trouble(how) |> last(how)
}

graph nest {
    let n: i64 = graph_num(0, 100)
    let lanes: i64 = graph_num(1, 3)
    a = chan<i64>(8)
    b = chan<i64>(8)
    marks = chan<i64>
    @left/feed(n) |> a |> lane[lanes] |> (b, marks)
    (b, marks) |> @right/report
    risk(graph_num(2, 0))
}
