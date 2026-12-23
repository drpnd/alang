// Loops of edges that start with values.  An edge may hold values when
// the graph starts (first: [...]), and delay(V) is a node that passes on
// what it reads after V; scan(F, FIRST) sends every step of a fold.
//
// It prints the Fibonacci numbers below 100, whose two edges a and b go
// round and start with 0 and 1; then the running sums of 1 to 5, once from
// a loop with delay and once from scan.

coro step(a: stream<i64>, b: stream<i64>, n: i64) (out: stream<i64>, na: stream<i64>, nb: stream<i64>) {
    for i in 0..n {
        let x: i64 = chan_recv(a)
        let y: i64 = chan_recv(b)
        yield out <- x
        yield na <- y
        yield nb <- x + y
    }
}

coro count(n: i64) (r: stream<i64>) {
    for i in 1..n + 1 { yield i }
}

// the running sum of what comes, with what the loop brings back
coro add(from: stream<i64>, acc: stream<i64>) (sum: stream<i64>, back: stream<i64>) {
    for v in from {
        let s: i64 = v + chan_recv(acc)
        yield sum <- s
        yield back <- s
    }
}

fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }

graph main {
    fibs = chan<i64>(16)
    sums = chan<i64>(8)
    steps = chan<i64>(8)

    // the Fibonacci numbers: a and b go round
    a = chan<i64>(1, first: [0])
    b = chan<i64>(1, first: [1])
    (a: a, b: b) |> step(12) |> (out: fibs, na: a, nb: b)

    // running sums: the sum so far comes back through delay
    nums = chan<i64>(8)
    acc = chan<i64>(1)
    back = chan<i64>(1)
    count(5) |> nums
    (from: nums, acc: acc) |> add |> (sum: sums, back: back)
    back |> delay(0) |> acc

    // the same with scan
    count(5) |> scan(plus, 0) |> steps

    (fibs, sums, steps) |> concat |> sink("stdout")
}
