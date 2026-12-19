// lib/tests/http_test.al PORT: an HTTP server of lib/http.al for the
// tests of lib/tests/http_check.py, one coroutine per connection:
//   GET /hello     "hello\n"
//   POST /echo     the body back
//   GET /stream    five chunks, the coroutine yields between them
//   GET /quit      ends the server after the response
// and 404 for anything else.  Requests may have 64 KiB at most.

import "lib/http.al"

let g_quit: i64 = 0
let g_sfd: i64 = 0

// Send all that waits; 0 when the connection broke.
coro conn(c: *Http) (r: stream<i32>) {
    let fd: i64 = http_fd(c)
    let go: i64 = 1
    let k: i64 = 0
    let e: i64 = 0
    let n: i64 = 0
    while go == 1 {
        mut k = http_ready(c)
        while k == 0 {
            // what waits to be sent first ("100 Continue")
            while http_send(c) == 0 {
                mut e = __io_wait(fd, 4)
            }
            mut e = __io_wait(fd, 1)
            mut n = http_recv(c)
            if n == 0 || n == 0 - 2 {
                mut k = 0 - 1
            } else {
                if n == 0 - 3 {
                    mut k = 0 - 413
                } else {
                    mut k = http_ready(c)
                }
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
                // /cors/0, /cors/1, /cors/2: the answer says to pages what
                // http_cors says, then the connection is as before
                if http_method_is(c, "GET") == 1 && path.len == 7 && http_same(p, 6, "/cors/") == 1 {
                    mut e = http_cors(c, __byte_load(p, 6) - '0')
                    mut e = http_respond(c, 200, "text/plain", view([u8], "cors\n", 5), 0)
                    mut e = http_cors(c, 0)
                } else {
                if http_method_is(c, "GET") == 1 && http_same(p, path.len, "/hello") == 1 {
                    mut e = http_respond(c, 200, "text/plain", view([u8], "hello\n", 6), 0)
                } else {
                    if http_method_is(c, "POST") == 1 && http_same(p, path.len, "/echo") == 1 {
                        mut e = http_respond(c, 200, "application/octet-stream", http_body(c), 0)
                    } else {
                        if http_method_is(c, "GET") == 1 && http_same(p, path.len, "/stream") == 1 {
                            mut e = http_head(c, 200, "text/event-stream", 0 - 1, "Cache-Control: no-cache\r\n")
                            let i: i64 = 0
                            while i < 5 {
                                let b = http_scratch(c)
                                mut e = buf_clear(b)
                                mut e = buf_str(b, "data: chunk ")
                                mut e = buf_num(b, i)
                                mut e = buf_str(b, "\n\n")
                                mut e = http_chunk(c, buf_view(b))
                                while http_send(c) == 0 {
                                    mut e = __io_wait(fd, 4)
                                }
                                yield 0
                                mut i = i + 1
                            }
                            mut e = http_chunk_end(c)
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
            while http_send(c) == 0 {
                mut e = __io_wait(fd, 4)
            }
            if http_keep(c) == 0 || http_broken(c) == 1 || g_quit == 1 {
                mut go = 0
            }
            mut e = http_next(c)
        }
    }
    mut e = http_close(c)
    if g_quit == 1 && g_sfd > 0 {
        // the listener waits for the socket: closed, poll finds it gone
        // (POLLNVAL) and the listener sees g_quit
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
            mut c = http_open(fd, 65536)
            if c == 0 {
                mut e = net_close(fd)
            } else {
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
