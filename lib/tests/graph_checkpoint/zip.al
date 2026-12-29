// zip of a slow edge and a source with state that is faster
import "lib/graph.al"
struct Pos { next: i64 }
coro numbers(st: *Pos) (out: stream<i64>) {
    while st.next < 100000 {
        yield st.next
        mut st.next = st.next + 1
    }
}
fn slow(x: i64) (r: i64) {
    let k: i64 = 0
    let a: i64 = 0
    while k < 80000 {
        mut a = a + k
        mut k = k + 1
    }
    mut r = x * x + (a & 0)
}
fn mul(a: i64, b: i64) (r: i64) { mut r = a * b }
graph main {
    let k: i64 = graph_checkpoint("file:zip.ck", 1)
    a = chan<i64>(16)
    b = chan<i64>(16)
    source("file:in.bin") |> slow |> a
    numbers[state] |> b
    (a, b) |> zip(mul) |> sink("file:zip.out")
}
