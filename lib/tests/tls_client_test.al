// lib/tests/tls_client_test.al ADDRESS PORT NAME ROOTS [NOW [MODE]]: the
// client side of lib/tls.al, for lib/tests/tls_client_check.py.
//
// It connects to ADDRESS (an IP address, or a DNS name that lib/dns.al
// looks up) at PORT, checks the server's certificates against the roots
// of the PEM file ROOTS ("system": the system's) for the name NAME at the
// time NOW (seconds since 1970; 0 or none: the clock), and prints
//   ready GROUP SIG SUITE      (in hex) when the handshake is done, or
//   fail ALERT WHY             when it is not.
// Then it sends its standard input over TLS, and prints what comes back
// until the server closes the connection or says nothing for 3 seconds.
// MODE starttls: first a line from the server, then "STARTTLS" and a line
// back, in plain text, and TLS after that on the same connection.  With
// TLS_ALPN in the environment ("h2,http/1.1") the client offers those
// protocols, and the ready line ends with the one agreed ("-" for none).

import "lib/tls.al"
import "lib/dns.al"
import "lib/str.al"
import "lib/os.al"

fn hex4(v: i64) (r: string) {
    let b: [u8] = make([u8], 4)
    for i in 0..4 {
        let d: i64 = (v >> (12 - 4 * i)) & 15
        if d < 10 { mut b[i] = u8(48 + d) } else { mut b[i] = u8(87 + d) }
    }
    mut r = str_from(b)
    free(b)
}

fn num(s: string) (r: i64) {
    let b: [u8] = str_bytes(s)
    mut r = 0
    for i in 0..b.len {
        mut r = r * 10 + b[i] - 48
    }
}

// A line of plain text from fd (for STARTTLS), byte by byte: nothing
// after it is read, so TLS starts where the line ends.
fn plain_line(fd: i64) (r: i64) {
    let c: [u8] = make([u8], 1)
    let go: bool = true
    mut r = 0
    while go {
        let k: i64 = net_recv(fd, c.ptr, 1)
        if k == 1 {
            mut r = r + 1
            if c[0] == 10 { mut go = false }
        } else {
            if k == 0 || net_again(k) == 0 || !net_wait(fd, 1, 5000) {
                mut go = false
                mut r = 0 - 1
            }
        }
    }
    free(c)
}

fn main(args: [string]) (r: i64) {
    mut r = 1
    if args.len < 5 {
        os_eprintln("usage: tls_client_test ADDRESS PORT NAME ROOTS [NOW [MODE]]")
        return
    }
    let cfg: *TlsConfig = tls_config()
    let roots: i64 = 0
    if str_eq(args[4], "system") {
        mut roots = tls_config_system_roots(cfg)
    } else {
        mut roots = tls_config_roots_file(cfg, args[4])
    }
    if args.len > 5 { let e: i64 = tls_config_time(cfg, num(args[5])) }
    let alpn: string = os_env("TLS_ALPN")
    if str_len(alpn) > 0 { let e: i64 = tls_config_protocols(cfg, alpn) }
    let starttls: bool = args.len > 6 && str_eq(args[6], "starttls")
    let addrs: [NetIp] = make([NetIp], 8)
    let n: i64 = dns_lookup(args[1], 0, addrs)
    if n <= 0 {
        print("fail -1 ")
        __print_str_ln(g_dns_err)
        return
    }
    // the first address that takes the connection
    let fd: i64 = 0 - 1
    let i: i64 = 0
    while fd < 0 && i < n {
        mut fd = net_connect(&addrs[i], num(args[2]))
        if fd >= 0 && (!net_wait(fd, 4, 5000) || net_connected(fd) != 0) {
            let e: i64 = net_close(fd)
            mut fd = 0 - 1
        }
        mut i = i + 1
    }
    if fd < 0 {
        println("fail -1 no connection")
        return
    }
    if starttls {
        let k: i64 = plain_line(fd)
        let cmd: [u8] = str_bytes("STARTTLS\r\n")
        mut k = net_send(fd, cmd.ptr, cmd.len)
        mut k = plain_line(fd)
    }
    let t: *Tls = tls_client(cfg, args[3])
    if t == 0 {
        print("fail -1 ")
        __print_str_ln(g_tls_err)
        return
    }
    let b: *Buf = make(Buf)
    let e: i64 = buf_init(b, 65536)
    let k: i64 = 0 - 1
    while tls_ready(t) == 0 && k != 0 - 2 && k != 0 {
        mut k = tls_recv_wait(t, fd, b, 10000)
        if k == 0 - 1 && tls_ready(t) == 0 && !net_wait(fd, 1, 0) {
            // ten seconds without a word
            mut k = 0 - 2
            mut g_tls_err = "no answer"
        }
    }
    if tls_ready(t) == 0 {
        if k == 0 { mut g_tls_err = "the server closed the connection" }
        print("fail ")
        print(tls_alert(t))
        print(" ")
        __print_str_ln(g_tls_err)
        mut r = 2
        return
    }
    print("ready ")
    __print_str(hex4(tls_group(t)))
    print(" ")
    __print_str(hex4(tls_sig(t)))
    print(" ")
    __print_str(hex4(tls_suite(t)))
    if str_len(alpn) > 0 {
        print(" ")
        if str_len(tls_protocol(t)) > 0 { __print_str_ln(tls_protocol(t)) } else { println("-") }
    } else {
        println("")
    }
    // what came with the end of the handshake
    if buf_len(b) > 0 {
        mut e = os_write(1, buf_view(b))
        mut e = buf_clear(b)
    }
    // the standard input to the server
    let input: [u8] = make([u8], 1 << 20)
    let got: i64 = 0
    mut k = 1
    while k > 0 && got < input.len {
        mut k = os_read(0, input[got..input.len])
        if k > 0 { mut got = got + k }
    }
    if got > 0 { mut k = tls_send(t, fd, input.ptr, got) }
    // what comes back
    let go: bool = true
    while go {
        mut k = tls_recv_wait(t, fd, b, 3000)
        if k > 0 {
            mut e = os_write(1, buf_view(b))
            mut e = buf_clear(b)
        } else {
            mut go = false
        }
    }
    mut e = tls_close(t, fd)
    mut e = net_close(fd)
    mut r = 0
}
