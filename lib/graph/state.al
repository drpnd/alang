// lib/graph/state.al: a file of lib/graph.al, which imports it: the
// state of a node (NAME[N, state]), which the daemon keeps.

// --- the state of a node ------------------------------------------------------
//
// NAME[N, state] (SYNTAX.md, "The state of a node"): the last parameter of
// the coroutine, *S, is a struct of this library, one for each copy, all
// 0 at the start (graph_state).  Each copy runs under graph_sworker, which
// hands it one value at a time through a channel of its own.  When the
// copy asks for the next value it is done with the last one, and the
// worker copies the bytes of its state aside.  A failure in the copy comes
// back to its worker (graph_sresume); when the node says that the copy
// starts again (fail: skip, restart(K, MS) or EDGE), the new coroutine
// gets the state as it was before the value that failed, and that value
// is lost.  What the copy sent for it stays sent.

struct GraphState {
    co: i64,            // the coroutine of the copy
    rd: i64,            // the channel that it reads, one value at a time
    src: i64,           // where the values come from: the edge, or the
                        // channel of the copy (by F)
    live: i64,          // the state that the copy changes
    saved: i64,         // its bytes when the copy last asked for a value
    size: i64,          // how many bytes
    node: *GraphNode,
    copy: i64,          // the number of the copy (graph_copy)
    ft: i64,            // a failure: its text, its length, and the status
    flen: i64,          //   that the program would end with
    fstatus: i64
}

// Node i keeps a state of size bytes in each copy (the compiler writes
// this for NAME[N, state]).
fn graph_state_node(i: i64, size: i64) (r: i64) {
    let n = graph_n(i)
    mut n.stsize = size
    if size < 8 { mut n.stsize = 8 }
    mut r = 0
}

// The state of the copy that starts: the last argument of its coroutine.
fn graph_state() (r: i64) {
    mut r = 0
    if g_gr_st == 0 { mut r = graph_fail("graph_state() is the argument that the library gives the last parameter of a node with state") }
    let st: *GraphState = g_gr_st
    mut r = st.live
}

// Before copy n.started of the node n starts: the record of its worker,
// which graph_reads, graph_state and graph_start take.
fn graph_state_start(n: *GraphNode) (r: i64) {
    if g_gr_mk != 0 { mut r = graph_fail(__str_cat(n.name, ": a node with state does not run in a graph that spawn starts")) }
    let st: *GraphState = __malloc(__size_of(GraphState))
    if st == 0 { mut r = graph_fail("not enough memory") }
    mut *st = GraphState { node: n, size: n.stsize, copy: n.started }
    mut st.rd = __chan_create(1)
    mut st.live = __malloc(st.size)
    mut st.saved = __malloc(st.size)
    if st.rd == 0 || st.live == 0 || st.saved == 0 { mut r = graph_fail("not enough memory") }
    for k in 0..st.size / 8 {
        __mem_store(st.live + k * 8, 0)
        __mem_store(st.saved + k * 8, 0)
    }
    if n.reads == 0 {
        // a source: it sends to st.rd, and graph_ssource hands that on to
        // its edge
        mut st.src = graph_e(graph_p(n.writes).edge).wr
    } else if n.order == GRAPH_BY_KEY {
        mut st.src = __mem_load(n.own + n.started * 8)
    } else {
        mut st.src = graph_e(graph_p(n.reads).edge).rd
    }
    mut g_gr_st = i64(st)
    mut r = 0
}

