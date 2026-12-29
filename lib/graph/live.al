// lib/graph/live.al: a file of lib/graph.al, which imports it: the live
// view (--graph-live) and the counters (--graph-stats): values per
// second, the slow node.

// --- the live view ----------------------------------------------------------
//
// PROGRAM --graph-live=WHERE ARGUMENTS runs the graph and says what it does:
// a line of JSON about every 100 ms, and one at its end, to WHERE, a
// descriptor (a number) or a file.  tools/graphview (graphedit.py) runs a
// program so and draws the lines on its graph (FORMAT.md, "The live
// view").  A thread of its own writes them; on a page there is none.
//
//   {"graph":"main","t":1200,"end":0,"workers":4,"busy":1,
//    "nodes":[{"name":"square","in":[["main",2]],"copies":4,"run":1,
//              "value":3,"room":0,"io":0,"done":0,
//              "waits":"a value of the edge work"}, ...],
//    "edges":[{"name":"work","in":[["main",0]],"size":8,"len":8,
//              "writers":1,"readers":4}, ...]}
//
// "in" says where a node or an edge stands: the use of a graph in a
// graph, each [BLOCK, NUMBER], down to the node itself, number NUMBER
// among the nodes (or edges) of the block BLOCK, as --emit-graph has them.
// The copies of a node are counted by what they do: run (or may run),
// wait for a value (value), for room in an edge (room), for a descriptor
// (io), or have ended (done).  The nodes and edges of the copies that one
// spawn node started are summed, "of" of them; the spawn node itself has
// "spawn":{"live":L,"made":M}.

struct GraphLive {
    copies: i64,
    run: i64,
    value: i64,
    room: i64,
    io: i64,
    done: i64,
    wait: i64,          // the coroutine of a copy that waits for an edge
    len: i64,           // for an edge: the values in it, its size, and
    size: i64,          // how many copies of nodes still write it and
    writers: i64,       // read it
    readers: i64
}

let g_gr_live: i64 = 0      // the descriptor of the live view, plus 1
let g_gr_stats: i64 = 0     // 1 with --graph-stats: a table at the end
let g_gr_stat: i64 = 0      // for each node of the graph 64 bytes: how
                            //   many samples found its copies running,
                            //   waiting for a value, for room, for a
                            //   descriptor; then the same four at the
                            //   last line
let g_gr_estat: i64 = 0     // for each edge 32 bytes: the samples that
                            //   found it full; at the last line the same,
                            //   and how many values had gone in
let g_gr_nsamp: i64 = 0     // the samples so far, and at the last line
let g_gr_lsamp: i64 = 0
let g_gr_lt: i64 = 0        // the time of the last line
let g_gr_samp: *GraphLive = 0   // what a sample of one copy found
let g_gr_t0: i64 = 0        // when the graph started
let g_gr_snap: i64 = 0      // the number of the line
let g_gr_lives: *GraphLive = 0  // sums of the copies of spawn nodes
let g_gr_live_room: i64 = 0

// --graph-live=WHERE: w is the address of WHERE.
fn graph_live_to(w: i64) (r: i64) {
    let i: i64 = 0
    let fd: i64 = 0
    let num: i64 = 1
    if __byte_load(w, 0) == 0 { mut num = 0 }
    while __byte_load(w, i) != 0 {
        let c: i64 = __byte_load(w, i)
        if c < '0' || c > '9' { mut num = 0 }
        if num == 1 { mut fd = fd * 10 + c - '0' }
        mut i = i + 1
    }
    if num == 0 {
        mut fd = __os_create(w, 420)
        if fd < 0 { mut r = graph_fail("--graph-live: cannot write the file") }
    }
    mut g_gr_live = fd + 1
    mut r = 0
}

// The uses of graphs down to the use u (a GraphTag), each [BLOCK,NUMBER],.
fn graph_live_path(b: *Buf, u: i64) (r: i64) {
    mut r = 0
    if u != 0 {
        let t: *GraphTag = u
        mut r = graph_live_path(b, t.up)
        mut r = buf_str(b, "[\"")
        mut r = buf_str(b, t.g)
        mut r = buf_str(b, "\",")
        mut r = buf_num(b, t.at)
        mut r = buf_str(b, "],")
    }
}

