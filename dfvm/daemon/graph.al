// graph.al: graphs that run on several hosts (a part of dfvmd.al)
//
// A program with a graph of coroutines (lib/graph.al) runs as one part per
// host: a process of this daemon, a process of another daemon, or a page.
// Each part runs the nodes of its host.  The daemon that got the request
// is the hub: it starts the parts, and every edge that has ends on several
// of them goes through it.
//
//   POST /v1/programs/ID/graph     run a graph (the hub)
//   POST /v1/programs/ID/part      run one part of it, for another daemon
//   GET  /v1/graphs/KEY            what a page needs to know to take part
//   GET  /v1/graphs/KEY/program    the program
//   GET  /v1/graphs/KEY            as a WebSocket: take part
//
// A part sends and gets frames (lib/graph.al describes them).  Three more
// kinds say what else a part does, made by the daemon that runs it or by
// the page:
//
//   O   output of the program, X error output
//   Q   the part has ended: count is the status, or 256 and the signal;
//       a page adds the reason as text
//
// The hub keeps, for each edge, a queue of what came and was not passed on
// yet.  A part that writes the edge may have size values in the queue (the
// size of the edge); a part that reads it says how many values it can
// take.  So no host is flooded, and a slow reader slows the writers down.
// When nodes of several parts read one edge, its size is divided among
// them by the number of these nodes, but a part may always have one value
// more than it has nodes: the next one is there when a node is done.
//
// Any failure stops the whole graph: a part that ends too early, a lost
// connection, the time limit, or the client that goes away.
//
// Only the hosts of a group may be lost (nodes @HOST[]/NODE).  Each of
// them is a part of its own, and the hub keeps every value that it gave to
// such a part until the part says that the work on it is done; the results
// come with that word, all at once.  When the part is lost, its values go
// back to the front of the queue, for the others, and what it has sent
// before counts.  The hub tries again and again to reach a lost host; when
// it is back, it gets work like any other.

//
// With a standby the graph goes on when the hub itself is lost, and then
// also hosts outside groups may be lost for a while: standby.al and
// again.al.

import "lib/msg.al"

let g_graphs: i64 = 0       // the graphs that run, a list through +8
let g_group_wait: i64 = 60  // how many seconds a graph waits for a host of
                            // a group that has none left

// === What is to be sent ===
//
// A writer has a buffer, and a coroutine that sends it:
//   +0 the socket, +8 the buffer, +32 a channel that wakes the coroutine,
//   +40 1: end when all is sent, 2: end now, 3: it has ended, +48 the
//   connection of lib/http.al whose buffer is sent instead, or 0, +56 1:
//   the buffer goes as a message of a WebSocket, +64 the graph, +72 a
//   channel that gets 1 when it has ended, +80 how much of the buffer is
//   sent, +88 the record of an encrypted connection (lib/secure.al), or 0,
//   +96 the part that it belongs to, or 0: to the client

fn writer_new(g: i64, p: i64, fd: i64, c: i64, ws: i64) (r: i64) {
    mut r = __malloc(104)
    __mem_store(r, fd)
    __mem_store(r + 32, __chan_create(1))
    __mem_store(r + 48, c)
    __mem_store(r + 56, ws)
    __mem_store(r + 64, g)
    __mem_store(r + 72, __chan_create(1))
    __mem_store(r + 96, p)
    let e: i64 = buf_init(r + 8, 16384)
    mut e = part_spawn(g, p, __coro_create(writer_run, r))
}

fn writer_wake(w: i64) (r: i64) {
    mut r = __chan_send(__mem_load(w + 32), 1)
}

fn writer_add(w: i64, p: i64, n: i64) (r: i64) {
    mut r = buf_bytes(w + 8, p, n)
    mut r = writer_wake(w)
}

// How many bytes wait.
fn writer_left(w: i64) (r: i64) {
    mut r = buf_len(w + 8) - __mem_load(w + 80)
    if __mem_load(w + 48) != 0 {
        mut r = r + buf_len(__mem_load(w + 48) + 32) - __mem_load(__mem_load(w + 48) + 56)
    }
    if __mem_load(w + 88) != 0 {
        mut r = r + secure_left(__mem_load(w + 88))
    }
}

// The coroutine ends: how is 1 after all is sent, 2 now.
fn writer_end(w: i64, how: i64) (r: i64) {
    if w != 0 {
        if __mem_load(w + 40) < how {
            __mem_store(w + 40, how)
        }
        mut r = writer_wake(w)
    }
    mut r = 0
}

// Send what can be sent at once: 1 when nothing is left, 0 when the rest
// must wait for room, -1 when the connection is broken.
fn writer_push(w: i64) (r: i64) {
    let c: i64 = __mem_load(w + 48)
    let b: i64 = w + 8
    let e: i64 = 1
    mut r = 1
    if c != 0 {
        if buf_len(b) > 0 && __mem_load(w + 56) == 1 {
            mut e = ws_put(c + 32, 2, buf_view(b))
            mut e = buf_clear(b)
        }
        mut r = conn_send(c)
    } else {
        let at: i64 = __mem_load(w + 80)
        let s: i64 = __mem_load(w + 88)
        while at < buf_len(b) && e > 0 {
            if s == 0 {
                mut e = net_send(__mem_load(w), buf_ptr(b) + at, buf_len(b) - at)
            } else {
                mut e = secure_send(s, __mem_load(w), buf_ptr(b) + at, buf_len(b) - at)
            }
            if e > 0 {
                mut at = at + e
            } else {
                if s == 0 {
                    mut r = net_again(e) - 1
                } else {
                    mut r = e + 1
                }
            }
        }
        if s != 0 && r == 1 {
            mut r = secure_push(s, __mem_load(w))
        }
        // what is sent goes when it is most of the buffer
        if at * 2 > buf_len(b) {
            mut e = buf_drop(b, at)
            mut at = 0
        }
        __mem_store(w + 80, at)
    }
    if r < 0 {
        // whoever reads from the connection sees its end
        __mem_store(w + 40, 2)
    }
}

coro writer_run(w: i64) {
    let e: i64 = 0
    let go: i64 = 1
    while go == 1 {
        while writer_left(w) > 0 && __mem_load(w + 40) < 2 {
            if writer_push(w) == 0 {
                mut e = __io_wait(__mem_load(w), 4)
            }
            mut e = hub_next(__mem_load(w + 64))
        }
        if __mem_load(w + 40) > 0 {
            mut go = 0
        } else {
            if __chan_wait_recv(__mem_load(w + 32)) == 1 {
                mut e = __chan_recv(__mem_load(w + 32))
            }
        }
    }
    __mem_store(w + 40, 3)
    if __mem_load(w + 96) != 0 {
        if __mem_load(__mem_load(w + 96) + 24) == 4 {
            // the end of the link to a standby, after the last frame
            mut e = proc_shutdown(__mem_load(w))
        }
    }
    mut e = hub_next(__mem_load(w + 64))
    mut e = __chan_send(__mem_load(w + 72), 1)
    mut e = part_end(__mem_load(w + 64), __mem_load(w + 96))
}

fn writer_free(w: i64) (r: i64) {
    if w != 0 {
        mut r = buf_free(w + 8)
        mut r = __release(__mem_load(w + 32), 88)
        mut r = __release(__mem_load(w + 72), 88)
        mut r = __release(w, 104)
    }
    mut r = 0
}

// === Graphs ===
//
// The record of a graph (768 bytes; those from +320 on are for a graph with
// a standby, see standby.al and again.al; +280 to +312 are for groups):
//   +0   its run (the table g_runs)
//   +8   the next graph
//   +16  the connection of the client
//   +24  how many coroutines work for it
//   +32  how many parts, +40 the parts
//   +48  how many edges, +56 the edges
//   +64  the cells: what part i does on edge e
//   +72  0 the parts start, 1 it runs, 2 it is over
//   +80  why it failed, a text, 0: it did not; +88 the hosts of the part
//        that failed, 0: none
//   +96  a buffer: the description of the graph, as the program gave it
//   +120 how many parts have ended
//   +128 the arguments (a block of run_args)
//   +136 the seconds that it may take
//   +144 the writer to the client
//   +152 1 when this is only a part, for another daemon: every frame goes
//        there
//   +160 the id of the program (64 bytes)
//   +224 the process of the timer, +232 its socket pair, +240 the
//        coroutine of the timer runs
//   +248 a channel that wakes the coroutine of the client
//   +264 1 while somebody looks whether the client is still there
//   +272 1 when its time was over
//   +280 a list of what nodes on groups do, 24 bytes each: the group, an
//        edge that the node writes (-1: the entry is for the one it
//        reads alone), the edge that it reads; +288 how many
//   +296 a channel that wakes hub_groups
//   +304 1 while hub_edge works, +312 how many edges it has to look at
//        again
//   +608 a channel that wakes who waits in hub_behind
//
// A part (512 bytes; those from +320 on are for a graph with a standby):
//   +0   the graph
//   +8   its number
//   +16  its hosts, a text: "left+right"
//   +24  1 a process here, 2 another daemon, 3 a page
//   +32  the process, 0 when there is none
//   +40  the writer of its link, or 0
//   +48  how many of its streams are open (a process)
//   +56  how it ended (a process; see proc_start)
//   +64  bits: 1 it has sent its description, 2 it is ready, 4 its nodes
//        have finished, 8 it has ended, 16 a page has joined, 32 it is
//        lost, 64 for good
//   +72  a page: its key, 32 digits and a zero byte
//   +112 a daemon: its address, +128 its port
//   +136 its token, +144 the length, +152 its address as a text
//   +160 a buffer for what comes from the link
//   +184 the sockets of the pairs: the link, the output, the error output
//        and the end (16 bytes, two pairs of lib/proc.al each 8)
//   +216 the socket of another daemon, +224 the encrypted connection on it
//        (lib/secure.al), +232 its link
//   +240 a page: its link
//   +248 the group that it belongs to (the number of the first part of the
//        group, from 1), or 0
//   +256 its name for the client: "workers[1]", or its hosts
//   +264 how many coroutines work for it
//   +272 when to try again, +280 how often it was lost in a row, +288
//        since when it is ready (__clock_ns)
//   +296 why it was lost, a text, or 0
//   +304 the first part of a group: since when no host of it is ready; a
//        part that starts again (again.al): since when it is not
//
// An edge (128 bytes):
//   +0   its name, +8 1 for messages, +16 its size
//   +24  the queue: a buffer, +48 how much of it has gone, +56 how many
//        values are in it.  A value is 8 bytes, the number of the part it
//        came from << 32 | the length of a message, and then 8 bytes, or
//        the bytes of the message and zeros up to a multiple of 8
//   +64  1 when it goes over the hub
//   +72  the part that got the last value
//   +80  how many values went over it, +88 how many bytes
//   +96  1 when the writers know that nobody reads
//   +104 1 when it has ended: the readers know that no more comes
//   +112 1 when nodes on a group write it, 2 when their work waits until
//        there is room in the queue
//   +120 1 when hub_edge has to look at it again
//
// A cell (176 bytes; those from +80 on are for a graph with a standby):
//   +0   1 the part writes the edge: 1 it may, 2 it has finished, 3 it
//        would, but this host of a group is not there
//   +8   the part reads the edge: 1 it does, 2 its nodes have finished and
//        values may come back, 3 nothing comes back any more, 4 it knows
//        that no more values come, 5 it would, but is not there
//   +16  how many values it can take
//   +24  how many values it may send
//   +32  how many of its values left the queue, and it does not know yet
//   +40  how many values it may have that its nodes have not taken
//   +48  how many of its nodes read the edge
//   a part of a group:
//   +56  the values that it works on: a list of messages (lib/msg.al)
//        with the words next, number, how often the host that had it was
//        lost << 40 | length, and the value as in the queue; +64 the last
//   +72  the number of the next one

fn hub_cell(g: i64, e: i64, i: i64) (r: i64) {
    mut r = __mem_load(g + 64) + (e * 32 + i) * 176
}

fn hub_part(g: i64, i: i64) (r: i64) {
    mut r = __mem_load(g + 40) + i * 512
}

fn hub_wake(g: i64) (r: i64) {
    mut r = __chan_send(__mem_load(g + 248), 1)
}

// A coroutine of the graph g has ended.
fn hub_less(g: i64) (r: i64) {
    __mem_store(g + 24, __mem_load(g + 24) - 1)
    mut r = hub_wake(g)
}

// Start the coroutine c for the graph g.
fn hub_spawn(g: i64, c: i64) (r: i64) {
    __mem_store(g + 24, __mem_load(g + 24) + 1)
    mut r = spawn(g_q, c)
}

// Start the coroutine c for the part p of the graph g, or for the client
// (p is 0); it calls part_end at its end.
fn part_spawn(g: i64, p: i64, c: i64) (r: i64) {
    if p != 0 {
        __mem_store(p + 264, __mem_load(p + 264) + 1)
        if __mem_load(p + 24) > 3 {
            // not for the graph itself (standby.al)
            __mem_store(g + 616, __mem_load(g + 616) + 1)
        }
    }
    mut r = hub_spawn(g, c)
}
fn part_end(g: i64, p: i64) (r: i64) {
    if p != 0 {
        __mem_store(p + 264, __mem_load(p + 264) - 1)
        if __mem_load(p + 24) > 3 {
            __mem_store(g + 616, __mem_load(g + 616) - 1)
        }
        if __mem_load(p + 24) == 5 {
            mut r = __chan_send(__mem_load(p + 272), 1)
        }
        mut r = hub_look(g)
    }
    mut r = hub_less(g)
}

// Wake hub_groups.
fn hub_look(g: i64) (r: i64) {
    mut r = 0
    if __mem_load(g + 296) != 0 {
        mut r = __chan_send(__mem_load(g + 296), 1)
    }
}

// === Lines for the client ===

fn hub_line(g: i64, b: *Buf) (r: i64) {
    let c: i64 = __mem_load(g + 16)
    mut r = buf_byte(b, 10)
    if __mem_load(g + 320) == 1 {
        mut r = lines_add(g, b)
    } else {
        mut r = http_chunk(c, buf_view(b))
        mut r = writer_wake(__mem_load(g + 144))
    }
}

// The buffer in which a line is made.  A graph with a standby has a
// connection without a socket for that.
fn hub_scratch(g: i64) (r: *Buf) {
    mut r = http_scratch(__mem_load(g + 16))
}

// {"host":NAME, and the rest of the line follows
fn hub_host(g: i64, p: i64) (r: *Buf) {
    mut r = hub_scratch(g)
    let e: i64 = buf_clear(r)
    mut e = buf_str(r, "{\"host\":")
    mut e = json_put_cstr(r, __mem_load(p + 256))
}

// Output of the part p: which is 79 or 88.
fn hub_text(g: i64, p: i64, which: i64, s: [u8]) (r: i64) {
    let b = hub_host(g, p)
    let whole: i64 = utf8_whole(s)
    let name: string = "out"
    if which == 88 {
        mut name = "err"
    }
    mut r = buf_str(b, ",\"")
    mut r = buf_str(b, name)
    if whole == s.len {
        mut r = buf_str(b, "\":")
        mut r = json_put_str(b, s)
    } else {
        mut r = buf_str(b, "64\":\"")
        mut r = ws_base64(b, s)
        mut r = buf_byte(b, 34)
    }
    mut r = buf_byte(b, '}')
    mut r = hub_line(g, b)
}

// {"host":NAME,"KEY":VALUE}
fn hub_event(g: i64, p: i64, key: string, v: i64) (r: i64) {
    if __mem_load(g + 152) == 0 {
        let b = hub_host(g, p)
        mut r = put_num(b, 0, key, v)
        mut r = buf_byte(b, '}')
        mut r = hub_line(g, b)
    }
    mut r = 0
}

// === The end of a graph ===

// Everything that still works for the part q is stopped.  text is for a
// page: why; good is 1 when all went well, 2 when the graph goes on
// without this host of a group.
fn part_stop(q: i64, good: i64, host: i64, text: string) (r: i64) {
    mut r = 0
    if __mem_load(q + 32) > 0 {
        mut r = proc_stop(__mem_load(q + 32))
    }
    if __mem_load(q + 40) != 0 {
        mut r = writer_end(__mem_load(q + 40), 2)
        if __mem_load(q + 24) == 3 && __mem_load(__mem_load(q + 40) + 48) != 0 {
            mut r = page_bye(__mem_load(__mem_load(q + 40) + 48), __mem_load(q + 240), good, host, text)
        }
    }
    if __mem_load(q + 24) == 2 && __mem_load(q + 216) > 0 {
        // this also ends a connection that is not there yet
        mut r = proc_shutdown(__mem_load(q + 216))
    }
}

