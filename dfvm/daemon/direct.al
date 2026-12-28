// dfvmd: edges directly between two daemons (DAEMON.md, "Edges between
// daemons").  One of the files that dfvmd.al takes in with import.
//
// The hub passes on every value between hosts (graph.al).  With "direct":
// true in the request of a graph, an edge with one part that writes it and
// one that reads it, both on daemons that are not the hub, neither a group
// nor a page, in a graph without a standby, goes from the one daemon to the
// other: the hub starts the graph and the parts as before, and gives each
// pair of such daemons a link of their own, an id and a secret of 32
// random bytes, in the request of the part (direct=EDGE.ROLE.LINK.SECRET.
// PEER_...; ROLE w or r, PEER the address of the other daemon in hex, or
// - on the side that waits).  The daemon with the lower number dials the
// other one when the hub's frame S says that every part is ready (so the
// other one knows the link by then): "dfvm-l1\n" and the id, then the encrypted connection of
// lib/secure.al with the secret in the place of the token, then POST
// /v1/links/ID with Upgrade: dfvm-edge.  A connection that came so may
// make this request only.
//
// The part's frames of such an edge go over the link instead of the hub
// (D and E of the side that writes, C and K of the side that reads; B and
// F, the values that come back when the readers end, are dropped: nobody
// else reads the edge), and the hub's frames of the edge go nowhere.  The frame S of
// the hub says how many values the reader may have: its daemon sends that
// as the first C to the writer.  The hub knows of the edge only that the
// parts end; its last line has no values for it.  A link that breaks ends
// the part, and so the graph.  The daemon that sees its link break does
// not know why: the hub may (the other daemon is gone), or the other
// daemon (it heard nothing, and ended the link).  So it waits DIRECT_GRACE
// before it tells the hub, and says nothing when the graph has ended
// meanwhile: the hub names the cause, not what came of it.  The same for
// a link over which nothing came: the other daemon may be stopped, and the
// hub hears the same silence, but later (DIRECT_GRACE_SILENT).

// A link of a graph to another daemon.
struct DLink {
    gr: *Graph,
    id: Key40,          // 32 hex digits and a zero byte
    key: i64,           // the address of 32 bytes, the secret of the
                        // handshake (a block of its own: the record
                        // holds no secret)
    peer: i64,          // the address of the other daemon, a text, on
                        // the side that dials; 0 on the side that waits
    state: i64,         // 0 not there yet, 1 there, 2 broken or ended
    dialed: i64,        // 1 once the side that dials has begun
    shut: i64,          // 1 once this side has ended sending
    over: i64,          // when the graph was over here, or 0
    life: *Link,        // the signs of life (link.al), on the side that
                        // dials; on the other, those of the connection
    out: Buf,           // frames for it before it is there
    writer: *Writer,    // when it is there
    fd: i64,
    secure: i64,
    got: Buf,           // what came from it, frames not whole yet
    ip: NetIp,
    port: i64,
    rest: Buf           // from the hub to the part: frames not whole yet
}

let g_dlinks: i64 = 0       // the links that wait for the other daemon,
let g_ndlinks: i64 = 0      //   8 bytes each, of every graph
let g_dconns: i64 = 0       // connections that came with "dfvm-l1": 16
let g_ndconns: i64 = 0      //   bytes each, the descriptor and the link
let g_dnone: i64 = 0        // the link of such a connection whose graph
                            //   has gone: it has no id, and is broken
let g_dsleep: i64 = -1      // a socket that nothing comes to, to wait on
                            //   (direct_sleeper); -2: there is none

// How long a daemon waits before it says that nothing came over a link
// for g_silence seconds (ns).  The other daemon may be gone or stopped:
// then the hub hears nothing from it either, and names it, but up to three
// seconds later.  Its last sign of life to the hub may have come almost
// two seconds after the last over the link (a daemon sends one when it
// has sent nothing for 0.9 s, at its tick of every second), and the ticks
// of the hub, at which it looks at the silence, are not those of this
// daemon.  A second more for a machine that is busy.
const DIRECT_GRACE_SILENT = 4000000000

// How long a daemon waits before it says that a link broke (ns): longer
// than DIRECT_GRACE_SILENT, as the other daemon may have ended the link
// because nothing came over it, and say so.
const DIRECT_GRACE = 5000000000

// The bit of an edge's word in droles once the K of its reader has gone
// over the link (direct_from_part); below it the role and the link.
const DIRECT_K_SENT = 65536

