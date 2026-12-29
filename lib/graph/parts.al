// lib/graph/parts.al: a file of lib/graph.al, which imports it: nodes
// that are functions, and the parts of the library: map, filter,
// reduce, scan, broadcast, merge, concat, split, route, delay, and
// functions run as one node.

// --- nodes that are functions ----------------------------------------------

// NODE |> f: call f for every value.  (A function that gives a value is
// the part map: NODE |> f |> NODE is NODE |> map(f) |> NODE.)
coro graph_each(from: chan<i64>, f: i64) {
    let x: i64 = 0
    for v in from { mut x = __call_fn(f, v) }
}

// --- the parts of the library ----------------------------------------------
//
// Nodes that every graph may use (SYNTAX.md, "Parts of a graph"):
//
//   source(URI)        the values of a file, a connection or the input
//   sink(URI)          prints the values, or writes them
//   map(F)             F(v) for each value v
//   filter(F)          the values for which F(v) is not 0
//   reduce(F, FIRST)   one value at the end: F(v, r) for each value
//   broadcast          every value to every edge it writes
//   merge              the values of all edges it reads, as they come
//   concat             all values of the first edge it reads, then of the
//                      second, and so on
//   split(F)           to its first edge when F(v) is not 0, else to its
//                      second
//   route(F)           to its edge number F(v); -1 drops the value
//
// The compiler writes graph_part(KIND, NODE, F, X) into the closure of such
// a node, which gives the coroutine of a copy.  A value is one word here,
// whatever its type: a number, the bits of a float, a message, an address,
// and for a struct or a slice the address of its copy on the heap, as the
// channel has it.  For those the compiler wraps F, so that F gets the
// struct and the part the word.  The parts take what an edge has with one
// call, up to 64 values, and hand it on with one call.

struct GraphPart {
    kind: i64,          // 1 source, 2 sink, 3 map, 4 filter, 5 reduce,
                        // 6 broadcast, 7 merge, 8 concat, 9 split, 10 route,
                        // 13 delay, 14 scan, 15 zip, 16 combine_latest,
                        // 17 join, 18 ticks, 19 window, 20 window_ms,
                        // 21 timeout, 22 debounce, 23 a function that
                        // gives a Result to two edges, 24 a run of map and
                        // filter
    node: i64,
    f: i64,             // the function or the closure
    x: i64,             // FIRST of reduce and scan (what scan has so far),
                        // the URI of a source or a sink
    nin: i64,
    nout: i64,
    ins: i64,           // the channels it reads, 8 bytes each
    outs: i64,          // those it writes
    dead: i64,          // for each of them 1 when nobody reads it any more
    count: i64,         // and how many values of this batch are for it
    open: i64,          // how many of them are read
    in_msg: i64,        // 1 when it reads messages
    out_msg: i64,       // 1 when it writes them
    in_box: i64,        // the bytes of a struct or a slice that it reads
    out_box: i64,       // and writes; 0: one word
    type: string,       // the type of the values of its first edge
    buf: i64,           // 64 values that came, and behind them 64 for
                        // every edge it writes
    done: i64,          // merge: every helper says here that it has ended
    helpers: i64,       // merge: its helpers, coroutines, 8 bytes each
    name: string,       // the name of its node, for what it says
    y: i64,             // more arguments: KB and N of join, the bytes of
    z: i64,             //   an element of the slice of a window and 1 when
                        //   it is an f32, V of timeout
    in2: i64,           // what a value of the second edge it reads is
                        //   (graph_box_of), and of the second it writes
    out2: i64,
    win: i64,           // window: the values of the window that it fills,
    wn: i64,            //   how many they are, and how many fit
    wcap: i64,
    failed: i64,        // 1 when the last call of F failed (graph_try)
    guard: i64,         // 1 when F runs under a guard (graph_try)
    mid: i64,           // the batches of its helpers (graph_batcher)
    bell: i64,          // a part of time: the socket it waits on for a
    ring: i64,          //   batch or the time, and the one its helper
                        //   rings; 0 for none
    memo: i64,          // the record of its node when that says memo
                        //   (lib/graph_store.al), or 0
    kin: i64,           // concat: the number of the edge it reads now
    ckpos: i64,         // what a checkpoint keeps of a source, a sink or
                        //   ticks (lib/graph/checkpoint.al): the byte of
                        //   the file at which the next value begins, the
                        //   bytes written, the next tick
    ckon: i64,          //   1 when the part starts from a checkpoint
    keep: i64,          // combine_latest and join: what they keep, 48
    keepr: i64,         //   bytes (graph_pairs), and the rings of join
    have: i64,          //   (N * 32 bytes); combine_latest: a bit for
                        //   each edge that has given a value
    pend: i64,          // graph_flow: 1 while what a batch gives is sent;
                        //   zip: 0 it reads the first edge, 1 the second,
                        //   2 it sends
    pj: i64,            //   the edge it sends to (graph_flow), and how
    psent: i64,         //   many of those values are sent
    pm: i64,            // zip: the values of the first edge in its batch,
    pgot: i64,          //   and how many of the second edge it has
    mfar: i64           // memo on another host: the kind that the node
                        //   was written as (map, filter, a Result), whose
                        //   calls are kept on the machine that starts the
                        //   graph; the part is a map of messages
}

