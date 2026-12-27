// lib/httpc.al: the client side of HTTP: HTTP/2 (RFC 9113) and HTTP/1.1
// (RFC 9112) with keep-alive, over TLS (lib/tls.al) or plain TCP, with
// coroutines or without.
//
//   let cfg: *TlsConfig = tls_config()
//   let e: i64 = tls_config_system_roots(cfg)
//   let c: *Hc = hc_new(cfg, "api.push.apple.com", 443)   // cfg 0: plain TCP
//   let r: *HcReq = hc_request(c, "POST", "/3/device/abc")
//   hc_add(r, "authorization", "bearer ...")
//   mut e = hc_send(c, r, body)            // queued; the connection opens
//   ... without coroutines:
//   while !hc_done(r) && hc_wait(c, 10000) { }
//   ... or in a coroutine:
//   while !hc_done(r) {
//       if hc_events(c) == 4 { io_wait_write(hc_fd(c)) } else { io_wait_read(hc_fd(c)) }
//       mut e = hc_step(c)
//   }
//   hc_status(r), hc_get(r, "apns-id"), hc_body(r), hc_error(r)
//   hc_free(c, r)
//   hc_end(c)                              // the client itself, at its end
//
// An answer may be read while it comes: hc_has_head(r) says that the
// status and the headers are there, and hc_body(r) grows until hc_done(r)
// (server-sent events, lib/sse.al).  hc_cancel(c, r) gives a request up.
//
// One Hc is one connection to one server at a time, which hc_step opens
// when a request waits (the name through lib/dns.al, TLS with ALPN "h2"
// and "http/1.1", or only one of them: hc_protocols), and opens again when
// the server ends it (GOAWAY, or a connection of HTTP/1.1 that it closed):
// the requests that the server did not take are sent again on the new
// one; those it took and did not answer fail (hc_error -1).
//
// HTTP/2: the preface and SETTINGS (no push; windows of 1 MiB for a
// stream and 16 MiB for the connection, given back as the data comes),
// many requests at once as streams (as many as the server's
// MAX_CONCURRENT_STREAMS; the others wait), headers in HPACK (lib/hpack.al)
// both ways with CONTINUATION, the bodies in DATA within the server's
// windows (WINDOW_UPDATE) and frame size, trailers, RST_STREAM (an error
// of the request; REFUSED_STREAM sends it again), PING answered (hc_ping
// sends one), GOAWAY, and an error of the connection ends it with GOAWAY.
// HTTP/1.1: one request after the other on a connection that stays open
// (keep-alive), bodies by Content-Length, in chunks, or to the end of the
// connection; a request on a connection that the server had closed in the
// meantime is sent again once on a new one.
//
// The headers of a request are given in lower case (hc_add); those of the
// response are kept in lower case, each name 0 value 0 (hc_get gives the
// first value of a name; hc_headers all of them).  hc_wait waits with poll
// (it holds the thread); in coroutines hc_fd and hc_events say what to
// wait for, and hc_step goes on without waiting.  The names of a server
// are looked up when it connects (lib/dns.al), which holds the thread for
// as long as the name servers take.
//
// Import it as import "lib/httpc.al" (it imports lib/tls.al, lib/hpack.al
// and lib/dns.al).

import "lib/tls.al"
import "lib/hpack.al"
import "lib/dns.al"
import "lib/str.al"

struct HcReq {
    state: i64,         // 0 waits, 1 sending, 2 sent, 3 done, 4 failed
    id: i64,            // HTTP/2: its stream
    method: string,
    path: string,
    head: Buf,          // its headers: name 0 value 0 ...
    body: Buf,
    sent: i64,          // bytes of the body sent
    send_win: i64,      // HTTP/2: the window of the stream to send in
    got: i64,           // HTTP/2: bytes received, not yet given back
    status: i64,
    rhead: Buf,         // the response's headers: name 0 value 0 ...
    rbody: Buf,
    error: i64,         // 0, an error code of HTTP/2 (RST_STREAM), -1 the
                        // connection ended, -2 the server cannot be reached,
                        // -3 the response is not HTTP
    hdone: i64,         // the headers of the response came
    mode: i64,          // HTTP/1.1: the body: 0 none, 1 a length, 2 chunks,
                        // 3 to the end of the connection
    left: i64,          // HTTP/1.1: bytes left of the length or the chunk
    chunk: i64,         // HTTP/1.1: 0 a size line next, 1 data, 2 the CRLF
                        // after it, 3 trailers
    retried: i64,
    close: i64,         // HTTP/1.1: the connection ends after it
    next: *HcReq
}

struct Hc {
    cfg: *TlsConfig,    // 0: plain TCP
    host: string,
    port: i64,
    want: i64,          // 3 h2 or http/1.1 (ALPN), 1 http/1.1, 2 h2
    fd: i64,
    t: *Tls,
    state: i64,         // 0 no connection, 1 connecting, 2 TLS, 3 open, 4
                        // no new streams (GOAWAY)
    proto: i64,         // 1 HTTP/1.1, 2 HTTP/2
    inb: Buf,
    out: Buf,
    first: *HcReq,
    last: *HcReq,
    fails: i64,         // connections in a row that did not open
    reused: i64,        // HTTP/1.1: requests on this connection so far
    cur: *HcReq,        // HTTP/1.1: the request on the connection
    next_id: i64,       // HTTP/2
    send_win: i64,
    got: i64,
    peer_win: i64,
    peer_frame: i64,
    peer_streams: i64,
    open: i64,
    dec: *Hpack,
    cont: i64,          // the stream of a header block that goes on, or 0
    cont_end: i64,
    blk: Buf,
    goaway: i64,        // the last stream of a GOAWAY, or -1
    pings: i64,         // PINGs of hc_ping answered
    tmp: Buf,
    auth: Buf           // the host as a request names it (hc_authority)
}

let g_hc_err: string = ""

// The most bytes of one header block of HTTP/2 (HEADERS and the
// CONTINUATION frames behind it) that the client takes; lib/hpack.al
// bounds what such a block may decode to (HPACK_MOST).
const HC_BLOCK_MAX = 262144

// A client of the server host at port: with TLS by cfg (its roots; the
// protocols are set here), or plain TCP when cfg is 0.
fn hc_new(cfg: *TlsConfig, host: string, port: i64) (r: *Hc) {
    let c = make(Hc)
    mut c.cfg = cfg
    mut c.host = host
    mut c.port = port
    mut c.want = 3
    mut c.fd = -1
    mut c.goaway = -1
    let e: i64 = buf_init(&c.inb, 16384)
    mut e = buf_init(&c.out, 16384)
    mut e = buf_init(&c.blk, 1024)
    mut e = buf_init(&c.tmp, 1024)
    mut r = c
}

