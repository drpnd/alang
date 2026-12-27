// lib/graph/group.al: a file of lib/graph.al, which imports it: the
// copies of a node on a host of a group: one value at a time, its
// results behind it.

// --- nodes on a group of hosts ---------------------------------------------
//
// Every copy has channels of its own, and a coroutine here, graph_worker,
// runs it: it gives the copy one value, lets it run until it asks for the
// next one, and sends what it has sent meanwhile in one frame.

// The record of a new copy of the node n.
fn graph_work(n: *GraphNode) (r: *GraphWork) {
    let p: i64 = n.writes
    let k: i64 = 0
    while p != 0 {
        let port = graph_p(p)
        mut k = k + 1
        mut p = port.next
    }
    mut r = __malloc(__size_of(GraphWork))
    if r == 0 { let s: i64 = graph_fail("not enough memory") }
    let first = graph_p(n.reads)
    let res: *Buf = __malloc(24)
    let outs: *GraphOut = __malloc((k + 1) * __size_of(GraphOut))
    if res == 0 || outs == 0 { let s: i64 = graph_fail("not enough memory") }
    if buf_init(res, 256) == 0 { let s: i64 = graph_fail("not enough memory") }
    mut *r = GraphWork { rd: __chan_create(1), edge: first.edge, value: -1, res: res, outs: outs }
    let o = outs
    mut p = n.writes
    while p != 0 {
        let port = graph_p(p)
        mut *o = GraphOut { edge: port.edge, ch: __chan_create(16) }
        mut o = &o[1]
        mut p = port.next
    }
    mut *o = GraphOut { edge: -1 }
}

// What the copy w has sent goes behind its results.  Nobody may read an
// edge any more: then the copy hears that when it sends the next time.
fn graph_results(w: *GraphWork) (r: i64) {
    let o = w.outs
    let b = w.res
    mut r = 0
    while o.edge >= 0 {
        let e = &g_gr_edge[o.edge]
        let c: i64 = o.ch
        while __chan_len(c) > 0 {
            let v: i64 = graph_far(e, __chan_recv(c))
            let n: i64 = 8
            if w.value < 0 {
                mut r = graph_fail("a node on a group of hosts may send only while it works on a value")
            }
            if graph_wide(e) == 1 { mut n = graph_item_size(msg_len(v)) }
            if buf_len(b) + n > 268430000 { mut r = graph_fail("the results of one value are too large") }
            if buf_room(b, 8 + n) == 0 { mut r = graph_fail("not enough memory") }
            let p: i64 = buf_ptr(b) + buf_len(b)
            __mem_store(p, o.edge)
            if graph_wide(e) == 1 { mut r = graph_item_put(p + 8, v) } else { __mem_store(p + 8, v) }
            mut b.len = buf_len(b) + 8 + n
            mut w.count = w.count + 1
        }
        if __atomic_load(&e.may) == 1 { mut r = __chan_close(c) }
        mut o = &o[1]
    }
    mut r = 0
}

// The value that the copy w had is done: the frame that says so.
fn graph_done(w: *GraphWork) (r: msg) {
    let b = w.res
    mut r = graph_frame('V', w.edge, w.count, 8 + buf_len(b))
    __mem_store(r + 32, w.value)
    let s: i64 = msg_move(r + 40, buf_ptr(b), buf_len(b))
    mut s = buf_clear(b)
    mut w.value = -1
    mut w.count = 0
}

coro graph_worker(w: *GraphWork) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let c: i64 = w.co
    let in_c: i64 = w.rd
    let from = &g_gr_edge[w.edge]
    let tasks: i64 = from.rd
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
                if w.value >= 0 { mut s = __chan_send_b(g_gr_out, graph_done(w)) }
                mut t = 0
                while t == 0 && open == 1 {
                    // another copy may take the value that was there
                    if __chan_wait_recv(tasks) == 1 { mut t = __chan_recv(tasks) } else { mut open = 0 }
                }
                if t != 0 {
                    mut w.value = __mem_load(t + 16)
                    mut s = __chan_send(in_c, __mem_load(t + 24))
                    mut s = msg_free(t)
                } else {
                    mut s = __chan_close(in_c)
                }
            } else if why != 1 || graph_mine(w, __mem_load(c + 40)) == 0 {
                // it waits for something else, or lets others run
                __mem_store(me + 32, why)
                __mem_store(me + 40, __mem_load(c + 40))
                yield 0
                __mem_store(me + 32, 0)
                __mem_store(me + 40, 0)
            }
        }
    }
    if w.value >= 0 { mut s = __chan_send_b(g_gr_out, graph_done(w)) }
}

// 1 when c is a channel of an edge that the copy w writes.
fn graph_mine(w: *GraphWork, c: i64) (r: i64) {
    let o = w.outs
    mut r = 0
    while o.edge >= 0 {
        if o.ch == c { mut r = 1 }
        mut o = &o[1]
    }
}