// Run the copy of st until it waits or ends, under a guard of its own, on
// the worker of me (its worker coroutine).  1 when it failed: then the
// text, its length and the status are in st.
fn graph_sresume(st: *GraphState, me: i64) (r: i64) {
    let c: i64 = st.co
    let rec: i64 = __mem_load(me + 56)
    let g: i64 = __alloca(208)
    mut r = 0
    // the copy runs on the worker of me: rt_bounds_guard and graph_guard
    // find the guard there
    __mem_store(c + 48, __mem_load(me + 48))
    __mem_store(c + 56, rec)
    __mem_store(g + 200, __mem_load(rec + 48))
    if __catch_set(g) == 0 {
        __mem_store(rec + 48, g)
        let e: i64 = __coro_resume(c)
        __mem_store(rec + 48, __mem_load(g + 200))
    } else {
        __mem_store(rec + 48, __mem_load(g + 200))
        mut st.ft = __mem_load(g + 176)
        mut st.flen = __mem_load(g + 184)
        mut st.fstatus = __mem_load(g + 192)
        mut r = 1
    }
}

coro graph_sworker(st: *GraphState) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let n: *GraphNode = st.node
    let one: i64 = __malloc(8)
    let e: i64 = 0
    let c: i64 = 0
    let go: i64 = 1
    let open: i64 = 1
    let got: i64 = 0
    while go == 1 {
        mut c = st.co
        if graph_sresume(st, me) == 1 {
            // graph_failed ends the program unless the copy starts again
            mut e = graph_failed(n, st.ft, st.flen, st.fstatus, 1)
            // the text of the failure for an edge (fail: EDGE) goes before
            // the copy may end, which ends that edge
            if g_gr_texts != 0 {
                let q: i64 = graph_texts()
                while q != 0 {
                    let fe = graph_e(__mem_load(q))
                    if __chan_send_b(fe.wr, __mem_load(q + 8)) != 1 { mut e = __release(__mem_load(q + 8), __str_len(__mem_load(q + 8)) + 1) }
                    let next: i64 = __mem_load(q + 16)
                    mut e = __release(q, 24)
                    mut q = next
                }
            }
            // with the state from before the value that failed
            mut e = msg_move(st.live, st.saved, st.size)
            while __chan_recv_b(g_gr_lockc) != 1 { }
            mut g_gr_st = i64(st)
            mut g_gr_copy = st.copy
            mut g_gr_made = 0
            mut c = __call_fn(n.made)
            mut g_gr_st = 0
            mut g_gr_made = 0
            mut e = __chan_send(g_gr_lockc, 1)
            if c == 0 { mut e = graph_fail("a node cannot start again: not enough memory") }
            mut st.co = c
        } else if __coro_done(c) == 1 {
            mut go = 0
        } else {
            let why: i64 = __mem_load(c + 32)
            let ch: i64 = __mem_load(c + 40)
            if why == 2 && ch == st.rd && __chan_len(st.rd) == 0 {
                // it asks for the next value: it is done with the last one
                mut e = msg_move(st.saved, st.live, st.size)
                mut got = 0
                while got == 0 && open == 1 {
                    if __chan_wait_recv(st.src) == 1 {
                        if __chan_recv_n(st.src, one, 1) == 1 { mut got = 1 }
                    } else {
                        mut open = 0
                    }
                }
                if got == 1 {
                    mut e = __chan_send(st.rd, __mem_load(one))
                } else {
                    mut e = __chan_close(st.rd)
                }
            } else {
                // it waits for something else, or lets others run
                __mem_store(me + 32, why)
                __mem_store(me + 40, ch)
                yield 0
                __mem_store(me + 32, 0)
                __mem_store(me + 40, 0)
            }
        }
    }
    mut e = __release(one, 8)
}

