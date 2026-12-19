// spawn NAME on a host and on a group of hosts, for the tests of dfvmd
// (parts_check.py, move_check.py).  Its arguments are
//
//   0  how many numbers to send
//   1  the size of the edges
//   2  how many copies of what spawn starts may run at once, on each host
//      (0: as many as the size of the edge on a group, and no limit on a
//      host)
//   3  how many milliseconds a copy waits before it sends (0: none)
//
// It prints six lines, each its number times 10^15 plus a sum: of what
// the copies on the host left sent, of the same on the group, of the even
// and of the odd numbers, which a coroutine on the group sends to two
// edges, and of what spawn inside a copy on the group sent.  It has no
// import: a program with a graph has lib/graph.al.

struct Pair { v: i64, sq: i64 }

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn add(v: i64, r: i64) (s: i64) { mut s = v + r }

// waits ms milliseconds, and gives 0
fn nap(ms: i64) (r: i64) {
    mut r = 0
    if ms > 0 {
        mut r = __poll(0, 0, ms)
        mut r = 0
    }
}

// a graph for every value: v times 0, 1, ... v % 5
graph square(out: chan<i64>, wait: i64, v: i64) {
    count(v % 5 + 1) |> map(|x| x * v + nap(wait)) |> out
}

// a coroutine for every value, which writes one of two edges
coro parity(evens: chan<i64>, odds: chan<Pair>, wait: i64, v: i64) {
    let e: i64 = nap(wait)
    if v % 2 == 0 {
        mut e = __chan_send_b(evens, v)
    } else {
        mut e = __chan_send_b(odds, Pair { v: v, sq: v * v })
    }
}

// spawn in a copy that spawn started: it sends to an edge of the copy, and
// to the edge of the copy that is an edge of the graph
coro mark(out: chan<i64>, v: i64) {
    let e: i64 = __chan_send_b(out, v + 1)
}
graph inner(out: chan<i64>, v: i64) {
    count(v % 3 + 1) |> spawn mark[2] |> reduce(add, 0) |> out
}
graph fan(out: chan<i64>, v: i64) {
    count(v % 4) |> spawn mark |> out
}

graph spawns {
    let n: i64 = graph_num(0, 100)
    let size: i64 = graph_num(1, 8)
    let most: i64 = graph_num(2, 4)
    let wait: i64 = graph_num(3, 0)
    a = chan<i64>(size)
    b = chan<i64>(size)
    evens = chan<i64>(size)
    odds = chan<Pair>(size)
    sums = chan<i64>(8)
    @far/count(n) |> a |> @left/spawn square[most](wait) |> @far/reduce(add, 0)
        |> map(|s| s + 1000000000000000) |> sums
    @far/count(n) |> b |> @workers[]/spawn square[most](wait) |> reduce(add, 0)
        |> map(|s| s + 2000000000000000) |> sums
    @far/count(n) |> @workers[]/spawn parity(wait) |> (evens, odds)
    evens |> reduce(add, 0) |> map(|s| s + 3000000000000000) |> sums
    odds |> map(|p| p.sq + p.v) |> reduce(add, 0) |> map(|s| s + 4000000000000000) |> sums
    @far/count(n) |> @workers[]/spawn inner[most] |> @left/reduce(add, 0)
        |> map(|s| s + 5000000000000000) |> sums
    @far/count(n) |> @workers[]/spawn fan |> reduce(add, 0)
        |> map(|s| s + 6000000000000000) |> sums
    sums |> @sink/sink("stdout")
}
