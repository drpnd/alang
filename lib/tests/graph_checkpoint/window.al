// window(N), a function of slices and scan: the running sums of the sums
// of ten squares of the numbers of in.bin
import "lib/graph.al"
fn slow(x: i64) (r: i64) {
    let k: i64 = 0
    let a: i64 = 0
    while k < 80000 {
        mut a = a + k
        mut k = k + 1
    }
    mut r = x * x + (a & 0)
}
fn total(xs: [i64]) (r: i64) {
    mut r = 0
    for x in xs { mut r = r + x }
    free(xs)
}
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }
graph main {
    let k: i64 = graph_checkpoint("file:window.ck", 1)
    source("file:in.bin") |> slow |> window(10) |> total |> scan(add, 0) |> sink("file:window.out")
}