// ,"in":[...] of what stands as number at in the block of the use u.
fn graph_live_in(b: *Buf, u: i64, at: i64) (r: i64) {
    let blk: string = g_gr_name
    if u != 0 {
        let t: *GraphTag = u
        mut blk = t.name
    }
    mut r = buf_str(b, ",\"in\":[")
    mut r = graph_live_path(b, u)
    mut r = buf_str(b, "[\"")
    mut r = buf_str(b, blk)
    mut r = buf_str(b, "\",")
    mut r = buf_num(b, at)
    mut r = buf_str(b, "]]")
}

// The copy c of a node in the sums a: of the graph (t 0), or of the
// copy t that spawn started.
fn graph_live_count(a: *GraphLive, c: *GraphCopy, t: i64) (r: i64) {
    mut a.copies = a.copies + 1
    mut r = 0
    if c.co == 0 {
        mut a.done = a.done + 1
    } else if __coro_done(c.co) == 1 {
        mut a.done = a.done + 1
    } else {
        let co: i64 = graph_waiter(c)
        let why: i64 = __mem_load(co + 32)
        // a coroutine that a send or a receive let go on keeps its
        // note until it runs again: what it waited for is there, so it
        // may run (the words of a channel: ASSEMBLY.md).  A worker may
        // run it meanwhile: it clears both words and its receive puts
        // the value it took at +40.  So the word +40 is looked into only
        // when it is the channel of an edge of the graph, or of the copy
        // t, whose memory stays while the line holds the lock
        // (graph_hold; graph_sample, every 2 ms, holds none).
        let ch: i64 = __mem_load(co + 40)
        let look: i64 = graph_main_chan(ch)
        if look == 0 && t != 0 && g_gr_sampling == 0 {
            mut look = graph_inst_chan(t, ch)
        }
        if (why == 1 || why == 2) && look == 1 {
            if __mem_load(ch + 40) != 0 { mut why = 0 }
            if why == 2 && __chan_len(ch) > 0 { mut why = 0 }
            if why == 1 && __chan_len(ch) < __mem_load(ch) { mut why = 0 }
        }
        if why == 1 || why == 4 { mut a.room = a.room + 1 }
        if why == 2 { mut a.value = a.value + 1 }
        // a descriptor until a time: 5 + 256 * the time
        if why > 4 && (why & 255) == 5 { mut why = 3 }
        if why == 3 { mut a.io = a.io + 1 }
        if why != 1 && why != 2 && why != 3 && why != 4 { mut a.run = a.run + 1 }
        if (why == 1 || why == 2) && a.wait == 0 { mut a.wait = co }
    }
}

// The edge e in the sums a.
fn graph_live_edge(a: *GraphLive, e: *GraphEdge) (r: i64) {
    mut a.copies = a.copies + 1
    if e.rd != 0 { mut a.len = a.len + __chan_len(e.rd) }
    mut a.size = a.size + e.size
    mut a.writers = a.writers + e.writers
    mut a.readers = a.readers + e.readers
    mut r = 0
}

