// standby.al: graphs that outlive the daemon that started them (a part of
// dfvmd.al)
//
// The request for a graph may name other daemons as its standby.  One of
// them follows the graph and can take it over:
//
//   POST   /v1/programs/ID/standby     follow a graph, for another daemon
//   GET    /v1/graphs/KEY/lines?from=N the answer to the client from line N
//                                      on; on a daemon that follows the
//                                      graph: take it over first
//   DELETE /v1/graphs/KEY              stop the graph
//
// KEY is the key of the graph, which its first line has.
//
// Following.  Everything that changes the state of a graph is an event: a
// frame from a part, a lost part, a page that joins, the end.  The hub
// (the daemon that runs the graph) does the steps for an event in one
// go, and they depend on nothing but the state and the event.  So the
// hub sends the standby its state once, and after that the events; the
// standby does the same steps with its copy, which has no processes and no
// connections.  Where the steps would send something to a part, that goes
// nowhere; what goes to the client and to pages is kept.
//
// What others see.  The standby says up to which event it has come.  The
// hub gives the client and the pages outside groups only what comes from
// those events.  So they never know more than the standby does.  All
// others may: their work is done again.
//
// Taking over.  The client decides.  When it loses its connection, it goes
// to the hub again or to the standby, and says how many lines it has.  The
// standby then stops listening to the hub.  From there on
//
//   - the values on which hosts of groups worked go to other hosts
//   - the parts outside groups start again (again.al); "here" is now the
//     new daemon
//   - pages outside groups come and go on where they were: both sides
//     count the bytes of their frames and send again what the other one
//     does not have
//   - the next daemon of the list becomes the standby
//
// The old hub, when it still runs, hears from the standby that it is not
// the hub any more.  When it has lost the standby and the client, it
// cannot know that; it gives nothing more to pages then, and stops when the
// client does not come back.
//
// Waits for a host, a page or the client are counted in seconds in which
// this daemon runs: after a pause (the computer slept) all have their time
// again.
//
// The fields of a graph for this are those of the struct Graph (graph.al)
// from standby to me_no, but record_bytes and record_most (again.al); a
// page outside a group has those of a Part from frames to agreed, and
// pos_at_event.  behind_wake is for every graph.

let g_stand_wait: i64 = 2000000000  // before the standbys are called again

// === Events ===
//
// A frame to the standby has the head of other frames, with the number of
// the part for the edge and 8 bytes for the count.  The kinds:
//
//   N   the state (count 1: more of it follows)
//   F   a frame from the part
//   L   the part is lost; count 1: for good; the reason
//   B   the part begins again
//   J   the page has joined, W it is away
//   O   the graph is over; count 1: its time was; why, a zero byte, host
//   T   a line for the client
//   H   the standby, a text
//   Z   the last line was sent
//   Q   the client has got all: forget the graph
//   C   a result of the part that waited for the copies of its objects
//       (replicas.al): count is the number of its value; then the edge
//       and how it went, 8 bytes each: 1 it counts, 2 it is lost with
//       its host
//   M   the first value of an edge that a node with memo reads was
//       looked up (memo.al): count is the edge; without a payload it was
//       not done before, else the payload is what the node sent for it
//       then
//
// and from the standby:
//
//   A   count is the number of the last event that it has
//   T   it runs the graph now

// Something happens to the graph g: an event of the kind for the part p (or
// 0) with a number and a text.  1 when event_end has to look at what the
// steps did, 0 when they belong to the steps of another event.  A graph
// without a standby has its events too: nobody hears of them, but after
// the steps of each the hub looks at what waits (hub_after).
fn event_begin(g: *Graph, kind: i64, p: *Part, n: i64, s: [u8]) (r: i64) {
    mut r = 0
    if g.in_event == 0 {
        mut g.in_event = 1
        if g.standby == 1 {
            mut g.event = g.event + 1
            if g.standby_state >= 2 {
                let i: i64 = 0
                let w: *Writer = g.standby_part.writer
                if p != 0 {
                    mut i = p.no
                }
                mut r = hub_head(&w.buf, kind, i, n, s.len)
                mut r = writer_add(w, s.ptr, s.len)
            }
        }
        mut r = 1
    }
}

// After the steps of an event of the hub: the results that wait for the
// copies of their objects (replicas.al), and the values of nodes that say
// memo (memo.al), are looked at.  What comes of that are events of their
// own.
fn hub_after(g: *Graph) (r: i64) {
    mut r = 0
    if g.after_busy == 0 && g.follows == 0 && g.only_part == 0 {
        mut g.after_busy = 1
        while (g.pend_due == 1 || g.memo_due == 1) && g.state == 1 && g.in_event == 0 {
            if g.pend_due == 1 {
                mut g.pend_due = 0
                mut r = pend_look(g)
            }
            if g.memo_due == 1 && g.state == 1 {
                mut g.memo_due = 0
                mut r = memo_look(g)
            }
        }
        mut g.after_busy = 0
    }
    mut r = 0
}

fn event_end(g: *Graph, top: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if top == 1 && g.standby == 0 {
        mut g.in_event = 0
        mut r = hub_after(g)
    }
    if top == 1 && g.standby == 1 {
        mut r = again_trim(g)
        mut g.in_event = 0
        let end: i64 = g.lines_bytes + buf_len(&g.lines)
        if g.follows == 0 {
            // what came out of it may go when the standby has the event
            let wait: i64 = g.hidden
            if g.standby_state == 3 {
                mut wait = 1
            }
            if end != g.lines_at_event {
                mut g.lines_at_event = end
                mut r = event_mark(g, wait, 0, end, i64(&g.lines_may))
            }
            while i < g.nparts {
                let p: *Part = hub_part(g, i)
                if p.again == 3 {
                    let to: i64 = p.frames_gone + buf_len(&p.frames)
                    if to != p.pos_at_event {
                        mut p.pos_at_event = to
                        mut r = event_mark(g, wait, i + 1, to, i64(&p.frames_may))
                        mut r = page_feed(p)
                    }
                }
                mut i = i + 1
            }
            mut r = client_feed(g)
        }
        mut r = lines_trim(g)
        mut r = hub_after(g)
    }
    mut r = 0
}

// Up to the position to may go what the number which of the list has: at
// once, or when the standby has the event.  may is where that is noted.
fn event_mark(g: *Graph, wait: i64, which: i64, to: i64, may: i64) (r: i64) {
    let m: i64 = __alloca(32)
    mut r = 0
    if wait == 0 {
        __mem_store(may, to)
    } else {
        __mem_store(m, g.event)
        __mem_store(m + 8, which)
        __mem_store(m + 16, to)
        mut r = buf_bytes(&g.marks, m, 24)
    }
}

// The standby has the events up to number n (-1: all may go without it).
fn event_seen(g: *Graph, n: i64) (r: i64) {
    let b: *Buf = &g.marks
    let at: i64 = g.marks_done
    let go: i64 = 1
    let i: i64 = 0
    mut r = 0
    if n >= 0 {
        mut g.event_had = n
    }
    while go == 1 && at < buf_len(b) {
        let m: i64 = buf_ptr(b) + at
        if __mem_load(m) <= n || n < 0 {
            if __mem_load(m + 8) == 0 {
                mut g.lines_may = __mem_load(m + 16)
            } else {
                let pm = hub_part(g, __mem_load(m + 8) - 1)
                mut pm.frames_may = __mem_load(m + 16)
            }
            mut at = at + 24
        } else {
            mut go = 0
        }
    }
    if at * 2 > buf_len(b) {
        mut r = buf_drop(b, at)
        mut at = 0
    }
    mut g.marks_done = at
    while i < g.nparts {
        if hub_part(g, i).again == 3 {
            mut r = page_feed(hub_part(g, i))
        }
        mut i = i + 1
    }
    mut r = client_feed(g)
    mut r = hub_next(g)
}

// === The lines for the client ===

