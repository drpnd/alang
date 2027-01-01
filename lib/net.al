// lib/net.al: TCP sockets for coroutines, on macOS, Linux and FreeBSD.
//
// The sockets do not block: a call that would wait gives a negative
// number for which net_again(k) is 1, and the coroutine waits with
// io_wait_read(fd) (data to read, or a connection to accept) or
// io_wait_write(fd) (room to write) and tries again.  Waits stand in the
// body of a coroutine: a function that waits would hold up the thread
// (see "Waiting for descriptors" in SYNTAX.md).
//
//   coro serve(sfd: i64) (r: stream<i32>) {
//       while 1 == 1 {
//           let e: i64 = io_wait_read(sfd)
//           let fd: i64 = net_accept(sfd)
//           ...
//       }
//   }
//
// Writing to a socket whose other end has gone gives an error, never the
// signal SIGPIPE (MSG_NOSIGNAL on Linux and FreeBSD, SO_NOSIGPIPE on
// macOS).
//
// Addresses are IPv4 and IPv6, as 16 bytes in network order (NetIp): an IPv4
// address is an IPv4-mapped one (::ffff:192.0.2.1), so that one test
// serves both.  net_ip_parse reads the text of one, net_ip_text writes
// it, net_listen_at listens on one and net_peer gives the address of the
// other end of a connection.  Networks ("10.0.0.0/8", "fd00::/8", "all")
// and access lists of them (net_acl_*) decide which clients may come in.
//
// Import it as import "lib/net.al".

// An address: 16 bytes in network order.
import "lib/target.al"

struct NetIp { a: i64, b: i64 }

let g_net_step: i64 = 0     // what net_listen did last: 1 socket, 2 bind, 3 listen

// 1 when the result k of a call means "try again after a wait": EAGAIN
// (35 on macOS and FreeBSD, 11 on Linux) or EINTR (4).
fn net_again(k: i64) (r: i64) {
    mut r = 0
    if k == -4 {
        mut r = 1
    }
    if __target_os() == TARGET_LINUX {
        if k == -11 {
            mut r = 1
        }
    } else if k == -35 {
        mut r = 1
    }
}

// The four bytes of the IPv4 address in the string s ("127.0.0.1") as
// they lie in memory, the first byte lowest; -1 when s is none.
fn net_ipv4(s: string) (r: i64) {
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
        } else if (c == '.' || c == 0) && digits > 0 && parts < 4 {
            mut part = part | (v << (parts * 8))
            mut parts = parts + 1
            mut v = 0
            mut digits = 0
        } else {
            mut ok = 0
        }
        if c == 0 || ok == 0 {
            mut go = 0
        }
        mut i = i + 1
    }
    mut r = part
    if ok == 0 || parts != 4 {
        mut r = -1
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
    if __target_os() == TARGET_LINUX {
        mut r = 1
    }
}