// A node of the line: n with the sums a, of copies that spawn started
// (0: a node of the graph).
fn graph_live_node(b: *Buf, n: *GraphNode, a: *GraphLive, of: i64) (r: i64) {
    mut r = buf_str(b, "{\"name\":\"")
    if of > 0 {
        mut r = buf_str(b, n.short)
    } else {
        mut r = buf_str(b, n.name)
    }
    mut r = buf_byte(b, '"')
    mut r = graph_live_in(b, n.tag, n.at)
    mut r = buf_str(b, ",\"copies\":")
    mut r = buf_num(b, a.copies)
    mut r = buf_str(b, ",\"run\":")
    mut r = buf_num(b, a.run)
    mut r = buf_str(b, ",\"value\":")
    mut r = buf_num(b, a.value)
    mut r = buf_str(b, ",\"room\":")
    mut r = buf_num(b, a.room)
    mut r = buf_str(b, ",\"io\":")
    mut r = buf_num(b, a.io)
    mut r = buf_str(b, ",\"done\":")
    mut r = buf_num(b, a.done)
    if n.fails > 0 {
        mut r = buf_str(b, ",\"failed\":")
        mut r = buf_num(b, n.fails)
    }
    if n.memo != 0 && n.mfar < 2 {
        mut r = buf_str(b, ",\"memo\":{\"hits\":")
        mut r = buf_num(b, __atomic_load(&n.hits))
        mut r = buf_str(b, ",\"misses\":")
        mut r = buf_num(b, __atomic_load(&n.misses))
        mut r = buf_byte(b, '}')
    }
    if of > 0 {
        mut r = buf_str(b, ",\"of\":")
        mut r = buf_num(b, of)
    }
    if a.wait != 0 {
        let why: i64 = __mem_load(a.wait + 32)
        let s: *GraphSpawn = n.spawn
        mut r = buf_str(b, ",\"waits\":\"")
        if why == 2 && s != 0 && __mem_load(a.wait + 40) == s.room {
            mut r = buf_str(b, "one of those it started to end")
        } else {
            if why == 1 { mut r = buf_str(b, "room in ") } else { mut r = buf_str(b, "a value of ") }
            mut r = graph_edge_text(b, __mem_load(a.wait + 40))
        }
        mut r = buf_byte(b, '"')
    }
    if of == 0 { mut r = graph_live_time(b, n) }
    if n.spawn != 0 && of == 0 {
        let s: *GraphSpawn = n.spawn
        mut r = buf_str(b, ",\"spawn\":{\"live\":")
        mut r = buf_num(b, s.live)
        mut r = buf_str(b, ",\"made\":")
        mut r = buf_num(b, s.made)
        mut r = buf_byte(b, '}')
    }
    mut r = buf_byte(b, '}')
}

fn graph_live_edge_out(b: *Buf, e: *GraphEdge, a: *GraphLive, of: i64) (r: i64) {
    mut r = buf_str(b, "{\"name\":\"")
    mut r = buf_str(b, e.name)
    mut r = buf_byte(b, '"')
    mut r = graph_live_in(b, e.tag, e.at)
    mut r = buf_str(b, ",\"size\":")
    mut r = buf_num(b, a.size)
    mut r = buf_str(b, ",\"len\":")
    mut r = buf_num(b, a.len)
    mut r = buf_str(b, ",\"writers\":")
    mut r = buf_num(b, a.writers)
    mut r = buf_str(b, ",\"readers\":")
    mut r = buf_num(b, a.readers)
    if of == 0 { mut r = graph_live_flow(b, e) }
    if of == 0 && g_gr_tap == 1 { mut r = graph_live_tap(b, e) }
    if of > 0 {
        mut r = buf_str(b, ",\"of\":")
        mut r = buf_num(b, of)
    }
    mut r = buf_byte(b, '}')
}

// --graph-tap: the last values that went into the edge e, up to 4, the
// newest last, for an edge of numbers or bool.  The ring of its channel
// keeps them in its slots until newer ones come; the thread looks without
// a lock, so a value may be one that comes at that moment.
fn graph_live_tap(b: *Buf, e: *GraphEdge) (r: i64) {
    mut r = 0
    let c: i64 = e.rd
    if c != 0 && e.box == 0 && e.is_msg == 0 && graph_same(e.type, "string") == 0 {
        let cap: i64 = __mem_load(c)
        let sent: i64 = __mem_load(c + 80 + cap * 8)
        let head: i64 = __mem_load(c + 8)
        let k: i64 = 4
        if k > cap { mut k = cap }
        if k > sent { mut k = sent }
        mut r = buf_str(b, ",\"last\":[")
        for j in 0..k {
            let at: i64 = (head - k + j + cap * 2) % cap
            let v: i64 = __mem_load(c + 80 + at * 8)
            if j > 0 { mut r = buf_byte(b, ',') }
            let c0: i64 = __byte_load(e.type, 0)
            if c0 == 'f' {
                // a float: its digits; a number JSON cannot say is null
                let t: string = __str_fmt_f64(__f64_from_bits(v))
                if __byte_load(t, 0) == 'n' || __byte_load(t, 0) == 'i' || __byte_load(t, 1) == 'i' {
                    mut r = buf_str(b, "null")
                } else {
                    mut r = buf_str(b, t)
                }
            } else if c0 == 'b' {
                if v != 0 { mut r = buf_str(b, "true") } else { mut r = buf_str(b, "false") }
            } else if c0 == 'u' && __byte_load(e.type, 1) == '6' {
                mut r = buf_str(b, __str_fmt_u64(v))
            } else {
                mut r = buf_num(b, v)
            }
        }
        mut r = buf_byte(b, ']')
    }
}