// The graph is over: why is a text, 0 when all went well, and p the part
// that failed, or 0.  Everything that still works for it is stopped.
fn hub_over(g: i64, why: string, p: i64) (r: i64) {
    let host: i64 = 0
    if p != 0 {
        mut host = __mem_load(p + 256)
    }
    mut r = hub_over_at(g, why, host)
}
fn hub_over_at(g: i64, why: string, host: i64) (r: i64) {
    let i: i64 = 0
    let top: i64 = over_begin(g, why, host)
    mut r = 0
    if __mem_load(g + 72) < 2 {
        let good: i64 = i64(why == 0)
        __mem_store(g + 72, 2)
        if why != 0 {
            // copies: the texts may belong to a buffer
            __mem_store(g + 80, cat(why, 0, 0))
            if host != 0 {
                __mem_store(g + 88, cat(host, 0, 0))
            }
        }
        if __mem_load(g + 600) == 1 {
            // only here: pages go to the other daemon
            mut good = 2
        }
        while i < __mem_load(g + 32) {
            mut r = part_stop(hub_part(g, i), good, __mem_load(g + 88), __mem_load(g + 80))
            mut i = i + 1
        }
        mut r = hub_look(g)
        if __mem_load(g + 224) > 0 {
            mut r = proc_stop(__mem_load(g + 224))
        }
        mut r = hub_wake(g)
        mut r = hub_next(g)
    }
    mut r = event_end(g, top)
}

// The end as an event for the standby.
fn over_begin(g: i64, why: string, host: i64) (r: i64) {
    let b: i64 = __alloca(32)
    let e: i64 = 0
    mut r = 0
    if __mem_load(g + 320) == 1 {
        mut e = buf_init(b, 256)
        if why != 0 { mut e = buf_str(b, why) }
        mut e = buf_byte(b, 0)
        if host != 0 { mut e = buf_str(b, host) }
        mut e = buf_byte(b, 0)
        mut r = event_begin(g, 79, 0, __mem_load(g + 272), buf_view(b))
        mut e = buf_free(b)
    }
}

// The part p is not there any more, for the reason "A B C": a lost host
// of a group, or the end of the graph.  With forever 1 nobody needs to try
// it again.
fn hub_fail(p: i64, forever: i64, a: string, b: string, c: string) (r: i64) {
    let s: i64 = cat(a, b, c)
    mut r = part_lost(p, s, forever)
    mut r = cat_free(s)
}

// The part p has done its work: after the last one the graph is over.
fn part_over(p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    mut r = 0
    if (__mem_load(p + 64) & 8) == 0 {
        __mem_store(p + 64, __mem_load(p + 64) | 8)
        __mem_store(g + 120, __mem_load(g + 120) + 1)
        if __mem_load(g + 120) == __mem_load(g + 32) {
            mut r = hub_over(g, 0, 0)
        }
    }
}

fn part_lost(p: i64, why: string, forever: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let bits: i64 = __mem_load(p + 64)
    let keeps: i64 = __mem_load(p + 320)
    let e: i64 = 0
    let top: i64 = 0
    let moved: i64 = 0
    let often: i64 = 0
    mut r = 0
    if __mem_load(p + 24) == 4 {
        mut r = stand_lost(p, why)
    } else {
    mut top = event_begin(g, 76, p, forever, view([u8], why, buf_cstr_len(why) + 1))
    if __mem_load(g + 72) < 2 && (bits & 40) == 0 {
        if __mem_load(p + 248) == 0 {
            if keeps == 1 && __mem_load(g + 72) + __mem_load(g + 728) > 0 && forever == 0 {
                mut r = part_gone(p, why)
            } else {
                if keeps == 2 {
                    let s: i64 = cat(why, "; ", again_long())
                    mut r = hub_over(g, s, p)
                    mut r = cat_free(s)
                } else {
                    mut r = hub_over(g, why, p)
                }
            }
        } else {
        if (bits & 4) != 0 {
            // its work was done
            mut r = part_stop(p, 1, 0, 0)
            mut r = part_over(p)
        } else {
            __mem_store(p + 64, bits | 32 | (forever * 64))
            while e < __mem_load(g + 48) {
                let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
                if __mem_load(cell) > 0 {
                    __mem_store(cell, 3)
                }
                if __mem_load(cell + 8) > 0 {
                    mut r = hub_back(g, e, __mem_load(p + 8), 1)
                    mut moved = moved + (r & 4294967295)
                    if (r >> 32) > often {
                        mut often = r >> 32
                    }
                    __mem_store(cell + 8, 5)
                }
                __mem_store(cell + 16, 0)
                __mem_store(cell + 24, 0)
                __mem_store(cell + 32, 0)
                __mem_store(cell + 40, 0)
                __mem_store(cell + 48, 0)
                __mem_store(cell + 72, 0)
                mut e = e + 1
            }
            mut r = part_miss(p, why, moved)
            if often >= 5 {
                mut r = hub_over(g, "one value was on 5 hosts that were lost: the work on it may be the reason", p)
            }
            mut r = hub_edges_of(g, p)
            mut r = hub_spare(g)
            mut r = hub_look(g)
        }
        }
    }
    mut r = event_end(g, top)
    }
}

// The lost part p will be tried again: say so, stop what is left of it, and
// note when.  moved is how many of its values are for others now, or -1.
fn part_miss(p: i64, why: string, moved: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    if __mem_load(p + 296) != 0 {
        mut r = cat_free(__mem_load(p + 296))
    }
    __mem_store(p + 296, cat(why, 0, 0))
    if __mem_load(g + 432) == 0 {
        mut r = say("graph ")
        mut r = say_num(__mem_load(__mem_load(g)))
        mut r = say(": ")
        mut r = say(__mem_load(p + 256))
        mut r = say(" is lost: ")
        mut r = say(why)
        mut r = say("\n")
    }
    let b = hub_host(g, p)
    mut r = buf_str(b, ",\"lost\":")
    mut r = json_put_cstr(b, why)
    if moved >= 0 {
        mut r = put_num(b, 0, "moved", moved)
    }
    mut r = buf_byte(b, '}')
    mut r = hub_line(g, b)
    mut r = part_stop(p, 2, 0, why)
    // 1, 2, 4, ... 30 seconds, but several times in the time that it has
    // (--wait); from 1 again when it was there for a while
    let now: i64 = __clock_ns()
    if __mem_load(p + 288) != 0 && now - __mem_load(p + 288) > 30000000000 {
        __mem_store(p + 280, 0)
    }
    let wait: i64 = 1 << __mem_load(p + 280)
    if wait >= 30 {
        mut wait = 30
    } else {
        __mem_store(p + 280, __mem_load(p + 280) + 1)
    }
    if wait * 4 > g_group_wait {
        mut wait = g_group_wait / 4 + 1
    }
    __mem_store(p + 288, 0)
    __mem_store(p + 272, now + wait * 1000000000)
    mut r = 0
}

// The part p is not there any more but can start again: a host of a group,
// or one with a record (again.al).
fn part_gone(p: i64, why: string) (r: i64) {
    let g: i64 = __mem_load(p)
    if __mem_load(p + 320) == 1 {
        __mem_store(p + 64, __mem_load(p + 64) | 32)
        if __mem_load(p + 440) == 1 {
            // its nodes ran: did they get further than the last time?
            __mem_store(p + 488, __mem_load(p + 488) + 1)
            if again_new(g, p) == 1 {
                __mem_store(p + 280, 0)
                __mem_store(p + 488, 0)
            }
        }
        mut r = part_miss(p, why, 0 - 1)
        mut r = again_lost(g, p)
        if __mem_load(p + 488) >= 5 {
            mut r = hub_over(g, why, p)
        }
        mut r = hub_look(g)
    } else {
        mut r = part_lost(p, why, 0)
    }
}

// The lost part p starts from its beginning.
fn part_reset(p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let top: i64 = event_begin(g, 66, p, 0, view([u8], "", 0))
    __mem_store(p + 64, 0)
    mut r = event_end(g, top)
}

// The part p has ended with the status k; text is what a page says.
fn hub_ended(g: i64, p: i64, k: i64, text: [u8]) (r: i64) {
    let bits: i64 = __mem_load(p + 64)
    let b: i64 = __alloca(32)
    let n: i64 = 0
    let again: i64 = __mem_load(p + 248)    // it may be lost
    mut r = 0
    if __mem_load(p + 320) == 1 {
        mut again = __mem_load(g + 72) + __mem_load(g + 728)
        if again > 0 && (k == 257 || k == 258 || k == 265 || k == 271) {
            // its output comes again
        } else {
            let good: i64 = 0
            if k == 0 && (bits & 4) != 0 {
                mut good = 1
            }
            mut r = again_tail(g, p, 79, good)
            mut r = again_tail(g, p, 88, good)
        }
    }
    if (bits & 8) == 0 && __mem_load(g + 72) < 2 {
        if k == 0 && (bits & 4) != 0 {
            mut r = hub_event(g, p, "status", 0)
            mut r = writer_end(__mem_load(p + 40), 2)
            mut r = part_over(p)
        } else {
        // SIGHUP, SIGINT, SIGKILL and SIGTERM come from outside: the
        // machine goes down, or has too little memory
        if again != 0 && (k == 257 || k == 258 || k == 265 || k == 271) {
            mut r = buf_init(b, 32)
            mut r = buf_str(b, "ended by signal ")
            mut r = buf_num(b, k - 256)
            mut r = buf_byte(b, 0)
            mut r = part_lost(p, buf_ptr(b), 0)
            mut r = buf_free(b)
        } else {
        if __mem_load(p + 248) != 0 && k == 127 && (bits & 1) == 0 && text.len == 0 {
            mut r = part_lost(p, "the program cannot start", 1)
        } else {
            mut r = buf_init(b, 256)
            if k < 256 {
                mut r = hub_event(g, p, "status", k)
                if text.len > 0 {
                    mut n = text.len
                    if n > 2000 {
                        mut n = 2000
                    }
                    mut r = buf_add(b, text[..n])
                } else {
                    if k == 127 && (bits & 1) == 0 {
                        mut r = buf_str(b, "the program cannot start")
                    } else {
                        mut r = buf_str(b, "ended with status ")
                        mut r = buf_num(b, k)
                        mut r = buf_str(b, " before the graph was done")
                    }
                }
            } else {
                mut r = hub_event(g, p, "signal", k - 256)
                if k == 256 + 14 {
                    __mem_store(g + 272, 1)
                    mut r = buf_str(b, "the time is over")
                } else {
                    mut r = buf_str(b, "ended by signal ")
                    mut r = buf_num(b, k - 256)
                }
            }
            mut r = buf_byte(b, 0)
            mut r = hub_over(g, buf_ptr(b), p)
            mut r = buf_free(b)
        }
        }
        }
    }
    mut r = 0
}

// === Edges ===

// The header of a frame, at the end of the buffer b.
fn hub_head(b: i64, kind: i64, e: i64, count: i64, len: i64) (r: i64) {
    let h: i64 = __alloca(16)
    __mem_store(h, len | (kind << 32) | (e << 48))
    __mem_store(h + 8, count)
    mut r = buf_bytes(b, h, 16)
}

// The buffer for frames to the part p: that of its writer, or the one of a
// page that can go on where it was (standby.al).  When there is no
// writer, as for a graph that only follows another daemon, they go nowhere.
let g_sink: i64 = 0
fn part_out(p: i64) (r: i64) {
    let w: i64 = __mem_load(p + 40)
    if __mem_load(p + 320) == 3 {
        mut r = p + 328
    } else {
        mut r = w + 8
        if w == 0 {
            if g_sink == 0 {
                mut g_sink = __malloc(24)
                mut r = buf_init(g_sink, 4096)
            }
            mut r = buf_clear(g_sink)
            mut r = g_sink
        }
    }
}

// Something new is in it.  (For such a page event_end looks after that.)
fn part_wake(p: i64) (r: i64) {
    mut r = 0
    if __mem_load(p + 320) != 3 && __mem_load(p + 40) != 0 {
        mut r = writer_wake(__mem_load(p + 40))
    }
}

// A frame without a payload for part i.
fn hub_send(g: i64, i: i64, kind: i64, e: i64, count: i64) (r: i64) {
    let p: i64 = hub_part(g, i)
    if __mem_load(p + 320) == 1 {
        mut r = again_send(g, p, kind, e, count)
    } else {
        mut r = hub_head(part_out(p), kind, e, count, 0)
        mut r = part_wake(p)
    }
}

// Take the first value out of the queue of the edge x into the buffer b:
// it left the queue for good, so its writer may send one more.
fn hub_pop(g: i64, e: i64, b: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let q: i64 = x + 24
    let at: i64 = __mem_load(x + 48)
    let h: i64 = __mem_load(buf_ptr(q) + at)
    let len: i64 = 8
    let from: i64 = (h >> 32) & 255
    if __mem_load(x + 8) == 1 {
        mut len = ((h & 4294967295) + 7) / 8 * 8
        let n: i64 = __alloca(16)
        __mem_store(n, h & 4294967295)
        if b != 0 {
            mut r = buf_bytes(b, n, 8)
        }
    }
    if b != 0 {
        mut r = buf_bytes(b, buf_ptr(q) + at + 8, len)
        __mem_store(x + 80, __mem_load(x + 80) + 1)
        __mem_store(x + 88, __mem_load(x + 88) + len)
    }
    mut at = at + 8 + len
    __mem_store(x + 56, __mem_load(x + 56) - 1)
    if at * 2 > buf_len(q) {
        mut r = buf_drop(q, at)
        mut at = 0
    }
    __mem_store(x + 48, at)
    // 255: it came from a group, or back from a reader, and its writer had this already
    if from < 32 {
        let cell: i64 = hub_cell(g, e, from)
        __mem_store(cell + 32, __mem_load(cell + 32) + 1)
    }
    mut r = 0
}

// Values for part i: n of them, or what makes a frame of about 256 KiB.
fn hub_pass(g: i64, e: i64, i: i64, n: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let cell: i64 = hub_cell(g, e, i)
    let p: i64 = hub_part(g, i)
    let group: i64 = __mem_load(p + 248)
    let again: i64 = 0
    let b: i64 = 0
    let k: i64 = 0
    if __mem_load(p + 320) == 1 {
        // into its record, and from there to the part
        mut again = 1
        mut b = cell + 112
        mut r = again_buf(b)
    } else {
        mut b = part_out(p)
    }
    let from: i64 = buf_len(b)
    if again == 0 {
        mut r = hub_head(b, 68, e, 0, 0)
    }
    while k < n && buf_len(b) - from < 262144 {
        if group != 0 {
            mut r = hub_keep(x, cell)
        }
        mut r = hub_pop(g, e, b)
        mut k = k + 1
    }
    __mem_store(cell + 16, __mem_load(cell + 16) - k)
    __mem_store(x + 72, i)
    if again == 0 {
        let h: i64 = buf_ptr(b) + from
        __mem_store(h, (buf_len(b) - from - 16) | (68 << 32) | (e << 48))
        __mem_store(h + 8, k)
        mut r = part_wake(p)
    } else {
        __mem_store(cell + 136, __mem_load(cell + 136) + k)
        mut r = again_more(g, p, buf_len(b) - from)
        mut r = again_feed(g, p, e)
    }
    mut r = k
}

// Keep a copy of the first value in the queue of the edge x, which goes
// to a part of a group, the one of the cell.
fn hub_keep(x: i64, cell: i64) (r: i64) {
    let a: i64 = buf_ptr(x + 24) + __mem_load(x + 48)
    let h: i64 = __mem_load(a)
    let len: i64 = 8
    if __mem_load(x + 8) == 1 {
        mut len = ((h & 4294967295) + 7) / 8 * 8
    }
    let m: msg = msg_new(24 + len)
    __mem_store(m + 16, 0)
    __mem_store(m + 24, __mem_load(cell + 72))
    __mem_store(m + 32, h)
    mut r = msg_move(m + 40, a + 8, len)
    __mem_store(cell + 72, __mem_load(cell + 72) + 1)
    if __mem_load(cell + 56) == 0 {
        __mem_store(cell + 56, m)
    } else {
        __mem_store(__mem_load(cell + 64) + 16, m)
    }
    __mem_store(cell + 64, m)
}

