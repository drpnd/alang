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
// The fields of a graph for this:
//   +320 1: it has a standby, or may get one
//   +328 its key, 32 digits and a zero byte
//   +368 the daemons that may be its standby: 16 bytes each, the address
//        and the token as texts, +376 how many, +384 the number of the one
//        that is tried or follows, +392 the link to it, a part of the kind 4
//   +400 0 there is none, 1 it is called, 2 it has been sent the state, 3
//        it follows
//   +408 the number of the last event, +416 of the last one that the
//        standby has
//   +424 1 while the steps of an event are done
//   +432 1: this daemon only follows
//   +440 a buffer: the last lines for the client, +464 how many lines before
//        them are gone, +472 how many bytes, +480 how far the client was
//        sent them, +488 how far it may be, counted from the first line
//   +496 a buffer: up to where events go, 24 bytes each: the event, 0 for
//        the lines or 1 + the number of a page, the position there; +520
//        how many bytes of it are done
//   +528 the client, or 0; +536 since when it is away
//   +544, +552 see again.al
//   +560 the position in the lines at the last event
//   +568 1 when the last line is there, +576 when to call a standby
//        again, +584 how many were called in vain
//   +592 1: nobody may see more, as the standby may be the hub by now
//   +600 1: it is the hub
//   +616 how many coroutines work for the client and the link to the
//        standby, +624 how many clients there are (an old one may still
//        leave)
//   +632 on a standby: the record of stand_request
//   +640 how many lines there were
//   +648 when the graph was started (__clock_ns)
//   +656 1 when the client knows that no standby is there
//   +664 when the client was sent something
//   +672 1 when the client has got all lines, or is not waited for
//   +680 the address of the standby, a text, or 0
//   +688 32 digits and a zero byte by chance, to know this daemon when it
//        calls itself as a standby
//   +728 1 when the graph was taken over: hosts may be away for a while
//        also before it has started
//   +752 1 + the number of this daemon in the list, or 0 when it does not
//        know it
//   +736 when stand_look looked the last time, +744 when the pages heard
//        of this daemon
// +608 is for every graph: a channel that wakes who waits in hub_behind.
//
// of a part that is a page outside a group (+320 is 3):
//   +328 a buffer: the frames for it that it may not have yet, +352 how
//        many bytes went before them, +360 how far it was sent them, +368
//        how far it may be
//   +376 how many bytes came from it, +384 how many it knows of
//   +392 1 when it is away, +400 since when
//   +408 1 when the page and the hub have said to each other how far they are
//   +472 the position at the last event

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
//
// and from the standby:
//
//   A   count is the number of the last event that it has
//   T   it runs the graph now

// Something happens to the graph g: an event of the kind for the part p (or
// 0) with a number and a text.  1 when event_end has to look at what the
// steps did, 0 when they belong to the steps of another event.
fn event_begin(g: i64, kind: i64, p: i64, n: i64, s: [u8]) (r: i64) {
    mut r = 0
    if __mem_load(g + 320) == 1 && __mem_load(g + 424) == 0 {
        __mem_store(g + 424, 1)
        __mem_store(g + 408, __mem_load(g + 408) + 1)
        if __mem_load(g + 400) >= 2 {
            let i: i64 = 0
            let w: i64 = __mem_load(__mem_load(g + 392) + 40)
            if p != 0 {
                mut i = __mem_load(p + 8)
            }
            mut r = hub_head(w + 8, kind, i, n, s.len)
            mut r = writer_add(w, s.ptr, s.len)
        }
        mut r = 1
    }
}

fn event_end(g: i64, top: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if top == 1 {
        mut r = again_trim(g)
        __mem_store(g + 424, 0)
        let end: i64 = __mem_load(g + 472) + buf_len(g + 440)
        if __mem_load(g + 432) == 0 {
            // what came out of it may go when the standby has the event
            let wait: i64 = __mem_load(g + 592)
            if __mem_load(g + 400) == 3 {
                mut wait = 1
            }
            if end != __mem_load(g + 560) {
                __mem_store(g + 560, end)
                mut r = event_mark(g, wait, 0, end, g + 488)
            }
            while i < __mem_load(g + 32) {
                let p: i64 = hub_part(g, i)
                if __mem_load(p + 320) == 3 {
                    let to: i64 = __mem_load(p + 352) + buf_len(p + 328)
                    if to != __mem_load(p + 472) {
                        __mem_store(p + 472, to)
                        mut r = event_mark(g, wait, i + 1, to, p + 368)
                        mut r = page_feed(p)
                    }
                }
                mut i = i + 1
            }
            mut r = client_feed(g)
        }
        mut r = lines_trim(g)
    }
    mut r = 0
}

// Up to the position to may go what the number which of the list has: at
// once, or when the standby has the event.  may is where that is noted.
fn event_mark(g: i64, wait: i64, which: i64, to: i64, may: i64) (r: i64) {
    let m: i64 = __alloca(32)
    mut r = 0
    if wait == 0 {
        __mem_store(may, to)
    } else {
        __mem_store(m, __mem_load(g + 408))
        __mem_store(m + 8, which)
        __mem_store(m + 16, to)
        mut r = buf_bytes(g + 496, m, 24)
    }
}

