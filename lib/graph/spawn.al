// lib/graph/spawn.al: a file of lib/graph.al, which imports it: spawn:
// a new coroutine or a new copy of a graph for every value, also on a
// host of a group.

// --- spawn: a new coroutine or graph for every value -------------------------
//
// spawn NAME is a node whose coroutine, graph_spawner, reads one edge.  For
// every value it calls the closure of the node, which makes a coroutine of
// NAME or describes a new copy of the graph NAME (graph_instance).  The
// copy has tables of its own (GraphInst), linked to the edges of the spawn
// node, which it writes as the node does: an edge of the spawn node ends
// when the node and all copies have ended.  When the last coroutine of a
// copy has ended, its memory goes back (graph_inst_end).  All this happens
// under graph_lock, with graph_ends, which looks at the tables when a
// coroutine ends.  The copies run on the host of the spawn node; on a host
// of a group each one is the work on one value, below.

// The list of GraphLink of the coroutine c.
fn graph_link_head(c: i64) (r: i64) {
    mut r = g_gr_links + (((c >> 4) ^ (c >> 14) ^ (c >> 24)) & 4095) * 8
}

// The coroutine c is copy k of t (-1: a helper of a part of t): one more
// that t and the graph wait for.
fn graph_link_add(c: i64, t: *GraphInst, k: i64) (r: i64) {
    let l: *GraphLink = __arena_take(t.arena, __size_of(GraphLink))
    if l == 0 { mut r = graph_fail("not enough memory") }
    let h: i64 = graph_link_head(c)
    mut *l = GraphLink { co: c, inst: t, k: k, next: __mem_load(h) }
    __mem_store(h, i64(l))
    mut t.left = t.left + 1
    mut g_gr_left = g_gr_left + 1
    mut r = 0
}

fn graph_link_find(c: i64) (r: *GraphLink) {
    let l: *GraphLink = __mem_load(graph_link_head(c))
    while l != 0 && l.co != c { mut l = l.next }
    mut r = l
}

fn graph_link_drop(c: i64) (r: i64) {
    let h: i64 = graph_link_head(c)
    let l: *GraphLink = __mem_load(h)
    if l != 0 {
        if l.co == c {
            __mem_store(h, l.next)
        } else {
            let prev: *GraphLink = l
            mut l = l.next
            while l != 0 && l.co != c {
                mut prev = l
                mut l = l.next
            }
            if l != 0 { mut prev.next = l.next }
        }
    }
    mut r = 0
}

// The frame of the coroutine c, which has finished, goes back: its size
// stands before the code of the coroutine.  On a page a frame is not of
// that form, and stays.
fn graph_free_co(c: i64) (r: i64) {
    mut r = 0
    if __target_os() != TARGET_WEB { mut r = __release(c, __mem_load(__mem_load(c + 8) - 8) & 4294967295) }
}

// A new GraphInst in a free slot.
fn graph_inst_new() (r: *GraphInst) {
    let slot: i64 = 0
    if g_gr_free > 0 {
        mut g_gr_free = g_gr_free - 1
        mut slot = __mem_load(g_gr_freev + g_gr_free * 8)
    } else {
        if g_gr_nslot >= g_gr_slot_room {
            let room: i64 = g_gr_slot_room * 2 + 64
            mut g_gr_insts = graph_grow(g_gr_insts, g_gr_nslot, room, 8)
            mut g_gr_freev = graph_grow(g_gr_freev, g_gr_nslot, room, 8)
            mut g_gr_slot_room = room
        }
        mut slot = g_gr_nslot
        mut g_gr_nslot = g_gr_nslot + 1
    }
    mut r = __malloc(__size_of(GraphInst))
    if r == 0 { let e: i64 = graph_fail("not enough memory") }
    mut *r = GraphInst { slot: slot, arena: __arena_new() }
    if r.arena == 0 { let e: i64 = graph_fail("not enough memory") }
    __mem_store(g_gr_insts + slot * 8, i64(r))
}

