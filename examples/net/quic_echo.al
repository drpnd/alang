// examples/net/quic_echo.al: QUIC (lib/quic.al), a server that sends what
// comes on a stream back in capitals, and a client that sends a text on a
// stream and prints the answer.
//
//   quic_echo serve PORT CHAIN.pem KEY.pem [ADDRESS]
//   quic_echo send HOST PORT TEXT [ROOTS.pem]
//
//   $ ./quic_echo serve 4433 lib/tests/tls/ec-chain.pem lib/tests/tls/ec.key &
//   $ ./quic_echo send localhost 4433 'hello over quic' lib/tests/tls/ec-ca.pem
//   HELLO OVER QUIC
//
// The server needs a certificate and its key (the ones of the tests are
// for the name localhost); the client checks it against the roots of the
// file, or against those of the system without one.  Both speak the
// protocol "echo" (ALPN), which this example makes up.
//
// The server runs until it is stopped and serves many connections and
// streams at once, without coroutines: quic_server_wait waits for
// datagrams for as long as no timer of QUIC is due.

import "lib/quic.al"
import "lib/os.al"

fn number(s: string) (r: i64) {
    mut r = 0
    for ch in str_bytes(s) {
        mut r = r * 10 + ch - '0'
    }
}

// What the server keeps for one stream: the bytes that came, in capitals,
// and how many of them went back.
struct Echo {
    conn: *Quic,
    stream: i64,
    data: Buf,
    ended: bool,        // the other side has sent all
    sent: i64,
    done: bool          // all went back, or the connection is gone
}

const MAX_CONNS = 256
const MAX_ECHOES = 4096

let g_conns: [i64]          // the connections (*Quic)
let g_conn_count: i64 = 0
let g_echoes: [i64]         // the streams at work (*Echo)
let g_echo_count: i64 = 0

// The Echo of a stream of a connection, a new one when it has none.
fn echo_of(c: *Quic, stream: i64) (r: *Echo) {
    mut r = 0
    for i in 0..g_echo_count {
        let e: *Echo = g_echoes[i]
        if e.conn == c && e.stream == stream { mut r = e }
    }
    if r == 0 && g_echo_count < MAX_ECHOES {
        mut r = make(Echo)
        mut r.conn = c
        mut r.stream = stream
        buf_init(&r.data, 1024)
        mut g_echoes[g_echo_count] = i64(r)
        mut g_echo_count = g_echo_count + 1
    }
}

// The streams that are done are given back.
fn echoes_sweep() {
    let keep: i64 = 0
    for i in 0..g_echo_count {
        let e: *Echo = g_echoes[i]
        if e.done {
            buf_free(&e.data)
            free(e)
        } else {
            mut g_echoes[keep] = g_echoes[i]
            mut keep = keep + 1
        }
    }
    mut g_echo_count = keep
}

// One turn for the connection c: what came on its streams is taken, and
// the answers go out as far as the streams take them.
fn serve_conn(c: *Quic, buf: [u8]) {
    let stream: i64 = quic_readable(c)
    while stream >= 0 {
        let e: *Echo = echo_of(c, stream)
        let n: i64 = quic_recv(c, stream, buf)
        while n > 0 {
            if e != 0 {
                for i in 0..n {
                    let ch: i64 = buf[i]
                    if ch >= 'a' && ch <= 'z' { mut ch = ch - 32 }
                    buf_byte(&e.data, ch)
                }
            }
            mut n = quic_recv(c, stream, buf)
        }
        // -1: the stream has ended
        if n == 0 - 1 && e != 0 { mut e.ended = true }
        mut stream = quic_readable(c)
    }
    for i in 0..g_echo_count {
        let e: *Echo = g_echoes[i]
        if e.conn == c && e.ended && !e.done {
            let all: [u8] = buf_view(&e.data)
            // quic_send takes what fits in the memory of the stream
            let took: i64 = quic_send(c, e.stream, all[e.sent..all.len], true)
            if took >= 0 { mut e.sent = e.sent + took }
            if e.sent == all.len || took < 0 { mut e.done = true }
        }
    }
}

