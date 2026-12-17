// lib/graph.al: runs a graph of coroutines, on one host or as one part of
// a graph that several hosts run together.
//
//   import "lib/graph.al"
//
//   coro rows(out: chan<i64>, n: i64) { ... __chan_send_b(out, y) ... }
//   coro compute(rows: chan<i64>, done: chan<msg>) { for y in rows { ... } }
//   coro draw(done: chan<msg>) { for m in done { ...  msg_free(m) } }
//
//   graph main {
//       jobs = chan<i64>(8)
//       rows(480) |> jobs |> @left/compute[4] |> @page/draw
//       ...
//   }
//
// The compiler makes the function main from the block graph (SYNTAX.md,
// "Graphs of coroutines"): it describes the edges and nodes with the first
// functions below and starts the nodes with graph_start.
//
// A node finishes when its coroutine ends.  An edge ends when all nodes
// that write it have finished: its readers get what is left, and their
// loops end.  When all nodes that read an edge have finished, what comes
// is dropped, and __chan_send_b gives -1.  The graph ends with its last
// node.
//
// For the program: graph_arg(i) and graph_num(i, d) are the arguments of
// the graph, graph_copy() in the arguments of a node is the number of the
// copy, and graph_fail(text) stops the whole graph.
//
// Groups.  A node @HOST[]/NODE runs on every host of a group, and the
// hosts of a group may come and go while the graph runs.  Each value of
// the one edge that such a node reads is a piece of work: what the node
// sends before it asks for the next value belongs to it.  The daemon keeps
// the value until this work is done, and gives it to another host when
// the first one is lost, so every result comes once.  A node on a group
// must not keep anything from one value for the next one, and when it
// sends something before the first value or after the last one, the graph
// fails.  graph_copy() counts the copies of each host, and graph_place()
// says which host of the group this is.
//
// Parts.  Started by its user, a program runs every node itself, whatever
// host it is for.  A daemon or a page (dfvm/daemon/DAEMON.md, "Graphs")
// starts it with the name part:HOST or part:HOST+HOST..., and then it runs
// the nodes of these hosts only; part:HOST[K] is number K of the hosts of a
// group.  Descriptor 0 is its link to the daemon,
// and the edges that have an end on another host go through it as frames:
//
//   4 bytes  length of the payload
//   1 byte   kind, a letter
//   1 byte   0
//   2 bytes  edge
//   4 bytes  count
//   4 bytes  0
//   ...      payload
//
// all numbers with the lowest byte first.  To the daemon:
//
//   G   the description of the graph, as JSON
//   R   the nodes here are ready to run; the payload has 8 bytes for each
//       edge, how many of them read it
//   D   count values that nodes here have sent
//   E   no more of them come
//   C   count more values may come: the nodes here have taken as many
//   K   the nodes here that read have finished
//   B   count values that came too late, for other readers
//   F   no more of these come
//   Z   the part has finished
//   V   one value of this edge is done; the payload is the number of the
//       value, 8 bytes, and for each of the count results the number of
//       its edge, 8 bytes, and the result as in D
//
// and from it:
//
//   S   all parts are ready: run; the payload has 8 bytes for each edge,
//       how many values may be here that the nodes have not taken yet
//   D   count values for the nodes here that read
//   E   no more of them come
//   C   count more values may be sent
//   K   nobody reads this edge any more
//
// The payload of D and B are the values: 8 bytes each, or for messages 4
// bytes length, 4 bytes 0, and the bytes with zeros up to a multiple of 8.
//
// The part of a host of a group sends G, R, V, K, E and Z only.  The
// values that come for an edge are counted from 0: this is their number
// in V, which takes the place of C too.
//
// Import it as import "lib/graph.al" (it imports lib/msg.al and
// lib/buf.al).

import "lib/buf.al"
import "lib/msg.al"

let g_gr_name: string = 0      // the name of the graph
let g_gr_argc: i64 = 0
let g_gr_argv: i64 = 0
let g_gr_part: i64 = 0      // the hosts of this part, "left+right", or 0:
                            // all hosts are here
let g_gr_edge: i64 = 0      // the edges, 128 bytes each:
                            //   +0 name, +8 type, +16 size, +24 1 for msg
                            //   +32 writers here, +40 readers here
                            //   +48 1 when others write it, +56 read it
                            //   +64 the channel that nodes here read
                            //   +72 the channel that nodes here write
                            //   +80 what came in, for graph_receiver
                            //   +88 how much may go out, for graph_sender
                            //   +96 1 when the readers here have finished
                            //   +104 1 when the daemon is to hear of it,
                            //   +2 when the writers here have finished
                            //   and it does not know it otherwise
                            //   +112 how many values may be here at once
                            //   +120 how many have come for a group
let g_gr_edges: i64 = 0
let g_gr_node: i64 = 0      // the nodes, 64 bytes each:
                            //   +0 name, +8 host, +16 copies, 0: one per
                            //   processor, +24 copies here, +32 started
                            //   +40 and +48 the ports read and written
                            //   +56 1 on a group of hosts
let g_gr_nodes: i64 = 0
let g_gr_port: i64 = 0      // 16 bytes each: the edge, the next port
let g_gr_ports: i64 = 1
let g_gr_co: i64 = 0        // the copies that were started, 16 bytes each:
let g_gr_cos: i64 = 0       //   the coroutine, its node
let g_gr_room: i64 = 0      //   and how many fit
let g_gr_q: i64 = 0         // the scheduler
let g_gr_workers: i64 = 0   // how many threads; 0: as many as make sense
let g_gr_left: i64 = 0      // coroutines that graph_ends waits for
let g_gr_end: i64 = 0       // the channel that gets the finished ones
let g_gr_out: i64 = 0       // the channel of the frames to the daemon
let g_gr_in: i64 = 0        // the buffer of what comes from it
let g_gr_run: i64 = 0       // 1 when the daemon has said S
let g_gr_busy: i64 = 0      // 1 while the scheduler runs (on a page)
let g_gr_keep: i64 = 0      // 1 when the page sends values later
let g_gr_show: i64 = 0      // 1 to print the description (--graph)
let g_gr_group: i64 = 0     // 1 when this part is a host of a group
let g_gr_work: i64 = 0      // the record of the copy that starts, for
                            // graph_reads and graph_writes: see
                            // graph_worker