// A line that is not part of another event: the text in the buffer b.
fn hub_say(g: *Graph, b: *Buf) (r: i64) {
    let top: i64 = event_begin(g, 'T', 0, 0, buf_view(b))
    mut r = hub_line(g, b)
    mut r = event_end(g, top)
}

// The line in the buffer b, with its end.
fn lines_add(g: *Graph, b: *Buf) (r: i64) {
    mut r = buf_add(&g.lines, buf_view(b))
    mut g.nlines = g.nlines + 1
}

// Keep the last 32 MiB of the lines: the client may come back for what was
// on its way to it.
fn lines_trim(g: *Graph) (r: i64) {
    let b: *Buf = &g.lines
    mut r = 0
    if buf_len(b) > 50331648 {
        let s: [u8] = buf_view(b)
        let to: i64 = s.len - 33554432
        if g.follows == 0 && to > g.lines_sent - g.lines_bytes {
            mut to = g.lines_sent - g.lines_bytes
        }
        let i: i64 = 0
        let cut: i64 = 0
        let n: i64 = 0
        while i < to {
            mut i = i + 1
            if s[i - 1] == '\n' {
                mut cut = i
                mut n = n + 1
            }
        }
        if cut > 1048576 {
            mut g.lines_gone = g.lines_gone + n
            mut g.lines_bytes = g.lines_bytes + cut
            mut r = buf_drop(b, cut)
        }
    }
}

// Where the line number n begins, or -1 when it is gone or not there yet.
fn lines_find(g: *Graph, n: i64) (r: i64) {
    let s: [u8] = buf_view(&g.lines)
    let k: i64 = n - g.lines_gone
    let i: i64 = 0
    mut r = -1
    if k >= 0 && n <= g.nlines {
        while k > 0 && i < s.len {
            if s[i] == '\n' {
                mut k = k - 1
            }
            mut i = i + 1
        }
        mut r = g.lines_bytes + i
    }
}

// Send the client what it may have.
fn client_feed(g: *Graph) (r: i64) {
    let a: *Part = g.client_part
    let sent: i64 = g.lines_sent
    let may: i64 = g.lines_may
    let from: i64 = g.lines_bytes
    mut r = 0
    if a != 0 {
        if a.bits == 0 {
            let c: i64 = a.sock
            let s: [u8] = buf_view(&g.lines)
            if may > sent {
                mut r = http_chunk(c, s[sent - from..may - from])
                mut sent = may
                mut g.lines_sent = sent
                mut g.client_told = __clock_ns()
                mut r = writer_wake(a.writer)
            }
            if g.last_line == 1 && sent == from + s.len {
                mut r = http_chunk_end(c)
                mut r = writer_end(a.writer, 1)
                mut a.bits = 1
                mut g.client_done = 1
                mut r = __chan_send(a.retry_at, 1)
            }
        }
    }
}

// === Clients ===
//
// The record of a client is a Part of the kind 5: gr, kind, writer, coros;
// bits is 0 while it is there, 1 when it has been sent all, 2 when it is
// gone or another connection has come for it; sock is its connection and
// retry_at a channel that wakes its coroutine in serve.

// The client of the graph g at the connection c has from lines.
fn client_new(g: *Graph, c: *Http, from: i64) (r: *Part) {
    let old: *Part = g.client_part
    let pos: i64 = lines_find(g, from)
    let e: i64 = 0
    if old != 0 {
        mut e = client_stop(old)
    }
    mut r = __malloc(__size_of(Part))
    mut r.gr = g
    mut r.kind = 5
    mut r.sock = i64(c)
    mut r.retry_at = __chan_create(1)
    mut e = http_last(c)
    mut e = http_head(c, 200, "application/x-ndjson", -1, "Cache-Control: no-store\r\n")
    mut r.writer = writer_new(g, r, http_fd(c), c, 0)
    mut e = part_spawn(g, r, __coro_create(client_watch, r, http_fd(c)))
    mut g.client_part = r
    mut g.nclients = g.nclients + 1
    mut g.lines_sent = pos
    if g.hidden == 1 {
        // the client came here and not to the standby, so this is the hub
        mut g.hidden = 0
        mut e = event_seen(g, -1)
    }
    mut e = client_feed(g)
    mut e = hub_look(g)
    mut e = hub_next(g)
}

fn client_stop(a: *Part) (r: i64) {
    mut r = 0
    if a.bits == 0 {
        mut a.bits = 2
        mut r = writer_end(a.writer, 2)
        mut r = __chan_send(a.retry_at, 1)
    }
}

coro client_watch(a: *Part, fd: i64) {
    let e: i64 = io_wait_read(fd)
    if net_gone(fd) == 1 {
        mut e = client_stop(a)
    }
    mut e = part_end(a.gr, a)
}

// Nothing works for the client a any more.
fn client_free(a: *Part) (r: i64) {
    let g: *Graph = a.gr
    if g.client_part == a {
        mut g.client_part = 0
        mut g.client_away = __clock_ns()
    }
    mut g.nclients = g.nclients - 1
    mut r = writer_free(a.writer)
    mut r = __chan_free(a.retry_at)
    mut r = __release(a, __size_of(Part))
    mut r = hub_look(g)
    mut r = hub_wake(g)
}

// The graph with the key k that this daemon runs or follows, but not the
// graph no, or 0.
fn graph_key(k: [u8], no: *Graph) (r: *Graph) {
    let g: *Graph = g_graphs
    mut r = 0
    while g != 0 && r == 0 {
        if g.standby == 1 && g.handed_over == 0 && g != no {
            if hub_same(cs(i64(&g.key)), k) == 1 {
                let f: *Follow = g.follow
                mut r = g
                if f != 0 {
                    // one that is to be forgotten does not count
                    if f.mode > 1 {
                        mut r = 0
                    }
                }
            }
        }
        mut g = g.next
    }
}

// The graph with the key in the path p of a request, or 0.
fn graph_find(p: [u8]) (r: *Graph) {
    mut r = 0
    if p.len >= 43 {
        mut r = graph_key(p[11..43], 0)
    }
}

// GET /v1/graphs/KEY/lines?from=N: the graph, which runs on this daemon
// from now on, and g_from lines are there already; 0 when the answer is an
// error.
let g_from: i64 = 0
fn client_request(c: *Http) (r: *Graph) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let g: *Graph = graph_find(p)
    let from: i64 = 0
    let e: i64 = 0
    mut r = 0
    if q.len > 0 {
        let w: i64 = query_find(q[1..], "from")
        if w != 0 {
            mut from = number(cs(w))
            mut e = cat_free(w)
        }
    }
    if g == 0 {
        mut e = refuse(c, 404, "no such graph: it has ended, or this daemon does not follow it")
    } else if lines_find(g, from) < 0 {
        mut e = refuse(c, 409, "this daemon does not have the line that comes next")
    } else {
        if g.follows == 1 {
            mut e = stand_take(g)
        }
        mut g_from = from
        mut r = g
    }
}

// === Pages that go on where they were ===

// Send the page of the part p what it may have.
fn page_feed(p: *Part) (r: i64) {
    let w: *Writer = p.writer
    let from: i64 = p.frames_gone
    let sent: i64 = p.frames_sent
    let may: i64 = p.frames_may
    mut r = 0
    if w != 0 && p.agreed == 1 && may > sent {
        if w.conn != 0 {
            mut r = writer_add(w, buf_ptr(&p.frames) + sent - from, may - sent)
            mut p.frames_sent = may
        }
    }
}

// The page has the frames up to the position n.  1, or 0 when that cannot
// be.
fn page_has(p: *Part, n: i64) (r: i64) {
    let from: i64 = p.frames_gone
    mut r = 0
    if n >= from && n <= from + buf_len(&p.frames) {
        let e: i64 = buf_drop(&p.frames, n - from)
        mut p.frames_gone = n
        mut r = 1
    }
}