// The value v of the spawn node s: start a new copy of what it starts.
// On a host of a group no is the number of the value.  The caller holds
// the lock.
fn graph_instance(s: *GraphSpawn, v: i64, no: i64) (r: i64) {
    let n = graph_n(s.node)
    let t: *GraphInst = graph_inst_new()
    mut t.spawn = s
    mut t.up = s.inst
    mut t.k = s.made
    if s.inst != 0 {
        let up: *GraphInst = s.inst
        mut up.left = up.left + 1
    }
    mut s.made = s.made + 1
    mut s.live = s.live + 1
    mut g_gr_mk = t
    // it stands in the block of the spawn node as that node, NAME#K
    let tag: *GraphTag = graph_mem(__size_of(GraphTag))
    let blk: string = g_gr_name
    if n.tag != 0 {
        let around: *GraphTag = n.tag
        mut blk = around.name
    }
    mut *tag = GraphTag { up: n.tag, g: blk, at: n.at, name: n.short }
    mut t.tag = i64(tag)
    let p: string = graph_keep_str(__str_cat(__str_cat(n.name, "#"), __str_fmt_int(t.k)))
    let u = &g_gr_use[0]
    mut *u = GraphUse { prefix: graph_keep_str(__str_cat(p, ".")), host: n.host, copy: 0, tag: i64(tag) }
    mut g_gr_copy = t.k
    mut g_gr_depth = 1
    if s.group == 1 { mut r = graph_job_new(t, n, no) }
    let c: i64 = __call_fn(s.f, v)
    mut g_gr_depth = 0
    mut g_gr_copy = 0
    if s.kind == 0 {
        // a coroutine: one node, which writes the edges of the spawn node
        if c == 0 { mut r = graph_fail(__str_cat(n.name, ": a node cannot start: not enough memory, or too many arguments")) }
        let i: i64 = graph_node(n.short, "", 1, n.at)
        let q: i64 = n.writes
        while q != 0 {
            let port = graph_p(q)
            mut r = graph_out(i, port.edge)
            mut q = port.next
        }
        let m = graph_n(i)
        mut m.name = p
        mut m.host = n.host
        mut m.tag = n.tag
        mut m.first = c
    }
    // its nodes count at their edges, and its own edges get channels
    let nb: *GraphNode = t.node
    for k in 0..t.nodes {
        let m = &nb[k]
        let copies: i64 = m.copies
        if copies == 0 { mut copies = __cpu_count() }
        if copies < 1 { mut copies = 1 }
        mut m.here = copies
        mut r = graph_count(m.writes, copies, 0)
        mut r = graph_count(m.reads, copies, 1)
    }
    let eb: *GraphEdge = t.edge
    for k in 0..t.edges {
        let e = &eb[k]
        if e.rd == 0 {
            mut e.rd = __chan_create(e.size)
            if e.rd == 0 { mut r = graph_fail("not enough memory") }
            mut e.wr = e.rd
            if e.full != 0 { mut r = graph_full_set(e) }
        }
    }
    mut r = graph_firsts_in()
    for k in 0..t.nodes {
        let i: i64 = ((t.slot + 1) << 32) + k
        while graph_more(i) == 1 {
            let co: i64 = graph_copy_of(i)
            mut r = graph_start(i, co)
        }
    }
    if t.job != 0 { mut r = graph_job_start(t) }
    mut g_gr_copy = 0
    mut g_gr_mk = 0
    if t.left == 0 { mut r = graph_inst_end(t) }
    if g_gr_left > 131072 {
        mut r = graph_fail(__str_cat(n.name, ": more than 131072 coroutines would run at once"))
    }
    // NAME has its own copy of a struct
    if s.box > 0 && v != 0 { mut r = __heap_free(v, s.box) }
    mut r = 0
}

// All coroutines of the copy t have ended, and all copies that its spawn
// nodes started: give back what it had.
fn graph_inst_end(t: *GraphInst) (r: i64) {
    if t.job != 0 { mut r = graph_job_done(t.job) }
    let eb: *GraphEdge = t.edge
    for k in 0..t.edges {
        let e = &eb[k]
        if e.rd != 0 { mut r = __chan_free(e.rd) }
    }
    let nb: *GraphNode = t.node
    for k in 0..t.nodes {
        let n = &nb[k]
        if n.spawn != 0 {
            let sp: *GraphSpawn = n.spawn
            if sp.room != 0 { mut r = __chan_free(sp.room) }
            mut r = __chan_free(sp.ended)
            if sp.acc != 0 { mut r = __release(sp.acc, sp.acc_room * __size_of(GraphLive)) }
        }
    }
    // the coroutines that parts resume, and the helpers of merge
    let cb: *GraphCopy = t.co
    for k in 0..t.cos {
        let c = &cb[k]
        if c.part != 0 {
            let p: *GraphPart = c.part
            if p.done != 0 { mut r = __chan_free(p.done) }
            if p.helpers != 0 {
                for j in 0..p.nin { mut r = graph_free_co(__mem_load(p.helpers + j * 8)) }
            }
        }
    }
    let s: *GraphSpawn = t.spawn
    mut s.live = s.live - 1
    if s.limit > 0 { mut r = __chan_send(s.room, 1) }
    if __chan_len(s.ended) < 64 { mut r = __chan_send(s.ended, 1) }
    let up: i64 = t.up
    __mem_store(g_gr_insts + t.slot * 8, 0)
    __mem_store(g_gr_freev + g_gr_free * 8, t.slot)
    mut g_gr_free = g_gr_free + 1
    mut r = __arena_free(t.arena)
    mut r = __release(i64(t), __size_of(GraphInst))
    if up != 0 {
        let u: *GraphInst = up
        mut u.left = u.left - 1
        if u.left == 0 { mut r = graph_inst_end(u) }
    }
    mut r = 0
}