// The socket fd listens on the socket address sa of n bytes, with room
// for backlog connections that wait to be accepted, and does not block:
// fd, or a negative error number (the socket is closed then).
fn net_listen_fd(fd: i64, sa: i64, n: i64, backlog: i64) (r: i64) {
    let k: i64 = 0
    // SO_REUSEADDR: 2 on Linux, 4 on macOS and FreeBSD
    if __target_os() == TARGET_LINUX {
        mut k = net_opt(fd, 1, 2, 1)
    } else {
        mut k = net_opt(fd, 65535, 4, 1)
    }
    mut g_net_step = 2
    mut k = __socket_bind(fd, sa, n)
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

// A socket that listens on the IPv4 address ip and the port, with room
// for backlog connections that wait to be accepted; it does not block.
// The socket, or a negative error number (g_net_step says which step
// failed: 1 socket, 2 bind, 3 listen).
fn net_listen(ip: i64, port: i64, backlog: i64) (r: i64) {
    let a: i64 = __alloca(16)
    mut g_net_step = 1
    // socket(AF_INET 2, SOCK_STREAM 1, 0)
    mut r = __socket_create(2, 1, 0)
    if r >= 0 {
        mut r = net_listen_fd(r, net_sockaddr(a, ip, port), 16, backlog)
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
        if __target_os() == TARGET_MACOS {
            // SO_NOSIGPIPE
            mut k = net_opt(r, 65535, 4130, 1)
        }
    }
}

// Connect to the port of the address a (16 bytes, net_ip_parse): the
// socket, which does not block, sends small writes at once and gives an
// error in place of SIGPIPE; or a negative error number.  The connection
// is not there yet: wait with io_wait_write(fd), and net_connected says
// how it went.
fn net_connect(a: *NetIp, port: i64) (r: i64) {
    let sa: i64 = __alloca(32)
    let p: [u8] = view([u8], a, 16)
    let n: i64 = 28
    let k: i64 = 0
    if net_ip_is4(a) == 1 {
        mut n = 16
        mut r = __socket_create(2, 1, 0)
        mut k = net_sockaddr(sa, p[12] | (p[13] << 8) | (p[14] << 16) | (p[15] << 24), port)
    } else {
        mut r = __socket_create(net_af6(), 1, 0)
        mut k = net_sockaddr6(sa, a, port)
    }
    if r >= 0 {
        mut k = __fcntl_set_nonblock(r)
        mut k = net_opt(r, 6, 1, 1)
        if __target_os() == TARGET_MACOS {
            mut k = net_opt(r, 65535, 4130, 1)
        }
        mut k = __socket_connect(r, sa, n)
        // EINPROGRESS: 36 on macOS and FreeBSD, 115 on Linux
        if k < 0 && k != -36 && k != -115 && net_again(k) == 0 {
            mut r = __os_close(r)
            mut r = k
        }
    }
}

// The socket fd of net_connect can be written to: 0 when it is connected,
// or the error number, negative.
fn net_connected(fd: i64) (r: i64) {
    let a: i64 = __alloca(16)
    __mem_store(a, 0)
    __mem_store(a + 8, 4)
    // SO_ERROR: 4 on Linux, 0x1007 on macOS and FreeBSD
    if __target_os() == TARGET_LINUX {
        mut r = __socket_getsockopt(fd, 1, 4, a, a + 8)
    } else {
        mut r = __socket_getsockopt(fd, 65535, 4103, a, a + 8)
    }
    if r >= 0 {
        mut r = 0 - (__mem_load(a) & 4294967295)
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
    if __target_os() == TARGET_LINUX {
        mut flags = 16384
    }
    if __target_os() == TARGET_FREEBSD {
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

// Wait up to ms milliseconds (poll) until fd can be read (events 1) or
// written (4, or 5 for either): true when it can.  This holds the thread,
// for a program without coroutines; a coroutine waits with
// io_wait_read(fd) and io_wait_write(fd) instead.
fn net_wait(fd: i64, events: i64, ms: i64) (r: bool) {
    let p: i64 = __alloca(16)
    __mem_store(p, (fd & 4294967295) | (events << 32))
    mut r = __poll(p, 1, ms) > 0
}

// Wait up to ms milliseconds (poll) until one of the sockets fds can be
// read (events 1) or written (4, or 5 for either): the place in fds of
// the first of them that can, or -1 when the time ran out.  A socket that
// has ended or failed counts as one that can (reading it says so), and a
// place of -1 in fds is passed over, as poll does.  The first that can
// wins, so a socket that always can keeps those behind it waiting until
// it is served.  This holds the thread, as net_wait does.
fn net_wait_any(fds: [i64], events: i64, ms: i64) (r: i64) {
    mut r = -1
    let n: i64 = fds.len
    let p: i64 = __malloc(n * 8 + 8)
    for i in 0..n {
        __mem_store(p + i * 8, (fds[i] & 4294967295) | (events << 32))
    }
    if __poll(p, n, ms) > 0 {
        let i: i64 = 0
        while r < 0 && i < n {
            // revents: the two bytes at +6 of the pollfd
            if (__mem_load(p + i * 8) >> 48) & 65535 != 0 { mut r = i }
            mut i = i + 1
        }
    }
    __release(p, n * 8 + 8)
}

// The time of day: whole seconds since 1970-01-01 UTC.
fn net_time() (r: i64) {
    mut r = __time_ns() / 1000000000
}

// === IPv4 and IPv6 addresses ===

// The byte at i of s, or -1 outside of s, so that a test of a byte needs
// no test of i beside it.
fn net_at(s: [u8], i: i64) (r: i64) {
    mut r = -1
    if i >= 0 && i < s.len {
        mut r = s[i]
    }
}

// The value of a hex digit, -1 for another byte.
fn net_hex(c: i64) (r: i64) {
    mut r = -1
    if c >= '0' && c <= '9' {
        mut r = c - '0'
    }
    if c >= 'a' && c <= 'f' {
        mut r = c - 'a' + 10
    }
    if c >= 'A' && c <= 'F' {
        mut r = c - 'A' + 10
    }
}

// The family number of IPv6 sockets: 30 on macOS, 10 on Linux, 28 on
// FreeBSD (IPv4 is 2 on all three).
fn net_af6() (r: i64) {
    mut r = 30
    if __target_os() == TARGET_LINUX {
        mut r = 10
    }
    if __target_os() == TARGET_FREEBSD {
        mut r = 28
    }
}

// 1 when the 16 bytes at a are an IPv4 address (::ffff:a.b.c.d).
fn net_ip_is4(a: *NetIp) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    let i: i64 = 0
    mut r = 1
    while i < 10 {
        if p[i] != 0 {
            mut r = 0
        }
        mut i = i + 1
    }
    if p[10] != 255 || p[11] != 255 {
        mut r = 0
    }
}

// The dotted IPv4 address in s (four numbers from 0 to 255, without
// leading zeros) into the 4 bytes of p: 1, or 0 when s is not one.
fn net_ip4_bytes(s: [u8], p: [u8]) (r: i64) {
    let i: i64 = 0
    let parts: i64 = 0
    let v: i64 = 0
    let digits: i64 = 0
    let first: i64 = 0
    mut r = 1
    while i <= s.len && r == 1 {
        // a dot after the last number ends it
        let c: i64 = '.'
        if i < s.len {
            mut c = s[i]
        }
        if c >= '0' && c <= '9' {
            if digits == 0 {
                mut first = c
            }
            mut v = v * 10 + c - '0'
            mut digits = digits + 1
            if digits > 3 || v > 255 {
                mut r = 0
            }
            if digits > 1 && first == '0' {
                mut r = 0
            }
        } else if c == '.' && digits > 0 && parts < 4 {
            mut p[parts] = v
            mut parts = parts + 1
            mut v = 0
            mut digits = 0
        } else {
            mut r = 0
        }
        mut i = i + 1
    }
    if parts != 4 {
        mut r = 0
    }
}

// The IPv6 address in s (RFC 4291: eight groups of up to four hex
// digits, one "::" for a run of zero groups, an IPv4 address for the last
// two) into the 16 bytes of p: 1, or 0 when s is not one.  A zone
// ("%en0") is not taken.
fn net_ip6_bytes(s: [u8], p: [u8]) (r: i64) {
    let g: [i64] = view([i64], __alloca(64), 8)
    let q: [u8] = view([u8], __alloca(8), 4)
    let n: i64 = 0
    let dc: i64 = -1
    let i: i64 = 0
    let go: i64 = 1
    mut r = 1
    if net_at(s, 0) == ':' {
        if net_at(s, 1) == ':' {
            mut dc = 0
            mut i = 2
        } else {
            mut r = 0
        }
    }
    if i == s.len {
        mut go = 0
    }
    while go == 1 && r == 1 {
        let j: i64 = i
        while net_hex(net_at(s, j)) >= 0 {
            mut j = j + 1
        }
        if net_at(s, j) == '.' {
            // an IPv4 address: the last two groups
            if n > 6 || net_ip4_bytes(s[i..], q) == 0 {
                mut r = 0
            } else {
                mut g[n] = q[0] * 256 + q[1]
                mut g[n + 1] = q[2] * 256 + q[3]
                mut n = n + 2
            }
            mut go = 0
        } else if j == i || j - i > 4 || n >= 8 {
            mut r = 0
        } else {
            let v: i64 = 0
            while i < j {
                mut v = v * 16 + net_hex(s[i])
                mut i = i + 1
            }
            mut g[n] = v
            mut n = n + 1
            if i == s.len {
                mut go = 0
            } else if s[i] != ':' {
                mut r = 0
            } else if net_at(s, i + 1) == ':' {
                if dc >= 0 {
                    mut r = 0
                }
                mut dc = n
                mut i = i + 2
                if i == s.len {
                    mut go = 0
                }
            } else {
                mut i = i + 1
                if i == s.len {
                    mut r = 0
                }
            }
        }
    }
    if dc < 0 && n != 8 {
        mut r = 0
    }
    if dc >= 0 && n > 7 {
        mut r = 0
    }
    if r == 1 {
        // the groups before "::" at the start, the others at the end
        let before: i64 = n
        if dc >= 0 {
            mut before = dc
        }
        let k: i64 = 0
        while k < 16 {
            mut p[k] = 0
            mut k = k + 1
        }
        mut k = 0
        while k < n {
            let at: i64 = k
            if k >= before {
                mut at = 8 - n + k
            }
            mut p[at * 2] = (g[k] >> 8) & 255
            mut p[at * 2 + 1] = g[k] & 255
            mut k = k + 1
        }
    }
}

// The address in the text s, IPv4 ("192.0.2.1") or IPv6 ("2001:db8::1",
// "::ffff:192.0.2.1"), into the 16 bytes at a: 4 or 6, or -1 when s is
// neither (the 16 bytes are 0 then).
fn net_ip_parse(s: [u8], a: *NetIp) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    let colon: i64 = 0
    let k: i64 = 0
    for c in s {
        if c == ':' {
            mut colon = 1
        }
    }
    while k < 16 {
        mut p[k] = 0
        mut k = k + 1
    }
    mut r = -1
    if colon == 1 {
        if net_ip6_bytes(s, p) == 1 {
            mut r = 6
        }
    } else {
        mut p[10] = 255
        mut p[11] = 255
        if net_ip4_bytes(s, p[12..]) == 1 {
            mut r = 4
        }
    }
    if r < 0 {
        mut k = 0
        while k < 16 {
            mut p[k] = 0
            mut k = k + 1
        }
    }
}

// The number v in decimal (base 10) or hex (base 16, lower case) into out
// from place k: the place after it.
fn net_put_num(out: [u8], k: i64, v: i64, base: i64) (r: i64) {
    let d: i64 = 1
    while d * base <= v {
        mut d = d * base
    }
    mut r = k
    while d > 0 {
        let x: i64 = (v / d) % base
        if x < 10 {
            mut out[r] = '0' + x
        } else {
            mut out[r] = 'a' + x - 10
        }
        mut r = r + 1
        mut d = d / base
    }
}

// The text of the address at a into out (46 bytes are enough): how many
// bytes.  An IPv4 address is written a.b.c.d; an IPv6 address as RFC
// 5952 says: lower case, no leading zeros, the longest run of two or more
// zero groups (the first of equal ones) as "::".
fn net_ip_text(a: *NetIp, out: [u8]) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    let i: i64 = 0
    mut r = 0
    if net_ip_is4(a) == 1 {
        mut i = 12
        while i < 16 {
            if i > 12 {
                mut out[r] = '.'
                mut r = r + 1
            }
            mut r = net_put_num(out, r, p[i], 10)
            mut i = i + 1
        }
    } else {
        let best: i64 = -1
        let bestn: i64 = 1
        let run: i64 = -1
        while i < 8 {
            if p[i * 2] == 0 && p[i * 2 + 1] == 0 {
                if run < 0 {
                    mut run = i
                }
                if i - run + 1 > bestn {
                    mut best = run
                    mut bestn = i - run + 1
                }
            } else {
                mut run = -1
            }
            mut i = i + 1
        }
        let after: i64 = 1
        mut i = 0
        while i < 8 {
            if i == best {
                mut out[r] = ':'
                mut out[r + 1] = ':'
                mut r = r + 2
                mut i = i + bestn
                mut after = 1
            } else {
                if after == 0 {
                    mut out[r] = ':'
                    mut r = r + 1
                }
                mut r = net_put_num(out, r, p[i * 2] * 256 + p[i * 2 + 1], 16)
                mut after = 0
                mut i = i + 1
            }
        }
    }
}

// The socket address (28 bytes, at sa) of the IPv6 address at a and the
// port.  The first two bytes differ: the family in two bytes on Linux,
// the length and the family in one byte each on macOS and FreeBSD.
fn net_sockaddr6(sa: i64, a: *NetIp, port: i64) (r: i64) {
    let s: [u8] = view([u8], sa, 28)
    let p: [u8] = view([u8], a, 16)
    let k: i64 = 0
    while k < 28 {
        mut s[k] = 0
        mut k = k + 1
    }
    if __target_os() == TARGET_LINUX {
        mut s[0] = net_af6()
    } else {
        mut s[0] = 28
        mut s[1] = net_af6()
    }
    mut s[2] = (port >> 8) & 255
    mut s[3] = port & 255
    mut k = 0
    while k < 16 {
        mut s[8 + k] = p[k]
        mut k = k + 1
    }
    mut r = sa
}

// A socket that listens on the address at a (16 bytes, IPv4 or IPv6) and
// the port, as net_listen does.  An IPv6 socket takes IPv6 connections
// only (IPV6_V6ONLY), so that "::" and "0.0.0.0" can listen side by side.
fn net_listen_at(a: *NetIp, port: i64, backlog: i64) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    let sa: i64 = __alloca(32)
    let k: i64 = 0
    if net_ip_is4(a) == 1 {
        mut r = net_listen(p[12] | (p[13] << 8) | (p[14] << 16) | (p[15] << 24), port, backlog)
    } else {
        mut g_net_step = 1
        mut r = __socket_create(net_af6(), 1, 0)
        if r >= 0 {
            // IPPROTO_IPV6 41; IPV6_V6ONLY 26 on Linux, 27 on macOS and
            // FreeBSD
            if __target_os() == TARGET_LINUX {
                mut k = net_opt(r, 41, 26, 1)
            } else {
                mut k = net_opt(r, 41, 27, 1)
            }
            mut r = net_listen_fd(r, net_sockaddr6(sa, a, port), 28, backlog)
        }
    }
}