// The first frame on a new connection of a page: A, with how many bytes of
// frames the page has got and how many it has sent in all.
fn page_hello(g: *Graph, p: *Part, kind: i64, s: [u8]) (r: i64) {
    let w: *Writer = p.writer
    let ok: i64 = 0
    mut r = 0
    if kind == 'A' && s.len == 16 {
        if __mem_load(s.ptr + 8) >= p.came {
            mut ok = page_has(p, __mem_load(s.ptr))
        }
    }
    if ok == 1 {
        mut p.agreed = 1
        if g.follows == 0 && w != 0 {
            mut r = hub_head(&w.buf, 'A', 0, 0, 8)
            mut r = writer_add(w, i64(&p.came), 8)
            mut p.frames_sent = __mem_load(s.ptr)
            if p.frames_may < p.frames_sent {
                // it has seen this already
                mut p.frames_may = p.frames_sent
            }
        }
        if (p.bits & 2) != 0 {
            mut r = hub_event(g, p, "away", 0)
        }
    } else {
        // another page, or this daemon does not know what the page has seen
        mut p.bits = p.bits & (-17)
        mut p.away = 1
        if g.follows == 0 && w != 0 {
            if w.conn != 0 {
                mut r = page_bye(w.conn, p.page_link, 0, 0, "this page cannot go on in the graph: it has another state than the daemon")
            }
            mut r = writer_end(w, 2)
        }
    }
}

// A frame of n bytes came from such a page and was done.  Tell it now and
// then how much came: it keeps what it has sent until then.
fn page_count(p: *Part, n: i64) (r: i64) {
    let all: i64 = p.came + n
    mut r = 0
    mut p.came = all
    if all - p.came_known >= 65536 {
        mut p.came_known = all
        mut r = hub_head(&p.frames, 'A', 0, 0, 8)
        mut r = buf_bytes(&p.frames, i64(&p.came), 8)
    }
}

// The page of the part p is there.
fn page_enter(p: *Part) (r: i64) {
    let g: *Graph = p.gr
    let top: i64 = event_begin(g, 'J', p, 0, view([u8], "", 0))
    mut p.bits = p.bits | 16
    mut p.away = 0
    mut p.agreed = 0
    if g.standby_url != 0 {
        mut r = page_standby(p, cs(g.standby_url))
    }
    mut r = event_end(g, top)
}

// Tell the page where the standby is: an address, or no bytes.
fn page_standby(p: *Part, url: [u8]) (r: i64) {
    let o = part_out(p)
    mut r = hub_head(o, 'H', 0, 0, url.len)
    mut r = buf_add(o, url)
    mut r = part_wake(p)
}

// Its connection is gone, but it may come back.
fn page_away(p: *Part) (r: i64) {
    let g: *Graph = p.gr
    let top: i64 = event_begin(g, 'W', p, 0, view([u8], "", 0))
    mut p.bits = p.bits & (-17)
    mut p.away = 1
    mut p.away_since = __clock_ns()
    mut p.agreed = 0
    mut r = hub_event(g, p, "away", 1)
    mut r = event_end(g, top)
}

// === The link to the standby ===

// A daemon that may be the standby of a graph (g.standbys).
struct Standby {
    url: i64,           // its address, a text of cat
    token: i64          // its token, a text of cat
}

// The daemons that the node v of the request s names: for the graph g.  1,
// or 0 after the answer for c: an error.
fn stand_places(g: *Graph, c: *Http, s: [u8], tape: [i64], v: i64) (r: i64) {
    let n: i64 = 1
    let i: i64 = 0
    let e: i64 = 0
    let list: *Standby = __malloc(8 * __size_of(Standby))
    let probe: *Part = __alloca(__size_of(Part))
    if json_kind(tape, v) == JSON_ARRAY {
        mut n = json_count(tape, v)
    }
    mut g.standbys = list
    mut r = 1
    if n > 8 {
        mut r = 0
        mut e = refuse(c, 400, "standby: more than 8 daemons")
    }
    while i < n && r == 1 {
        let o: i64 = v
        if json_kind(tape, v) == JSON_ARRAY {
            mut o = json_item(tape, v, i)
        }
        let url: i64 = 0
        let token: i64 = 0
        if json_kind(tape, o) == JSON_STRING {
            let w: i64 = hub_string(s, tape, o)
            if hosts_file(cs(w)) == 1 {
                mut url = g_host_url
                mut token = g_host_token
            }
            mut e = cat_free(w)
        }
        if json_kind(tape, o) == JSON_OBJECT {
            let a: i64 = json_member(s, tape, o, "url")
            let b: i64 = json_member(s, tape, o, "token")
            if a >= 0 && b >= 0 {
                mut url = hub_string(s, tape, a)
                mut token = hub_string(s, tape, b)
            }
        }
        if url == 0 {
            mut r = 0
            mut e = refuse(c, 400, "standby: a daemon is its name in the file hosts, or {\"url\":...,\"token\":...}, or a list of them")
        } else {
            mut list[i].url = url
            mut list[i].token = token
            mut i = i + 1
            mut g.nstandbys = i
            if far_url(probe, url) == 0 {
                mut r = 0
                mut e = hub_refuse(c, 400, "standby: not an address like http://192.0.2.1:3386: ", url)
            }
        }
    }
}

// The graph g may have a standby: the fields for that.
fn stand_setup(g: *Graph) (r: i64) {
    let i: i64 = 0
    mut g.standby = 1
    mut g.standby_no = -1
    mut g.standby_part = __malloc(__size_of(Part))
    mut g.record_most = g_record
    mut g.client_away = __clock_ns()
    mut g.started = __clock_ns()
    mut g.client_told = __clock_ns()
    mut r = hub_key(i64(&g.me))
    mut r = buf_init(&g.lines, 16384)
    mut r = buf_init(&g.marks, 4096)
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if p.kind == 3 && p.group == 0 {
            mut p.again = 3
            mut r = buf_init(&p.frames, 4096)
        }
        mut i = i + 1
    }
    let q: *Part = g.standby_part
    mut q.gr = g
    mut q.no = 0
    mut q.kind = 4
    mut r = buf_init(&q.got, 4096)
    if g.groups_wake == 0 {
        mut g.groups_wake = __chan_create(1)
    }
}

// The keys of the last graphs that have ended here: an old hub that calls
// this daemon as its standby must not begin again.
let g_ended_keys: i64 = 0
let g_ended_next: i64 = 0

fn stand_ended(k: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < 256 && g_ended_keys != 0 && r == 0 {
        mut r = hub_same(view([u8], g_ended_keys + i * 32, 32), k)
        mut i = i + 1
    }
}

// Give back what stand_setup and stand_places made.
fn stand_free(g: *Graph) (r: i64) {
    let i: i64 = 0
    if g.follows == 0 && g.handed_over == 0 {
        if g_ended_keys == 0 {
            mut g_ended_keys = __malloc(256 * 32)
        }
        mut r = buf_copy(g_ended_keys + g_ended_next * 32, i64(&g.key), 32)
        mut g_ended_next = (g_ended_next + 1) % 256
    }
    let q: *Part = g.standby_part
    let list: *Standby = g.standbys
    mut r = buf_free(&g.lines)
    mut r = buf_free(&g.marks)
    if q != 0 {
        mut r = part_clear(q)
        mut r = buf_free(&q.got)
        if q.why_lost != 0 {
            mut r = cat_free(q.why_lost)
        }
        mut r = __release(q, __size_of(Part))
    }
    if list != 0 {
        while i < g.nstandbys {
            mut r = cat_free(list[i].url)
            mut r = cat_free(list[i].token)
            mut i = i + 1
        }
        mut r = __release(list, 8 * __size_of(Standby))
    }
    if g.standby_url != 0 {
        mut r = cat_free(g.standby_url)
    }
}

