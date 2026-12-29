// The graph of needs_check.py: nodes that need labels of their hosts
// (SYNTAX.md, "The hosts that a node needs"; DAEMON.md, "Hosts that
// fit").  fast needs a host with the label ssd, plus one with big.

coro rows(out: chan<i64>, n: i64) {
    for i in 0..n {
        chan_send(out, i)
    }
}

fn fast(x: i64) (r: i64) needs("ssd") {
    mut r = x + 1
}

fn plus(x: i64) (r: i64) needs("big") {
    mut r = x * 10
}

fn show(x: i64) {
    println(x)
}

graph main {
    rows(graph_num(0, 5)) |> @disk/fast |> @workers[]/plus |> show
}