// --- counters: values per second and the slow node --------------------------
//
// With --graph-live or --graph-stats the thread of the live view looks at
// the graph every 2 ms: what each copy of a node of the graph does (runs,
// waits for a value, for room, for a descriptor), and which edges are
// full.  The runtime counts the values that go into every channel (the
// word behind its slots).  A line of the live view says for each node of
// the graph the share of the time since the line before in each state,
// and for each edge how many values went in, how many a second, and how
// often it was full.  The node that limits the graph runs most of the
// time and seldom waits for room, while another one waits: the nodes
// before it wait for room, those behind it for values (as Flink marks the
// operators under backpressure).

// The number of node n of the graph (not of a copy that spawn started),
// or -1; the same for the edge e.
fn graph_node_no(n: *GraphNode) (r: i64) {
    let d: i64 = i64(n) - i64(g_gr_node)
    mut r = -1
    if d >= 0 && d < g_gr_nodes * __size_of(GraphNode) { mut r = d / __size_of(GraphNode) }
}
fn graph_edge_no(e: *GraphEdge) (r: i64) {
    let d: i64 = i64(e) - i64(g_gr_edge)
    mut r = -1
    if d >= 0 && d < g_gr_edges * __size_of(GraphEdge) { mut r = d / __size_of(GraphEdge) }
}

// How many values have gone into the channel ch (the word behind its
// slots, ASSEMBLY.md), and into the edge e.
fn graph_chan_sent(ch: i64) (r: i64) {
    mut r = 0
    if ch != 0 { mut r = __mem_load(ch + 80 + __mem_load(ch) * 8) }
}
fn graph_sent(e: *GraphEdge) (r: i64) {
    mut r = graph_chan_sent(e.wr)
    if e.wr == 0 { mut r = graph_chan_sent(e.rd) }
}

// 1 when ch is the channel of an edge of the graph (not of a copy that
// spawn started), whose memory stays while the graph runs.
fn graph_main_chan(ch: i64) (r: i64) {
    mut r = 0
    if ch != 0 {
        for i in 0..g_gr_edges {
            let e = &g_gr_edge[i]
            if e.rd == ch || e.wr == ch { mut r = 1 }
        }
    }
}

// 1 when ch is the channel of an edge of the copy t that spawn started.
fn graph_inst_chan(t: *GraphInst, ch: i64) (r: i64) {
    mut r = 0
    if ch != 0 {
        let eb: *GraphEdge = t.edge
        for k in 0..t.edges {
            let e = &eb[k]
            if e.rd == ch || e.wr == ch { mut r = 1 }
        }
    }
}

// One look at the graph: what each copy of its nodes does, and which of
// its edges are full.
let g_gr_sampling: i64 = 0  // 1 while graph_sample looks
fn graph_sample() (r: i64) {
    let a: *GraphLive = g_gr_samp
    mut g_gr_sampling = 1
    for k in 0..g_gr_cos {
        let c = &g_gr_co[k]
        if c.node < 4294967296 {
            mut *a = GraphLive { copies: 0 }
            mut r = graph_live_count(a, c, 0)
            let st: i64 = g_gr_stat + c.node * 64
            __mem_store(st, __mem_load(st) + a.run)
            __mem_store(st + 8, __mem_load(st + 8) + a.value)
            __mem_store(st + 16, __mem_load(st + 16) + a.room)
            __mem_store(st + 24, __mem_load(st + 24) + a.io)
        }
    }
    for i in 0..g_gr_edges {
        let e = &g_gr_edge[i]
        if e.rd != 0 {
            if __chan_len(e.rd) >= e.size { __mem_store(g_gr_estat + i * 32, __mem_load(g_gr_estat + i * 32) + 1) }
        }
    }
    mut g_gr_nsamp = g_gr_nsamp + 1
    mut g_gr_sampling = 0
    mut r = 0
}

