// TCP echo server: waits for one connection on 127.0.0.1:8080 and sends
// every byte it receives back, until the other side closes.
// The socket builtins are system calls (no C library).
//
// Try it: start the program, then in another terminal: nc 127.0.0.1 8080
//
// The exit status is 0 after an echoed connection, or the step that
// failed: 1 socket, 2 bind (is the port in use?), 3 listen, 4 accept.

// Bind the socket fd to 127.0.0.1 and the port.  The first two bytes of
// the address differ between systems: macOS and FreeBSD have the length
// (16) and the family in one byte each, Linux has the family in two
// bytes.  A program cannot ask which system it runs on, so this tries
// the first form and, when the system refuses it, the second.
fn bind_local(fd: i64, port: i64) (r: i64)
{
    let addr: i64 = 0
    let rest: i64 = 0
    mut addr = __malloc(16)
    __mem_store(addr + 8, 0)
    // bytes 2 and 3: the port, high byte first; bytes 4 to 7: 127.0.0.1
    mut rest = (((port >> 8) & 255) << 16) | ((port & 255) << 24) | (16777343 << 32)
    // 16, then 2 (AF_INET)
    __mem_store(addr, 528 | rest)
    mut r = __socket_bind(fd, addr, 16)
    if r < 0 {
        // 2 (AF_INET) in two bytes
        __mem_store(addr, 2 | rest)
        mut r = __socket_bind(fd, addr, 16)
    }
}

// Send what the connection cfd receives back to it until it closes.
fn echo(cfd: i64) (r: i64)
{
    let buf: i64 = 0
    let n: i64 = 0
    mut buf = __malloc(4096)
    mut n = 1
    while n > 0 {
        mut n = __socket_recv(cfd, buf, 4096, 0)
        if n > 0 {
            mut r = __socket_send(cfd, buf, n, 0)
        }
    }
    mut r = 0
}

fn main() (r: i64)
{
    let sfd: i64 = 0
    let cfd: i64 = 0
    // socket(AF_INET = 2, SOCK_STREAM = 1, 0)
    mut sfd = __socket_create(2, 1, 0)
    if sfd < 0 {
        mut r = 1
    } else {
        if bind_local(sfd, 8080) < 0 {
            mut r = 2
        } else {
            if __socket_listen(sfd, 5) < 0 {
                mut r = 3
            } else {
                mut cfd = __socket_accept(sfd)
                if cfd < 0 {
                    mut r = 4
                } else {
                    mut r = echo(cfd)
                    mut cfd = __socket_close(cfd)
                    mut r = 0
                }
            }
        }
        mut sfd = __socket_close(sfd)
    }
}
