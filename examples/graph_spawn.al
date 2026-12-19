// spawn: a new copy of a graph for every value of an edge.
//
// For every number from 1 to N (30 when no argument says otherwise) a copy
// of the graph steps runs: the coroutine walk yields the steps of the
// Collatz sequence from the number, and reduce counts them.  Each copy
// sends its count, with the number, to the edge counts of main, which
// every copy writes.  At most 8 copies run at once.  main prints the
// number with the longest sequence, and how many steps it has.
//
//   counts = chan<Count>(16)
//   numbers(n) |> spawn steps[8] |> counts

struct Count { n: i64, steps: i64 }

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}

coro walk(n: i64) (r: stream<i64>) {
    let x: i64 = n
    while x != 1 {
        if x % 2 == 0 {
            mut x = x / 2
        } else {
            mut x = 3 * x + 1
        }
        yield x
    }
}

fn one(x: i64) (r: i64) { mut r = 1 }
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }

// the count of the copy for n
coro label(from: chan<i64>, out: chan<Count>, n: i64) {
    for s in from {
        let e: i64 = __chan_send_b(out, Count { n: n, steps: s })
    }
}

graph steps(out: chan<Count>, n: i64) {
    walk(n) |> map(one) |> reduce(add, 0) |> label(n) |> out
}

fn longest(c: Count, best: Count) (r: Count) {
    mut r = best
    if c.steps > best.steps || (c.steps == best.steps && c.n < best.n) { mut r = c }
}

fn show(c: Count) {
    println(c.n)
    println(c.steps)
}

graph main {
    counts = chan<Count>(16)
    numbers(graph_num(0, 30)) |> spawn steps[8] |> counts
    counts |> reduce(longest, Count { n: 0, steps: 0 - 1 }) |> show
}