// The address of the other end of the connection fd into the 16 bytes at
// a (getpeername): 4 or 6, or a negative error number.
fn net_peer(fd: i64, a: *NetIp) (r: i64) {
    let sa: [u8] = view([u8], __alloca(136), 128)
    let size: i64 = __alloca(16)
    let p: [u8] = view([u8], a, 16)
    let k: i64 = 0
    while k < 16 {
        mut p[k] = 0
        mut k = k + 1
    }
    __mem_store(size, 128)
    mut r = __socket_peername(fd, sa.ptr, size)
    if r >= 0 {
        let fam: i64 = sa[1]
        if __target_os() == TARGET_LINUX {
            mut fam = sa[0] | (sa[1] << 8)
        }
        mut r = -1
        if fam == 2 {
            mut p[10] = 255
            mut p[11] = 255
            mut k = 0
            while k < 4 {
                mut p[12 + k] = sa[4 + k]
                mut k = k + 1
            }
            mut r = 4
        }
        if fam == net_af6() {
            mut k = 0
            while k < 16 {
                mut p[k] = sa[8 + k]
                mut k = k + 1
            }
            mut r = 6
            if net_ip_is4(a) == 1 {
                mut r = 4
            }
        }
    }
}

// === Networks and access lists ===

// A network in the text s: an address, an address and "/" the number of
// its first bits that count (0 to 32 for IPv4, 0 to 128 for IPv6), or
// "all".  The address goes to the 16 bytes at a with the other bits
// cleared; the result is the number of bits that count of the 128 (96 + n
// for an IPv4 network of n bits), or -1 when s is none of these.
fn net_cidr_parse(s: [u8], a: *NetIp) (r: i64) {
    let k: i64 = -1
    let i: i64 = 0
    let kind: i64 = 0
    let n: i64 = 128
    mut r = -1
    while i < s.len {
        if s[i] == '/' && k < 0 {
            mut k = i
        }
        mut i = i + 1
    }
    if s.len == 3 && k < 0 {
        if s[0] == 'a' && s[1] == 'l' && s[2] == 'l' {
            mut kind = net_ip_parse(view([u8], "::", 2), a)
            mut r = 0
        }
    }
    if r < 0 {
        if k < 0 {
            mut kind = net_ip_parse(s, a)
        } else {
            mut kind = net_ip_parse(s[..k], a)
            // the bits: one to three digits
            mut n = -1
            if s.len - k - 1 >= 1 && s.len - k - 1 <= 3 {
                mut n = 0
                mut i = k + 1
                while i < s.len {
                    if s[i] >= '0' && s[i] <= '9' {
                        mut n = n * 10 + s[i] - '0'
                    } else {
                        mut n = -1000
                    }
                    mut i = i + 1
                }
            }
            if kind == 4 {
                if n >= 0 && n <= 32 {
                    mut n = n + 96
                } else {
                    mut n = -1
                }
            }
        }
        if kind > 0 && n >= 0 && n <= 128 {
            mut r = n
            // clear the bits after the first n
            let p: [u8] = view([u8], a, 16)
            mut i = 0
            while i < 16 {
                if i * 8 >= n {
                    mut p[i] = 0
                } else if i * 8 + 8 > n {
                    mut p[i] = p[i] & (255 - ((1 << (i * 8 + 8 - n)) - 1))
                }
                mut i = i + 1
            }
        }
    }
}