// 1 when an edge that the spawn node s writes is full.
fn graph_spawn_full(s: *GraphSpawn) (r: i64) {
    mut r = 0
    for k in 0..s.nout {
        let ch: i64 = __mem_load(s.outs + k * 16)
        if ch != 0 && __chan_len(ch) >= __mem_load(s.outs + k * 16 + 8) { mut r = 1 }
    }
}

// The coroutine of spawn s, which reads the edge from.
coro graph_spawner(from: chan<i64>, s: *GraphSpawn) {
    let e: i64 = 0
    let no: i64 = 0
    let d: i64 = 0
    for t in from {
        let v: i64 = t
        if s.group == 1 {
            // on a host of a group a value comes with its number
            mut no = __mem_load(t + 16)
            mut v = __mem_load(t + 24)
            mut e = msg_free(t)
        }
        // with a limit, a token for every copy that runs
        if s.limit > 0 { mut e = __chan_recv_b(s.room) }
        // while an edge that the copies write is full, a new one would
        // only wait for room as well: the next one starts when one has
        // ended (else thousands would wait for the same room, and every
        // value taken out would wake them all)
        while s.live > 0 && graph_spawn_full(s) == 1 { mut e = __chan_recv_b(s.ended) }
        // with 65536 coroutines or more, it waits until fewer run: every
        // one that ends with fewer gives a token
        while g_gr_left >= 65536 { mut e = __chan_recv_b(g_gr_ebb) }
        while __chan_recv_b(g_gr_lockc) != 1 { }
        mut e = graph_hold()
        mut e = graph_instance(s, v, no)
        mut d = graph_dones()
        mut e = graph_let_go()
        mut e = __chan_send(g_gr_lockc, 1)
        while d != 0 {
            mut e = __chan_send_b(g_gr_out, __mem_load(d))
            let next: i64 = __mem_load(d + 8)
            mut e = __release(d, 16)
            mut d = next
        }
    }
}

// --- spawn on a host of a group --------------------------------------------
//
// Every value that the daemon gives this host is a copy of its own, and
// all that the copy sends to the edges of the spawn node is the result of
// the value.  The copy sends to edges of its own in their place (GraphJob,
// graph_job_edge), and a coroutine for each of them, graph_collector, puts
// what comes behind the results.  When the last coroutine of the copy has
// ended, its results go to the daemon in one frame V with the word that
// the value is done; until then the daemon keeps the value, and gives it
// to another host when this one is lost.  The copy counts as a writer of
// the edges of the spawn node, so the daemon hears of their end after the
// last results.

// The copy t of the spawn node n starts, for the value number no.
fn graph_job_new(t: *GraphInst, n: *GraphNode, no: i64) (r: i64) {
    let k: i64 = graph_ports(n.writes)
    let j: *GraphJob = graph_mem(__size_of(GraphJob))
    let b: *GraphJobOut = graph_mem(k * __size_of(GraphJobOut) + 8)
    let first = graph_p(n.reads)
    mut *j = GraphJob { value: no, edge: first.edge, nout: k, out: b }
    let q: i64 = n.writes
    let i: i64 = 0
    while q != 0 {
        let port = graph_p(q)
        let x = graph_e(port.edge)
        let o = &b[i]
        mut o.edge = port.edge
        mut o.mine = graph_edge("", x.type, x.size, x.box, x.at)
        // a coroutine that spawn starts gets its channel now
        let y = graph_e(o.mine)
        mut y.rd = __chan_create(y.size)
        if y.rd == 0 { mut r = graph_fail("not enough memory") }
        mut y.wr = y.rd
        if buf_init(&o.res, 256) == 0 { mut r = graph_fail("not enough memory") }
        mut x.writers = x.writers + 1
        mut i = i + 1
        mut q = port.next
    }
    mut t.job = j
    mut r = 0
}