// The share in thousandths of the time that the copies of node i spent in
// the state f (0 running, 1 waiting for a value, 2 for room, 3 for a
// descriptor): since the last line, or with whole 1 since the start.
fn graph_share(i: i64, f: i64, whole: i64) (r: i64) {
    let st: i64 = g_gr_stat + i * 64
    let d: i64 = __mem_load(st + f * 8)
    let ns: i64 = g_gr_nsamp
    let n = &g_gr_node[i]
    if whole == 0 {
        mut d = d - __mem_load(st + 32 + f * 8)
        mut ns = ns - g_gr_lsamp
    }
    mut r = 0
    if ns > 0 && n.here > 0 { mut r = d * 1000 / (ns * n.here) }
}

// The node that limits the graph since the last line (whole 0) or since
// the start (1): it runs at least half of the time and waits for room
// less than a fifth of it, and another node waits for a third of the time
// or more.  The one that runs most, or -1.
fn graph_slow(whole: i64) (r: i64) {
    let best: i64 = 0
    let waits: i64 = 0
    mut r = -1
    if g_gr_stat != 0 {
        for i in 0..g_gr_nodes {
            let busy: i64 = graph_share(i, 0, whole)
            if busy >= 500 && graph_share(i, 2, whole) < 200 && busy > best {
                mut best = busy
                mut r = i
            }
        }
        for i in 0..g_gr_nodes {
            if i != r && graph_share(i, 1, whole) + graph_share(i, 2, whole) >= 300 { mut waits = 1 }
        }
        if waits == 0 { mut r = -1 }
    }
}

// ,"time":{...} and "slow" of node n in a line of the live view.
fn graph_live_time(b: *Buf, n: *GraphNode) (r: i64) {
    let i: i64 = graph_node_no(n)
    mut r = 0
    if i >= 0 && g_gr_stat != 0 && g_gr_nsamp > g_gr_lsamp {
        mut r = buf_str(b, ",\"time\":{\"run\":")
        mut r = buf_num(b, graph_share(i, 0, 0) / 10)
        mut r = buf_str(b, ",\"value\":")
        mut r = buf_num(b, graph_share(i, 1, 0) / 10)
        mut r = buf_str(b, ",\"room\":")
        mut r = buf_num(b, graph_share(i, 2, 0) / 10)
        mut r = buf_str(b, ",\"io\":")
        mut r = buf_num(b, graph_share(i, 3, 0) / 10)
        mut r = buf_byte(b, '}')
        if graph_slow(0) == i { mut r = buf_str(b, ",\"slow\":true") }
    }
}

// ,"sent":N,"rate":R,"full":P of edge e in a line of the live view.
fn graph_live_flow(b: *Buf, e: *GraphEdge) (r: i64) {
    let i: i64 = graph_edge_no(e)
    mut r = 0
    if i >= 0 && g_gr_estat != 0 {
        let sent: i64 = graph_sent(e)
        let dt: i64 = __clock_ns() - g_gr_lt
        let ns: i64 = g_gr_nsamp - g_gr_lsamp
        mut r = buf_str(b, ",\"sent\":")
        mut r = buf_num(b, sent)
        if dt > 0 {
            mut r = buf_str(b, ",\"rate\":")
            mut r = buf_num(b, (sent - __mem_load(g_gr_estat + i * 32 + 16)) * 1000 / (dt / 1000000 + 1))
        }
        if ns > 0 {
            mut r = buf_str(b, ",\"full\":")
            mut r = buf_num(b, (__mem_load(g_gr_estat + i * 32) - __mem_load(g_gr_estat + i * 32 + 8)) * 100 / ns)
        }
        if e.full != 0 {
            mut r = buf_str(b, ",\"dropped\":")
            mut r = buf_num(b, graph_dropped(e))
        }
    }
}