// The values on which the part i works go back to the front of the queue
// of the edge e, and lost (1 or 0) is added to the number of hosts that
// were lost with them: how many values | the largest such number << 32.
fn hub_back(g: i64, e: i64, i: i64, lost: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let cell: i64 = hub_cell(g, e, i)
    let m: i64 = __mem_load(cell + 56)
    let b: i64 = __alloca(32)
    let k: i64 = 0
    let most: i64 = 0
    mut r = 0
    if m != 0 {
        mut r = buf_init(b, 4096)
        while m != 0 {
            let h: i64 = __mem_load(m + 32)
            let n: i64 = (h >> 40) + lost
            let next: i64 = __mem_load(m + 16)
            if n > most {
                mut most = n
            }
            __mem_store(m + 32, (h & 4294967295) | (255 << 32) | (n << 40))
            mut r = buf_bytes(b, m + 32, msg_len(m) - 16)
            __mem_store(x + 88, __mem_load(x + 88) - (msg_len(m) - 24))
            mut r = msg_free(m)
            mut k = k + 1
            mut m = next
        }
        let q: [u8] = buf_view(x + 24)
        mut r = buf_add(b, q[__mem_load(x + 48)..])
        mut r = buf_free(x + 24)
        mut r = buf_copy(x + 24, b, 24)
        __mem_store(x + 48, 0)
        __mem_store(x + 56, __mem_load(x + 56) + k)
        __mem_store(x + 80, __mem_load(x + 80) - k)
        __mem_store(cell + 56, 0)
        __mem_store(cell + 64, 0)
        mut r = k | (most << 32)
    }
}

// The part p of a group has done the value of the edge e that s names,
// and s has the count results too.  1, or 0 when this is not right.
fn hub_commit(g: i64, p: i64, e: i64, s: [u8], count: i64) (r: i64) {
    let i: i64 = __mem_load(p + 8)
    let cell: i64 = hub_cell(g, e, i)
    let at: i64 = 8
    let k: i64 = 0
    let last: i64 = 0 - 1
    let v: i64 = 0
    mut r = 0
    if s.len >= 8 {
        // the value is among the first ones that it has
        let before: i64 = 0
        let m: i64 = __mem_load(cell + 56)
        let go: i64 = 1
        while go == 1 {
            mut go = 0
            if m != 0 {
                if __mem_load(m + 24) != __mem_load(s.ptr) {
                    mut before = m
                    mut m = __mem_load(m + 16)
                    mut go = 1
                }
            }
        }
        if m != 0 {
            if before == 0 {
                __mem_store(cell + 56, __mem_load(m + 16))
            } else {
                __mem_store(before + 16, __mem_load(m + 16))
            }
            if __mem_load(cell + 64) == m {
                __mem_store(cell + 64, before)
            }
            mut v = msg_free(m)
            __mem_store(cell + 16, __mem_load(cell + 16) + 1)
            mut r = 1
        }
    }
    while k < count && r == 1 {
        let n: i64 = 8
        let to: i64 = 0 - 1
        if at + 16 <= s.len {
            mut to = __mem_load(s.ptr + at)
            mut at = at + 8
        }
        mut r = 0
        if to >= 0 && to < __mem_load(g + 48) {
            let x: i64 = __mem_load(g + 56) + to * 128
            if __mem_load(hub_cell(g, to, i)) == 1 {
                if __mem_load(x + 8) == 1 {
                    mut n = 8 + ((__mem_load(s.ptr + at) & 4294967295) + 7) / 8 * 8
                }
                if at + n <= s.len {
                    mut r = 1
                    if to != last && last >= 0 {
                        mut v = hub_edge(g, last)
                    }
                    mut last = to
                    if __mem_load(x + 96) == 0 {
                        mut r = hub_values(g, to, 255, s[at..at + n], 1)
                    }
                    mut at = at + n
                }
            }
        }
        mut k = k + 1
    }
    if at != s.len {
        mut r = 0
    }
    if last >= 0 {
        mut v = hub_edge(g, last)
    }
}

// 1 while the group has work to do, or may get some: an edge that its
// nodes read (for e: only those that write the edge e) has not ended.
fn hub_needs(g: i64, group: i64, e: i64) (r: i64) {
    let d: i64 = __mem_load(g + 280)
    let i: i64 = 0
    mut r = 0
    while i < __mem_load(g + 288) {
        if __mem_load(d) == group && (__mem_load(d + 8) == e || e < 0) {
            let x: i64 = __mem_load(g + 56) + __mem_load(d + 16) * 128
            if __mem_load(x + 104) + __mem_load(x + 96) == 0 {
                mut r = 1
            }
        }
        mut d = d + 24
        mut i = i + 1
    }
}

// 1 when there is room for the results of the edge e that nodes of the
// group read.
fn hub_room(g: i64, group: i64, e: i64) (r: i64) {
    let d: i64 = __mem_load(g + 280)
    let i: i64 = 0
    mut r = 1
    while i < __mem_load(g + 288) {
        if __mem_load(d) == group && __mem_load(d + 16) == e && __mem_load(d + 8) >= 0 {
            let x: i64 = __mem_load(g + 56) + __mem_load(d + 8) * 128
            if __mem_load(x + 56) >= __mem_load(x + 16) && __mem_load(x + 96) == 0 {
                __mem_store(x + 112, 2)
                mut r = 0
            }
        }
        mut d = d + 24
        mut i = i + 1
    }
}

// hub_edge is to look at the edge e again.
fn hub_again(g: i64, e: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    mut r = 0
    if __mem_load(x + 120) == 0 {
        __mem_store(x + 120, 1)
        __mem_store(g + 312, __mem_load(g + 312) + 1)
    }
}

// The same for the edges that nodes on groups read when they write the
// edge e (way 8), or that they write when they read it (way 16).
fn hub_again_for(g: i64, e: i64, way: i64) (r: i64) {
    let d: i64 = __mem_load(g + 280)
    let i: i64 = 0
    mut r = 0
    while i < __mem_load(g + 288) {
        if __mem_load(d + way) == e && __mem_load(d + 24 - way) >= 0 {
            mut r = hub_again(g, __mem_load(d + 24 - way))
        }
        mut d = d + 24
        mut i = i + 1
    }
}

// Something is new about the edge e: pass on what can go, and tell its
// ends.
fn hub_edge(g: i64, e: i64) (r: i64) {
    let i: i64 = 0
    if __mem_load(g + 304) == 1 {
        mut r = hub_again(g, e)
    } else {
        __mem_store(g + 304, 1)
        mut r = hub_edge_now(g, e)
        while __mem_load(g + 312) > 0 {
            mut i = 0
            while i < __mem_load(g + 48) {
                let x: i64 = __mem_load(g + 56) + i * 128
                if __mem_load(x + 120) == 1 {
                    __mem_store(x + 120, 0)
                    __mem_store(g + 312, __mem_load(g + 312) - 1)
                    mut r = hub_edge_now(g, i)
                }
                mut i = i + 1
            }
        }
        __mem_store(g + 304, 0)
    }
}

// All edges of the part p.
fn hub_edges_of(g: i64, p: i64) (r: i64) {
    let e: i64 = 0
    mut r = 0
    while e < __mem_load(g + 48) && __mem_load(g + 72) == 1 {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        if __mem_load(cell) + __mem_load(cell + 8) > 0 {
            mut r = hub_edge(g, e)
        }
        mut e = e + 1
    }
}

// The hosts of groups that are not there and have nothing to do any more
// have ended.
fn hub_spare(g: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < __mem_load(g + 32) && __mem_load(g + 72) == 1 {
        let p: i64 = hub_part(g, i)
        let bits: i64 = __mem_load(p + 64)
        if __mem_load(p + 248) != 0 && (bits & 8) == 0 && ((bits & 2) == 0 || (bits & 32) != 0) {
            if hub_needs(g, __mem_load(p + 248), 0 - 1) == 0 {
                mut r = part_stop(p, 1, 0, 0)
                mut r = part_over(p)
            }
        }
        mut i = i + 1
    }
}

fn hub_edge_now(g: i64, e: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let parts: i64 = __mem_load(g + 32)
    let i: i64 = 0
    let go: i64 = 1
    let writing: i64 = 0    // parts that still write
    let reading: i64 = 0    // parts that read
    let leaving: i64 = 0    // parts from which values may come back
    let holding: i64 = 0    // parts with values that no node has taken yet
    let working: i64 = 0    // parts of groups with values that are not done
    let away: i64 = 0       // hosts of groups that would read, but are lost
    let cell: i64 = 0
    let group: i64 = 0
    mut r = 0
    while go == 1 {
        // the readers that can take something, and the next one of them
        // behind the one that got the last value
        let ready: i64 = 0
        let next: i64 = 0 - 1
        mut i = 1
        while i <= parts {
            let k: i64 = (__mem_load(x + 72) + i) % parts
            mut cell = hub_cell(g, e, k)
            if __mem_load(cell + 8) == 1 && __mem_load(cell + 16) > 0 {
                mut group = __mem_load(hub_part(g, k) + 248)
                if group != 0 {
                    mut group = 1 - hub_room(g, group, e)
                }
                if group == 0 {
                    mut ready = ready + 1
                    if next < 0 {
                        mut next = k
                    }
                }
            }
            mut i = i + 1
        }
        if ready == 0 || __mem_load(x + 56) == 0 {
            mut go = 0
        } else {
            // all of it, or half of its share when others wait, too
            let n: i64 = __mem_load(x + 56)
            if ready > 1 {
                mut n = (n + ready * 2 - 1) / (ready * 2)
            }
            if n > __mem_load(hub_cell(g, e, next) + 16) {
                mut n = __mem_load(hub_cell(g, e, next) + 16)
            }
            mut r = hub_pass(g, e, next, n)
        }
    }
    mut i = 0
    while i < parts {
        mut cell = hub_cell(g, e, i)
        if __mem_load(cell) == 1 { mut writing = writing + 1 }
        if __mem_load(cell) == 3 {
            mut writing = writing + hub_needs(g, __mem_load(hub_part(g, i) + 248), e)
        }
        if __mem_load(cell + 8) == 1 {
            mut reading = reading + 1
            if __mem_load(cell + 16) < __mem_load(cell + 40) { mut holding = holding + 1 }
        }
        if __mem_load(cell + 56) != 0 { mut working = working + 1 }
        if __mem_load(cell + 8) == 2 { mut leaving = leaving + 1 }
        if __mem_load(cell + 8) == 5 {
            // it counts while no other host of its group has finished
            // early
            mut group = __mem_load(hub_part(g, i) + 248)
            let k: i64 = 0
            let early: i64 = 0
            while k < parts {
                if __mem_load(hub_part(g, k) + 248) == group && __mem_load(hub_cell(g, e, k) + 8) == 3 {
                    mut early = 1
                }
                mut k = k + 1
            }
            if early == 0 {
                mut away = away + 1
            }
        }
        mut i = i + 1
    }
    let readers: i64 = reading + away
    // nobody reads it any more: the writers learn it, the values go
    if readers == 0 && __mem_load(x + 96) == 0 {
        __mem_store(x + 96, 1)
        mut r = hub_again_for(g, e, 8)
        mut r = hub_again_for(g, e, 16)
        mut reading = 0
        mut i = 0
        while i < parts {
            if __mem_load(hub_cell(g, e, i)) == 1 {
                mut r = hub_send(g, i, 75, e, 0)
            }
            mut i = i + 1
        }
    }
    if readers == 0 {
        while __mem_load(x + 56) > 0 {
            mut r = hub_pop(g, e, 0)
        }
    }
    // the end: with several readers only when all values are taken, as one
    // may still finish early and leave its values to the others
    if writing == 0 && leaving == 0 && working == 0 && __mem_load(x + 56) == 0 && (readers == 1 || holding == 0) {
        if __mem_load(x + 104) == 0 {
            __mem_store(x + 104, 1)
            mut r = hub_again_for(g, e, 16)
        }
        mut i = 0
        while i < parts {
            mut cell = hub_cell(g, e, i)
            if __mem_load(cell + 8) == 1 {
                __mem_store(cell + 8, 4)
                mut r = hub_send(g, i, 69, e, 0)
            }
            mut i = i + 1
        }
    }
    // how many more the writers may send
    mut i = 0
    while i < parts {
        mut cell = hub_cell(g, e, i)
        let owed: i64 = __mem_load(cell + 32)
        if owed > 0 {
            __mem_store(cell + 32, 0)
            if __mem_load(cell) == 1 && readers > 0 {
                __mem_store(cell + 24, __mem_load(cell + 24) + owed)
                mut r = hub_send(g, i, 67, e, owed)
            }
        }
        mut i = i + 1
    }
    // work that waits for room here goes on
    if __mem_load(x + 112) == 2 && (__mem_load(x + 56) < __mem_load(x + 16) || readers == 0) {
        __mem_store(x + 112, 1)
        mut r = hub_again_for(g, e, 8)
    }
    if __mem_load(x + 104) + __mem_load(x + 96) > 0 {
        mut r = hub_spare(g)
    }
    mut r = 0
}

// The count values of s come from part i (255: they come back) for the
// edge e: into the queue.  1, or 0 when they are not right.
fn hub_values(g: i64, e: i64, from: i64, s: [u8], count: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let q: i64 = x + 24
    let at: i64 = 0
    let h: i64 = __alloca(16)
    let k: i64 = 0
    mut r = 1
    while k < count && r == 1 {
        let len: i64 = 8
        __mem_store(h, from << 32)
        if __mem_load(x + 8) == 1 {
            if at + 8 > s.len {
                mut r = 0
            } else {
                mut len = __mem_load(s.ptr + at) & 4294967295
                __mem_store(h, (from << 32) | len)
                mut len = (len + 7) / 8 * 8
                mut at = at + 8
            }
        }
        if at + len > s.len {
            mut r = 0
        }
        if r == 1 {
            mut r = buf_bytes(q, h, 8)
            if r == 1 {
                mut r = buf_bytes(q, s.ptr + at, len)
            }
            __mem_store(x + 56, __mem_load(x + 56) + 1)
            mut at = at + len
        }
        mut k = k + 1
    }
    if at != s.len {
        mut r = 0
    }
}

// === Frames ===

// How many values of the edge e each part may have that its nodes have
// not taken; only: for this part alone, -1: for all.
fn hub_share(g: i64, e: i64, only: i64) (r: i64) {
    let size: i64 = __mem_load(__mem_load(g + 56) + e * 128 + 16)
    let parts: i64 = __mem_load(g + 32)
    let i: i64 = 0
    let all: i64 = 0
    while i < parts {
        mut all = all + __mem_load(hub_cell(g, e, i) + 48)
        mut i = i + 1
    }
    mut i = 0
    while i < parts {
        let cell: i64 = hub_cell(g, e, i)
        let nodes: i64 = __mem_load(cell + 48)
        let n: i64 = 0
        if nodes > 0 {
            mut n = size * nodes / all
            if n <= nodes { mut n = nodes + 1 }
            if n > size { mut n = size }
            if __mem_load(hub_part(g, i) + 248) != 0 {
                // a host of a group keeps a value until it is done
                mut n = n + nodes
            }
        }
        if i == only || only < 0 {
            __mem_store(cell + 16, n)
            __mem_store(cell + 40, n)
        }
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the part p is there: ready, and neither lost nor at its end.
fn part_there(p: i64) (r: i64) {
    mut r = 0
    if (__mem_load(p + 64) & 42) == 2 {
        mut r = 1
    }
}

// 1 when all parts are ready, or, of a group, one.
fn hub_all_there(g: i64) (r: i64) {
    let i: i64 = 0
    let k: i64 = 0
    mut r = 1
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        let group: i64 = __mem_load(p + 248)
        let there: i64 = part_there(p)
        if group == i + 1 {
            mut k = 0
            while k < __mem_load(g + 32) {
                if __mem_load(hub_part(g, k) + 248) == group {
                    mut there = there + part_there(hub_part(g, k))
                }
                mut k = k + 1
            }
        }
        if there == 0 && (group == 0 || group == i + 1) {
            mut r = 0
        }
        mut i = i + 1
    }
}

// All parts are ready: the nodes may run.
fn hub_go(g: i64) (r: i64) {
    let i: i64 = 0
    let e: i64 = 0
    let edges: i64 = __mem_load(g + 48)
    let b = hub_scratch(g)
    __mem_store(g + 72, 1)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"started\":true}")
    mut r = hub_line(g, b)
    while e < edges {
        mut r = hub_share(g, e, 0 - 1)
        mut e = e + 1
    }
    while i < __mem_load(g + 32) {
        if part_there(hub_part(g, i)) == 1 {
            mut r = part_go(g, i)
        }
        mut i = i + 1
    }
}