// The protocols: 3 HTTP/2 or HTTP/1.1, as the server chooses (ALPN), 1
// HTTP/1.1 only, 2 HTTP/2 only (also over plain TCP: with prior knowledge).
fn hc_protocols(c: *Hc, want: i64) (r: i64) {
    mut c.want = want
    mut r = 0
}

// The protocol of the connection now, or of the last one when the server
// has closed it: 1 HTTP/1.1, 2 HTTP/2, 0 before the first.
fn hc_protocol(c: *Hc) (r: i64) {
    mut r = c.proto
}

fn hc_fd(c: *Hc) (r: i64) {
    mut r = c.fd
}

// What to wait for on hc_fd: 4 room to write (connecting, or bytes to
// send), else 1 something to read.
fn hc_events(c: *Hc) (r: i64) {
    mut r = 1
    if c.state == 1 || buf_len(&c.out) > 0 { mut r = 4 }
    if c.t != 0 && tls_left(c.t) > 0 { mut r = 4 }
}

// --- requests ---

fn hc_copy(s: string) (r: string) {
    let n: i64 = str_len(s)
    let p: i64 = __malloc(n + 1)
    for i in 0..n + 1 {
        __byte_store(p, i, __byte_load(i64(s), i))
    }
    mut r = p
}

// A request (not sent yet: hc_send).
fn hc_request(c: *Hc, method: string, path: string) (r: *HcReq) {
    let q = make(HcReq)
    mut q.method = hc_copy(method)
    mut q.path = hc_copy(path)
    let e: i64 = buf_init(&q.head, 256)
    mut e = buf_init(&q.body, 64)
    mut e = buf_init(&q.rhead, 256)
    mut e = buf_init(&q.rbody, 256)
    mut r = q
}

// A header of the request (the name in lower case).
fn hc_add(q: *HcReq, name: string, value: string) {
    let e: i64 = buf_bytes(&q.head, name, str_len(name))
    mut e = buf_byte(&q.head, 0)
    mut e = buf_bytes(&q.head, value, str_len(value))
    mut e = buf_byte(&q.head, 0)
}

// true when no byte of s could end a line of a request or begin another
// field: no control character (CR, LF, tab only in a value), and in a
// method, a path or the name of a field no space either.
fn hc_plain(s: [u8], value: bool) (r: bool) {
    mut r = s.len > 0 || value
    for ch in s {
        if ch < ' ' && !(value && ch == '\t') { mut r = false }
        if ch == 127 { mut r = false }
        if ch == ' ' && !value { mut r = false }
    }
}

// true when the method, the path and the fields of the request are such
// (hc_plain): a path or a value that came from outside, "/x HTTP/1.1"
// CR LF "host: other" ..., would else be more lines of the request, or a
// second request, as the server reads it.
fn hc_request_ok(q: *HcReq) (r: bool) {
    mut r = hc_plain(str_bytes(q.method), false) && hc_plain(str_bytes(q.path), false)
    let p: [u8] = buf_view(&q.head)
    let i: i64 = 0
    while i < p.len && r {
        let s: i64 = i
        while i < p.len && p[i] != 0 {
            mut i = i + 1
        }
        let vs: i64 = i + 1
        let ve: i64 = vs
        while ve < p.len && p[ve] != 0 {
            mut ve = ve + 1
        }
        if !hc_plain(p[s..i], false) || !hc_plain(p[vs..ve], true) { mut r = false }
        mut i = ve + 1
    }
}

// The request with the body (copied; empty for none) after those that
// wait; the connection opens when there is none.  0.  A request whose
// method, path or fields have a line break or another byte that may not
// be there is not sent: it has failed at once (hc_error -5).
fn hc_send(c: *Hc, q: *HcReq, body: [u8]) (r: i64) {
    if !hc_request_ok(q) {
        mut r = hc_fail(q, -5)
        mut g_hc_err = "a request with a line break, a space or a control character in its method, its path or a field"
        return
    }
    let e: i64 = buf_add(&q.body, body)
    mut q.state = 0
    mut q.next = 0
    if c.last == 0 {
        mut c.first = q
    } else {
        mut c.last.next = q
    }
    mut c.last = q
    mut r = hc_step(c)
}

// true when the request has its answer, or failed.
fn hc_done(q: *HcReq) (r: bool) {
    mut r = q.state >= 3
}

fn hc_status(q: *HcReq) (r: i64) {
    mut r = q.status
}

// 0, an error code of HTTP/2 that the server gave (RST_STREAM), -1 the
// connection ended before the answer, -2 no connection, -3 an answer that
// is not HTTP, -4 the request was given up (hc_cancel), -5 the request
// was not sent: its method, its path or a field is not right (hc_send).
fn hc_error(q: *HcReq) (r: i64) {
    mut r = q.error
}

fn hc_body(q: *HcReq) (r: [u8]) {
    mut r = buf_view(&q.rbody)
}

// The headers of the response: each name 0 value 0.
fn hc_headers(q: *HcReq) (r: [u8]) {
    mut r = buf_view(&q.rhead)
}

// The first value of the header name (lower case) of the response, or an
// empty slice.
fn hc_get(q: *HcReq, name: string) (r: [u8]) {
    let p: [u8] = buf_view(&q.rhead)
    let n: i64 = str_len(name)
    mut r = p[0..0]
    let i: i64 = 0
    let found: bool = false
    while i < p.len && !found {
        let s: i64 = i
        while i < p.len && p[i] != 0 {
            mut i = i + 1
        }
        let vs: i64 = i + 1
        let ve: i64 = vs
        while ve < p.len && p[ve] != 0 {
            mut ve = ve + 1
        }
        if i - s == n {
            let same: bool = true
            for k in 0..n {
                if p[s + k] != str_at(name, k) { mut same = false }
            }
            if same {
                mut r = p[vs..ve]
                mut found = true
            }
        }
        mut i = ve + 1
    }
}

// The request out of the client, and its memory back (after it is done).
fn hc_free(c: *Hc, q: *HcReq) {
    let e: i64 = hc_unlink(c, q)
    buf_free(&q.head)
    buf_free(&q.body)
    buf_free(&q.rhead)
    buf_free(&q.rbody)
    str_free(q.method)
    str_free(q.path)
    free(q)
}

