// examples/net/udp_echo.al: datagrams (lib/udp.al), a server that sends
// every datagram back and a client that sends one and waits for the answer.
//
//   udp_echo serve PORT [ADDRESS]          (ADDRESS: 127.0.0.1 without one)
//   udp_echo send HOST PORT TEXT
//
//   $ ./udp_echo serve 9000 &
//   $ ./udp_echo send localhost 9000 'hello there'
//   hello there (11 bytes from 127.0.0.1 port 9000)
//
// The server runs until it is stopped, and prints a line for each
// datagram.  The client finds the address of HOST (lib/dns.al), and gives
// up after two seconds.

import "lib/udp.al"
import "lib/dns.al"
import "lib/os.al"
import "lib/str.al"

fn number(s: string) (r: i64) {
    mut r = 0
    for ch in str_bytes(s) {
        mut r = r * 10 + ch - '0'
    }
}

// "N bytes from ADDRESS port PORT".
fn from_where(n: i64, a: *NetIp, port: i64) {
    let text: [u8] = make([u8], 64)
    print(n)
    print(" bytes from ")
    print(str_from(text[0..net_ip_text(a, text)]))
    print(" port ")
    print(port)
    free(text)
}

fn serve(port: i64, where: string) (r: i64) {
    let here: *NetIp = make(NetIp)
    mut r = 1
    if net_ip_parse(str_bytes(where), here) < 0 {
        os_eprintln("udp_echo: the address is none")
        return
    }
    let fd: i64 = udp_open(here, port)
    if fd < 0 {
        os_eprintln("udp_echo: cannot open the port")
        return
    }
    println("listening")
    let buf: [u8] = make([u8], 65536)
    let from: *NetIp = make(NetIp)
    while true {
        // wait for a datagram (a program with coroutines waits with
        // io_wait_read(fd) instead), then take all that are there
        let w: bool = net_wait(fd, 1, 1000)
        let (n, sender) = udp_recv(fd, buf, from)
        while n >= 0 {
            from_where(n, from, sender)
            println("")
            // back to where it came from
            udp_send(fd, from, sender, buf[0..n])
            let (n2, sender2) = udp_recv(fd, buf, from)
            mut n = n2
            mut sender = sender2
        }
    }
}

fn send(host: string, port: i64, text: string) (r: i64) {
    let addrs: [NetIp] = make([NetIp], 8)
    mut r = 1
    if dns_lookup(host, 0, addrs) < 1 {
        os_eprintln("udp_echo: no address for this name")
        return
    }
    // a socket of the kind of the address, at any free port
    let any: *NetIp = make(NetIp)
    if net_ip_is4(&addrs[0]) == 1 {
        net_ip_parse(str_bytes("0.0.0.0"), any)
    } else {
        net_ip_parse(str_bytes("::"), any)
    }
    let fd: i64 = udp_open(any, 0)
    if fd < 0 || udp_send(fd, &addrs[0], port, str_bytes(text)) < 0 {
        os_eprintln("udp_echo: cannot send")
        return
    }
    let buf: [u8] = make([u8], 65536)
    let from: *NetIp = make(NetIp)
    if !net_wait(fd, 1, 2000) {
        os_eprintln("udp_echo: no answer within two seconds")
        return
    }
    let (n, sender) = udp_recv(fd, buf, from)
    if n < 0 {
        // the system says that nothing listens there
        os_eprintln("udp_echo: nothing listens at this port")
        return
    }
    print(str_from(buf[0..n]))
    print(" (")
    from_where(n, from, sender)
    println(")")
    mut r = udp_close(fd)
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 3 && str_eq(args[1], "serve") {
        if args.len > 3 {
            mut r = serve(number(args[2]), args[3])
        } else {
            mut r = serve(number(args[2]), "127.0.0.1")
        }
    } else if args.len == 5 && str_eq(args[1], "send") {
        mut r = send(args[2], number(args[3]), args[4])
    } else {
        os_eprintln("usage: udp_echo serve PORT [ADDRESS] | udp_echo send HOST PORT TEXT")
    }
}