// --- for the program -------------------------------------------------------

// Stop the whole graph: the text goes to the error output, and the part
// ends with status 1.
fn graph_fail(text: string) (r: i64) {
    let b: i64 = __malloc(24)
    let e: i64 = buf_init(b, 256)
    mut e = buf_str(b, "graph ")
    if g_gr_name != 0 { mut e = buf_str(b, g_gr_name) }
    mut e = buf_str(b, ": ")
    mut e = buf_str(b, text)
    mut e = buf_byte(b, 10)
    mut e = __os_write(2, buf_ptr(b), buf_len(b))
    mut r = __os_exit(1)
}

// Argument i of the graph, counted from 0, or 0 when there is none.
fn graph_arg(i: i64) (r: i64) {
    mut r = 0
    if i >= 0 && i + 1 < g_gr_argc { mut r = __mem_load(g_gr_argv + (i + 1) * 8) }
}

// Argument i as a whole number, or d when there is none.
fn graph_num(i: i64, d: i64) (r: i64) {
    let p: i64 = graph_arg(i)
    mut r = d
    if p != 0 {
        let k: i64 = 0
        let c: i64 = __byte_load(p, 0)
        mut r = 0
        if c == 45 { mut k = 1 }
        mut c = __byte_load(p, k)
        if c == 0 { let e: i64 = graph_fail("an argument is no number") }
        while c != 0 {
            if c < 48 || c > 57 { let e: i64 = graph_fail("an argument is no number") }
            mut r = r * 10 + c - 48
            mut k = k + 1
            mut c = __byte_load(p, k)
        }
        if __byte_load(p, 0) == 45 { mut r = 0 - r }
    }
}

// In the arguments of a node: the number of the copy that starts, from 0
// on each host.
let g_gr_copy: i64 = 0
fn graph_copy() (r: i64) {
    mut r = g_gr_copy
}

// Use n threads in this part.  Without it there are as many as there are
// nodes, but not more than processors.  In the block graph: let w: i64 =
// graph_threads(1).
fn graph_threads(n: i64) (r: i64) {
    mut g_gr_workers = n
    mut r = n
}

// On a page: the nodes may wait for values that functions of the page send
// later (see graph_go).  Without it a graph in which every node waits is
// an error.
fn graph_keep() (r: i64) {
    mut g_gr_keep = 1
    mut r = 1
}

// On a page: let the nodes run until every one waits or has finished.  A
// function that the page calls uses it after it has sent a value.  Gives
// how many coroutines have not finished.
fn graph_go() (r: i64) {
    mut r = 0
    if __target_os() == 3 && g_gr_q != 0 {
        mut r = __mem_load(g_gr_q)
        if g_gr_busy == 0 && (g_gr_part == 0 || g_gr_run == 1) {
            mut g_gr_busy = 1
            mut r = __sched_run(g_gr_q)
            mut g_gr_busy = 0
        }
    }
}

// --- the description, written by the compiler ------------------------------

fn graph_same(a: string, b: string) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while r == 1 && __byte_load(a, i) != 0 {
        if __byte_load(a, i) != __byte_load(b, i) { mut r = 0 }
        mut i = i + 1
    }
    if __byte_load(a, i) != __byte_load(b, i) { mut r = 0 }
}

// 1 when the string s starts with w.
fn graph_starts(s: i64, w: string) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while r == 1 && __byte_load(w, i) != 0 {
        if __byte_load(s, i) != __byte_load(w, i) { mut r = 0 }
        mut i = i + 1
    }
}

fn graph_begin(name: string, argc: i64, argv: i64) (r: i64) {
    mut g_gr_name = name
    mut g_gr_argc = argc
    mut g_gr_argv = argv
    mut g_gr_edge = __malloc(1024 * 128)
    mut g_gr_node = __malloc(1024 * 64)
    mut g_gr_port = __malloc(8192 * 16)
    mut r = msg_init()
    if argc > 0 {
        let first: i64 = __mem_load(argv)
        if graph_starts(first, "part:") == 1 { mut g_gr_part = first + 5 }
    }
    if argc > 1 {
        if graph_same(__mem_load(argv + 8), "--graph") == 1 {
            // the arguments of the graph stand behind it
            mut g_gr_show = 1
            mut g_gr_argc = argc - 1
            mut g_gr_argv = argv + 8
        }
    }
}

fn graph_edge(name: string, type: string, size: i64) (r: i64) {
    let e: i64 = g_gr_edge + g_gr_edges * 128
    __mem_store(e, name)
    __mem_store(e + 8, type)
    if size < 1 { mut r = graph_fail("the size of an edge is at least 1") }
    if size > 1048576 { mut r = graph_fail("the size of an edge is at most 1048576") }
    __mem_store(e + 16, size)
    __mem_store(e + 24, graph_same(type, "msg"))
    mut g_gr_edges = g_gr_edges + 1
    mut r = 0
}

fn graph_node(name: string, host: string, copies: i64) (r: i64) {
    let n: i64 = g_gr_node + g_gr_nodes * 64
    __mem_store(n, name)
    __mem_store(n + 8, host)
    if copies < 0 || copies > 4096 { mut r = graph_fail("a node has 1 to 4096 copies, or 0 for one per processor") }
    __mem_store(n + 16, copies)
    mut g_gr_nodes = g_gr_nodes + 1
    mut r = 0
}

// The host of node i is a group.
fn graph_group(i: i64) (r: i64) {
    __mem_store(g_gr_node + i * 64 + 56, 1)
    mut r = 0
}