// The channels of the ports that begin with first, from the address at
// on; way is 0 for the edges it reads.
fn graph_part_ends(first: i64, at: i64, way: i64) (r: i64) {
    let p: i64 = first
    mut r = 0
    while p != 0 {
        let port = graph_p(p)
        if way == 0 {
            __mem_store(at + r * 8, graph_reads(port.edge))
        } else {
            __mem_store(at + r * 8, graph_writes(port.edge))
        }
        mut r = r + 1
        mut p = port.next
    }
}

// How many ports the list has that begins with first.
fn graph_ports(first: i64) (r: i64) {
    let p: i64 = first
    mut r = 0
    while p != 0 {
        let port = graph_p(p)
        mut r = r + 1
        mut p = port.next
    }
}

// The coroutine of a copy of node i, which is a part of the library.
fn graph_part(kind: i64, i: i64, f: i64, x: i64) (r: i64) {
    mut r = graph_part3(kind, i, f, x, 0, 0)
}

// The same with two more arguments: join(KA, KB, N, F) has KA in x, KB in
// y and N in z; window(N) and window_ms(MS) the bytes of an element of
// their slices in y, and 1 in z when that is an f32; timeout(MS, V) V in y.
fn graph_part3(kind: i64, i: i64, f: i64, x: i64, y: i64, z: i64) (r: i64) {
    let n = graph_n(i)
    let p: *GraphPart = graph_part_new(kind, i, f, x, y, z)
    let nin: i64 = p.nin
    let nout: i64 = p.nout
    let room: i64 = (nin + nout * 3 + 2) * 8 + (nout + 1) * 512
    mut r = 0
    if kind == GRAPH_PART_SOURCE {
        if graph_uri_kind(x) == GRAPH_URI_LISTEN {
            mut r = __coro_create(graph_accepts, p)
        } else {
            mut r = __coro_create(graph_source, p)
        }
    }
    if kind == GRAPH_PART_SINK { mut r = __coro_create(graph_sink, p) }
    if kind == GRAPH_PART_REDUCE { mut r = __coro_create(graph_reduce, p) }
    if kind == GRAPH_PART_ZIP { mut r = __coro_create(graph_zip, p) }
    if kind == GRAPH_PART_COMBINE || kind == GRAPH_PART_JOIN {
        mut r = graph_paired(p, 0)
        mut r = __coro_create(graph_pairs, p)
    }
    if kind == GRAPH_PART_TICKS || (kind >= GRAPH_PART_WINDOW_MS && kind <= GRAPH_PART_DEBOUNCE) {
        mut r = graph_paired(p, 1)
        mut r = __coro_create(graph_timed, p)
    }
    if kind == GRAPH_PART_MERGE && nin > 1 {
        // a helper for every edge it reads, which all write its edge
        mut p.done = __chan_create(nin)
        mut p.helpers = graph_mem(nin * 8)
        for k in 0..nin {
            let h: *GraphPart = graph_mem(__size_of(GraphPart))
            let hm: i64 = graph_mem(room)
            mut *h = *p
            mut h.nin = 1
            mut h.ins = p.ins + k * 8
            mut h.dead = hm
            mut h.count = hm + nout * 8
            mut h.buf = h.count + (nout + 1) * 8
            mut h.helpers = 0
            for j in 0..nout { __mem_store(h.dead + j * 8, 0) }
            let c: i64 = __coro_create(graph_flow, h)
            __mem_store(p.helpers + k * 8, c)
            if g_gr_mk != 0 {
                mut r = graph_link_add(c, g_gr_mk, -1)
            } else {
                mut g_gr_left = g_gr_left + 1
            }
            mut r = graph_help(c)
        }
        mut r = __coro_create(graph_merge, p)
    }
    if r == 0 { mut r = __coro_create(graph_flow, p) }
    mut g_gr_made = i64(p)
}

