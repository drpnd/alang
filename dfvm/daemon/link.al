// link.al: encrypted connections, and signs of life (a part of dfvmd.al)
//
// Daemons talk to each other over encrypted connections only
// (lib/secure.al); the token of the daemon that is called is the shared
// secret.  Such a connection comes to the same port as any other one: its
// first 8 bytes are those of no request.  After the handshake it carries
// the same requests and answers as HTTP, and then the frames of a graph.
//
// A connection of lib/http.al has two words more here:
//   mine  its record of lib/secure.al, 0: it is not encrypted (conn_secure)
//   mine2 its record as a link, below (conn_link)
//
// Each side of an encrypted connection sends something at least every
// second, if only a record without text.  A side that hears nothing for
// g_silence seconds ends the connection: the machine at the other end, or
// the network between, is gone.  A page answers the pings of WebSocket.
//
// The same clock ends a connection whose request does not come in time
// (g_read): its head within g_read seconds from when the daemon waits for
// it, and its body without a pause that long.

let g_silence: i64 = 20     // after so many seconds without a sign of life
                            // a host is lost (--silence)
let g_links: *Link = 0      // the links, a list through next
let g_tick: i64 = 0         // 1 while link_ticks runs
let g_read: i64 = 10        // the seconds in which a request must come (--read)

// The client of a connection.
struct Peer {
    ip: NetIp,          // its address
    may: i64,           // 1 when the access list lets it in
    counted: i64        // 1 while it counts for the limit of its address
}

// === Links ===

struct Link {
    next: *Link,
    kind: i64,          // 1 an encrypted connection, 2 a page, 3 a
                        // connection that is not there yet, 4 no
                        // connection: a channel that gets 1 every second,
                        // 5 a connection that waits for a request
    fd: i64,            // the socket
    s: i64,             // the record of lib/secure.al, the writer to the
                        // page, the channel
    due: i64,           // when the connection or the handshake must be done
                        // (__clock_ns); 5: when the request must be in, or
                        // its body go on
    reads: i64,         // 1 while somebody reads from it: only then silence
                        // counts; 5: while it waits for a request
    ended: i64,         // 1 when link_ticks has ended it
    heard: i64,         // a page: when something came
    stopped: i64,       // when reading has stopped
    bye: i64,           // a page: when it was told that it is over
                        // (page_bye), 0: not yet
    ov: i64,            // a node of an overlay network (net.al): 1 its
                        // hello is to come, 2 it has shown who it is, 3
                        // it has not; 0 no such node
    hello_sent: i64,    // 1 when this daemon has sent its hello
    peer: *OvPeer       // with 2: the node
}

