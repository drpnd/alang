// ticks, and a node with state that takes 300 of them
import "lib/graph.al"
struct Taken { n: i64 }
coro take(from: stream<i64>, st: *Taken) (to: stream<i64>) {
    for v in from {
        if st.n < 300 {
            mut st.n = st.n + 1
            yield v
        } else {
            break
        }
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:ticks.ck", 1)
    ticks(8) |> take[state] |> sink("file:ticks.out")
}
