// link.al: encrypted connections, and signs of life (a part of dfvmd.al)
//
// Daemons talk to each other over encrypted connections only
// (lib/secure.al); the token of the daemon that is called is the shared
// secret.  Such a connection comes to the same port as any other one: its
// first 8 bytes are those of no request.  After the handshake it carries
// the same requests and answers as HTTP, and then the frames of a graph.
//
// A connection of lib/http.al has two words more here:
//   +200 its record of lib/secure.al, 0: it is not encrypted
//   +208 its record as a link, below
//
// Each side of an encrypted connection sends something at least every
// second, if only a record without text.  A side that hears nothing for
// g_silence seconds ends the connection: the machine at the other end, or
// the network between, is gone.  A page answers the pings of WebSocket.

let g_silence: i64 = 20     // after so many seconds without a sign of life
                            // a host is lost (--silence)
let g_links: i64 = 0        // the links, a list through +0
let g_tick: i64 = 0         // 1 while link_ticks runs

// === Links ===
//
// The record of a link (80 bytes):
//   +0   the next one
//   +8   1 an encrypted connection, 2 a page, 3 a connection that is not
//        there yet, 4 no connection: a channel that gets 1 every second
//   +16  the socket
//   +24  the record of lib/secure.al, the writer to the page, the channel
//   +32  when the connection or the handshake must be done (__clock_ns)
//   +40  1 while somebody reads from it: only then silence counts
//   +48  1 when link_ticks has ended it
//   +56  a page: when something came
//   +64  when reading has stopped
//   +72  a page: when it was told that it is over (page_bye), 0: not yet

fn link_new(kind: i64, fd: i64, s: i64) (r: i64) {
    mut r = __malloc(80)
    __mem_store(r, g_links)
    __mem_store(r + 8, kind)
    __mem_store(r + 16, fd)
    __mem_store(r + 24, s)
    __mem_store(r + 32, __clock_ns() + 10000000000)
    __mem_store(r + 40, 0)
    __mem_store(r + 48, 0)
    __mem_store(r + 56, __clock_ns())
    __mem_store(r + 64, __clock_ns())
    __mem_store(r + 72, 0)
    mut g_links = r
    if g_tick == 0 {
        let pair: i64 = __alloca(16)
        if proc_pair(pair) >= 0 {
            let pid: i64 = proc_ticker(1000, proc_pair_fd(pair, 1))
            let e: i64 = net_close(proc_pair_fd(pair, 1))
            if pid < 0 {
                mut e = net_close(proc_pair_fd(pair, 0))
            } else {
                mut g_tick = 1
                mut e = spawn(g_q, __coro_create(link_ticks, proc_pair_fd(pair, 0), pid))
            }
        }
    }
}

// The link l (or 0) is not needed any more.
fn link_drop(l: i64) (r: i64) {
    mut r = 0
    if l != 0 {
        if g_links == l {
            mut g_links = __mem_load(l)
        } else {
            let h: i64 = g_links
            while h != 0 {
                if __mem_load(h) == l {
                    __mem_store(h, __mem_load(l))
                }
                mut h = __mem_load(h)
            }
        }
        mut r = __release(l, 80)
    }
}

// Where the time stands at which something came over the link l.
fn link_time(l: i64) (r: i64) {
    mut r = l + 56
    if __mem_load(l + 8) == 1 {
        mut r = __mem_load(l + 24) + 352
    }
}

// Somebody begins (1) or stops (0) to read from the link l (or 0).  The
// time in which nobody reads does not count as silence.
fn link_reads(l: i64, on: i64) (r: i64) {
    mut r = 0
    if l != 0 {
        if on != __mem_load(l + 40) {
            if on == 1 {
                let p: i64 = link_time(l)
                __mem_store(p, __mem_load(p) + __clock_ns() - __mem_load(l + 64))
            } else {
                __mem_store(l + 64, __clock_ns())
            }
            __mem_store(l + 40, on)
        }
    }
}

// Something came over the link l (or 0), which is one to a page.
fn link_heard(l: i64) (r: i64) {
    mut r = 0
    if l != 0 {
        __mem_store(l + 56, __clock_ns())
    }
}

// The page at the link l was told that it is over.  Its connection stays
// until the page has answered, for two seconds at most (link_tick).
fn link_bye(l: i64) (r: i64) {
    mut r = 0
    if __mem_load(l + 72) == 0 {
        __mem_store(l + 72, __clock_ns())
    }
}

// 1 when the page at the link l (or 0) was told that it is over.
fn link_said_bye(l: i64) (r: i64) {
    mut r = 0
    if l != 0 {
        if __mem_load(l + 72) != 0 {
            mut r = 1
        }
    }
}

// 1 when the link l (or 0) was ended because nothing came.
fn link_silent(l: i64) (r: i64) {
    mut r = 0
    if l != 0 {
        mut r = __mem_load(l + 48)
    }
}

