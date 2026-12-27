// lib/udp.al: UDP sockets, datagrams to and from any address, on macOS,
// Linux, FreeBSD and iOS (an app, and its extensions; see "Sockets in an
// app" in docs/guide/hosts.md for what iOS does to them when the app is
// suspended or the network changes).
//
//   import "lib/udp.al"
//
//   let any: *NetIp = make(NetIp)
//   let e: i64 = net_ip_parse(str_bytes("0.0.0.0"), any)
//   let fd: i64 = udp_open(any, 5353)           // bound; port 0: any free one
//   let buf: [u8] = make([u8], 2048)
//   let from: *NetIp = make(NetIp)
//   ... after io_wait_read(fd) in a coroutine, or net_wait(fd, 1, ms):
//   let (n, port) = udp_recv(fd, buf, from)     // one datagram and its sender
//   if n >= 0 { let k: i64 = udp_send(fd, from, port, buf[0..n]) }
//
// The sockets do not block: when nothing has come, udp_recv gives a
// negative number for which net_again is 1, and so does udp_send when the
// system has no room (rare).  A datagram is whole or not there: one that
// is longer than the buffer loses its end.
//
// A socket is for IPv4 or for IPv6, as the address it is opened with
// ("0.0.0.0" or "::" for every address of the machine), and sends to
// addresses of that kind.  udp_connect fixes the other end: the socket
// then takes datagrams of that address only, and net_send and net_recv of
// lib/net.al work on it.
//
// Import it as import "lib/udp.al" (it imports lib/net.al).

import "lib/target.al"
import "lib/net.al"

// The socket kind of datagrams (SOCK_DGRAM).
const UDP_DGRAM = 2
// The most bytes of a socket address (sockaddr_storage).
const UDP_SOCKADDR = 128

// The socket address of a and the port at sa (room for 32 bytes): its
// size, 16 for IPv4 and 28 for IPv6.
fn udp_sockaddr(sa: i64, a: *NetIp, port: i64) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    if net_ip_is4(a) == 1 {
        let e: i64 = net_sockaddr(sa, p[12] | (p[13] << 8) | (p[14] << 16) | (p[15] << 24), port)
        mut r = 16
    } else {
        let e: i64 = net_sockaddr6(sa, a, port)
        mut r = 28
    }
}

// A socket for datagrams at the address a and the port (0: a free port
// that the system picks).  It does not block.  The socket, or a negative
// error number.
fn udp_open(a: *NetIp, port: i64) (r: i64) {
    let sa: i64 = __alloca(32)
    let fam: i64 = 2
    if net_ip_is4(a) == 0 { mut fam = net_af6() }
    mut r = __socket_create(fam, UDP_DGRAM, 0)
    if r >= 0 {
        let fd: i64 = r
        let n: i64 = udp_sockaddr(sa, a, port)
        let k: i64 = __socket_bind(fd, sa, n)
        if k < 0 {
            mut r = __os_close(fd)
            mut r = k
        } else {
            mut k = __fcntl_set_nonblock(fd)
        }
    }
}

// Send the bytes as one datagram to the address a and the port: how many
// went out, or a negative error number.
fn udp_send(fd: i64, a: *NetIp, port: i64, data: [u8]) (r: i64) {
    let sa: i64 = __alloca(32)
    let n: i64 = udp_sockaddr(sa, a, port)
    mut r = __socket_sendto(fd, data.ptr, data.len, 0, sa, n)
}

// Take one datagram into buf: its bytes (0 for an empty one) and the port
// it came from, with the address of the sender in the 16 bytes at from.
// A negative number when none is there (net_again) or on an error.
fn udp_recv(fd: i64, buf: [u8], from: *NetIp) (n: i64, port: i64) {
    let sa: [u8] = view([u8], __alloca(UDP_SOCKADDR + 8), UDP_SOCKADDR)
    let size: i64 = __alloca(16)
    let p: [u8] = view([u8], from, 16)
    __mem_store(size, UDP_SOCKADDR)
    mut port = 0
    mut n = __socket_recvfrom(fd, buf.ptr, buf.len, 0, sa.ptr, size)
    if n >= 0 {
        for k in 0..16 {
            mut p[k] = 0
        }
        // the family: two bytes on Linux, the second byte elsewhere
        let fam: i64 = sa[1]
        if __target_os() == TARGET_LINUX { mut fam = sa[0] | (sa[1] << 8) }
        mut port = (sa[2] << 8) | sa[3]
        if fam == 2 {
            mut p[10] = 255
            mut p[11] = 255
            for k in 0..4 {
                mut p[12 + k] = sa[4 + k]
            }
        } else {
            for k in 0..16 {
                mut p[k] = sa[8 + k]
            }
        }
    }
    return
}

// Fix the other end of the socket: it takes datagrams of that address and
// port only, and net_send and net_recv work on it.  0, or a negative
// error number.
fn udp_connect(fd: i64, a: *NetIp, port: i64) (r: i64) {
    let sa: i64 = __alloca(32)
    let n: i64 = udp_sockaddr(sa, a, port)
    mut r = __socket_connect(fd, sa, n)
}

fn udp_close(fd: i64) (r: i64) {
    mut r = __os_close(fd)
}