// The standby has the events up to number n (-1: all may go without it).
fn event_seen(g: i64, n: i64) (r: i64) {
    let b: i64 = g + 496
    let at: i64 = __mem_load(g + 520)
    let go: i64 = 1
    let i: i64 = 0
    mut r = 0
    if n >= 0 {
        __mem_store(g + 416, n)
    }
    while go == 1 && at < buf_len(b) {
        let m: i64 = buf_ptr(b) + at
        if __mem_load(m) <= n || n < 0 {
            if __mem_load(m + 8) == 0 {
                __mem_store(g + 488, __mem_load(m + 16))
            } else {
                __mem_store(hub_part(g, __mem_load(m + 8) - 1) + 368, __mem_load(m + 16))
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
    __mem_store(g + 520, at)
    while i < __mem_load(g + 32) {
        if __mem_load(hub_part(g, i) + 320) == 3 {
            mut r = page_feed(hub_part(g, i))
        }
        mut i = i + 1
    }
    mut r = client_feed(g)
    mut r = hub_next(g)
}

// === The lines for the client ===

// A line that is not part of another event: the text in the buffer b.
fn hub_say(g: i64, b: *Buf) (r: i64) {
    let top: i64 = event_begin(g, 84, 0, 0, buf_view(b))
    mut r = hub_line(g, b)
    mut r = event_end(g, top)
}

// The line in the buffer b, with its end.
fn lines_add(g: i64, b: *Buf) (r: i64) {
    mut r = buf_add(g + 440, buf_view(b))
    __mem_store(g + 640, __mem_load(g + 640) + 1)
}

// Keep the last 32 MiB of the lines: the client may come back for what was
// on its way to it.
fn lines_trim(g: i64) (r: i64) {
    let b: i64 = g + 440
    mut r = 0
    if buf_len(b) > 50331648 {
        let s: [u8] = buf_view(b)
        let to: i64 = s.len - 33554432
        if __mem_load(g + 432) == 0 && to > __mem_load(g + 480) - __mem_load(g + 472) {
            mut to = __mem_load(g + 480) - __mem_load(g + 472)
        }
        let i: i64 = 0
        let cut: i64 = 0
        let n: i64 = 0
        while i < to {
            mut i = i + 1
            if s[i - 1] == 10 {
                mut cut = i
                mut n = n + 1
            }
        }
        if cut > 1048576 {
            __mem_store(g + 464, __mem_load(g + 464) + n)
            __mem_store(g + 472, __mem_load(g + 472) + cut)
            mut r = buf_drop(b, cut)
        }
    }
}

// Where the line number n begins, or -1 when it is gone or not there yet.
fn lines_find(g: i64, n: i64) (r: i64) {
    let s: [u8] = buf_view(g + 440)
    let k: i64 = n - __mem_load(g + 464)
    let i: i64 = 0
    mut r = 0 - 1
    if k >= 0 && n <= __mem_load(g + 640) {
        while k > 0 && i < s.len {
            if s[i] == 10 {
                mut k = k - 1
            }
            mut i = i + 1
        }
        mut r = __mem_load(g + 472) + i
    }
}

// Send the client what it may have.
fn client_feed(g: i64) (r: i64) {
    let a: i64 = __mem_load(g + 528)
    let sent: i64 = __mem_load(g + 480)
    let may: i64 = __mem_load(g + 488)
    let from: i64 = __mem_load(g + 472)
    mut r = 0
    if a != 0 {
        if __mem_load(a + 64) == 0 {
            let c: i64 = __mem_load(a + 216)
            let s: [u8] = buf_view(g + 440)
            if may > sent {
                mut r = http_chunk(c, s[sent - from..may - from])
                mut sent = may
                __mem_store(g + 480, sent)
                __mem_store(g + 664, __clock_ns())
                mut r = writer_wake(__mem_load(a + 40))
            }
            if __mem_load(g + 568) == 1 && sent == from + s.len {
                mut r = http_chunk_end(c)
                mut r = writer_end(__mem_load(a + 40), 1)
                __mem_store(a + 64, 1)
                __mem_store(g + 672, 1)
                mut r = __chan_send(__mem_load(a + 272), 1)
            }
        }
    }
}

// === Clients ===
//
// The record of a client is one of a part of the kind 5:
//   +0   the graph, +24 the kind
//   +40  its writer
//   +64  0 it is there, 1 it has been sent all, 2 it is gone or another
//        connection has come for it
//   +216 its connection, +264 how many coroutines work for it
//   +272 a channel that wakes its coroutine in serve

// The client of the graph g at the connection c has from lines.
fn client_new(g: i64, c: i64, from: i64) (r: i64) {
    let old: i64 = __mem_load(g + 528)
    let pos: i64 = lines_find(g, from)
    let e: i64 = 0
    if old != 0 {
        mut e = client_stop(old)
    }
    mut r = __malloc(512)
    __mem_store(r, g)
    __mem_store(r + 24, 5)
    __mem_store(r + 216, c)
    __mem_store(r + 272, __chan_create(1))
    mut e = http_last(c)
    mut e = http_head(c, 200, "application/x-ndjson", 0 - 1, "Cache-Control: no-store\r\n")
    __mem_store(r + 40, writer_new(g, r, http_fd(c), c, 0))
    mut e = part_spawn(g, r, __coro_create(client_watch, r, http_fd(c)))
    __mem_store(g + 528, r)
    __mem_store(g + 624, __mem_load(g + 624) + 1)
    __mem_store(g + 480, pos)
    if __mem_load(g + 592) == 1 {
        // the client came here and not to the standby, so this is the hub
        __mem_store(g + 592, 0)
        mut e = event_seen(g, 0 - 1)
    }
    mut e = client_feed(g)
    mut e = hub_look(g)
    mut e = hub_next(g)
}

fn client_stop(a: i64) (r: i64) {
    mut r = 0
    if __mem_load(a + 64) == 0 {
        __mem_store(a + 64, 2)
        mut r = writer_end(__mem_load(a + 40), 2)
        mut r = __chan_send(__mem_load(a + 272), 1)
    }
}

coro client_watch(a: i64, fd: i64) {
    let e: i64 = __io_wait(fd, 1)
    if net_gone(fd) == 1 {
        mut e = client_stop(a)
    }
    mut e = part_end(__mem_load(a), a)
}

// Nothing works for the client a any more.
fn client_free(a: i64) (r: i64) {
    let g: i64 = __mem_load(a)
    if __mem_load(g + 528) == a {
        __mem_store(g + 528, 0)
        __mem_store(g + 536, __clock_ns())
    }
    __mem_store(g + 624, __mem_load(g + 624) - 1)
    mut r = writer_free(__mem_load(a + 40))
    mut r = __release(__mem_load(a + 272), 88)
    mut r = __release(a, 512)
    mut r = hub_look(g)
    mut r = hub_wake(g)
}

// The graph with the key k that this daemon runs or follows, but not the
// graph no, or 0.
fn graph_key(k: [u8], no: i64) (r: i64) {
    let g: i64 = g_graphs
    mut r = 0
    while g != 0 && r == 0 {
        if __mem_load(g + 320) == 1 && __mem_load(g + 600) == 0 && g != no {
            if hub_same(cs(g + 328), k) == 1 {
                let f: i64 = __mem_load(g + 632)
                mut r = g
                if f != 0 {
                    // one that is to be forgotten does not count
                    if __mem_load(f + 72) > 1 {
                        mut r = 0
                    }
                }
            }
        }
        mut g = __mem_load(g + 8)
    }
}

// The graph with the key in the path p of a request, or 0.
fn graph_find(p: [u8]) (r: i64) {
    mut r = 0
    if p.len >= 43 {
        mut r = graph_key(p[11..43], 0)
    }
}

// GET /v1/graphs/KEY/lines?from=N: the graph, which runs on this daemon
// from now on, and g_from lines are there already; 0 when the answer is an
// error.
let g_from: i64 = 0
fn client_request(c: i64) (r: i64) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let g: i64 = graph_find(p)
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
    } else {
        if lines_find(g, from) < 0 {
            mut e = refuse(c, 409, "this daemon does not have the line that comes next")
        } else {
            if __mem_load(g + 432) == 1 {
                mut e = stand_take(g)
            }
            mut g_from = from
            mut r = g
        }
    }
}

// === Pages that go on where they were ===

// Send the page of the part p what it may have.
fn page_feed(p: i64) (r: i64) {
    let w: i64 = __mem_load(p + 40)
    let from: i64 = __mem_load(p + 352)
    let sent: i64 = __mem_load(p + 360)
    let may: i64 = __mem_load(p + 368)
    mut r = 0
    if w != 0 && __mem_load(p + 408) == 1 && may > sent {
        if __mem_load(w + 48) != 0 {
            mut r = writer_add(w, buf_ptr(p + 328) + sent - from, may - sent)
            __mem_store(p + 360, may)
        }
    }
}

// The page has the frames up to the position n.  1, or 0 when that cannot
// be.
fn page_has(p: i64, n: i64) (r: i64) {
    let from: i64 = __mem_load(p + 352)
    mut r = 0
    if n >= from && n <= from + buf_len(p + 328) {
        let e: i64 = buf_drop(p + 328, n - from)
        __mem_store(p + 352, n)
        mut r = 1
    }
}

// The first frame on a new connection of a page: A, with how many bytes of
// frames the page has got and how many it has sent in all.
fn page_hello(g: i64, p: i64, kind: i64, s: [u8]) (r: i64) {
    let w: i64 = __mem_load(p + 40)
    let ok: i64 = 0
    mut r = 0
    if kind == 65 && s.len == 16 {
        if __mem_load(s.ptr + 8) >= __mem_load(p + 376) {
            mut ok = page_has(p, __mem_load(s.ptr))
        }
    }
    if ok == 1 {
        __mem_store(p + 408, 1)
        if __mem_load(g + 432) == 0 && w != 0 {
            mut r = hub_head(w + 8, 65, 0, 0, 8)
            mut r = writer_add(w, p + 376, 8)
            __mem_store(p + 360, __mem_load(s.ptr))
            if __mem_load(p + 368) < __mem_load(p + 360) {
                // it has seen this already
                __mem_store(p + 368, __mem_load(p + 360))
            }
        }
        if (__mem_load(p + 64) & 2) != 0 {
            mut r = hub_event(g, p, "away", 0)
        }
    } else {
        // another page, or this daemon does not know what the page has seen
        __mem_store(p + 64, __mem_load(p + 64) & (0 - 17))
        __mem_store(p + 392, 1)
        if __mem_load(g + 432) == 0 && w != 0 {
            if __mem_load(w + 48) != 0 {
                mut r = page_bye(__mem_load(w + 48), __mem_load(p + 240), 0, 0, "this page cannot go on in the graph: it has another state than the daemon")
            }
            mut r = writer_end(w, 2)
        }
    }
}

// A frame of n bytes came from such a page and was done.  Tell it now and
// then how much came: it keeps what it has sent until then.
fn page_count(p: i64, n: i64) (r: i64) {
    let all: i64 = __mem_load(p + 376) + n
    mut r = 0
    __mem_store(p + 376, all)
    if all - __mem_load(p + 384) >= 65536 {
        __mem_store(p + 384, all)
        mut r = hub_head(p + 328, 65, 0, 0, 8)
        mut r = buf_bytes(p + 328, p + 376, 8)
    }
}

// The page of the part p is there.
fn page_enter(p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let top: i64 = event_begin(g, 74, p, 0, view([u8], "", 0))
    __mem_store(p + 64, __mem_load(p + 64) | 16)
    __mem_store(p + 392, 0)
    __mem_store(p + 408, 0)
    if __mem_load(g + 680) != 0 {
        mut r = page_standby(p, cs(__mem_load(g + 680)))
    }
    mut r = event_end(g, top)
}

// Tell the page where the standby is: an address, or no bytes.
fn page_standby(p: i64, url: [u8]) (r: i64) {
    let o: i64 = part_out(p)
    mut r = hub_head(o, 72, 0, 0, url.len)
    mut r = buf_add(o, url)
    mut r = part_wake(p)
}

// Its connection is gone, but it may come back.
fn page_away(p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let top: i64 = event_begin(g, 87, p, 0, view([u8], "", 0))
    __mem_store(p + 64, __mem_load(p + 64) & (0 - 17))
    __mem_store(p + 392, 1)
    __mem_store(p + 400, __clock_ns())
    __mem_store(p + 408, 0)
    mut r = hub_event(g, p, "away", 1)
    mut r = event_end(g, top)
}

// === The link to the standby ===

// The daemons that the node v of the request s names: for the graph g.  1,
// or 0 after the answer for c: an error.
fn stand_places(g: i64, c: i64, s: [u8], tape: [i64], v: i64) (r: i64) {
    let n: i64 = 1
    let i: i64 = 0
    let e: i64 = 0
    let list: i64 = __malloc(8 * 16)
    let probe: i64 = __alloca(512)
    if json_kind(tape, v) == 6 {
        mut n = json_count(tape, v)
    }
    __mem_store(g + 368, list)
    mut r = 1
    if n > 8 {
        mut r = 0
        mut e = refuse(c, 400, "standby: more than 8 daemons")
    }
    while i < n && r == 1 {
        let o: i64 = v
        if json_kind(tape, v) == 6 {
            mut o = json_item(tape, v, i)
        }
        let url: i64 = 0
        let token: i64 = 0
        if json_kind(tape, o) == 5 {
            let w: i64 = hub_string(s, tape, o)
            if hosts_file(cs(w)) == 1 {
                mut url = g_host_url
                mut token = g_host_token
            }
            mut e = cat_free(w)
        }
        if json_kind(tape, o) == 7 {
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
            __mem_store(list + i * 16, url)
            __mem_store(list + i * 16 + 8, token)
            mut i = i + 1
            __mem_store(g + 376, i)
            if far_url(probe, url) == 0 {
                mut r = 0
                mut e = hub_refuse(c, 400, "standby: not an address like http://192.0.2.1:3386: ", url)
            }
        }
    }
}

// The graph g may have a standby: the fields for that.
fn stand_setup(g: i64) (r: i64) {
    let i: i64 = 0
    __mem_store(g + 320, 1)
    __mem_store(g + 384, 0 - 1)
    __mem_store(g + 392, __malloc(512))
    __mem_store(g + 552, g_record)
    __mem_store(g + 536, __clock_ns())
    __mem_store(g + 648, __clock_ns())
    __mem_store(g + 664, __clock_ns())
    mut r = hub_key(g + 688)
    mut r = buf_init(g + 440, 16384)
    mut r = buf_init(g + 496, 4096)
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        if __mem_load(p + 24) == 3 && __mem_load(p + 248) == 0 {
            __mem_store(p + 320, 3)
            mut r = buf_init(p + 328, 4096)
        }
        mut i = i + 1
    }
    let q: i64 = __mem_load(g + 392)
    __mem_store(q, g)
    __mem_store(q + 8, 0)
    __mem_store(q + 24, 4)
    mut r = buf_init(q + 160, 4096)
    if __mem_load(g + 296) == 0 {
        __mem_store(g + 296, __chan_create(1))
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
fn stand_free(g: i64) (r: i64) {
    let i: i64 = 0
    if __mem_load(g + 432) == 0 && __mem_load(g + 600) == 0 {
        if g_ended_keys == 0 {
            mut g_ended_keys = __malloc(256 * 32)
        }
        mut r = buf_copy(g_ended_keys + g_ended_next * 32, g + 328, 32)
        mut g_ended_next = (g_ended_next + 1) % 256
    }
    let q: i64 = __mem_load(g + 392)
    let list: i64 = __mem_load(g + 368)
    mut r = buf_free(g + 440)
    mut r = buf_free(g + 496)
    if q != 0 {
        mut r = part_clear(q)
        mut r = buf_free(q + 160)
        if __mem_load(q + 296) != 0 {
            mut r = cat_free(__mem_load(q + 296))
        }
        mut r = __release(q, 512)
    }
    if list != 0 {
        while i < __mem_load(g + 376) {
            mut r = cat_free(__mem_load(list + i * 16))
            mut r = cat_free(__mem_load(list + i * 16 + 8))
            mut i = i + 1
        }
        mut r = __release(list, 8 * 16)
    }
    if __mem_load(g + 680) != 0 {
        mut r = cat_free(__mem_load(g + 680))
    }
}

// When this daemon did not run for a while: that does not count.
fn stand_slept(g: i64, now: i64) (r: i64) {
    let gap: i64 = now - __mem_load(g + 736)
    let i: i64 = 0
    mut r = 0
    if __mem_load(g + 736) != 0 && gap > 3000000000 {
        __mem_store(g + 536, __mem_load(g + 536) + gap)
        while i < __mem_load(g + 32) {
            let p: i64 = hub_part(g, i)
            if __mem_load(p + 304) != 0 {
                __mem_store(p + 304, __mem_load(p + 304) + gap)
            }
            __mem_store(p + 400, __mem_load(p + 400) + gap)
            mut i = i + 1
        }
    }
    __mem_store(g + 736, now)
}

// Looks, every second and when something happens, whether the graph g
// needs a standby, and calls the next one of the list.
fn stand_look(g: i64, now: i64) (r: i64) {
    let q: i64 = __mem_load(g + 392)
    let n: i64 = __mem_load(g + 376)
    mut r = 0
    if __mem_load(g + 400) == 0 && n > i64(__mem_load(g + 752) > 0) && now >= __mem_load(g + 576) {
        if __mem_load(q + 264) == 0 {
            let k: i64 = (__mem_load(g + 384) + 1) % n
            if k + 1 == __mem_load(g + 752) {
                mut k = (k + 1) % n
            }
            if __mem_load(g + 592) == 1 {
                // the same one: it says whether it is the hub now
                mut k = __mem_load(g + 384)
            }
            let a: i64 = __mem_load(g + 368) + k * 16
            mut r = part_clear(q)
            mut r = buf_clear(q + 160)
            __mem_store(g + 384, k)
            __mem_store(g + 400, 1)
            __mem_store(q + 64, 0)
            __mem_store(q + 136, __mem_load(a + 8))
            __mem_store(q + 144, buf_cstr_len(__mem_load(a + 8)))
            __mem_store(q + 152, __mem_load(a))
            __mem_store(q + 256, __mem_load(a))
            mut r = far_url(q, __mem_load(a))
            mut r = part_begin(q)
        }
    }
    // a line without text: the client sees that the daemon is there
    let c: i64 = __mem_load(g + 528)
    if c != 0 && now - __mem_load(g + 664) > 4000000000 {
        if __mem_load(c + 64) == 0 {
            __mem_store(g + 664, now)
            mut r = http_chunk(__mem_load(c + 216), view([u8], "\n", 1))
            mut r = writer_wake(__mem_load(c + 40))
        }
    }
    if now - __mem_load(g + 744) > 4000000000 {
        __mem_store(g + 744, now)
        mut r = pages_greet(g)
    }
    if c == 0 && __mem_load(g + 624) == 0 && now - __mem_load(g + 536) > g_group_wait * 1000000000 {
        __mem_store(g + 672, 1)
        mut r = hub_over(g, "the client went away", 0)
    }
}

// An empty text to every page: it sees that this daemon is there.
fn pages_greet(g: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        let w: i64 = __mem_load(p + 40)
        if __mem_load(p + 24) == 3 && (__mem_load(p + 64) & 24) == 16 && w != 0 {
            if __mem_load(w + 48) != 0 && __mem_load(w + 40) == 0 {
                mut r = ws_put(__mem_load(w + 48) + 32, 1, view([u8], "", 0))
                mut r = writer_wake(w)
            }
        }
        mut i = i + 1
    }
}

// The standby that the link q called has answered: it gets the state.
fn stand_begin(q: i64) (r: i64) {
    let g: i64 = __mem_load(q)
    let w: i64 = __mem_load(q + 40)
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
        mut r = hub_head(w + 8, 78, 0, more, n)
        mut r = buf_bytes(w + 8, buf_ptr(b) + at, n)
        mut at = at + n
    }
    // events wait behind it
    __mem_store(q + 304, buf_len(b))
    __mem_store(q + 288, __mem_load(g + 408))
    mut r = buf_free(b)
    mut r = writer_wake(w)
    __mem_store(g + 400, 2)
}

