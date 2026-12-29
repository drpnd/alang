// NAME[N, ordered] on more workers than the machine has processors
// (lib/graph/order.al): the copies wait for room at the same moments, and
// the results still come in the order of the values, each once.  It
// prints N when the values 0 .. N-1 of graph_num(0, 100000) came through
// the 32 copies in their order, else -1 minus the place of the first one
// that did not.  (Two copies once took the same token of room: then more
// values were in work than the window of graph_reorder holds, and results
// came out of their place, or got lost.)
import "lib/graph.al"

coro numbers(n: i64) (out: stream<i64>) {
    for i in 0..n { yield i }
}

// some work for each value, so that the copies take turns with the room
coro slow(from: stream<i64>) (to: stream<i64>) {
    for x in from {
        let a: i64 = 0
        for k in 0..6000 { mut a = a + k }
        yield x + (a & 0)
    }
}

// For the value v and what came before, acc: acc + 1 while the values
// come as 0, 1, 2, ...; else -1 minus the place of the first one that did
// not
fn in_order(v: i64, acc: i64) (r: i64) {
    if acc < 0 {
        mut r = acc
    } else if v == acc {
        mut r = acc + 1
    } else {
        mut r = -1 - acc
    }
}

graph main {
    let w: i64 = graph_threads(64)
    numbers(graph_num(0, 100000)) |> slow[32, ordered] |> reduce(in_order, 0) |> sink("stdout")
}
