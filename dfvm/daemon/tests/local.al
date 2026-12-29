// The graph of needs_check.py for what stays on the machine that starts
// the graph (SYNTAX.md, "The hosts that a node needs"; DAEMON.md, "Hosts
// that fit"): load opens a file, so it runs on the hub's daemon only;
// mark says whether its host is that machine.

import "lib/os.al"
import "lib/host.al"

coro rows(out: chan<i64>, n: i64) {
    for i in 0..n {
        chan_send(out, i)
    }
}

fn load(x: i64) (r: i64) {
    let fd: i64 = os_open("/etc/hosts")
    mut r = -1
    if fd >= 0 {
        mut r = x
        os_close(fd)
    }
}

fn mark(x: i64) (r: i64) {
    mut r = x * 10
    if host_has("here") { mut r = r + 1 }
}

fn show(x: i64) {
    println(x)
}

graph main {
    rows(graph_num(0, 3)) |> @disk/load |> @calc/mark |> show
}
