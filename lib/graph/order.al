// lib/graph/order.al: a file of lib/graph.al, which imports it: copies
// whose results keep the order of the values, and copies by a key.

// --- copies in order, and copies by a key ------------------------------------
//
// NAME[N, ordered]: each copy runs under graph_oworker, as a copy on a
// group of hosts does under graph_worker.  The copy reads a channel of
// its own, which gets one value at a time, and writes channels of its own;
// when it asks for the next value, what it sent since the last one are
// the results of that value.  The worker takes values from the edge with
// their numbers, under the lock n.lock, and sends their results to the
// channel n.done as a GraphOrder, which graph_reorder hands on in the order
// of the numbers.  n.room has a token for each value that may be in work
// or wait to be sent, so that a slow copy holds back the others.  A worker
// whose copy has ended waits until graph_reorder has sent all: the edges
// of the node end with its copies.
//
// NAME[N, by F]: graph_router reads the edge, and gives each value to the
// channel of copy hash(F(v)) % N (n.own), which the copy reads; a key
// goes to one copy only.

// The node i takes its values in order (how 1) or by the key that the
// function f gives (how 2).
fn graph_order(i: i64, how: i64, f: i64) (r: i64) {
    let n = graph_n(i)
    mut n.order = how
    mut n.key = f
    mut r = 0
}

// How many values the copies of the node n may have in work or waiting
// to be sent at once.
fn graph_order_window(n: *GraphNode) (r: i64) {
    mut r = n.here * 2 + 16
}

// Before the first copy of the node n starts: its helper, graph_reorder or
// graph_router.
fn graph_order_start(n: *GraphNode) (r: i64) {
    mut r = 0
    if n.started == 0 {
        let c: i64 = 0
        let p = graph_p(n.reads)
        if n.order == GRAPH_ORDERED {
            let w: i64 = graph_order_window(n)
            mut n.done = __chan_create(w + n.here + 1)
            mut n.room = __chan_create(w)
            mut n.lock = __chan_create(1)
            mut n.own = __chan_create(1)
            if n.done == 0 || n.room == 0 || n.lock == 0 || n.own == 0 { mut r = graph_fail("not enough memory") }
            for k in 0..w { mut r = __chan_send(n.room, 1) }
            mut r = __chan_send(n.lock, 1)
            mut c = __coro_create(graph_reorder, n)
        } else {
            let e = graph_e(p.edge)
            mut n.own = graph_mem(n.here * 8)
            for k in 0..n.here {
                let ch: i64 = __chan_create(e.size)
                if ch == 0 { mut r = graph_fail("not enough memory") }
                __mem_store(n.own + k * 8, ch)
            }
            mut c = __coro_create(graph_router, n, e.rd, graph_box_of(e))
        }
        mut n.helper = c
        if g_gr_mk != 0 {
            mut r = graph_link_add(c, g_gr_mk, -1)
        } else {
            mut g_gr_left = g_gr_left + 1
        }
        mut r = graph_help(c)
    }
}

// What the copy w has sent goes behind the results of its value.
fn graph_oresults(w: *GraphWork) (r: i64) {
    let o = w.outs
    let b = w.res
    mut r = 0
    while o.edge >= 0 {
        let c: i64 = o.ch
        while __chan_len(c) > 0 {
            if buf_room(b, 16) == 0 { mut r = graph_fail("not enough memory") }
            let p: i64 = buf_ptr(b) + buf_len(b)
            __mem_store(p, o.edge)
            __mem_store(p + 8, __chan_recv(c))
            mut b.len = buf_len(b) + 16
            mut w.count = w.count + 1
        }
        mut o = &o[1]
    }
}

// The results of the value of w for graph_reorder; w has none afterwards.
fn graph_odone(w: *GraphWork) (r: *GraphOrder) {
    let b = w.res
    mut r = __malloc(16 + w.count * 16)
    if r == 0 { let f: i64 = graph_fail("not enough memory") }
    mut *r = GraphOrder { seq: w.value, count: w.count }
    if w.count > 0 { let s: i64 = msg_move(i64(r) + 16, buf_ptr(b), w.count * 16) }
    let e: i64 = buf_clear(b)
    mut w.value = -1
    mut w.count = 0
}