// When this daemon did not run for a while: that does not count.
fn stand_slept(g: *Graph, now: i64) (r: i64) {
    let gap: i64 = now - g.looked_at
    let i: i64 = 0
    mut r = 0
    if g.looked_at != 0 && gap > 3000000000 {
        mut g.client_away = g.client_away + gap
        while i < g.nparts {
            let p: *Part = hub_part(g, i)
            if p.none_since != 0 {
                mut p.none_since = p.none_since + gap
            }
            mut p.away_since = p.away_since + gap
            mut i = i + 1
        }
    }
    mut g.looked_at = now
}

// Looks, every second and when something happens, whether the graph g
// needs a standby, and calls the next one of the list.
fn stand_look(g: *Graph, now: i64) (r: i64) {
    let q: *Part = g.standby_part
    let n: i64 = g.nstandbys
    mut r = 0
    if g.standby_state == 0 && n > i64(g.me_no > 0) && now >= g.call_at {
        if q.coros == 0 {
            let k: i64 = (g.standby_no + 1) % n
            if k + 1 == g.me_no {
                mut k = (k + 1) % n
            }
            if g.hidden == 1 {
                // the same one: it says whether it is the hub now
                mut k = g.standby_no
            }
            let a: *Standby = &g.standbys[k]
            mut r = part_clear(q)
            mut r = buf_clear(&q.got)
            mut g.standby_no = k
            mut g.standby_state = 1
            mut q.bits = 0
            mut q.token = a.token
            mut q.token_len = buf_cstr_len(public(a.token))
            mut q.url = a.url
            mut q.name = a.url
            mut r = far_url(q, a.url)
            mut r = part_begin(q)
        }
    }
    // a line without text: the client sees that the daemon is there
    let c: *Part = g.client_part
    if c != 0 && now - g.client_told > 4000000000 {
        if c.bits == 0 {
            mut g.client_told = now
            mut r = http_chunk(c.sock, view([u8], "\n", 1))
            mut r = writer_wake(c.writer)
        }
    }
    if now - g.pages_heard > 4000000000 {
        mut g.pages_heard = now
        mut r = pages_greet(g)
    }
    if c == 0 && g.nclients == 0 && now - g.client_away > g_group_wait * 1000000000 {
        mut g.client_done = 1
        mut r = hub_over(g, "the client went away", 0)
    }
}

// An empty text to every page: it sees that this daemon is there.
fn pages_greet(g: *Graph) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        let w: *Writer = p.writer
        if p.kind == 3 && (p.bits & 24) == 16 && w != 0 {
            if w.conn != 0 && w.state == 0 {
                mut r = ws_put(&w.conn.out, 1, view([u8], "", 0))
                mut r = writer_wake(w)
            }
        }
        mut i = i + 1
    }
}

// The standby that the link q called has answered: it gets the state.
fn stand_begin(q: *Part) (r: i64) {
    let g: *Graph = q.gr
    let w: *Writer = q.writer
    let b: i64 = __alloca(32)
    let at: i64 = 0
    mut r = buf_init(b, 65536)
    mut r = stand_put(g, b)
    while at < buf_len(b) {
        let n: i64 = buf_len(b) - at
        let more: i64 = 0
        if n > 4194304 {
            mut n = 4194304
            mut more = 1
        }
        mut r = hub_head(&w.buf, 'N', 0, more, n)
        mut r = buf_bytes(&w.buf, buf_ptr(b) + at, n)
        mut at = at + n
    }
    // events wait behind it
    mut q.none_since = buf_len(b)
    mut q.ready_since = g.event
    mut r = buf_free(b)
    mut r = writer_wake(w)
    mut g.standby_state = 2
}

// A frame from the standby.
fn stand_frame(q: *Part, kind: i64, n: i64) (r: i64) {
    let g: *Graph = q.gr
    mut r = 0
    // what still comes from a link that was given up is not about the
    // standby of now
    if kind == 'A' && g.standby_state >= 2 && (q.bits & 40) == 0 {
        if g.standby_state == 2 {
            // it has the state and follows.  What goes out from now on
            // waits for it, this line first: who knows of the standby has
            // seen nothing that it does not know.
            mut g.standby_state = 3
            mut g.hidden = 0
            mut g.calls_vain = 0
            mut g.told_none = 0
            mut q.none_since = 0
            mut r = say_graph(g)
            mut r = say("the standby is ")
            mut r = say(q.url)
            mut r = say("\n")
            mut r = stand_tell(g, cs(q.url), 0)
        }
        mut r = event_seen(g, n)
    }
    if kind == 'T' {
        mut r = stand_taken(g, "the standby runs it now")
    }
}

// The line for the client and the frame for pages about the standby: its
// address, or no bytes when there is none, for the reason why.
fn stand_tell(g: *Graph, url: [u8], why: string) (r: i64) {
    let top: i64 = event_begin(g, 'H', 0, 0, url)
    let b = hub_scratch(g)
    let i: i64 = 0
    if g.standby_url != 0 {
        mut r = cat_free(g.standby_url)
        mut g.standby_url = 0
    }
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"standby\":")
    if url.len > 0 {
        mut g.standby_url = hub_copy(url)
        mut r = json_put_str(b, url)
    } else {
        mut r = buf_str(b, "null")
        if why != 0 {
            mut r = buf_str(b, ",\"lost\":")
            mut r = json_put_cstr(b, why)
        }
    }
    mut r = buf_byte(b, '}')
    mut r = hub_line(g, b)
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        let bits: i64 = p.bits & 24
        if p.again == 3 && bits == 0 {
            // it gets it when it comes back
            mut bits = 16
        }
        if p.kind == 3 && bits == 16 {
            mut r = page_standby(p, url)
        }
        mut i = i + 1
    }
    mut r = event_end(g, top)
}

// The standby, or the one that was called, is not there: the graph goes
// on without it.
fn stand_lost(q: *Part, why: string) (r: i64) {
    let g: *Graph = q.gr
    let was: i64 = g.standby_state
    mut r = 0
    if (q.bits & 40) == 0 {
        mut q.bits = q.bits | 32
        mut g.standby_state = 0
        mut r = writer_end(q.writer, 2)
        if q.sock > 0 {
            mut r = proc_shutdown(q.sock)
        }
        if was == 3 && g.client_part == 0 {
            // the client may be with the standby now
            mut g.hidden = 1
        }
        // every daemon of the list once, and then after a while again
        let n: i64 = g.nstandbys - i64(g.me_no > 0)
        mut g.calls_vain = g.calls_vain + 1
        mut g.call_at = __clock_ns()
        if was == 3 {
            mut g.calls_vain = 0
            mut g.call_at = __clock_ns() + 500000000
            if g.hidden == 0 {
                mut g.standby_no = -1
            }
        }
        if g.calls_vain >= n {
            let wait: i64 = g_stand_wait * (g.calls_vain / n)
            if wait > 30000000000 {
                mut wait = 30000000000
            }
            mut g.call_at = __clock_ns() + wait
        }
        if g.state < 2 && g.handed_over == 0 {
            if g.told_none == 0 && (was == 3 || g.calls_vain == n) {
                mut g.told_none = 1
                mut r = say_graph(g)
                mut r = say("no standby: ")
                mut r = say(why)
                mut r = say("\n")
                mut r = stand_tell(g, view([u8], "", 0), why)
            }
        }
        if g.hidden == 0 {
            mut r = event_seen(g, -1)
        }
        mut r = hub_look(g)
    }
}

fn say_graph(g: *Graph) (r: i64) {
    mut r = say("graph ")
    mut r = say_num(g.run.no)
    mut r = say(": ")
}

// Another daemon runs the graph now (why, for the log): everything here
// stops, and nobody hears of an end.
fn stand_taken(g: *Graph, why: string) (r: i64) {
    let a: *Part = g.client_part
    mut r = 0
    if g.handed_over == 0 {
        mut g.handed_over = 1
        mut g.standby_state = 0
        mut g.in_event = 1
        mut r = say_graph(g)
        mut r = say(why)
        mut r = say("\n")
        mut r = hub_over_at(g, "another daemon runs the graph now", 0)
        if a != 0 {
            mut r = client_stop(a)
        }
        mut r = hub_wake(g)
    }
}