// A frame from the standby.
fn stand_frame(q: i64, kind: i64, n: i64) (r: i64) {
    let g: i64 = __mem_load(q)
    mut r = 0
    // what still comes from a link that was given up is not about the
    // standby of now
    if kind == 65 && __mem_load(g + 400) >= 2 && (__mem_load(q + 64) & 40) == 0 {
        if __mem_load(g + 400) == 2 {
            // it has the state and follows.  What goes out from now on
            // waits for it, this line first: who knows of the standby has
            // seen nothing that it does not know.
            __mem_store(g + 400, 3)
            __mem_store(g + 592, 0)
            __mem_store(g + 584, 0)
            __mem_store(g + 656, 0)
            __mem_store(q + 304, 0)
            mut r = say_graph(g)
            mut r = say("the standby is ")
            mut r = say(__mem_load(q + 152))
            mut r = say("\n")
            mut r = stand_tell(g, cs(__mem_load(q + 152)), 0)
        }
        mut r = event_seen(g, n)
    }
    if kind == 84 {
        mut r = stand_taken(g)
    }
}

// The line for the client and the frame for pages about the standby: its
// address, or no bytes when there is none, for the reason why.
fn stand_tell(g: i64, url: [u8], why: string) (r: i64) {
    let top: i64 = event_begin(g, 72, 0, 0, url)
    let b = hub_scratch(g)
    let i: i64 = 0
    if __mem_load(g + 680) != 0 {
        mut r = cat_free(__mem_load(g + 680))
        __mem_store(g + 680, 0)
    }
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"standby\":")
    if url.len > 0 {
        __mem_store(g + 680, hub_copy(url))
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
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        let bits: i64 = __mem_load(p + 64) & 24
        if __mem_load(p + 320) == 3 && bits == 0 {
            // it gets it when it comes back
            mut bits = 16
        }
        if __mem_load(p + 24) == 3 && bits == 16 {
            mut r = page_standby(p, url)
        }
        mut i = i + 1
    }
    mut r = event_end(g, top)
}

