// a loop: the running sum comes back through delay
import "lib/graph.al"
coro add(from: stream<i64>, acc: stream<i64>) (sum: stream<i64>, back: stream<i64>) {
    for v in from {
        let k: i64 = 0
        let a: i64 = 0
        while k < 20000 {
            mut a = a + k
            mut k = k + 1
        }
        let s: i64 = v + chan_recv(acc) + (a & 0)
        yield sum <- s
        yield back <- s
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:loop.ck", 1)
    nums = chan<i64>(8)
    acc = chan<i64>(1)
    back = chan<i64>(1)
    sums = chan<i64>(8)
    source("file:in.bin") |> nums
    (from: nums, acc: acc) |> add |> (sum: sums, back: back)
    back |> delay(0) |> acc
    sums |> sink("file:loop.out")
}
