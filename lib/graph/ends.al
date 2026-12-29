// lib/graph/ends.al: a file of lib/graph.al, which imports it: values
// that are more than a word, and the end of nodes and edges
// (graph_ends).

// --- values that are more than a word ---------------------------------------

// The value v of the edge e is not needed any more.
fn graph_free(e: *GraphEdge, v: i64) (r: i64) {
    mut r = 0
    if v != 0 {
        if e.is_msg == 1 { mut r = msg_free(v) }
        if e.box > 0 { mut r = __heap_free(v, e.box) }
    }
}

// 1 when a value of the edge e goes to another host as a message: it is
// one, or a struct, which goes as its bytes.
fn graph_wide(e: *GraphEdge) (r: i64) {
    mut r = e.is_msg
    if e.box > 0 { mut r = 1 }
}

// The value v of the edge e as it goes to another host.
fn graph_far(e: *GraphEdge, v: i64) (r: i64) {
    mut r = v
    if e.box > 0 {
        let m: msg = msg_new(e.box)
        if m == 0 { let f: i64 = graph_fail("not enough memory") }
        let s: i64 = msg_move(i64(m) + 16, v, e.box)
        mut s = __heap_free(v, e.box)
        mut r = i64(m)
    }
}

// A copy of n bytes at address v on the heap.
fn graph_box(v: i64, n: i64) (r: i64) {
    mut r = __heap_alloc(n)
    if r == 0 { let f: i64 = graph_fail("not enough memory") }
    let s: i64 = msg_move(r, v, n)
}

// --- the end of nodes and edges --------------------------------------------

// No node here writes the edge e any more, or reads it.  own is 1 for an
// edge of a copy that spawn started, which no other host has.
fn graph_no_writer(e: *GraphEdge, own: i64) (r: i64) {
    if g_gr_group == 1 && own == 0 {
        mut e.tell = e.tell | 2
        mut r = 0
    } else {
        mut r = __chan_close(e.wr)
    }
}
fn graph_no_reader(e: *GraphEdge, own: i64) (r: i64) {
    let c: i64 = e.rd
    let v: i64 = 0
    if e.came != 0 || (g_gr_group == 1 && own == 0) {
        // graph_receiver gives back what is left; the daemon has a copy
        // of what it gave to a host of a group
        __atomic_store(&e.gone, 1)
        mut e.tell = e.tell | 1
        mut r = __chan_close(c)
    } else {
        mut r = __chan_close(c)
        while __chan_len(c) > 0 {
            mut v = __chan_recv(c)
            mut r = graph_free(e, v)
        }
    }
    mut r = 0
}

// A copy of a node has finished: one less at the edges of the ports that
// begin with first.
fn graph_ended_at(first: i64, way: i64) (r: i64) {
    let p: i64 = first
    while p != 0 {
        let port = graph_p(p)
        let e = graph_e(port.edge)
        let own: i64 = 0
        if port.edge >= 4294967296 { mut own = 1 }
        if way == 0 {
            mut e.writers = e.writers - 1
            if e.writers == 0 { mut r = graph_no_writer(e, own) }
        } else {
            mut e.readers = e.readers - 1
            if e.readers == 0 { mut r = graph_no_reader(e, own) }
        }
        mut p = port.next
    }
    mut r = 0
}

