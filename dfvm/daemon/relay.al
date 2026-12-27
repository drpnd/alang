// relay.al: relays of an overlay network (a part of dfvmd.al)
//
// A node that nobody can reach (behind NAT, or --hidden) is reached
// through a relay: a daemon with --relay, whose certificate has the role
// relay, at an address that every node reaches.  Every node of the
// network keeps a connection to each relay of its map (ovd_attach): its
// hello, then "GET /v1/relay/attach" with Upgrade: dfvm-relay, and then
// lines both ways over the encrypted connection:
//
//   to NAME           the node asks for a session with the node NAME
//   ticket NAME T     the relay: here is one, T (64 hex digits)
//   none NAME         the relay: NAME has no connection to it
//   call T            the relay: somebody wants a session with you
//
// Both sides then open a new connection to the relay and send "dfvm-r1\n"
// and the 32 bytes of the ticket; the relay joins the two in a process
// of its own that copies bytes both ways (relay_splice), without reading
// them.  Over it the two nodes make their own connection of dfvm-n2 and
// show each other who they are, as directly: the relay can drop what they
// send, but neither read nor change it.  A ticket holds for 10 seconds,
// for one session.

const RELAY_TICKET_LIFE = 10000000000   // ns
const RELAY_ASK_LIFE = 10000000000      // ns

// === On the relay ===

// A node that keeps a connection to this relay.
struct RAttach {
    next: *RAttach,
    name: [u8],         // its name (memory of its own)
    c: *Http,           // its connection
    gone: i64           // 1 when it has ended
}

// A session that waits for its two sides.
struct RTicket {
    next: *RTicket,
    id: [u8],           // 32 bytes
    made: i64,          // when (__clock_ns)
    fd: i64,            // the first side that came, or -1
    early: *Buf,        // what came from it behind the ticket
    paired: i64         // 1 when both have come
}

let g_ovd_relay: i64 = 0        // --relay
let g_rattach: *RAttach = 0
let g_rtickets: *RTicket = 0
let g_relay_wait: *RTicket = 0  // the ticket of the first side, for serve
let g_relay_sessions: i64 = 0   // how many sessions it has joined

fn relay_attach_add(c: *Http, name: [u8]) (r: *RAttach) {
    mut r = make(RAttach)
    mut r.name = ov_copy(name)
    mut r.c = c
    mut r.next = g_rattach
    mut g_rattach = r
}

fn relay_attach_drop(a: *RAttach) (r: i64) {
    if g_rattach == a {
        mut g_rattach = a.next
    } else {
        let h: *RAttach = g_rattach
        while h != 0 {
            if h.next == a {
                mut h.next = a.next
            }
            mut h = h.next
        }
    }
    let e: i64 = __release(a.name.ptr, a.name.len + 1)
    free(a)
    mut r = 0
}

// The last connection of the node named name, or 0.
fn relay_attach_find(name: [u8]) (r: *RAttach) {
    let a: *RAttach = g_rattach
    mut r = 0
    while a != 0 {
        if a.gone == 0 && r == 0 && cert_same(a.name, name) {
            mut r = a
        }
        mut a = a.next
    }
}

// Send the line s (with its end) to the node of a; the link ticks push
// what the socket does not take at once.
fn relay_say(a: *RAttach, s: [u8]) (r: i64) {
    let c: *Http = a.c
    let sec: *Secure = conn_secure(c)
    let k: i64 = 0
    mut r = 0
    if sec != 0 && a.gone == 0 {
        mut k = secure_send(sec, http_fd(c), s.ptr, s.len)
        if k == -2 {
            mut a.gone = 1
        }
    }
}

