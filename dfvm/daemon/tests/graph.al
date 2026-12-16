// The graph that the tests of dfvmd run (graph_check.py, graph_test.js).
// Its arguments are
//
//   0  how many numbers to send
//   1  the size of the edges
//   2  copies of the node on left and on right, 3 copies of that on far
//   4  after how many numbers a copy on left finishes, 0: at the end
//   5  how a copy on far breaks when it gets its first number (broken
//      below); the copies on left and right are slow then
//   6  words that each message is longer than it must be

import "lib/graph.al"
import "lib/proc.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

// Gives each number and its square, as a message.
coro square(from: chan<i64>, to: chan<msg>, most: i64, how: i64, more: i64) {
    let n: i64 = 0
    for v in from {
        if n == 0 || how == 8 { let e: i64 = broken(how) }
        let m: msg = msg_new(16 + more * 8)
        let w: [i64] = msg_i64s(m)
        mut w[0] = v
        mut w[1] = v * v
        for i in 0..more { mut w[2 + i] = v + i }
        if __chan_send_b(to, m) != 1 { break }
        mut n = n + 1
        if n == most { break }
    }
}

fn broken(how: i64) (r: i64) {
    mut r = 0
    if how == 1 { __os_exit(3) }
    if how == 2 { __mem_store(8, 1) }
    if how == 3 { while 1 == 1 { mut r = proc_sleep(50) } }
    if how == 4 { mut r = graph_fail("this number is not wanted") }
    if how == 5 { __os_exit(0) }
    if how == 6 { for i in 0..100000 { println(i) } }
    if how == 8 { mut r = proc_sleep(1) }
}

fn others(how: i64) (r: i64) {
    mut r = 0
    if how != 0 { mut r = 8 }
}

coro check(from: chan<msg>, to: chan<i64>, more: i64) {
    for m in from {
        let w: [i64] = msg_i64s(m)
        let bad: i64 = 0
        if msg_len(m) != 16 + more * 8 { mut bad = 1 }
        for i in 0..more { if w[2 + i] != w[0] + i { mut bad = 1 } }
        if bad == 1 { let e: i64 = graph_fail("a message has changed") }
        let e: i64 = __chan_send_b(to, w[1])
        mut e = msg_free(m)
    }
}

coro total(from: chan<i64>) {
    let s: i64 = 0
    let n: i64 = 0
    for v in from {
        mut s = s + v
        mut n = n + 1
    }
    println(n)
    println(s)
}

graph squares {
    let size: i64 = graph_num(1, 4)
    let more: i64 = graph_num(6, 0)
    let how: i64 = graph_num(5, 0)
    let slow: i64 = others(how)
    work = chan<i64>(size)
    done = chan<msg>(size)
    sums = chan<i64>(size)
    numbers(graph_num(0, 100)) |> work
    work |> @left/square[graph_num(2, 2)](graph_num(4, 0), slow, more) |> done
    work |> @right/square[graph_num(2, 2)](0, slow, more) |> done
    work |> @far/square[graph_num(3, 1)](0, how, more) |> done
    done |> @sink/check(more) |> sums |> total
}