fn serve(args: [string]) (r: i64) {
    let cfg: *TlsConfig = tls_config()
    mut r = 1
    if tls_config_files(cfg, args[3], args[4]) != 1 {
        os_eprintln("quic_echo: the certificate or its key cannot be read")
        return
    }
    tls_config_protocols(cfg, "echo")
    let here: *NetIp = make(NetIp)
    let where: string = "127.0.0.1"
    if args.len > 5 { mut where = args[5] }
    if net_ip_parse(str_bytes(where), here) < 0 {
        os_eprintln("quic_echo: the address is none")
        return
    }
    let srv: *QuicServer = quic_listen(cfg, here, number(args[2]))
    if srv == 0 {
        os_eprintln("quic_echo: cannot open the port")
        return
    }
    println("listening")
    mut g_conns = make([i64], MAX_CONNS)
    mut g_echoes = make([i64], MAX_ECHOES)
    let buf: [u8] = make([u8], 65536)
    while true {
        quic_server_wait(srv, 1000)
        // the connections whose handshake is done
        let c: *Quic = quic_accept(srv)
        while c != 0 {
            if g_conn_count < MAX_CONNS {
                mut g_conns[g_conn_count] = i64(c)
                mut g_conn_count = g_conn_count + 1
            } else {
                quic_free(c)
            }
            mut c = quic_accept(srv)
        }
        let i: i64 = 0
        while i < g_conn_count {
            let c2: *Quic = g_conns[i]
            serve_conn(c2, buf)
            if quic_closed(c2) {
                // its streams are done with it
                for k in 0..g_echo_count {
                    let e: *Echo = g_echoes[k]
                    if e.conn == c2 { mut e.done = true }
                }
                quic_free(c2)
                mut g_conns[i] = g_conns[g_conn_count - 1]
                mut g_conn_count = g_conn_count - 1
            } else {
                mut i = i + 1
            }
        }
        echoes_sweep()
    }
}

fn send(args: [string]) (r: i64) {
    let cfg: *TlsConfig = tls_config()
    mut r = 1
    if args.len > 5 {
        if tls_config_roots_file(cfg, args[5]) < 1 {
            os_eprintln("quic_echo: no roots in this file")
            return
        }
    } else {
        tls_config_system_roots(cfg)
    }
    tls_config_protocols(cfg, "echo")
    let c: *Quic = quic_connect(cfg, args[2], number(args[3]))
    if c == 0 {
        os_eprintln(g_quic_err)
        return
    }
    // the handshake: at most ten seconds
    let start: i64 = quic_now()
    while !quic_ready(c) && !quic_closed(c) && quic_now() - start < 10000000 {
        quic_wait(c, 100)
    }
    if !quic_ready(c) {
        os_eprintln("quic_echo: no connection")
        if quic_closed(c) { os_eprintln(g_quic_err) }
        return
    }
    // a stream for both directions: the text and its end go, the answer
    // comes until its end
    let stream: i64 = quic_open(c, true)
    quic_send(c, stream, str_bytes(args[4]), true)
    let buf: [u8] = make([u8], 65536)
    let ended: bool = false
    while !ended && !quic_closed(c) {
        quic_wait(c, 100)
        let n: i64 = quic_recv(c, stream, buf)
        while n > 0 {
            os_write_all(os_stdout(), buf[0..n])
            mut n = quic_recv(c, stream, buf)
        }
        if n == 0 - 1 { mut ended = true }
    }
    println("")
    if ended { mut r = 0 }
    // the server learns that this side is done
    quic_close(c, 0)
    quic_step(c)
    quic_free(c)
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 5 && str_eq(args[1], "serve") {
        mut r = serve(args)
    } else if args.len >= 5 && str_eq(args[1], "send") {
        mut r = send(args)
    } else {
        os_eprintln("usage: quic_echo serve PORT CHAIN.pem KEY.pem [ADDRESS] | quic_echo send HOST PORT TEXT [ROOTS.pem]")
    }
}