// After a line: what the next one counts from.
fn graph_live_mark() (r: i64) {
    mut r = 0
    if g_gr_stat != 0 {
        for i in 0..g_gr_nodes {
            let st: i64 = g_gr_stat + i * 64
            for f in 0..4 { __mem_store(st + 32 + f * 8, __mem_load(st + f * 8)) }
        }
        for i in 0..g_gr_edges {
            __mem_store(g_gr_estat + i * 32 + 8, __mem_load(g_gr_estat + i * 32))
            __mem_store(g_gr_estat + i * 32 + 16, graph_sent(&g_gr_edge[i]))
        }
        mut g_gr_lsamp = g_gr_nsamp
        mut g_gr_lt = __clock_ns()
    }
}

// s, then spaces up to w bytes.
fn graph_pad(b: *Buf, s: string, w: i64) (r: i64) {
    let n: i64 = buf_cstr_len(s)
    mut r = buf_str(b, s)
    while n < w {
        mut r = buf_byte(b, ' ')
        mut n = n + 1
    }
}

// The number v right aligned in w bytes, with the text t behind it.
fn graph_rnum(b: *Buf, v: i64, w: i64, t: string) (r: i64) {
    let s: string = __str_fmt_int(v)
    let n: i64 = buf_cstr_len(s)
    while n < w {
        mut r = buf_byte(b, ' ')
        mut n = n + 1
    }
    mut r = buf_str(b, s)
    mut r = buf_str(b, t)
}

// --graph-stats: the table of the whole run, on the error output.
fn graph_stats() (r: i64) {
    let b: *Buf = __malloc(24)
    let t: i64 = __clock_ns() - g_gr_t0
    mut r = buf_init(b, 4096)
    mut r = buf_str(b, "graph ")
    mut r = buf_str(b, g_gr_name)
    mut r = buf_str(b, ": ")
    mut r = buf_num(b, t / 1000000)
    mut r = buf_str(b, " ms on ")
    mut r = buf_num(b, __mem_load(g_gr_q + 80))
    mut r = buf_str(b, " threads, ")
    mut r = buf_num(b, g_gr_nsamp)
    mut r = buf_str(b, " looks\n  node                        copies    run  value   room    i/o\n")
    for i in 0..g_gr_nodes {
        let n = &g_gr_node[i]
        if n.here > 0 {
            mut r = buf_str(b, "  ")
            mut r = graph_pad(b, n.name, 26)
            mut r = graph_rnum(b, n.here, 8, "")
            for f in 0..4 { mut r = graph_rnum(b, (graph_share(i, f, 1) + 5) / 10, 6, "%") }
            if n.fails > 0 {
                mut r = buf_str(b, "  failed ")
                mut r = buf_num(b, n.fails)
            }
            if n.memo != 0 && n.mfar < 2 {
                // the calls that the memo table had, and those that ran
                // (memo on another host: those of the node itself)
                mut r = buf_str(b, "  memo ")
                mut r = buf_num(b, __atomic_load(&n.hits))
                mut r = buf_str(b, " hits, ")
                mut r = buf_num(b, __atomic_load(&n.misses))
                mut r = buf_str(b, " misses")
            }
            mut r = buf_byte(b, '\n')
        }
    }
    mut r = buf_str(b, "  edge                          values  per second   full\n")
    for i in 0..g_gr_edges {
        let e = &g_gr_edge[i]
        if e.rd != 0 || e.wr != 0 {
            let sent: i64 = graph_sent(e)
            mut r = buf_str(b, "  ")
            if __byte_load(e.name, 0) != 0 {
                mut r = graph_pad(b, e.name, 24)
            } else {
                mut r = graph_pad(b, __str_cat(__str_cat(__str_cat("from ", graph_end_of(i, 0)), " to "), graph_end_of(i, 1)), 24)
            }
            mut r = graph_rnum(b, sent, 12, "")
            mut r = graph_rnum(b, sent * 1000 / (t / 1000000 + 1), 12, "")
            if g_gr_nsamp > 0 {
                mut r = graph_rnum(b, __mem_load(g_gr_estat + i * 32) * 100 / g_gr_nsamp, 6, "%")
            }
            if e.full != 0 {
                mut r = buf_str(b, "  dropped ")
                mut r = buf_num(b, graph_dropped(e))
            }
            mut r = buf_byte(b, '\n')
        }
    }
    let k: i64 = graph_slow(1)
    if k >= 0 {
        let n = &g_gr_node[k]
        mut r = buf_str(b, "  the node that limits the graph: ")
        mut r = buf_str(b, n.name)
        mut r = buf_str(b, ", which runs ")
        mut r = buf_num(b, (graph_share(k, 0, 1) + 5) / 10)
        mut r = buf_str(b, "% of the time while others wait\n")
    }
    if g_gr_ckw != 0 { mut r = graph_ck_stats(b) }
    mut r = graph_write(2, buf_ptr(b), buf_len(b))
    mut r = buf_free(b)
}