coro graph_oworker(w: *GraphWork, n: *GraphNode) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let c: i64 = w.co
    let in_c: i64 = w.rd
    let from = graph_e(w.edge)
    let tasks: i64 = from.rd
    let one: i64 = __malloc(8)
    let s: i64 = 0
    let got: i64 = 0
    let why: i64 = 0
    let open: i64 = 1
    let held: i64 = 0
    while __coro_done(c) == 0 {
        mut s = __coro_resume(c)
        mut s = graph_oresults(w)
        mut why = __mem_load(c + 32)
        if __coro_done(c) == 0 {
            if why == 2 && __mem_load(c + 40) == in_c && __chan_len(in_c) == 0 {
                // it asks for the next value
                if w.value >= 0 {
                    mut s = __chan_send_b(n.done, i64(graph_odone(w)))
                    mut held = 0
                }
                mut got = 0
                if open == 1 && held == 0 {
                    // a token, 1: the copies take them at once, and
                    // chan_recv_b gives 0 when another copy took the one
                    // that it saw
                    while __chan_recv_b(n.room) != 1 { }
                    mut held = 1
                }
                while got == 0 && open == 1 {
                    if __chan_wait_recv(tasks) == 1 {
                        while __chan_recv_b(n.lock) != 1 { }
                        if __chan_recv_n(tasks, one, 1) == 1 {
                            mut w.value = n.seq
                            mut n.seq = n.seq + 1
                            mut got = 1
                        }
                        mut s = __chan_send(n.lock, 1)
                    } else {
                        mut open = 0
                    }
                }
                if got == 1 {
                    mut s = __chan_send(in_c, __mem_load(one))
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
    if w.value >= 0 { mut s = __chan_send_b(n.done, i64(graph_odone(w))) }
    if held == 1 { mut s = __chan_send(n.room, 1) }
    // the end of this copy, and its edges end when all is sent
    mut s = __chan_send_b(n.done, i64(graph_odone(w)))
    // n.own is closed when graph_reorder has sent all
    mut s = __chan_wait_recv(n.own)
    mut s = __release(one, 8)
}

// The results of the values of the node n, in the order of the values.
coro graph_reorder(n: *GraphNode) (r: stream<i32>) {
    let w: i64 = graph_order_window(n)
    let wait: i64 = __malloc(w * 8)
    if wait == 0 { let f: i64 = graph_fail("not enough memory") }
    for k in 0..w { __mem_store(wait + k * 8, 0) }
    let next: i64 = 0
    let ends: i64 = 0
    let s: i64 = 0
    while ends < n.here || __mem_load(wait + (next % w) * 8) != 0 {
        let g: *GraphOrder = 0
        if ends < n.here { mut g = __chan_recv_b(n.done) }
        if g != 0 {
            if g.seq < 0 {
                mut ends = ends + 1
                mut s = __release(i64(g), 16)
                mut g = 0
            } else {
                __mem_store(wait + (g.seq % w) * 8, i64(g))
            }
        }
        // what is next goes on
        mut g = __mem_load(wait + (next % w) * 8)
        while g != 0 {
            __mem_store(wait + (next % w) * 8, 0)
            for k in 0..g.count {
                let e = graph_e(__mem_load(i64(g) + 16 + k * 16))
                let v: i64 = __mem_load(i64(g) + 24 + k * 16)
                if __chan_send_b(e.wr, v) != 1 { mut s = graph_drop_word(graph_box_of(e), v) }
            }
            mut s = __release(i64(g), 16 + g.count * 16)
            mut s = __chan_send(n.room, 1)
            mut next = next + 1
            mut g = __mem_load(wait + (next % w) * 8)
        }
    }
    mut s = __release(wait, w * 8)
    mut s = __chan_close(n.own)
}