// The nodes of part i may run.
fn part_go(g: i64, i: i64) (r: i64) {
    let edges: i64 = __mem_load(g + 48)
    let p: i64 = hub_part(g, i)
    let b: i64 = part_out(p)
    let group: i64 = __mem_load(p + 248)
    let e: i64 = 0
    mut r = hub_head(b, 83, 0, 0, edges * 8)
    while e < edges {
        mut r = buf_bytes(b, hub_cell(g, e, i) + 40, 8)
        mut e = e + 1
    }
    mut e = 0
    if __mem_load(p + 320) == 1 {
        mut r = again_go(g, p)
        mut e = edges
    }
    while e < edges {
        let x: i64 = __mem_load(g + 56) + e * 128
        let cell: i64 = hub_cell(g, e, i)
        if __mem_load(x + 64) == 1 && __mem_load(cell) == 1 && group == 0 {
            __mem_store(cell + 24, __mem_load(x + 16))
            mut r = hub_head(b, 67, e, __mem_load(x + 16), 0)
        }
        if group != 0 {
            if __mem_load(cell) == 3 {
                __mem_store(cell, 1)
                if __mem_load(x + 96) == 1 {
                    mut r = hub_head(b, 75, e, 0, 0)
                }
            }
            if __mem_load(cell + 8) == 5 {
                __mem_store(cell + 8, 1)
                if __mem_load(x + 96) + __mem_load(x + 104) > 0 {
                    __mem_store(cell + 8, 4)
                    mut r = hub_head(b, 69, e, 0, 0)
                }
            }
        }
        mut e = e + 1
    }
    mut r = part_wake(p)
}

// A host of a group is ready while the graph runs, or a part that started
// again.
fn part_join(g: i64, p: i64) (r: i64) {
    let e: i64 = 0
    if __mem_load(p + 320) == 1 {
        mut e = __mem_load(g + 48)
    }
    while e < __mem_load(g + 48) {
        mut r = hub_share(g, e, __mem_load(p + 8))
        mut e = e + 1
    }
    mut r = part_go(g, __mem_load(p + 8))
    mut r = hub_edges_of(g, p)
}

fn hub_same(a: [u8], b: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 1
    if a.len != b.len {
        mut r = 0
    }
    while i < a.len && r == 1 {
        if a[i] != b[i] {
            mut r = 0
        }
        mut i = i + 1
    }
}

// A frame about an edge from part p: 0 when it is not right.
fn hub_about_edge(g: i64, p: i64, kind: i64, e: i64, count: i64, s: [u8]) (r: i64) {
    let i: i64 = __mem_load(p + 8)
    mut r = 0
    if e < __mem_load(g + 48) && __mem_load(g + 72) == 1 {
        let x: i64 = __mem_load(g + 56) + e * 128
        let cell: i64 = hub_cell(g, e, i)
        let writes: i64 = __mem_load(cell)
        let reads: i64 = __mem_load(cell + 8)
        let group: i64 = __mem_load(p + 248)
        if group != 0 {
            if kind == 86 && reads == 1 {
                mut r = hub_commit(g, p, e, s, count)
            }
            if kind == 69 && writes == 1 {
                __mem_store(cell, 2)
                mut r = 1
            }
            if kind == 75 && reads > 0 {
                mut r = 1
                if reads == 1 {
                    // it has finished early; what it did not do is for
                    // others
                    let b: i64 = hub_back(g, e, i, 0)
                    __mem_store(cell + 8, 3)
                }
            }
            if r == 1 {
                let b: i64 = hub_edge(g, e)
            }
        }
        if __mem_load(x + 64) == 1 && __mem_load(p + 320) == 1 {
            mut r = again_about(g, p, kind, e, count, s)
            if r == 1 {
                let b: i64 = hub_edge(g, e)
            }
        }
        if __mem_load(x + 64) == 1 && group == 0 && __mem_load(p + 320) != 1 {
            if kind == 68 && writes == 1 {
                mut r = 1
                // nobody reads: the part does not know it yet
                if __mem_load(x + 96) == 0 {
                    __mem_store(cell + 24, __mem_load(cell + 24) - count)
                    if __mem_load(cell + 24) < 0 {
                        mut r = 0
                    } else {
                        mut r = hub_values(g, e, i, s, count)
                    }
                }
            }
            if kind == 69 && writes == 1 {
                __mem_store(cell, 2)
                mut r = 1
            }
            if kind == 67 && reads > 0 {
                __mem_store(cell + 16, __mem_load(cell + 16) + count)
                if __mem_load(cell + 16) <= __mem_load(cell + 40) {
                    mut r = 1
                }
            }
            if kind == 75 && reads > 0 {
                if reads == 1 {
                    // no more for this part: it sends back what it has
                    __mem_store(cell + 8, 2)
                    let b: i64 = hub_send(g, i, 69, e, 0)
                }
                mut r = 1
            }
            if kind == 66 && reads > 0 {
                // also a little before the K: the part sends from several
                // threads.  After the end of the edge nobody wants them.
                mut r = 1
                if reads <= 2 {
                    mut r = hub_values(g, e, 255, s, count)
                }
            }
            if kind == 70 && reads > 0 {
                if reads == 2 {
                    __mem_store(cell + 8, 3)
                }
                mut r = 1
            }
            if r == 1 {
                let b: i64 = hub_edge(g, e)
            }
        }
    }
}

// The part p says how many of its nodes read each edge.
fn hub_nodes(g: i64, p: i64, s: [u8]) (r: i64) {
    let e: i64 = 0
    while e * 8 < s.len {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        let n: i64 = __mem_load(s.ptr + e * 8)
        // only a page can be wrong here
        if n < 0 || n > 1048576 {
            mut n = 1
        }
        if __mem_load(p + 248) != 0 && n < 1 {
            // such a part may have at least one value
            mut n = 1
        }
        if __mem_load(cell + 8) == 0 {
            mut n = 0
        }
        __mem_store(cell + 48, n)
        mut e = e + 1
    }
    mut r = 0
}

// 1 when the part p is done with all its edges.
fn hub_done(g: i64, p: i64) (r: i64) {
    let e: i64 = 0
    mut r = 1
    while e < __mem_load(g + 48) {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        let reads: i64 = __mem_load(cell + 8)
        if __mem_load(__mem_load(g + 56) + e * 128 + 64) == 1 {
            if __mem_load(cell) == 1 || reads == 1 || reads == 2 {
                mut r = 0
            }
        }
        mut e = e + 1
    }
}

// The frame of n bytes at address f from the part p.
fn hub_frame(p: i64, f: i64, n: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let kind: i64 = (__mem_load(f) >> 32) & 255
    let top: i64 = 0
    let s: [u8] = view([u8], f + 16, n - 16)
    mut r = 0
    if __mem_load(p + 24) == 4 {
        mut r = stand_frame(p, kind, __mem_load(f + 8))
    } else {
    if __mem_load(g + 152) == 1 {
        // for the other daemon
        if __mem_load(g + 72) < 2 {
            mut r = writer_add(__mem_load(g + 144), f, n)
        }
        if kind == 81 {
            mut r = hub_over(g, 0, 0)
        }
    } else {
        mut top = event_begin(g, 70, p, 0, view([u8], f, n))
        if __mem_load(p + 320) != 3 || __mem_load(g + 72) == 2 {
            mut r = hub_step(g, p, f, n)
        } else {
            // a page that can go on where it was
            if __mem_load(p + 408) == 0 {
                mut r = page_hello(g, p, kind, s)
            } else {
                if kind == 65 {
                    if s.len == 8 {
                        mut r = page_has(p, __mem_load(s.ptr))
                    }
                } else {
                    mut r = hub_step(g, p, f, n)
                }
                mut r = page_count(p, n)
            }
        }
        mut r = event_end(g, top)
    }
    }
}

// The same for the hub: what it does.
fn hub_step(g: i64, p: i64, f: i64, n: i64) (r: i64) {
    let kind: i64 = (__mem_load(f) >> 32) & 255
    let e: i64 = (__mem_load(f) >> 48) & 65535
    let count: i64 = __mem_load(f + 8) & 4294967295
    let s: [u8] = view([u8], f + 16, n - 16)
    let bits: i64 = __mem_load(p + 64)
    let ok: i64 = 0
    mut r = 0
    if __mem_load(g + 72) < 2 && (bits & 40) == 0 {
        if kind == 79 || kind == 88 {
            if __mem_load(p + 320) == 1 {
                mut r = again_text(g, p, kind, s)
            } else {
                mut r = hub_text(g, p, kind, s)
            }
            mut ok = 1
        }
        if kind == 81 {
            mut r = hub_ended(g, p, count, s)
            mut ok = 1
        }
        if kind == 71 && bits == bits & 16 {
            mut ok = 1
            __mem_store(p + 64, bits | 1)
            if hub_same(s, buf_view(g + 96)) == 0 {
                mut r = hub_over(g, "this host has another graph than the others (do its arguments depend on the machine?)", p)
            }
        }
        if kind == 82 && (bits & 3) == 1 && s.len == __mem_load(g + 48) * 8 {
            mut ok = 1
            mut r = hub_nodes(g, p, s)
            __mem_store(p + 64, bits | 2)
            __mem_store(p + 288, __clock_ns())
            mut r = hub_event(g, p, "ready", 1)
            if __mem_load(g + 72) == 1 {
                mut r = part_join(g, p)
            } else {
                if hub_all_there(g) == 1 {
                    mut r = hub_go(g)
                }
            }
        }
        if kind == 90 && (bits & 6) == 2 && hub_done(g, p) == 1 {
            mut ok = 1
            __mem_store(p + 64, bits | 4)
            if __mem_load(p + 24) == 3 {
                // a page lives on
                mut r = hub_ended(g, p, 0, view([u8], "", 0))
            }
        }
        if ok == 0 {
            mut ok = hub_about_edge(g, p, kind, e, count, s)
        }
        if ok == 0 {
            mut r = hub_over(g, "this host sent something that does not fit the graph", p)
        }
    }
    mut r = 0
}

// Every whole frame in the buffer b, which came from the part p.
fn hub_frames(p: i64, b: i64) (r: i64) {
    let at: i64 = 0
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if at + 16 <= buf_len(b) {
            let n: i64 = (__mem_load(buf_ptr(b) + at) & 4294967295) + 16
            if n > 268435456 {
                if __mem_load(p + 24) == 4 {
                    mut r = hub_fail(p, 1, __mem_load(p + 152), " sent a frame that is too long", 0)
                } else {
                    mut r = hub_over(__mem_load(p), "a message is too long (over 256 MiB)", p)
                }
                mut at = buf_len(b)
            } else {
                if at + n <= buf_len(b) {
                    mut r = hub_frame(p, buf_ptr(b) + at, n)
                    mut at = at + n
                    mut go = 1
                }
            }
        }
    }
    if at > 0 {
        mut r = buf_drop(b, at)
    }
    mut r = 0
}

// 1 when the client has not taken most of the output, although all that
// could be sent was sent: the caller then waits until there is room, and
// calls hub_next when there is.
//
//   while hub_behind(g) == 1 {
//       mut e = __chan_recv_b(__mem_load(g + 608))
//   }
//   mut e = hub_next(g)
//
// The standby may be behind, too.
fn hub_behind(g: i64) (r: i64) {
    let w: i64 = __mem_load(g + 144)
    let left: i64 = 0
    mut r = 0
    if __mem_load(g + 72) < 2 {
        if __mem_load(g + 320) == 1 {
            let a: i64 = __mem_load(g + 528)
            let q: i64 = __mem_load(g + 392)
            mut w = 0
            if a != 0 {
                mut w = __mem_load(a + 40)
            }
            mut left = __mem_load(g + 472) + buf_len(g + 440) - __mem_load(g + 480)
            if __mem_load(g + 400) >= 2 {
                if writer_left(__mem_load(q + 40)) > __mem_load(q + 304) + 8388608 {
                    mut r = 1
                }
            }
        }
        if w != 0 {
            mut left = left + writer_left(w)
            if left > 1048576 && __mem_load(w + 40) < 2 {
                let e: i64 = writer_push(w)
                mut left = writer_left(w)
                if __mem_load(g + 320) == 1 {
                    mut left = left + __mem_load(g + 472) + buf_len(g + 440) - __mem_load(g + 480)
                }
                if __mem_load(w + 40) == 2 && __mem_load(g + 320) == 0 {
                    mut left = 0
                }
            }
        }
        if left > 1048576 {
            mut r = 1
        }
    }
}

// Wake who waits in hub_behind; they look again, one after the other.
fn hub_next(g: i64) (r: i64) {
    mut r = __chan_send(__mem_load(g + 608), 1)
}

// === A part in a process of this daemon ===

// The frames from its link.
coro part_link(p: i64) {
    let g: i64 = __mem_load(p)
    let fd: i64 = proc_pair_fd(p + 184, 0)
    let b: i64 = p + 160
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        mut e = __io_wait(fd, 1)
        mut e = buf_room(b, 131072)
        mut e = net_recv(fd, buf_ptr(b) + buf_len(b), 131072)
        if e > 0 {
            __mem_store(b + 8, buf_len(b) + e)
            mut e = hub_frames(p, b)
            while hub_behind(g) == 1 {
                mut e = __chan_recv_b(__mem_load(g + 608))
            }
            mut e = hub_next(g)
        } else {
            if e == 0 || net_again(e) == 0 {
                mut go = 0
            }
        }
    }
    mut e = part_less(p)
}

// Its output (which is 79) and its error output (88).
coro part_text(p: i64, fd: i64, which: i64) {
    let g: i64 = __mem_load(p)
    let f: i64 = __malloc(16400)
    let have: i64 = 0       // the begin of a character that is not whole
    let whole: i64 = 0
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        mut e = __io_wait(fd, 1)
        mut e = net_recv(fd, f + 16 + have, 16384 - have)
        if e > 0 {
            mut have = have + e
        } else {
            if e == 0 || net_again(e) == 0 {
                mut go = 0
            }
        }
        mut whole = utf8_whole(view([u8], f + 16, have))
        if whole < 0 || go == 0 {
            mut whole = have
        }
        if whole > 0 {
            __mem_store(f, whole | (which << 32))
            __mem_store(f + 8, 0)
            mut e = hub_frame(p, f, whole + 16)
            mut e = buf_copy(f + 16, f + 16 + whole, have - whole)
            mut have = have - whole
        }
        while hub_behind(g) == 1 {
            mut e = __chan_recv_b(__mem_load(g + 608))
        }
        mut e = hub_next(g)
    }
    mut e = __release(f, 16400)
    mut e = part_less(p)
}

// Its end.
coro part_exit(p: i64) {
    let fd: i64 = proc_pair_fd(p + 208, 0)
    let e: i64 = __io_wait(fd, 1)
    mut e = net_recv(fd, p + 56, 8)
    while net_again(e) == 1 {
        mut e = __io_wait(fd, 1)
        mut e = net_recv(fd, p + 56, 8)
    }
    mut e = proc_end(__mem_load(p + 32))
    __mem_store(p + 32, 0)
    mut e = part_less(p)
}

// One of the four streams of the part p has ended: after the last one it
// is known how the part ended, and that nothing else comes from it.
fn part_less(p: i64) (r: i64) {
    __mem_store(p + 48, __mem_load(p + 48) - 1)
    if __mem_load(p + 48) == 0 {
        let f: i64 = __alloca(16)
        __mem_store(f, 81 << 32)
        __mem_store(f + 8, __mem_load(p + 56))
        mut r = hub_frame(p, f, 16)
        mut r = writer_end(__mem_load(p + 40), 2)
    }
    mut r = part_end(__mem_load(p), p)
}

// Start the process of the part p: 1, or 0 when there is no room.
fn part_start(p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let pairs: i64 = p + 184
    let fds: i64 = __alloca(32)
    let path: i64 = program_path(g + 160)
    let args: i64 = __mem_load(g + 128) + 8
    let name: i64 = cat("part:", __mem_load(p + 256), 0)
    let k: i64 = 0
    let e: i64 = 0
    mut r = 1
    while k < 4 {
        if r == 1 {
            if proc_pair(pairs + k * 8) < 0 {
                mut r = 0
            }
        }
        if r == 0 {
            // no pair: descriptors that do not exist
            __mem_store(pairs + k * 8, 0 - 1)
        }
        __mem_store(fds + k * 8, proc_pair_fd(pairs + k * 8, 1))
        mut k = k + 1
    }
    // room for larger frames in the link; SO_SNDBUF and SO_RCVBUF
    if r == 1 {
        let linux: i64 = __target_os()
        mut k = 0
        while k < 2 {
            if linux == 1 {
                mut e = net_opt(proc_pair_fd(pairs, k), 1, 7, 524288)
                mut e = net_opt(proc_pair_fd(pairs, k), 1, 8, 524288)
            } else {
                mut e = net_opt(proc_pair_fd(pairs, k), 65535, 4097, 524288)
                mut e = net_opt(proc_pair_fd(pairs, k), 65535, 4098, 524288)
            }
            mut k = k + 1
        }
    }
    // why it ended when nothing else is known: SIGKILL
    __mem_store(p + 56, 256 + 9)
    if r == 1 {
        __mem_store(args, name)
        let pid: i64 = proc_start(path, args, g_files, fds, __mem_load(g + 136))
        if pid < 0 {
            mut r = 0
        } else {
            __mem_store(p + 32, pid)
        }
    }
    mut k = 0
    while k < 4 {
        mut e = part_close(pairs + k * 8, 1)
        mut k = k + 1
    }
    if r == 1 {
        __mem_store(p + 48, 4)
        __mem_store(p + 40, writer_new(g, p, proc_pair_fd(pairs, 0), 0, 0))
        mut e = part_spawn(g, p, __coro_create(part_link, p))
        mut e = part_spawn(g, p, __coro_create(part_text, p, proc_pair_fd(pairs + 8, 0), 79))
        mut e = part_spawn(g, p, __coro_create(part_text, p, proc_pair_fd(pairs + 16, 0), 88))
        mut e = part_spawn(g, p, __coro_create(part_exit, p))
    }
    mut e = cat_free(name)
    mut e = cat_free(path)
}