// === The hub: which edges, and their links ===

// The hub plans the edges of g that go directly (the request had
// "direct": true): 1, or 0 when that cannot be.
fn direct_plan(g: *Graph) (r: i64) {
    mut r = 1
    if g.standby == 0 {
        mut g.dlinks = __malloc(64 * __size_of(DLink) + 64)
        let e: i64 = 0
        while e < g.nedges {
            let w: i64 = -1
            let rd: i64 = -1
            let nw: i64 = 0
            let nr: i64 = 0
            for i in 0..g.nparts {
                let cell: *Cell = hub_cell(g, e, i)
                if cell.writes != 0 {
                    mut w = i
                    mut nw = nw + 1
                }
                if cell.reads != 0 {
                    mut rd = i
                    mut nr = nr + 1
                }
            }
            if nw == 1 && nr == 1 && w != rd {
                let pw: *Part = hub_part(g, w)
                let pr: *Part = hub_part(g, rd)
                if pw.kind == 2 && pr.kind == 2 && pw.group == 0 && pr.group == 0 {
                    // the hub leaves it to the two daemons, as it does an
                    // edge inside one part
                    let x: *Edge = edge_of(g, e)
                    mut x.direct = 1 + direct_link_of(g, w, rd)
                    mut x.hub = 0
                }
            }
            mut e = e + 1
        }
    }
}

// The number of the link between the parts a and b of g, made when there
// is none yet.
fn direct_link_of(g: *Graph, a: i64, b: i64) (r: i64) {
    mut r = -1
    for k in 0..g.ndlinks {
        let l: *DLink = g.dlinks + k * __size_of(DLink)
        if (l.port == a && l.fd == b) || (l.port == b && l.fd == a) { mut r = k }
    }
    if r < 0 && g.ndlinks < 64 {
        mut r = g.ndlinks
        let l: *DLink = g.dlinks + r * __size_of(DLink)
        // on the hub, port and fd are the two parts, the lower first
        mut l.port = a
        mut l.fd = b
        if b < a {
            mut l.port = b
            mut l.fd = a
        }
        // the id and the key of the link: without random bytes both
        // daemons would share a key that anybody knows
        let e: i64 = hub_key(i64(&l.id))
        mut l.key = __malloc(32)
        if e == 0 || secure_random(l.key, 32) == 0 {
            mut e = die("the kernel gives no random bytes for the key of a direct edge", 0, 0)
        }
        mut g.ndlinks = g.ndlinks + 1
    }
}

// The hex digit of v (0 to 15) without a branch or a table: the bytes
// may be a secret, and the time must not tell them.
fn direct_nibble(v: i64) (r: i64) {
    mut r = v + 48 + (((9 - v) >> 63) & 39)
}

// The hex digits of the n bytes at p, behind the buffer b.
fn direct_hex(b: *Buf, p: i64, n: i64) (r: i64) {
    mut r = 0
    for i in 0..n {
        let c: i64 = __byte_load(p, i)
        // the digits go to the other daemon over its encrypted link
        mut r = buf_byte(b, public(direct_nibble(c >> 4)))
        mut r = buf_byte(b, public(direct_nibble(c & 15)))
    }
}

// &direct=... of the request of the part p of the hub's graph g, into b.
fn direct_query(g: *Graph, p: *Part, b: *Buf) (r: i64) {
    let first: i64 = 1
    mut r = 0
    let e: i64 = 0
    while e < g.nedges {
        let d: i64 = edge_of(g, e).direct
        if d > 0 {
            let l: *DLink = g.dlinks + (d - 1) * __size_of(DLink)
            let cell: *Cell = hub_cell(g, e, p.no)
            if cell.writes != 0 || cell.reads != 0 {
                if first == 1 {
                    mut r = buf_str(b, "&direct=")
                    mut first = 0
                } else {
                    mut r = buf_byte(b, '_')
                }
                mut r = buf_num(b, e)
                if cell.writes != 0 { mut r = buf_str(b, ".w.") } else { mut r = buf_str(b, ".r.") }
                mut r = buf_str(b, i64(&l.id))
                mut r = buf_byte(b, '.')
                mut r = direct_hex(b, l.key, 32)
                mut r = buf_byte(b, '.')
                if p.no == l.port {
                    // the lower one dials the other
                    let other: *Part = hub_part(g, l.fd)
                    mut r = direct_hex(b, other.url, buf_cstr_len(other.url))
                } else {
                    mut r = buf_byte(b, '-')
                }
            }
        }
        mut e = e + 1
    }
}