// The standby, or the one that was called, is not there: the graph goes
// on without it.
fn stand_lost(q: i64, why: string) (r: i64) {
    let g: i64 = __mem_load(q)
    let was: i64 = __mem_load(g + 400)
    mut r = 0
    if (__mem_load(q + 64) & 40) == 0 {
        __mem_store(q + 64, __mem_load(q + 64) | 32)
        __mem_store(g + 400, 0)
        mut r = writer_end(__mem_load(q + 40), 2)
        if __mem_load(q + 216) > 0 {
            mut r = proc_shutdown(__mem_load(q + 216))
        }
        if was == 3 && __mem_load(g + 528) == 0 {
            // the client may be with the standby now
            __mem_store(g + 592, 1)
        }
        // every daemon of the list once, and then after a while again
        let n: i64 = __mem_load(g + 376) - i64(__mem_load(g + 752) > 0)
        __mem_store(g + 584, __mem_load(g + 584) + 1)
        __mem_store(g + 576, __clock_ns())
        if was == 3 {
            __mem_store(g + 584, 0)
            __mem_store(g + 576, __clock_ns() + 500000000)
            if __mem_load(g + 592) == 0 {
                __mem_store(g + 384, 0 - 1)
            }
        }
        if __mem_load(g + 584) >= n {
            let wait: i64 = g_stand_wait * (__mem_load(g + 584) / n)
            if wait > 30000000000 {
                mut wait = 30000000000
            }
            __mem_store(g + 576, __clock_ns() + wait)
        }
        if __mem_load(g + 72) < 2 && __mem_load(g + 600) == 0 {
            if __mem_load(g + 656) == 0 && (was == 3 || __mem_load(g + 584) == n) {
                __mem_store(g + 656, 1)
                mut r = say_graph(g)
                mut r = say("no standby: ")
                mut r = say(why)
                mut r = say("\n")
                mut r = stand_tell(g, view([u8], "", 0), why)
            }
        }
        if __mem_load(g + 592) == 0 {
            mut r = event_seen(g, 0 - 1)
        }
        mut r = hub_look(g)
    }
}