fn hc_unlink(c: *Hc, q: *HcReq) (r: i64) {
    mut r = 0
    let prev: *HcReq = 0
    let p: *HcReq = c.first
    while p != 0 && p != q {
        mut prev = p
        mut p = p.next
    }
    if p == q && q != 0 {
        if prev == 0 { mut c.first = q.next } else { mut prev.next = q.next }
        if c.last == q { mut c.last = prev }
        if c.cur == q { mut c.cur = 0 }
        mut q.next = 0
    }
}

// true once the status and the headers of the answer are there; its body
// (hc_body) may still grow until hc_done.  An answer that comes in pieces,
// as server-sent events do, is read this way while it comes.
fn hc_has_head(q: *HcReq) (r: bool) {
    mut r = q.hdone == 1
}

// Give a request up before its answer is whole: it has failed then
// (hc_error -4), and hc_free gives it back.  HTTP/2 resets its stream
// (CANCEL) and the connection goes on; HTTP/1.1 closes the connection
// when the request was sent on it (the next request opens a new one).
fn hc_cancel(c: *Hc, q: *HcReq) (r: i64) {
    mut r = 0
    if q.state == 1 || q.state == 2 {
        let h2: bool = c.proto == 2 && c.state >= 3
        mut r = hc_fail(q, -4)
        if h2 {
            mut r = hc2_rst(c, q.id, 8)
            mut c.open = c.open - 1
            mut r = hc_flush(c)
        } else {
            mut r = hc_close(c)
        }
        mut r = 0
    } else if q.state == 0 {
        mut r = hc_fail(q, -4)
    }
}

fn hc_fail(q: *HcReq, err: i64) (r: i64) {
    mut q.state = 4
    mut q.error = err
    mut r = 0
}

// A request again from the start (on a new connection).
fn hc_again(q: *HcReq) (r: i64) {
    mut q.state = 0
    mut q.id = 0
    mut q.sent = 0
    mut q.status = 0
    mut q.hdone = 0
    mut q.got = 0
    mut q.mode = 0
    mut q.chunk = 0
    mut q.close = 0
    mut r = buf_clear(&q.rhead)
    mut r = buf_clear(&q.rbody)
}

// --- the connection ---

fn hc_waiting(c: *Hc) (r: bool) {
    mut r = false
    let p: *HcReq = c.first
    while p != 0 {
        if p.state == 0 { mut r = true }
        mut p = p.next
    }
}

// Open a connection: the name looked up, TCP started.
fn hc_connect(c: *Hc) (r: i64) {
    mut r = -1
    let addrs: [NetIp] = make([NetIp], 8)
    let n: i64 = dns_lookup(c.host, 0, addrs)
    if n <= 0 {
        mut g_hc_err = g_dns_err
    } else {
        // the first address; the next try takes the next one
        let a: i64 = c.fails % n
        mut c.fd = net_connect(&addrs[a], c.port)
        if c.fd < 0 {
            mut g_hc_err = "no connection"
        } else {
            mut c.state = 1
            mut r = 0
        }
    }
    free(addrs)
}

// The connection is up: TLS, or the protocol at once.
fn hc_opened(c: *Hc) (r: i64) {
    mut r = 0
    mut c.reused = 0
    mut c.goaway = -1
    let e: i64 = buf_clear(&c.inb)
    mut e = buf_clear(&c.out)
    if c.cfg != 0 {
        if c.want == 3 { mut e = tls_config_protocols(c.cfg, "h2,http/1.1") }
        if c.want == 2 { mut e = tls_config_protocols(c.cfg, "h2") }
        if c.want == 1 { mut e = tls_config_protocols(c.cfg, "http/1.1") }
        mut c.t = tls_client(c.cfg, c.host)
        if c.t == 0 {
            mut r = -1
            mut g_hc_err = g_tls_err
        } else {
            mut c.state = 2
            mut e = tls_push(c.t, c.fd)
        }
    } else {
        mut c.proto = 1
        if c.want == 2 { mut c.proto = 2 }
        mut r = hc_ready(c)
    }
}

// The protocol is known: HTTP/2 begins with its preface.
fn hc_ready(c: *Hc) (r: i64) {
    mut c.state = 3
    mut c.fails = 0
    mut r = 0
    if c.proto == 2 {
        mut c.next_id = 1
        mut c.send_win = 65535
        mut c.got = 0
        mut c.peer_win = 65535
        mut c.peer_frame = 16384
        mut c.peer_streams = 100
        mut c.open = 0
        mut c.cont = 0
        if c.dec != 0 { hpack_free(c.dec) }
        mut c.dec = hpack_new(4096)
        let e: i64 = buf_bytes(&c.out, "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n", 24)
        // SETTINGS: ENABLE_PUSH 0, INITIAL_WINDOW_SIZE 1 MiB
        let s: [u8] = make([u8], 12)
        let x: i64 = hc_set(s, 0, 2, 0)
        mut x = hc_set(s, 6, 4, 1048576)
        mut e = hc2_frame(c, 4, 0, 0, s)
        free(s)
        // the connection's window to 16 MiB
        mut e = hc2_window(c, 0, 16777216 - 65535)
    }
}

fn hc_set(s: [u8], at: i64, id: i64, v: i64) (r: i64) {
    mut s[at] = u8(id >> 8)
    mut s[at + 1] = u8(id & 255)
    mut s[at + 2] = u8((v >> 24) & 255)
    mut s[at + 3] = u8((v >> 16) & 255)
    mut s[at + 4] = u8((v >> 8) & 255)
    mut s[at + 5] = u8(v & 255)
    mut r = 0
}

// The connection ended (why: 0 it closed, else the error): what was sent
// and not answered fails, or waits again when the server did not take it.
fn hc_lost(c: *Hc, opened: bool) (r: i64) {
    mut r = 0
    if c.t != 0 {
        tls_free(c.t)
        mut c.t = 0
    }
    if c.fd >= 0 { let e: i64 = net_close(c.fd) }
    mut c.fd = -1
    if !opened { mut c.fails = c.fails + 1 }
    let p: *HcReq = c.first
    while p != 0 {
        if p.state == 1 || p.state == 2 {
            if c.proto == 2 {
                if c.goaway >= 0 && p.id > c.goaway {
                    let e: i64 = hc_again(p)
                } else {
                    let e: i64 = hc_fail(p, -1)
                }
            } else {
                // HTTP/1.1: the end of the connection ends a body of mode 3
                if p.mode == 3 && p.hdone == 1 {
                    mut p.state = 3
                } else if p.status == 0 && buf_len(&p.rbody) == 0 && c.reused > 1 && p.retried == 0 {
                    let e: i64 = hc_again(p)
                    mut p.retried = 1
                } else {
                    let e: i64 = hc_fail(p, -1)
                }
            }
        }
        mut p = p.next
    }
    mut c.cur = 0
    mut c.state = 0
    // three connections in a row that did not open: what waits fails
    if c.fails >= 3 {
        mut p = c.first
        while p != 0 {
            if p.state == 0 { let e: i64 = hc_fail(p, -2) }
            mut p = p.next
        }
        mut c.fails = 0
    }
}

