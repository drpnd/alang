// The graph of direct_check.py: three edges between the hosts src and
// dst, which go directly from one daemon to the other with "direct": true
// (DAEMON.md, "Edges between daemons"), two of them the two ways of round
// trips.  Its arguments are
//
//   0  how many messages src sends to dst
//   1  the bytes of each
//   2  round trips
//   3  how dst breaks at the message of that number + 1 (4: graph_fail,
//      1: exit 3), 0: it does not
//   4  milliseconds that dst waits after each message

import "lib/graph.al"
import "lib/proc.al"

coro numbers(out: chan<msg>, n: i64, size: i64) {
    for i in 0..n {
        let m: msg = msg_new(size)
        let w: [i64] = msg_i64s(m)
        mut w[0] = i
        mut w[w.len - 1] = i * 3
        if chan_send(out, m) != 1 { break }
    }
}

coro eat(from: chan<msg>, how: i64, ms: i64) {
    let n: i64 = 0
    let total: i64 = 0
    let bad: i64 = 0
    for m in from {
        let w: [i64] = msg_i64s(m)
        if w[w.len - 1] != w[0] * 3 { mut bad = bad + 1 }
        mut total = total + w[0]
        mut n = n + 1
        let e: i64 = msg_free(m)
        if how != 0 && n == 1 + graph_num(3, 0) / 16 {
            if how == 1 { __os_exit(3) }
            if how == 4 { mut e = graph_fail("this message is not wanted") }
        }
        if ms > 0 { mut e = proc_sleep(ms) }
    }
    println(str_cat(str_cat(str_cat("eat ", str_of_int(n)), str_cat(" ", str_of_int(total))), str_cat(" ", str_of_int(bad))))
}

coro ping(back: chan<i64>, out: chan<i64>, n: i64) {
    let t: i64 = 0
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
        if chan_recv(back) == i { mut t = t + 1 }
    }
    chan_close(out)
    println(str_cat("ping ", str_of_int(t)))
}

coro pong(from: chan<i64>, back: chan<i64>) {
    for x in from {
        if chan_send(back, x) != 1 { break }
    }
}

graph main {
    e = chan<msg>(64)
    out = chan<i64>(1)
    back = chan<i64>(1)
    @src/numbers(graph_num(0, 1000), graph_num(1, 64)) |> e
    e |> @dst/eat(graph_num(3, 0) % 16, graph_num(4, 0))
    back |> @src/ping(graph_num(2, 100)) |> out
    out |> @dst/pong |> back
}