// The nodes of the copy t have started: a graph_collector for each edge
// of its own that stands for one of the spawn node.
fn graph_job_start(t: *GraphInst) (r: i64) {
    let j: *GraphJob = t.job
    let b: *GraphJobOut = j.out
    for k in 0..j.nout {
        let o = &b[k]
        let x = graph_e(o.mine)
        // no node of the copy writes it
        if x.writers == 0 { mut r = __chan_close(x.wr) }
        let c: i64 = __coro_create(graph_collector, x.rd, o, graph_e(o.edge))
        if c == 0 { mut r = graph_fail("not enough memory") }
        mut r = graph_link_add(c, t, -2)
        __sched_spawn(g_gr_q, c)
    }
    mut r = 0
}

// What the copy sends to the edge e of the spawn node, which comes through
// the channel c, goes behind the results of o.  When nobody reads e any
// more, the copy hears that when it sends the next time.
coro graph_collector(c: i64, o: *GraphJobOut, e: *GraphEdge) {
    let open: i64 = 1
    let s: i64 = 0
    while __chan_wait_recv(c) == 1 {
        let v: i64 = __chan_recv(c)
        if open == 1 && __atomic_load(&e.may) == 1 {
            mut open = 0
            mut s = __chan_close(c)
        }
        if open == 1 { mut s = graph_result(o, e, v) } else { mut s = graph_free(e, v) }
    }
}

// The value v that a copy sent to the edge e goes behind the results of o.
fn graph_result(o: *GraphJobOut, e: *GraphEdge, v: i64) (r: i64) {
    let b: *Buf = &o.res
    let x: i64 = graph_far(e, v)
    let n: i64 = 8
    if graph_wide(e) == 1 { mut n = graph_item_size(msg_len(x)) }
    if buf_len(b) + n > 268430000 { mut r = graph_fail("the results of one value are too large") }
    if buf_room(b, 8 + n) == 0 { mut r = graph_fail("not enough memory") }
    let p: i64 = buf_ptr(b) + buf_len(b)
    __mem_store(p, o.edge)
    if graph_wide(e) == 1 { mut r = graph_item_put(p + 8, x) } else { __mem_store(p + 8, x) }
    mut b.len = buf_len(b) + 8 + n
    mut o.count = o.count + 1
    mut r = 0
}

// The copy of the work j has ended: the frame V with its results waits
// for graph_dones, and the copy writes the edges of the spawn node no more.
// The caller holds the lock.
fn graph_job_done(j: *GraphJob) (r: i64) {
    let b: *GraphJobOut = j.out
    let len: i64 = 0
    let count: i64 = 0
    for k in 0..j.nout {
        let o = &b[k]
        mut len = len + buf_len(&o.res)
        mut count = count + o.count
    }
    if len > 268430000 { mut r = graph_fail("the results of one value are too large") }
    let f: msg = graph_frame('V', j.edge, count, 8 + len)
    __mem_store(f + 32, j.value)
    let at: i64 = f + 40
    for k in 0..j.nout {
        let o = &b[k]
        mut r = msg_move(at, buf_ptr(&o.res), buf_len(&o.res))
        mut at = at + buf_len(&o.res)
        mut r = buf_free(&o.res)
    }
    let d: i64 = __malloc(16)
    if d == 0 { mut r = graph_fail("not enough memory") }
    __mem_store(d, f)
    __mem_store(d + 8, 0)
    if g_gr_dones == 0 { mut g_gr_dones = d } else { __mem_store(g_gr_dones_end + 8, d) }
    mut g_gr_dones_end = d
    for k in 0..j.nout {
        let o = &b[k]
        let x = graph_e(o.edge)
        mut x.writers = x.writers - 1
        if x.writers == 0 { mut r = graph_no_writer(x, 0) }
    }
    mut r = 0
}

// The frames that graph_job_done has made, as a list to send: the caller
// holds the lock, and sends them when it has given it back.
fn graph_dones() (r: i64) {
    mut r = g_gr_dones
    mut g_gr_dones = 0
    mut g_gr_dones_end = 0
}