// Close the connection (HTTP/2: GOAWAY first); what waits stays.
fn hc_close(c: *Hc) (r: i64) {
    mut r = 0
    if c.state >= 3 && c.proto == 2 {
        let g: [u8] = make([u8], 8)
        for i in 0..8 {
            mut g[i] = 0
        }
        let e: i64 = hc2_frame(c, 7, 0, 0, g)
        mut e = hc_flush(c)
        free(g)
    }
    if c.t != 0 && c.fd >= 0 { let e: i64 = tls_close(c.t, c.fd) }
    let p: *HcReq = c.first
    while p != 0 {
        if p.state == 1 || p.state == 2 { let e: i64 = hc_fail(p, -1) }
        mut p = p.next
    }
    mut r = hc_lost(c, true)
}

// The end of a client: its connection closes, and its memory goes back.
// Its requests are given back before, each with hc_free; c must not be
// used afterwards.
fn hc_end(c: *Hc) {
    let e: i64 = hc_close(c)
    if c.dec != 0 { hpack_free(c.dec) }
    mut e = buf_free(&c.inb)
    mut e = buf_free(&c.out)
    mut e = buf_free(&c.blk)
    mut e = buf_free(&c.tmp)
    mut e = buf_free(&c.auth)
    free(c)
}

// The bytes to send go out, as far as the socket takes them.
fn hc_flush(c: *Hc) (r: i64) {
    mut r = 0
    let n: i64 = buf_len(&c.out)
    if c.t != 0 {
        if n > 0 && tls_ready(c.t) == 1 {
            mut r = tls_send(c.t, c.fd, buf_ptr(&c.out), n)
            let e: i64 = buf_clear(&c.out)
        } else {
            mut r = tls_push(c.t, c.fd)
        }
    } else if n > 0 && c.fd >= 0 {
        let k: i64 = net_send(c.fd, buf_ptr(&c.out), n)
        if k > 0 { let e: i64 = buf_drop(&c.out, k) }
        if k < 0 && net_again(k) == 0 { mut r = -1 }
    }
}

// Read what came: 1 bytes came, 0 none yet, -1 the connection ended.
fn hc_read(c: *Hc) (r: i64) {
    mut r = 0
    if c.t != 0 {
        let k: i64 = tls_recv(c.t, c.fd, &c.inb)
        if k > 0 { mut r = 1 }
        if k == 0 || k == -2 { mut r = -1 }
    } else {
        let go: bool = true
        while go {
            let e: i64 = buf_need(&c.inb, 16384)
            let k: i64 = net_recv(c.fd, buf_ptr(&c.inb) + buf_len(&c.inb), 16384)
            if k > 0 {
                mut c.inb.len = c.inb.len + k
                mut r = 1
            } else {
                mut go = false
                if k == 0 || net_again(k) == 0 { mut r = -1 }
            }
        }
    }
}

// Go on as far as it can without waiting: connect, the handshake, read
// and handle what came, send requests and bodies.  0, or -1 when the
// connection ended (it opens again when a request waits).
fn hc_step(c: *Hc) (r: i64) {
    mut r = 0
    let e: i64 = 0
    if c.state == 0 && hc_waiting(c) {
        if hc_connect(c) < 0 {
            mut e = hc_lost(c, false)
            mut r = -1
            return
        }
    }
    if c.state == 1 {
        if net_wait(c.fd, 4, 0) {
            if net_connected(c.fd) != 0 {
                mut g_hc_err = "no connection"
                mut e = hc_lost(c, false)
                mut r = -1
                return
            }
            if hc_opened(c) < 0 {
                mut e = hc_lost(c, false)
                mut r = -1
                return
            }
        }
    }
    if c.state == 2 {
        let k: i64 = tls_recv(c.t, c.fd, &c.inb)
        if tls_ready(c.t) == 1 {
            mut c.proto = 1
            if tls_alpn(c.t) == 2 { mut c.proto = 2 }
            if c.want == 2 && c.proto != 2 {
                mut g_hc_err = "the server does not speak HTTP/2"
                mut e = hc_lost(c, false)
                mut r = -1
                return
            }
            mut e = hc_ready(c)
        } else if k == 0 || k == -2 {
            mut g_hc_err = g_tls_err
            mut e = hc_lost(c, false)
            mut r = -1
            return
        }
    }
    if c.state >= 3 {
        let k: i64 = hc_read(c)
        let ok: i64 = 0
        if c.proto == 2 {
            mut ok = hc2_input(c)
            if ok == 0 { mut ok = hc2_send(c) }
        } else {
            mut ok = hc1_input(c, k < 0)
            if ok == 0 { mut ok = hc1_send(c) }
        }
        mut e = hc_flush(c)
        let ended: bool = k < 0 || ok < 0 || e < 0
        if c.proto == 2 && c.state == 4 && c.open == 0 { mut ended = true }
        if c.proto == 1 && c.cur == 0 && c.state == 4 { mut ended = true }
        if ended {
            mut e = hc_lost(c, true)
            mut r = -1
        }
    }
}

// Wait up to ms milliseconds for the connection (poll; it holds the
// thread) and go on: false when nothing was there to wait for or the time
// ran out.
fn hc_wait(c: *Hc, ms: i64) (r: bool) {
    let e: i64 = hc_step(c)
    mut r = c.fd >= 0
    if r {
        mut r = net_wait(c.fd, hc_events(c), ms)
        mut e = hc_step(c)
        // a connection that ended is opened again on the next turn
        if c.fd < 0 && hc_waiting(c) { mut r = true }
    }
}

// --- HTTP/2 ---

fn hc2_frame(c: *Hc, kind: i64, flags: i64, stream: i64, p: [u8]) (r: i64) {
    let h: [u8] = make([u8], 9)
    mut h[0] = u8((p.len >> 16) & 255)
    mut h[1] = u8((p.len >> 8) & 255)
    mut h[2] = u8(p.len & 255)
    mut h[3] = u8(kind)
    mut h[4] = u8(flags)
    mut h[5] = u8((stream >> 24) & 127)
    mut h[6] = u8((stream >> 16) & 255)
    mut h[7] = u8((stream >> 8) & 255)
    mut h[8] = u8(stream & 255)
    mut r = buf_add(&c.out, h)
    mut r = buf_add(&c.out, p)
    free(h)
}