// 1 when the first n bits of the 16 bytes at a are those at net.
fn net_cidr_has(net: *NetIp, n: i64, a: *NetIp) (r: i64) {
    let x: [u8] = view([u8], net, 16)
    let y: [u8] = view([u8], a, 16)
    let i: i64 = 0
    mut r = 1
    while i * 8 < n {
        let m: i64 = 255
        if i * 8 + 8 > n {
            mut m = 255 - ((1 << (i * 8 + 8 - n)) - 1)
        }
        if (x[i] & m) != (y[i] & m) {
            mut r = 0
        }
        mut i = i + 1
    }
}

// An access list: rules that allow or deny networks, in order.  The
// first rule whose network holds an address decides for it; an address
// that no rule holds is allowed when the list has no allow rule (a list
// that only denies) and denied when it has one (a list of who may come
// in).  An empty list allows every address.
struct NetAcl {
    count: i64,         // how many rules
    room: i64,          // room for how many
    rules: *NetRule,    // the rules, in memory of their own
    allows: i64         // how many of them allow
}

struct NetRule {
    net: NetIp,         // the network
    bits: i64,          // how many of its bits count
    allow: i64          // 1 allow, 0 deny
}

fn net_acl_new() (r: *NetAcl) { make(NetAcl) }

// Add a rule for each network of the list s (separated by commas or
// spaces): allow 1 or deny 0.  How many, or -1 when one of them is no
// network (none is added then).
fn net_acl_add(acl: *NetAcl, allow: i64, s: [u8]) (r: i64) {
    let a: *NetIp = __alloca(16)
    let pass: i64 = 0
    let bad: i64 = 0
    mut r = 0
    // first look at every network, then add them
    while pass < 2 && bad == 0 {
        let i: i64 = 0
        let start: i64 = 0
        while i <= s.len {
            let c: i64 = net_at(s, i)
            if c == ',' || c == ' ' || c < 0 {
                if i > start {
                    let n: i64 = net_cidr_parse(s[start..i], a)
                    if n < 0 {
                        mut bad = 1
                    }
                    if pass == 1 {
                        let e: i64 = net_acl_put(acl, a, n, allow)
                        mut r = r + 1
                    }
                }
                mut start = i + 1
            }
            mut i = i + 1
        }
        mut pass = pass + 1
    }
    if bad == 1 {
        mut r = -1
    }
}

