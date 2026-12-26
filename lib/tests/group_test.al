// A graph with nodes on groups of hosts, for the tests (group_check.py,
// move_check.py and graph_test.js of dfvm/daemon/tests).  Its arguments are
//
//   0  how many numbers to send
//   1  the size of the edges
//   2  copies of the node on workers, for each host
//   3  how many milliseconds a number takes there
//   4  words that each message is longer than it must be
//   5  what goes wrong there (the function broken); 11: nothing, but a
//      copy that finishes early prints the number of its host
//   6  with which number
//   7  after how many numbers a copy finishes, 0: at the end
//
// Each number v gives v % 4 messages, and v % 3 of them travel through
// the second group.  The last node checks that each one comes once.

import "lib/graph.al"
import "lib/proc.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn broken(how: i64) (r: i64) {
    mut r = 0
    if how == 1 { __os_exit(3) }
    if how == 2 { __mem_store(8, 1) }
    if how == 3 { while 1 == 1 { mut r = proc_sleep(50) } }
    if how == 4 { mut r = graph_fail("this number is not wanted") }
    if how == 5 { __os_exit(0) }
    if how == 6 { println("a line of a worker") }
    if how == 9 { println(graph_copy()) println(graph_place()) }
    if how == 10 {
        // this thread may go on for a moment
        mut r = proc_stop(proc_self())
        while 1 == 1 { mut r = proc_sleep(50) }
    }
}

fn pause(ms: i64) (r: i64) {
    mut r = 0
    if ms > 0 { mut r = proc_sleep(ms) }
}

// The messages of v, to a or b by turns, and v itself to count.
coro work(from: chan<i64>, a: chan<msg>, b: chan<msg>, count: chan<i64>, ms: i64, more: i64, how: i64, which: i64, most: i64) {
    let n: i64 = 0
    if how == 7 { let e: i64 = __chan_send_b(count, 0 - 1) }
    for v in from {
        if v == which { let e: i64 = broken(how) }
        let e: i64 = pause(ms)
        let k: i64 = v % 4
        for j in 0..k {
            let m: msg = msg_new(16 + more * 8)
            let w: [i64] = msg_i64s(m)
            mut w[0] = v
            mut w[1] = j
            for i in 0..more { mut w[2 + i] = v * 4 + j + i }
            if j < v % 3 { mut e = __chan_send_b(a, m) } else { mut e = __chan_send_b(b, m) }
        }
        mut e = __chan_send_b(count, v)
        mut n = n + 1
        if n == most {
            if how == 11 { println(graph_place()) }
            break
        }
    }
    if how == 8 { let e: i64 = __chan_send_b(count, 0 - 1) }
}

coro again(from: chan<msg>, to: chan<msg>, ms: i64) {
    for m in from {
        let e: i64 = pause(ms)
        mut e = __chan_send_b(to, m)
    }
}

// What came once, and how often something came that should not.
coro once(from: chan<msg>, to: chan<i64>, n: i64, more: i64) {
    let seen: i64 = __malloc(n * 4 + 8)
    let bad: i64 = 0
    let good: i64 = 0
    for m in from {
        let w: [i64] = msg_i64s(m)
        let at: i64 = w[0] * 4 + w[1]
        if msg_len(m) != 16 + more * 8 || at < 0 || at >= n * 4 {
            mut bad = bad + 1
        } else {
            if __byte_load(seen, at) != 0 { mut bad = bad + 1 } else { mut good = good + 1 }
            __byte_store(seen, at, 1)
            for i in 0..more { if w[2 + i] != at + i { mut bad = bad + 1 } }
        }
        let e: i64 = msg_free(m)
    }
    let e: i64 = __chan_send_b(to, good)
    mut e = __chan_send_b(to, bad)
}

coro total(results: chan<i64>, count: chan<i64>, n: i64) {
    let seen: i64 = __malloc(n + 8)
    let bad: i64 = 0
    let good: i64 = 0
    for v in count {
        if v < 0 || v >= n {
            mut bad = bad + 1
        } else {
            if __byte_load(seen, v) != 0 { mut bad = bad + 1 } else { mut good = good + 1 }
            __byte_store(seen, v, 1)
        }
    }
    println(good)
    for v in results { println(v) }
    println(bad)
}

graph moving {
    let n: i64 = graph_num(0, 100)
    let size: i64 = graph_num(1, 4)
    let ms: i64 = graph_num(3, 0)
    let more: i64 = graph_num(4, 0)
    jobs = chan<i64>(size)
    some = chan<msg>(size)
    done = chan<msg>(size)
    count = chan<i64>(size)
    sums = chan<i64>(size)
    numbers(n) |> jobs
    jobs |> @workers[]/work[graph_num(2, 2)](ms, more, graph_num(5, 0), graph_num(6, 0), graph_num(7, 0)) |> (some, done, count)
    some |> @more[]/again(ms) |> done
    done |> once(n, more) |> sums
    (sums, count) |> total(n)
}
