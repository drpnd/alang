// copies by a key, with state: each copy counts its values
import "lib/graph.al"
struct Count { n: i64 }
fn key_of(x: i64) (r: i64) { mut r = x % 7 }
coro count(from: stream<i64>, st: *Count) (to: stream<i64>) {
    for x in from {
        let k: i64 = 0
        let a: i64 = 0
        while k < 40000 {
            mut a = a + k
            mut k = k + 1
        }
        mut st.n = st.n + 1
        yield (x % 7) * 1000000000 + st.n + (a & 0)
    }
}
graph main {
    let k: i64 = graph_checkpoint("file:bykey.ck", 1)
    source("file:in.bin") |> count[4, by key_of, state] |> sink("file:bykey.out")
}
