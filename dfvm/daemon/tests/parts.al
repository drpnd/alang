// A graph of parts of the library and a route on hosts and on groups of
// hosts, for the tests of dfvmd (parts_check.py).  Its arguments are
//
//   0  how many numbers to send
//   1  the size of the edges
//   2  copies of the parts on the groups, for each host
//
// It prints two sums: the squares of the numbers plus one each, and what
// a route makes of the squares that are multiples of 3.

import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn square(x: i64) (r: i64) { mut r = x * x }
fn add(v: i64, r: i64) (s: i64) { mut s = v + r }
fn third(x: i64) (r: i64) { mut r = x / 3 }
fn same(x: i64) (r: i64) { mut r = x }

route kind {
    v if v % 2 == 0 => third,
    _ => same
}

graph parts {
    let n: i64 = graph_num(0, 100)
    let size: i64 = graph_num(1, 8)
    let copies: i64 = graph_num(2, 1)
    work = chan<i64>(size)
    a = chan<i64>(size)
    b = chan<i64>(size)
    evens = chan<i64>(size)
    odds = chan<i64>(size)
    sums = chan<i64>(2)
    thirds = chan<i64>(size)
    others = chan<i64>(size)
    numbers(n) |> work |> @far/map(square) |> @left/broadcast |> (a, b)
    a |> @far/split(|x| x % 2 == 0) |> (evens, odds)
    (evens, odds) |> @left/merge |> @workers[]/map[copies](|x| x + 1) |> @far/reduce(add, 0) |> sums
    b |> @workers[]/filter[copies](|x| x % 3 == 0) |> @more[]/kind |> (thirds, others)
    (thirds, others) |> merge |> reduce(|v, r| v + r, 7) |> sums
    sums |> @sink/sink("stdout")
}
