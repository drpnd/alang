// Checkpoints of a whole graph (graph_checkpoint_check.py): a source with
// state, copies of a coroutine that keeps nothing from one value to the
// next, and a node with state.  It runs in the folder of its files: the
// squares of 0 .. N-1 (argument 0, 20000) and their running sums go to
// sums.bin, and the checkpoints to main.ck every second.
import "lib/graph.al"

struct Pos { next: i64 }

// the numbers from st.next on, below n: the state says what comes next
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

// keeps nothing from one value to the next
coro square(from: stream<i64>) (to: stream<i64>) {
    for v in from {
        yield v * v + work(2500000)
    }
}

struct Sum { total: i64, count: i64 }

coro running(from: stream<i64>, st: *Sum) (to: stream<i64>) {
    for v in from {
        mut st.total = st.total + v
        mut st.count = st.count + 1
        yield st.total
    }
}

graph main {
    let k: i64 = graph_checkpoint("file:main.ck", 1)
    numbers[state](graph_num(0, 20000)) |> square[4] |> running[state] |> sink("file:sums.bin")
}