fn say_graph(g: i64) (r: i64) {
    mut r = say("graph ")
    mut r = say_num(__mem_load(__mem_load(g)))
    mut r = say(": ")
}

// The standby runs the graph now: everything here stops, and nobody hears
// of an end.
fn stand_taken(g: i64) (r: i64) {
    let a: i64 = __mem_load(g + 528)
    mut r = 0
    if __mem_load(g + 600) == 0 {
        __mem_store(g + 600, 1)
        __mem_store(g + 400, 0)
        __mem_store(g + 424, 1)
        mut r = say_graph(g)
        mut r = say("the standby runs it now\n")
        mut r = hub_over_at(g, "another daemon runs the graph now", 0)
        if a != 0 {
            mut r = client_stop(a)
        }
        mut r = hub_wake(g)
    }
}

// The graph g has ended, and the client has its last line or does not come
// for it: the standby may forget it.
fn stand_close(g: i64) (r: i64) {
    let q: i64 = __mem_load(g + 392)
    let w: i64 = __mem_load(q + 40)
    let there: i64 = 0
    mut r = 0
    __mem_store(q + 64, __mem_load(q + 64) | 8)
    if __mem_load(g + 400) >= 2 && w != 0 {
        mut there = __mem_load(w + 40) == 0
    }
    if there == 1 {
        // the end of the writer ends the connection
        mut r = hub_head(w + 8, 81, 0, 0, 0)
        mut r = writer_end(w, 1)
    } else {
        if w != 0 {
            mut r = writer_end(w, 2)
        }
        if __mem_load(q + 216) > 0 {
            mut r = proc_shutdown(__mem_load(q + 216))
        }
    }
    __mem_store(g + 400, 0)
}

// === Following a graph ===
//
// The record of a graph that this daemon follows (112 bytes):
//   +0   the graph, 0 until its state has come
//   +8   its run, +16 the connection
//   +24  a buffer: what came, +48 a buffer: the state so far
//   +72  0 it follows, 1 the graph runs here now, 2 it is to be forgotten
//   +80  a channel that wakes its coroutine in serve
//   +88  the id of the program

