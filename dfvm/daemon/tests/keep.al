// A graph for the tests of graphs with a standby (standby_check.py,
// graph_test.js): nodes outside groups on three hosts, which start again
// when their host is lost, and a group between them.  Its arguments are
//
//   0  how many numbers to send
//   1  the size of the edges
//   2  how many milliseconds a number takes on near and on the workers
//   3  words that each message is longer than it must be
//   4  what goes wrong on near (the function broken)
//   5  with which number
//   6  copies of the node mix on near
//   7  after how many numbers the node on far finishes, 0: at the end
//
// "here" prints what comes from far, each number on a line, and then how
// many numbers came from near once, their sum, and how often one came that
// should not.  near prints a line for every eighth number v, with -1 - v:
// when both are one process, the lines of near are the ones below 0.

import "lib/graph.al"
import "lib/proc.al"

coro numbers(out: chan<i64>, side: chan<i64>, n: i64) {
    for i in 0..n {
        let a: i64 = __chan_send_b(out, i)
        let b: i64 = __chan_send_b(side, i * 3)
        if a != 1 && b != 1 { break }
    }
}

// What goes wrong: a number to add to the value.
fn broken(how: i64) (r: i64) {
    mut r = 0
    if how == 1 { __os_exit(3) }
    if how == 2 { __mem_store(8, 1) }
    if how == 3 { while 1 == 1 { mut r = proc_sleep(50) } }
    if how == 4 { mut r = graph_fail("this number is not wanted") }
    // another process is not the same
    if how == 5 { mut r = proc_self() }
    if how == 6 { println(0 - proc_self()) }
    if how == 7 { for i in 0..20000 { println(0 - 1 - i) } }
}

fn pause(ms: i64) (r: i64) {
    mut r = 0
    if ms > 0 { mut r = proc_sleep(ms) }
}

coro change(from: chan<i64>, to: chan<i64>, ms: i64, how: i64, which: i64) {
    for v in from {
        let e: i64 = pause(ms)
        let more: i64 = 0
        if v == which { mut more = broken(how) }
        if v % 8 == 0 { println(0 - 1 - v) }
        if __chan_send_b(to, v + more) != 1 { break }
    }
}

coro square(from: chan<i64>, to: chan<msg>, ms: i64, more: i64) {
    for v in from {
        let e: i64 = pause(ms)
        // some messages end in the middle of a word
        let m: msg = msg_new(16 + more * 8 + (v & 7))
        let w: [i64] = msg_i64s(m)
        mut w[0] = v
        mut w[1] = v * v
        for i in 0..more { mut w[2 + i] = v + i }
        if __chan_send_b(to, m) != 1 { break }
    }
}

coro mix(from: chan<msg>, to: chan<i64>, more: i64) {
    for m in from {
        let w: [i64] = msg_i64s(m)
        let bad: i64 = 0
        if msg_len(m) != 16 + more * 8 + (w[0] & 7) { mut bad = 1 }
        for i in 0..more { if w[2 + i] != w[0] + i { mut bad = 1 } }
        if bad == 1 { let e: i64 = graph_fail("a message has changed") }
        let e: i64 = __chan_send_b(to, w[1])
        mut e = msg_free(m)
    }
}

coro some(from: chan<i64>, to: chan<i64>, most: i64) {
    let n: i64 = 0
    for v in from {
        if __chan_send_b(to, v) != 1 { break }
        mut n = n + 1
        if n == most { break }
    }
}

coro show(side: chan<i64>, end: chan<i64>) {
    for v in side { println(v) }
    let e: i64 = __chan_send_b(end, 1)
}

coro total(squares: chan<i64>, end: chan<i64>, n: i64) {
    let seen: i64 = __malloc(n + 8)
    let good: i64 = 0
    let bad: i64 = 0
    let sum: i64 = 0
    for q in squares {
        // its root
        let a: i64 = 0
        let b: i64 = n
        while b - a > 1 {
            let c: i64 = (a + b) / 2
            if c * c <= q { mut a = c } else { mut b = c }
        }
        if a * a != q || a >= n || __byte_load(seen, a) != 0 {
            mut bad = bad + 1
        } else {
            __byte_store(seen, a, 1)
            mut good = good + 1
        }
        mut sum = sum + q
    }
    for v in end { println(good) }
    println(sum)
    println(bad)
}

graph keep {
    let n: i64 = graph_num(0, 100)
    let size: i64 = graph_num(1, 4)
    let ms: i64 = graph_num(2, 0)
    let more: i64 = graph_num(3, 0)
    a = chan<i64>(size)
    b = chan<i64>(size)
    c = chan<msg>(size)
    d = chan<i64>(size)
    side = chan<i64>(size)
    back = chan<i64>(size)
    end = chan<i64>(1)
    numbers(n) |> (a, side)
    a |> @near/change(ms, graph_num(4, 0), graph_num(5, 0)) |> b
    b |> @workers[]/square[2](ms, more) |> c
    c |> @near/mix[graph_num(6, 1)](more) |> d
    side |> @far/some(graph_num(7, 0)) |> back
    back |> show |> end
    (d, end) |> total(n)
}