// A source with state (NAME[state] that reads no edge): its copy sends to
// st.rd, a channel of one value, and this worker, which resumes it, hands
// each value on to the edge, st.src.  When the copy waits to send its
// next value, all before it is on the edge, and its state says what comes
// next (SYNTAX.md, "The state of a node"): the worker copies the state
// aside, and a checkpoint holds the source there.  A failure starts the
// copy again with the state as it was then; what it sent stays sent.
coro graph_ssource(st: *GraphState) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let n: *GraphNode = st.node
    let to: i64 = st.src
    let e: i64 = 0
    let c: i64 = 0
    let go: i64 = 1
    let open: i64 = 1
    let failed: i64 = 0
    while go == 1 {
        // a checkpoint holds the sources here
        if g_gr_ckw != 0 {
            while __atomic_load(g_gr_ckw) != 0 { mut e = __chan_wait_recv(__mem_load(g_gr_ckw + 8)) }
        }
        mut c = st.co
        mut failed = graph_sresume(st, me)
        if failed == 0 && __coro_done(c) == 1 { mut go = 0 }
        // what it sent goes on to the edge
        while __chan_len(st.rd) > 0 {
            let v: i64 = __chan_recv(st.rd)
            let sent: i64 = 0
            while sent == 0 {
                let w: i64 = -1
                if open == 1 { mut w = __chan_send(to, v) }
                if w == 1 {
                    mut sent = 1
                } else if w < 0 {
                    // nobody reads the edge: the copy hears it at its next
                    // send
                    mut e = graph_drop_word(graph_box_of(graph_e(graph_p(n.writes).edge)), v)
                    if open == 1 { mut e = __chan_close(st.rd) }
                    mut open = 0
                    mut sent = 1
                } else {
                    __mem_store(me + 40, to)
                    __mem_store(me + 32, 1)
                    yield 0
                    __mem_store(me + 32, 0)
                }
            }
        }
        if failed == 1 {
            mut e = graph_failed(n, st.ft, st.flen, st.fstatus, 1)
            if g_gr_texts != 0 {
                let q: i64 = graph_texts()
                while q != 0 {
                    let fe = graph_e(__mem_load(q))
                    if __chan_send_b(fe.wr, __mem_load(q + 8)) != 1 { mut e = __release(__mem_load(q + 8), __str_len(__mem_load(q + 8)) + 1) }
                    let next: i64 = __mem_load(q + 16)
                    mut e = __release(q, 24)
                    mut q = next
                }
            }
            // with the state from when it last waited to send
            mut e = msg_move(st.live, st.saved, st.size)
            while __chan_recv_b(g_gr_lockc) != 1 { }
            mut g_gr_st = i64(st)
            mut g_gr_copy = st.copy
            mut g_gr_made = 0
            mut c = __call_fn(n.made)
            mut g_gr_st = 0
            mut g_gr_made = 0
            mut e = __chan_send(g_gr_lockc, 1)
            if c == 0 { mut e = graph_fail("a node cannot start again: not enough memory") }
            mut st.co = c
        } else if go == 1 {
            let why: i64 = __mem_load(c + 32)
            let ch: i64 = __mem_load(c + 40)
            if why == 1 && ch == st.rd {
                // it waits to send its next value: its state says what
                // comes next
                mut e = msg_move(st.saved, st.live, st.size)
            } else {
                // it waits for something else, or lets others run
                __mem_store(me + 32, why)
                __mem_store(me + 40, ch)
                yield 0
                __mem_store(me + 32, 0)
                __mem_store(me + 40, 0)
            }
        }
    }
}

// by F: every value of the channel from to the channel of the copy of its
// key; box says what a value is (graph_box_of).
coro graph_router(n: *GraphNode, from: i64, box: i64) (r: stream<i32>) {
    let buf: i64 = __malloc(512)
    let k: i64 = n.here
    let s: i64 = 0
    while __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, buf, 64)
        for i in 0..m {
            let v: i64 = __mem_load(buf + i * 8)
            let h: i64 = __call_fn(n.key, v) * 7046029254386353131
            let j: i64 = ((h >> 32) & 2147483647) % k
            if __chan_send_b(__mem_load(n.own + j * 8), v) != 1 { mut s = graph_drop_word(box, v) }
        }
    }
    for j in 0..k { mut s = __chan_close(__mem_load(n.own + j * 8)) }
    mut s = __release(buf, 512)
}