// The record of a copy of node i, a part of this kind: its channels, what
// its edges carry, and room for the values of a batch.  The coroutine that
// runs it is the caller's to make (graph_part3; lib/graph_store.al).
fn graph_part_new(kind: i64, i: i64, f: i64, x: i64, y: i64, z: i64) (p: *GraphPart) {
    let n = graph_n(i)
    let nin: i64 = graph_ports(n.reads)
    let nout: i64 = graph_ports(n.writes)
    let r: i64 = 0
    mut p = graph_mem(__size_of(GraphPart))
    // the channels, the two words of each edge it writes, and the values
    let room: i64 = (nin + nout * 3 + 2) * 8 + (nout + 1) * 512
    let m: i64 = graph_mem(room)
    mut *p = GraphPart { kind: kind, node: i, f: f, x: x, nin: nin, nout: nout, open: nout, type: "i64", name: n.name, y: y, z: z, memo: n.memo }
    if n.mfar == 1 {
        // memo on another host (lib/graph_store.al): a message for each
        // value that is looked up, a message of what F gave
        mut p.mfar = kind
        mut p.kind = GRAPH_PART_MAP
    }
    if n.fail > GRAPH_FAIL_STOP && __target_os() != TARGET_WEB { mut p.guard = 1 }
    mut p.ins = m
    mut p.outs = m + (nin + 1) * 8
    mut p.dead = p.outs + nout * 8
    mut p.count = p.dead + nout * 8
    mut p.buf = p.count + (nout + 1) * 8
    for k in 0..nout { __mem_store(p.dead + k * 8, 0) }
    mut r = graph_part_ends(n.reads, p.ins, 0)
    mut r = graph_part_ends(n.writes, p.outs, 1)
    if n.writes != 0 {
        let port = graph_p(n.writes)
        let e = graph_e(port.edge)
        mut p.out_msg = e.is_msg
        mut p.out_box = e.box
        mut p.type = e.type
        if port.next != 0 {
            let port2 = graph_p(port.next)
            mut p.out2 = graph_box_of(graph_e(port2.edge))
        }
    }
    if n.reads != 0 {
        let port = graph_p(n.reads)
        let e = graph_e(port.edge)
        mut p.in_msg = e.is_msg
        mut p.in_box = e.box
        mut p.type = e.type
        if port.next != 0 {
            let port2 = graph_p(port.next)
            mut p.in2 = graph_box_of(graph_e(port2.edge))
        }
    }
}

// source(URI) and sink(URI): the coroutine of a copy of node i.
fn graph_io(kind: i64, i: i64, uri: string) (r: i64) {
    mut r = graph_part(kind, i, 0, i64(uri))
}