// The link l at the time now.
fn link_tick(l: i64, now: i64) (r: i64) {
    let kind: i64 = __mem_load(l + 8)
    let s: i64 = __mem_load(l + 24)
    let fd: i64 = __mem_load(l + 16)
    let lost: i64 = 0
    let silence: i64 = g_silence * 1000000000
    mut r = 0
    if kind == 3 && now > __mem_load(l + 32) {
        mut lost = 1
    }
    if kind == 1 {
        if secure_ready(s) == 1 {
            if secure_left(s) > 0 {
                mut r = secure_push(s, fd)
            }
            // a little less than the time between two ticks
            mut r = secure_alive(s, fd, 900000000)
            if __mem_load(l + 40) == 1 && secure_silent(s) > silence {
                mut lost = 1
            }
        } else {
            if now > __mem_load(l + 32) {
                mut lost = 1
            }
        }
    }
    if kind == 2 {
        let c: i64 = __mem_load(s + 48)
        if c != 0 && now - __mem_load(l + 56) > silence / 4 {
            mut r = ws_put(c + 32, 9, view([u8], "", 0))
            mut r = writer_wake(s)
        }
        if __mem_load(l + 40) == 1 && now - __mem_load(l + 56) > silence {
            mut lost = 1
        }
        if __mem_load(l + 72) != 0 && now - __mem_load(l + 72) > 2000000000 && __mem_load(l + 48) == 0 {
            // it was told that it is over and has not answered
            __mem_store(l + 72, now)
            mut r = proc_shutdown(fd)
        }
    }
    if kind == 4 {
        mut r = __chan_send(s, 1)
    }
    if lost == 1 && __mem_load(l + 48) == 0 {
        __mem_store(l + 48, 1)
        mut r = proc_shutdown(fd)
    }
}

// Every second, as long as there are links.  pid is the process that
// writes into the other end of the socket fd.
coro link_ticks(fd: i64, pid: i64) {
    let a: i64 = __malloc(4096)
    let last: i64 = __clock_ns()
    let e: i64 = 0
    while g_links != 0 {
        mut e = __io_wait(fd, 1)
        mut e = net_recv(fd, a, 4096)
        let now: i64 = __clock_ns()
        let l: i64 = g_links
        while l != 0 {
            if now - last > 5000000000 && __mem_load(l + 40) == 1 {
                // this machine was asleep: what the others have sent in
                // the meantime was not read yet
                __mem_store(link_time(l), now)
            }
            mut e = link_tick(l, now)
            mut l = __mem_load(l)
        }
        mut last = now
    }
    mut g_tick = 0
    mut e = proc_end(pid)
    mut e = net_close(fd)
    mut e = __release(a, 4096)
}

// === Connections that may be encrypted ===
//
// http_recv, http_ready, http_send and http_close of lib/http.al for a
// connection that may be encrypted.

fn conn_recv(c: i64) (r: i64) {
    let s: i64 = __mem_load(c + 200)
    if s == 0 {
        mut r = http_recv(c)
    } else {
        let b: i64 = c + 8
        if buf_len(b) >= __mem_load(c + 176) + 65536 {
            mut r = 0 - 3
        } else {
            mut r = secure_recv(s, http_fd(c), b)
            if r == 0 - 2 && secure_refused(s) == 1 {
                // conn_ready says so
                mut r = 1
            }
            if r == 0 || r == 0 - 2 {
                __mem_store(c + 168, 1)
            }
            // http_ready may look a few bytes too far
            if r > 0 {
                if buf_room(b, 64) == 0 {
                    mut r = 0 - 2
                }
            }
        }
    }
}

// The same as http_ready.  A connection that begins as an encrypted one
// becomes one, unless the client may not come in (may is 0: -403); -401
// when it has another token.
fn conn_ready(c: i64, may: i64) (r: i64) {
    let b: i64 = c + 8
    let s: i64 = __mem_load(c + 200)
    let e: i64 = 0
    mut r = 0
    if s == 0 && buf_len(b) >= 8 {
        let is: i64 = secure_greeting(buf_ptr(b), 8)
        if is == 1 && may == 0 {
            mut r = 0 - 403
        }
        if is == 1 && may == 1 {
            mut s = i64(secure_new(0, g_token))
            if s != 0 {
                __mem_store(c + 200, s)
                __mem_store(c + 208, link_new(1, http_fd(c), s))
                mut e = buf_add(s + 296, buf_view(b))
                mut e = buf_clear(b)
                __mem_store(c + 160, 0)
                mut e = secure_read(s, http_fd(c), b)
            }
        }
    }
    if s != 0 {
        if secure_refused(s) == 1 {
            // the answer is not encrypted: there is no common secret
            mut e = conn_plain(c)
            mut e = buf_clear(b)
            mut r = 0 - 401
        }
    }
    if r == 0 {
        mut r = http_ready(c)
    }
}

fn conn_plain(c: i64) (r: i64) {
    mut r = link_drop(__mem_load(c + 208))
    mut r = secure_free(__mem_load(c + 200))
    __mem_store(c + 200, 0)
    __mem_store(c + 208, 0)
}

fn conn_send(c: i64) (r: i64) {
    let s: i64 = __mem_load(c + 200)
    if s == 0 {
        mut r = http_send(c)
    } else {
        let b: i64 = c + 32
        let at: i64 = __mem_load(c + 56)
        let e: i64 = 1
        mut r = secure_push(s, http_fd(c))
        while r == 1 && at < buf_len(b) {
            mut e = secure_send(s, http_fd(c), buf_ptr(b) + at, buf_len(b) - at)
            if e > 0 {
                mut at = at + e
            } else {
                mut r = e + 1
            }
        }
        if at == buf_len(b) {
            mut e = buf_clear(b)
            mut at = 0
            if secure_left(s) > 0 && r == 1 {
                mut r = 0
            }
        }
        __mem_store(c + 56, at)
        if r < 0 || __mem_load(c + 168) == 2 {
            __mem_store(c + 168, 2)
            mut r = 0 - 1
        }
    }
}

fn conn_close(c: i64) (r: i64) {
    mut r = conn_plain(c)
    mut r = http_close(c)
}
