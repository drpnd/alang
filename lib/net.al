// lib/net.al: TCP sockets for coroutines, on macOS, Linux and FreeBSD.
//
// The sockets do not block: a call that would wait gives a negative
// number for which net_again(k) is 1, and the coroutine waits with
// __io_wait(fd, 1) (data to read, or a connection to accept) or
// __io_wait(fd, 4) (room to write) and tries again.  Waits stand in the
// body of a coroutine: a function that waits would hold up the thread
// (see "Waiting for descriptors" in SYNTAX.md).
//
//   coro serve(sfd: i64) (r: stream<i32>) {
//       while 1 == 1 {
//           let e: i64 = __io_wait(sfd, 1)
//           let fd: i64 = net_accept(sfd)
//           ...
//       }
//   }
//
// Writing to a socket whose other end has gone gives an error, never the
// signal SIGPIPE (MSG_NOSIGNAL on Linux and FreeBSD, SO_NOSIGPIPE on
// macOS).
//
// Import it as import "lib/net.al".

let g_net_step: i64 = 0     // what net_listen did last: 1 socket, 2 bind, 3 listen

// 1 when the result k of a call means "try again after a wait": EAGAIN
// (35 on macOS and FreeBSD, 11 on Linux) or EINTR (4).
fn net_again(k: i64) (r: i64) {
    mut r = 0
    if k == 0 - 4 {
        mut r = 1
    }
    if __target_os() == 1 {
        if k == 0 - 11 {
            mut r = 1
        }
    } else {
        if k == 0 - 35 {
            mut r = 1
        }
    }
}

// The four bytes of the IPv4 address in the string s ("127.0.0.1") as
// they lie in memory, the first byte lowest; -1 when s is none.
fn net_ipv4(s: i64) (r: i64) {
    let i: i64 = 0
    let part: i64 = 0
    let v: i64 = 0
    let digits: i64 = 0
    let parts: i64 = 0
    let ok: i64 = 1
    let go: i64 = 1
    while go == 1 {
        let c: i64 = __byte_load(s, i)
        if c >= '0' && c <= '9' {
            mut v = v * 10 + c - '0'
            mut digits = digits + 1
            if v > 255 || digits > 3 {
                mut ok = 0
            }
        } else {
            if (c == '.' || c == 0) && digits > 0 && parts < 4 {
                mut part = part | (v << (parts * 8))
                mut parts = parts + 1
                mut v = 0
                mut digits = 0
            } else {
                mut ok = 0
            }
        }
        if c == 0 || ok == 0 {
            mut go = 0
        }
        mut i = i + 1
    }
    mut r = part
    if ok == 0 || parts != 4 {
        mut r = 0 - 1
    }
}

// The 16 bytes of a socket address for the IPv4 address ip (net_ipv4)
// and the port, at a.  The first two bytes differ between the systems
// (__socket_inet).
fn net_sockaddr(a: i64, ip: i64, port: i64) (r: i64) {
    __mem_store(a + 8, 0)
    __mem_store(a, __socket_inet() | (((port >> 8) & 255) << 16) | ((port & 255) << 24) | ((ip & 4294967295) << 32))
    mut r = a
}

// setsockopt with a 4-byte value v.
fn net_opt(fd: i64, level: i64, name: i64, v: i64) (r: i64) {
    let a: i64 = __alloca(16)
    __mem_store(a, v)
    mut r = __socket_setsockopt(fd, level, name, a, 4)
}

// SOL_SOCKET: 1 on Linux, 0xffff on macOS and FreeBSD.
fn net_sol() (r: i64) {
    mut r = 65535
    if __target_os() == 1 {
        mut r = 1
    }
}

