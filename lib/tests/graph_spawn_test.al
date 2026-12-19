// spawn NAME in a graph: a new coroutine or a new copy of a graph for every
// value of an edge (graph_spawn_check.py).  Every chain prints one line,
// its number times 10^15 plus what it computed for the n values of
// graph_num(0, 100).  With graph_num(1, 0) = 1 the copies that spawn
// starts in chain 1 wait for ever, and the graph stops with its report.

struct Job { id: i64, n: i64 }

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}
coro jobs(out: chan<Job>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, Job { id: i, n: i % 7 + 1 }) != 1 { break }
    }
}
coro yieldy(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}
fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }
fn square(x: i64) (r: i64) { mut r = x * x }

// 1: a coroutine for every value; stuck 1: it waits for ever
coro tell(out: chan<i64>, k: i64, stuck: i64, v: i64) {
    if stuck == 1 {
        let c: i64 = __chan_create(1)
        let x: i64 = __chan_recv_b(c)
    }
    let e: i64 = __chan_send_b(out, v * k)
}

// 2: a graph for every value, at most 4 at once
coro one(out: chan<i64>, v: i64) {
    let e: i64 = __chan_send_b(out, v)
}
graph sq(out: chan<i64>, v: i64) {
    numbers(1) |> map(|x| x + v) |> square |> out
}

// 3: a struct for every value, two sources merged
graph work(out: chan<i64>, j: Job) {
    a = chan<i64>(4)
    b = chan<i64>(4)
    numbers(j.n) |> a
    yieldy(j.n) |> b
    (a, b) |> merge |> reduce(plus, 0) |> out
}

// 4: spawn in a graph that spawn starts
coro mark(out: chan<i64>, v: i64) {
    let e: i64 = __chan_send_b(out, 1)
}
graph inner(out: chan<i64>, n: i64) {
    numbers(n) |> spawn mark[2] |> reduce(plus, 0) |> out
}

// 5: two edges that every copy writes
graph pair(evens: chan<i64>, odds: chan<i64>, v: i64) {
    numbers(v % 9) |> split(|x| x % 2 == 0) |> (evens, odds)
}

// 6: spawn in a graph that is a node
graph stage(from: chan<i64>, to: chan<i64>) {
    from |> spawn sq |> to
}

// 8: spawn alone is a name, here of a coroutine
coro spawn(from: chan<i64>, to: chan<i64>) {
    for v in from {
        let e: i64 = __chan_send_b(to, v + 1)
    }
}

graph main {
    let n: i64 = graph_num(0, 100)
    let stuck: i64 = graph_num(1, 0)
    evens = chan<i64>(8)
    odds = chan<i64>(8)
    numbers(n) |> spawn tell(3, stuck) |> reduce(plus, 0) |> map(|v| v + 1000000000000000) |> sink("stdout")
    numbers(n) |> spawn sq[4] |> reduce(plus, 0) |> map(|v| v + 2000000000000000) |> sink("stdout")
    jobs(n) |> spawn work |> reduce(plus, 0) |> map(|v| v + 3000000000000000) |> sink("stdout")
    numbers(n) |> map(|x| x % 5 + 1) |> spawn inner |> reduce(plus, 0) |> map(|v| v + 4000000000000000) |> sink("stdout")
    numbers(n) |> spawn pair |> (evens, odds)
    evens |> reduce(plus, 0) |> map(|v| v + 5000000000000000) |> sink("stdout")
    odds |> reduce(plus, 0) |> map(|v| v + 6000000000000000) |> sink("stdout")
    numbers(n) |> stage |> reduce(plus, 0) |> map(|v| v + 7000000000000000) |> sink("stdout")
    numbers(n) |> spawn |> reduce(plus, 0) |> map(|v| v + 8000000000000000) |> sink("stdout")
}
