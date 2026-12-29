// A graph over three hosts whose daemon keeps checkpoints
// (checkpoint_check.py): a source with state on the hub, copies of a
// coroutine that keeps nothing on left, a node with state on right, and a
// sink of a file on the hub.  The squares of 0 .. N-1 (argument 0) and
// their running sums go to sums.bin; argument 1 is how much each square
// works.
import "lib/graph.al"

struct Pos { next: i64 }

coro numbers(n: i64, st: *Pos) (out: stream<i64>) {
    while st.next < n {
        yield st.next
        mut st.next = st.next + 1
    }
}

fn work(n: i64) (r: i64) {
    let k: i64 = 0
    let a: i64 = 0
    while k < n {
        mut a = a + k
        mut k = k + 1
    }
    mut r = a & 0
}

coro square(from: stream<i64>, n: i64) (to: stream<i64>) {
    for v in from {
        yield v * v + work(n)
    }
}

struct Sum { t: i64 }

coro running(from: stream<i64>, st: *Sum) (to: stream<i64>) {
    for v in from {
        mut st.t = st.t + v
        yield st.t
    }
}

graph main {
    a = chan<i64>(16)
    b = chan<i64>(16)
    c = chan<i64>(16)
    numbers[state](graph_num(0, 2000)) |> a
    a |> @left/square[2](graph_num(1, 1000)) |> b
    b |> @right/running[state] |> c
    c |> sink("file:sums.bin")
}