// The value v, which the part read, is dropped; and one that it would
// have written.
fn graph_drop(p: *GraphPart, v: i64) (r: i64) {
    mut r = 0
    if v != 0 {
        if p.in_msg == 1 { mut r = msg_free(v) }
        if p.in_box > 0 { mut r = __heap_free(v, p.in_box) }
    }
}
fn graph_drop_out(p: *GraphPart, v: i64) (r: i64) {
    mut r = 0
    // the values of a slice of a window go with it
    if v != 0 && (p.kind == GRAPH_PART_WINDOW || p.kind == GRAPH_PART_WINDOW_MS) { mut r = graph_win_release(p, v) }
    if v != 0 {
        if p.out_msg == 1 { mut r = msg_free(v) }
        if p.out_box > 0 { mut r = __heap_free(v, p.out_box) }
    }
}

// The value v is for the edge number j that the part writes.
fn graph_put(p: *GraphPart, j: i64, v: i64) (r: i64) {
    let k: i64 = __mem_load(p.count + j * 8)
    mut r = 0
    if __mem_load(p.dead + j * 8) == 1 {
        mut r = graph_drop_out(p, v)
    } else {
        __mem_store(p.buf + (j + 1) * 512 + k * 8, v)
        __mem_store(p.count + j * 8, k + 1)
    }
}

// The m values that came, at p.buf, go where the part sends them: behind
// p.buf, 64 for each edge, p.count of them.
fn graph_step(p: *GraphPart, m: i64) (r: i64) {
    let kind: i64 = p.kind
    let f: i64 = p.f
    let at: i64 = p.buf
    let to: i64 = p.buf + 512
    let nout: i64 = p.nout
    let k: i64 = 0
    for j in 0..nout { __mem_store(p.count + j * 8, 0) }
    if p.guard == 1 {
        // a failure in F loses its value only
        mut r = graph_step_guarded(p, m)
        mut kind = 0
    }
    if p.memo != 0 && kind != 0 {
        // a node that says memo: a call that was done before is not done
        // again (lib/graph_store.al)
        mut r = graph_step_memo(p, m)
        mut kind = 0
    }
    if kind == GRAPH_PART_MAP {
        for i in 0..m { __mem_store(to + i * 8, __call_fn(f, __mem_load(at + i * 8))) }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_FILTER {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if __call_fn(f, v) != 0 {
                __mem_store(to + k * 8, v)
                mut k = k + 1
            } else {
                mut r = graph_drop(p, v)
            }
        }
        __mem_store(p.count, k)
    }
    if kind == GRAPH_PART_BROADCAST {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            for j in 1..nout {
                if __mem_load(p.dead + j * 8) == 0 {
                    let c: i64 = v
                    if p.in_msg == 1 && v != 0 { mut c = i64(msg_of(msg_bytes(v))) }
                    if p.in_box > 0 && v != 0 { mut c = graph_box(v, p.in_box) }
                    mut r = graph_put(p, j, c)
                }
            }
            mut r = graph_put(p, 0, v)
        }
    }
    if kind == GRAPH_PART_MERGE || kind == GRAPH_PART_CONCAT || kind == GRAPH_PART_DELAY {
        for i in 0..m { __mem_store(to + i * 8, __mem_load(at + i * 8)) }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_SCAN {
        // scan: every step goes on, a copy of what it keeps
        for i in 0..m {
            mut p.x = __call_fn(f, __mem_load(at + i * 8), p.x)
            let v: i64 = p.x
            if p.out_box > 0 && v != 0 { mut v = graph_box(v, p.out_box) }
            if p.out_msg == 1 && v != 0 { mut v = i64(msg_of(msg_bytes(v))) }
            __mem_store(to + i * 8, v)
        }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_SPLIT {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if __call_fn(f, v) != 0 { mut r = graph_put(p, 0, v) } else { mut r = graph_put(p, 1, v) }
        }
    }
    if kind == GRAPH_PART_CHAIN {
        // a run of functions, map and filter (the compiler's gp_fuse): each
        // step over the whole batch, at its place
        let n: i64 = m
        for s in 0..p.x {
            let sk: i64 = __mem_load(f + s * 16)
            let sf: i64 = __mem_load(f + s * 16 + 8)
            if sk == 3 {
                for i in 0..n { __mem_store(at + i * 8, __call_fn(sf, __mem_load(at + i * 8))) }
            } else {
                let kept: i64 = 0
                for i in 0..n {
                    let v: i64 = __mem_load(at + i * 8)
                    if __call_fn(sf, v) != 0 {
                        __mem_store(at + kept * 8, v)
                        mut kept = kept + 1
                    }
                }
                mut n = kept
            }
        }
        for i in 0..n { __mem_store(to + i * 8, __mem_load(at + i * 8)) }
        __mem_store(p.count, n)
    }
    if kind == GRAPH_PART_RESULTS {
        // a function that gives a Result: Ok to the first edge, Err to the
        // second
        for i in 0..m { mut r = graph_which_put(p, __call_fn(f, __mem_load(at + i * 8))) }
    }
    if kind == GRAPH_PART_WINDOW {
        // window(N): a slice for every N values
        for i in 0..m {
            mut r = graph_win_put(p, __mem_load(at + i * 8))
            if p.wn >= p.x { mut r = graph_put(p, 0, graph_win_take(p)) }
        }
    }
    if kind == GRAPH_PART_ROUTE {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            let j: i64 = __call_fn(f, v)
            if j >= 0 && j < nout {
                mut r = graph_put(p, j, v)
            } else {
                if j != -1 {
                    let b: *Buf = __malloc(24)
                    mut r = buf_init(b, 128)
                    mut r = buf_str(b, p.name)
                    mut r = buf_str(b, ": there is no edge number ")
                    mut r = buf_num(b, j)
                    mut r = buf_str(b, " (the node writes ")
                    mut r = buf_num(b, nout)
                    mut r = buf_str(b, ")")
                    mut r = buf_byte(b, 0)
                    mut r = graph_fail(buf_ptr(b))
                }
                mut r = graph_drop(p, v)
            }
        }
    }
    mut r = 0
}