// The graph g has ended, and the client has its last line or does not come
// for it: the standby may forget it.
fn stand_close(g: *Graph) (r: i64) {
    let q: *Part = g.standby_part
    let w: *Writer = q.writer
    let there: i64 = 0
    mut r = 0
    mut q.bits = q.bits | 8
    if g.standby_state >= 2 && w != 0 {
        mut there = w.state == 0
    }
    if there == 1 {
        // the end of the writer ends the connection
        mut r = hub_head(&w.buf, 'Q', 0, 0, 0)
        mut r = writer_end(w, 1)
    } else {
        if w != 0 {
            mut r = writer_end(w, 2)
        }
        if q.sock > 0 {
            mut r = proc_shutdown(q.sock)
        }
    }
    mut g.standby_state = 0
}

// === Following a graph ===
//
// A graph that this daemon follows.
struct Follow {
    gr: *Graph,         // the graph, 0 until its state has come
    run: *Run,          // its run
    conn: *Http,        // the connection
    got: Buf,           // what came
    state: Buf,         // the state so far
    mode: i64,          // 0 it follows, 1 the graph runs here now, 2
                        // it is to be forgotten
    wake: i64,          // a channel that wakes its coroutine in serve
    id: i64,            // the id of the program
    spare1: i64,
    spare2: i64
}

// POST /v1/programs/ID/standby?key=KEY&seconds=N&hub=DIGITS&takeovers=N: the
// record, or 0 when the answer is an error.
//
// A daemon that was silent for a while may find that its standby has taken
// the graph over, and the two may call each other.  The one whose graph
// was taken over more often goes on with it: the client has come to that
// one later.  A daemon that has run the graph or followed it for another
// one with fewer takeovers lets it go, and one with more says no (409), so
// that the caller lets it go.
fn stand_request(c: *Http, id: i64) (r: *Follow) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let path: i64 = program_path(id)
    let e: i64 = 0
    let g: *Graph = 0
    let here: i64 = 0
    mut r = 0
    if q.len > 0 {
        mut q = q[1..]
    }
    let seconds: i64 = run_seconds(q)
    let key: i64 = query_find(q, "key")
    let hub: i64 = query_find(q, "hub")
    let more: i64 = query_find(q, "takeovers")
    let takeovers: i64 = 0
    let newer: i64 = 0
    if more != 0 {
        mut takeovers = number(cs(more))
        mut e = cat_free(more)
    }
    if key != 0 && hub != 0 {
        mut g = graph_key(cs(key), 0)
        mut here = stand_ended(cs(key))
    }
    if g != 0 {
        if g.follows == 0 {
            mut here = 1 + hub_same(cs(i64(&g.me)), cs(hub))
        }
        if here != 2 && g.taken_over < takeovers {
            mut newer = 1
            mut here = 0
        }
        if here == 0 && g.taken_over > takeovers {
            mut here = 3
        }
    }
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else if http_header_has(c, "upgrade", "dfvm-standby") == 0 || key == 0 {
        mut e = refuse(c, 400, "this address is for other daemons (Upgrade: dfvm-standby)")
    } else if conn_secure(c) == 0 {
        mut e = refuse(c, 403, "the state of a graph needs an encrypted connection (DAEMON.md)")
    } else if here == 1 {
        mut e = refuse(c, 409, "this daemon runs the graph now, or has run it to its end")
    } else if here == 3 {
        mut e = refuse(c, 409, "this daemon follows the graph for a daemon that took it over later")
    } else if newer == 1 && g.follows == 0 {
        // the caller took it over after this daemon had it
        mut e = stand_taken(g, "a daemon that took it over later runs it now")
        mut e = refuse(c, 503, "this daemon ran the graph until another one took it over: ask again")
    } else if here == 2 {
        mut e = refuse(c, 400, "a daemon is no standby for itself")
    } else if seconds < 0 {
        mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
    } else if g_nruns >= g_max_runs {
        mut e = refuse(c, 503, "as many programs run as this daemon allows")
    } else {
        if newer == 1 {
            // what it followed is behind
            mut e = stand_drop(g.follow, 2)
        }
        mut r = __malloc(__size_of(Follow))
        mut r.run = run_new(c, id)
        mut r.conn = c
        mut e = buf_init(&r.got, 65536)
        mut e = buf_init(&r.state, 4096)
        mut r.wake = __chan_create(1)
        mut e = http_last(c)
        mut e = buf_str(&c.out, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: dfvm-standby\r\n\r\n")
    }
    if key != 0 {
        mut e = cat_free(key)
    }
    if hub != 0 {
        mut e = cat_free(hub)
    }
    mut e = cat_free(path)
}

// The record f is not needed any more: how is 1 when its graph runs here, 2
// when it is to be forgotten, 3 when the graph runs here already.
fn stand_drop(f: *Follow, how: i64) (r: i64) {
    mut r = 0
    if f.mode == 0 {
        mut f.mode = how
        if how != 2 {
            // the hub, when it is there, stops
            let c: *Http = f.conn
            if c != 0 {
                mut r = hub_head(&c.out, 'T', 0, 0, 0)
                mut r = conn_send(c)
            }
        }
        if f.conn != 0 {
            mut r = proc_shutdown(http_fd(f.conn))
        }
        mut r = __chan_send(f.wake, 1)
    }
}

// What came over the connection c for the record f.  1, or 0 when it is not
// right or no more is to come.  When the graph runs here, what is left of it
// does not count any more: nobody has seen what came out of that.
fn stand_frames(f: *Follow, c: *Http) (r: i64) {
    let b: *Buf = &f.got
    let at: i64 = 0
    let go: i64 = 1
    let e: i64 = buf_add(b, buf_view(&c.got))
    let some: i64 = 0
    mut e = buf_clear(&c.got)
    mut r = 1
    while go == 1 && r == 1 && f.mode == 0 {
        // once the state is here, the parts of the records in the store
        // of the hub come first (rec_copier, again.al): the events wait
        let held: i64 = 0
        if f.gr != 0 {
            if f.gr.rec_foreign > 0 {
                mut held = 1
            }
        }
        mut go = 0
        if held == 0 && at + 16 <= buf_len(b) {
            let a: i64 = buf_ptr(b) + at
            let n: i64 = __mem_load(a) & 4294967295
            if at + 16 + n <= buf_len(b) {
                mut r = stand_event(f, (__mem_load(a) >> 32) & 255, (__mem_load(a) >> 48) & 65535, __mem_load(a + 8), view([u8], a + 16, n))
                mut at = at + 16 + n
                mut go = 1
                mut some = 1
            }
        }
    }
    if at > 0 {
        mut e = buf_drop(b, at)
    }
    if some == 1 && f.gr != 0 && r == 1 {
        if f.gr.rec_foreign == 0 {
            mut e = hub_head(&c.out, 'A', 0, f.gr.event, 0)
        }
    }
}

// On a daemon that begins to follow the graph g: the parts of the
// records that the hub had in its store are here now (ok 1), so the
// steps of the hub that waited are done, and the hub hears that this
// daemon follows; or they could not be had (ok 0), and it follows no
// more.
fn stand_go_on(g: *Graph, ok: i64) (r: i64) {
    let f: *Follow = g.follow
    mut r = 0
    if f != 0 {
        if ok == 0 {
            mut r = say_graph(g)
            mut r = say("the record in the store of the daemon that runs it did not come: this daemon does not follow it\n")
            mut r = stand_drop(f, 2)
        } else if f.mode == 0 && f.conn != 0 {
            let c: *Http = f.conn
            if stand_frames(f, c) == 0 {
                mut r = stand_drop(f, 2)
            } else {
                mut r = hub_head(&c.out, 'A', 0, g.event, 0)
                mut r = conn_send(c)
            }
        }
    }
    mut r = 0
}