// Close descriptor i of the pair at address a, once.
fn part_close(a: i64, i: i64) (r: i64) {
    let fd: i64 = proc_pair_fd(a, i)
    mut r = 0
    if fd != 4294967295 {
        mut r = net_close(fd)
        __mem_store(a, __mem_load(a) | (4294967295 << (i * 32)))
    }
}

// === A part on another daemon ===

let g_ans_at: i64 = 0       // the body of the answer that far_answer found
let g_ans_len: i64 = 0

// The answer of the other daemon in the buffer b: its status when it is
// whole, 0 when more must come, -1 when it is no answer.
fn far_answer(b: i64) (r: i64) {
    let s: [u8] = buf_view(b)
    let i: i64 = 0
    let end: i64 = 0 - 1
    mut r = 0
    while i + 4 <= s.len && end < 0 {
        if s[i] == 13 && s[i + 2] == 13 && s[i + 1] == 10 && s[i + 3] == 10 {
            mut end = i
        }
        mut i = i + 1
    }
    if end < 0 && s.len > 65536 {
        mut r = 0 - 1
    }
    if end >= 12 {
        mut r = 0 - 1
        mut g_ans_at = end + 4
        mut g_ans_len = 0
        if http_same(s.ptr, 9, "http/1.1 ") == 1 {
            mut r = number(s[9..12])
        }
        // Content-Length
        mut i = 0
        while i < end {
            if s[i] == 10 && i + 17 < end {
                if http_same(s.ptr + i + 1, 15, "content-length:") == 1 {
                    let k: i64 = i + 16
                    while k < end && s[k] == 32 {
                        mut k = k + 1
                    }
                    let from: i64 = k
                    while k < end && s[k] > 32 {
                        mut k = k + 1
                    }
                    mut g_ans_len = number(s[from..k])
                }
            }
            mut i = i + 1
        }
        if g_ans_len < 0 {
            mut r = 0 - 1
        } else {
            if r > 0 && s.len < g_ans_at + g_ans_len {
                mut r = 0
            }
        }
    }
}

// The request number step for the part p: 0 and 2 to run the part, 1 to
// send the program.  1, or 0 when this daemon does not have its text.
fn far_request(p: i64, step: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let b: i64 = __mem_load(p + 40) + 8
    let body: [u8] = view([u8], "", 0)
    let what: string = "part"
    if __mem_load(p + 24) == 4 {
        mut what = "standby"
    }
    mut r = buf_str(b, "POST /v1/programs")
    if step != 1 && __mem_load(p + 24) == 4 {
        mut r = buf_byte(b, '/')
        mut r = buf_bytes(b, g + 160, 64)
        mut r = buf_str(b, "/standby?key=")
        mut r = buf_str(b, g + 328)
        mut r = buf_str(b, "&hub=")
        mut r = buf_str(b, g + 688)
        mut r = buf_str(b, "&seconds=")
        mut r = buf_num(b, __mem_load(g + 136))
    }
    if step != 1 && __mem_load(p + 24) != 4 {
        let args: i64 = __mem_load(g + 128) + 16
        mut r = buf_byte(b, '/')
        mut r = buf_bytes(b, g + 160, 64)
        mut r = buf_str(b, "/part?hosts=")
        mut r = far_word(b, __mem_load(p + 256))
        mut r = buf_str(b, "&seconds=")
        mut r = buf_num(b, __mem_load(g + 136))
        while __mem_load(args) != 0 {
            mut r = buf_str(b, "&arg=")
            mut r = far_word(b, __mem_load(args))
            mut args = args + 8
        }
    }
    // the token is not sent: the handshake has shown that this side has it
    mut r = buf_str(b, " HTTP/1.1\r\nHost: dfvmd")
    if step == 1 {
        let path: i64 = program_text(g + 160)
        mut body = read_file(path)
        mut r = cat_free(path)
        mut r = buf_str(b, "\r\nContent-Length: ")
        mut r = buf_num(b, body.len)
    } else {
        mut r = buf_str(b, "\r\nConnection: Upgrade\r\nUpgrade: dfvm-")
        mut r = buf_str(b, what)
        mut r = buf_str(b, "\r\nContent-Length: 0")
    }
    mut r = buf_str(b, "\r\n\r\n")
    mut r = buf_add(b, body)
    mut r = writer_wake(__mem_load(p + 40))
    mut r = 1
    if step == 1 {
        if body.len == 0 {
            mut r = 0
        } else {
            let e: i64 = __release(body.ptr, body.len)
        }
    }
}