// === The daemon of a part: the links of its graph ===

// The value of one hex digit, or -1.
fn direct_digit(c: i64) (r: i64) {
    mut r = -1
    if c >= '0' && c <= '9' { mut r = c - '0' }
    if c >= 'a' && c <= 'f' { mut r = c - 'a' + 10 }
}

// The bytes of the hex digits s to the address to: how many, or -1.
fn direct_unhex(s: [u8], to: i64) (r: i64) {
    mut r = s.len / 2
    if s.len % 2 != 0 { mut r = -1 }
    let i: i64 = 0
    while i + 1 < s.len && r >= 0 {
        let a: i64 = direct_digit(s[i])
        let b: i64 = direct_digit(s[i + 1])
        if a < 0 || b < 0 {
            mut r = -1
        } else {
            __byte_store(to, i / 2, a * 16 + b)
        }
        mut i = i + 2
    }
}

// The link of the graph g with the id s, made when there is none yet.
fn direct_find(g: *Graph, s: [u8]) (r: *DLink) {
    mut r = 0
    for k in 0..g.ndlinks {
        let l: *DLink = g.dlinks + k * __size_of(DLink)
        if same(s, i64(&l.id)) == 1 { mut r = l }
    }
    if r == 0 && g.ndlinks < 64 && s.len == 32 {
        mut r = g.dlinks + g.ndlinks * __size_of(DLink)
        mut g.ndlinks = g.ndlinks + 1
        mut r.gr = g
        let e: i64 = buf_copy(i64(&r.id), s.ptr, 32)
        __byte_store(i64(&r.id), 32, 0)
        mut e = buf_init(&r.out, 4096)
        mut e = buf_init(&r.got, 65536)
        mut e = buf_init(&r.rest, 4096)
        mut r.fd = -1
        mut r.key = __malloc(32)
    }
}

