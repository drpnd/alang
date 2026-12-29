// spawn: a coroutine for every value, and the sum of what they send
import "lib/graph.al"
coro sq(out: chan<i64>, x: i64) {
    let k: i64 = 0
    let a: i64 = 0
    while k < 40000 {
        mut a = a + k
        mut k = k + 1
    }
    chan_send(out, x * x + (a & 0))
}
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }
graph main {
    let k: i64 = graph_checkpoint("file:spawn.ck", 1)
    source("file:in.bin") |> spawn sq[8] |> reduce(add, 0) |> sink("file:spawn.out")
}