// POST /v1/programs/ID/standby?key=KEY&seconds=N&hub=DIGITS: the record, or
// 0 when the answer is an error.
fn stand_request(c: i64, id: i64) (r: i64) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let path: i64 = program_path(id)
    let e: i64 = 0
    let g: i64 = 0
    let here: i64 = 0
    mut r = 0
    if q.len > 0 {
        mut q = q[1..]
    }
    let seconds: i64 = run_seconds(q)
    let key: i64 = query_find(q, "key")
    let hub: i64 = query_find(q, "hub")
    if key != 0 && hub != 0 {
        mut g = graph_key(cs(key), 0)
        mut here = stand_ended(cs(key))
    }
    if g != 0 {
        if __mem_load(g + 432) == 0 {
            mut here = 1 + hub_same(cs(g + 688), cs(hub))
        }
    }
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else {
    if http_header_has(c, "upgrade", "dfvm-standby") == 0 || key == 0 {
        mut e = refuse(c, 400, "this address is for other daemons (Upgrade: dfvm-standby)")
    } else {
    if __mem_load(c + 200) == 0 {
        mut e = refuse(c, 403, "the state of a graph needs an encrypted connection (DAEMON.md)")
    } else {
    if here == 1 {
        mut e = refuse(c, 409, "this daemon runs the graph now, or has run it to its end")
    } else {
    if here == 2 {
        mut e = refuse(c, 400, "a daemon is no standby for itself")
    } else {
    if seconds < 0 {
        mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
    } else {
    if g_nruns >= g_max_runs {
        mut e = refuse(c, 503, "as many programs run as this daemon allows")
    } else {
        mut r = __malloc(112)
        __mem_store(r + 8, run_new(c, id))
        __mem_store(r + 16, c)
        mut e = buf_init(r + 24, 65536)
        mut e = buf_init(r + 48, 4096)
        __mem_store(r + 80, __chan_create(1))
        mut e = http_last(c)
        mut e = buf_str(c + 32, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: dfvm-standby\r\n\r\n")
    }
    }
    }
    }
    }
    }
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
fn stand_drop(f: i64, how: i64) (r: i64) {
    mut r = 0
    if __mem_load(f + 72) == 0 {
        __mem_store(f + 72, how)
        if how != 2 {
            // the hub, when it is there, stops
            let c: i64 = __mem_load(f + 16)
            if c != 0 {
                mut r = hub_head(c + 32, 84, 0, 0, 0)
                mut r = conn_send(c)
            }
        }
        if __mem_load(f + 16) != 0 {
            mut r = proc_shutdown(http_fd(__mem_load(f + 16)))
        }
        mut r = __chan_send(__mem_load(f + 80), 1)
    }
}

// What came over the connection c for the record f.  1, or 0 when it is not
// right or no more is to come.  When the graph runs here, what is left of it
// does not count any more: nobody has seen what came out of that.
fn stand_frames(f: i64, c: i64) (r: i64) {
    let b: i64 = f + 24
    let at: i64 = 0
    let go: i64 = 1
    let e: i64 = buf_add(b, buf_view(c + 8))
    let some: i64 = 0
    mut e = buf_clear(c + 8)
    mut r = 1
    while go == 1 && r == 1 && __mem_load(f + 72) == 0 {
        mut go = 0
        if at + 16 <= buf_len(b) {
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
    if some == 1 && __mem_load(f) != 0 && r == 1 {
        mut e = hub_head(c + 32, 65, 0, __mem_load(__mem_load(f) + 408), 0)
    }
}

// One frame from the hub: do what it has done.
fn stand_event(f: i64, kind: i64, i: i64, n: i64, s: [u8]) (r: i64) {
    let g: i64 = __mem_load(f)
    let p: i64 = 0
    let e: i64 = 0
    mut r = 1
    if kind == 78 {
        mut e = buf_add(f + 48, s)
        if n == 0 {
            mut g = stand_get(f, buf_view(f + 48))
            mut e = buf_free(f + 48)
            if g != 0 {
                // the hub has come again, maybe: this takes the place of
                // the state that was there, if the client has not taken
                // that in the meantime
                let old: i64 = graph_key(cs(g + 328), g)
                if old != 0 {
                    if __mem_load(old + 432) == 1 {
                        mut e = stand_drop(__mem_load(old + 632), 2)
                    } else {
                        mut e = hub_free(g)
                        mut g = 0
                        mut e = stand_drop(f, 3)
                    }
                }
            }
            __mem_store(f, g)
            if g == 0 {
                mut r = 0
            } else {
                __mem_store(__mem_load(f + 8) + 128, g)
                __mem_store(__mem_load(f + 8) + 40, __mem_load(g + 648))
                mut r = say_graph(g)
                mut r = say("follows another daemon\n")
                mut r = 1
            }
        }
    } else {
    if g == 0 {
        mut r = 0
    } else {
        if i < __mem_load(g + 32) {
            mut p = hub_part(g, i)
        }
        if p == 0 && (kind == 70 || kind == 76 || kind == 66 || kind == 74 || kind == 87) {
            mut r = 0
            mut kind = 0
        }
        if kind == 70 { mut e = hub_frame(p, s.ptr, s.len) }
        if kind == 76 { mut e = part_lost(p, s.ptr, n) }
        if kind == 66 { mut e = part_reset(p) }
        if kind == 74 { mut e = page_enter(p) }
        if kind == 87 { mut e = page_away(p) }
        if kind == 79 {
            // the reason and the host, each with a zero byte behind it
            let why: i64 = s.ptr
            let host: i64 = why + buf_cstr_len(why) + 1
            if __byte_load(why, 0) == 0 { mut why = 0 }
            if __byte_load(host, 0) == 0 { mut host = 0 }
            if n == 1 { __mem_store(g + 272, 1) }
            mut e = hub_over_at(g, why, host)
        }
        if kind == 84 {
            let b = hub_scratch(g)
            mut e = buf_clear(b)
            mut e = buf_add(b, s)
            mut e = hub_say(g, b)
        }
        if kind == 72 { mut e = stand_tell(g, s, 0) }
        if kind == 90 { mut e = lines_last(g) }
        if kind == 81 {
            __mem_store(f + 72, 2)
            mut r = 0
        }
    }
    }
}

// The last line is there.
fn lines_last(g: i64) (r: i64) {
    let top: i64 = event_begin(g, 90, 0, 0, view([u8], "", 0))
    __mem_store(g + 568, 1)
    mut r = event_end(g, top)
}

// The record f is done: the graph is another one's now (how is 1), or is
// forgotten.
fn stand_end(f: i64) (r: i64) {
    let g: i64 = __mem_load(f)
    if __mem_load(f + 72) != 1 {
        mut r = run_free(__mem_load(f + 8))
        if g != 0 {
            mut r = hub_free(g)
        }
    }
    mut r = buf_free(f + 24)
    mut r = buf_free(f + 48)
    mut r = __release(__mem_load(f + 80), 88)
    mut r = __release(f, 112)
}

// === Taking over ===

// The graph g, which this daemon has followed, runs here from now on.
fn stand_take(g: i64) (r: i64) {
    let f: i64 = __mem_load(g + 632)
    let now: i64 = __clock_ns()
    let i: i64 = 0
    let why: string = "the daemon that ran the graph is gone"
    let b = hub_scratch(g)
    mut r = stand_drop(f, 1)
    __mem_store(g + 632, 0)
    __mem_store(g + 432, 0)
    __mem_store(g + 728, 1)
    __mem_store(g + 536, now)
    __mem_store(g + 664, now)
    if __mem_load(g + 680) != 0 {
        mut r = cat_free(__mem_load(g + 680))
        __mem_store(g + 680, 0)
    }
    // all that is known may be seen
    __mem_store(g + 488, __mem_load(g + 472) + buf_len(g + 440))
    __mem_store(g + 560, __mem_load(g + 488))
    mut r = say_graph(g)
    mut r = say("runs here now\n")
    if __mem_load(g + 568) == 0 {
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"takeover\":true,\"run\":")
        mut r = buf_num(b, __mem_load(__mem_load(g)))
        mut r = buf_byte(b, '}')
        mut r = hub_say(g, b)
    }
    while i < __mem_load(g + 32) && __mem_load(g + 72) < 2 {
        let p: i64 = hub_part(g, i)
        let bits: i64 = __mem_load(p + 64)
        __mem_store(p + 304, 0)
        if __mem_load(p + 320) == 3 {
            __mem_store(p + 368, __mem_load(p + 352) + buf_len(p + 328))
            __mem_store(p + 472, __mem_load(p + 368))
        }
        if (bits & 8) == 0 {
            if __mem_load(p + 24) == 3 {
                if (bits & 16) != 0 {
                    if __mem_load(p + 320) == 3 {
                        mut r = page_away(p)
                    } else {
                        mut r = part_lost(p, why, 0)
                    }
                }
                __mem_store(p + 400, now)
            } else {
                if (bits & 32) == 0 {
                    mut r = part_gone(p, why)
                    // that was not because of its nodes
                    __mem_store(p + 488, 0)
                }
                __mem_store(p + 272, now)
                __mem_store(p + 280, 0)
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

fn put_word(b: i64, v: i64) (r: i64) {
    let a: i64 = __alloca(16)
    __mem_store(a, v)
    mut r = buf_bytes(b, a, 8)
}

fn put_bytes(b: i64, s: [u8]) (r: i64) {
    mut r = put_word(b, s.len)
    mut r = buf_add(b, s)
    while buf_len(b) % 8 != 0 {
        mut r = buf_byte(b, 0)
    }
}

// A text, or 0.
fn put_text(b: i64, s: i64) (r: i64) {
    if s == 0 {
        mut r = put_word(b, 0 - 1)
    } else {
        mut r = put_bytes(b, cs(s))
    }
}

// The n words at address a.
fn put_words(b: i64, a: i64, n: i64) (r: i64) {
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
        if __mem_load(g_get_at) == 0 - 1 {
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
fn get_buf(b: i64) (r: i64) {
    let s: [u8] = get_bytes()
    mut r = 0
    if s.len > 0 {
        mut r = again_buf(b)
        mut r = buf_add(b, s)
    }
}

fn put_echo(b: i64, k: i64) (r: i64) {
    let i: i64 = 0
    if k == 0 {
        mut r = put_word(b, 0)
    } else {
        mut r = put_word(b, 1)
        mut r = put_words(b, k, 6)
        mut r = put_word(b, __mem_load(k + 64))
        while i < __mem_load(k + 56) {
            let a: i64 = __mem_load(k + 48) + i * 16
            if __mem_load(a) != 0 {
                mut r = put_words(b, a, 2)
            }
            mut i = i + 1
        }
        mut r = put_bytes(b, buf_view(k + 72))
        mut r = put_word(b, __mem_load(k + 96))
        mut r = put_bytes(b, buf_view(k + 104))
    }
}

fn get_echo() (r: i64) {
    mut r = 0
    if get_word() == 1 {
        mut r = echo_new(0)
        let e: i64 = get_words(r, 6)
        let n: i64 = get_word()
        while n > 0 && g_get_bad == 0 {
            let h: i64 = get_word()
            mut e = echo_room(r)
            let a: i64 = echo_find(r, h)
            __mem_store(a, h)
            __mem_store(a + 8, get_word())
            __mem_store(r + 64, __mem_load(r + 64) + 1)
            mut n = n - 1
        }
        mut e = get_buf(r + 72)
        __mem_store(r + 96, get_word())
        mut e = get_buf(r + 104)
    }
}

// The state of the graph g at the end of the buffer b.
fn stand_put(g: i64, b: i64) (r: i64) {
    let args: i64 = __mem_load(g + 128) + 16
    let n: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    // the version of all this
    mut r = put_word(b, 1)
    mut r = put_bytes(b, view([u8], g + 328, 32))
    mut r = put_word(b, __mem_load(g + 136))
    mut r = put_word(b, __clock_ns() - __mem_load(g + 648))
    mut r = put_word(b, __mem_load(g + 552))
    mut r = put_word(b, __mem_load(g + 408))
    mut r = put_word(b, __mem_load(g + 72))
    mut r = put_word(b, __mem_load(g + 120))
    mut r = put_word(b, __mem_load(g + 272))
    mut r = put_word(b, __mem_load(g + 568))
    mut r = put_word(b, __mem_load(g + 728))
    mut r = put_text(b, __mem_load(g + 80))
    mut r = put_text(b, __mem_load(g + 88))
    while __mem_load(args + n * 8) != 0 {
        mut n = n + 1
    }
    mut r = put_word(b, n)
    while i < n {
        mut r = put_text(b, __mem_load(args + i * 8))
        mut i = i + 1
    }
    mut r = put_bytes(b, buf_view(g + 96))
    // the list, and the number of the standby in it
    mut r = put_word(b, __mem_load(g + 376))
    mut i = 0
    while i < __mem_load(g + 376) {
        mut r = put_text(b, __mem_load(__mem_load(g + 368) + i * 16))
        mut r = put_text(b, __mem_load(__mem_load(g + 368) + i * 16 + 8))
        mut i = i + 1
    }
    mut r = put_word(b, __mem_load(g + 384))
    mut r = put_word(b, __mem_load(g + 640))
    mut r = put_word(b, __mem_load(g + 464))
    mut r = put_word(b, __mem_load(g + 472))
    mut r = put_bytes(b, buf_view(g + 440))
    // the parts
    mut r = put_word(b, __mem_load(g + 32))
    mut i = 0
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        mut r = put_text(b, __mem_load(p + 16))
        mut r = put_text(b, __mem_load(p + 256))
        mut r = put_word(b, __mem_load(p + 24))
        mut r = put_word(b, __mem_load(p + 248))
        mut r = put_word(b, __mem_load(p + 64))
        mut r = put_word(b, __mem_load(p + 280))
        mut r = put_word(b, __mem_load(p + 320))
        mut r = put_text(b, __mem_load(p + 152))
        mut r = put_text(b, __mem_load(p + 136))
        mut r = put_text(b, __mem_load(p + 296))
        if __mem_load(p + 24) == 3 {
            mut r = put_bytes(b, view([u8], p + 72, 32))
        }
        if __mem_load(p + 320) == 3 {
            mut r = put_bytes(b, buf_view(p + 328))
            mut r = put_word(b, __mem_load(p + 352))
            mut r = put_words(b, p + 376, 5)
        }
        if __mem_load(p + 320) == 1 {
            mut r = put_words(b, p + 432, 4)
            mut r = put_words(b, p + 480, 2)
            mut r = put_echo(b, __mem_load(p + 416))
            mut r = put_echo(b, __mem_load(p + 424))
        }
        mut i = i + 1
    }
    // the edges, and what each part does on them
    mut r = put_word(b, __mem_load(g + 48))
    while e < __mem_load(g + 48) {
        let x: i64 = __mem_load(g + 56) + e * 128
        let q: [u8] = buf_view(x + 24)
        mut r = put_bytes(b, q[__mem_load(x + 48)..])
        mut r = put_words(b, x + 56, 8)
        mut i = 0
        while i < __mem_load(g + 32) {
            let cell: i64 = hub_cell(g, e, i)
            if __mem_load(cell) + __mem_load(cell + 8) > 0 {
                mut r = put_cell(b, cell)
            }
            mut i = i + 1
        }
        mut e = e + 1
    }
    mut r = put_word(b, 1)
}

fn put_cell(b: i64, cell: i64) (r: i64) {
    let m: i64 = __mem_load(cell + 56)
    mut r = put_words(b, cell, 7)
    mut r = put_word(b, __mem_load(cell + 72))
    // the values that are in work there
    while m != 0 {
        mut r = put_bytes(b, view([u8], m + 24, msg_len(m) - 8))
        mut m = __mem_load(m + 16)
    }
    mut r = put_word(b, 0)
    mut r = put_words(b, cell + 80, 2)
    mut r = put_echo(b, __mem_load(cell + 96))
    mut r = put_echo(b, __mem_load(cell + 104))
    mut r = put_bytes(b, buf_view(cell + 112))
    mut r = put_words(b, cell + 136, 5)
}

fn get_cell(cell: i64) (r: i64) {
    let more: i64 = 1
    mut r = get_words(cell, 7)
    __mem_store(cell + 72, get_word())
    while more == 1 && g_get_bad == 0 {
        let s: [u8] = get_bytes()
        if s.len == 0 {
            mut more = 0
        } else {
            let m: msg = msg_new(s.len + 8)
            __mem_store(m + 16, 0)
            mut r = msg_move(m + 24, s.ptr, s.len)
            if __mem_load(cell + 56) == 0 {
                __mem_store(cell + 56, m)
            } else {
                __mem_store(__mem_load(cell + 64) + 16, m)
            }
            __mem_store(cell + 64, m)
        }
    }
    mut r = get_words(cell + 80, 2)
    __mem_store(cell + 96, get_echo())
    __mem_store(cell + 104, get_echo())
    mut r = get_buf(cell + 112)
    mut r = get_words(cell + 136, 5)
}

// A graph from the state s, for the record f: it follows another daemon.
// 0 when the state makes no sense.
fn stand_get(f: i64, s: [u8]) (r: i64) {
    let c: i64 = i64(http_open(0 - 1, 65536))
    let n: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    let ok: i64 = 1
    mut g_get_at = s.ptr
    mut g_get_end = s.ptr + s.len
    mut g_get_bad = 0
    if get_word() != 1 {
        mut ok = 0
    }
    let key: [u8] = get_bytes()
    let seconds: i64 = get_word()
    let ran: i64 = get_word()
    let g: i64 = hub_new(c, __mem_load(f + 8) + 48, 0, seconds)
    __mem_store(g, __mem_load(f + 8))
    __mem_store(g + 632, f)
    mut e = stand_setup(g)
    __mem_store(g + 432, 1)
    __mem_store(g + 648, __clock_ns() - ran)
    if key.len == 32 {
        mut e = buf_copy(g + 328, key.ptr, 32)
    }
    __mem_store(g + 552, get_word())
    __mem_store(g + 408, get_word())
    __mem_store(g + 72, get_word())
    __mem_store(g + 120, get_word())
    __mem_store(g + 272, get_word())
    __mem_store(g + 568, get_word())
    __mem_store(g + 728, get_word())
    __mem_store(g + 80, get_text())
    __mem_store(g + 88, get_text())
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
    __mem_store(g + 128, args)
    while i < n {
        let a: [u8] = get_bytes()
        __mem_store(args + 16 + i * 8, text)
        mut e = buf_copy(text, a.ptr, a.len)
        mut text = text + a.len + 1
        mut i = i + 1
    }
    let d: [u8] = get_bytes()
    mut e = buf_add(g + 96, d)
    mut n = get_word()
    if n < 0 || n > 8 {
        mut n = 0
        mut ok = 0
    }
    __mem_store(g + 368, __malloc(8 * 16))
    mut i = 0
    while i < n {
        __mem_store(__mem_load(g + 368) + i * 16, get_text())
        __mem_store(__mem_load(g + 368) + i * 16 + 8, get_text())
        mut i = i + 1
        __mem_store(g + 376, i)
    }
    __mem_store(g + 752, get_word() + 1)
    __mem_store(g + 640, get_word())
    __mem_store(g + 464, get_word())
    __mem_store(g + 472, get_word())
    mut e = get_buf(g + 440)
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
        if __mem_load(g + 48) != n {
            mut ok = 0
        }
    } else {
        mut ok = 0
    }
    mut k = 0
    while k < n && ok == 1 {
        let x: i64 = __mem_load(g + 56) + k * 128
        mut e = buf_add(x + 24, get_bytes())
        mut e = get_words(x + 56, 8)
        mut i = 0
        while i < __mem_load(g + 32) {
            let cell: i64 = hub_cell(g, k, i)
            if __mem_load(cell) + __mem_load(cell + 8) > 0 {
                mut e = get_cell(cell)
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

fn get_part(g: i64) (r: i64) {
    let hosts: i64 = get_text()
    let name: i64 = get_text()
    let kind: i64 = get_word()
    let p: i64 = 0
    let e: i64 = 0
    mut r = 0
    if hosts == 0 || name == 0 {
        mut g_get_bad = 1
    } else {
        mut p = hub_part_new(g, hosts, kind)
        if hub_same(cs(hosts), cs(name)) == 0 {
            __mem_store(p + 256, cat(name, 0, 0))
        }
        mut e = cat_free(hosts)
        mut e = cat_free(name)
        __mem_store(p + 248, get_word())
        __mem_store(p + 64, get_word())
        __mem_store(p + 280, get_word())
        __mem_store(p + 320, get_word())
        __mem_store(p + 152, get_text())
        __mem_store(p + 136, get_text())
        __mem_store(p + 296, get_text())
        if __mem_load(p + 136) != 0 {
            __mem_store(p + 144, buf_cstr_len(__mem_load(p + 136)))
            mut e = far_url(p, __mem_load(p + 152))
        }
        if kind == 3 {
            let key: [u8] = get_bytes()
            if key.len == 32 {
                mut e = buf_copy(p + 72, key.ptr, 32)
            }
        }
        if __mem_load(p + 320) == 3 {
            mut e = again_buf(p + 328)
            mut e = get_buf(p + 328)
            __mem_store(p + 352, get_word())
            mut e = get_words(p + 376, 5)
        }
        if __mem_load(p + 320) == 1 {
            mut e = get_words(p + 432, 4)
            mut e = get_words(p + 480, 2)
            __mem_store(p + 416, get_echo())
            __mem_store(p + 424, get_echo())
            __mem_store(g + 544, __mem_load(g + 544) + __mem_load(p + 456))
        }
    }
}