// WINDOW_UPDATE of n for the stream (0 the connection).
fn hc2_window(c: *Hc, stream: i64, n: i64) (r: i64) {
    let w: [u8] = make([u8], 4)
    mut w[0] = u8((n >> 24) & 127)
    mut w[1] = u8((n >> 16) & 255)
    mut w[2] = u8((n >> 8) & 255)
    mut w[3] = u8(n & 255)
    mut r = hc2_frame(c, 8, 0, stream, w)
    free(w)
}

fn hc2_rst(c: *Hc, stream: i64, code: i64) (r: i64) {
    let w: [u8] = make([u8], 4)
    mut w[0] = u8((code >> 24) & 255)
    mut w[1] = u8((code >> 16) & 255)
    mut w[2] = u8((code >> 8) & 255)
    mut w[3] = u8(code & 255)
    mut r = hc2_frame(c, 3, 0, stream, w)
    free(w)
}

// An error of the connection: GOAWAY with the code, then its end.  -1.
fn hc2_error(c: *Hc, code: i64, why: string) (r: i64) {
    let g: [u8] = make([u8], 8)
    for i in 0..8 {
        mut g[i] = 0
    }
    mut g[7] = u8(code)
    let e: i64 = hc2_frame(c, 7, 0, 0, g)
    free(g)
    mut g_hc_err = why
    mut r = -1
}

// A PING of the client; hc_pings counts the answers.
fn hc_ping(c: *Hc) (r: i64) {
    mut r = -1
    if c.state >= 3 && c.proto == 2 {
        let p: [u8] = make([u8], 8)
        for i in 0..8 {
            mut p[i] = u8(i + 1)
        }
        mut r = hc2_frame(c, 6, 0, 0, p)
        free(p)
        mut r = hc_flush(c)
    }
}

fn hc_pings(c: *Hc) (r: i64) {
    mut r = c.pings
}

fn hc2_req(c: *Hc, id: i64) (r: *HcReq) {
    mut r = 0
    let p: *HcReq = c.first
    while p != 0 && r == 0 {
        if p.id == id && (p.state == 1 || p.state == 2) { mut r = p }
        mut p = p.next
    }
}

fn hc_u32(p: [u8], at: i64) (r: i64) {
    mut r = (p[at] << 24) | (p[at + 1] << 16) | (p[at + 2] << 8) | p[at + 3]
}

// The frames that came: 0, or -1 for an error of the connection.
fn hc2_input(c: *Hc) (r: i64) {
    mut r = 0
    let go: bool = true
    while go && r == 0 {
        let b: [u8] = buf_view(&c.inb)
        if b.len < 9 {
            mut go = false
        } else {
            let len: i64 = (b[0] << 16) | (b[1] << 8) | b[2]
            if len > 16384 {
                mut r = hc2_error(c, 6, "a frame of HTTP/2 larger than the client takes")
            } else if b.len < 9 + len {
                mut go = false
            } else {
                let kind: i64 = b[3]
                let flags: i64 = b[4]
                let stream: i64 = hc_u32(b, 5) & 2147483647
                mut r = hc2_frame_in(c, kind, flags, stream, b[9..9 + len])
                let e: i64 = buf_drop(&c.inb, 9 + len)
            }
        }
    }
}

// One frame of the server.
fn hc2_frame_in(c: *Hc, kind: i64, flags: i64, stream: i64, p: [u8]) (r: i64) {
    mut r = 0
    let e: i64 = 0
    // a header block that goes on takes CONTINUATION of its stream only
    if c.cont != 0 && (kind != 9 || stream != c.cont) {
        mut r = hc2_error(c, 1, "a frame inside a header block")
        return
    }
    if kind == 0 {
        mut r = hc2_data(c, flags, stream, p)
    }
    if kind == 1 || kind == 9 {
        if stream == 0 || (kind == 9 && c.cont == 0) {
            mut r = hc2_error(c, 1, "headers on stream 0, or CONTINUATION alone")
            return
        }
        let q: [u8] = p
        if kind == 1 {
            // PADDED, PRIORITY
            let pad: i64 = 0
            let at: i64 = 0
            if (flags & 8) != 0 {
                if q.len < 1 {
                    mut r = hc2_error(c, 1, "a frame cut short")
                    return
                }
                mut pad = q[0]
                mut at = 1
            }
            if (flags & 32) != 0 { mut at = at + 5 }
            if at + pad > q.len {
                mut r = hc2_error(c, 1, "a frame cut short")
                return
            }
            mut q = q[at..q.len - pad]
            mut e = buf_clear(&c.blk)
            mut c.cont_end = flags & 1
        }
        // a header block goes on in as many CONTINUATION frames as the
        // server likes: not without an end
        if buf_len(&c.blk) + q.len > HC_BLOCK_MAX {
            mut r = hc2_error(c, 11, "a header block larger than the client takes")
            return
        }
        mut e = buf_add(&c.blk, q)
        if (flags & 4) == 0 {
            mut c.cont = stream
        } else {
            mut c.cont = 0
            mut r = hc2_headers(c, stream, c.cont_end)
        }
    }
    if kind == 3 {
        if stream == 0 || p.len != 4 {
            mut r = hc2_error(c, 1, "RST_STREAM that is not right")
            return
        }
        let q: *HcReq = hc2_req(c, stream)
        if q != 0 {
            mut c.open = c.open - 1
            let code: i64 = hc_u32(p, 0)
            // REFUSED_STREAM: the server did nothing with it
            if code == 7 { mut e = hc_again(q) } else { mut e = hc_fail(q, code) }
        }
    }
    if kind == 4 {
        if stream != 0 {
            mut r = hc2_error(c, 1, "SETTINGS on a stream")
            return
        }
        if (flags & 1) == 0 {
            if p.len % 6 != 0 {
                mut r = hc2_error(c, 6, "SETTINGS of a length that is not right")
                return
            }
            let i: i64 = 0
            while i < p.len && r == 0 {
                let id: i64 = (p[i] << 8) | p[i + 1]
                let v: i64 = hc_u32(p, i + 2)
                if id == 3 { mut c.peer_streams = v }
                if id == 4 {
                    if v > 2147483647 {
                        mut r = hc2_error(c, 3, "a window too large")
                    } else {
                        // the windows of the streams change by as much
                        let d: i64 = v - c.peer_win
                        let s: *HcReq = c.first
                        while s != 0 {
                            if s.state == 1 { mut s.send_win = s.send_win + d }
                            mut s = s.next
                        }
                        mut c.peer_win = v
                    }
                }
                if id == 5 {
                    if v < 16384 || v > 16777215 {
                        mut r = hc2_error(c, 1, "a frame size that is not right")
                    } else {
                        mut c.peer_frame = v
                    }
                }
                mut i = i + 6
            }
            mut e = hc2_frame(c, 4, 1, 0, p[0..0])
        }
    }
    if kind == 5 {
        mut r = hc2_error(c, 1, "a push that was not wanted")
    }
    if kind == 6 {
        if stream != 0 || p.len != 8 {
            mut r = hc2_error(c, 1, "PING that is not right")
            return
        }
        if (flags & 1) == 0 {
            mut e = hc2_frame(c, 6, 1, 0, p)
        } else {
            mut c.pings = c.pings + 1
        }
    }
    if kind == 7 {
        if stream != 0 || p.len < 8 {
            mut r = hc2_error(c, 1, "GOAWAY that is not right")
            return
        }
        mut c.goaway = hc_u32(p, 0) & 2147483647
        mut c.state = 4
        // the streams it did not take wait for the next connection
        let s: *HcReq = c.first
        while s != 0 {
            if (s.state == 1 || s.state == 2) && s.id > c.goaway {
                mut e = hc_again(s)
                mut c.open = c.open - 1
            }
            mut s = s.next
        }
    }
    if kind == 8 {
        if p.len != 4 {
            mut r = hc2_error(c, 6, "WINDOW_UPDATE of a length that is not right")
            return
        }
        let n: i64 = hc_u32(p, 0) & 2147483647
        if stream == 0 {
            if n == 0 {
                mut r = hc2_error(c, 1, "WINDOW_UPDATE of 0")
                return
            }
            mut c.send_win = c.send_win + n
        } else {
            let q: *HcReq = hc2_req(c, stream)
            if q != 0 {
                if n == 0 {
                    mut e = hc2_rst(c, stream, 1)
                    mut e = hc_fail(q, 1)
                    mut c.open = c.open - 1
                } else {
                    mut q.send_win = q.send_win + n
                }
            }
        }
    }
}

