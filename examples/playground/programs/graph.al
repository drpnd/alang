// A dataflow graph: nodes (coroutines) and the edges between them.  Two
// copies of square share the numbers.  Here all nodes run on one host; a
// daemon runs the nodes behind @NAME on other daemons and pages, too
// (dfvm/daemon/DAEMON.md, "Graphs").

import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}

coro square(from: chan<i64>, to: chan<i64>) {
    for v in from {
        if __chan_send_b(to, v * v) != 1 { break }
    }
}

coro sum(from: chan<i64>) {
    let total: i64 = 0
    for v in from {
        mut total = total + v
        __print_str("square ")
        __print_str(__str_fmt_int(v))
        __print_str(", sum ")
        println(total)
    }
}

graph main {
    work = chan<i64>(4)
    squares = chan<i64>(4)
    numbers(graph_num(0, 10)) |> work
    work |> @left/square[2] |> squares |> sum
}