// The edge e at the end of the list of ports at address a.
fn graph_port(a: i64, e: i64) (r: i64) {
    let p: i64 = g_gr_port + g_gr_ports * 16
    __mem_store(p, e)
    let at: i64 = a
    while __mem_load(at) != 0 { mut at = g_gr_port + __mem_load(at) * 16 + 8 }
    __mem_store(at, g_gr_ports)
    mut g_gr_ports = g_gr_ports + 1
    mut r = 0
}
fn graph_in(i: i64, e: i64) (r: i64) {
    mut r = graph_port(g_gr_node + i * 64 + 40, e)
}
fn graph_out(i: i64, e: i64) (r: i64) {
    mut r = graph_port(g_gr_node + i * 64 + 48, e)
}

// 1 when the host is one of this part.
fn graph_here(host: i64) (r: i64) {
    mut r = 0
    if g_gr_part == 0 {
        mut r = 1
    } else {
        let p: i64 = g_gr_part
        let more: i64 = 1
        while more == 1 {
            if graph_starts(p, host) == 1 {
                let c: i64 = __byte_load(p, buf_cstr_len(host))
                if c == 0 || c == 43 || c == 91 { mut r = 1 }
            }
            while __byte_load(p, 0) != 0 && __byte_load(p, 0) != 43 { mut p = p + 1 }
            if __byte_load(p, 0) == 0 { mut more = 0 }
            mut p = p + 1
        }
    }
}

// For the program: which host of its group this is, counted from 0 in the
// order in which the graph was started with them; 0 without a group.
fn graph_place() (r: i64) {
    let p: i64 = g_gr_part
    mut r = 0
    if p != 0 {
        while __byte_load(p, 0) != 0 && __byte_load(p, 0) != 91 { mut p = p + 1 }
        if __byte_load(p, 0) == 91 {
            mut p = p + 1
            while __byte_load(p, 0) >= 48 && __byte_load(p, 0) <= 57 {
                mut r = r * 10 + __byte_load(p, 0) - 48
                mut p = p + 1
            }
        }
    }
}

fn graph_json_ports(b: i64, p: i64) (r: i64) {
    let n: i64 = 0
    while p != 0 {
        if n > 0 { mut r = buf_byte(b, 44) }
        mut r = buf_num(b, __mem_load(g_gr_port + p * 16))
        mut p = __mem_load(g_gr_port + p * 16 + 8)
        mut n = n + 1
    }
    mut r = n
}

// The description of the graph as JSON in the buffer b.
fn graph_json(b: i64) (r: i64) {
    let i: i64 = 0
    mut r = buf_str(b, "{\"graph\":\"")
    mut r = buf_str(b, g_gr_name)
    // the version of the frames; a daemon refuses another one
    mut r = buf_str(b, "\",\"version\":2,\"edges\":[")
    while i < g_gr_edges {
        let e: i64 = g_gr_edge + i * 128
        if i > 0 { mut r = buf_byte(b, 44) }
        mut r = buf_str(b, "{\"name\":\"")
        mut r = buf_str(b, __mem_load(e))
        mut r = buf_str(b, "\",\"type\":\"")
        mut r = buf_str(b, __mem_load(e + 8))
        mut r = buf_str(b, "\",\"size\":")
        mut r = buf_num(b, __mem_load(e + 16))
        mut r = buf_byte(b, 125)
        mut i = i + 1
    }
    mut r = buf_str(b, "],\"nodes\":[")
    mut i = 0
    while i < g_gr_nodes {
        let n: i64 = g_gr_node + i * 64
        if i > 0 { mut r = buf_byte(b, 44) }
        mut r = buf_str(b, "{\"name\":\"")
        mut r = buf_str(b, __mem_load(n))
        mut r = buf_str(b, "\",\"host\":\"")
        mut r = buf_str(b, __mem_load(n + 8))
        mut r = buf_str(b, "\",\"copies\":")
        mut r = buf_num(b, __mem_load(n + 16))
        if __mem_load(n + 56) == 1 { mut r = buf_str(b, ",\"group\":true") }
        mut r = buf_str(b, ",\"reads\":[")
        mut r = graph_json_ports(b, __mem_load(n + 40))
        mut r = buf_str(b, "],\"writes\":[")
        mut r = graph_json_ports(b, __mem_load(n + 48))
        mut r = buf_str(b, "]}")
        mut i = i + 1
    }
    mut r = buf_str(b, "]}")
}

// Write n bytes at address p to descriptor fd, waiting when it must.
fn graph_write(fd: i64, p: i64, n: i64) (r: i64) {
    let at: i64 = 0
    mut r = 0
    while at < n && r == 0 {
        let k: i64 = __os_write(fd, p + at, n - at)
        if k > 0 {
            mut at = at + k
        } else {
            if graph_again(k) == 0 { mut r = 0 - 1 }
        }
    }
}

