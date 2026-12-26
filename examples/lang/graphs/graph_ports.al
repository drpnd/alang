// Ports in the signature: a coroutine reads the edges that are its
// parameters stream<T> and writes those that are its results stream<T>
// with yield; its other parameters are the arguments of the node.  A
// graph says the same about the edges it gets.  The chain names the ports
// of a node where their order is not plain: (big: b, small: s).
//
// It prints the sum of the squares of 0 to 9 that are below 30 (55), the
// sum of the others as points, 100 x + y (23021), and the sum of the
// differences of two streams (54).

struct Point { x: i64, y: i64 }

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

coro squares(from: stream<i64>) (to: stream<i64>) {
    for v in from { yield v * v }
}

coro classify(from: stream<i64>, limit: i64) (small: stream<i64>, big: stream<Point>) {
    for v in from {
        if v < limit {
            yield small <- v
        } else {
            yield big <- Point { x: v, y: v / 10 }
        }
    }
}

// the difference of the values of two edges, as long as both have one
coro diff(a: stream<i64>, b: stream<i64>) (r: stream<i64>) {
    for x in a {
        let y: i64 = chan_recv(b)
        yield x - y
    }
}

fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }

// a graph with ports: it reads from and writes small and big
graph sorted(from: stream<i64>, limit: i64) (small: stream<i64>, big: stream<Point>) {
    from |> squares |> classify(limit) |> (small: small, big: big)
}

graph main {
    small = chan<i64>(1)
    big = chan<i64>(1)
    diffs = chan<i64>(1)
    s = chan<i64>(4)
    b = chan<Point>(4)
    count(10) |> sorted(30) |> (big: b, small: s)
    s |> reduce(plus, 0) |> small
    b |> map(|p| (r: i64) { mut r = p.x * 100 + p.y }) |> reduce(plus, 0) |> big

    tens = chan<i64>(4)
    ones = chan<i64>(4)
    count(4) |> map(|v| v * 10) |> tens
    count(4) |> ones
    (b: ones, a: tens) |> diff |> reduce(plus, 0) |> diffs

    (small, big, diffs) |> concat |> sink("stdout")
}