// The sums of the copies that spawn started: for the GraphSpawn s, from
// s.acc on, one GraphLive for each node of a copy, then one for each edge.
fn graph_live_sums(t: *GraphInst) (r: *GraphLive) {
    let s: *GraphSpawn = t.spawn
    let want: i64 = t.nodes + t.edges
    if s.mark != g_gr_snap {
        mut s.mark = g_gr_snap
        mut s.first = i64(t)
        if want > s.acc_room {
            if s.acc != 0 { let e: i64 = __release(s.acc, s.acc_room * __size_of(GraphLive)) }
            mut s.acc_room = want + 8
            mut s.acc = __malloc(s.acc_room * __size_of(GraphLive))
            if s.acc == 0 { let e: i64 = graph_fail("not enough memory") }
        }
        for k in 0..s.acc_room * __size_of(GraphLive) / 8 { __mem_store(s.acc + k * 8, 0) }
    }
    let f: *GraphInst = s.first
    mut r = s.acc
    // a copy with more nodes or edges than the first is left out
    if t.nodes > f.nodes || t.edges > f.edges { mut r = 0 }
}

// The line of the live view into b.
fn graph_live_json(b: *Buf, end: i64) (r: i64) {
    let first: i64 = 1
    let a: *GraphLive = __malloc(__size_of(GraphLive))
    mut g_gr_snap = g_gr_snap + 1
    mut r = buf_str(b, "{\"graph\":\"")
    mut r = buf_str(b, g_gr_name)
    mut r = buf_str(b, "\",\"t\":")
    mut r = buf_num(b, (__clock_ns() - g_gr_t0) / 1000000)
    mut r = buf_str(b, ",\"end\":")
    mut r = buf_num(b, end)
    mut r = buf_str(b, ",\"workers\":")
    mut r = buf_num(b, __mem_load(g_gr_q + 80))
    mut r = buf_str(b, ",\"busy\":")
    mut r = buf_num(b, __mem_load(g_gr_q + 104))
    mut r = buf_str(b, ",\"nodes\":[")
    for i in 0..g_gr_nodes {
        mut *a = GraphLive { copies: 0 }
        for k in 0..g_gr_cos {
            let c = &g_gr_co[k]
            if c.node == i { mut r = graph_live_count(a, c, 0) }
        }
        if i > 0 { mut r = buf_byte(b, ',') }
        mut r = graph_live_node(b, &g_gr_node[i], a, 0)
        mut first = 0
    }
    // the copies that spawn started, summed by the spawn node that started
    // them, and their own spawn nodes
    for j in 0..g_gr_nslot {
        let t: *GraphInst = __mem_load(g_gr_insts + j * 8)
        if t != 0 {
            let sums: *GraphLive = graph_live_sums(t)
            let cb: *GraphCopy = t.co
            if sums != 0 {
                let s: *GraphSpawn = t.spawn
                let f: *GraphInst = s.first
                for k in 0..t.cos {
                    let c = &cb[k]
                    mut r = graph_live_count(&sums[c.node & 4294967295], c, i64(t))
                }
                let eb: *GraphEdge = t.edge
                for k in 0..t.edges { mut r = graph_live_edge(&sums[f.nodes + k], &eb[k]) }
            }
        }
    }
    for j in 0..g_gr_nslot {
        let t: *GraphInst = __mem_load(g_gr_insts + j * 8)
        if t != 0 {
            let s: *GraphSpawn = t.spawn
            let nb: *GraphNode = t.node
            if s.first == i64(t) {
                let sums: *GraphLive = s.acc
                for k in 0..t.nodes {
                    if first == 0 { mut r = buf_byte(b, ',') }
                    mut r = graph_live_node(b, &nb[k], &sums[k], s.live)
                    mut first = 0
                }
            }
            // a spawn node of a copy says how many it started
            for k in 0..t.nodes {
                let n = &nb[k]
                if n.spawn != 0 {
                    mut *a = GraphLive { copies: 0 }
                    if first == 0 { mut r = buf_byte(b, ',') }
                    mut r = graph_live_node(b, n, a, 0)
                    mut first = 0
                }
            }
        }
    }
    mut r = buf_str(b, "],\"edges\":[")
    mut first = 1
    for i in 0..g_gr_edges {
        mut *a = GraphLive { copies: 0 }
        let e = &g_gr_edge[i]
        mut r = graph_live_edge(a, e)
        if i > 0 { mut r = buf_byte(b, ',') }
        mut r = graph_live_edge_out(b, e, a, 0)
        mut first = 0
    }
    for j in 0..g_gr_nslot {
        let t: *GraphInst = __mem_load(g_gr_insts + j * 8)
        if t != 0 {
            let s: *GraphSpawn = t.spawn
            if s.first == i64(t) {
                let sums: *GraphLive = s.acc
                let eb: *GraphEdge = t.edge
                for k in 0..t.edges {
                    if first == 0 { mut r = buf_byte(b, ',') }
                    mut r = graph_live_edge_out(b, &eb[k], &sums[t.nodes + k], s.live)
                    mut first = 0
                }
            }
        }
    }
    mut r = buf_str(b, "]}\n")
    mut r = __release(i64(a), __size_of(GraphLive))
}