// A whole header block for the stream (end: END_STREAM).
fn hc2_headers(c: *Hc, stream: i64, end: i64) (r: i64) {
    mut r = 0
    let e: i64 = buf_clear(&c.tmp)
    // decoded whatever the stream, so that the table stays the same
    if hpack_decode(c.dec, buf_view(&c.blk), &c.tmp) != 0 {
        mut r = hc2_error(c, 9, "a header block of HPACK that is not right")
        return
    }
    if stream % 2 == 0 || stream >= c.next_id {
        mut r = hc2_error(c, 1, "headers on a stream the client did not open")
        return
    }
    let q: *HcReq = hc2_req(c, stream)
    if q == 0 { return }
    let f: [u8] = buf_view(&c.tmp)
    // :status first in a response; 1xx: more headers come
    let status: i64 = 0
    let i: i64 = 0
    let bad: bool = false
    while i < f.len {
        let s: i64 = i
        while i < f.len && f[i] != 0 {
            mut i = i + 1
        }
        let vs: i64 = i + 1
        let ve: i64 = vs
        while ve < f.len && f[ve] != 0 {
            mut ve = ve + 1
        }
        let name: [u8] = f[s..i]
        if name.len > 0 && name[0] == ':' {
            if q.hdone == 0 && name.len == 7 && name[1] == 's' && ve - vs == 3 {
                mut status = (f[vs] - '0') * 100 + (f[vs + 1] - '0') * 10 + f[vs + 2] - '0'
            } else {
                mut bad = true
            }
        } else if status >= 200 || q.hdone == 1 {
            mut e = buf_add(&q.rhead, f[s..ve + 1])
        }
        mut i = ve + 1
    }
    if q.hdone == 0 {
        if status < 100 || status > 999 { mut bad = true }
        if status >= 200 {
            mut q.status = status
            mut q.hdone = 1
        }
    }
    if bad {
        mut e = hc2_rst(c, stream, 1)
        mut e = hc_fail(q, -3)
        mut c.open = c.open - 1
        return
    }
    if end == 1 {
        if q.hdone == 0 {
            mut e = hc_fail(q, -3)
        } else {
            mut q.state = 3
        }
        mut c.open = c.open - 1
    }
}

// DATA of the stream.
fn hc2_data(c: *Hc, flags: i64, stream: i64, p: [u8]) (r: i64) {
    mut r = 0
    let e: i64 = 0
    if stream == 0 {
        mut r = hc2_error(c, 1, "DATA on stream 0")
        return
    }
    // the connection's window counts every byte, also the padding
    mut c.got = c.got + p.len
    if c.got >= 8388608 {
        mut e = hc2_window(c, 0, c.got)
        mut c.got = 0
    }
    let q: [u8] = p
    if (flags & 8) != 0 {
        if q.len < 1 || q[0] >= q.len {
            mut r = hc2_error(c, 1, "padding that is not right")
            return
        }
        mut q = q[1..q.len - q[0]]
    }
    let s: *HcReq = hc2_req(c, stream)
    if s == 0 { return }
    if s.hdone == 0 {
        mut e = hc2_rst(c, stream, 1)
        mut e = hc_fail(s, -3)
        mut c.open = c.open - 1
        return
    }
    mut e = buf_add(&s.rbody, q)
    mut s.got = s.got + p.len
    if (flags & 1) != 0 {
        mut s.state = 3
        mut c.open = c.open - 1
    } else if s.got >= 524288 {
        mut e = hc2_window(c, stream, s.got)
        mut s.got = 0
    }
}

// The pseudo-headers and headers of a request as a header block into b.
fn hc2_block(c: *Hc, q: *HcReq, b: *Buf) (r: i64) {
    mut r = buf_clear(b)
    mut r = hpack_put(b, str_bytes(":method"), str_bytes(q.method), false)
    if c.cfg != 0 {
        mut r = hpack_put(b, str_bytes(":scheme"), str_bytes("https"), false)
    } else {
        mut r = hpack_put(b, str_bytes(":scheme"), str_bytes("http"), false)
    }
    mut r = hpack_put(b, str_bytes(":authority"), hc_authority(c), false)
    mut r = hpack_put(b, str_bytes(":path"), str_bytes(q.path), false)
    let p: [u8] = buf_view(&q.head)
    let i: i64 = 0
    let has_length: bool = false
    while i < p.len {
        let s: i64 = i
        while i < p.len && p[i] != 0 {
            mut i = i + 1
        }
        let vs: i64 = i + 1
        let ve: i64 = vs
        while ve < p.len && p[ve] != 0 {
            mut ve = ve + 1
        }
        let name: [u8] = p[s..i]
        // a token is never indexed
        let sens: bool = hpack_same(name, str_bytes("authorization")) || hpack_same(name, str_bytes("cookie"))
        if hpack_same(name, str_bytes("content-length")) { mut has_length = true }
        mut r = hpack_put(b, name, p[vs..ve], sens)
        mut i = ve + 1
    }
    if !has_length && buf_len(&q.body) > 0 {
        let len: string = str_of_int(buf_len(&q.body))
        mut r = hpack_put(b, str_bytes("content-length"), str_bytes(len), false)
        str_free(len)
    }
}

