// lib/graph/describe.al: a file of lib/graph.al, which imports it: the
// description of a graph, which the function of a graph block gives:
// its edges, nodes and ports, the graphs in it, the first values of
// edges, the JSON of it for the daemon; graph_begin, graph_run.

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

// A table of records of size bytes at p, of which used are in use, with
// room for more records: the table, which has moved.
fn graph_grow(p: i64, used: i64, room: i64, size: i64) (r: i64) {
    mut r = __malloc(room * size)
    if r < 4096 { let e: i64 = graph_fail("not enough memory") }
    if p != 0 {
        let e: i64 = msg_move(r, p, used * size)
        mut e = __release(p, used * size)
    }
}

// How many records a table that had room for n gets.
fn graph_more_room(n: i64) (r: i64) {
    mut r = n * 2
    if r < 64 { mut r = 64 }
}

fn graph_begin(name: string, argc: i64, argv: i64) (r: i64) {
    // a graph that a function runs after another one: the tables start
    // empty again (what the one before had stays where it is)
    if g_gr_use != 0 {
        mut g_gr_edges = 0
        mut g_gr_nodes = 0
        mut g_gr_ports = 1
        mut g_gr_depth = 0
        mut g_gr_cos = 0
        mut g_gr_left = 0
        mut g_gr_run = 0
        mut g_gr_busy = 0
        mut g_gr_keep = 0
        mut g_gr_group = 0
        mut g_gr_workers = 0
        mut g_gr_copy = 0
        mut g_gr_made = 0
        mut g_gr_spawns = 0
        mut g_gr_links = 0
        mut g_gr_ebb = 0
        mut g_gr_nslot = 0
        mut g_gr_free = 0
        mut g_gr_mk = 0
        mut g_gr_dones = 0
        mut g_gr_dones_end = 0
        mut g_gr_fpn = 0
        mut g_gr_stat = 0
        mut g_gr_estat = 0
        mut g_gr_nsamp = 0
        mut g_gr_lsamp = 0
        mut g_gr_names = 0
        mut g_gr_word = 0
        if g_gr_ck_cli == 0 { mut g_gr_ck = 0 }
        mut g_gr_ckw = 0
        mut g_gr_ck_tick = 0
        mut g_gr_ck_in = 0
        mut g_gr_ck_seq = 0
    }
    mut g_gr_name = name
    mut g_gr_argc = argc
    mut g_gr_argv = argv
    mut g_gr_use = __malloc(64 * __size_of(GraphUse))
    mut g_gr_lockw = __malloc(64)
    mut g_gr_lockc = __chan_create(1)
    mut r = __chan_send(g_gr_lockc, 1)
    mut r = msg_init()
    if argc > 0 {
        let first: i64 = __mem_load(argv)
        if graph_starts(first, "part:") == 1 { mut g_gr_part = first + 5 }
    }
    // --graph, --graph-live=WHERE and --graph-stats: the arguments of the
    // graph stand behind them
    let more: i64 = 1
    while more == 1 && g_gr_argc > 1 {
        let a: i64 = __mem_load(g_gr_argv + 8)
        mut more = 0
        if graph_same(a, "--graph") == 1 {
            mut g_gr_show = 1
            mut more = 1
        } else if graph_starts(a, "--graph-live=") == 1 {
            mut r = graph_live_to(a + 13)
            mut more = 1
        } else if graph_same(a, "--graph-stats") == 1 {
            mut g_gr_stats = 1
            mut more = 1
        } else if graph_starts(a, "--graph-record=") == 1 {
            mut g_gr_record = a + 15
            mut more = 1
        } else if graph_starts(a, "--graph-replay=") == 1 {
            mut g_gr_replay = a + 15
            mut more = 1
        } else if graph_same(a, "--graph-tap") == 1 {
            mut g_gr_tap = 1
            mut more = 1
        } else if graph_starts(a, "--graph-checkpoint=") == 1 {
            mut r = graph_ck_option(a + 19)
            mut more = 1
        }
        if more == 1 {
            mut g_gr_argc = g_gr_argc - 1
            mut g_gr_argv = g_gr_argv + 8
        }
    }
}

// The lock of the tables while the graph runs: spawn adds to them, and
// graph_ends looks at them.  It is a channel with one token: a coroutine
// takes it with while __chan_recv_b(g_gr_lockc) != 1 { } in its own code,
// so that it waits as for a value (a function would not wait,
// ASSEMBLY.md), and gives it back with __chan_send(g_gr_lockc, 1).
//
// The thread of the live view does not take it: a coroutine that waited
// for a token that a thread outside the scheduler holds would look to the
// scheduler as if the graph could not go on.  With the live view, the
// holder of the token also takes graph_hold, a lock that it waits for by
// looking again, and so does the thread, for the time of a line.
fn graph_hold() (r: i64) {
    let n: i64 = 0
    mut r = 0
    if g_gr_live > 0 {
        while __atomic_swap(g_gr_lockw + 24, 1) != 0 {
            mut n = 0
            while __atomic_load(g_gr_lockw + 24) != 0 {
                mut n = n + 1
                if n > 100 {
                    mut r = __thread_yield()
                    mut n = 0
                }
            }
        }
    }
}
fn graph_let_go() (r: i64) {
    if g_gr_live > 0 { __atomic_store(g_gr_lockw + 24, 0) }
    mut r = 0
}