// One frame from the hub: do what it has done.
fn stand_event(f: *Follow, kind: i64, i: i64, n: i64, s: [u8]) (r: i64) {
    let g: *Graph = f.gr
    let p: *Part = 0
    let e: i64 = 0
    mut r = 1
    if kind == 'N' {
        mut e = buf_add(&f.state, s)
        if n == 0 {
            mut g = stand_get(f, buf_view(&f.state))
            mut e = buf_free(&f.state)
            if g != 0 {
                // the hub has come again, maybe: this takes the place of
                // the state that was there, if the client has not taken
                // that in the meantime
                let old: *Graph = graph_key(cs(i64(&g.key)), g)
                if old != 0 {
                    if old.follows == 1 {
                        mut e = stand_drop(old.follow, 2)
                    } else {
                        mut e = hub_free(g)
                        mut g = 0
                        mut e = stand_drop(f, 3)
                    }
                }
            }
            mut f.gr = g
            if g == 0 {
                mut r = 0
            } else {
                mut f.run.gr = g
                mut f.run.started = g.started
                mut r = say_graph(g)
                mut r = say("follows another daemon\n")
                if g.rec_foreign > 0 {
                    // the parts of the records in the store of the hub
                    mut r = hub_spawn(g, __coro_create(rec_copier, g))
                }
                mut r = 1
            }
        }
    } else if g == 0 {
        mut r = 0
    } else {
        if i < g.nparts {
            mut p = hub_part(g, i)
        }
        if p == 0 && (kind == 'F' || kind == 'L' || kind == 'B' || kind == 'J' || kind == 'W' || kind == 'C') {
            mut r = 0
            mut kind = 0
        }
        if kind == 'C' {
            // a result that waited counts, or is lost (replicas.al)
            if s.len != 16 {
                mut r = 0
            } else if pend_event(g, p, n, __mem_load(s.ptr), __mem_load(s.ptr + 8)) == 0 {
                mut r = 0
            }
        }
        if kind == 'M' {
            // a value was looked up for a node that says memo (memo.al)
            mut e = memo_event(g, n, s)
        }
        if kind == 'F' { mut e = hub_frame(p, s.ptr, s.len) }
        if kind == 'L' { mut e = part_lost(p, s.ptr, n) }
        if kind == 'B' { mut e = part_reset(p) }
        if kind == 'J' { mut e = page_enter(p) }
        if kind == 'W' { mut e = page_away(p) }
        if kind == 'O' {
            // the reason and the host, each with a zero byte behind it
            let why: i64 = s.ptr
            let host: i64 = why + buf_cstr_len(why) + 1
            if __byte_load(why, 0) == 0 { mut why = 0 }
            if __byte_load(host, 0) == 0 { mut host = 0 }
            if n == 1 {
                mut g.time_over = 1
            }
            mut e = hub_over_at(g, why, host)
        }
        if kind == 'T' {
            let b = hub_scratch(g)
            mut e = buf_clear(b)
            mut e = buf_add(b, s)
            mut e = hub_say(g, b)
        }
        if kind == 'H' { mut e = stand_tell(g, s, 0) }
        if kind == 'Z' { mut e = lines_last(g) }
        if kind == 'Q' {
            mut f.mode = 2
            mut r = 0
        }
    }
}

// The last line is there.
fn lines_last(g: *Graph) (r: i64) {
    let top: i64 = event_begin(g, 'Z', 0, 0, view([u8], "", 0))
    mut g.last_line = 1
    mut r = event_end(g, top)
}

// The record f is done: the graph is another one's now (how is 1), or is
// forgotten.
fn stand_end(f: *Follow) (r: i64) {
    let g: *Graph = f.gr
    if f.mode != 1 {
        mut r = run_free(f.run)
        if g != 0 {
            mut r = hub_free(g)
        }
    }
    mut r = buf_free(&f.got)
    mut r = buf_free(&f.state)
    mut r = __chan_free(f.wake)
    mut r = __release(f, __size_of(Follow))
}

// === Taking over ===

// The graph g, which this daemon has followed, runs here from now on.
fn stand_take(g: *Graph) (r: i64) {
    let f: *Follow = g.follow
    let now: i64 = __clock_ns()
    let i: i64 = 0
    let why: string = "the daemon that ran the graph is gone"
    let b = hub_scratch(g)
    mut r = stand_drop(f, 1)
    mut g.follow = 0
    mut g.follows = 0
    mut g.taken_over = g.taken_over + 1
    mut g.client_away = now
    mut g.client_told = now
    if g.standby_url != 0 {
        mut r = cat_free(g.standby_url)
        mut g.standby_url = 0
    }
    // all that is known may be seen
    mut g.lines_may = g.lines_bytes + buf_len(&g.lines)
    mut g.lines_at_event = g.lines_may
    mut r = say_graph(g)
    mut r = say("runs here now\n")
    // the link of the run for objects is this daemon's from now on, and
    // its table of who has which object begins anew (store.al,
    // replicas.al)
    if g.ostore != 0 {
        // (the link of the daemon that ran it, by which the parts of
        // its records came: what still fetches with it ends by itself)
        mut g.ostore.gr = 0
        mut g.ostore.expires = now + 60000000000
        mut g.ostore = 0
    }
    if g.state < 2 {
        mut r = obj_plan(g)
    }
    if g.last_line == 0 {
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"takeover\":true,\"run\":")
        mut r = buf_num(b, g.run.no)
        mut r = buf_byte(b, '}')
        mut r = hub_say(g, b)
    }
    while i < g.nparts && g.state < 2 {
        let p: *Part = hub_part(g, i)
        let bits: i64 = p.bits
        mut p.none_since = 0
        if p.again == 3 {
            mut p.frames_may = p.frames_gone + buf_len(&p.frames)
            mut p.pos_at_event = p.frames_may
        }
        if (bits & 8) == 0 {
            if p.kind == 3 {
                if (bits & 16) != 0 {
                    if p.again == 3 {
                        mut r = page_away(p)
                    } else {
                        mut r = part_lost(p, why, 0)
                    }
                }
                mut p.away_since = now
            } else {
                if (bits & 32) == 0 {
                    mut r = part_gone(p, why)
                    // that was not because of its nodes
                    mut p.lost_since = 0
                }
                mut p.retry_at = now
                mut p.lost_times = 0
            }
        }
        mut i = i + 1
    }
    mut r = hub_work(g)
}

// === The state ===
//
// The state of a graph as bytes: numbers of 8 bytes each, and texts and
// buffers with their length in front and zeros behind them up to a
// multiple of 8.

fn put_word(b: *Buf, v: i64) (r: i64) {
    let a: i64 = __alloca(16)
    __mem_store(a, v)
    mut r = buf_bytes(b, a, 8)
}

fn put_bytes(b: *Buf, s: [u8]) (r: i64) {
    mut r = put_word(b, s.len)
    mut r = buf_add(b, s)
    while buf_len(b) % 8 != 0 {
        mut r = buf_byte(b, 0)
    }
}

// A text, or 0.
fn put_text(b: *Buf, s: i64) (r: i64) {
    if s == 0 {
        mut r = put_word(b, -1)
    } else {
        mut r = put_bytes(b, cs(s))
    }
}

// The n words at address a.
fn put_words(b: *Buf, a: i64, n: i64) (r: i64) {
    mut r = buf_bytes(b, a, n * 8)
}

let g_get_at: i64 = 0       // what is read next, and where it ends
let g_get_end: i64 = 0
let g_get_bad: i64 = 0      // 1 when it was too short or makes no sense

fn get_word() (r: i64) {
    mut r = 0
    if g_get_at + 8 <= g_get_end {
        mut r = __mem_load(g_get_at)
        mut g_get_at = g_get_at + 8
    } else {
        mut g_get_bad = 1
    }
}

fn get_bytes() (r: [u8]) {
    let n: i64 = get_word()
    mut r = view([u8], g_get_at, 0)
    if n < 0 || n > g_get_end - g_get_at {
        mut g_get_bad = 1
    } else {
        mut r = view([u8], g_get_at, n)
        mut g_get_at = g_get_at + (n + 7) / 8 * 8
    }
}

