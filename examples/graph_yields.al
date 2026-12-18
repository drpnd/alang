// Coroutines that yield as the nodes of a graph, in a program without an
// import: a program with a graph has lib/graph.al.
//
// collatz yields the steps of the Collatz sequence of each number that
// comes, and sizes sends those above 100 to one edge and the others to
// the other.  tally has no channel: it yields 1, 2, 3, ... once for each
// value that comes, so the largest of them is how many came.  It prints
// how many steps were 100 or less for the numbers 1 to 20, and the
// largest step.

coro upto(n: i64) (r: stream<i64>) {
    for i in 1..n + 1 { yield i }
}

coro collatz(from: chan<i64>) (r: stream<i64>) {
    for v in from {
        let x: i64 = v
        while x != 1 {
            if x % 2 == 0 {
                mut x = x / 2
            } else {
                mut x = 3 * x + 1
            }
            yield x
        }
    }
}

coro sizes(from: chan<i64>) (small: stream<i64>, big: stream<i64>) {
    for v in from {
        if v > 100 {
            yield big <- v
        } else {
            yield small <- v
        }
    }
}

coro tally() (r: stream<i64>) {
    let i: i64 = 1
    loop {
        yield i
        mut i = i + 1
    }
}

fn most(v: i64, r: i64) (s: i64) {
    mut s = r
    if v > r { mut s = v }
}

graph main {
    small = chan<i64>(8)
    big = chan<i64>(8)
    a = chan<i64>(1)
    b = chan<i64>(1)
    upto(graph_num(0, 20)) |> collatz |> sizes |> (small, big)
    small |> tally |> reduce(most, 0) |> a
    big |> reduce(most, 0) |> b
    (a, b) |> concat |> sink("stdout")
}