// The records of the edge, the node and the port with the number e, i, p:
// in the tables of the graph, or of a copy that spawn started.
fn graph_inst_of(x: i64) (r: *GraphInst) {
    mut r = __mem_load(g_gr_insts + ((x >> 32) - 1) * 8)
}
fn graph_e(e: i64) (r: *GraphEdge) {
    if e < 4294967296 {
        mut r = &g_gr_edge[e]
    } else {
        let t: *GraphInst = graph_inst_of(e)
        let b: *GraphEdge = t.edge
        mut r = &b[e & 4294967295]
    }
}
fn graph_n(i: i64) (r: *GraphNode) {
    if i < 4294967296 {
        mut r = &g_gr_node[i]
    } else {
        let t: *GraphInst = graph_inst_of(i)
        let b: *GraphNode = t.node
        mut r = &b[i & 4294967295]
    }
}
fn graph_p(p: i64) (r: *GraphPort) {
    if p < 4294967296 {
        mut r = &g_gr_port[p]
    } else {
        let t: *GraphInst = graph_inst_of(p)
        let b: *GraphPort = t.port
        mut r = &b[p & 4294967295]
    }
}

// n bytes of zeros: from the arena of the copy that spawn describes, or
// from the heap.
fn graph_mem(n: i64) (r: i64) {
    if g_gr_mk == 0 {
        mut r = __malloc(n)
    } else {
        mut r = __arena_take(g_gr_mk.arena, n)
        if r != 0 { for k in 0..(n + 7) / 8 { __mem_store(r + k * 8, 0) } }
    }
    if r == 0 { mut r = graph_fail("not enough memory") }
}

// A string of a copy that spawn describes lives in its arena.
fn graph_keep_str(s: string) (r: string) {
    mut r = s
    if g_gr_mk != 0 { mut r = __arena_str(s, g_gr_mk.arena) }
}

// The name of a node or an edge of the graph that is described now.
fn graph_full(name: string) (r: string) {
    mut r = name
    if g_gr_depth > 0 && __byte_load(name, 0) != 0 {
        let u = &g_gr_use[g_gr_depth - 1]
        mut r = graph_keep_str(__str_cat(u.prefix, name))
    }
}

// The block that has what is described now, and its GraphTag.
fn graph_block() (r: string) {
    mut r = g_gr_name
    if g_gr_depth > 0 {
        let u = &g_gr_use[g_gr_depth - 1]
        let t: *GraphTag = u.tag
        mut r = t.name
    }
}
fn graph_tag() (r: i64) {
    mut r = 0
    if g_gr_depth > 0 {
        let u = &g_gr_use[g_gr_depth - 1]
        mut r = u.tag
    }
}

// What follows, up to graph_leave, describes a graph that stands in the
// one described so far as the node name, number at of its block: number
// copy of its copies, on the host ("": the host of the graph around it).
fn graph_enter(name: string, host: string, copy: i64, at: i64) (r: i64) {
    if g_gr_depth >= 64 { mut r = graph_fail("graphs stand in graphs 64 deep at most") }
    let u = &g_gr_use[g_gr_depth]
    let h: string = host
    let p: string = name
    let tag: *GraphTag = graph_mem(__size_of(GraphTag))
    mut *tag = GraphTag { up: graph_tag(), g: graph_block(), at: at, name: name }
    if copy > 0 { mut p = __str_cat(__str_cat(name, "#"), __str_fmt_int(copy)) }
    mut p = __str_cat(p, ".")
    if g_gr_depth > 0 {
        let around = &g_gr_use[g_gr_depth - 1]
        mut p = __str_cat(around.prefix, p)
        if __byte_load(h, 0) == 0 { mut h = around.host }
    }
    if __byte_load(h, 0) == 0 { mut h = "here" }
    mut *u = GraphUse { prefix: graph_keep_str(p), host: h, copy: g_gr_copy, tag: i64(tag) }
    mut g_gr_copy = copy
    mut g_gr_depth = g_gr_depth + 1
    mut r = 0
}

fn graph_leave() (r: i64) {
    mut g_gr_depth = g_gr_depth - 1
    let u = &g_gr_use[g_gr_depth]
    mut g_gr_copy = u.copy
    mut r = 0
}

// How many copies a graph in a graph has: n, which is 1 or more.
fn graph_uses(n: i64) (r: i64) {
    if n < 1 || n > 4096 { mut r = graph_fail("a graph in a graph has 1 to 4096 copies") }
    mut r = n
}

// A table of a copy that spawn describes grows in its arena.
fn graph_mk_grow(p: i64, used: i64, room: i64, size: i64) (r: i64) {
    mut r = graph_mem(room * size)
    if p != 0 { let e: i64 = msg_move(r, p, used * size) }
}

// One more edge: its number.  at is its number among the edges of its
// block.
fn graph_edge(name: string, type: string, size: i64, box: i64, at: i64) (r: i64) {
    if size < 1 { mut r = graph_fail("the size of an edge is at least 1") }
    if size > 1048576 { mut r = graph_fail("the size of an edge is at most 1048576") }
    let e: *GraphEdge = 0
    if g_gr_mk == 0 {
        if g_gr_edges >= 65535 { mut r = graph_fail("a graph has at most 65535 edges") }
        if g_gr_edges >= g_gr_edge_room {
            let room: i64 = graph_more_room(g_gr_edge_room)
            mut g_gr_edge = graph_grow(i64(g_gr_edge), g_gr_edges, room, __size_of(GraphEdge))
            mut g_gr_edge_room = room
        }
        mut e = &g_gr_edge[g_gr_edges]
        mut r = g_gr_edges
        mut g_gr_edges = g_gr_edges + 1
    } else {
        let t: *GraphInst = g_gr_mk
        if t.edges >= t.edge_room {
            let room: i64 = t.edge_room * 2 + 8
            mut t.edge = graph_mk_grow(i64(t.edge), t.edges, room, __size_of(GraphEdge))
            mut t.edge_room = room
        }
        let b: *GraphEdge = t.edge
        mut e = &b[t.edges]
        mut r = ((t.slot + 1) << 32) + t.edges
        mut t.edges = t.edges + 1
    }
    mut *e = GraphEdge { name: graph_full(name), type: type, size: size, is_msg: graph_same(type, "msg"), box: box, tag: graph_tag(), at: at }
}