// The coroutine c has finished.  The caller holds the lock.
fn graph_ended(c: i64) (r: i64) {
    let i: i64 = 0
    let l: *GraphLink = 0
    if g_gr_links != 0 { mut l = graph_link_find(c) }
    if l != 0 {
        // a coroutine of a copy that spawn started
        let t: *GraphInst = l.inst
        if l.k >= 0 {
            let b: *GraphCopy = t.co
            let k = &b[l.k]
            let n = graph_n(k.node)
            mut r = graph_ended_at(n.writes, 0)
            mut r = graph_ended_at(n.reads, 1)
            mut k.co = 0
            // a helper of merge goes back with the copy: graph_waiter
            // looks at it until then
            mut r = graph_free_co(c)
        }
        if l.k == -2 { mut r = graph_free_co(c) }
        if __mem_load(c + 32) == 6 {
            // a failure in a copy that spawn started stops the graph
            mut r = graph_fail_text(__mem_load(c + 24), __mem_load(c + 40) & 4294967295, __mem_load(c + 40) >> 32)
            mut r = __os_exit(__mem_load(c + 40) >> 32)
        }
        mut r = graph_link_drop(c)
        mut t.left = t.left - 1
        if t.left == 0 { mut r = graph_inst_end(t) }
    } else {
        let failed: i64 = 0
        if __mem_load(c + 32) == 6 { mut failed = 1 }
        while i < g_gr_cos {
            let k = &g_gr_co[i]
            if k.co == c {
                let n = &g_gr_node[k.node]
                let again: i64 = 0
                if failed == 1 {
                    mut again = graph_failed(n, __mem_load(c + 24), __mem_load(c + 40) & 4294967295, __mem_load(c + 40) >> 32, 1)
                }
                if again == 1 {
                    mut r = graph_restart(k)
                } else {
                    mut r = graph_ended_at(n.writes, 0)
                    mut r = graph_ended_at(n.reads, 1)
                    if n.fail == GRAPH_FAIL_EDGE { mut r = graph_fail_edge_end(n) }
                }
                mut failed = 0
                mut i = g_gr_cos
            }
            mut i = i + 1
        }
        if failed == 1 {
            // a coroutine of this library, or of a copy that spawn started
            mut r = graph_fail_text(__mem_load(c + 24), __mem_load(c + 40) & 4294967295, __mem_load(c + 40) >> 32)
            mut r = __os_exit(__mem_load(c + 40) >> 32)
        }
    }
    mut g_gr_left = g_gr_left - 1
    if g_gr_ebb != 0 && g_gr_left < 65536 && __chan_len(g_gr_ebb) < 64 { mut r = __chan_send(g_gr_ebb, 1) }
    mut r = 0
}

// A frame for an edge whose readers or writers have finished without the
// daemon knowing it, or 0.
fn graph_to_tell() (r: msg) {
    let i: i64 = 0
    mut r = 0
    while i < g_gr_edges && r == 0 {
        let e = &g_gr_edge[i]
        let k: i64 = e.tell
        if (k & 1) == 1 {
            mut e.tell = k - 1
            mut r = graph_frame('K', i, 0, 0)
        } else if k == 2 {
            mut e.tell = 0
            mut r = graph_frame('E', i, 0, 0)
        }
        mut i = i + 1
    }
}

// Waits for the coroutines to finish, and ends the edges.
coro graph_ends() {
    let e: msg = 0
    let s: i64 = 0
    let d: i64 = 0
    while g_gr_left > 0 {
        if __chan_wait_recv(g_gr_end) == 1 {
            while __chan_recv_b(g_gr_lockc) != 1 { }
            mut s = graph_hold()
            mut s = graph_ended(__chan_recv(g_gr_end))
            // the nodes have ended: so do the checkpoints
            if g_gr_ckw != 0 && g_gr_left == 1 { mut s = graph_ck_end() }
            mut d = graph_dones()
            mut s = graph_let_go()
            mut s = __chan_send(g_gr_lockc, 1)
            // the results of copies that spawn started before the end of
            // their edges
            while d != 0 {
                mut s = __chan_send_b(g_gr_out, __mem_load(d))
                let next: i64 = __mem_load(d + 8)
                mut s = __release(d, 16)
                mut d = next
            }
            mut e = graph_to_tell()
            while e != 0 {
                mut s = __chan_send_b(g_gr_out, e)
                mut e = graph_to_tell()
            }
            // the texts of failures of coroutines for an edge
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
        }
    }
    if g_gr_part != 0 {
        if g_gr_names > 0 && g_gr_end_f != 0 {
            // names of the store wait for the end of the whole graph: the
            // daemon says when every other part has ended well.  Until
            // then a lost daemon or a stopped graph ends this part, and
            // no name has changed
            mut s = __chan_send_b(g_gr_out, graph_frame('N', 0, 0, 0))
            while __chan_recv_b(g_gr_word) != 1 { }
            mut s = __call_fn(g_gr_end_f)
        }
        mut s = __chan_send_b(g_gr_out, graph_frame('Z', 0, 0, 0))
        mut s = __chan_close(g_gr_out)
    }
}
