// lib/graph/stuck.al: a file of lib/graph.al, which imports it: a graph
// that cannot go on: who waits for what.

// --- a graph that cannot go on ----------------------------------------------

// The name of the first node that writes the edge e (way 0) or reads it
// (way 1): among the nodes of the graph, or of the copy that spawn
// started that has e.
fn graph_end_of(e: i64, way: i64) (r: string) {
    let i: i64 = 0
    let count: i64 = g_gr_nodes
    let base: i64 = 0
    mut r = "?"
    if e >= 4294967296 {
        let t: *GraphInst = graph_inst_of(e)
        mut count = t.nodes
        mut base = (e >> 32) << 32
    }
    while i < count {
        let n = graph_n(base + count - 1 - i)
        let p: i64 = n.writes
        if way == 1 { mut p = n.reads }
        while p != 0 {
            let port = graph_p(p)
            if port.edge == e { mut r = n.name }
            mut p = port.next
        }
        mut i = i + 1
    }
}

// The number of the edge whose channel is ch, or -1.
fn graph_edge_of(ch: i64) (r: i64) {
    let i: i64 = 0
    mut r = -1
    while i < g_gr_edges {
        let e = &g_gr_edge[i]
        if e.rd == ch || e.wr == ch { mut r = i }
        mut i = i + 1
    }
    mut i = 0
    while r < 0 && i < g_gr_nslot {
        let t: *GraphInst = __mem_load(g_gr_insts + i * 8)
        if t != 0 {
            let eb: *GraphEdge = t.edge
            for k in 0..t.edges {
                let e = &eb[k]
                if e.rd == ch { mut r = ((i + 1) << 32) + k }
            }
        }
        mut i = i + 1
    }
}

// "the edge NAME" for the channel ch into the buffer b.
fn graph_edge_text(b: *Buf, ch: i64) (r: i64) {
    let found: i64 = graph_edge_of(ch)
    if found < 0 {
        mut r = buf_str(b, "a channel of its own")
    } else {
        let e = graph_e(found)
        mut r = buf_str(b, "the edge ")
        if __byte_load(e.name, 0) != 0 {
            mut r = buf_str(b, e.name)
        } else {
            mut r = buf_str(b, "from ")
            mut r = buf_str(b, graph_end_of(found, 0))
            mut r = buf_str(b, " to ")
            mut r = buf_str(b, graph_end_of(found, 1))
        }
    }
}

// The coroutine whose wait says what the copy c waits for: its own, or for
// a merge of several edges the first of its helpers that has not finished.
fn graph_waiter(c: *GraphCopy) (r: i64) {
    mut r = c.co
    if c.part != 0 {
        let p: *GraphPart = c.part
        // a part with batches of helpers: a helper, unless the part waits
        // for room
        let own: i64 = 1
        if p.mid != 0 && r != 0 {
            if __mem_load(r + 32) == 1 { mut own = 0 }
        }
        if p.helpers != 0 && own == 1 {
            let k: i64 = 0
            let found: i64 = 0
            while k < p.nin && found == 0 {
                let h: i64 = __mem_load(p.helpers + k * 8)
                if __coro_done(h) == 0 {
                    mut r = h
                    mut found = 1
                }
                mut k = k + 1
            }
        }
    }
}

// What the node n waits for, whose coroutine co (same copies of it)
// stopped: a line into the buffer b.
fn graph_wait_line(b: *Buf, n: *GraphNode, co: i64, same: i64) (r: i64) {
    let why: i64 = __mem_load(co + 32)
    let ch: i64 = __mem_load(co + 40)
    mut r = buf_str(b, "  ")
    mut r = buf_str(b, n.name)
    if same > 1 {
        mut r = buf_str(b, " (")
        mut r = buf_num(b, same)
        mut r = buf_str(b, " copies)")
    }
    let s: *GraphSpawn = n.spawn
    if why == 1 {
        mut r = buf_str(b, " waits for room in ")
        mut r = graph_edge_text(b, ch)
    } else if why == 2 && s != 0 && ch == s.room {
        mut r = buf_str(b, " waits for one of the ")
        mut r = buf_num(b, s.live)
        mut r = buf_str(b, " it started to end")
    } else if why == 2 {
        mut r = buf_str(b, " waits for a value of ")
        mut r = graph_edge_text(b, ch)
    } else {
        mut r = buf_str(b, " waits")
    }
    mut r = buf_byte(b, '\n')
}

// Every node waits for an edge, and nothing will come: say who waits for
// what, and stop with status 1.  The copies of a node that wait for the
// same are one line.
fn graph_stuck() (r: i64) {
    let b: *Buf = __malloc(24)
    let k: i64 = 0
    let lines: i64 = 0
    mut r = buf_init(b, 1024)
    mut r = buf_str(b, "graph ")
    mut r = buf_str(b, g_gr_name)
    mut r = buf_str(b, ": every node waits, and nothing will come\n")
    while k < g_gr_cos {
        let c = &g_gr_co[k]
        if __coro_done(c.co) == 0 {
            let co: i64 = graph_waiter(c)
            let why: i64 = __mem_load(co + 32)
            let ch: i64 = __mem_load(co + 40)
            let same: i64 = 0
            let first: i64 = 1
            let j: i64 = 0
            while j < g_gr_cos {
                let d = &g_gr_co[j]
                if d.node == c.node && __coro_done(d.co) == 0 {
                    let dc: i64 = graph_waiter(d)
                    if __mem_load(dc + 32) == why && __mem_load(dc + 40) == ch {
                        if j < k { mut first = 0 }
                        mut same = same + 1
                    }
                }
                mut j = j + 1
            }
            if first == 1 {
                if lines < 32 { mut r = graph_wait_line(b, &g_gr_node[c.node], co, same) }
                mut lines = lines + 1
            }
        }
        mut k = k + 1
    }
    // the copies that spawn started
    mut k = 0
    while k < g_gr_nslot {
        let t: *GraphInst = __mem_load(g_gr_insts + k * 8)
        if t != 0 {
            let cb: *GraphCopy = t.co
            for j in 0..t.cos {
                let c = &cb[j]
                if c.co != 0 {
                    if lines < 32 { mut r = graph_wait_line(b, graph_n(c.node), graph_waiter(c), 1) }
                    mut lines = lines + 1
                }
            }
        }
        mut k = k + 1
    }
    if lines > 32 {
        mut r = buf_str(b, "  and ")
        mut r = buf_num(b, lines - 32)
        mut r = buf_str(b, " more\n")
    }
    mut r = __os_write(2, buf_ptr(b), buf_len(b))
    mut r = __os_exit(1)
}