// The values of the edge e name objects of the store (lib/store.al) at
// the bytes that refs spells: "0b,48o," is the byte and b for a Ref<T> of
// a blob, t for a Ref<Tree>, o for a StoreObj.  The compiler writes this
// call for an edge of such a type.  A daemon that runs the graph reads it
// in the description: such an edge does not go from one daemon to
// another, since the objects are in the store of one machine
// (dfvm/daemon/DAEMON.md, "The store").
fn graph_edge_refs(e: i64, refs: string) (r: i64) {
    let edge = graph_e(e)
    mut edge.refs = refs
    mut r = 0
}

// One more node: its number.  The host "" is the host of the graph that
// the node stands in, and here in the graph of the program.  at is its
// number among the nodes of its block.
fn graph_node(name: string, host: string, copies: i64, at: i64) (r: i64) {
    if copies < 0 || copies > 4096 { mut r = graph_fail("a node has 1 to 4096 copies, or 0 for one per processor") }
    let n: *GraphNode = 0
    if g_gr_mk == 0 {
        if g_gr_nodes >= g_gr_node_room {
            let room: i64 = graph_more_room(g_gr_node_room)
            mut g_gr_node = graph_grow(i64(g_gr_node), g_gr_nodes, room, __size_of(GraphNode))
            mut g_gr_node_room = room
        }
        mut n = &g_gr_node[g_gr_nodes]
        mut r = g_gr_nodes
        mut g_gr_nodes = g_gr_nodes + 1
    } else {
        let t: *GraphInst = g_gr_mk
        if __byte_load(host, 0) != 0 { mut r = graph_fail(__str_cat(name, ": a graph that spawn starts runs on the host of spawn, so its nodes name no host")) }
        if t.nodes >= t.node_room {
            let room: i64 = t.node_room * 2 + 8
            mut t.node = graph_mk_grow(i64(t.node), t.nodes, room, __size_of(GraphNode))
            mut t.node_room = room
        }
        let b: *GraphNode = t.node
        mut n = &b[t.nodes]
        mut r = ((t.slot + 1) << 32) + t.nodes
        mut t.nodes = t.nodes + 1
    }
    let h: string = host
    if __byte_load(h, 0) == 0 {
        mut h = "here"
        if g_gr_depth > 0 {
            let u = &g_gr_use[g_gr_depth - 1]
            mut h = u.host
        }
    }
    mut *n = GraphNode { name: graph_full(name), host: h, copies: copies, short: name, tag: graph_tag(), at: at }
}

// What the host of node i must have: needs, in the words of lib/host.al
// ("macos,aarch64,mlx"), and why it needs here, the machine that starts
// the graph, when it does: the call of its code or the place of a source
// that keeps it there ("__os_open in load_rows").  The compiler writes
// this call for every node (SYNTAX.md, "The hosts that a node needs").
fn graph_needs(i: i64, needs: string, why: string) (r: i64) {
    let n = graph_n(i)
    mut n.needs = 0
    mut n.local = 0
    if __byte_load(needs, 0) != 0 { mut n.needs = needs }
    if __byte_load(why, 0) != 0 { mut n.local = why }
    mut r = 0
}

