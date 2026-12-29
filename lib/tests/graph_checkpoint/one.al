// one worker (graph_threads(1)), on which the scheduler runs the
// coroutines in turn: the checkpoints come at quiet moments all the same.
// Copies that keep the order of the values: the squares, in order
import "lib/graph.al"
coro slow(from: stream<i64>) (to: stream<i64>) {
    for x in from {
        let k: i64 = 0
        let a: i64 = 0
        while k < 8000 {
            mut a = a + k
            mut k = k + 1
        }
        yield x * x + (a & 0)
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:one.ck", 1)
    let w: i64 = graph_threads(1)
    source("file:in.bin") |> slow[4, ordered] |> sink("file:one.out")
}
