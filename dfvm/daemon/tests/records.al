// A graph with structs on its edges, on hosts and on groups of hosts, for
// the tests of dfvmd (parts_check.py).  Its arguments are
//
//   0  how many points to send
//   1  the size of the edges
//   2  copies of the nodes on the groups, for each host
//
// It prints four numbers, each with its own multiple of 10^15: how many
// points came through, twice the sum of half their x, the largest of
// them, and the sum of the weights of all points.

import "lib/graph.al"

struct Point { x: i64, y: i64 }
// What goes from host to host: numbers, a bool and a struct of numbers.
struct Stat { n: i64, sum: f64, top: Point, ok: bool }

coro points(out: chan<Point>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, Point { x: i, y: i * i % 97 }) != 1 { break }
    }
}

fn swap(p: Point) (r: Point) { mut r = Point { x: p.y, y: p.x } }
fn far_away(p: Point) (r: bool) { mut r = p.x > 10 }
fn stat(p: Point, s: Stat) (r: Stat) {
    mut r = Stat { n: s.n + 1, sum: s.sum + f64(p.x) * 0.5, top: s.top, ok: true }
    if p.x * 100000 + p.y > s.top.x * 100000 + s.top.y { mut r.top = p }
}
fn weigh(p: Point) (r: i64) { mut r = p.x * 3 + p.y }
fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }
fn show(s: Stat) {
    let t: i64 = 1000000000000000
    if s.ok {
        println(t + s.n)
        println(2 * t + i64(s.sum * 2.0))
        println(3 * t + s.top.x * 100000 + s.top.y)
    }
}

graph records {
    let n: i64 = graph_num(0, 100)
    let size: i64 = graph_num(1, 8)
    let copies: i64 = graph_num(2, 1)
    let t: i64 = 1000000000000000
    work = chan<Point>(size)
    a = chan<Point>(size)
    b = chan<Point>(size)
    points(n) |> work |> @far/swap |> @left/broadcast |> (a, b)
    a |> @workers[]/map[copies](|p| Point { x: p.x + 1, y: p.y }) |> @far/filter(far_away) |> @left/reduce(stat, Stat { n: 0, sum: 0.0, top: Point { x: 0, y: 0 }, ok: true }) |> @sink/show
    b |> @more[]/weigh[copies] |> reduce(plus, 0) |> map(|v| v + 4 * t) |> @sink/sink("stdout")
}
