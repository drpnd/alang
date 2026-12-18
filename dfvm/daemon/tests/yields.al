// Coroutines that yield as nodes on hosts and on groups of hosts, for the
// tests of dfvmd (parts_check.py).  Its arguments are
//
//   0  how many numbers to send
//   1  the size of the edges
//   2  copies of the node on the group, for each host
//
// It prints two sums: of each even number squared and that plus one, and
// of 1, 2, 3, ... for each odd number.  It has no import: a program with
// a graph has lib/graph.al.

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

// two edges out
coro parity(from: chan<i64>) (even: stream<i64>, odd: stream<i64>) {
    for v in from {
        if v % 2 == 0 {
            yield even <- v * v
        } else {
            yield odd <- v
        }
    }
}

// two values for each: it keeps nothing from one value to the next, so
// it runs on a group
coro twice(from: chan<i64>) (r: stream<i64>) {
    for v in from {
        yield v
        yield v + 1
    }
}

// one value for each value that comes, in its place
coro stamps() (r: stream<i64>) {
    let i: i64 = 1
    loop {
        yield i
        mut i = i + 1
    }
}

fn add(v: i64, r: i64) (s: i64) { mut s = v + r }

graph yields {
    let n: i64 = graph_num(0, 100)
    let size: i64 = graph_num(1, 8)
    let copies: i64 = graph_num(2, 1)
    evens = chan<i64>(size)
    odds = chan<i64>(size)
    sums = chan<i64>(2)
    @far/count(n) |> @left/parity |> (evens, odds)
    evens |> @workers[]/twice[copies] |> @far/reduce(add, 0) |> sums
    odds |> @left/stamps |> reduce(add, 0) |> sums
    sums |> @sink/sink("stdout")
}
