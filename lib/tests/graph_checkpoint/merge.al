// split, copies of a map, merge and reduce: the sum of the squares
import "lib/graph.al"
fn slow(x: i64) (r: i64) {
    let k: i64 = 0
    let a: i64 = 0
    while k < 200000 {
        mut a = a + k
        mut k = k + 1
    }
    mut r = x * x + (a & 0)
}
fn even(x: i64) (r: i64) {
    mut r = 0
    if x % 2 == 0 { mut r = 1 }
}
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }
graph main {
    let k: i64 = graph_checkpoint("file:merge.ck", 1)
    evens = chan<i64>(16)
    odds = chan<i64>(16)
    a = chan<i64>(16)
    b = chan<i64>(16)
    source("file:in.bin") |> split(even) |> (evens, odds)
    evens |> slow |> a
    odds |> map[3](slow) |> b
    (a, b) |> merge |> reduce(add, 0) |> sink("file:merge.out")
}