// The string s as a word of a query.
fn far_word(b: i64, s: i64) (r: i64) {
    let i: i64 = 0
    let c: i64 = __byte_load(s, 0)
    while c != 0 {
        if (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '-' || c == '.' {
            mut r = buf_byte(b, c)
        } else {
            mut r = buf_byte(b, '%')
            mut r = buf_hex(b, c, 2)
        }
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    mut r = 0
}

// Why the other daemon refused: the member "error" of its answer.  503
// is a matter of time; the rest would come again.
fn far_refused(p: i64, status: i64) (r: i64) {
    let b: i64 = p + 160
    let s: [u8] = view([u8], buf_ptr(b) + g_ans_at, g_ans_len)
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let text: [u8] = make([u8], s.len + 1)
    let n: i64 = 0 - 1
    let forever: i64 = 1
    if status >= 500 {
        mut forever = 0
    }
    if json_parse(s, tape) > 0 {
        mut n = json_member(s, tape, 0, "error")
        if n >= 0 {
            mut n = json_str(s, tape, n, text)
        }
    }
    if status == 409 && __mem_load(p + 24) == 4 {
        // the standby was the hub when this daemon called it again
        mut r = stand_taken(__mem_load(p))
    }
    if n > 0 {
        mut text[n] = 0
        mut r = hub_fail(p, forever, __mem_load(p + 152), ": ", text.ptr)
    } else {
        mut r = hub_fail(p, 0, __mem_load(p + 152), ": no daemon of this kind answers there", 0)
    }
    mut r = __release(tape.ptr, tape.len * 8)
    mut r = __release(text.ptr, text.len)
}

// The connection of the part p has ended: why, for the client.
fn far_gone(p: i64) (r: i64) {
    let s: i64 = __mem_load(p + 224)
    let url: i64 = __mem_load(p + 152)
    mut r = 0
    if (__mem_load(p + 64) & 8) == 0 {
        if link_silent(__mem_load(p + 232)) == 1 {
            if secure_ready(s) == 1 {
                mut r = hub_fail(p, 0, "no sign of life from ", url, 0)
            } else {
                mut r = hub_fail(p, 0, "no daemon answers at ", url, 0)
            }
        } else {
            if secure_refused(s) == 1 {
                // "HTTP/1.1 401": a daemon of this kind, see conn_ready
                let a: [u8] = buf_view(s + 296)
                mut r = 0 - 1
                if a.len >= 12 {
                    if http_same(a.ptr, 12, "http/1.1 401") == 1 {
                        mut r = hub_fail(p, 1, url, " has another token", 0)
                    }
                }
                if r == 0 - 1 {
                    mut r = hub_fail(p, 1, url, ": no daemon of this version answers there", 0)
                }
            } else {
                mut r = hub_fail(p, 0, "the connection to ", url, " is gone")
            }
        }
    }
}

coro part_far(p: i64) {
    let g: i64 = __mem_load(p)
    let fd: i64 = __mem_load(p + 216)
    let b: i64 = p + 160
    let step: i64 = 0 - 1   // -1 the handshake, then the request; 3: frames come
    let go: i64 = 1
    let k: i64 = 0
    let l = link_new(3, fd, 0)
    let s: i64 = 0
    let e: i64 = __io_wait(fd, 4)
    mut k = link_silent(l)
    mut e = link_drop(l)
    if net_connected(fd) < 0 || k == 1 {
        mut e = hub_fail(p, 0, "cannot connect to ", __mem_load(p + 152), 0)
        mut go = 0
    }
    if part_stays(p) == 0 {
        mut go = 0
    }
    if go == 1 {
        mut s = i64(secure_new(1, view([u8], __mem_load(p + 136), __mem_load(p + 144))))
        if s == 0 {
            mut e = hub_fail(p, 1, "no random numbers for an encrypted connection", 0, 0)
            mut go = 0
        } else {
            mut l = link_new(1, fd, s)
            __mem_store(p + 224, s)
            __mem_store(p + 232, l)
            mut e = secure_push(s, fd)
            __mem_store(p + 40, writer_new(g, p, fd, 0, 0))
            __mem_store(__mem_load(p + 40) + 88, s)
        }
    }
    while go == 1 {
        mut e = link_reads(l, 1)
        mut e = __io_wait(fd, 1)
        mut e = secure_recv(s, fd, b)
        if step < 0 && secure_ready(s) == 1 {
            mut step = 0
            mut k = far_request(p, 0)
        }
        if e > 0 {
            if step < 3 {
                mut k = far_answer(b)
                if k < 0 {
                    mut e = hub_fail(p, 0, __mem_load(p + 152), ": no daemon of this kind answers there", 0)
                }
                if k > 0 {
                    mut e = 0
                    if k == 101 && step != 1 {
                        mut step = 3
                        mut e = 1
                        if __mem_load(p + 24) == 4 {
                            mut e = stand_begin(p)
                            mut e = 1
                        }
                    }
                    if k == 404 && step == 0 && e == 0 {
                        // it does not have the program
                        mut step = 1
                        mut e = far_request(p, 1)
                        if e == 0 {
                            if __mem_load(p + 24) == 4 {
                                mut e = hub_fail(p, 1, "this daemon has no text of the program: send it again (POST /v1/programs)", 0, 0)
                            } else {
                                mut e = hub_over(g, "this daemon has no text of the program: send it again (POST /v1/programs)", 0)
                            }
                            mut e = 1
                        }
                    }
                    if (k == 200 || k == 201) && step == 1 && e == 0 {
                        mut step = 2
                        mut e = far_request(p, 2)
                    }
                    if e == 0 {
                        mut e = far_refused(p, k)
                    }
                    mut e = buf_drop(b, g_ans_at + g_ans_len)
                }
            }
            if step == 3 {
                mut e = hub_frames(p, b)
                while hub_behind(g) == 1 && __mem_load(p + 24) != 4 {
                    mut e = link_reads(l, 0)
                    mut e = __chan_recv_b(__mem_load(g + 608))
                }
                mut e = hub_next(g)
            }
        } else {
            if e != 0 - 1 {
                mut go = 0
                mut e = far_gone(p)
            }
        }
        if part_stays(p) == 0 {
            mut go = 0
        }
    }
    mut e = part_end(g, p)
}

// 1 while the connection of the part p is needed.  The one to a standby
// ends by itself.
fn part_stays(p: i64) (r: i64) {
    mut r = 1
    if (__mem_load(p + 64) & 40) != 0 {
        mut r = 0
    }
    if __mem_load(__mem_load(p) + 72) == 2 && __mem_load(p + 24) != 4 {
        mut r = 0
    }
    if __mem_load(p + 24) == 4 && (__mem_load(p + 64) & 8) != 0 {
        mut r = 1
    }
}

// === Hosts of groups ===

// Every coroutine of the part p has ended: give back what they used.
fn part_clear(p: i64) (r: i64) {
    let k: i64 = 0
    mut r = 0
    while k < 4 && __mem_load(p + 24) == 1 {
        mut r = part_close(p + 184 + k * 8, 0)
        mut r = part_close(p + 184 + k * 8, 1)
        mut k = k + 1
    }
    if (__mem_load(p + 24) == 2 || __mem_load(p + 24) == 4) && __mem_load(p + 216) > 0 {
        mut r = link_drop(__mem_load(p + 232))
        mut r = secure_free(__mem_load(p + 224))
        mut r = net_close(__mem_load(p + 216))
        __mem_store(p + 216, 0)
        __mem_store(p + 224, 0)
        __mem_store(p + 232, 0)
    }
    mut r = writer_free(__mem_load(p + 40))
    __mem_store(p + 40, 0)
}

// Start the part p: its process, or the connection to the other daemon.
fn part_begin(p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    mut r = 0
    if __mem_load(p + 24) == 1 {
        if part_start(p) == 0 {
            mut r = hub_fail(p, 0, "no process for this host", 0, 0)
        }
    }
    if __mem_load(p + 24) == 2 || __mem_load(p + 24) == 4 {
        let fd: i64 = net_connect(p + 112, __mem_load(p + 128))
        if fd < 0 {
            mut r = hub_fail(p, 0, "cannot connect to ", __mem_load(p + 152), 0)
        } else {
            __mem_store(p + 216, fd)
            mut r = part_spawn(g, p, __coro_create(part_far, p))
        }
    }
}

// The part p of a group or with a record, at the time now: a lost one
// starts again.
fn group_part(p: i64, now: i64) (r: i64) {
    let bits: i64 = __mem_load(p + 64)
    mut r = 0
    if (bits & 32) != 0 && (bits & 72) == 0 && __mem_load(p + 264) == 0 {
        // the key of a page is good again at once
        if now >= __mem_load(p + 272) || __mem_load(p + 24) == 3 {
            mut r = part_clear(p)
            mut r = buf_clear(p + 160)
            mut r = part_reset(p)
            mut r = part_begin(p)
        }
    }
}

// The part p outside groups, at the time now: the graph is over when it is
// lost, or a page away, for too long.
fn single_look(p: i64, now: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let bits: i64 = __mem_load(p + 64)
    mut r = 0
    if __mem_load(p + 320) == 1 && (bits & 8) == 0 {
        if part_there(p) == 1 || (__mem_load(p + 432) == 0 && (bits & 32) == 0) {
            __mem_store(p + 304, 0)
        } else {
            if __mem_load(p + 304) == 0 {
                __mem_store(p + 304, now)
            }
            if now - __mem_load(p + 304) > g_group_wait * 1000000000 {
                let why: string = __mem_load(p + 296)
                if why == 0 {
                    mut why = "this host does not start"
                }
                mut r = hub_over(g, why, p)
            }
        }
    }
    if __mem_load(p + 320) == 3 && __mem_load(p + 392) == 1 && (bits & 8) == 0 {
        if now - __mem_load(p + 400) > g_group_wait * 1000000000 {
            mut r = hub_over(g, "the page went away", p)
        }
    }
}

// The group whose first part is p, at the time now: the graph is over when
// no host of it is there for too long.
fn group_look(p: i64, now: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    let group: i64 = __mem_load(p + 248)
    let i: i64 = 0
    let there: i64 = 0      // hosts that are ready, or have done their work
    let open: i64 = 0       // places that a page may take
    let maybe: i64 = 0      // hosts that are not lost for good
    let fresh: i64 = 0      // hosts that were not lost yet
    let why: i64 = 0
    mut r = 0
    while i < __mem_load(g + 32) {
        let q: i64 = hub_part(g, i)
        if __mem_load(q + 248) == group {
            let bits: i64 = __mem_load(q + 64)
            if part_there(q) == 1 || (bits & 8) != 0 {
                mut there = there + 1
            }
            if __mem_load(q + 24) == 3 {
                mut open = open + 1
            }
            if (bits & 64) == 0 {
                mut maybe = maybe + 1
            }
            if __mem_load(q + 296) == 0 {
                mut fresh = fresh + 1
            } else {
                mut why = __mem_load(q + 296)
            }
        }
        mut i = i + 1
    }
    if there > 0 {
        __mem_store(p + 304, 0)
    } else {
        if __mem_load(p + 304) == 0 {
            __mem_store(p + 304, now)
        }
        let over: i64 = 0
        if __mem_load(g + 72) + __mem_load(g + 728) == 0 {
            // before the start: every host was tried once
            if open == 0 && fresh == 0 {
                mut over = 1
            }
        } else {
            if now - __mem_load(p + 304) > g_group_wait * 1000000000 || maybe == 0 {
                mut over = 1
            }
        }
        if over == 1 && why != 0 {
            let s: i64 = cat("no host of this group is left: ", why, 0)
            mut r = hub_over_at(g, s, __mem_load(p + 16))
            mut r = cat_free(s)
        }
    }
}

// Looks after the groups of the graph g, every second and when something
// happens.
coro hub_groups(g: i64) {
    let l = link_new(4, 0, __mem_load(g + 296))
    let i: i64 = 0
    let e: i64 = 0
    while __mem_load(g + 72) < 2 {
        let now: i64 = __clock_ns()
        mut e = stand_slept(g, now)
        mut i = 0
        while i < __mem_load(g + 32) && __mem_load(g + 72) < 2 {
            let p: i64 = hub_part(g, i)
            if __mem_load(p + 248) != 0 || __mem_load(p + 320) == 1 {
                mut e = group_part(p, now)
            }
            if __mem_load(p + 248) == 0 && __mem_load(p + 320) > 0 {
                mut e = single_look(p, now)
            }
            if __mem_load(p + 248) == i + 1 {
                mut e = group_look(p, now)
            }
            mut i = i + 1
        }
        if __mem_load(g + 320) == 1 && __mem_load(g + 72) < 2 {
            mut e = stand_look(g, now)
        }
        if __mem_load(g + 72) < 2 {
            if __chan_wait_recv(__mem_load(g + 296)) == 1 {
                mut e = __chan_recv(__mem_load(g + 296))
            }
        }
    }
    mut e = link_drop(l)
    mut e = hub_less(g)
}

// === Starting a graph ===

// The time limit.
coro hub_timer(g: i64) {
    let fd: i64 = proc_pair_fd(g + 232, 0)
    let e: i64 = __io_wait(fd, 1)
    let n: i64 = net_recv(fd, __mem_load(g + 248) + 16, 0)
    mut e = proc_end(__mem_load(g + 224))
    __mem_store(g + 224, 0)
    if __mem_load(g + 72) < 2 {
        __mem_store(g + 272, 1)
    }
    mut e = hub_over(g, "the time is over", 0)
    mut e = hub_less(g)
}

// The end of the client.
coro hub_watch(g: i64, cfd: i64) {
    let e: i64 = __io_wait(cfd, 1)
    if net_gone(cfd) == 1 {
        __mem_store(__mem_load(g) + 32, 2)
        mut e = hub_over(g, "the client went away", 0)
    }
    __mem_store(g + 264, 0)
    mut e = hub_wake(g)
}

// A new graph for the request of c with the program id.
fn hub_new(c: i64, id: i64, args: i64, seconds: i64) (r: i64) {
    mut r = __malloc(768)
    __mem_store(r + 16, c)
    __mem_store(r + 40, __malloc(32 * 512))
    __mem_store(r + 128, args)
    __mem_store(r + 136, seconds)
    __mem_store(r + 248, __chan_create(1))
    __mem_store(r + 608, __chan_create(1))
    __mem_store(r + 232, 0 - 1)
    let e: i64 = buf_init(r + 96, 4096)
    mut e = buf_copy(r + 160, id, 64)
    __mem_store(r + 8, g_graphs)
    mut g_graphs = r
}

// Every coroutine of the graph g has ended: give all back.
fn hub_free(g: i64) (r: i64) {
    let i: i64 = 0
    let k: i64 = 0
    // out of the list
    if g_graphs == g {
        mut g_graphs = __mem_load(g + 8)
    } else {
        let h: i64 = g_graphs
        while h != 0 {
            if __mem_load(h + 8) == g {
                __mem_store(h + 8, __mem_load(g + 8))
            }
            mut h = __mem_load(h + 8)
        }
    }
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        mut r = part_clear(p)
        mut r = buf_free(p + 160)
        if __mem_load(p + 256) != __mem_load(p + 16) {
            mut r = cat_free(__mem_load(p + 256))
        }
        mut r = cat_free(__mem_load(p + 16))
        if __mem_load(p + 296) != 0 {
            mut r = cat_free(__mem_load(p + 296))
        }
        mut r = buf_free(p + 328)
        if __mem_load(p + 320) == 1 {
            mut r = again_free(g, p)
        }
        mut k = 0
        while k < __mem_load(g + 48) {
            let m: i64 = __mem_load(hub_cell(g, k, i) + 56)
            while m != 0 {
                let next: i64 = __mem_load(m + 16)
                mut r = msg_free(m)
                mut m = next
            }
            mut k = k + 1
        }
        if __mem_load(p + 152) != 0 {
            mut r = cat_free(__mem_load(p + 152))
            mut r = cat_free(__mem_load(p + 136))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < __mem_load(g + 48) {
        mut r = buf_free(__mem_load(g + 56) + i * 128 + 24)
        mut r = cat_free(__mem_load(__mem_load(g + 56) + i * 128))
        mut i = i + 1
    }
    if __mem_load(g + 48) > 0 {
        mut r = __release(__mem_load(g + 56), __mem_load(g + 48) * 128)
        mut r = __release(__mem_load(g + 64), __mem_load(g + 48) * 32 * 176)
    }
    if __mem_load(g + 280) != 0 {
        mut r = __release(__mem_load(g + 280), g_dep_room * 24)
    }
    if __mem_load(g + 296) != 0 {
        mut r = __release(__mem_load(g + 296), 88)
    }
    mut r = part_close(g + 232, 0)
    mut r = part_close(g + 232, 1)
    mut r = __release(__mem_load(g + 40), 32 * 512)
    mut r = __release(__mem_load(g + 128), __mem_load(__mem_load(g + 128)))
    mut r = __release(__mem_load(g + 248), 88)
    mut r = __release(__mem_load(g + 608), 88)
    if __mem_load(g + 80) != 0 {
        mut r = cat_free(__mem_load(g + 80))
    }
    if __mem_load(g + 88) != 0 {
        mut r = cat_free(__mem_load(g + 88))
    }
    if __mem_load(g + 320) == 1 {
        mut r = stand_free(g)
        mut r = http_close(__mem_load(g + 16))
    }
    mut r = writer_free(__mem_load(g + 144))
    mut r = buf_free(g + 96)
    mut r = __release(g, 768)
}

// The string in the node n of the JSON text s, as a string of its own.
fn hub_string(s: [u8], tape: [i64], n: i64) (r: i64) {
    let t: [u8] = make([u8], json_str_max(tape, n) + 1)
    let k: i64 = json_str(s, tape, n, t)
    if k < 0 {
        mut k = 0
    }
    mut t[k] = 0
    mut r = cat(t.ptr, 0, 0)
    mut k = __release(t.ptr, t.len)
}

// The arguments of the body of a request, as run_args gives them; the
// nodes of the array "args" are strings or numbers.
fn hub_args(s: [u8], tape: [i64]) (r: i64) {
    let list: i64 = json_member(s, tape, 0, "args")
    let n: i64 = 0
    let size: i64 = 8 + 1003 * 8 + s.len + 64
    let i: i64 = 0
    mut r = 0
    if list >= 0 {
        mut n = json_count(tape, list)
        if json_kind(tape, list) != 6 || n > 1000 {
            mut n = 0 - 1
        }
    }
    if n >= 0 {
        mut r = __malloc(size)
        __mem_store(r, size)
        // the name is filled in for each part
        __mem_store(r + 8, "program")
        let text: i64 = r + 8 + 1003 * 8
        let room: i64 = s.len + 64
        let ok: i64 = 1
        while i < n {
            let a: i64 = json_item(tape, list, i)
            let k: i64 = 0
            __mem_store(r + 16 + i * 8, text)
            if json_kind(tape, a) == 5 {
                mut k = json_str(s, tape, a, view([u8], text, room - 1))
            } else {
                if json_kind(tape, a) == 4 {
                    let from: i64 = tape[a * 4 + 1]
                    mut k = tape[a * 4 + 2] - from
                    let e: i64 = buf_copy(text, s.ptr + from, k)
                } else {
                    mut ok = 0
                }
            }
            if k < 0 {
                mut k = 0
            }
            __byte_store(text, k, 0)
            mut text = text + k + 1
            mut room = room - k - 1
            mut i = i + 1
        }
        if ok == 0 {
            mut r = __release(r, size)
            mut r = 0
        }
    }
}

// A new part of the graph g for the host named name.
fn hub_part_new(g: i64, name: i64, kind: i64) (r: i64) {
    let n: i64 = __mem_load(g + 32)
    mut r = 0
    if n < 32 {
        mut r = hub_part(g, n)
        __mem_store(g + 32, n + 1)
        __mem_store(r, g)
        __mem_store(r + 8, n)
        __mem_store(r + 16, cat(name, 0, 0))
        __mem_store(r + 256, __mem_load(r + 16))
        __mem_store(r + 24, kind)
        let k: i64 = 0
        while k < 4 {
            __mem_store(r + 184 + k * 8, 0 - 1)
            mut k = k + 1
        }
        __mem_store(r + 216, 0)
        mut k = buf_init(r + 160, 4096)
    }
}

// The host named name is in the part p too.
fn hub_part_more(p: i64, name: i64) (r: i64) {
    let old: i64 = __mem_load(p + 16)
    __mem_store(p + 16, cat(old, "+", name))
    __mem_store(p + 256, __mem_load(p + 16))
    mut r = cat_free(old)
}

// 1 when the part p has the host named name.
fn hub_part_has(p: i64, name: [u8]) (r: i64) {
    let s: [u8] = cs(__mem_load(p + 16))
    let i: i64 = 0
    let from: i64 = 0
    mut r = 0
    while i <= s.len {
        if at(s, i) == '+' || i == s.len {
            if hub_same(s[from..i], name) == 1 {
                mut r = 1
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// The part that has the host named name, or -1.
fn hub_find_host(g: i64, name: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0 - 1
    while i < __mem_load(g + 32) {
        if hub_part_has(hub_part(g, i), name) == 1 {
            mut r = i
        }
        mut i = i + 1
    }
}

// The part of the kind with the address text url (0: of this daemon), or
// 0.  A host of a group shares its part with no other one.
fn hub_find_kind(g: i64, kind: i64, url: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        if __mem_load(p + 24) == kind && __mem_load(p + 248) == 0 && r == 0 {
            if url == 0 {
                mut r = p
            } else {
                if same(cs(__mem_load(p + 152)), url) == 1 {
                    mut r = p
                }
            }
        }
        mut i = i + 1
    }
}

// The address "http://HOST:PORT" of a daemon goes into the part p: 1, or
// 0 when it is none.  HOST is an IP address or localhost.
fn far_url(p: i64, url: i64) (r: i64) {
    let s: [u8] = cs(url)
    let end: i64 = 0
    let port: i64 = 0
    mut r = 0
    if s.len > 7 {
        if http_same(s.ptr, 7, "http://") == 1 {
            mut s = s[7..]
            if at(s, s.len - 1) == '/' {
                mut s = s[..s.len - 1]
            }
            mut end = s.len
            while end > 0 && at(s, end - 1) != ':' {
                mut end = end - 1
            }
            if end > 1 {
                mut port = number(s[end..])
                mut s = s[..end - 1]
                if at(s, 0) == '[' && at(s, s.len - 1) == ']' {
                    mut s = s[1..s.len - 1]
                }
                if same(s, "localhost") == 1 {
                    mut s = cs("127.0.0.1")
                }
                if port > 0 && port < 65536 {
                    if net_ip_parse(s, p + 112) >= 0 {
                        __mem_store(p + 128, port)
                        mut r = 1
                    }
                }
            }
        }
    }
}

// The line of the daemon named name in the file DIR/hosts ("NAME URL
// TOKEN"): 1, and its address and its token are the strings g_host_url
// and g_host_token, or 0.
let g_host_url: i64 = 0
let g_host_token: i64 = 0
fn hosts_file(name: [u8]) (r: i64) {
    let path: i64 = cat(g_dir, "/hosts", 0)
    let s: [u8] = read_file(path)
    let i: i64 = 0
    let word: i64 = 0
    let from: i64 = 0
    let hit: i64 = 0
    let e: i64 = cat_free(path)
    mut r = 0
    while i <= s.len && r == 0 {
        let c: i64 = at(s, i)
        if c <= 32 {
            if i > from {
                let w: [u8] = s[from..i]
                if word == 0 {
                    mut hit = hub_same(w, name)
                }
                if hit == 1 && word == 1 {
                    mut g_host_url = hub_copy(w)
                }
                if hit == 1 && word == 2 {
                    mut g_host_token = hub_copy(w)
                    mut r = 1
                }
                mut word = word + 1
            }
            mut from = i + 1
            if c == 10 {
                mut word = 0
                mut hit = 0
            }
        }
        mut i = i + 1
    }
    if s.len > 0 {
        mut e = __release(s.ptr, s.len)
    }
}

// The bytes of w as a string of its own.
fn hub_copy(w: [u8]) (r: i64) {
    mut r = __malloc(w.len + 1)
    let e: i64 = buf_copy(r, w.ptr, w.len)
    __byte_store(r, w.len, 0)
}

// The group named name runs on the hosts that the list v of the request s
// names: one part for each.  It may be one place without a list, or
// nothing (-1): here.  1, or 0 after an error.
fn hub_places(g: i64, c: i64, name: i64, s: [u8], tape: [i64], v: i64) (r: i64) {
    let first: i64 = __mem_load(g + 32) + 1
    let n: i64 = 1
    let i: i64 = 0
    let list: i64 = 0
    let b: i64 = __alloca(32)
    let e: i64 = 0
    if v >= 0 {
        if json_kind(tape, v) == 6 {
            mut list = 1
            mut n = json_count(tape, v)
        }
    }
    mut r = 1
    if n < 1 {
        mut r = 0
        mut e = hub_refuse(c, 400, "hosts: the list of places is empty: ", name)
    }
    while i < n && r == 1 {
        let o: i64 = v
        if list == 1 {
            mut o = json_item(tape, v, i)
        }
        mut r = hub_place(g, c, name, s, tape, o, first)
        if r == 1 {
            let p: i64 = hub_part(g, first - 1 + i)
            mut e = buf_init(b, 64)
            mut e = buf_str(b, name)
            mut e = buf_byte(b, '[')
            mut e = buf_num(b, i)
            mut e = buf_str(b, "]")
            mut e = buf_byte(b, 0)
            __mem_store(p + 256, cat(buf_ptr(b), 0, 0))
            mut e = buf_free(b)
        }
        mut i = i + 1
    }
}

// The host named name runs where the node v of the request s says (-1:
// nothing is said, so here); group is that of the part, or 0.  1, or 0
// after the answer for c: an error.
fn hub_place(g: i64, c: i64, name: i64, s: [u8], tape: [i64], v: i64, group: i64) (r: i64) {
    let p: i64 = 0
    let kind: i64 = 0
    let url: i64 = 0
    let token: i64 = 0
    let e: i64 = 0
    if v < 0 {
        mut kind = 1
    } else {
        if json_kind(tape, v) == 5 {
            if json_str_is(s, tape, v, "here") == 1 {
                mut kind = 1
            } else {
                if json_str_is(s, tape, v, "join") == 1 {
                    mut kind = 3
                } else {
                    let w: i64 = hub_string(s, tape, v)
                    if hosts_file(cs(w)) == 1 {
                        mut kind = 2
                        mut url = g_host_url
                        mut token = g_host_token
                    }
                    mut e = cat_free(w)
                }
            }
        }
        if json_kind(tape, v) == 7 {
            mut url = json_member(s, tape, v, "url")
            mut token = json_member(s, tape, v, "token")
            if url >= 0 && token >= 0 {
                mut url = hub_string(s, tape, url)
                mut token = hub_string(s, tape, token)
                mut kind = 2
            }
        }
    }
    mut r = 0
    if kind == 0 {
        mut e = hub_refuse(c, 400, "hosts: a host is \"here\", \"join\", the name of a daemon in the file hosts, or {\"url\":...,\"token\":...}, and for a group a list of them: ", name)
    } else {
        if kind != 3 && group == 0 {
            mut p = hub_find_kind(g, kind, url)
        }
        if p != 0 {
            mut r = hub_part_more(p, name)
            mut r = 1
        } else {
            mut p = hub_part_new(g, name, kind)
            if p == 0 {
                mut e = hub_refuse(c, 400, "more than 32 hosts in a graph", 0)
            } else {
                mut r = 1
                __mem_store(p + 248, group)
                if kind == 2 {
                    __mem_store(p + 152, cat(url, 0, 0))
                    __mem_store(p + 136, cat(token, 0, 0))
                    __mem_store(p + 144, buf_cstr_len(token))
                    if far_url(p, url) == 0 {
                        mut r = 0
                        mut e = hub_refuse(c, 400, "hosts: not an address like http://192.0.2.1:3386: ", url)
                    }
                }
                if kind == 3 {
                    mut r = hub_key(p + 72)
                }
            }
        }
        if kind == 2 {
            mut e = cat_free(url)
            mut e = cat_free(token)
        }
    }
}

// A key that nobody can guess: 32 digits and a zero byte at address a.
fn hub_key(a: i64) (r: i64) {
    let fd: i64 = __os_open("/dev/urandom", 0)
    let raw: i64 = __alloca(16)
    let n: i64 = 0
    let i: i64 = 0
    if fd >= 0 {
        mut n = __os_read(fd, raw, 16)
        mut fd = __os_close(fd)
    }
    while i < 16 {
        let v: i64 = __byte_load(raw, i)
        __byte_store(a, i * 2, __byte_load("0123456789abcdef", v >> 4))
        __byte_store(a, i * 2 + 1, __byte_load("0123456789abcdef", v & 15))
        mut i = i + 1
    }
    __byte_store(a, 32, 0)
    mut r = 1
    if n != 16 {
        // no random bytes: no page can join
        __byte_store(a, 0, 0)
        mut r = 0
    }
}

// The answer {"error":TEXT NAME}.
fn hub_refuse(c: i64, status: i64, text: string, name: i64) (r: i64) {
    let t: i64 = cat(text, name, 0)
    mut r = refuse(c, status, t)
    mut r = cat_free(t)
}

// One more entry of the list at +280: 1, or 0 when it is full.
let g_dep_room: i64 = 8192
fn hub_dep(g: i64, group: i64, writes: i64, reads: i64) (r: i64) {
    let n: i64 = __mem_load(g + 288)
    mut r = 0
    if __mem_load(g + 280) == 0 {
        __mem_store(g + 280, __malloc(g_dep_room * 24))
    }
    if n < g_dep_room {
        let d: i64 = __mem_load(g + 280) + n * 24
        __mem_store(d, group)
        __mem_store(d + 8, writes)
        __mem_store(d + 16, reads)
        __mem_store(g + 288, n + 1)
        mut r = 1
    }
}

// The edges of the description d and the nodes at their ends, as cells.
// Every host has its part.  0 when the description is none.
fn hub_edges(g: i64, d: [u8], tape: [i64]) (r: i64) {
    let edges: i64 = json_member(d, tape, 0, "edges")
    let nodes: i64 = json_member(d, tape, 0, "nodes")
    let n: i64 = json_count(tape, edges)
    let i: i64 = 0
    let k: i64 = 0
    mut r = 1
    if n > 4096 {
        mut r = 0
        mut n = 0
    }
    if n > 0 {
        __mem_store(g + 48, n)
        __mem_store(g + 56, __malloc(n * 128))
        __mem_store(g + 64, __malloc(n * 32 * 176))
    }
    while i < n {
        let x: i64 = __mem_load(g + 56) + i * 128
        let o: i64 = json_item(tape, edges, i)
        __mem_store(x, hub_string(d, tape, json_member(d, tape, o, "name")))
        __mem_store(x + 8, json_str_is(d, tape, json_member(d, tape, o, "type"), "msg"))
        __mem_store(x + 16, json_int(d, tape, json_member(d, tape, o, "size")))
        mut k = buf_init(x + 24, 4096)
        if __mem_load(x + 16) < 1 || __mem_load(x + 16) > 1048576 {
            mut r = 0
        }
        mut i = i + 1
    }
    mut i = 0
    while i < json_count(tape, nodes) {
        let o: i64 = json_item(tape, nodes, i)
        let host: i64 = hub_string(d, tape, json_member(d, tape, o, "host"))
        let part: i64 = hub_find_host(g, cs(host))
        let way: i64 = 0
        let group: i64 = 0
        let reads: i64 = 0 - 1
        if part >= 0 {
            mut group = __mem_load(hub_part(g, part) + 248)
        }
        if group != 0 {
            mut k = json_member(d, tape, o, "reads")
            if json_count(tape, k) == 1 {
                mut reads = json_int(d, tape, json_item(tape, k, 0))
            }
            if reads < 0 || reads >= n || hub_dep(g, group, 0 - 1, reads) == 0 {
                mut r = 0
                mut group = 0
            }
        }
        while way < 2 {
            let list: i64 = json_member(d, tape, o, "writes")
            if way == 1 {
                mut list = json_member(d, tape, o, "reads")
            }
            mut k = 0
            while k < json_count(tape, list) {
                let e: i64 = json_int(d, tape, json_item(tape, list, k))
                if e < 0 || e >= n || part < 0 {
                    mut r = 0
                } else {
                    if group == 0 {
                        __mem_store(hub_cell(g, e, part) + way * 8, 1)
                    } else {
                        // for every host of the group: it is not there yet
                        let q: i64 = 0
                        while q < __mem_load(g + 32) {
                            if __mem_load(hub_part(g, q) + 248) == group {
                                __mem_store(hub_cell(g, e, q) + way * 8, 3 + way * 2)
                            }
                            mut q = q + 1
                        }
                        __mem_store(__mem_load(g + 56) + e * 128 + 64, 1)
                        if way == 0 {
                            __mem_store(__mem_load(g + 56) + e * 128 + 112, 1)
                            if hub_dep(g, group, e, reads) == 0 {
                                mut r = 0
                            }
                        }
                    }
                }
                mut k = k + 1
            }
            mut way = way + 1
        }
        mut k = cat_free(host)
        mut i = i + 1
    }
    // the edges with more than one part go over the hub
    mut i = 0
    while i < n {
        let used: i64 = 0
        mut k = 0
        while k < __mem_load(g + 32) {
            let cell: i64 = hub_cell(g, i, k)
            if __mem_load(cell) + __mem_load(cell + 8) > 0 {
                mut used = used + 1
            }
            mut k = k + 1
        }
        if used > 1 {
            __mem_store(__mem_load(g + 56) + i * 128 + 64, 1)
        }
        mut i = i + 1
    }
}

// POST /v1/programs/ID/graph, first step: start the program so that it
// describes its graph.  The record of that process, as of a translation,
// or 0 when the answer is an error.
fn hub_ask(c: i64, id: i64) (r: i64) {
    let s: [u8] = http_body(c)
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let path: i64 = program_path(id)
    let pair: i64 = __alloca(16)
    let fds: i64 = __alloca(32)
    let seconds: i64 = g_max_seconds
    let args: i64 = 0
    let e: i64 = 0
    mut r = 0
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else {
    if json_parse(s, tape) < 1 {
        mut e = refuse(c, 400, "the body is no JSON object: {\"hosts\":{NAME:PLACE,...},\"args\":[...],\"seconds\":N}")
    } else {
    if json_kind(tape, 0) != 7 {
        mut e = refuse(c, 400, "the body is no JSON object: {\"hosts\":{NAME:PLACE,...},\"args\":[...],\"seconds\":N}")
    } else {
        mut e = json_member(s, tape, 0, "seconds")
        if e >= 0 {
            mut seconds = json_int(s, tape, e)
            if json_kind(tape, e) != 4 || seconds < 1 || (g_max_seconds > 0 && seconds > g_max_seconds) {
                mut seconds = 0 - 1
            }
        }
        mut e = json_member(s, tape, 0, "hosts")
        if e >= 0 {
            if json_kind(tape, e) != 7 {
                mut seconds = 0 - 2
            }
        }
        mut args = hub_args(s, tape)
        if seconds == 0 - 1 {
            mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
        } else {
        if seconds == 0 - 2 {
            mut e = refuse(c, 400, "hosts: not an object of names and places")
        } else {
        if args == 0 {
            mut e = refuse(c, 400, "args: not a list of at most 1000 texts and numbers")
        } else {
        if g_nruns >= g_max_runs {
            mut e = refuse(c, 503, "as many programs run as this daemon allows")
        } else {
            let pid: i64 = 0 - 1
            if proc_pair(pair) >= 0 {
                let fd: i64 = proc_pair_fd(pair, 1)
                let null: i64 = __os_open("/dev/null", 2)
                __mem_store(fds, null)
                __mem_store(fds + 8, fd)
                __mem_store(fds + 16, fd)
                __mem_store(fds + 24, fd)
                // program --graph ARGUMENT...
                let argv: i64 = __malloc(1008 * 8)
                __mem_store(argv, "program")
                __mem_store(argv + 8, "--graph")
                mut e = buf_copy(argv + 16, args + 16, 1002 * 8)
                mut pid = proc_start(path, argv, g_files, fds, 60)
                mut e = __release(argv, 1008 * 8)
                mut e = __os_close(null)
                mut e = net_close(fd)
                if pid < 0 {
                    mut e = net_close(proc_pair_fd(pair, 0))
                }
            }
            if pid < 0 {
                mut e = refuse(c, 500, "no room for the run (processes or descriptors)")
            } else {
                mut r = __malloc(64)
                __mem_store(r, pid)
                __mem_store(r + 8, proc_pair_fd(pair, 0))
                __mem_store(r + 16, args)
                __mem_store(r + 24, seconds)
                mut e = buf_init(r + 32, 4096)
            }
        }
        }
        }
        }
        if r == 0 && args != 0 {
            mut e = __release(args, __mem_load(args))
        }
    }
    }
    }
    mut e = cat_free(path)
    mut e = __release(tape.ptr, tape.len * 8)
}

// The program has described its graph (t is the record of hub_ask): start
// the parts.  The graph, or 0 when the answer is an error.
fn hub_start(c: i64, t: i64, id: i64) (r: i64) {
    let s: [u8] = http_body(c)
    let b: i64 = t + 32
    let k: i64 = 0 - 1
    let e: i64 = proc_end(__mem_load(t))
    let i: i64 = 0
    let ok: i64 = 0
    mut e = net_close(__mem_load(t + 8))
    if buf_len(b) >= 8 {
        mut e = buf_cut(b, buf_len(b) - 8)
        mut k = __mem_load(buf_ptr(b) + buf_len(b))
    }
    // the line end behind the description
    if buf_len(b) > 0 {
        if __byte_load(buf_ptr(b), buf_len(b) - 1) == 10 {
            mut e = buf_cut(b, buf_len(b) - 1)
        }
    }
    let g: i64 = hub_new(c, id, __mem_load(t + 16), __mem_load(t + 24))
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let desc: [i64] = make([i64], json_tape_words(buf_len(b)))
    let d: [u8] = buf_view(b)
    mut e = json_parse(s, tape)
    let hosts: i64 = json_member(s, tape, 0, "hosts")
    let nodes: i64 = 0 - 1
    let version: i64 = 2
    mut r = 0
    if k == 0 {
        if json_parse(d, desc) > 0 {
            if json_kind(desc, 0) == 7 && json_member(d, desc, 0, "graph") > 0 {
                mut nodes = json_member(d, desc, 0, "nodes")
                mut version = json_member(d, desc, 0, "version")
                if version > 0 {
                    mut version = json_int(d, desc, version)
                }
            }
        }
    }
    if nodes < 0 {
        if k == 1 {
            // what the program said
            mut e = buf_byte(b, 0)
            mut e = refuse(c, 400, buf_ptr(b))
        } else {
            mut e = refuse(c, 400, "this program has no graph of coroutines (run it with /run)")
        }
    } else {
        mut e = buf_add(g + 96, d)
        mut ok = 1
        if version != 2 {
            mut ok = 0
            mut e = refuse(c, 400, "lib/graph.al of this program and this daemon are not of the same version")
        }
        // a part for every host, in the order of the nodes
        while i < json_count(desc, nodes) && ok == 1 {
            let name: i64 = hub_string(d, desc, json_member(d, desc, json_item(desc, nodes, i), "host"))
            let group: i64 = json_member(d, desc, json_item(desc, nodes, i), "group")
            if hub_find_host(g, cs(name)) < 0 {
                let v: i64 = 0 - 1
                if hosts >= 0 {
                    mut v = json_member(s, tape, hosts, name)
                }
                if group >= 0 {
                    mut ok = hub_places(g, c, name, s, tape, v)
                } else {
                    mut ok = hub_place(g, c, name, s, tape, v, 0)
                }
            }
            mut e = cat_free(name)
            mut i = i + 1
        }
        if ok == 1 && hosts >= 0 {
            // a place for a host that no node has is a mistake
            let m: i64 = hosts + 1
            mut i = 0
            while i < json_count(tape, hosts) && ok == 1 {
                let name: i64 = hub_string(s, tape, m)
                if hub_find_host(g, cs(name)) < 0 {
                    mut ok = 0
                    mut e = hub_refuse(c, 400, "hosts: no node of the graph is on this host: ", name)
                }
                mut e = cat_free(name)
                mut m = json_next(tape, json_next(tape, m))
                mut i = i + 1
            }
        }
        if ok == 1 {
            mut ok = hub_edges(g, d, desc)
            if ok == 0 {
                mut e = refuse(c, 500, "the description of the graph makes no sense")
            }
        }
        let others: i64 = json_member(s, tape, 0, "standby")
        if ok == 1 && others >= 0 {
            mut ok = stand_places(g, c, s, tape, others)
            mut e = stand_setup(g)
            mut e = again_setup(g, d, desc)
            mut e = hub_key(g + 328)
            __mem_store(g + 16, http_open(0 - 1, 65536))
        }
    }
    mut e = buf_free(b)
    mut e = __release(t, 64)
    mut e = __release(tape.ptr, tape.len * 8)
    mut e = __release(desc.ptr, desc.len * 8)
    if ok == 1 {
        mut r = g
        mut e = run_new(c, id)
        __mem_store(g, e)
        __mem_store(e + 128, g)
        if __mem_load(g + 320) == 0 {
            mut e = http_last(c)
            mut e = http_head(c, 200, "application/x-ndjson", 0 - 1, "Cache-Control: no-store\r\n")
            __mem_store(g + 144, writer_new(g, 0, http_fd(c), c, 0))
        }
        mut e = hub_first(g)
        mut e = hub_launch(g)
    } else {
        mut e = hub_free(g)
    }
}

// The first lines of the answer: the run, the keys for pages, and the
// graph.
fn hub_first(g: i64) (r: i64) {
    let b = hub_scratch(g)
    let i: i64 = 0
    let n: i64 = 0
    let open: i64 = 0       // the group whose list of keys is open
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"run\":")
    mut r = buf_num(b, __mem_load(__mem_load(g)))
    if __mem_load(g + 320) == 1 {
        mut r = buf_str(b, ",\"key\":")
        mut r = json_put_cstr(b, g + 328)
    }
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        if __mem_load(p + 24) == 3 {
            let group: i64 = __mem_load(p + 248)
            if open != 0 && open != group { mut r = buf_byte(b, ']') }
            if n == 0 { mut r = buf_str(b, ",\"join\":{") } else { mut r = buf_byte(b, ',') }
            if group == 0 || group != open {
                mut r = json_put_cstr(b, __mem_load(p + 16))
                mut r = buf_byte(b, ':')
                if group != 0 { mut r = buf_byte(b, '[') }
            }
            mut open = group
            mut r = json_put_cstr(b, p + 72)
            mut n = n + 1
        }
        mut i = i + 1
    }
    if open != 0 { mut r = buf_byte(b, ']') }
    if n > 0 {
        mut r = buf_byte(b, '}')
    }
    mut r = buf_str(b, ",\"graph\":")
    mut r = buf_add(b, buf_view(g + 96))
    mut r = buf_byte(b, '}')
    mut r = hub_say(g, b)
}

// Start the processes, connect to the other daemons, and start the timer
// and the look at the client.
fn hub_launch(g: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if __mem_load(g + 320) == 0 {
        __mem_store(g + 264, 1)
        mut r = spawn(g_q, __coro_create(hub_watch, g, http_fd(__mem_load(g + 16))))
    }
    mut r = hub_work(g)
    while i < __mem_load(g + 32) && __mem_load(g + 72) < 2 {
        mut r = part_begin(hub_part(g, i))
        mut i = i + 1
    }
}

// The timer and what else looks after the graph.  A graph that this daemon
// has followed until now starts with these, too.
fn hub_work(g: i64) (r: i64) {
    let ms: i64 = __mem_load(g + 136) * 1000
    mut r = 0
    if __mem_load(g + 320) == 1 {
        mut r = spawn(g_q, __coro_create(hub_owner, g))
        if ms > 0 {
            mut ms = ms - (__clock_ns() - __mem_load(g + 648)) / 1000000
            if ms < 1 {
                mut ms = 1
            }
        }
    }
    if __mem_load(g + 72) == 2 {
        mut ms = 0
    }
    __mem_store(g + 232, 0 - 1)
    if ms > 0 {
        if proc_pair(g + 232) < 0 {
            mut r = hub_over(g, "no descriptor for the timer", 0)
        } else {
            let pid: i64 = proc_timer(ms, proc_pair_fd(g + 232, 1))
            mut r = part_close(g + 232, 1)
            if pid < 0 {
                mut r = hub_over(g, "no process for the timer", 0)
            } else {
                __mem_store(g + 224, pid)
                mut r = hub_spawn(g, __coro_create(hub_timer, g))
            }
        }
    }
    if __mem_load(g + 288) > 0 || __mem_load(g + 320) == 1 {
        if __mem_load(g + 296) == 0 {
            __mem_store(g + 296, __chan_create(1))
        }
        mut r = hub_spawn(g, __coro_create(hub_groups, g))
    }
}

// A graph with a standby does not end with the connection of the client:
// this coroutine waits for its end and gives everything back.
coro hub_owner(g: i64) {
    let e: i64 = 0
    let l: *Link = 0
    let end: i64 = 0
    while __mem_load(g + 72) < 2 || __mem_load(g + 24) > __mem_load(g + 616) {
        mut e = __chan_recv_b(__mem_load(g + 248))
    }
    if __mem_load(g + 600) == 0 && __mem_load(g + 568) == 0 {
        mut e = hub_last(g, 0)
    }
    // the client may come back for the last lines
    mut l = link_new(4, 0, __mem_load(g + 248))
    mut end = __clock_ns() + g_group_wait * 1000000000
    while __mem_load(g + 600) + __mem_load(g + 672) == 0 && __clock_ns() < end {
        mut e = __chan_recv_b(__mem_load(g + 248))
        if __mem_load(g + 528) != 0 {
            mut end = __clock_ns() + g_group_wait * 1000000000
        }
        if __mem_load(g + 600) == 0 {
            mut e = stand_look(g, __clock_ns())
        }
    }
    mut e = link_drop(l)
    mut e = stand_close(g)
    while __mem_load(g + 24) + __mem_load(g + 624) > 0 {
        mut e = __chan_recv_b(__mem_load(g + 248))
    }
    mut e = run_free(__mem_load(g))
    mut e = hub_free(g)
}

// The graph is over and nothing works for it but the writer to the
// client: the last line.
fn hub_last(g: i64, peer: *Peer) (r: i64) {
    let c: i64 = __mem_load(g + 16)
    let j: i64 = __mem_load(g)
    let b = hub_scratch(g)
    let ms: i64 = (__clock_ns() - __mem_load(j + 40)) / 1000000
    let i: i64 = 0
    let n: i64 = 0
    if peer != 0 {
        mut r = log_peer(peer)
    }
    mut r = say("graph ")
    mut r = say_num(__mem_load(j))
    mut r = say(" of ")
    mut r = __os_write(2, j + 48, 12)
    if __mem_load(g + 80) != 0 {
        mut r = say(": ")
        if __mem_load(g + 88) != 0 {
            mut r = say(__mem_load(g + 88))
            mut r = say(": ")
        }
        mut r = say(__mem_load(g + 80))
    }
    mut r = say(", ")
    mut r = say_num(ms)
    mut r = say(" ms\n")
    mut r = buf_clear(b)
    if __mem_load(g + 80) == 0 {
        mut r = buf_str(b, "{\"status\":0")
    } else {
        mut r = buf_str(b, "{\"error\":")
        mut r = json_put_cstr(b, __mem_load(g + 80))
        if __mem_load(g + 88) != 0 {
            mut r = buf_str(b, ",\"host\":")
            mut r = json_put_cstr(b, __mem_load(g + 88))
        }
        if __mem_load(g + 272) == 1 {
            mut r = buf_str(b, ",\"reason\":\"time\"")
        }
        if __mem_load(j + 32) == 1 {
            mut r = buf_str(b, ",\"reason\":\"stopped\"")
        }
    }
    mut r = put_num(b, 0, "ms", ms)
    // what went over the edges between hosts
    mut r = buf_str(b, ",\"edges\":[")
    while i < __mem_load(g + 48) {
        let x: i64 = __mem_load(g + 56) + i * 128
        if __mem_load(x + 64) == 1 {
            if n > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = buf_byte(b, '{')
            mut r = put_num(b, 1, "edge", i)
            mut r = buf_str(b, ",\"name\":")
            mut r = json_put_cstr(b, __mem_load(x))
            mut r = put_num(b, 0, "values", __mem_load(x + 80))
            mut r = put_num(b, 0, "bytes", __mem_load(x + 88))
            mut r = buf_byte(b, '}')
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut r = buf_str(b, "]}")
    if __mem_load(g + 320) == 1 {
        mut r = hub_say(g, b)
        mut r = lines_last(g)
    } else {
        mut r = hub_line(g, b)
        mut r = http_chunk_end(c)
        mut r = writer_end(__mem_load(g + 144), 1)
    }
}

// === A part for another daemon ===

// The word NAME=VALUE of the query q as a string of its own, or 0.
fn query_find(q: [u8], name: string) (r: i64) {
    let i: i64 = 0
    let from: i64 = 0
    let n: i64 = buf_cstr_len(name)
    mut r = 0
    while i <= q.len {
        if at(q, i) == '&' || i == q.len {
            let w: [u8] = q[from..i]
            if w.len > n && r == 0 {
                if http_same(w.ptr, n, name) == 1 && w[n] == '=' {
                    let t: i64 = __malloc(w.len - n)
                    let k: i64 = query_word(w[n + 1..], t)
                    mut r = cat(t, 0, 0)
                    mut k = __release(t, w.len - n)
                }
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// POST /v1/programs/ID/part: start the part.  The graph, or 0 when the
// answer is an error.
fn part_request(c: i64, id: i64) (r: i64) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let path: i64 = program_path(id)
    let e: i64 = 0
    mut r = 0
    if q.len > 0 {
        mut q = q[1..]
    }
    let seconds: i64 = run_seconds(q)
    let args: i64 = run_args(q)
    let hosts: i64 = query_find(q, "hosts")
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else {
    if http_header_has(c, "upgrade", "dfvm-part") == 0 || hosts == 0 {
        mut e = refuse(c, 400, "this address is for other daemons (Upgrade: dfvm-part)")
    } else {
    if __mem_load(c + 200) == 0 {
        mut e = refuse(c, 403, "a part of a graph needs an encrypted connection (DAEMON.md)")
    } else {
    if seconds < 0 {
        mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
    } else {
    if args == 0 {
        mut e = refuse(c, 400, "more than 1000 arguments")
    } else {
    if g_nruns >= g_max_runs {
        mut e = refuse(c, 503, "as many programs run as this daemon allows")
    } else {
        mut r = hub_new(c, id, args, seconds)
        __mem_store(r + 152, 1)
        mut e = run_new(c, id)
        __mem_store(r, e)
        __mem_store(e + 128, r)
        mut e = http_last(c)
        __mem_store(r + 144, writer_new(r, 0, http_fd(c), 0, 0))
        __mem_store(__mem_load(r + 144) + 88, __mem_load(c + 200))
        mut e = buf_str(__mem_load(r + 144) + 8, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: dfvm-part\r\n\r\n")
        let part: i64 = hub_part_new(r, hosts, 1)
        if part_start(part) == 0 {
            // as an end of the part
            mut e = hub_head(__mem_load(r + 144) + 8, 81, 0, 127, 0)
            mut e = hub_over(r, 0, 0)
        }
    }
    }
    }
    }
    }
    }
    if hosts != 0 {
        mut e = cat_free(hosts)
    }
    if r == 0 && args != 0 {
        mut e = __release(args, __mem_load(args))
    }
    mut e = cat_free(path)
}

// The end of a part for another daemon, for the log.
fn part_last(g: i64, peer: *Peer) (r: i64) {
    let j: i64 = __mem_load(g)
    mut r = log_peer(peer)
    mut r = say("run ")
    mut r = say_num(__mem_load(j))
    mut r = say(" of ")
    mut r = __os_write(2, j + 48, 12)
    mut r = say(", part ")
    mut r = say(__mem_load(hub_part(g, 0) + 16))
    if __mem_load(g + 80) != 0 {
        mut r = say(": ")
        mut r = say(__mem_load(g + 80))
    }
    mut r = say(", ")
    mut r = say_num((__clock_ns() - __mem_load(j + 40)) / 1000000)
    mut r = say(" ms\n")
}

// Frames from the other daemon go to the part as they come.
coro part_up(g: i64) {
    let c: i64 = __mem_load(g + 16)
    let fd: i64 = http_fd(c)
    let w: i64 = __mem_load(hub_part(g, 0) + 40)
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        if buf_len(c + 8) > 0 && w != 0 {
            mut e = writer_add(w, buf_ptr(c + 8), buf_len(c + 8))
            mut e = buf_clear(c + 8)
        }
        mut e = link_reads(__mem_load(c + 208), 1)
        mut e = __io_wait(fd, 1)
        mut e = conn_recv(c)
        if e == 0 || e < 0 - 1 {
            mut go = 0
        }
    }
    if link_silent(__mem_load(c + 208)) == 1 {
        mut e = hub_over(g, "no sign of life from the other daemon", 0)
    } else {
        mut e = hub_over(g, "the other daemon went away", 0)
    }
    __mem_store(g + 264, 0)
    mut e = hub_wake(g)
}

// === Pages ===

// The part that waits for the page with the key at the end of the path p,
// or 0; 1 when another page has this part now, or had it a moment ago, or
// this daemon only follows the graph.
fn page_part(p: [u8]) (r: i64) {
    let g: i64 = g_graphs
    mut r = 0
    let fits: i64 = 0
    if p.len == 43 { mut fits = 1 }
    if p.len == 51 { mut fits = same(p[43..], "/program") }
    if fits == 1 {
        let key: [u8] = p[11..43]
        while g != 0 {
            let i: i64 = 0
            while i < __mem_load(g + 32) {
                let q: i64 = hub_part(g, i)
                if __mem_load(q + 24) == 3 && (__mem_load(q + 64) & 8) == 0 && __mem_load(g + 72) < 2 {
                    if hub_same(cs(q + 72), key) == 1 {
                        mut r = q
                        if (__mem_load(q + 64) & 16) != 0 || __mem_load(g + 432) == 1 {
                            mut r = 1
                        }
                        if __mem_load(q + 320) == 3 && __mem_load(q + 264) > 0 {
                            mut r = 1
                        }
                    }
                }
                mut i = i + 1
            }
            mut g = __mem_load(g + 8)
        }
    }
}

// GET /v1/graphs/KEY: the host and the arguments of the part that waits
// for a page.  With /program: the program.
fn page_about(c: i64, p: i64) (r: i64) {
    let g: i64 = __mem_load(p)
    if http_path(c).len > 43 {
        let path: i64 = program_text(g + 160)
        let s: [u8] = read_file(path)
        if s.len == 0 {
            mut r = refuse(c, 404, "this daemon has no text of the program")
        } else {
            mut r = http_respond(c, 200, "text/plain; charset=utf-8", s, 0)
            mut r = __release(s.ptr, s.len)
        }
        mut r = cat_free(path)
    } else {
        let b = http_scratch(c)
        let a: i64 = __mem_load(g + 128) + 16
        let n: i64 = 0
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"host\":")
        mut r = json_put_cstr(b, __mem_load(p + 256))
        if __mem_load(p + 248) != 0 {
            mut r = buf_str(b, ",\"group\":true")
        }
        if __mem_load(g + 320) == 1 {
            mut r = buf_str(b, ",\"standby\":")
            if __mem_load(g + 680) == 0 {
                mut r = buf_str(b, "null")
            } else {
                mut r = json_put_cstr(b, __mem_load(g + 680))
            }
        }
        mut r = buf_str(b, ",\"args\":[")
        while __mem_load(a) != 0 {
            if n > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = json_put_cstr(b, __mem_load(a))
            mut a = a + 8
            mut n = n + 1
        }
        mut r = buf_str(b, "],\"program\":")
        mut r = json_put_str(b, view([u8], g + 160, 64))
        mut r = buf_byte(b, '}')
        mut r = answer(c, 200, b)
    }
}

// The connection c becomes the link to the page: the part.
fn page_join(c: i64) (r: i64) {
    mut r = page_part(http_path(c))
    let g: i64 = __mem_load(r)
    let e: i64 = ws_accept(c)
    mut e = http_next(c)
    if __mem_load(r + 320) == 3 {
        // the writer of an earlier connection
        mut e = writer_free(__mem_load(r + 40))
    }
    mut e = buf_clear(r + 160)
    __mem_store(r + 40, writer_new(g, r, http_fd(c), c, 1))
    mut e = page_enter(r)
    __mem_store(r + 240, i64(link_new(2, http_fd(c), __mem_load(r + 40))))
    __mem_store(g + 24, __mem_load(g + 24) + 1)
    __mem_store(r + 264, __mem_load(r + 264) + 1)
    mut e = writer_wake(__mem_load(r + 40))
}

// The page of the part p does not send any more; said is 1 when it has
// closed the connection itself.
fn page_left(p: i64, said: i64) (r: i64) {
    let bits: i64 = __mem_load(p + 64)
    mut r = 0
    if __mem_load(p + 320) == 3 && __mem_load(__mem_load(p) + 72) < 2 && (bits & 24) != 16 {
        // it was sent away, or has ended
        mut bits = 8
    }
    if __mem_load(p + 320) == 3 && said == 0 && (bits & 8) == 0 && __mem_load(__mem_load(p) + 72) < 2 {
        mut r = page_away(p)
        mut bits = 8
    }
    if (bits & 8) == 0 {
        if link_silent(__mem_load(p + 240)) == 1 {
            mut r = part_lost(p, "no sign of life from the page", 0)
        } else {
            mut r = part_lost(p, "the page went away", 0)
        }
    }
    mut r = writer_end(__mem_load(p + 40), 2)
}

// Tell the page at the connection c that it is over, and why (a text and
// the host, or 0).  l is the link of the page while somebody reads from
// the connection, else 0.  The page may be sending at this moment, and a
// connection that is closed with bytes on their way to it can take what
// was just sent with it: the page would not learn why.  So the one who
// reads goes on, drops what comes (page_take), and closes the connection
// when the page has answered or two seconds have passed (link_tick).
// Nothing else waits for the page.
fn page_bye(c: i64, l: i64, good: i64, host: i64, why: string) (r: i64) {
    let b: i64 = __alloca(32)
    let n: i64 = 0
    mut r = buf_init(b, 256)
    if good == 1 {
        // 1000: all is well
        mut r = buf_byte(b, 3)
        mut r = buf_byte(b, 232)
    } else {
        // 4000: it failed, 4001: the page may come again; a reason has at
        // most 123 bytes
        mut r = buf_byte(b, 15)
        mut r = buf_byte(b, 160 + good / 2)
        if host != 0 {
            mut r = buf_str(b, host)
            mut r = buf_str(b, ": ")
        }
        mut r = buf_str(b, why)
        if buf_len(b) > 125 {
            mut n = utf8_whole(view([u8], buf_ptr(b) + 2, 123))
            if n < 0 {
                mut n = 0
            }
            mut r = buf_cut(b, n + 2)
        }
    }
    mut r = ws_put(c + 32, 8, buf_view(b))
    mut r = conn_send(c)
    mut r = buf_free(b)
    if l == 0 {
        mut r = proc_shutdown(http_fd(c))
    } else {
        mut r = link_bye(l)
    }
}

// The messages of the page of the part p that are whole, from its
// connection c: 1, or 0 when the page is done with it.  g_page_said is 1
// when it has said so.
let g_page_said: i64 = 0
fn page_take(c: i64, p: i64) (r: i64) {
    let kind: i64 = ws_take(c + 8, 268435456)
    let b: i64 = p + 160
    let e: i64 = 0
    // after the page was told that it is over, only its answer counts
    let bye: i64 = link_said_bye(__mem_load(p + 240))
    mut g_page_said = 0
    mut r = 1
    while kind > 0 && r == 1 {
        let m: [u8] = view([u8], buf_ptr(c + 8) + g_ws_at, g_ws_len)
        if kind == 2 && bye == 0 {
            mut e = buf_add(b, m)
            mut e = hub_frames(p, b)
        }
        if kind == 9 && bye == 0 {
            mut e = ws_put(c + 32, 10, m)
            mut e = writer_wake(__mem_load(p + 40))
        }
        if kind == 8 {
            mut r = 0
            mut g_page_said = 1
            if m.len >= 2 {
                if m[0] == 15 && m[1] == 162 {
                    // 4002: it has heard nothing for a while and will come
                    // again
                    mut g_page_said = 0
                }
            }
        }
        mut e = ws_drop(c + 8)
        mut kind = ws_take(c + 8, 268435456)
    }
    if kind < 0 {
        mut r = 0
    }
    if bye == 1 {
        mut g_page_said = 0
    }
}