// A text of its own, or 0.
fn get_text() (r: i64) {
    mut r = 0
    if g_get_at + 8 <= g_get_end {
        if __mem_load(g_get_at) == -1 {
            mut g_get_at = g_get_at + 8
        } else {
            mut r = hub_copy(get_bytes())
        }
    } else {
        mut g_get_bad = 1
    }
}

fn get_words(a: i64, n: i64) (r: i64) {
    mut r = 0
    if n * 8 <= g_get_end - g_get_at {
        mut r = buf_copy(a, g_get_at, n * 8)
        mut g_get_at = g_get_at + n * 8
    } else {
        mut g_get_bad = 1
    }
}

// The bytes of a buffer that may not be there yet.
fn get_buf(b: *Buf) (r: i64) {
    let s: [u8] = get_bytes()
    mut r = 0
    if s.len > 0 {
        mut r = again_buf(b)
        mut r = buf_add(b, s)
    }
}

fn put_echo(b: *Buf, k: *Echo) (r: i64) {
    let i: i64 = 0
    if k == 0 {
        mut r = put_word(b, 0)
    } else {
        mut r = put_word(b, 1)
        mut r = put_words(b, i64(k), 6)
        mut r = put_word(b, k.table_used)
        while i < k.table_size {
            let a: *Seen = &k.table[i]
            if a.hash != 0 {
                mut r = put_words(b, i64(a), 2)
            }
            mut i = i + 1
        }
        mut r = put_bytes(b, buf_view(&k.waiting))
        mut r = put_word(b, k.nwaiting)
        mut r = put_bytes(b, buf_view(&k.line))
    }
}

fn get_echo() (r: *Echo) {
    mut r = 0
    if get_word() == 1 {
        mut r = echo_new(0)
        let e: i64 = get_words(i64(r), 6)
        let n: i64 = get_word()
        while n > 0 && g_get_bad == 0 {
            let h: i64 = get_word()
            mut e = echo_room(r)
            let a: *Seen = echo_find(r, h)
            mut a.hash = h
            mut a.counts = get_word()
            mut r.table_used = r.table_used + 1
            mut n = n - 1
        }
        mut e = get_buf(&r.waiting)
        mut r.nwaiting = get_word()
        mut e = get_buf(&r.line)
    }
}

// The state of the graph g at the end of the buffer b.
fn stand_put(g: *Graph, b: *Buf) (r: i64) {
    let args: i64 = g.args + 16
    let n: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    // the version of all this
    mut r = put_word(b, 2)
    mut r = put_bytes(b, view([u8], i64(&g.key), 32))
    mut r = put_word(b, g.seconds)
    mut r = put_word(b, __clock_ns() - g.started)
    mut r = put_word(b, g.record_most)
    mut r = put_word(b, g.event)
    mut r = put_word(b, g.state)
    mut r = put_word(b, g.nended)
    mut r = put_word(b, g.time_over)
    mut r = put_word(b, g.last_line)
    mut r = put_word(b, g.taken_over)
    mut r = put_word(b, g.replicas)
    // the link of the run for objects: the standby fetches the parts of
    // the records with it (again.al, "The record in the store")
    mut r = obj_put_link(g, b)
    mut r = put_text(b, g.why)
    mut r = put_text(b, g.why_hosts)
    while __mem_load(args + n * 8) != 0 {
        mut n = n + 1
    }
    mut r = put_word(b, n)
    while i < n {
        mut r = put_text(b, __mem_load(args + i * 8))
        mut i = i + 1
    }
    mut r = put_bytes(b, buf_view(&g.desc))
    // the list, and the number of the standby in it
    mut r = put_word(b, g.nstandbys)
    mut i = 0
    while i < g.nstandbys {
        mut r = put_text(b, g.standbys[i].url)
        // the record goes to the standby, encrypted: a token in it is
        // no secret of time any more
        mut r = put_text(b, public(g.standbys[i].token))
        mut i = i + 1
    }
    mut r = put_word(b, g.standby_no)
    mut r = put_word(b, g.nlines)
    mut r = put_word(b, g.lines_gone)
    mut r = put_word(b, g.lines_bytes)
    mut r = put_bytes(b, buf_view(&g.lines))
    // the parts
    mut r = put_word(b, g.nparts)
    mut i = 0
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        mut r = put_text(b, p.hosts)
        mut r = put_text(b, p.name)
        mut r = put_word(b, p.kind)
        mut r = put_word(b, p.group)
        mut r = put_word(b, p.bits)
        mut r = put_word(b, p.lost_times)
        mut r = put_word(b, p.again)
        mut r = put_text(b, p.url)
        mut r = put_text(b, public(p.token))
        mut r = put_text(b, p.why_lost)
        if p.kind == 3 {
            mut r = put_bytes(b, view([u8], i64(&p.key), 32))
        }
        if p.again == 3 {
            mut r = put_bytes(b, buf_view(&p.frames))
            mut r = put_word(b, p.frames_gone)
            mut r = put_words(b, i64(&p.came), 5)
        }
        if p.again == 1 {
            mut r = put_words(b, i64(&p.started_once), 4)
            mut r = put_words(b, i64(&p.known_when_lost), 2)
            mut r = put_echo(b, p.echo_out)
            mut r = put_echo(b, p.echo_err)
        }
        mut i = i + 1
    }
    // the edges, and what each part does on them
    mut r = put_word(b, g.nedges)
    while e < g.nedges {
        let x: *Edge = edge_of(g, e)
        let q: [u8] = buf_view(&x.queue)
        mut r = put_bytes(b, q[x.gone..])
        mut r = put_words(b, i64(&x.count), 8)
        mut i = 0
        while i < g.nparts {
            let cell: *Cell = hub_cell(g, e, i)
            if cell.writes + cell.reads > 0 {
                mut r = put_cell(b, cell)
            }
            mut i = i + 1
        }
        mut e = e + 1
    }
    mut r = put_word(b, 1)
}

fn put_cell(b: *Buf, cell: *Cell) (r: i64) {
    let m: i64 = cell.work
    mut r = put_words(b, i64(cell), 7)
    mut r = put_word(b, cell.work_no)
    // the values that are in work there: the number, the word in front
    // of the value and the value; then its results when they wait for
    // their copies (replicas.al), the count and the payload of the frame V
    while m != 0 {
        let pend: i64 = __mem_load(m + WK_PEND)
        mut r = put_bytes(b, view([u8], m + WK_NO, msg_len(m) - (WK_NO - 16)))
        if pend == 0 {
            mut r = put_word(b, 0)
        } else {
            mut r = put_bytes(b, view([u8], pend + 16, msg_len(pend)))
        }
        mut m = __mem_load(m + WK_NEXT)
    }
    mut r = put_word(b, 0)
    mut r = put_words(b, i64(&cell.send_all), 2)
    mut r = put_echo(b, cell.echo_sent)
    mut r = put_echo(b, cell.echo_back)
    mut r = put_bytes(b, buf_view(&cell.got))
    mut r = put_words(b, i64(&cell.ngot), 5)
    // the parts of its record in the store: the id, the bytes and the
    // values of each
    let k: i64 = 0
    mut r = put_word(b, buf_len(&cell.segs) / REC_ENTRY)
    while (k + 1) * REC_ENTRY <= buf_len(&cell.segs) {
        mut r = put_words(b, buf_ptr(&cell.segs) + k * REC_ENTRY, 6)
        mut k = k + 1
    }
}

