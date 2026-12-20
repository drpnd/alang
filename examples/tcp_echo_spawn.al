// A TCP echo server as a graph: one coroutine for every connection.
//
// connections yields the socket of every connection that comes to port
// 8090 of this machine, and spawn echo starts a new echo for each, which
// sends back what comes until the other side closes.  The scheduler of the
// graph waits for all sockets at once, so one thread serves them all.
//
// Try it: start the program, then in other terminals: nc 127.0.0.1 8090
import "lib/net.al"

coro connections(port: i64) (r: stream<i64>) {
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), port, 128)
    if sfd < 0 { let e: i64 = graph_fail("cannot listen on the port") }
    loop {
        let e: i64 = io_wait_read(sfd)
        let fd: i64 = net_accept(sfd)
        while fd >= 0 {
            yield fd
            mut fd = net_accept(sfd)
        }
    }
}

coro echo(fd: i64) {
    let buf: i64 = __malloc(4096)
    let go: i64 = 1
    while go == 1 {
        let e: i64 = io_wait_read(fd)
        let n: i64 = net_recv(fd, buf, 4096)
        if n > 0 {
            let k: i64 = net_send(fd, buf, n)
        }
        if n == 0 || (n < 0 && net_again(n) == 0) {
            mut go = 0
        }
    }
    let f: i64 = net_close(fd)
    mut f = __release(buf, 4096)
}

graph main {
    connections(graph_num(0, 8090)) |> spawn echo
}