fn link_new(kind: i64, fd: i64, s: i64) (r: *Link) {
    mut r = make(Link)
    mut r.next = g_links
    mut r.kind = kind
    mut r.fd = fd
    mut r.s = s
    mut r.due = __clock_ns() + 10000000000
    mut r.heard = __clock_ns()
    mut r.stopped = __clock_ns()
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
fn link_drop(l: *Link) (r: i64) {
    mut r = 0
    if l != 0 {
        if l.peer != 0 {
            ov_peer_free(l.peer)
            mut l.peer = 0
        }
        if g_links == l {
            mut g_links = l.next
        } else {
            let h = g_links
            while h != 0 {
                if h.next == l {
                    mut h.next = l.next
                }
                mut h = h.next
            }
        }
        free(l)
    }
}

// When something came over the link l last.
fn link_came(l: *Link) (r: i64) {
    mut r = l.heard
    if l.kind == 1 {
        let s: *Secure = l.s
        mut r = s.last_in
    }
}

fn link_set_came(l: *Link, t: i64) (r: i64) {
    if l.kind == 1 {
        let s: *Secure = l.s
        mut s.last_in = t
    } else {
        mut l.heard = t
    }
    mut r = 0
}

// Somebody begins (1) or stops (0) to read from the link l (or 0).  The
// time in which nobody reads does not count as silence.
fn link_reads(l: *Link, on: i64) (r: i64) {
    mut r = 0
    if l != 0 {
        if on != l.reads {
            if on == 1 {
                mut r = link_set_came(l, link_came(l) + __clock_ns() - l.stopped)
            } else {
                mut l.stopped = __clock_ns()
            }
            mut l.reads = on
        }
    }
}

// The link l, of a connection that waits for a request, waits (on 1) for
// the next g_read seconds, or no more (0).
fn link_wait(l: *Link, on: i64) (r: i64) {
    mut l.due = __clock_ns() + g_read * 1000000000
    mut l.reads = on
    mut r = 0
}

// Something came over the link l (or 0), which is one to a page.
fn link_heard(l: *Link) (r: i64) {
    mut r = 0
    if l != 0 {
        mut l.heard = __clock_ns()
    }
}

// The page at the link l was told that it is over.  Its connection stays
// until the page has answered, for two seconds at most (link_tick).
fn link_bye(l: *Link) (r: i64) {
    mut r = 0
    if l.bye == 0 {
        mut l.bye = __clock_ns()
    }
}

// 1 when the page at the link l (or 0) was told that it is over.
fn link_said_bye(l: *Link) (r: i64) {
    mut r = 0
    if l != 0 {
        if l.bye != 0 {
            mut r = 1
        }
    }
}

// 1 when the link l (or 0) was ended because nothing came.
fn link_silent(l: *Link) (r: i64) {
    mut r = 0
    if l != 0 {
        mut r = l.ended
    }
}

// The link l at the time now.
fn link_tick(l: *Link, now: i64) (r: i64) {
    let kind: i64 = l.kind
    let s: i64 = l.s
    let fd: i64 = l.fd
    let lost: i64 = 0
    let silence: i64 = g_silence * 1000000000
    mut r = 0
    if kind == 3 && now > l.due {
        mut lost = 1
    }
    if kind == 1 {
        if secure_ready(s) == 1 {
            if secure_left(s) > 0 {
                mut r = secure_push(s, fd)
            }
            // a little less than the time between two ticks
            mut r = secure_alive(s, fd, 900000000)
            if l.reads == 1 && secure_silent(s) > silence {
                mut lost = 1
            }
            // a node of the network whose certificate has ended, and that
            // the map does not renew, or that is denied
            if l.ov == 2 && ov_still(g_ov, l.peer, now_s()) == false {
                mut lost = 1
            }
        } else if now > l.due {
            mut lost = 1
        }
    }
    if kind == 2 {
        let c: i64 = __mem_load(s + 48)
        if c != 0 && now - l.heard > silence / 4 {
            mut r = ws_put(c + 32, 9, view([u8], "", 0))
            mut r = writer_wake(s)
        }
        if l.reads == 1 && now - l.heard > silence {
            mut lost = 1
        }
        if l.bye != 0 && now - l.bye > 2000000000 && l.ended == 0 {
            // it was told that it is over and has not answered
            mut l.bye = now
            mut r = proc_shutdown(fd)
        }
    }
    if kind == 4 {
        mut r = __chan_send(s, 1)
    }
    if kind == 5 && l.reads == 1 && now > l.due {
        mut lost = 1
    }
    if lost == 1 && l.ended == 0 {
        mut l.ended = 1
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
        mut e = io_wait_read(fd)
        mut e = net_recv(fd, a, 4096)
        let now: i64 = __clock_ns()
        let l = g_links
        while l != 0 {
            if now - last > 5000000000 && l.reads == 1 {
                // this machine was asleep: what the others have sent in
                // the meantime was not read yet
                mut e = link_set_came(l, now)
            }
            mut e = link_tick(l, now)
            mut l = l.next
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

fn conn_recv(c: *Http) (r: i64) {
    let s: i64 = conn_secure(c)
    if s == 0 {
        mut r = http_recv(c)
    } else {
        let b: *Buf = &c.got
        if buf_len(b) >= c.max + 65536 {
            mut r = -3
        } else {
            mut r = secure_recv(s, http_fd(c), b)
            if r == -2 && secure_refused(s) == 1 {
                // conn_ready says so
                mut r = 1
            }
            if r == 0 || r == -2 {
                mut c.broken = 1
            }
            // http_ready may look a few bytes too far
            if r > 0 {
                if buf_room(b, 64) == 0 {
                    mut r = -2
                }
            }
        }
    }
}

// The same as http_ready.  A connection that begins as an encrypted one
// becomes one, unless the client may not come in (may is 0: -403); -401
// when it has another token.
fn conn_ready(c: *Http, may: i64) (r: i64) {
    let b: *Buf = &c.got
    let s: i64 = conn_secure(c)
    let e: i64 = 0
    mut r = 0
    let wait: i64 = 0
    if s == 0 && buf_len(b) >= 8 {
        let is: i64 = secure_greeting(buf_ptr(b), 8)
        if is == 1 && may == 0 {
            mut r = -403
        }
        // a link of an edge between two daemons: "dfvm-l1\n" and the id
        // of the link, then the handshake with its secret (direct.al)
        if is == 0 && secure_same(buf_ptr(b), "dfvm-l1\n", 8) == 1 {
            mut wait = 1
            if buf_len(b) >= 40 {
                mut wait = 0
                let l: *DLink = direct_waiting(buf_ptr(b))
                if l == 0 || may == 0 {
                    mut r = -403
                } else {
                    mut s = i64(secure_new(0, view([u8], l.key, 32)))
                    if s != 0 {
                        mut c.mine = s
                        mut c.mine2 = i64(link_new(1, http_fd(c), s))
                        mut e = buf_add(s + 296, buf_view(b)[40..])
                        mut e = buf_clear(b)
                        mut c.looked = 0
                        mut e = secure_read(s, http_fd(c), b)
                        mut e = direct_conn_add(http_fd(c), l)
                    }
                }
            }
        }
        // the link of a graph for objects: "dfvm-o1\n" and the id of the
        // link, then the handshake with its secret (store.al).  With
        // "dfvm-o2\n" both sides show their certificates after it, the
        // only way for the graph of a hub of an overlay network: the
        // secret alone opens nothing there
        let certs: i64 = secure_same(buf_ptr(b), "dfvm-o2\n", 8)
        if is == 0 && (secure_same(buf_ptr(b), "dfvm-o1\n", 8) == 1 || certs == 1) {
            mut wait = 1
            if buf_len(b) >= 40 {
                mut wait = 0
                let st: *OStore = obj_waiting(buf_ptr(b))
                if st == 0 || may == 0 {
                    mut r = -403
                } else if st.ov != certs || (certs == 1 && g_ov == 0) {
                    mut r = -403
                } else {
                    mut s = i64(secure_new(0, view([u8], st.key, 32)))
                    if s != 0 {
                        mut c.mine = s
                        let l: *Link = link_new(1, http_fd(c), s)
                        // (its hello comes after the handshake, as that
                        // of a node that comes with dfvm-n2)
                        mut l.ov = certs
                        mut c.mine2 = i64(l)
                        mut e = buf_add(s + 296, buf_view(b)[40..])
                        mut e = buf_clear(b)
                        mut c.looked = 0
                        mut e = secure_read(s, http_fd(c), b)
                        mut e = obj_conn_add(http_fd(c), st)
                    }
                }
            }
        }
        // a node of an overlay network (net.al): its hello comes after
        // the handshake
        if is == 0 && secure_greeting2(buf_ptr(b), 8) == 1 {
            if may == 0 || g_ov == 0 {
                mut r = -403
            } else {
                mut s = i64(secure_new2(0, g_ov.psk))
                if s != 0 {
                    mut c.mine = s
                    let l: *Link = link_new(1, http_fd(c), s)
                    mut l.ov = 1
                    mut c.mine2 = i64(l)
                    mut e = buf_add(s + 296, buf_view(b))
                    mut e = buf_clear(b)
                    mut c.looked = 0
                    mut e = secure_read(s, http_fd(c), b)
                }
            }
        }
        // a side of a session of this relay (relay.al): "dfvm-r1\n" and
        // its ticket
        if is == 0 && secure_same(buf_ptr(b), "dfvm-r1\n", 8) == 1 {
            mut wait = 1
            if buf_len(b) >= 40 {
                mut c.broken = 1
                mut r = relay_take(c)
            }
        }
        if is == 1 && may == 1 {
            mut s = i64(secure_new(0, g_token))
            if s != 0 {
                mut c.mine = s
                mut c.mine2 = i64(link_new(1, http_fd(c), s))
                mut e = buf_add(s + 296, buf_view(b))
                mut e = buf_clear(b)
                mut c.looked = 0
                mut e = secure_read(s, http_fd(c), b)
            }
        }
    }
    if s != 0 {
        if secure_refused(s) == 1 {
            // the answer is not encrypted: there is no common secret
            mut e = conn_plain(c)
            mut e = buf_clear(b)
            mut r = -401
        }
    }
    if s != 0 && r == 0 {
        let l: *Link = conn_link(c)
        if l != 0 && l.ov == 1 {
            let k: i64 = ovd_hellos(c, l, s)
            if k <= 0 {
                mut wait = 1
                mut r = k
            }
        }
    }
    if r == 0 && wait == 0 {
        mut r = http_ready(c)
    }
}

// Cut the connections of the nodes that the deny list has now.
fn link_cut_denied() (r: i64) {
    let l = g_links
    let now: i64 = now_s()
    mut r = 0
    while l != 0 {
        if l.ov == 2 && l.peer != 0 && l.ended == 0 {
            if ov_denied(g_ov, l.peer.node, now) {
                mut l.ended = 1
                mut r = proc_shutdown(l.fd)
                mut r = say("dfvmd: a connection of a node on the deny list ends\n")
            }
        }
        mut l = l.next
    }
}

// The record of lib/secure.al of the connection c, 0 when it is not
// encrypted (the field mine of lib/http.al).
fn conn_secure(c: *Http) (r: i64) {
    mut r = c.mine
}

// The link of the connection c, or 0 (the field mine2).
fn conn_link(c: *Http) (r: *Link) {
    mut r = c.mine2
}

fn conn_plain(c: *Http) (r: i64) {
    mut r = direct_conn_drop(http_fd(c))
    mut r = obj_conn_drop(http_fd(c))
    mut r = link_drop(conn_link(c))
    mut r = secure_free(conn_secure(c))
    mut c.mine = 0
    mut c.mine2 = 0
}

fn conn_send(c: *Http) (r: i64) {
    let s: i64 = conn_secure(c)
    if s == 0 {
        mut r = http_send(c)
    } else {
        let b: *Buf = &c.out
        let at: i64 = c.sent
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
        mut c.sent = at
        if r < 0 || c.broken == 2 {
            mut c.broken = 2
            mut r = -1
        }
    }
}

fn conn_close(c: *Http) (r: i64) {
    mut r = conn_plain(c)
    mut r = http_close(c)
}