fn get_cell(cell: *Cell, p: *Part) (r: i64) {
    let more: i64 = 1
    mut r = get_words(i64(cell), 7)
    mut cell.work_no = get_word()
    while more == 1 && g_get_bad == 0 {
        let s: [u8] = get_bytes()
        if s.len == 0 {
            mut more = 0
        } else {
            let m: msg = msg_new(s.len + (WK_NO - 16))
            __mem_store(m + WK_NEXT, 0)
            __mem_store(m + WK_PEND, 0)
            __mem_store(m + WK_TIME, __clock_ns())
            mut r = msg_move(m + WK_NO, s.ptr, s.len)
            // its results, when they wait for their copies
            let w: [u8] = get_bytes()
            if w.len >= 16 {
                let pend: msg = msg_new(w.len)
                mut r = msg_move(pend + 16, w.ptr, w.len)
                __mem_store(m + WK_PEND, pend)
                mut p.npend = p.npend + 1
            }
            if cell.work == 0 {
                mut cell.work = i64(m)
            } else {
                __mem_store(cell.work_last + WK_NEXT, m)
            }
            mut cell.work_last = i64(m)
        }
    }
    mut r = get_words(i64(&cell.send_all), 2)
    mut cell.echo_sent = get_echo()
    mut cell.echo_back = get_echo()
    mut r = get_buf(&cell.got)
    mut r = get_words(i64(&cell.ngot), 5)
    // the parts of its record: blobs of the hub until this daemon has
    // written them again (rec_copier)
    let n: i64 = get_word()
    let w: i64 = __alloca(REC_ENTRY)
    if n < 0 || n > 16777216 {
        mut g_get_bad = 1
        mut n = 0
    }
    while n > 0 && g_get_bad == 0 {
        mut r = get_words(w, 6)
        __mem_store(w + 48, 1)
        if cell.segs.cap == 0 {
            mut r = buf_init(&cell.segs, 1024)
        }
        mut r = buf_bytes(&cell.segs, w, REC_ENTRY)
        mut cell.seg_bytes = cell.seg_bytes + __mem_load(w + 32)
        mut cell.seg_values = cell.seg_values + __mem_load(w + 40)
        mut p.gr.rec_foreign = p.gr.rec_foreign + 1
        mut n = n - 1
    }
}

// A graph from the state s, for the record f: it follows another daemon.
// 0 when the state makes no sense.
fn stand_get(f: *Follow, s: [u8]) (r: *Graph) {
    let c: i64 = i64(http_open(-1, 65536))
    let n: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    let ok: i64 = 1
    mut g_get_at = s.ptr
    mut g_get_end = s.ptr + s.len
    mut g_get_bad = 0
    // (another version: a daemon of another time, which does not take
    // the same steps)
    if get_word() != 2 {
        mut ok = 0
    }
    let key: [u8] = get_bytes()
    let seconds: i64 = get_word()
    let ran: i64 = get_word()
    let g: *Graph = hub_new(c, i64(&f.run.id), 0, seconds)
    mut g.run = f.run
    mut g.follow = f
    mut e = stand_setup(g)
    mut g.follows = 1
    mut g.started = __clock_ns() - ran
    if key.len == 32 {
        mut e = buf_copy(i64(&g.key), key.ptr, 32)
    }
    mut g.record_most = get_word()
    mut g.event = get_word()
    mut g.state = get_word()
    mut g.nended = get_word()
    mut g.time_over = get_word()
    mut g.last_line = get_word()
    mut g.taken_over = get_word()
    mut g.replicas = get_word()
    let link_id: [u8] = get_bytes()
    let link_key: [u8] = get_bytes()
    let link_port: i64 = get_word()
    if link_id.len == 32 && link_key.len == 32 && f.conn != 0 {
        mut e = obj_follow(g, f.conn, link_id, link_key, link_port)
    }
    mut g.why = get_text()
    mut g.why_hosts = get_text()
    // the arguments, as hub_args makes them
    mut n = get_word()
    if n < 0 || n > 1000 {
        mut n = 0
        mut ok = 0
    }
    let size: i64 = 8 + 1003 * 8 + s.len + 64
    let args: i64 = __malloc(size)
    let text: i64 = args + 8 + 1003 * 8
    __mem_store(args, size)
    __mem_store(args + 8, "program")
    mut g.args = args
    while i < n {
        let a: [u8] = get_bytes()
        __mem_store(args + 16 + i * 8, text)
        mut e = buf_copy(text, a.ptr, a.len)
        mut text = text + a.len + 1
        mut i = i + 1
    }
    let d: [u8] = get_bytes()
    mut e = buf_add(&g.desc, d)
    mut n = get_word()
    if n < 0 || n > 8 {
        mut n = 0
        mut ok = 0
    }
    mut g.standbys = __malloc(8 * __size_of(Standby))
    mut i = 0
    while i < n {
        mut g.standbys[i].url = get_text()
        mut g.standbys[i].token = get_text()
        mut i = i + 1
        mut g.nstandbys = i
    }
    mut g.me_no = get_word() + 1
    mut g.nlines = get_word()
    mut g.lines_gone = get_word()
    mut g.lines_bytes = get_word()
    mut e = get_buf(&g.lines)
    mut n = get_word()
    if n < 0 || n > 32 {
        mut n = 0
        mut ok = 0
    }
    mut i = 0
    while i < n && g_get_bad == 0 {
        mut e = get_part(g)
        mut i = i + 1
    }
    // the edges come from the description, and then what is new since then
    let desc: [i64] = make([i64], json_tape_words(d.len))
    mut n = get_word()
    if json_parse(d, desc) > 0 && g_get_bad == 0 && ok == 1 {
        mut ok = hub_edges(g, d, desc)
        if g.nedges != n {
            mut ok = 0
        }
        // what the nodes of each part need (needs.al)
        if ok == 1 {
            mut ok = hub_part_needs(g, d, desc)
        }
    } else {
        mut ok = 0
    }
    mut k = 0
    while k < n && ok == 1 {
        let x: *Edge = edge_of(g, k)
        mut e = buf_add(&x.queue, get_bytes())
        mut e = get_words(i64(&x.count), 8)
        mut i = 0
        while i < g.nparts {
            let cell: *Cell = hub_cell(g, k, i)
            if cell.writes + cell.reads > 0 {
                mut e = get_cell(cell, hub_part(g, i))
            }
            mut i = i + 1
        }
        if g_get_bad == 1 {
            mut ok = 0
        }
        mut k = k + 1
    }
    mut e = __release(desc.ptr, desc.len * 8)
    if ok == 1 {
        mut ok = get_word()
    }
    if ok == 1 && g_get_bad == 0 {
        mut r = g
    } else {
        mut e = hub_free(g)
        mut r = 0
    }
}

fn get_part(g: *Graph) (r: i64) {
    let hosts: i64 = get_text()
    let name: i64 = get_text()
    let kind: i64 = get_word()
    let p: *Part = 0
    let e: i64 = 0
    mut r = 0
    if hosts == 0 || name == 0 {
        mut g_get_bad = 1
    } else {
        mut p = hub_part_new(g, hosts, kind)
        if hub_same(cs(hosts), cs(name)) == 0 {
            mut p.name = cat(name, 0, 0)
        }
        mut e = cat_free(hosts)
        mut e = cat_free(name)
        mut p.group = get_word()
        mut p.bits = get_word()
        mut p.lost_times = get_word()
        mut p.again = get_word()
        mut p.url = get_text()
        mut p.token = get_text()
        mut p.why_lost = get_text()
        if p.token != 0 {
            // its length may be known
            mut p.token_len = buf_cstr_len(public(p.token))
            mut e = far_url(p, p.url)
        }
        if kind == 3 {
            let key: [u8] = get_bytes()
            if key.len == 32 {
                mut e = buf_copy(i64(&p.key), key.ptr, 32)
            }
        }
        if p.again == 3 {
            mut e = again_buf(&p.frames)
            mut e = get_buf(&p.frames)
            mut p.frames_gone = get_word()
            mut e = get_words(i64(&p.came), 5)
        }
        if p.again == 1 {
            mut e = get_words(i64(&p.started_once), 4)
            mut e = get_words(i64(&p.known_when_lost), 2)
            mut p.echo_out = get_echo()
            mut p.echo_err = get_echo()
            mut g.record_bytes = g.record_bytes + p.record_bytes
        }
    }
}