// direct=... of the request of a part, for the graph g that runs it: the
// roles of its edges and the links.  1, or 0 when it makes no sense.
fn direct_take(g: *Graph, q: i64) (r: i64) {
    let s: [u8] = cs(q)
    let from: i64 = 0
    mut r = 1
    mut g.dlinks = __malloc(64 * __size_of(DLink) + 64)
    mut g.droles = __malloc(1024 * 8)
    for k in 0..1024 { __mem_store(g.droles + k * 8, 0) }
    let i: i64 = 0
    while i <= s.len && r == 1 {
        if i == s.len || s[i] == '_' {
            mut r = direct_entry(g, s[from..i])
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// EDGE.ROLE.LINK.SECRET.PEER
fn direct_entry(g: *Graph, w: [u8]) (r: i64) {
    let dots: i64 = __alloca(40)
    let n: i64 = 0
    mut r = 0
    for i in 0..w.len {
        if w[i] == '.' && n < 4 {
            __mem_store(dots + n * 8, i)
            mut n = n + 1
        }
    }
    if n == 4 {
        let d0: i64 = __mem_load(dots)
        let d1: i64 = __mem_load(dots + 8)
        let d2: i64 = __mem_load(dots + 16)
        let d3: i64 = __mem_load(dots + 24)
        let e: i64 = number(w[..d0])
        let role: i64 = 0
        if same(w[d0 + 1..d1], "w") == 1 { mut role = 1 }
        if same(w[d0 + 1..d1], "r") == 1 { mut role = 2 }
        let l: *DLink = direct_find(g, w[d1 + 1..d2])
        if e >= 0 && e < 1024 && role > 0 && l != 0 {
            if direct_unhex(w[d2 + 1..d3], l.key) == 32 {
                mut r = 1
                let k: i64 = (i64(l) - g.dlinks) / __size_of(DLink)
                __mem_store(g.droles + e * 8, role | ((k + 1) << 8))
                let peer: [u8] = w[d3 + 1..]
                if peer.len > 1 && l.peer == 0 {
                    let t: i64 = __malloc(peer.len / 2 + 1)
                    let m: i64 = direct_unhex(peer, t)
                    if m < 0 {
                        mut r = 0
                    } else {
                        __byte_store(t, m, 0)
                        mut l.peer = t
                    }
                }
            }
        }
    }
}

// The role of the edge e for this part: 0 it goes over the hub, 1 the
// part writes it directly, 2 it reads it directly; and its link.
fn direct_role(g: *Graph, e: i64) (r: i64) {
    mut r = 0
    if g.droles != 0 && e >= 0 && e < 1024 { mut r = __mem_load(g.droles + e * 8) & 255 }
}
fn direct_link(g: *Graph, e: i64) (r: *DLink) {
    mut r = g.dlinks + (((__mem_load(g.droles + e * 8) >> 8) & 255) - 1) * __size_of(DLink)
}

// A frame for the link l: now, or when it is there.
fn direct_out(l: *DLink, f: i64, n: i64) (r: i64) {
    mut r = 0
    if l.state == 1 {
        mut r = writer_add(l.writer, f, n)
    }
    if l.state == 0 {
        mut r = buf_bytes(&l.out, f, n)
    }
}

// A frame of the part, on the daemon that runs it for another one: 1 when
// it goes over a link (or nowhere), 0 when it goes to the hub.
//
// A part says how many more values of an edge it may have (C) in one
// coroutine (graph_receiver of lib/graph.al), and that no node of it reads
// the edge any more (K) in another (graph_ends): its last C may come after
// its K.  The hub takes such a C and does nothing with it; the part that
// writes the edge has closed its channel of C at the K, and a C then would
// end it ("the daemon sent something that does not fit this graph").  So a
// C after the K of its edge goes nowhere.
fn direct_from_part(g: *Graph, f: i64, n: i64) (r: i64) {
    let kind: i64 = (__mem_load(f) >> 32) & 255
    let e: i64 = (__mem_load(f) >> 48) & 65535
    let role: i64 = direct_role(g, e)
    mut r = 0
    // D and E of the writer, C and K of the reader; B and F nobody wants
    if (role == 1 && (kind == 'D' || kind == 'E')) || (role == 2 && (kind == 'C' || kind == 'K')) {
        let word: i64 = __mem_load(g.droles + e * 8)
        if kind != 'C' || (word & DIRECT_K_SENT) == 0 {
            mut r = direct_out(direct_link(g, e), f, n)
        }
        if kind == 'K' { __mem_store(g.droles + e * 8, word | DIRECT_K_SENT) }
        mut r = 1
    }
    if role == 2 && (kind == 'B' || kind == 'F') { mut r = 1 }
}

// Frames from the hub for the part, the bytes at p: the whole ones go to
// it, but those of the edges that go directly; the frame S also gives the
// writer of such an edge the values that the reader may have.
fn direct_from_hub(g: *Graph, w: *Writer, p: i64, n: i64) (r: i64) {
    let b: *Buf = 0
    let l: *DLink = 0
    mut r = 0
    if g.ndlinks == 0 && g.ostore == 0 {
        mut r = writer_add(w, p, n)
    } else {
        // frame by frame: some are not for the part
        if g.ndlinks > 0 {
            mut l = g.dlinks
            mut b = &l.rest
        } else {
            mut b = &g.ostore.rest
        }
        mut r = buf_bytes(b, p, n)
        let at: i64 = 0
        let go: i64 = 1
        while go == 1 {
            mut go = 0
            if at + 16 <= buf_len(b) {
                let f: i64 = buf_ptr(b) + at
                let len: i64 = (__mem_load(f) & 4294967295) + 16
                if at + len <= buf_len(b) {
                    mut r = direct_hub_frame(g, w, f, len)
                    mut at = at + len
                    mut go = 1
                }
            }
        }
        if at > 0 { mut r = buf_drop(b, at) }
    }
}

// One whole frame from the hub.
fn direct_hub_frame(g: *Graph, w: *Writer, f: i64, n: i64) (r: i64) {
    let kind: i64 = (__mem_load(f) >> 32) & 255
    let e: i64 = (__mem_load(f) >> 48) & 65535
    let role: i64 = direct_role(g, e)
    mut r = 0
    if kind == 'j' {
        // a piece of an object that this daemon asked the hub for
        // (store.al)
        mut r = obj_relay_in(g, f, n)
    } else if kind == 'h' {
        // who has objects that values name (replicas.al)
        mut r = hint_in(g, f, n)
    } else if kind == 'p' {
        // the hub asks this daemon to take a copy of an object
        mut r = copy_asked(g, f, n)
    } else if role != 0 && (kind == 'B' || kind == 'C' || kind == 'D' || kind == 'E' || kind == 'K') {
        // the hub's part of an edge that goes directly
        mut r = 0
    } else {
        if kind == 'S' {
            // S: every part is ready; the links that this daemon dials
            mut r = direct_dials(g)
            // how many values the reader of each edge may have
            let k: i64 = 0
            while k < 1024 && 16 + k * 8 + 8 <= n {
                if direct_role(g, k) == 2 {
                    let c: i64 = __alloca(16)
                    __mem_store(c, ('C' << 32) | (k << 48))
                    __mem_store(c + 8, __mem_load(f + 16 + k * 8))
                    mut r = direct_out(direct_link(g, k), c, 16)
                }
                mut k = k + 1
            }
        }
        mut r = writer_add(w, f, n)
    }
}

// The part of g begins: the links that the other daemon dials wait for
// it.  This daemon dials its own links when the frame S comes (direct_dial
// below): by then every part is ready, so the other daemon knows the link.
fn direct_start(g: *Graph) (r: i64) {
    mut r = 0
    for k in 0..g.ndlinks {
        let l: *DLink = g.dlinks + k * __size_of(DLink)
        mut l.gr = g
        if l.peer == 0 {
            // the other daemon dials: it finds the link by its id, in a
            // place of the list that is free, or a new one
            if g_dlinks == 0 { mut g_dlinks = __malloc(4096 * 8) }
            let at: i64 = -1
            for j in 0..g_ndlinks {
                if at < 0 && __mem_load(g_dlinks + j * 8) == 0 { mut at = j }
            }
            if at < 0 && g_ndlinks < 4096 {
                mut at = g_ndlinks
                mut g_ndlinks = g_ndlinks + 1
            }
            if at >= 0 { __mem_store(g_dlinks + at * 8, i64(l)) }
        }
    }
}

// Every part of g is ready: this daemon dials its links.
fn direct_dials(g: *Graph) (r: i64) {
    mut r = 0
    for k in 0..g.ndlinks {
        let l: *DLink = g.dlinks + k * __size_of(DLink)
        if l.peer != 0 && l.dialed == 0 {
            mut l.dialed = 1
            mut r = hub_spawn(g, __coro_create(direct_dial, l))
        }
    }
}

// The link l of g has broken: the part ends, and so the graph.
fn direct_broken(l: *DLink, why: string) (r: i64) {
    let g: *Graph = l.gr
    mut r = 0
    if l.state < 2 {
        mut l.state = 2
        if g.state < 2 && g.writer != 0 {
            // the hub hears why, as from a part that ends with status 1
            let n: i64 = __str_len(why)
            mut r = hub_head(&g.writer.buf, 'Q', 0, 1, n)
            mut r = buf_bytes(&g.writer.buf, why + 0, n)
            mut r = writer_wake(g.writer)
        }
        mut r = hub_over(l.gr, why, 0)
        mut r = hub_wake(l.gr)
    }
}

// A socket to wait on for a time (__io_wait_until): nothing ever comes to
// it.  -2 when there is none.
fn direct_sleeper() (r: i64) {
    if g_dsleep == -1 {
        let pair: i64 = __malloc(16)
        mut g_dsleep = -2
        if proc_pair(pair) >= 0 { mut g_dsleep = proc_pair_fd(pair, 0) }
    }
    mut r = g_dsleep
}

// The link l is there: head (the answer to the request, or "") and what
// waited for it go, and what comes from it goes to the part.
fn direct_up(l: *DLink, fd: i64, s: i64, head: string) (r: i64) {
    let g: *Graph = l.gr
    mut l.fd = fd
    mut l.secure = s
    mut l.writer = writer_new(g, 0, fd, 0, 0)
    mut l.writer.secure = s
    mut l.state = 1
    mut r = buf_bytes(&l.writer.buf, head + 0, __str_len(head))
    mut r = writer_add(l.writer, buf_ptr(&l.out), buf_len(&l.out))
    mut r = buf_clear(&l.out)
}

// Frames from the link go to the part, the whole ones at once.
fn direct_in(l: *DLink) (r: i64) {
    let g: *Graph = l.gr
    let b: *Buf = &l.got
    let at: i64 = 0
    let go: i64 = 1
    let w: *Writer = hub_part(g, 0).writer
    mut r = 0
    while go == 1 {
        mut go = 0
        if at + 16 <= buf_len(b) {
            let n: i64 = (__mem_load(buf_ptr(b) + at) & 4294967295) + 16
            if at + n <= buf_len(b) {
                mut at = at + n
                mut go = 1
            }
        }
    }
    if at > 0 {
        if w != 0 && g.state < 2 { mut r = writer_add(w, buf_ptr(b), at) }
        mut r = buf_drop(b, at)
    }
}

// The side that dials: connect, the handshake with the secret, the
// request, and then the frames.
coro direct_dial(l: *DLink) {
    let g: *Graph = l.gr
    let ok: i64 = 0
    let e: i64 = 0
    let fd: i64 = -1
    // the connection and the handshake have g_read seconds (link.al)
    let due: i64 = __clock_ns() + g_read * 1000000000
    let s: i64 = 0
    let b: *Buf = &l.got
    // the address, as far_url reads it
    let p: *Part = __malloc(__size_of(Part))
    if far_url(p, l.peer) == 1 {
        mut fd = net_connect(&p.ip, p.port)
    }
    mut e = __release(i64(p), __size_of(Part))
    // direct_end can end the wait
    mut l.fd = fd
    if fd >= 0 {
        mut e = io_wait_write_until(fd, due)
        if e > 0 && net_connected(fd) >= 0 { mut ok = 1 }
    }
    if ok == 1 {
        // the id, then the handshake
        let head: i64 = __malloc(48)
        mut e = buf_copy(head, "dfvm-l1\n", 8)
        mut e = buf_copy(head + 8, i64(&l.id), 32)
        mut e = net_send(fd, head, 40)
        let sent: i64 = e
        mut e = __release(head, 48)
        mut e = sent
        mut s = i64(secure_new(1, view([u8], l.key, 32)))
        if e != 40 || s == 0 { mut ok = 0 }
    }
    if ok == 1 {
        mut e = secure_push(s, fd)
        let step: i64 = 0
        while ok == 1 && step < 2 {
            mut e = io_wait_read_until(fd, due)
            if e <= 0 { mut ok = 0 }
            if ok == 1 {
                mut e = secure_recv(s, fd, b)
                if e == 0 || e < -1 { mut ok = 0 }
            }
            if step == 0 && secure_ready(s) == 1 {
                mut step = 1
                let q: *Buf = __malloc(24)
                mut e = buf_init(q, 256)
                mut e = buf_str(q, "POST /v1/links/")
                mut e = buf_str(q, i64(&l.id))
                mut e = buf_str(q, " HTTP/1.1\r\nHost: dfvmd\r\nConnection: Upgrade\r\nUpgrade: dfvm-edge\r\nContent-Length: 0\r\n\r\n")
                mut e = secure_send(s, fd, buf_ptr(q), buf_len(q))
                mut e = secure_push(s, fd)
                mut e = buf_free(q)
            }
            if step == 1 {
                let k: i64 = far_answer(b)
                if k < 0 { mut ok = 0 }
                if k > 0 {
                    if k != 101 { mut ok = 0 }
                    mut e = buf_drop(b, g_ans_at + g_ans_len)
                    mut step = 2
                }
            }
            if secure_refused(s) == 1 { mut ok = 0 }
        }
    }
    if ok == 1 && l.state == 0 && g.state < 2 {
        mut e = direct_up(l, fd, s, "")
        // signs of life both ways, as on the links to the hub
        mut l.life = link_new(1, fd, s)
        mut e = direct_in(l)
        mut e = direct_run(l)
    } else {
        if fd >= 0 { mut e = net_close(fd) }
        if s != 0 { mut e = secure_free(s) }
        mut l.fd = -1
        if g.state < 2 { mut e = direct_broken(l, "a direct edge: cannot reach the other daemon (DAEMON.md, \"Edges between daemons\")") }
    }
    mut e = hub_less(g)
}

// Read the link until it ends: when the graph is over here and all is
// sent, this side ends sending, and the other side ends the link when its
// part has ended.  A link that ends before its part breaks the graph only
// when it fails: what the other part sent came before its end.
coro direct_read(l: *DLink) {
    let e: i64 = 0
    let go: i64 = 1
    let broke: i64 = 0
    let due: i64 = 0
    mut e = link_reads(l.life, 1)
    while go == 1 {
        mut e = io_wait_read_until(l.fd, __clock_ns() + 100000000)
        if e > 0 {
            mut e = secure_recv(l.secure, l.fd, &l.got)
            if e > 0 {
                mut e = direct_in(l)
            } else if e != -1 {
                mut go = 0
                if e < -1 { mut broke = 1 }
            }
        }
        if direct_wind(l, l.fd) == 1 { mut go = 0 }
    }
    // whoever knows why says it first (see the top)
    mut due = direct_due(l, broke)
    while l.gr.state < 2 && __clock_ns() < due && direct_sleeper() >= 0 {
        mut e = io_wait_read_until(direct_sleeper(), __clock_ns() + 20000000)
    }
    mut e = direct_why(l, broke)
    mut e = link_drop(l.life)
    mut l.life = 0
    mut l.state = 2
    mut e = writer_end(l.writer, 1)
    mut e = hub_less(l.gr)
}

// The link l has ended, and broke is 1 when it broke: until when this
// daemon waits before it says why (see the top), or 0 when it has nothing
// to say.  Nothing came from the other daemon for g_silence seconds, or
// the link broke.
fn direct_due(l: *DLink, broke: i64) (r: i64) {
    mut r = 0
    if link_silent(l.life) == 1 {
        mut r = __clock_ns() + DIRECT_GRACE_SILENT
    } else if broke == 1 {
        mut r = __clock_ns() + DIRECT_GRACE
    }
}

// After that wait: why the link l ended, for the hub, when the graph
// still goes on.  That ends the graph.
fn direct_why(l: *DLink, broke: i64) (r: i64) {
    mut r = 0
    if l.gr.state < 2 {
        if link_silent(l.life) == 1 {
            mut r = direct_broken(l, "a direct edge: no sign of life from the other daemon")
        } else if broke == 1 {
            mut r = direct_broken(l, "a direct edge: the link to the other daemon broke")
        }
    }
}

// The graph is over here: when all is sent, this side ends sending, and
// the other daemon has g_silence seconds to end the link (link.al): a
// daemon that stops answering keeps no part waiting.  1 when it is time to
// stop waiting for it.
fn direct_wind(l: *DLink, fd: i64) (r: i64) {
    mut r = 0
    if l.gr.state == 2 {
        if l.over == 0 { mut l.over = __clock_ns() }
        if l.shut == 0 && l.writer.state == 3 {
            mut r = proc_shutdown_send(fd)
            mut l.shut = 1
        }
        mut r = 0
        if __clock_ns() - l.over > g_silence * 1000000000 {
            mut r = writer_end(l.writer, 2)
            mut r = proc_shutdown(fd)
            mut r = 1
        }
    }
}

fn direct_run(l: *DLink) (r: i64) {
    mut r = hub_spawn(l.gr, __coro_create(direct_read, l))
}

// === The side that waits ===

// A connection began with "dfvm-l1\n": the link of its id, after the 40
// bytes at p, or 0.
fn direct_waiting(p: i64) (r: *DLink) {
    mut r = 0
    for k in 0..g_ndlinks {
        let l: *DLink = __mem_load(g_dlinks + k * 8)
        if l != 0 {
            if same(view([u8], p + 8, 32), i64(&l.id)) == 1 && l.state == 0 { mut r = l }
        }
    }
}

// The connection on fd came for the link l: it may ask for it only.
fn direct_conn_add(fd: i64, l: *DLink) (r: i64) {
    if g_dconns == 0 { mut g_dconns = __malloc(4096 * 16) }
    mut r = 0
    let k: i64 = 0
    let free: i64 = -1
    while k < g_ndconns {
        if __mem_load(g_dconns + k * 16) == fd || __mem_load(g_dconns + k * 16) < 0 { mut free = k }
        mut k = k + 1
    }
    if free < 0 && g_ndconns < 4096 {
        mut free = g_ndconns
        mut g_ndconns = g_ndconns + 1
    }
    if free >= 0 {
        __mem_store(g_dconns + free * 16, fd)
        __mem_store(g_dconns + free * 16 + 8, i64(l))
    }
}

// The link that the connection on fd came for, or 0 for a connection of
// another kind.
fn direct_conn(fd: i64) (r: *DLink) {
    mut r = 0
    for k in 0..g_ndconns {
        if __mem_load(g_dconns + k * 16) == fd { mut r = __mem_load(g_dconns + k * 16 + 8) }
    }
}
fn direct_conn_drop(fd: i64) (r: i64) {
    for k in 0..g_ndconns {
        if __mem_load(g_dconns + k * 16) == fd { __mem_store(g_dconns + k * 16, -1) }
    }
    mut r = 0
}

// The graph g has ended (once its part has, the part's frames are all
// sent): its links leave the list of those that wait, and their
// connections end, which ends who waits on them.
fn direct_end(g: *Graph) (r: i64) {
    mut r = 0
    for k in 0..g_ndlinks {
        let l: *DLink = __mem_load(g_dlinks + k * 8)
        if l != 0 {
            if l.gr == g { __mem_store(g_dlinks + k * 8, 0) }
        }
    }
    for k in 0..g.ndlinks {
        let l: *DLink = g.dlinks + k * __size_of(DLink)
        if l.state == 1 {
            // what is left goes, then the reader ends sending
            mut r = writer_end(l.writer, 1)
        }
        if l.state == 0 && l.fd >= 0 {
            // a link that is not there yet ends
            mut r = proc_shutdown(l.fd)
            mut l.state = 2
        }
    }
}

// Every coroutine of g has ended: give back what its links have.  On the
// side that waits, the connection is that of a request, and goes with it.
fn direct_free(g: *Graph) (r: i64) {
    mut r = 0
    for k in 0..g_ndlinks {
        let l: *DLink = __mem_load(g_dlinks + k * 8)
        if l != 0 {
            if l.gr == g { __mem_store(g_dlinks + k * 8, 0) }
        }
    }
    for k in 0..g.ndlinks {
        let l: *DLink = g.dlinks + k * __size_of(DLink)
        mut r = __release(l.key, 32)
        if g.droles != 0 {
            if l.peer != 0 {
                if l.fd >= 0 { mut r = net_close(l.fd) }
                if l.secure != 0 { mut r = secure_free(l.secure) }
                mut r = __release(l.peer, __str_len(l.peer) + 1)
            }
            mut r = writer_free(l.writer)
            mut r = buf_free(&l.out)
            mut r = buf_free(&l.got)
            mut r = buf_free(&l.rest)
        }
    }
    // a connection that came for a link of g may make no request now
    for k in 0..g_ndconns {
        let l: i64 = __mem_load(g_dconns + k * 16 + 8)
        if l >= g.dlinks && l < g.dlinks + g.ndlinks * __size_of(DLink) {
            if g_dnone == 0 {
                mut g_dnone = __malloc(__size_of(DLink))
                let n: *DLink = g_dnone
                mut n.state = 2
            }
            __mem_store(g_dconns + k * 16 + 8, g_dnone)
        }
    }
    mut r = __release(g.dlinks, 64 * __size_of(DLink) + 64)
    if g.droles != 0 { mut r = __release(g.droles, 1024 * 8) }
    mut g.dlinks = 0
    mut g.droles = 0
    mut g.ndlinks = 0
}

// The side that waits: the connection c came for the link l and asked for
// it (POST /v1/links/ID).  It answers, and reads the link until it ends.
coro direct_accept(c: *Http, l: *DLink, done: i64) {
    let g: *Graph = l.gr
    let fd: i64 = http_fd(c)
    let e: i64 = 0
    let go: i64 = 1
    let broke: i64 = 0
    let due: i64 = 0
    mut e = http_last(c)
    if l.state == 0 && g.state < 2 {
        mut e = direct_up(l, fd, conn_secure(c), "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: dfvm-edge\r\n\r\n")
        mut l.life = conn_link(c)
        mut e = link_reads(l.life, 1)
        // what the other daemon sent behind its request
        mut e = http_next(c)
        while go == 1 {
            if buf_len(&c.got) > 0 {
                mut e = buf_add(&l.got, buf_view(&c.got))
                mut e = buf_clear(&c.got)
                mut e = direct_in(l)
            }
            mut e = io_wait_read_until(fd, __clock_ns() + 100000000)
            if e > 0 {
                mut e = conn_recv(c)
                if e == 0 || e < -1 {
                    mut go = 0
                    if e < -1 { mut broke = 1 }
                }
            }
            if direct_wind(l, fd) == 1 { mut go = 0 }
        }
        // whoever knows why says it first (see the top)
        mut due = direct_due(l, broke)
        while g.state < 2 && __clock_ns() < due && direct_sleeper() >= 0 {
            mut e = io_wait_read_until(direct_sleeper(), __clock_ns() + 20000000)
        }
        mut e = direct_why(l, broke)
        mut e = link_reads(l.life, 0)
        mut l.life = 0
        mut l.state = 2
        mut e = writer_end(l.writer, 1)
        // the writer has sent all before the connection goes
        while l.writer.state < 3 { mut e = __chan_recv_b(l.writer.ended) }
    }
    mut e = __chan_send(done, 1)
    mut e = hub_less(g)
}