// The thread of the live view: a line about every 100 ms, and the last
// one when graph_live_stop asks for it.
fn graph_live_loop(x: i64) (r: i64) {
    let b: *Buf = __malloc(24)
    let more: i64 = 1
    mut r = buf_init(b, 65536)
    while more == 1 {
        let k: i64 = 0
        while k < 50 && __atomic_load(g_gr_lockw + 8) == 0 {
            mut r = __poll(0, 0, 2)
            mut r = graph_sample()
            mut k = k + 1
        }
        let end: i64 = __atomic_load(g_gr_lockw + 8)
        if end == 1 { mut r = graph_sample() }
        mut r = 0
        if g_gr_live > 0 {
            mut r = buf_clear(b)
            mut r = graph_hold()
            mut r = graph_live_json(b, end)
            mut r = graph_let_go()
            mut r = graph_write(g_gr_live - 1, buf_ptr(b), buf_len(b))
        }
        if end == 0 { let m: i64 = graph_live_mark() }
        if end == 1 || r != 0 {
            __atomic_store(g_gr_lockw + 16, 1)
            mut more = 0
        }
    }
    mut r = 0
}

fn graph_live_start() (r: i64) {
    mut r = 0
    if (g_gr_live > 0 || g_gr_stats == 1) && __target_os() != TARGET_WEB {
        mut g_gr_t0 = __clock_ns()
        mut g_gr_lt = g_gr_t0
        mut g_gr_stat = __malloc(g_gr_nodes * 64 + 64)
        mut g_gr_estat = __malloc(g_gr_edges * 32 + 32)
        mut g_gr_samp = __malloc(__size_of(GraphLive))
        if __thread_spawn(graph_live_loop, 0) != 1 {
            mut g_gr_live = 0
            mut g_gr_stats = 0
        }
    }
}

// The graph has ended: the last line, written before the program ends.
fn graph_live_stop() (r: i64) {
    let k: i64 = 0
    mut r = 0
    if (g_gr_live > 0 || g_gr_stats == 1) && __target_os() != TARGET_WEB {
        __atomic_store(g_gr_lockw + 8, 1)
        while __atomic_load(g_gr_lockw + 16) == 0 && k < 5000 {
            mut r = __poll(0, 0, 1)
            mut k = k + 1
        }
        if g_gr_stats == 1 { mut r = graph_stats() }
    }
}
