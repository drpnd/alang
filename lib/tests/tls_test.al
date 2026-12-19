// lib/tests/tls_test.al PORT CHAIN KEY [CHAIN KEY] [classical]: an HTTPS
// server of
// lib/http.al over lib/tls.al for lib/tests/tls_check.py, one coroutine
// per connection:
//   GET /hello     "hello over TLS\n"
//   GET /info      the group of the key exchange and the signature scheme
//                  in hex, the ALPN, and the cipher suite in hex
//   POST /echo     the body back
//   GET /ws        a WebSocket that sends every message back
//   GET /quit      ends the server after the response
// and 404 for anything else.  classical 0: only post-quantum groups.

import "lib/tls.al"
import "lib/ws.al"

let g_quit: i64 = 0
let g_sfd: i64 = 0
let g_cfg: *TlsConfig = 0

fn send_all(c: *Http) (r: i64) {
    let e: i64 = 0
    while http_send(c) == 0 {
        mut e = __io_wait(http_fd(c), 4)
    }
    mut r = 0
}

coro conn(c: *Http) (r: stream<i32>) {
    let fd: i64 = http_fd(c)
    let t: *Tls = c.via
    let go: i64 = 1
    let k: i64 = 0
    let e: i64 = 0
    let n: i64 = 0
    while go == 1 {
        mut k = http_ready(c)
        while k == 0 {
            mut e = __io_wait(fd, 1)
            mut n = http_recv(c)
            if n == 0 || n == 0 - 2 {
                mut k = 0 - 1
            } else {
                if n == 0 - 3 { mut k = 0 - 413 } else { mut k = http_ready(c) }
            }
        }
        if k == 0 - 1 {
            mut go = 0
        } else {
            if k < 0 {
                mut e = http_respond(c, 0 - k, "text/plain", view([u8], "error\n", 6), 0)
            } else {
                let path: [u8] = http_path(c)
                let p: i64 = path.ptr
                if http_method_is(c, "GET") == 1 && http_same(p, path.len, "/hello") == 1 {
                    mut e = http_respond(c, 200, "text/plain", view([u8], "hello over TLS\n", 15), 0)
                } else {
                if http_method_is(c, "GET") == 1 && http_same(p, path.len, "/info") == 1 {
                    let b = http_scratch(c)
                    mut e = buf_clear(b)
                    mut e = buf_str(b, "group ")
                    mut e = buf_hex(b, tls_group(t), 4)
                    mut e = buf_str(b, " sig ")
                    mut e = buf_hex(b, tls_sig(t), 4)
                    mut e = buf_str(b, " alpn ")
                    mut e = buf_num(b, tls_alpn(t))
                    mut e = buf_str(b, " suite ")
                    mut e = buf_hex(b, tls_suite(t), 4)
                    mut e = buf_str(b, "\n")
                    mut e = http_respond(c, 200, "text/plain", buf_view(b), 0)
                } else {
                if http_method_is(c, "POST") == 1 && http_same(p, path.len, "/echo") == 1 {
                    mut e = http_respond(c, 200, "application/octet-stream", http_body(c), 0)
                } else {
                if http_same(p, path.len, "/ws") == 1 && ws_asked(c) == 1 {
                    mut e = ws_accept(c)
                    mut e = http_next(c)
                    mut e = send_all(c)
                    // the WebSocket: every message back, until the end
                    let ws: i64 = 1
                    while ws == 1 {
                        let m: i64 = ws_take(&c.got, 1 << 20)
                        if m == 0 {
                            mut e = __io_wait(fd, 1)
                            mut n = http_recv(c)
                            if n == 0 || n == 0 - 2 || n == 0 - 3 { mut ws = 0 }
                        } else {
                            if m < 0 || m == 8 {
                                mut ws = 0
                            } else {
                                if m == 1 || m == 2 {
                                    mut e = ws_put(&c.out, m, view([u8], buf_ptr(&c.got) + g_ws_at, g_ws_len))
                                }
                                mut e = ws_drop(&c.got)
                                mut e = send_all(c)
                            }
                        }
                    }
                    mut go = 0
                } else {
                if http_same(p, path.len, "/quit") == 1 {
                    mut e = http_respond(c, 200, "text/plain", view([u8], "bye\n", 4), 0)
                    mut g_quit = 1
                } else {
                    mut e = http_respond(c, 404, "text/plain", view([u8], "not found\n", 10), 0)
                }
                }
                }
                }
                }
            }
            if go == 1 {
                mut e = send_all(c)
                if http_keep(c) == 0 || http_broken(c) == 1 || g_quit == 1 { mut go = 0 }
                mut e = http_next(c)
            }
        }
    }
    mut e = http_close(c)
    if g_quit == 1 && g_sfd > 0 {
        mut e = net_close(g_sfd)
        mut g_sfd = 0
    }
    yield 0
}

coro listener(q: i64, sfd: i64) (r: stream<i32>) {
    let e: i64 = 0
    let fd: i64 = 0
    let c: *Http = 0
    while g_quit == 0 {
        mut e = __io_wait(sfd, 1)
        mut fd = net_accept(sfd)
        while fd >= 0 {
            mut c = http_open(fd, 1 << 20)
            if c == 0 {
                mut e = net_close(fd)
            } else {
                mut e = tls_http(c, tls_new(g_cfg))
                __sched_spawn(q, __coro_create(conn, c))
            }
            mut fd = net_accept(sfd)
        }
    }
    yield 0
}

fn atoi(s: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while __byte_load(s, i) != 0 {
        mut r = r * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
}

fn main(argc: i64, argv: i64) (r: i64) {
    let port: i64 = atoi(__mem_load(argv + 8))
    mut g_cfg = tls_config()
    // a certificate chain and its key, or two (ECDSA and ML-DSA-65)
    let i: i64 = 2
    while i + 1 < argc {
        if tls_config_files(g_cfg, __mem_load(argv + i * 8), __mem_load(argv + i * 8 + 8)) == 0 {
            __print_str_ln(g_tls_err)
            mut r = 2
            return
        }
        mut i = i + 2
    }
    if i < argc { let e: i64 = tls_classical(g_cfg, atoi(__mem_load(argv + i * 8))) }
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), port, 128)
    if sfd < 0 {
        println(g_net_step)
        mut r = 1
    } else {
        let q: i64 = __sched_create()
        mut g_sfd = sfd
        __sched_spawn(q, __coro_create(listener, q, sfd))
        __sched_run(q)
        mut r = 0
    }
}
