// A graph whose parameters are all values is a function too: main calls
// it, and the call runs the graph until it ends.  Here it runs twice: the
// sum of the squares of 1 to n, for n = 10 and n = 100.

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn add(v: i64, s: i64) (r: i64) { mut r = v + s }

// what the graph gives goes to the word at
coro keep(from: chan<i64>, at: i64) {
    for v in from { __mem_store(at, v) }
}

graph total(n: i64, at: i64) {
    numbers(n) |> map(|x| x * x) |> reduce(add, 0) |> keep(at)
}

fn main() (r: i64) {
    let at: i64 = __malloc(8)
    let e: i64 = total(10, at)
    println(__mem_load(at))
    mut e = total(100, at)
    println(__mem_load(at))
    mut r = 0
}