// A graph that runs as one program runs every node here: each has what
// it needs, or the graph fails at its start and says who needs what.
fn graph_needs_here() (r: i64) {
    let has: *Buf = 0
    let lack: *Buf = __malloc(24)
    let i: i64 = 0
    mut r = buf_init(lack, 64)
    while i < g_gr_nodes {
        let n = &g_gr_node[i]
        if n.needs != 0 && n.skip == 0 {
            if has == 0 {
                mut has = __malloc(24)
                mut r = buf_init(has, 64)
                host_words(has)
            }
            mut r = buf_clear(lack)
            if host_lacks(view([u8], n.needs, __str_len(n.needs)), buf_view(has), lack) > 0 {
                let b: *Buf = __malloc(24)
                mut r = buf_init(b, 256)
                mut r = buf_str(b, n.name)
                mut r = buf_str(b, " needs ")
                mut r = buf_add(b, buf_view(lack))
                mut r = buf_str(b, ", which this machine lacks (it has ")
                mut r = buf_add(b, buf_view(has))
                mut r = buf_str(b, ")")
                mut r = buf_byte(b, 0)
                mut r = graph_fail(buf_ptr(b))
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The host of node i is a group.
fn graph_group(i: i64) (r: i64) {
    if g_gr_mk != 0 { mut r = graph_fail("a graph that spawn starts has no node on a group of hosts") }
    let n = graph_n(i)
    mut n.group = 1
    mut r = 0
}

// The edge e behind the ports that begin with first (0: there is none
// yet): the first port of the list.
fn graph_port(first: i64, e: i64) (r: i64) {
    let p: *GraphPort = 0
    let at: i64 = 0
    if g_gr_mk == 0 {
        if g_gr_ports >= g_gr_port_room {
            let room: i64 = graph_more_room(g_gr_port_room)
            mut g_gr_port = graph_grow(i64(g_gr_port), g_gr_ports, room, __size_of(GraphPort))
            mut g_gr_port_room = room
        }
        mut p = &g_gr_port[g_gr_ports]
        mut at = g_gr_ports
        mut g_gr_ports = g_gr_ports + 1
    } else {
        let t: *GraphInst = g_gr_mk
        if t.ports >= t.port_room {
            let room: i64 = t.port_room * 2 + 8
            mut t.port = graph_mk_grow(i64(t.port), t.ports, room, __size_of(GraphPort))
            mut t.port_room = room
        }
        let b: *GraphPort = t.port
        mut p = &b[t.ports]
        mut at = ((t.slot + 1) << 32) + t.ports
        mut t.ports = t.ports + 1
    }
    mut *p = GraphPort { edge: e, next: 0 }
    mut r = first
    if first == 0 {
        mut r = at
    } else {
        let last = graph_p(first)
        while last.next != 0 { mut last = graph_p(last.next) }
        mut last.next = at
    }
}
fn graph_in(i: i64, e: i64) (r: i64) {
    let n = graph_n(i)
    let first: i64 = n.reads
    let x: i64 = e
    if g_gr_mk != 0 && g_gr_group == 1 { mut x = graph_job_edge(e) }
    mut first = graph_port(first, x)
    // the table of nodes may not move, but that of ports may: n is still
    // the node
    mut n.reads = first
    mut r = 0
}
fn graph_out(i: i64, e: i64) (r: i64) {
    let n = graph_n(i)
    let first: i64 = n.writes
    let x: i64 = e
    if g_gr_mk != 0 && g_gr_group == 1 { mut x = graph_job_edge(e) }
    mut first = graph_port(first, x)
    mut n.writes = first
    mut r = 0
}

// The edge e holds n values when the graph starts (first: [...] and
// delay(V)): the channel that gets them, which the compiler sends them
// to; they go into the edge when its channel is made (graph_firsts_in).
let g_gr_fpend: i64 = 0     // the edges whose first values wait for
let g_gr_fpn: i64 = 0       //   their channel, 8 bytes each, how many,
let g_gr_fproom: i64 = 0    //   and how many fit
fn graph_firsts(e: i64, n: i64) (r: i64) {
    let edge = graph_e(e)
    if edge.first == 0 {
        if g_gr_fpn >= g_gr_fproom {
            let room: i64 = graph_more_room(g_gr_fproom)
            mut g_gr_fpend = graph_grow(g_gr_fpend, g_gr_fpn, room, 8)
            mut g_gr_fproom = room
        }
        __mem_store(g_gr_fpend + g_gr_fpn * 8, e)
        mut g_gr_fpn = g_gr_fpn + 1
        mut edge.first = __chan_create(edge.size)
        if edge.first == 0 { mut r = graph_fail("not enough memory") }
    }
    if __chan_len(edge.first) + n > edge.size {
        let b: *Buf = __malloc(24)
        mut r = buf_init(b, 128)
        mut r = buf_str(b, "the edge ")
        mut r = buf_str(b, edge.name)
        mut r = buf_str(b, " holds ")
        mut r = buf_num(b, edge.size)
        mut r = buf_str(b, " values, fewer than its first values")
        mut r = buf_byte(b, 0)
        mut r = graph_fail(buf_ptr(b))
    }
    mut r = edge.first
}

// The first values of the edges that have their channels now go into
// them: those of the graph (graph_link), or of a copy that spawn started.
fn graph_firsts_in() (r: i64) {
    let k: i64 = 0
    while k < g_gr_fpn {
        let e = graph_e(__mem_load(g_gr_fpend + k * 8))
        let into: i64 = e.wr
        if into == 0 { mut into = e.rd }
        while __chan_len(e.first) > 0 {
            let v: i64 = __chan_recv(e.first)
            if into != 0 {
                if __chan_send(into, v) != 1 { mut r = graph_fail(__str_cat(e.name, ": no room for the first values of the edge")) }
            }
        }
        mut r = __chan_free(e.first)
        mut e.first = 0
        mut k = k + 1
    }
    mut g_gr_fpn = 0
    mut r = 0
}

// The edge e drops a value when it is full (NAME = chan<T>(N, full: ...)):
// 1 the new one, 2 the oldest one.  Its channel says so behind its count
// of values (dfvm_rt.al, "Channels"), with the bytes of a struct that a
// dropped value gives back.
fn graph_edge_full(e: i64, how: i64) (r: i64) {
    let edge = graph_e(e)
    mut edge.full = how
    mut r = 0
}
fn graph_full_set(e: *GraphEdge) (r: i64) {
    mut r = 0
    if e.rd != 0 {
        let cap: i64 = __mem_load(e.rd)
        __mem_store(e.rd + 88 + cap * 8, e.full | (e.box << 8))
    }
}

// How many values the edge e has dropped when it was full.
fn graph_dropped(e: *GraphEdge) (r: i64) {
    mut r = 0
    if e.full != 0 && e.rd != 0 {
        let cap: i64 = __mem_load(e.rd)
        mut r = __mem_load(e.rd + 96 + cap * 8)
    }
}

// The closure f makes the coroutine of a copy of node i: graph_run calls
// it once for every copy that runs here.
fn graph_made(i: i64, f: i64) (r: i64) {
    let n = graph_n(i)
    mut n.made = f
    mut r = 0
}

// Node i is spawn NAME: for every value of the edge it reads it calls the
// closure that graph_made gave it, which makes a coroutine (kind 0) or
// describes a new copy of a graph (kind 1); at most limit of them run at
// once (0: no limit).
fn graph_spawns(i: i64, kind: i64, limit: i64) (r: i64) {
    if limit < 0 { mut r = graph_fail("spawn NAME[N] starts at most N at once: N is 1 or more") }
    let n = graph_n(i)
    let s: *GraphSpawn = graph_mem(__size_of(GraphSpawn))
    mut *s = GraphSpawn { node: i, f: n.made, kind: kind, limit: limit, inst: i64(g_gr_mk) }
    if limit > 0 {
        mut s.room = __chan_create(limit)
        for k in 0..limit { let e: i64 = __chan_send(s.room, 1) }
    }
    mut s.ended = __chan_create(64)
    mut n.spawn = i64(s)
    mut g_gr_spawns = g_gr_spawns + 1
    mut r = 0
}

// 1 when the host is one of this part.
fn graph_here(host: string) (r: i64) {
    mut r = 0
    if g_gr_part == 0 {
        mut r = 1
    } else {
        let p: i64 = g_gr_part
        let more: i64 = 1
        while more == 1 {
            if graph_starts(p, host) == 1 {
                let c: i64 = __byte_load(p, buf_cstr_len(host))
                if c == 0 || c == '+' || c == '[' { mut r = 1 }
            }
            while __byte_load(p, 0) != 0 && __byte_load(p, 0) != '+' { mut p = p + 1 }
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
        while __byte_load(p, 0) != 0 && __byte_load(p, 0) != '[' { mut p = p + 1 }
        if __byte_load(p, 0) == '[' {
            mut p = p + 1
            while __byte_load(p, 0) >= '0' && __byte_load(p, 0) <= '9' {
                mut r = r * 10 + __byte_load(p, 0) - '0'
                mut p = p + 1
            }
        }
    }
}

fn graph_json_ports(b: *Buf, first: i64) (r: i64) {
    let n: i64 = 0
    let p: i64 = first
    while p != 0 {
        let port = &g_gr_port[p]
        if n > 0 { mut r = buf_byte(b, ',') }
        mut r = buf_num(b, port.edge)
        mut p = port.next
        mut n = n + 1
    }
    mut r = n
}

// The text s into the string of JSON in b: \" and \\ for " and \, and
// a space for any byte below 32.
fn graph_json_text(b: *Buf, s: string) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while __byte_load(s, i) != 0 {
        let c: i64 = __byte_load(s, i)
        if c == '"' || c == '\\' { mut r = buf_byte(b, '\\') }
        if c < 32 { mut c = ' ' }
        mut r = buf_byte(b, c)
        mut i = i + 1
    }
}

// The description of the graph as JSON in the buffer b.
fn graph_json(b: *Buf) (r: i64) {
    let i: i64 = 0
    mut r = buf_str(b, "{\"graph\":\"")
    mut r = buf_str(b, g_gr_name)
    // the version of the frames; a daemon refuses another one
    mut r = buf_str(b, "\",\"version\":2,\"edges\":[")
    while i < g_gr_edges {
        let e = &g_gr_edge[i]
        if i > 0 { mut r = buf_byte(b, ',') }
        mut r = buf_str(b, "{\"name\":\"")
        mut r = buf_str(b, e.name)
        mut r = buf_str(b, "\",\"type\":\"")
        // between hosts a struct is a message of its bytes
        if e.box > 0 { mut r = buf_str(b, "msg\",\"of\":\"") }
        mut r = buf_str(b, e.type)
        mut r = buf_str(b, "\",\"size\":")
        mut r = buf_num(b, e.size)
        if e.refs != 0 {
            mut r = buf_str(b, ",\"refs\":\"")
            mut r = buf_str(b, e.refs)
            mut r = buf_byte(b, '"')
        }
        mut r = buf_byte(b, '}')
        mut i = i + 1
    }
    mut r = buf_str(b, "],\"nodes\":[")
    mut i = 0
    while i < g_gr_nodes {
        let n = &g_gr_node[i]
        if i > 0 { mut r = buf_byte(b, ',') }
        mut r = buf_str(b, "{\"name\":\"")
        mut r = buf_str(b, n.name)
        mut r = buf_str(b, "\",\"host\":\"")
        mut r = buf_str(b, n.host)
        mut r = buf_str(b, "\",\"copies\":")
        mut r = buf_num(b, n.copies)
        if n.group == 1 { mut r = buf_str(b, ",\"group\":true") }
        if n.spawn != 0 { mut r = buf_str(b, ",\"spawn\":true") }
        if n.needs != 0 {
            // what its host must have: the daemon compares it with what
            // it has
            mut r = buf_str(b, ",\"needs\":\"")
            mut r = buf_str(b, n.needs)
            mut r = buf_byte(b, '"')
        }
        if n.local != 0 {
            // why it stays on the machine that starts the graph
            mut r = buf_str(b, ",\"local\":\"")
            mut r = graph_json_text(b, n.local)
            mut r = buf_byte(b, '"')
        }
        if n.mcode != 0 {
            // NAME[memo]: the code whose calls the machine that starts
            // the graph keeps
            mut r = buf_str(b, ",\"memo\":\"")
            mut r = buf_str(b, n.mcode)
            mut r = buf_byte(b, '"')
            if n.mfloats == 1 { mut r = buf_str(b, ",\"floats\":true") }
            if n.merr == 1 { mut r = buf_str(b, ",\"err\":true") }
        }
        mut r = buf_str(b, ",\"reads\":[")
        mut r = graph_json_ports(b, n.reads)
        mut r = buf_str(b, "],\"writes\":[")
        mut r = graph_json_ports(b, n.writes)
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
        } else if graph_again(k) == 0 { mut r = -1 }
    }
}

// Node n runs copies copies here: count them at the edges of the ports
// that begin with first; way is 0 for the edges it writes, 1 for those it
// reads.
fn graph_count(first: i64, copies: i64, way: i64) (r: i64) {
    let p: i64 = first
    while p != 0 {
        let port = graph_p(p)
        let e = graph_e(port.edge)
        if way == 0 {
            mut e.writers = e.writers + copies
            if copies == 0 { mut e.far_writers = 1 }
        } else {
            mut e.readers = e.readers + copies
            if copies == 0 { mut e.far_readers = 1 }
        }
        mut p = port.next
    }
    mut r = 0
}

// The whole description is there: decide what runs here, and make the
// channels.
fn graph_link() (r: i64) {
    let i: i64 = 0
    let copies: i64 = 0
    if g_gr_show == 1 {
        let b: *Buf = __malloc(24)
        mut r = buf_init(b, 4096)
        mut r = graph_json(b)
        mut r = buf_byte(b, '\n')
        mut r = graph_write(1, buf_ptr(b), buf_len(b))
        mut r = __os_exit(0)
    }
    if g_gr_record != 0 || g_gr_replay != 0 { mut r = graph_rec_prepare() }
    // as one program, every node runs here (a part: its daemon has
    // looked)
    if g_gr_part == 0 { mut r = graph_needs_here() }
    while i < g_gr_nodes {
        let n = &g_gr_node[i]
        mut copies = 0
        if graph_here(n.host) == 1 && n.skip == 0 {
            mut copies = n.copies
            if copies == 0 { mut copies = __cpu_count() }
            if copies < 1 { mut copies = 1 }
            if n.group == 1 && g_gr_part != 0 {
                mut g_gr_group = 1
                if n.spawn != 0 { mut r = graph_group_spawn(n) }
            }
        }
        mut n.here = copies
        mut g_gr_left = g_gr_left + copies
        // a source that --graph-replay leaves out runs nowhere: its edges
        // stay here
        if n.skip == 0 { mut r = graph_count(n.writes, copies, 0) }
        mut r = graph_count(n.reads, copies, 1)
        if n.fail == GRAPH_FAIL_EDGE && copies > 0 {
            let fe = graph_e(n.fedge)
            mut fe.writers = fe.writers + copies
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_gr_edges {
        let e = &g_gr_edge[i]
        let size: i64 = e.size
        if g_gr_group == 1 {
            // all edges go through the daemon, which has at most so many
            // values in work here
            if e.readers > 0 { mut e.rd = __chan_create(size + e.readers + e.more) }
        }
        if g_gr_group == 1 { mut size = 0 }
        // an edge inside a run of functions (gp_fuse) has no node
        if e.writers + e.readers + e.far_writers + e.far_readers == 0 && e.first == 0 { mut size = 0 }
        if e.far_writers + e.far_readers == 0 && size > 0 {
            mut e.rd = __chan_create(size)
            mut e.wr = e.rd
        } else {
            if e.writers > 0 && size > 0 {
                mut e.wr = __chan_create(size)
                mut e.may = __chan_create(size)
            }
            if e.readers > 0 && size > 0 {
                mut e.rd = __chan_create(size)
                mut e.came = __chan_create(size)
            }
        }
        if e.full != 0 { mut r = graph_full_set(e) }
        mut i = i + 1
    }
    // checkpoints (checkpoint.al): what cannot be in such a graph, and the
    // checkpoint that it goes on from, whose edges hold what they held
    if g_gr_ck != 0 && g_gr_part == 0 && __target_os() != TARGET_WEB { mut r = graph_ck_prepare() }
    if g_gr_ck_in != 0 {
        mut r = graph_ck_edges_in()
    } else {
        mut r = graph_firsts_in()
    }
    mut g_gr_q = __sched_create()
    // a failure in a coroutine ends it, not the program (graph_failed)
    if g_gr_guards == 1 && __target_os() != TARGET_WEB { __mem_store(g_gr_q + 2296, 1) }
    // the values of the sources into a record, or from one
    if g_gr_record != 0 || g_gr_replay != 0 { mut r = graph_rec_start() }
    mut g_gr_room = g_gr_left + 8
    mut g_gr_co = __malloc(g_gr_room * __size_of(GraphCopy))
    if g_gr_part != 0 {
        mut g_gr_in = __malloc(24)
        mut r = buf_init(g_gr_in, 131072)
        let b: *Buf = __malloc(24)
        mut r = buf_init(b, 4096)
        mut r = buf_need(b, 16)
        mut r = graph_head(buf_ptr(b), 'G', 0, 0, 0)
        mut b.len = 16
        mut r = graph_json(b)
        mut r = graph_head(buf_ptr(b), 'G', 0, 0, buf_len(b) - 16)
        mut r = graph_write(0, buf_ptr(b), buf_len(b))
        if r != 0 { mut r = graph_lost() }
        mut r = buf_free(b)
    }
    mut r = 0
}

// The spawn node n runs on this host of a group: what it starts are
// GraphJob, and it works on as many values at once as it may start
// copies, or as the size of its edge without a limit.
fn graph_group_spawn(n: *GraphNode) (r: i64) {
    let s: *GraphSpawn = n.spawn
    let p = graph_p(n.reads)
    let e = graph_e(p.edge)
    let k: i64 = s.limit
    if k == 0 { mut k = e.size }
    mut s.group = 1
    mut e.more = e.more + k - 1
    mut r = 0
}

// In a copy that spawn started on a host of a group, or in a copy inside
// it: the edge of the copy that takes the place of the edge e of the spawn
// node, or e.
fn graph_job_edge(e: i64) (r: i64) {
    let t: *GraphInst = g_gr_mk
    mut r = e
    if e < 4294967296 {
        while t != 0 && t.job == 0 { mut t = t.up }
        if t != 0 {
            let j: *GraphJob = t.job
            let b: *GraphJobOut = j.out
            for k in 0..j.nout {
                let o = &b[k]
                if o.edge == e { mut r = o.mine }
            }
        }
    }
}

// 1 when the node i runs under graph_worker: on a host of a group, a node
// of the graph that is not spawn.
fn graph_worked(i: i64) (r: i64) {
    mut r = 0
    if g_gr_group == 1 && i < 4294967296 {
        let n = graph_n(i)
        if n.spawn == 0 { mut r = 1 }
    }
}

// The channels of the edge e for a node here.  On a host of a group they
// are those of the copy alone.
fn graph_reads(e: i64) (r: i64) {
    let x: i64 = e
    if g_gr_mk != 0 && g_gr_group == 1 { mut x = graph_job_edge(e) }
    let edge = graph_e(x)
    mut r = edge.rd
    if g_gr_group == 1 && x < 4294967296 { mut r = g_gr_work.rd }
    // a copy whose values are in order, or by a key
    if g_gr_order != 0 {
        let n: *GraphNode = g_gr_order
        if n.order == GRAPH_ORDERED { mut r = g_gr_work.rd }
        if n.order == GRAPH_BY_KEY { mut r = __mem_load(n.own + n.started * 8) }
    }
    // a copy with state reads the channel that its worker fills
    if g_gr_st != 0 {
        let st: *GraphState = g_gr_st
        mut r = st.rd
    }
}
fn graph_writes(e: i64) (r: i64) {
    let x: i64 = e
    if g_gr_mk != 0 && g_gr_group == 1 { mut x = graph_job_edge(e) }
    let edge = graph_e(x)
    mut r = edge.wr
    let worked: i64 = 0
    if g_gr_group == 1 && x < 4294967296 { mut worked = 1 }
    if g_gr_order != 0 {
        let n: *GraphNode = g_gr_order
        if n.order == GRAPH_ORDERED { mut worked = 1 }
    }
    if worked == 1 {
        let o = g_gr_work.outs
        while o.edge != x { mut o = &o[1] }
        mut r = o.ch
    }
    // a source with state sends to the channel that its worker hands on
    if g_gr_st != 0 {
        let st: *GraphState = g_gr_st
        if st.src == edge.wr { mut r = st.rd }
    }
}

// 1 while copies of node i are to be started here.
fn graph_more(i: i64) (r: i64) {
    let n = graph_n(i)
    mut r = 0
    mut g_gr_copy = n.started
    if n.started < n.here {
        mut r = 1
        if graph_worked(i) == 1 { mut g_gr_work = graph_work(n) }
        if n.order != 0 {
            mut g_gr_order = i64(n)
            mut r = graph_order_start(n)
            if n.order == GRAPH_ORDERED { mut g_gr_work = graph_work(n) }
            mut r = 1
        }
        if n.stsize > 0 {
            mut r = graph_state_start(n)
            mut r = 1
        }
    }
}

// The coroutine c is the next copy of node i.
fn graph_start(i: i64, c: i64) (r: i64) {
    let n = graph_n(i)
    let co: i64 = c
    let st0: i64 = g_gr_st
    let work0: i64 = 0
    if co == 0 { mut r = graph_fail("a node cannot start: not enough memory, or too many arguments") }
    if graph_worked(i) == 1 {
        mut g_gr_work.co = co
        mut co = __coro_create(graph_worker, g_gr_work)
        if co == 0 { mut r = graph_fail("not enough memory") }
    }
    if n.order == GRAPH_ORDERED {
        mut g_gr_work.co = co
        mut work0 = i64(g_gr_work)
        mut co = __coro_create(graph_oworker, g_gr_work, n)
        if co == 0 { mut r = graph_fail("not enough memory") }
    }
    if g_gr_st != 0 {
        let st: *GraphState = g_gr_st
        mut st.co = co
        if n.reads == 0 {
            // a source with state: its worker hands on what it sends
            mut co = __coro_create(graph_ssource, st)
        } else {
            mut co = __coro_create(graph_sworker, st)
        }
        if co == 0 { mut r = graph_fail("not enough memory") }
        mut g_gr_st = 0
    }
    mut g_gr_order = 0
    mut n.started = n.started + 1
    if i < 4294967296 {
        let k = &g_gr_co[g_gr_cos]
        mut *k = GraphCopy { co: co, node: i, part: g_gr_made, st: st0, work: work0 }
        mut g_gr_cos = g_gr_cos + 1
    } else {
        // a copy of a node of a copy that spawn started
        let t: *GraphInst = graph_inst_of(i)
        if t.cos >= t.co_room {
            let room: i64 = t.co_room * 2 + 8
            mut t.co = graph_mk_grow(i64(t.co), t.cos, room, __size_of(GraphCopy))
            mut t.co_room = room
        }
        let b: *GraphCopy = t.co
        let k = &b[t.cos]
        mut *k = GraphCopy { co: co, node: i, part: g_gr_made }
        mut r = graph_link_add(co, t, t.cos)
        mut t.cos = t.cos + 1
    }
    mut g_gr_made = 0
    __sched_spawn(g_gr_q, co)
    mut r = 0
}

// The coroutine of the next copy of node i: the closure of the node makes
// it; spawn NAME has a coroutine of this library.
fn graph_copy_of(i: i64) (r: i64) {
    let n = graph_n(i)
    if n.spawn != 0 {
        let s: *GraphSpawn = n.spawn
        let p = graph_p(n.reads)
        let e = graph_e(p.edge)
        mut s.box = e.box
        // the edges that its copies write, for graph_spawn_full, which
        // looks at them without the lock
        mut s.nout = graph_ports(n.writes)
        mut s.outs = graph_mem(s.nout * 16 + 16)
        let q: i64 = n.writes
        let k: i64 = 0
        while q != 0 {
            let port = graph_p(q)
            let o = graph_e(port.edge)
            __mem_store(s.outs + k * 16, o.wr)
            __mem_store(s.outs + k * 16 + 8, o.size)
            mut k = k + 1
            mut q = port.next
        }
        // on a host of a group it takes the values with their numbers
        let from: i64 = e.rd
        if s.group == 0 { mut from = graph_reads(p.edge) }
        mut r = __coro_create(graph_spawner, from, s)
    } else if n.first != 0 && n.started == 0 {
        mut r = n.first
    } else if n.mfar >= 2 {
        // a node of memo on another host (lib/graph_store.al)
        mut r = __call_fn(g_gr_memo_mk, i)
    } else {
        mut r = __call_fn(n.made)
    }
}

// A coroutine of this library.
fn graph_help(c: i64) (r: i64) {
    if c == 0 { mut r = graph_fail("not enough memory") }
    __sched_spawn(g_gr_q, c)
    mut r = 0
}

// The description is whole: start the nodes of this part, and run them.
fn graph_run() (r: i64) {
    let i: i64 = 0
    let web: i64 = 0
    if __target_os() == TARGET_WEB { mut web = 1 }
    mut r = graph_link()
    while i < g_gr_nodes {
        while graph_more(i) == 1 {
            let c: i64 = graph_copy_of(i)
            mut r = graph_start(i, c)
        }
        mut i = i + 1
    }
    mut g_gr_copy = 0
    // every coroutine that ends comes through this channel: with spawn,
    // up to 131072 may run at once (graph_instance)
    let ends: i64 = g_gr_left + g_gr_edges * 2 + 8
    if g_gr_spawns > 0 {
        mut ends = ends + 131072
        mut g_gr_links = __malloc(4096 * 8)
        mut g_gr_ebb = __chan_create(64)
    }
    mut g_gr_end = __chan_create(ends)
    // the scheduler sends every coroutine that has finished there
    __mem_store(g_gr_q + 2288, g_gr_end)
    if g_gr_part != 0 {
        mut g_gr_out = __chan_create(64)
        mut g_gr_word = __chan_create(1)
        mut i = 0
        while i < g_gr_edges {
            let e = &g_gr_edge[i]
            if e.far_writers + e.far_readers > 0 && g_gr_group == 0 {
                if e.writers > 0 {
                    mut r = graph_help(__coro_create(graph_sender, i))
                    mut g_gr_left = g_gr_left + 1
                }
                if e.readers > 0 {
                    mut r = graph_help(__coro_create(graph_receiver, i))
                    mut g_gr_left = g_gr_left + 1
                }
            }
            mut i = i + 1
        }
        mut r = graph_help(__coro_create(graph_writer))
        let h: i64 = __malloc(16 + g_gr_edges * 8)
        mut r = graph_head(h, 'R', 0, 0, g_gr_edges * 8)
        mut i = 0
        while i < g_gr_edges {
            let e = &g_gr_edge[i]
            __mem_store(h + 16 + i * 8, e.readers + e.more)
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
    if g_gr_ckw != 0 { mut r = graph_ck_start() }
    if web == 1 {
        mut i = graph_go()
        mut r = 0
        if i > 0 && g_gr_part == 0 && g_gr_keep == 0 { mut r = graph_stuck() }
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
        // a part waits for its daemon as well; alone, a graph in which
        // every node waits has come to its end
        // (with checkpoints graph_ckpointer looks for that, and holds the
        // sources at times, whose wait is no end)
        if g_gr_part == 0 && g_gr_keep == 0 && g_gr_ckw == 0 { __mem_store(g_gr_q + 88, 1) }
        mut r = graph_live_start()
        mut i = __sched_run(g_gr_q)
        mut r = graph_live_stop()
        if g_gr_record != 0 { mut r = graph_rec_flush(1) }
        mut r = 0
        if i > 0 && __mem_load(g_gr_q + 96) == 1 { mut r = graph_stuck() }
        // the graph has ended well: its checkpoint goes
        if g_gr_ckw != 0 { mut r = graph_ck_remove() }
        // the graph has ended well: the names of its sinks of the store
        // (a part swaps them when its daemon says so, graph_ends)
        if g_gr_names > 0 && g_gr_end_f != 0 && g_gr_part == 0 { mut r = __call_fn(g_gr_end_f) }
    }
}