// graph_step for a part whose node says memo: a function of one value,
// map(F) or filter(F).  g_gr_memo_f(RECORD, PART, F, v) gives what F(v)
// gives, from the memo table when the call was done before.
fn graph_step_memo(p: *GraphPart, m: i64) (r: i64) {
    let kind: i64 = p.kind
    let f: i64 = p.f
    let at: i64 = p.buf
    let to: i64 = p.buf + 512
    let k: i64 = 0
    mut r = 0
    if p.mfar != 0 {
        // on another host: g_gr_memo_run(RECORD, PART, F, a) runs F for the
        // message a and gives the message of what it gave
        for i in 0..m { __mem_store(to + i * 8, __call_fn(g_gr_memo_run, p.memo, i64(p), f, __mem_load(at + i * 8))) }
        __mem_store(p.count, m)
        mut kind = 0
    }
    if kind == GRAPH_PART_MAP {
        for i in 0..m { __mem_store(to + i * 8, __call_fn(g_gr_memo_f, p.memo, i64(p), f, __mem_load(at + i * 8))) }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_FILTER {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if __call_fn(g_gr_memo_f, p.memo, i64(p), f, v) != 0 {
                __mem_store(to + k * 8, v)
                mut k = k + 1
            } else {
                mut r = graph_drop(p, v)
            }
        }
        __mem_store(p.count, k)
    }
    if kind == GRAPH_PART_RESULTS {
        for i in 0..m { mut r = graph_which_put(p, __call_fn(g_gr_memo_f, p.memo, i64(p), f, __mem_load(at + i * 8))) }
    }
    mut r = 0
}

// A run of k functions, map and filter as one node (PART_CHAIN of the
// compiler): for each step its kind, 3 map or 4 filter, and its function.
fn graph_chain(k: i64) (r: i64) {
    mut r = graph_mem(k * 16 + 16)
}
fn graph_chain_put(c: i64, j: i64, kind: i64, f: i64) (r: i64) {
    __mem_store(c + j * 16, kind)
    __mem_store(c + j * 16 + 8, f)
    mut r = 0
}

