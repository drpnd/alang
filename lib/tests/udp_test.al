// The test program of lib/udp.al, which lib/tests/udp_check.py drives.
//
//   udp_test echo ADDRESS PORT COUNT
//       Answers COUNT datagrams at ADDRESS and PORT: each goes back to
//       its sender with the sender's address and port in front
//       ("ADDRESS PORT " and then the bytes).
//   udp_test send ADDRESS PORT TEXT [connect]
//       Sends TEXT to ADDRESS and PORT from a free port, waits for an
//       answer and prints "LENGTH PORT ADDRESS" and the answer; with
//       connect through a socket with a fixed other end.

import "lib/udp.al"
import "lib/buf.al"
import "lib/os.al"
import "lib/str.al"

fn number(s: string) (r: i64) {
    let p: [u8] = str_bytes(s)
    mut r = 0
    for i in 0..p.len {
        mut r = r * 10 + p[i] - '0'
    }
}

fn echo(args: [string]) (r: i64) {
    let a: *NetIp = make(NetIp)
    let from: *NetIp = make(NetIp)
    mut r = 1
    if net_ip_parse(str_bytes(args[2]), a) < 0 { return }
    let fd: i64 = udp_open(a, number(args[3]))
    if fd < 0 { return }
    let e: i64 = os_write_str(1, "ready\n")
    let buf: [u8] = make([u8], 4096)
    let text: [u8] = make([u8], 64)
    let out = make(Buf)
    mut e = buf_init(out, 4200)
    let left: i64 = number(args[4])
    while left > 0 {
        if net_wait(fd, 1, 20000) {
            let (n, port) = udp_recv(fd, buf, from)
            if n >= 0 {
                mut e = buf_clear(out)
                let k: i64 = net_ip_text(from, text)
                mut e = buf_add(out, text[0..k])
                mut e = buf_byte(out, ' ')
                mut e = buf_num(out, port)
                mut e = buf_byte(out, ' ')
                mut e = buf_add(out, buf[0..n])
                mut e = udp_send(fd, from, port, buf_view(out))
                mut left = left - 1
            }
        } else {
            mut left = 0
        }
    }
    mut r = udp_close(fd)
    mut r = 0
}

fn send(args: [string]) (r: i64) {
    let a: *NetIp = make(NetIp)
    let any: *NetIp = make(NetIp)
    let from: *NetIp = make(NetIp)
    mut r = 1
    if net_ip_parse(str_bytes(args[2]), a) < 0 { return }
    let e: i64 = 0
    if net_ip_is4(a) == 1 {
        mut e = net_ip_parse(str_bytes("0.0.0.0"), any)
    } else {
        mut e = net_ip_parse(str_bytes("::"), any)
    }
    let fd: i64 = udp_open(any, 0)
    if fd < 0 { return }
    let port: i64 = number(args[3])
    let buf: [u8] = make([u8], 4096)
    let text: [u8] = make([u8], 64)
    let n: i64 = 0
    let p: i64 = 0
    if args.len > 5 {
        mut e = udp_connect(fd, a, port)
        mut e = net_send(fd, i64(args[4]), __str_len(args[4]))
        if net_wait(fd, 1, 5000) { mut n = net_recv(fd, buf.ptr, buf.len) } else { mut n = 0 - 1 }
        mut p = port
        mut e = net_ip_parse(str_bytes(args[2]), from)
    } else {
        // nothing is there yet: udp_recv says "again"
        let (n0, p0) = udp_recv(fd, buf, from)
        if net_again(n0) == 0 { mut r = 3 }
        mut e = udp_send(fd, a, port, str_bytes(args[4]))
        if e != __str_len(args[4]) { mut r = 4 }
        if net_wait(fd, 1, 5000) {
            let (n1, p1) = udp_recv(fd, buf, from)
            mut n = n1
            mut p = p1
        } else {
            mut n = 0 - 1
        }
    }
    let out = make(Buf)
    mut e = buf_init(out, 4200)
    mut e = buf_num(out, n)
    mut e = buf_byte(out, ' ')
    mut e = buf_num(out, p)
    mut e = buf_byte(out, ' ')
    let k: i64 = net_ip_text(from, text)
    mut e = buf_add(out, text[0..k])
    mut e = buf_byte(out, '\n')
    if n > 0 { mut e = buf_add(out, buf[0..n]) }
    mut e = os_write_all(1, buf_view(out))
    mut e = udp_close(fd)
    if r == 1 { mut r = 0 }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len > 4 && str_eq(args[1], "echo") { mut r = echo(args) }
    if args.len > 4 && str_eq(args[1], "send") { mut r = send(args) }
}