// A socket that listens on the IPv4 address ip and the port, with room
// for backlog connections that wait to be accepted; it does not block.
// The socket, or a negative error number (g_net_step says which step
// failed: 1 socket, 2 bind, 3 listen).
fn net_listen(ip: i64, port: i64, backlog: i64) (r: i64) {
    let fd: i64 = 0
    let a: i64 = __alloca(16)
    let k: i64 = 0
    mut g_net_step = 1
    // socket(AF_INET 2, SOCK_STREAM 1, 0)
    mut fd = __socket_create(2, 1, 0)
    mut r = fd
    if fd >= 0 {
        // SO_REUSEADDR: 2 on Linux, 4 on macOS and FreeBSD
        if __target_os() == 1 {
            mut k = net_opt(fd, 1, 2, 1)
        } else {
            mut k = net_opt(fd, 65535, 4, 1)
        }
        mut g_net_step = 2
        mut k = __socket_bind(fd, net_sockaddr(a, ip, port), 16)
        if k >= 0 {
            mut g_net_step = 3
            mut k = __socket_listen(fd, backlog)
        }
        if k < 0 {
            mut r = __os_close(fd)
            mut r = k
        } else {
            mut k = __fcntl_set_nonblock(fd)
            mut g_net_step = 0
            mut r = fd
        }
    }
}

// Accept a connection of the listening socket sfd: the new socket, which
// does not block, sends small writes at once (TCP_NODELAY) and gives an
// error in place of SIGPIPE; or a negative number (net_again: none is
// waiting).
fn net_accept(sfd: i64) (r: i64) {
    let k: i64 = 0
    mut r = __socket_accept(sfd)
    if r >= 0 {
        mut k = __fcntl_set_nonblock(r)
        // IPPROTO_TCP 6, TCP_NODELAY 1
        mut k = net_opt(r, 6, 1, 1)
        if __target_os() == 0 {
            // SO_NOSIGPIPE
            mut k = net_opt(r, 65535, 4130, 1)
        }
    }
}

// Read up to n bytes into address p: the bytes, 0 when the other end
// closed, or a negative error number (net_again: nothing yet).
fn net_recv(fd: i64, p: i64, n: i64) (r: i64) {
    mut r = __socket_recv(fd, p, n, 0)
}

// Send up to n bytes from address p: the bytes sent, or a negative error
// number (net_again: no room yet).
fn net_send(fd: i64, p: i64, n: i64) (r: i64) {
    let flags: i64 = 0
    // MSG_NOSIGNAL
    if __target_os() == 1 {
        mut flags = 16384
    }
    if __target_os() == 2 {
        mut flags = 131072
    }
    mut r = __socket_send(fd, p, n, flags)
}

fn net_close(fd: i64) (r: i64) {
    mut r = __os_close(fd)
}

// 1 when the other end of the connection fd has closed it or it broke:
// poll without waiting, and a peek at one byte when there is something to
// read (0 bytes: closed).  Data that waits stays where it is.
fn net_gone(fd: i64) (r: i64) {
    let p: i64 = __alloca(16)
    let k: i64 = 0
    mut r = 0
    // POLLIN 1
    __mem_store(p, (fd & 4294967295) | (1 << 32))
    mut k = __poll(p, 1, 0)
    if k > 0 {
        let ev: i64 = (__mem_load(p) >> 48) & 65535
        // POLLERR 8, POLLHUP 16, POLLNVAL 32
        if (ev & 56) != 0 {
            mut r = 1
        } else {
            // MSG_PEEK 2
            mut k = __socket_recv(fd, p + 8, 1, 2)
            if k == 0 {
                mut r = 1
            }
            if k < 0 && net_again(k) == 0 {
                mut r = 1
            }
        }
    }
}

// The time of day: whole seconds since 1970-01-01 UTC.  gettimeofday
// (116) on macOS, clock_gettime(CLOCK_REALTIME) elsewhere (Linux 228 on
// x86-64, 113 on aarch64; FreeBSD 232).
fn net_time() (r: i64) {
    let p: i64 = __alloca(16)
    let k: i64 = 0
    __mem_store(p, 0)
    if __target_os() == 0 {
        mut k = __syscall(116, p, 0, 0)
    } else {
        if __target_os() == 2 {
            mut k = __syscall(232, 0, p, 0)
        } else {
            if __target_cpu() == 1 {
                mut k = __syscall(228, 0, p, 0)
            } else {
                mut k = __syscall(113, 0, p, 0)
            }
        }
    }
    mut r = __mem_load(p)
}
