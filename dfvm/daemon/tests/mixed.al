// The graph of mixed.sh: one graph over a machine with macOS and one with
// Linux (DAEMON.md, "Hosts that fit").  on_linux needs Linux, on_mac
// macOS, on_x86 a processor x86-64; each says once where it runs, with
// what the named system calls and lib/proc.al give there.

import "lib/proc.al"
import "lib/host.al"

coro rows(out: chan<i64>, n: i64) {
    for i in 0..n {
        chan_send(out, i)
    }
}

// The system and the processor of this host, whether it knows its user,
// and the limit of its descriptors (getrlimit, whose number and resource
// differ from system to system).  No file and no folder: those stay on
// the machine that starts the graph.
fn where() {
    let sys = host_system()
    let cpu = host_processor()
    let user = __os_getuid() >= 0
    let files = proc_fd_top() >= 1024
    println(format("{sys} {cpu} user {user} files {files}"))
}

fn on_linux(x: i64) (r: i64) needs(linux) {
    if x == 0 { where() }
    mut r = x * 2
}

fn on_mac(x: i64) (r: i64) needs(macos) {
    if x == 0 { where() }
    mut r = x + 1
}

fn on_x86(x: i64) (r: i64) needs(x86_64) {
    mut r = x * 3
}

fn show(x: i64) {
    println(x)
}

graph main {
    rows(graph_num(0, 10)) |> @lin/on_linux |> @mac/on_mac |> @both[]/on_x86 |> show
}