// The lines that the node of a has sent: they are taken from its buffer.
fn relay_lines(a: *RAttach) (r: i64) {
    let b: *Buf = &a.c.got
    let v: [u8] = buf_view(b)
    let from: i64 = 0
    let i: i64 = 0
    mut r = 0
    while i < v.len {
        if v[i] == '\n' {
            let line: [u8] = v[from..i]
            if line.len > 3 && same(line[..3], "to ") == 1 {
                mut r = relay_to(a, line[3..])
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
    if from > 0 {
        mut r = buf_drop(b, from)
    }
    // a line longer than a name and more: nonsense
    if buf_len(b) > 256 {
        mut a.gone = 1
    }
}

// The node of a asks for a session with the node named name.
fn relay_to(a: *RAttach, name: [u8]) (r: i64) {
    let b: *Buf = cert_buf(256)
    let t: *RAttach = relay_attach_find(name)
    mut r = 0
    if t == 0 || cert_name_ok(name) == false {
        mut r = buf_str(b, "none ")
        mut r = buf_add(b, name)
        mut r = buf_byte(b, '\n')
        mut r = relay_say(a, buf_view(b))
    } else {
        let k: *RTicket = make(RTicket)
        mut k.id = view([u8], __malloc(32), 32)
        mut k.fd = -1
        mut k.made = __clock_ns()
        mut k.early = cert_buf(64)
        if __random(k.id.ptr, 32) != 0 {
            mut k.made = 0
        }
        mut k.next = g_rtickets
        mut g_rtickets = k
        let hex: *Buf = cert_buf(80)
        mut r = cert_hex(hex, public(k.id))
        mut r = buf_str(b, "call ")
        mut r = buf_add(b, buf_view(hex))
        mut r = buf_byte(b, '\n')
        mut r = relay_say(t, buf_view(b))
        mut r = buf_clear(b)
        mut r = buf_str(b, "ticket ")
        mut r = buf_add(b, name)
        mut r = buf_byte(b, ' ')
        mut r = buf_add(b, buf_view(hex))
        mut r = buf_byte(b, '\n')
        mut r = relay_say(a, buf_view(b))
        cert_buf_free(hex)
    }
    cert_buf_free(b)
}

// Tickets that are too old, or done, go.
fn relay_expire() (r: i64) {
    let now: i64 = __clock_ns()
    let prev: *RTicket = 0
    let k: *RTicket = g_rtickets
    mut r = 0
    while k != 0 {
        let next: *RTicket = k.next
        if (k.paired == 1 || now - k.made > RELAY_TICKET_LIFE) && k.fd < 0 {
            if prev == 0 {
                mut g_rtickets = next
            } else {
                mut prev.next = next
            }
            mut r = __release(k.id.ptr, 32)
            cert_buf_free(k.early)
            free(k)
        } else {
            mut prev = k
        }
        mut k = next
    }
}

// A connection began with "dfvm-r1\n" (conn_ready): -1 when it has been
// given to a session (or refused) and serve ends, -1001 when it is the
// first side of its session, which waits for the other (g_relay_wait).
fn relay_take(c: *Http) (r: i64) {
    let b: *Buf = &c.got
    let v: [u8] = buf_view(b)
    let k: *RTicket = g_rtickets
    let now: i64 = __clock_ns()
    let hit: *RTicket = 0
    mut r = -1
    while k != 0 {
        if k.paired == 0 && now - k.made <= RELAY_TICKET_LIFE && cert_same(k.id, v[8..40]) {
            mut hit = k
        }
        mut k = k.next
    }
    if g_ovd_relay == 1 && hit != 0 {
        if hit.fd < 0 {
            mut hit.fd = http_fd(c)
            let e: i64 = buf_add(hit.early, v[40..])
            mut g_relay_wait = hit
            mut r = -1001
        } else {
            let e: i64 = relay_join(hit, http_fd(c), v[40..])
        }
    }
}

// The second side of the ticket k came on fd, with what it sent behind the
// ticket: a process of its own copies between the two.  It is the child
// of a child that ends at once, so that nobody needs to wait for its end.
fn relay_join(k: *RTicket, fd: i64, early: [u8]) (r: i64) {
    let a: i64 = k.fd
    let me: i64 = proc_self()
    let st: i64 = __malloc(16)
    mut r = proc_fork()
    // (on macOS the child gets a number too: it knows itself by its own)
    if r >= 0 && proc_self() != me {
        let mid: i64 = proc_self()
        let e: i64 = proc_fork()
        if e >= 0 && proc_self() != mid {
            mut e = relay_splice(a, fd, buf_view(k.early), early)
        }
        __os_exit(0)
    }
    if r > 0 {
        let e: i64 = __os_wait(r, st)
    }
    let e2: i64 = __release(st, 16)
    mut k.paired = 1
    mut g_relay_sessions = g_relay_sessions + 1
    mut e2 = say("dfvmd: the relay joins a session\n")
}

// In the process of a session: the bytes between a and b, both ways, with
// what each sent before (to the other) first; then the end.
fn relay_splice(a0: i64, b0: i64, from_a: [u8], from_b: [u8]) (r: i64) {
    let e: i64 = 0
    // the two sockets as 3 and 4, and nothing else open but 0, 1 and 2
    mut e = proc_dup(a0, 1000)
    mut e = proc_dup(b0, 1001)
    mut e = proc_dup(1000, 3)
    mut e = proc_dup(1001, 4)
    let ab: *Buf = cert_buf(65536)          // from a, for b
    let ba: *Buf = cert_buf(65536)
    mut e = buf_add(ab, from_a)
    mut e = buf_add(ba, from_b)
    mut e = proc_close_from(5, -1)
    let fds: i64 = __malloc(16)
    let a_end: i64 = 0
    let b_end: i64 = 0
    let go: i64 = 1
    let cap: i64 = 262144
    while go == 1 {
        // pollfd: fd (4 bytes), events (2), revents (2); POLLIN 1, POLLOUT 4
        let ea: i64 = 0
        let eb: i64 = 0
        if a_end == 0 && buf_len(ab) < cap {
            mut ea = 1
        }
        if buf_len(ba) > 0 {
            mut ea = ea | 4
        }
        if b_end == 0 && buf_len(ba) < cap {
            mut eb = 1
        }
        if buf_len(ab) > 0 {
            mut eb = eb | 4
        }
        __mem_store(fds, 3 | (ea << 32))
        __mem_store(fds + 8, 4 | (eb << 32))
        mut e = __poll(fds, 2, 60000)
        let ra: i64 = (__mem_load(fds) >> 48) & 65535
        let rb: i64 = (__mem_load(fds + 8) >> 48) & 65535
        if ra != 0 && a_end == 0 {
            mut e = buf_room(ab, 65536)
            let n: i64 = net_recv(3, buf_ptr(ab) + buf_len(ab), 65536)
            if n > 0 {
                mut ab.len = ab.len + n
            } else if n == 0 || net_again(n) == 0 {
                mut a_end = 1
            }
        }
        if rb != 0 && b_end == 0 {
            mut e = buf_room(ba, 65536)
            let n: i64 = net_recv(4, buf_ptr(ba) + buf_len(ba), 65536)
            if n > 0 {
                mut ba.len = ba.len + n
            } else if n == 0 || net_again(n) == 0 {
                mut b_end = 1
            }
        }
        if buf_len(ab) > 0 {
            let n: i64 = net_send(4, buf_ptr(ab), buf_len(ab))
            if n > 0 {
                mut e = buf_drop(ab, n)
            } else if net_again(n) == 0 {
                mut go = 0
            }
        }
        if buf_len(ba) > 0 {
            let n: i64 = net_send(3, buf_ptr(ba), buf_len(ba))
            if n > 0 {
                mut e = buf_drop(ba, n)
            } else if net_again(n) == 0 {
                mut go = 0
            }
        }
        // one side has ended and all it sent is through: so does the other
        if (a_end == 1 && buf_len(ab) == 0) || (b_end == 1 && buf_len(ba) == 0) {
            mut go = 0
        }
        if e == 0 && ra == 0 && rb == 0 {
            // a minute without a byte: the nodes send signs of life every
            // second, so they are gone
            mut go = 0
        }
    }
    mut e = proc_shutdown(3)
    mut e = proc_shutdown(4)
    mut r = 0
}

// === On a node ===

// A relay of the map, and the connection of this node to it.
struct NAttach {
    next: *NAttach,
    name: [u8],         // the relay's name, and its address (memory of
    addr: [u8],         // its own)
    sock: i64,          // the connection, or -1
    s: *Secure,
    up: i64,            // 1 while it is attached
    gone: i64           // 1 when the map has it no more
}

// A session that this node has asked a relay for.
struct NAsk {
    next: *NAsk,
    relay: *NAttach,
    name: [u8],         // with this node (memory of its own)
    made: i64,
    state: i64,         // 0 it waits, 1 there is a ticket, 2 there is none
    ticket: [u8],       // 32 bytes
    wake: i64           // a channel: the answer has come
}

let g_nattach: *NAttach = 0
let g_nasks: *NAsk = 0
let g_ovd_hidden: i64 = 0       // --hidden: no addresses in the map

// The relays of the map: a connection to each new one, and the end of
// those that it has no more.
fn ovd_relays_sync() (r: i64) {
    let w: [[u8]] = view([[u8]], __malloc(8 * 16), 8)
    let text: [u8] = buf_view(g_ov.map)
    let from: i64 = 0
    let a: *NAttach = g_nattach
    mut r = 0
    while a != 0 {
        mut a.gone = 1
        mut a = a.next
    }
    for i in 0..text.len + 1 {
        if i == text.len || text[i] == '\n' {
            let k: i64 = ov_words(text[from..i], w)
            if k == 8 && cert_is(w[0], "node") && (cert_roles_of(w[5]) & ROLE_RELAY) != 0 && cert_is(w[7], "-") == false {
                // its first address
                let to: i64 = 0
                while to < w[7].len && w[7][to] != ',' {
                    mut to = to + 1
                }
                let addr: [u8] = w[7][..to]
                let found: *NAttach = 0
                mut a = g_nattach
                while a != 0 {
                    if cert_same(a.name, w[1]) && cert_same(a.addr, addr) {
                        mut found = a
                    }
                    mut a = a.next
                }
                if found != 0 {
                    mut found.gone = 0
                } else if cert_same(w[1], g_ov.node.name) == false {
                    let n: *NAttach = make(NAttach)
                    mut n.name = ov_copy(w[1])
                    mut n.addr = ov_copy(addr)
                    mut n.sock = -1
                    mut n.next = g_nattach
                    mut g_nattach = n
                    mut r = spawn(g_q, __coro_create(ovd_attach, n))
                }
            }
            mut from = i + 1
        }
    }
    __release(w.ptr, 8 * 16)
}

// The relay at the address addr ("HOST:PORT"), 0 when this node has none
// there that is attached.
fn ovd_relay_at(addr: [u8]) (r: *NAttach) {
    let a: *NAttach = g_nattach
    mut r = 0
    while a != 0 {
        if a.up == 1 && a.gone == 0 && cert_same(a.addr, addr) {
            mut r = a
        }
        mut a = a.next
    }
}

// Any relay that this node is attached to, 0 when there is none.
fn ovd_relay_any() (r: *NAttach) {
    let a: *NAttach = g_nattach
    mut r = 0
    while a != 0 {
        if a.up == 1 && a.gone == 0 && r == 0 {
            mut r = a
        }
        mut a = a.next
    }
}

// Ask the relay a for a session with the node named name: the answer
// comes to the channel of the ask that this gives (state 1: its ticket).
fn ovd_ask(a: *NAttach, name: [u8]) (r: *NAsk) {
    mut r = make(NAsk)
    mut r.relay = a
    mut r.name = ov_copy(name)
    mut r.made = __clock_ns()
    mut r.ticket = view([u8], __malloc(32), 32)
    mut r.wake = __chan_create(1)
    mut r.next = g_nasks
    mut g_nasks = r
    let b: *Buf = cert_buf(80)
    let e: i64 = buf_str(b, "to ")
    mut e = buf_add(b, name)
    mut e = buf_byte(b, '\n')
    if a.up == 0 || a.s == 0 {
        mut r.state = 2
        mut e = __chan_send(r.wake, 1)
    } else {
        mut e = secure_send(a.s, a.sock, b.ptr, b.len)
        if e < 0 && e != -1 {
            mut r.state = 2
            mut e = __chan_send(r.wake, 1)
        }
    }
    cert_buf_free(b)
}

fn ovd_ask_free(k: *NAsk) (r: i64) {
    if g_nasks == k {
        mut g_nasks = k.next
    } else {
        let h: *NAsk = g_nasks
        while h != 0 {
            if h.next == k {
                mut h.next = k.next
            }
            mut h = h.next
        }
    }
    mut r = __release(k.name.ptr, k.name.len + 1)
    mut r = __release(k.ticket.ptr, 32)
    mut r = __chan_free(k.wake)
    free(k)
}

// The answer to an ask of this node: state 1 (and its ticket) or 2.
fn ovd_answer(a: *NAttach, name: [u8], state: i64, ticket: [u8]) (r: i64) {
    let k: *NAsk = g_nasks
    let hit: *NAsk = 0
    mut r = 0
    while k != 0 {
        if k.relay == a && k.state == 0 && cert_same(k.name, name) {
            mut hit = k
        }
        mut k = k.next
    }
    if hit != 0 {
        mut hit.state = state
        if state == 1 {
            mut r = buf_copy(hit.ticket.ptr, ticket.ptr, 32)
        }
        mut r = __chan_send(hit.wake, 1)
    }
}

// Asks of the relay a that have waited too long, or whose relay is gone,
// get no ticket.
fn ovd_asks_end(a: *NAttach, all: i64) (r: i64) {
    let k: *NAsk = g_nasks
    let now: i64 = __clock_ns()
    mut r = 0
    while k != 0 {
        if k.relay == a && k.state == 0 && (all == 1 || now - k.made > RELAY_ASK_LIFE) {
            mut k.state = 2
            mut r = __chan_send(k.wake, 1)
        }
        mut k = k.next
    }
}

// The lines that came from the relay a.
fn ovd_attach_lines(a: *NAttach, b: *Buf) (r: i64) {
    let v: [u8] = buf_view(b)
    let from: i64 = 0
    let i: i64 = 0
    let t: [u8] = view([u8], __malloc(32), 32)
    mut r = 0
    while i < v.len {
        if v[i] == '\n' {
            let line: [u8] = v[from..i]
            if line.len == 5 + 64 && same(line[..5], "call ") == 1 {
                if cert_unhex(line[5..], t) {
                    let k: [u8] = ov_copy(t)
                    mut r = spawn(g_q, __coro_create(ovd_called, a, k.ptr))
                }
            } else if line.len > 7 && same(line[..7], "ticket ") == 1 && line.len > 7 + 65 {
                let name: [u8] = line[7..line.len - 65]
                if cert_unhex(line[line.len - 64..], t) {
                    mut r = ovd_answer(a, name, 1, t)
                }
            } else if line.len > 5 && same(line[..5], "none ") == 1 {
                mut r = ovd_answer(a, line[5..], 2, t)
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
    if from > 0 {
        mut r = buf_drop(b, from)
    }
    mut r = __release(t.ptr, 32)
}

// The connection of this node to the relay a, again and again while the
// map has it.
coro ovd_attach(a: *NAttach) (r: stream<i32>) {
    let pause: i64 = 1
    let e: i64 = 0
    let got: *Buf = cert_buf(4096)
    let out: *Buf = cert_buf(16384)
    let pair: i64 = __malloc(16)
    let sleeper: i64 = -1
    if proc_pair(pair) >= 0 {
        mut sleeper = proc_pair_fd(pair, 0)
    }
    while a.gone == 0 {
        let ip: *NetIp = make(NetIp)
        let port: i64 = ov_addr_parse(a.addr, ip)
        let fd: i64 = -1
        if port > 0 {
            mut fd = net_connect(ip, port)
        }
        free(ip)
        let s: *Secure = 0
        let go: bool = fd >= 0
        if go {
            mut e = io_wait_write_until(fd, __clock_ns() + 10000000000)
            if e == 0 || net_connected(fd) != 0 {
                mut go = false
            }
        }
        if go {
            mut s = secure_new2(1, g_ov.psk)
            mut e = secure_push(s, fd)
            mut a.sock = fd
        }
        let step: i64 = 0       // 0 the handshake, 1 its hello, 2 the
                                // answer, 3 lines
        mut e = buf_clear(got)
        mut e = buf_clear(out)
        while go && a.gone == 0 {
            let n: i64 = secure_recv(s, fd, got)
            if n == 0 || n == -2 {
                mut go = false
            }
            if go && step == 0 && secure_ready(s) == 1 {
                mut e = ov_hello(g_ov, s, 1, out)
                mut step = 1
            }
            if go && step == 1 {
                let h: i64 = ov_hello_len(buf_view(got))
                if h < 0 {
                    mut go = false
                } else if h > 0 {
                    let p: *OvPeer = make(OvPeer)
                    if ov_hello_check(g_ov, s, 1, buf_view(got)[..h], now_s(), p) && cert_same(p.node.name, a.name) && (p.node.roles & ROLE_RELAY) != 0 {
                        mut e = buf_drop(got, h)
                        mut e = buf_str(out, "GET /v1/relay/attach HTTP/1.1\r\nHost: relay\r\nConnection: Upgrade\r\nUpgrade: dfvm-relay\r\n\r\n")
                        mut step = 2
                    } else {
                        mut go = false
                    }
                    ov_peer_free(p)
                }
            }
            if go && step == 2 {
                let v: [u8] = buf_view(got)
                let i: i64 = 3
                while i < v.len && step == 2 {
                    if v[i] == '\n' && v[i - 1] == '\r' && v[i - 2] == '\n' && v[i - 3] == '\r' {
                        if v.len >= 12 && http_same(v.ptr, 12, "HTTP/1.1 101") == 1 {
                            mut step = 3
                            mut a.s = s
                            mut a.up = 1
                            mut pause = 1
                            mut e = buf_drop(got, i + 1)
                        } else {
                            mut go = false
                            mut i = v.len
                        }
                    }
                    mut i = i + 1
                }
            }
            if go && step == 3 {
                mut e = ovd_attach_lines(a, got)
                mut e = ovd_asks_end(a, 0)
                // signs of life both ways: the relay ends a connection
                // that is silent for --silence seconds, and so does this
                // node
                mut e = secure_alive(s, fd, 4000000000)
                if secure_silent(s) > g_silence * 1000000000 {
                    mut go = false
                }
            }
            if go && out.len > 0 {
                if ovd_send(s, fd, out) == 0 {
                    mut go = false
                }
            }
            if go {
                let ev: i64 = 1
                if secure_left(s) > 0 {
                    mut ev = 5
                }
                mut e = __io_wait_until(fd, ev, __clock_ns() + 5000000000)
                if secure_left(s) > 0 {
                    mut e = secure_push(s, fd)
                }
            }
        }
        mut a.up = 0
        mut a.s = 0
        mut a.sock = -1
        mut e = ovd_asks_end(a, 1)
        if s != 0 {
            mut e = secure_free(s)
        }
        if fd >= 0 {
            mut e = net_close(fd)
        }
        if a.gone == 0 {
            mut e = io_wait_read_until(sleeper, __clock_ns() + pause * 1000000000)
            mut pause = pause * 2
            if pause > 30 {
                mut pause = 30
            }
        }
    }
    yield 0
}

// The relay a has a session for this node, with the ticket at t (32
// bytes of its own): a connection to it with the ticket, which then is a
// connection like one that came to this daemon.
coro ovd_called(a: *NAttach, t: i64) (r: stream<i32>) {
    let ip: *NetIp = make(NetIp)
    let port: i64 = ov_addr_parse(a.addr, ip)
    let fd: i64 = -1
    let e: i64 = 0
    if port > 0 {
        mut fd = net_connect(ip, port)
    }
    if fd >= 0 {
        mut e = io_wait_write_until(fd, __clock_ns() + 10000000000)
        if e == 0 || net_connected(fd) != 0 {
            mut e = net_close(fd)
            mut fd = -1
        }
    }
    if fd >= 0 {
        let head: i64 = __malloc(40)
        mut e = buf_copy(head, "dfvm-r1\n", 8)
        mut e = buf_copy(head + 8, t, 32)
        mut e = net_send(fd, head, 40)
        mut e = __release(head, 40)
        mut e = ovd_inbound(fd, ip)
    }
    free(ip)
    mut e = __release(t, 33)
    yield 0
}

// What this node asks a relay for: a ticket for a session with the node
// named name through the relay at addr; the 32 bytes at t.  The caller
// waits for the channel of the ask (in a coroutine of its own); 0 when
// this node has no connection to that relay.
fn ovd_relay_ask(addr: [u8], name: [u8]) (r: *NAsk) {
    let a: *NAttach = ovd_relay_at(addr)
    mut r = 0
    if a != 0 {
        mut r = ovd_ask(a, name)
    }
}