// host, or host:port when the port is not that of the scheme: written
// once into c.auth, for every request of the client.
fn hc_authority(c: *Hc) (r: [u8]) {
    if buf_len(&c.auth) == 0 {
        let std: i64 = 443
        if c.cfg == 0 { mut std = 80 }
        let e: i64 = buf_str(&c.auth, c.host)
        if c.port != std {
            mut e = buf_byte(&c.auth, ':')
            mut e = buf_num(&c.auth, c.port)
        }
    }
    mut r = buf_view(&c.auth)
}

// Start the requests that wait, and send bodies as the windows allow.
fn hc2_send(c: *Hc) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let q: *HcReq = c.first
    while q != 0 {
        if q.state == 0 && c.state == 3 && c.open < c.peer_streams && c.next_id < 2147483647 {
            mut q.id = c.next_id
            mut c.next_id = c.next_id + 2
            mut q.send_win = c.peer_win
            mut q.state = 1
            mut c.open = c.open + 1
            mut e = hc2_block(c, q, &c.blk)
            let blk: [u8] = buf_view(&c.blk)
            let end: i64 = 0
            if buf_len(&q.body) == 0 { mut end = 1 }
            // HEADERS, then CONTINUATION for what does not fit
            let at: i64 = 0
            let first: bool = true
            while first || at < blk.len {
                let n: i64 = blk.len - at
                if n > c.peer_frame { mut n = c.peer_frame }
                let flags: i64 = 0
                if at + n == blk.len { mut flags = 4 }
                if first {
                    mut e = hc2_frame(c, 1, flags | end, q.id, blk[at..at + n])
                } else {
                    mut e = hc2_frame(c, 9, flags, q.id, blk[at..at + n])
                }
                mut at = at + n
                mut first = false
            }
            if end == 1 { mut q.state = 2 }
        }
        if q.state == 1 {
            // DATA within the windows
            let body: [u8] = buf_view(&q.body)
            let go: bool = true
            while go && q.sent < body.len {
                let n: i64 = body.len - q.sent
                if n > c.peer_frame { mut n = c.peer_frame }
                if n > c.send_win { mut n = c.send_win }
                if n > q.send_win { mut n = q.send_win }
                if n <= 0 {
                    mut go = false
                } else {
                    let flags: i64 = 0
                    if q.sent + n == body.len { mut flags = 1 }
                    mut e = hc2_frame(c, 0, flags, q.id, body[q.sent..q.sent + n])
                    mut q.sent = q.sent + n
                    mut c.send_win = c.send_win - n
                    mut q.send_win = q.send_win - n
                }
            }
            if q.sent == body.len { mut q.state = 2 }
        }
        mut q = q.next
    }
}

// --- HTTP/1.1 ---

fn hc_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// The next request that waits goes out, when none is on the connection.
fn hc1_send(c: *Hc) (r: i64) {
    mut r = 0
    if c.cur != 0 || c.state != 3 { return }
    let q: *HcReq = c.first
    while q != 0 && q.state != 0 {
        mut q = q.next
    }
    if q == 0 { return }
    let b: *Buf = &c.out
    let e: i64 = buf_bytes(b, q.method, str_len(q.method))
    mut e = buf_byte(b, ' ')
    mut e = buf_bytes(b, q.path, str_len(q.path))
    mut e = buf_add(b, str_bytes(" HTTP/1.1\r\nhost: "))
    mut e = buf_add(b, hc_authority(c))
    mut e = buf_add(b, str_bytes("\r\n"))
    let p: [u8] = buf_view(&q.head)
    let i: i64 = 0
    let has_length: bool = false
    while i < p.len {
        let s: i64 = i
        while i < p.len && p[i] != 0 {
            mut i = i + 1
        }
        let vs: i64 = i + 1
        let ve: i64 = vs
        while ve < p.len && p[ve] != 0 {
            mut ve = ve + 1
        }
        if hpack_same(p[s..i], str_bytes("content-length")) { mut has_length = true }
        mut e = buf_add(b, p[s..i])
        mut e = buf_add(b, str_bytes(": "))
        mut e = buf_add(b, p[vs..ve])
        mut e = buf_add(b, str_bytes("\r\n"))
        mut i = ve + 1
    }
    let m0: i64 = str_at(q.method, 0)
    if !has_length && (buf_len(&q.body) > 0 || m0 == 80) {
        mut e = buf_add(b, str_bytes("content-length: "))
        mut e = buf_num(b, buf_len(&q.body))
        mut e = buf_add(b, str_bytes("\r\n"))
    }
    mut e = buf_add(b, str_bytes("\r\n"))
    mut e = buf_add(b, buf_view(&q.body))
    mut q.state = 2
    mut c.cur = q
    mut c.reused = c.reused + 1
}

// The number of the hex digits in p, or -1.
fn hc_hex(p: [u8]) (r: i64) {
    mut r = -1
    let i: i64 = 0
    let v: i64 = 0
    while i < p.len && i < 15 {
        let ch: i64 = hc_lower(p[i])
        let d: i64 = -1
        if ch >= '0' && ch <= '9' { mut d = ch - '0' }
        if ch >= 'a' && ch <= 'f' { mut d = ch - 87 }
        if d < 0 {
            mut i = 99
        } else {
            mut v = v * 16 + d
            mut r = v
            mut i = i + 1
        }
    }
}

// Where "\r\n" is in p from at on, or -1.
fn hc_crlf(p: [u8], at: i64) (r: i64) {
    mut r = -1
    let i: i64 = at
    while i + 1 < p.len && r < 0 {
        if p[i] == '\r' && p[i + 1] == '\n' { mut r = i }
        mut i = i + 1
    }
}