// One rule more at the end of the list.
fn net_acl_put(acl: *NetAcl, net: *NetIp, n: i64, allow: i64) (r: i64) {
    if acl.count == acl.room {
        let room = acl.room * 2 + 8
        let m = make([NetRule], room)
        let k: i64 = 0
        while k < acl.count {
            mut m[k] = acl.rules[k]
            mut k = k + 1
        }
        if acl.room > 0 {
            __release(i64(acl.rules), acl.room * __size_of(NetRule))
        }
        mut acl.rules = m.ptr
        mut acl.room = room
    }
    mut acl.rules[acl.count] = NetRule { net: *net, bits: n, allow: allow }
    mut acl.count += 1
    mut acl.allows += allow
    mut r = 0
}

// The number of rules of the list, and rule k: its network, its bits and 1 for allow (net_acl_bits,
// net_acl_allow).
fn net_acl_count(acl: *NetAcl) (r: i64) { acl.count }

fn net_acl_net(acl: *NetAcl, k: i64) (r: *NetIp) { &acl.rules[k].net }

fn net_acl_bits(acl: *NetAcl, k: i64) (r: i64) { acl.rules[k].bits }

fn net_acl_allow(acl: *NetAcl, k: i64) (r: i64) { acl.rules[k].allow }

// 1 when the list allows the address at a (16 bytes), else 0.
fn net_acl_allows(acl: *NetAcl, a: *NetIp) (r: i64) {
    let k: i64 = 0
    mut r = 1
    if acl.allows > 0 {
        mut r = 0
    }
    while k < acl.count {
        if net_cidr_has(net_acl_net(acl, k), acl.rules[k].bits, a) == 1 {
            return acl.rules[k].allow
        }
        mut k = k + 1
    }
}

// The text of rule k into out (64 bytes are enough): "allow 10.0.0.0/8",
// "deny ::1/128", "allow all".  How many bytes.
fn net_acl_text(acl: *NetAcl, k: i64, out: [u8]) (r: i64) {
    let net = net_acl_net(acl, k)
    let n: i64 = net_acl_bits(acl, k)
    let w: string = "deny "
    mut r = 0
    if net_acl_allow(acl, k) == 1 {
        mut w = "allow "
    }
    while __byte_load(w, r) != 0 {
        mut out[r] = __byte_load(w, r)
        mut r = r + 1
    }
    if n == 0 {
        mut out[r] = 'a'
        mut out[r + 1] = 'l'
        mut out[r + 2] = 'l'
        mut r = r + 3
    } else {
        mut r = r + net_ip_text(net, out[r..])
        if net_ip_is4(net) == 1 && n >= 96 {
            mut n = n - 96
        }
        mut out[r] = '/'
        mut r = net_put_num(out, r + 1, n, 10)
    }
}