// The whole description is there: decide what runs here, and make the
// channels.
fn graph_link() (r: i64) {
    let i: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    let p: i64 = 0
    let copies: i64 = 0
    if g_gr_show == 1 {
        let b: i64 = __malloc(24)
        mut r = buf_init(b, 4096)
        mut r = graph_json(b)
        mut r = buf_byte(b, 10)
        mut r = graph_write(1, buf_ptr(b), buf_len(b))
        mut r = __os_exit(0)
    }
    while i < g_gr_nodes {
        mut n = g_gr_node + i * 64
        mut copies = 0
        if graph_here(__mem_load(n + 8)) == 1 {
            mut copies = __mem_load(n + 16)
            if copies == 0 { mut copies = __cpu_count() }
            if copies < 1 { mut copies = 1 }
            if __mem_load(n + 56) == 1 && g_gr_part != 0 { mut g_gr_group = 1 }
        }
        __mem_store(n + 24, copies)
        mut g_gr_left = g_gr_left + copies
        let way: i64 = 0
        while way < 2 {
            mut p = __mem_load(n + 48 - way * 8)
            while p != 0 {
                mut e = g_gr_edge + __mem_load(g_gr_port + p * 16) * 128
                __mem_store(e + 32 + way * 8, __mem_load(e + 32 + way * 8) + copies)
                if copies == 0 { __mem_store(e + 48 + way * 8, 1) }
                mut p = __mem_load(g_gr_port + p * 16 + 8)
            }
            mut way = way + 1
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_gr_edges {
        mut e = g_gr_edge + i * 128
        let size: i64 = __mem_load(e + 16)
        if g_gr_group == 1 {
            // all edges go through the daemon, which has at most so many
            // values in work here
            if __mem_load(e + 40) > 0 { __mem_store(e + 64, __chan_create(size + __mem_load(e + 40))) }
        }
        if g_gr_group == 1 { mut size = 0 }
        if __mem_load(e + 48) + __mem_load(e + 56) == 0 && size > 0 {
            __mem_store(e + 64, __chan_create(size))
            __mem_store(e + 72, __mem_load(e + 64))
        } else {
            if __mem_load(e + 32) > 0 && size > 0 {
                __mem_store(e + 72, __chan_create(size))
                __mem_store(e + 88, __chan_create(size))
            }
            if __mem_load(e + 40) > 0 && size > 0 {
                __mem_store(e + 64, __chan_create(size))
                __mem_store(e + 80, __chan_create(size))
            }
        }
        mut i = i + 1
    }
    mut g_gr_q = __sched_create()
    mut g_gr_room = g_gr_left + 8
    mut g_gr_co = __malloc(g_gr_room * 16)
    if g_gr_part != 0 {
        mut g_gr_in = __malloc(24)
        mut r = buf_init(g_gr_in, 131072)
        let b: i64 = __malloc(24)
        mut r = buf_init(b, 4096)
        mut r = buf_room(b, 16)
        mut r = graph_head(buf_ptr(b), 71, 0, 0, 0)
        __mem_store(b + 8, 16)
        mut r = graph_json(b)
        mut r = graph_head(buf_ptr(b), 71, 0, 0, buf_len(b) - 16)
        mut r = graph_write(0, buf_ptr(b), buf_len(b))
        if r != 0 { mut r = graph_lost() }
        mut r = buf_free(b)
    }
    mut r = 0
}

// The channels of the edge e for a node here.  On a host of a group they
// are those of the copy alone.
fn graph_reads(e: i64) (r: i64) {
    mut r = __mem_load(g_gr_edge + e * 128 + 64)
    if g_gr_group == 1 { mut r = __mem_load(g_gr_work + 8) }
}
fn graph_writes(e: i64) (r: i64) {
    mut r = __mem_load(g_gr_edge + e * 128 + 72)
    if g_gr_group == 1 {
        let p: i64 = g_gr_work + 64
        while __mem_load(p) != e { mut p = p + 16 }
        mut r = __mem_load(p + 8)
    }
}

// 1 while copies of node i are to be started here.
fn graph_more(i: i64) (r: i64) {
    let n: i64 = g_gr_node + i * 64
    mut r = 0
    mut g_gr_copy = __mem_load(n + 32)
    if __mem_load(n + 32) < __mem_load(n + 24) {
        mut r = 1
        if g_gr_group == 1 { mut g_gr_work = graph_work(n) }
    }
}

// The coroutine c is the next copy of node i.
fn graph_start(i: i64, c: i64) (r: i64) {
    let n: i64 = g_gr_node + i * 64
    if c == 0 { mut r = graph_fail("a node cannot start: not enough memory, or too many arguments") }
    if g_gr_group == 1 {
        __mem_store(g_gr_work, c)
        mut c = __coro_create(graph_worker, g_gr_work)
        if c == 0 { mut r = graph_fail("not enough memory") }
    }
    __mem_store(n + 32, __mem_load(n + 32) + 1)
    __mem_store(g_gr_co + g_gr_cos * 16, c)
    __mem_store(g_gr_co + g_gr_cos * 16 + 8, i)
    mut g_gr_cos = g_gr_cos + 1
    __sched_spawn(g_gr_q, c)
    mut r = 0
}

// A coroutine of this library.
fn graph_help(c: i64) (r: i64) {
    if c == 0 { mut r = graph_fail("not enough memory") }
    __sched_spawn(g_gr_q, c)
    mut r = 0
}

// The nodes are there: run them.
fn graph_run() (r: i64) {
    let i: i64 = 0
    let e: i64 = 0
    let web: i64 = 0
    if __target_os() == 3 { mut web = 1 }
    mut g_gr_end = __chan_create(g_gr_left + g_gr_edges * 2 + 8)
    // the scheduler sends every coroutine that has finished there
    __mem_store(g_gr_q + 2288, g_gr_end)
    if g_gr_part != 0 {
        mut g_gr_out = __chan_create(64)
        while i < g_gr_edges {
            mut e = g_gr_edge + i * 128
            if __mem_load(e + 48) + __mem_load(e + 56) > 0 && g_gr_group == 0 {
                if __mem_load(e + 32) > 0 {
                    mut r = graph_help(__coro_create(graph_sender, i))
                    mut g_gr_left = g_gr_left + 1
                }
                if __mem_load(e + 40) > 0 {
                    mut r = graph_help(__coro_create(graph_receiver, i))
                    mut g_gr_left = g_gr_left + 1
                }
            }
            mut i = i + 1
        }
        mut r = graph_help(__coro_create(graph_writer))
        let h: i64 = __malloc(16 + g_gr_edges * 8)
        mut r = graph_head(h, 82, 0, 0, g_gr_edges * 8)
        mut i = 0
        while i < g_gr_edges {
            __mem_store(h + 16 + i * 8, __mem_load(g_gr_edge + i * 128 + 40))
            mut i = i + 1
        }
        mut r = graph_write(0, h, 16 + g_gr_edges * 8)
        if r != 0 { mut r = graph_lost() }
        mut r = __release(h, 16 + g_gr_edges * 8)
        if web == 0 {
            // what comes before S waits for the nodes in the channels
            while g_gr_run == 0 { mut r = graph_read() }
            mut r = __fcntl_set_nonblock(0)
            mut r = graph_help(__coro_create(graph_reader))
        }
    }
    mut r = graph_help(__coro_create(graph_ends))
    if web == 1 {
        mut i = graph_go()
        mut r = 0
        if i > 0 && g_gr_part == 0 && g_gr_keep == 0 {
            mut r = graph_fail("every node waits for a value, and none will come")
        }
    } else {
        let w: i64 = g_gr_workers
        if w <= 0 {
            mut w = __cpu_count()
            // the link to the daemon is not to wait for nodes that compute
            if g_gr_part != 0 { mut w = w + 1 }
            if w > g_gr_cos + 1 { mut w = g_gr_cos + 1 }
            if w < 1 { mut w = 1 }
            if w > 64 { mut w = 64 }
        }
        __sched_set_workers(g_gr_q, w)
        __sched_run(g_gr_q)
        mut r = 0
    }
}

// --- the end of nodes and edges --------------------------------------------

// No node here writes the edge e any more, or reads it.
fn graph_no_writer(e: i64) (r: i64) {
    if g_gr_group == 1 {
        __mem_store(e + 104, __mem_load(e + 104) | 2)
        mut r = 0
    } else {
        mut r = __chan_close(__mem_load(e + 72))
    }
}
fn graph_no_reader(e: i64) (r: i64) {
    let c: i64 = __mem_load(e + 64)
    let v: i64 = 0
    if __mem_load(e + 80) != 0 || g_gr_group == 1 {
        // graph_receiver gives back what is left; the daemon has a copy
        // of what it gave to a host of a group
        __atomic_store(e + 96, 1)
        __mem_store(e + 104, __mem_load(e + 104) | 1)
        mut r = __chan_close(c)
    } else {
        mut r = __chan_close(c)
        while __chan_len(c) > 0 {
            mut v = __chan_recv(c)
            if __mem_load(e + 24) == 1 { mut r = msg_free(v) }
        }
    }
    mut r = 0
}

// The coroutine c has finished.
fn graph_ended(c: i64) (r: i64) {
    let i: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    while i < g_gr_cos {
        if __mem_load(g_gr_co + i * 16) == c {
            let n: i64 = g_gr_node + __mem_load(g_gr_co + i * 16 + 8) * 64
            while way < 2 {
                mut p = __mem_load(n + 48 - way * 8)
                while p != 0 {
                    mut e = g_gr_edge + __mem_load(g_gr_port + p * 16) * 128
                    __mem_store(e + 32 + way * 8, __mem_load(e + 32 + way * 8) - 1)
                    if __mem_load(e + 32 + way * 8) == 0 {
                        if way == 0 { mut r = graph_no_writer(e) } else { mut r = graph_no_reader(e) }
                    }
                    mut p = __mem_load(g_gr_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            mut i = g_gr_cos
        }
        mut i = i + 1
    }
    mut g_gr_left = g_gr_left - 1
    mut r = 0
}

// A frame for an edge whose readers or writers have finished without the
// daemon knowing it, or 0.
fn graph_to_tell() (r: msg) {
    let i: i64 = 0
    mut r = 0
    while i < g_gr_edges && r == 0 {
        let e: i64 = g_gr_edge + i * 128
        let k: i64 = __mem_load(e + 104)
        if (k & 1) == 1 {
            __mem_store(e + 104, k - 1)
            mut r = graph_frame(75, i, 0, 0)
        } else {
            if k == 2 {
                __mem_store(e + 104, 0)
                mut r = graph_frame(69, i, 0, 0)
            }
        }
        mut i = i + 1
    }
}

// Waits for the coroutines to finish, and ends the edges.
coro graph_ends() {
    let e: msg = 0
    let s: i64 = 0
    while g_gr_left > 0 {
        if __chan_wait_recv(g_gr_end) == 1 {
            mut s = graph_ended(__chan_recv(g_gr_end))
            mut e = graph_to_tell()
            while e != 0 {
                mut s = __chan_send_b(g_gr_out, e)
                mut e = graph_to_tell()
            }
        }
    }
    if g_gr_part != 0 {
        mut s = __chan_send_b(g_gr_out, graph_frame(90, 0, 0, 0))
        mut s = __chan_close(g_gr_out)
    }
}

// --- nodes on a group of hosts ---------------------------------------------
//
// Every copy has channels of its own, and a coroutine here, graph_worker,
// runs it: it gives the copy one value, lets it run until it asks for the
// next one, and sends what it has sent meanwhile in one frame.  The
// record of a copy:
//   +0   the coroutine of the copy
//   +8   the channel that it reads
//   +16  the edge that it reads, a number
//   +24  the number of the value that it works on, -1: none
//   +32  a buffer: the results so far
//   +56  how many there are
//   +64  16 bytes for each edge that it writes: its number, the channel;
//        then -1

fn graph_work(n: i64) (r: i64) {
    let p: i64 = __mem_load(n + 48)
    let k: i64 = 0
    while p != 0 {
        mut k = k + 1
        mut p = __mem_load(g_gr_port + p * 16 + 8)
    }
    mut r = __malloc(80 + k * 16)
    if r == 0 { let s: i64 = graph_fail("not enough memory") }
    __mem_store(r + 8, __chan_create(1))
    __mem_store(r + 16, __mem_load(g_gr_port + __mem_load(n + 40) * 16))
    __mem_store(r + 24, 0 - 1)
    __mem_store(r + 56, 0)
    if buf_init(r + 32, 256) == 0 { let s: i64 = graph_fail("not enough memory") }
    let at: i64 = r + 64
    mut p = __mem_load(n + 48)
    while p != 0 {
        __mem_store(at, __mem_load(g_gr_port + p * 16))
        __mem_store(at + 8, __chan_create(16))
        mut at = at + 16
        mut p = __mem_load(g_gr_port + p * 16 + 8)
    }
    __mem_store(at, 0 - 1)
}

// What the copy w has sent goes behind its results.  Nobody may read an
// edge any more: then the copy hears that when it sends the next time.
fn graph_results(w: i64) (r: i64) {
    let at: i64 = w + 64
    let b: i64 = w + 32
    mut r = 0
    while __mem_load(at) >= 0 {
        let e: i64 = g_gr_edge + __mem_load(at) * 128
        let c: i64 = __mem_load(at + 8)
        while __chan_len(c) > 0 {
            let v: i64 = __chan_recv(c)
            let n: i64 = 8
            if __mem_load(w + 24) < 0 {
                mut r = graph_fail("a node on a group of hosts may send only while it works on a value")
            }
            if __mem_load(e + 24) == 1 { mut n = graph_item_size(msg_len(v)) }
            if buf_len(b) + n > 268430000 { mut r = graph_fail("the results of one value are too large") }
            if buf_room(b, 8 + n) == 0 { mut r = graph_fail("not enough memory") }
            let p: i64 = buf_ptr(b) + buf_len(b)
            __mem_store(p, __mem_load(at))
            if __mem_load(e + 24) == 1 { mut r = graph_item_put(p + 8, v) } else { __mem_store(p + 8, v) }
            __mem_store(b + 8, buf_len(b) + 8 + n)
            __mem_store(w + 56, __mem_load(w + 56) + 1)
        }
        if __atomic_load(e + 88) == 1 { mut r = __chan_close(c) }
        mut at = at + 16
    }
    mut r = 0
}

// The value that the copy w had is done: the frame that says so.
fn graph_done(w: i64) (r: msg) {
    let b: i64 = w + 32
    mut r = graph_frame(86, __mem_load(w + 16), __mem_load(w + 56), 8 + buf_len(b))
    __mem_store(r + 32, __mem_load(w + 24))
    let s: i64 = msg_move(r + 40, buf_ptr(b), buf_len(b))
    mut s = buf_clear(b)
    __mem_store(w + 24, 0 - 1)
    __mem_store(w + 56, 0)
}

coro graph_worker(w: i64) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let c: i64 = __mem_load(w)
    let in_c: i64 = __mem_load(w + 8)
    let tasks: i64 = __mem_load(g_gr_edge + __mem_load(w + 16) * 128 + 64)
    let s: i64 = 0
    let t: i64 = 0
    let why: i64 = 0
    let open: i64 = 1
    while __coro_done(c) == 0 {
        mut s = __coro_resume(c)
        mut s = graph_results(w)
        mut why = __mem_load(c + 32)
        if __coro_done(c) == 0 {
            if why == 2 && __mem_load(c + 40) == in_c && __chan_len(in_c) == 0 {
                // it asks for the next value
                if __mem_load(w + 24) >= 0 { mut s = __chan_send_b(g_gr_out, graph_done(w)) }
                mut t = 0
                while t == 0 && open == 1 {
                    // another copy may take the value that was there
                    if __chan_wait_recv(tasks) == 1 { mut t = __chan_recv(tasks) } else { mut open = 0 }
                }
                if t != 0 {
                    __mem_store(w + 24, __mem_load(t + 16))
                    mut s = __chan_send(in_c, __mem_load(t + 24))
                    mut s = msg_free(t)
                } else {
                    mut s = __chan_close(in_c)
                }
            } else {
                if why != 1 || graph_mine(w, __mem_load(c + 40)) == 0 {
                    // it waits for something else, or lets others run
                    __mem_store(me + 32, why)
                    __mem_store(me + 40, __mem_load(c + 40))
                    yield 0
                    __mem_store(me + 32, 0)
                    __mem_store(me + 40, 0)
                }
            }
        }
    }
    if __mem_load(w + 24) >= 0 { mut s = __chan_send_b(g_gr_out, graph_done(w)) }
}

// 1 when c is a channel of an edge that the copy w writes.
fn graph_mine(w: i64, c: i64) (r: i64) {
    let at: i64 = w + 64
    mut r = 0
    while __mem_load(at) >= 0 {
        if __mem_load(at + 8) == c { mut r = 1 }
        mut at = at + 16
    }
}

// --- nodes that are functions ----------------------------------------------

// NODE |> f |> NODE, where f takes a value and gives one.
coro graph_map(from: chan<i64>, to: chan<i64>, f: i64) {
    let open: i64 = 1
    for v in from {
        if open == 1 {
            if __chan_send_b(to, __call_fn(f, v)) != 1 { mut open = 0 }
        }
    }
}

// NODE |> f: call f for every value.
coro graph_each(from: chan<i64>, f: i64) {
    let x: i64 = 0
    for v in from { mut x = __call_fn(f, v) }
}

// --- the link to the daemon ------------------------------------------------

fn graph_again(n: i64) (r: i64) {
    mut r = 0
    if n == 0 - 4 { mut r = 1 }
    if __target_os() == 1 {
        if n == 0 - 11 { mut r = 1 }
    } else {
        if n == 0 - 35 { mut r = 1 }
    }
}

fn graph_lost() (r: i64) {
    mut r = graph_fail("the connection to the daemon is gone")
}

// The 16 bytes of a frame in front of its payload of len bytes.
fn graph_head(p: i64, kind: i64, e: i64, count: i64, len: i64) (r: i64) {
    __mem_store(p, len | (kind << 32) | (e << 48))
    __mem_store(p + 8, count)
    mut r = 0
}

// A frame with room for a payload of len bytes, as a message.
fn graph_frame(kind: i64, e: i64, count: i64, len: i64) (r: msg) {
    mut r = msg_new(16 + len)
    if r == 0 { let s: i64 = graph_fail("not enough memory") }
    let h: i64 = graph_head(r + 16, kind, e, count, len)
}

// How many bytes the message m takes in a frame, and put it there.
fn graph_item_size(n: i64) (r: i64) {
    mut r = 8 + (n + 7) / 8 * 8
}
fn graph_item_put(p: i64, m: msg) (r: i64) {
    let n: i64 = msg_len(m)
    __mem_store(p, n)
    if n % 8 != 0 { __mem_store(p + 8 + n / 8 * 8, 0) }
    let e: i64 = msg_move(p + 8, m + 16, n)
    mut e = msg_free(m)
    mut r = graph_item_size(n)
}

// A frame of the kind with values that wait in the channel c, at most max
// of them.
fn graph_batch(kind: i64, i: i64, c: i64, max: i64) (r: msg) {
    let n: i64 = __chan_len(c)
    let k: i64 = 0
    let p: i64 = 0
    if n > max { mut n = max }
    if __mem_load(g_gr_edge + i * 128 + 24) == 0 {
        if n > 8192 { mut n = 8192 }
        mut r = graph_frame(kind, i, n, n * 8)
        while k < n {
            __mem_store(r + 32 + k * 8, __chan_recv(c))
            mut k = k + 1
        }
    } else {
        // whole messages, up to about 256 KiB
        if n > 64 { mut n = 64 }
        let list: i64 = __alloca(512)
        let size: i64 = 0
        while k < n {
            mut p = __chan_recv(c)
            __mem_store(list + k * 8, p)
            mut size = size + graph_item_size(msg_len(p))
            mut k = k + 1
            if size >= 262144 { mut n = k }
        }
        mut r = graph_frame(kind, i, n, size)
        mut p = r + 32
        mut k = 0
        while k < n {
            mut p = p + graph_item_put(p, __mem_load(list + k * 8))
            mut k = k + 1
        }
    }
}

// One value as a frame.
fn graph_one(kind: i64, i: i64, v: i64) (r: msg) {
    if __mem_load(g_gr_edge + i * 128 + 24) == 0 {
        mut r = graph_frame(kind, i, 1, 8)
        __mem_store(r + 32, v)
    } else {
        mut r = graph_frame(kind, i, 1, graph_item_size(msg_len(v)))
        let n: i64 = graph_item_put(r + 32, v)
    }
}

// Sends the values that nodes here write to edge i, as many as may go.
coro graph_sender(i: i64) {
    let e: i64 = g_gr_edge + i * 128
    let c: i64 = __mem_load(e + 72)
    let more: i64 = __mem_load(e + 88)
    let may: i64 = 0
    let open: i64 = 1
    let s: i64 = 0
    let f: msg = 0
    while __chan_wait_recv(c) == 1 {
        while may == 0 && open == 1 {
            if __chan_wait_recv(more) == 1 {
                mut may = may + __chan_recv(more)
            } else {
                // nobody reads the edge any more
                mut open = 0
                mut s = __chan_close(c)
            }
        }
        if open == 1 {
            mut f = graph_batch(68, i, c, may)
            mut may = may - (__mem_load(f + 24) & 4294967295)
            mut s = __chan_send_b(g_gr_out, f)
        } else {
            mut s = __chan_recv(c)
            if __mem_load(e + 24) == 1 { mut s = msg_free(s) }
        }
    }
    mut s = __chan_send_b(g_gr_out, graph_frame(69, i, 0, 0))
}

// Passes the values that came for the nodes here on to them, and says how
// many more may come: as many as the nodes have taken.  So the daemon
// knows when all values of an edge are taken, and not before that does it
// end the edge on several hosts: a node may finish early and leave its
// values to the others.
coro graph_receiver(i: i64) (r: stream<i32>) {
    let e: i64 = g_gr_edge + i * 128
    let came: i64 = __mem_load(e + 80)
    let c: i64 = __mem_load(e + 64)
    let size: i64 = __mem_load(e + 112)
    let me: i64 = __coro_self()
    let passed: i64 = 0
    let told: i64 = 0
    let left: i64 = 0
    let s: i64 = 0
    let v: i64 = 0
    let open: i64 = 1
    while open == 1 {
        // one look at what is left decides all: a node may take a value
        // at any time
        mut left = __chan_len(c)
        mut v = passed - left - told
        if __atomic_load(e + 96) == 1 { mut v = 0 }
        if v > 0 && (left == 0 || v * 2 >= size) {
            mut s = __chan_send_b(g_gr_out, graph_frame(67, i, v, 0))
            mut told = told + v
        } else {
            if __chan_len(came) == 0 && left > 0 && __atomic_load(e + 96) == 0 {
                // wait until a node takes one
                __mem_store(me + 40, c)
                __mem_store(me + 32, 4)
                yield 0
                __mem_store(me + 32, 0)
            } else {
                if __chan_wait_recv(came) == 1 {
                    mut v = __chan_recv(came)
                    if __chan_send_b(c, v) == 1 {
                        mut passed = passed + 1
                    } else {
                        mut s = __chan_send_b(g_gr_out, graph_one(66, i, v))
                    }
                } else {
                    mut open = 0
                }
            }
        }
    }
    if __atomic_load(e + 96) == 1 {
        while __chan_len(c) > 0 {
            mut s = __chan_send_b(g_gr_out, graph_batch(66, i, c, 8192))
        }
        mut s = __chan_send_b(g_gr_out, graph_frame(70, i, 0, 0))
    } else {
        mut s = __chan_close(c)
    }
}

// Writes the frames, several small ones at once.
coro graph_writer() {
    let b: i64 = __malloc(24)
    let s: i64 = buf_init(b, 131072)
    let at: i64 = 0
    let k: i64 = 0
    while __chan_wait_recv(g_gr_out) == 1 {
        mut s = graph_gather(b)
        mut at = 0
        while at < buf_len(b) {
            mut k = __os_write(0, buf_ptr(b) + at, buf_len(b) - at)
            if k > 0 {
                mut at = at + k
            } else {
                if graph_again(k) == 1 { mut s = __io_wait(0, 4) } else { mut s = graph_lost() }
            }
        }
        mut s = buf_clear(b)
    }
    if __target_os() != 3 { mut s = __os_exit(0) }
}
fn graph_gather(b: i64) (r: i64) {
    while __chan_len(g_gr_out) > 0 && buf_len(b) < 65536 {
        let f: msg = __chan_recv(g_gr_out)
        mut r = buf_bytes(b, f + 16, msg_len(f))
        if r == 0 { mut r = graph_fail("not enough memory") }
        mut r = msg_free(f)
    }
    mut r = 0
}

// Read what is there from the daemon: -1 when nothing is.
fn graph_read() (r: i64) {
    mut r = buf_room(g_gr_in, 65536)
    if r == 0 { mut r = graph_fail("not enough memory") }
    let n: i64 = __os_read(0, buf_ptr(g_gr_in) + buf_len(g_gr_in), 65536)
    mut r = 0
    if n > 0 {
        __mem_store(g_gr_in + 8, buf_len(g_gr_in) + n)
        mut r = graph_frames()
    } else {
        if graph_again(n) == 1 { mut r = 0 - 1 } else { mut r = graph_lost() }
    }
}
coro graph_reader() {
    let s: i64 = 0
    while 1 == 1 {
        mut s = __io_wait(0, 1)
        mut s = graph_read()
    }
}

// Every whole frame in the buffer g_gr_in.
fn graph_frames() (r: i64) {
    let p: i64 = buf_ptr(g_gr_in)
    let n: i64 = buf_len(g_gr_in)
    let at: i64 = 0
    let len: i64 = 0
    let more: i64 = 1
    while more == 1 {
        mut more = 0
        if at + 16 <= n {
            mut len = __mem_load(p + at) & 4294967295
            if at + 16 + len <= n {
                mut r = graph_got(p + at, len)
                mut at = at + 16 + len
                mut more = 1
            }
        }
    }
    if at > 0 { mut r = buf_drop(g_gr_in, at) }
    mut r = 0
}

// The frame at address p with len bytes of payload.  The channels have
// room for all the daemon may send, so nothing here waits.
fn graph_got(p: i64, len: i64) (r: i64) {
    let h: i64 = __mem_load(p)
    let kind: i64 = (h >> 32) & 255
    let i: i64 = (h >> 48) & 65535
    let count: i64 = __mem_load(p + 8) & 4294967295
    let e: i64 = 0
    let bad: i64 = 0
    if kind == 83 {
        mut g_gr_run = 1
        if len != g_gr_edges * 8 { mut bad = 1 }
        while i < g_gr_edges && bad == 0 {
            __mem_store(g_gr_edge + i * 128 + 112, __mem_load(p + 16 + i * 8))
            mut i = i + 1
        }
    } else {
        if i >= g_gr_edges { mut bad = 1 } else { mut e = g_gr_edge + i * 128 }
    }
    if e != 0 {
        let came: i64 = __mem_load(e + 80)
        let more: i64 = __mem_load(e + 88)
        if g_gr_group == 1 {
            // the values go to graph_worker at once
            mut came = __mem_load(e + 64)
            mut more = 0
            if kind == 75 && __mem_load(e + 32) > 0 {
                __atomic_store(e + 88, 1)
                mut more = 1
            }
        }
        if kind == 68 || kind == 69 { if came == 0 { mut bad = 1 } }
        if kind == 67 || kind == 75 { if more == 0 { mut bad = 1 } }
        if kind < 67 || kind > 75 { mut bad = 1 }
        if bad == 0 {
            if kind == 68 { mut bad = graph_values(e, p + 16, len, count) }
            if kind == 69 { mut r = __chan_close(came) }
            if kind == 67 { if __chan_send(more, count) != 1 { mut bad = 1 } }
            if kind == 75 && g_gr_group == 0 { mut r = __chan_close(more) }
        }
    }
    if bad == 1 { mut r = graph_fail("the daemon sent something that does not fit this graph") }
    mut r = 0
}

// The count values at address p, len bytes, came for edge e: 0, or 1 when
// they are not right.
fn graph_values(e: i64, p: i64, len: i64, count: i64) (r: i64) {
    let k: i64 = 0
    let at: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    let s: i64 = 0
    mut r = 0
    while k < count && r == 0 {
        if at + 8 > len {
            mut r = 1
        } else {
            mut v = __mem_load(p + at)
            mut at = at + 8
            if __mem_load(e + 24) == 1 {
                mut n = v & 4294967295
                if at + n > len {
                    mut r = 1
                } else {
                    mut v = i64(msg_new(n))
                    if v == 0 { mut s = graph_fail("not enough memory") }
                    mut s = msg_move(v + 16, p + at, n)
                    mut at = at + (n + 7) / 8 * 8
                }
            }
            if r == 0 && g_gr_group == 0 {
                if __chan_send(__mem_load(e + 80), v) != 1 { mut r = 1 }
            }
            if r == 0 && g_gr_group == 1 {
                let t: msg = msg_new(16)
                if t == 0 { mut s = graph_fail("not enough memory") }
                __mem_store(t + 16, __mem_load(e + 120))
                __mem_store(t + 24, v)
                __mem_store(e + 120, __mem_load(e + 120) + 1)
                // the copies may have finished: the daemon knows it soon
                mut s = __chan_send(__mem_load(e + 64), t)
            }
        }
        mut k = k + 1
    }
}

// --- for web/graph.js ------------------------------------------------------

// Bytes from the daemon came.  Gives how many coroutines have not
// finished.
export fn graph_page_in(data: [u8]) (r: i64) {
    if g_gr_in == 0 {
        mut r = 0 - 1
    } else {
        mut r = buf_bytes(g_gr_in, data.ptr, data.len)
        if r == 0 { mut r = graph_fail("not enough memory") }
        mut r = graph_frames()
        mut r = graph_go()
    }
}
