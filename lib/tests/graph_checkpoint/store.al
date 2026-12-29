// a source of the store: the squares of the values of a blob
import "lib/graph.al"
fn slow(x: i64) (r: i64) {
    let k: i64 = 0
    let a: i64 = 0
    while k < 250000 {
        mut a = a + k
        mut k = k + 1
    }
    mut r = x * x + (a & 0)
}
graph main {
    let k: i64 = graph_checkpoint("file:store.ck", 1)
    source("store:cktest") |> slow |> sink("file:store.out")
}
