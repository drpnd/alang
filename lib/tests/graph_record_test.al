// Record and replay of the sources of a graph, and the last values of its
// edges in the live view (graph_record_check.py runs it):
//
//   graph_record_test [--graph-record=FILE | --graph-replay=FILE] file:PATH N
//
// It prints values that depend on the clock and on the lines of PATH.

import "lib/str.al"
import "lib/time.al"

struct P { x: i64, y: i64 }

// N values from the time at which it starts, slowly
coro stamps(n: i64) (r: stream<i64>) {
    let k: i64 = time_clock_ns() % 1000000
    for i in 0..n { yield k + i }
}
fn point(v: i64) (r: P) { mut r = P { x: v, y: v % 7 } }
fn total(p: P, s: i64) (r: i64) { mut r = s + p.x * 3 + p.y }
fn length(s: string) (n: i64) {
    mut n = str_len(s) * 1000 + str_at(s, 0)
    str_free(s)
}

graph main {
    let path: string = graph_arg(0)
    let n: i64 = graph_num(1, 10)
    ps = chan<P>(4)
    stamps(n) |> point |> ps
    ps |> reduce(total, 0) |> sink("stdout")
    source(path) |> length |> sink("stdout")
    stamps(n) |> map(|v| v * 2) |> sink("stdout")
}