// The box of 16 bytes that the F of PART_RESULTS gives for a value: which
// edge, 0 Ok or 1 Err, and the payload as that edge carries it.
fn graph_which(k: i64, w: i64) (r: i64) {
    mut r = __heap_alloc(16)
    if r == 0 { let f: i64 = graph_fail("not enough memory") }
    __mem_store(r, k)
    __mem_store(r + 8, w)
}

// The box b of graph_which goes to its edge, or is dropped when nobody
// reads that edge.
fn graph_which_put(p: *GraphPart, b: i64) (r: i64) {
    let k: i64 = __mem_load(b)
    let w: i64 = __mem_load(b + 8)
    mut r = __heap_free(b, 16)
    if __mem_load(p.dead + k * 8) == 1 {
        if k == 0 {
            mut r = graph_drop_out(p, w)
        } else {
            mut r = graph_drop_word(p.out2, w)
        }
    } else {
        mut r = graph_put(p, k, w)
    }
}

// graph_step for a part whose node says what a failure does (p.guard):
// map, filter, split, route and scan call F under a guard, and a value
// whose call failed is dropped; the others take the values as they do.
fn graph_step_guarded(p: *GraphPart, m: i64) (r: i64) {
    let kind: i64 = p.kind
    let f: i64 = p.f
    let at: i64 = p.buf
    let to: i64 = p.buf + 512
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    if kind == GRAPH_PART_MAP || kind == GRAPH_PART_FILTER || kind == GRAPH_PART_SPLIT || kind == GRAPH_PART_ROUTE || kind == GRAPH_PART_SCAN || kind == GRAPH_PART_RESULTS {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if kind == GRAPH_PART_RESULTS {
                mut w = graph_try(p, f, v, 0, 0)
                if p.failed == 0 { mut r = graph_which_put(p, w) }
            } else if kind == GRAPH_PART_SCAN {
                mut w = graph_try(p, f, v, p.x, 1)
                if p.failed == 0 {
                    mut p.x = w
                    if p.out_box > 0 && w != 0 { mut w = graph_box(w, p.out_box) }
                    if p.out_msg == 1 && w != 0 { mut w = i64(msg_of(msg_bytes(w))) }
                    __mem_store(to + k * 8, w)
                    mut k = k + 1
                }
            } else {
                mut w = graph_try(p, f, v, 0, 0)
                if kind == GRAPH_PART_MAP {
                    if p.failed == 0 {
                        __mem_store(to + k * 8, w)
                        mut k = k + 1
                    }
                } else if p.failed == 1 {
                    mut r = graph_drop(p, v)
                } else if kind == GRAPH_PART_FILTER {
                    if w != 0 {
                        __mem_store(to + k * 8, v)
                        mut k = k + 1
                    } else {
                        mut r = graph_drop(p, v)
                    }
                } else if kind == GRAPH_PART_SPLIT {
                    if w != 0 { mut r = graph_put(p, 0, v) } else { mut r = graph_put(p, 1, v) }
                } else if w >= 0 && w < p.nout {
                    mut r = graph_put(p, w, v)
                } else {
                    mut r = graph_drop(p, v)
                }
            }
        }
        if kind == GRAPH_PART_MAP || kind == GRAPH_PART_FILTER || kind == GRAPH_PART_SCAN { __mem_store(p.count, k) }
    } else {
        mut p.guard = 0
        mut r = graph_step(p, m)
        mut p.guard = 1
    }
}

// The values from at on, k of them, were not sent: nobody reads the edge
// j any more.
fn graph_unsent(p: *GraphPart, j: i64, at: i64, k: i64) (r: i64) {
    __mem_store(p.dead + j * 8, 1)
    mut p.open = p.open - 1
    if p.out_msg == 1 || p.out_box > 0 {
        for i in 0..k { mut r = graph_drop_out(p, __mem_load(at + i * 8)) }
    }
    mut r = 0
}