// The head of the response at the start of inb (its end at he): the
// status and the headers of q, and how its body comes.  0, or -1.
fn hc1_head(c: *Hc, q: *HcReq, he: i64) (r: i64) {
    mut r = -1
    let p: [u8] = buf_view(&c.inb)
    let le: i64 = hc_crlf(p, 0)
    // HTTP/1.x SSS reason
    if le < 12 || p[0] != 'H' || p[1] != 'T' || p[2] != 'T' || p[3] != 'P' || p[4] != '/' || p[8] != ' ' { return }
    let status: i64 = (p[9] - '0') * 100 + (p[10] - '0') * 10 + p[11] - '0'
    if status < 100 || status > 999 { return }
    let v10: bool = p[7] == '0'
    mut r = 0
    if status < 200 {
        // 1xx: the real answer comes after it
        return
    }
    mut q.status = status
    mut q.hdone = 1
    let length: i64 = -1
    let chunked: bool = false
    let keep: bool = !v10
    let i: i64 = le + 2
    while i < he {
        let e: i64 = hc_crlf(p, i)
        let colon: i64 = i
        while colon < e && p[colon] != ':' {
            mut colon = colon + 1
        }
        if colon < e {
            let vs: i64 = colon + 1
            while vs < e && (p[vs] == ' ' || p[vs] == '\t') {
                mut vs = vs + 1
            }
            let ve: i64 = e
            while ve > vs && (p[ve - 1] == ' ' || p[ve - 1] == '\t') {
                mut ve = ve - 1
            }
            let at: i64 = buf_len(&q.rhead)
            for k in i..colon {
                let x: i64 = buf_byte(&q.rhead, hc_lower(p[k]))
            }
            let x: i64 = buf_byte(&q.rhead, 0)
            mut x = buf_add(&q.rhead, p[vs..ve])
            mut x = buf_byte(&q.rhead, 0)
            let all: [u8] = buf_view(&q.rhead)
            let name: [u8] = all[at..at + colon - i]
            let value: [u8] = p[vs..ve]
            if hpack_same(name, str_bytes("content-length")) { mut length = hc_dec(value) }
            if hpack_same(name, str_bytes("transfer-encoding")) && hc_has(value, "chunked") { mut chunked = true }
            if hpack_same(name, str_bytes("connection")) {
                if hc_has(value, "close") { mut keep = false }
                if hc_has(value, "keep-alive") { mut keep = true }
            }
        }
        mut i = e + 2
    }
    if !keep { mut q.close = 1 }
    let head: bool = str_len(q.method) == 4 && str_at(q.method, 0) == 'H'
    if head || status == 204 || status == 304 {
        mut q.mode = 0
    } else if chunked {
        mut q.mode = 2
        mut q.chunk = 0
    } else if length >= 0 {
        mut q.mode = 1
        mut q.left = length
    } else {
        mut q.mode = 3
        mut q.close = 1
    }
}

// The decimal number p, or -1.
fn hc_dec(p: [u8]) (r: i64) {
    mut r = -1
    if p.len == 0 || p.len > 15 { return }
    let ok: bool = true
    for i in 0..p.len {
        if p[i] < '0' || p[i] > '9' { mut ok = false }
    }
    if ok {
        mut r = 0
        for i in 0..p.len {
            mut r = r * 10 + p[i] - '0'
        }
    }
}

// true when the comma list p has the token w (any case).
fn hc_has(p: [u8], w: string) (r: bool) {
    let n: i64 = str_len(w)
    mut r = false
    let i: i64 = 0
    while i + n <= p.len && !r {
        let same: bool = true
        for k in 0..n {
            if hc_lower(p[i + k]) != str_at(w, k) { mut same = false }
        }
        if same { mut r = true }
        mut i = i + 1
    }
}

// What came for the request on the connection: 0, or -1 when the
// connection must end.  eof: the server closed it.
fn hc1_input(c: *Hc, eof: bool) (r: i64) {
    mut r = 0
    let q: *HcReq = c.cur
    let e: i64 = 0
    let go: bool = true
    while go && q != 0 {
        let p: [u8] = buf_view(&c.inb)
        if q.hdone == 0 {
            // the head: up to the empty line
            let he: i64 = -1
            let i: i64 = 0
            while i + 3 < p.len && he < 0 {
                if p[i] == '\r' && p[i + 1] == '\n' && p[i + 2] == '\r' && p[i + 3] == '\n' { mut he = i }
                mut i = i + 1
            }
            if he < 0 {
                mut go = false
                if p.len > 65536 {
                    mut e = hc_fail(q, -3)
                    mut c.cur = 0
                    mut r = -1
                }
            } else if hc1_head(c, q, he) < 0 {
                mut e = hc_fail(q, -3)
                mut c.cur = 0
                mut r = -1
                mut go = false
            } else {
                mut e = buf_drop(&c.inb, he + 4)
            }
        } else {
            if q.mode == 0 {
                mut q.state = 3
            }
            if q.mode == 1 {
                let n: i64 = p.len
                if n > q.left { mut n = q.left }
                mut e = buf_add(&q.rbody, p[0..n])
                mut e = buf_drop(&c.inb, n)
                mut q.left = q.left - n
                if q.left == 0 { mut q.state = 3 } else { mut go = false }
            }
            if q.mode == 3 {
                mut e = buf_add(&q.rbody, p)
                mut e = buf_clear(&c.inb)
                if eof { mut q.state = 3 }
                mut go = false
            }
            if q.mode == 2 {
                if q.chunk == 0 || q.chunk == 3 {
                    let le: i64 = hc_crlf(p, 0)
                    if le < 0 {
                        mut go = false
                    } else if q.chunk == 3 {
                        // trailers, up to an empty line
                        mut e = buf_drop(&c.inb, le + 2)
                        if le == 0 { mut q.state = 3 }
                    } else {
                        let size: i64 = hc_hex(p[0..le])
                        mut e = buf_drop(&c.inb, le + 2)
                        if size < 0 {
                            mut e = hc_fail(q, -3)
                            mut c.cur = 0
                            mut r = -1
                            mut go = false
                        } else {
                            mut q.left = size
                            mut q.chunk = 1
                            if size == 0 { mut q.chunk = 3 }
                        }
                    }
                } else if q.chunk == 1 {
                    let n: i64 = p.len
                    if n > q.left { mut n = q.left }
                    mut e = buf_add(&q.rbody, p[0..n])
                    mut e = buf_drop(&c.inb, n)
                    mut q.left = q.left - n
                    if q.left == 0 { mut q.chunk = 2 } else { mut go = false }
                } else if p.len < 2 {
                    mut go = false
                } else {
                    mut e = buf_drop(&c.inb, 2)
                    mut q.chunk = 0
                }
            }
            if q.state == 3 {
                mut c.cur = 0
                if q.close == 1 { mut c.state = 4 }
                mut go = false
            }
        }
    }
}