// map, filter, broadcast, concat, split, route, and merge with one edge to
// read (or one of its helpers): what comes from each edge it reads, one
// after the other, goes through graph_step to the edges it writes.  It
// ends when nobody reads them any more.
coro graph_flow(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let nout: i64 = p.nout
    // concat reads its edges one after the other: the number of the one
    // it reads is in p.kin, where a checkpoint finds it
    let k: i64 = p.kin
    while k < p.nin {
        let from: i64 = __mem_load(p.ins + k * 8)
        let more: i64 = 1
        while more == 1 {
            if p.pend == 0 {
                if p.open > 0 && __chan_wait_recv(from) == 1 {
                    let m: i64 = __chan_recv_n(from, p.buf, 64)
                    if m > 0 {
                        let s: i64 = graph_step(p, m)
                        // the texts of failures for an edge (fail: EDGE)
                        if g_gr_texts != 0 {
                            let q: i64 = graph_texts()
                            while q != 0 {
                                let fe = graph_e(__mem_load(q))
                                if __chan_send_b(fe.wr, __mem_load(q + 8)) != 1 { mut s = __release(__mem_load(q + 8), __str_len(__mem_load(q + 8)) + 1) }
                                let next: i64 = __mem_load(q + 16)
                                mut s = __release(q, 24)
                                mut q = next
                            }
                        }
                        mut p.pend = 1
                    }
                } else {
                    mut more = 0
                }
            }
            if p.pend == 1 {
                // what the batch gives, edge after edge (p.pj, p.psent: a
                // checkpoint keeps what is not sent yet, and a part that
                // goes on from one begins here)
                while p.pj < nout {
                    let j: i64 = p.pj
                    let to: i64 = __mem_load(p.outs + j * 8)
                    let n: i64 = __mem_load(p.count + j * 8)
                    let at: i64 = p.buf + (j + 1) * 512
                    while p.psent < n {
                        let w: i64 = __chan_send_n(to, at + p.psent * 8, n - p.psent)
                        if w > 0 {
                            mut p.psent = p.psent + w
                        } else if w < 0 {
                            let s: i64 = graph_unsent(p, j, at + p.psent * 8, n - p.psent)
                            mut p.psent = n
                        } else {
                            // wait for room in the edge
                            __mem_store(me + 40, to)
                            __mem_store(me + 32, 1)
                            yield 0
                            __mem_store(me + 32, 0)
                        }
                    }
                    mut p.pj = j + 1
                    mut p.psent = 0
                }
                mut p.pj = 0
                mut p.pend = 0
            }
        }
        mut k = k + 1
        mut p.kin = k
    }
    if p.done != 0 { let s: i64 = __chan_send(p.done, 1) }
    // what scan kept
    if p.kind == GRAPH_PART_SCAN { let d: i64 = graph_drop_out(p, p.x) }
    // the last window of window(N), which is shorter
    if p.kind == GRAPH_PART_WINDOW {
        if p.wn > 0 && p.open > 0 {
            let w: i64 = graph_win_take(p)
            if __chan_send_b(__mem_load(p.outs), w) != 1 { let d: i64 = graph_drop_out(p, w) }
        }
        let e: i64 = graph_win_free(p)
    }
}

// merge with several edges to read: its helpers do the work.
coro graph_merge(p: *GraphPart) {
    for k in 0..p.nin { let s: i64 = __chan_recv_b(p.done) }
}

// reduce(F, FIRST): F(v, r) for each value v, where r is what the call
// before gave and FIRST at the start; the last r goes on at the end.
coro graph_reduce(p: *GraphPart) {
    let from: i64 = __mem_load(p.ins)
    let f: i64 = p.f
    let acc: i64 = p.x
    while __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, p.buf, 64)
        for i in 0..m { mut acc = __call_fn(f, __mem_load(p.buf + i * 8), acc) }
        // where a checkpoint finds it
        mut p.x = acc
    }
    if __chan_send_b(__mem_load(p.outs), acc) != 1 { let s: i64 = graph_drop_out(p, acc) }
}
