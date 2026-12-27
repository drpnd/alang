// lib/graph/record.al: a file of lib/graph.al, which imports it: record
// and replay: what the sources gave, kept in a file and given again.

// --- record and replay ----------------------------------------------------------
//
// PROGRAM --graph-record=FILE ARGUMENTS keeps in FILE what the sources of
// the graph give, the nodes that read no edge: each edge that only sources
// write gets a channel of its own, which they write, and graph_recorder
// writes every value that comes there into the record before it hands it
// on.  PROGRAM --graph-replay=FILE ARGUMENTS starts no source: for each of
// those edges graph_replayer sends the values of the record again, in
// their order, and ends the edge.  When the graph gives the same output in
// every run (--emit-graph, "repeat"), the replay gives the output of the
// run that was recorded.
//
// The record: "AGR1", the number of edges of the graph (4 bytes), then
// for each value the number of its edge and the length of its bytes (4
// bytes each, the lowest first) and the bytes: 8 for a number or a bool,
// those of a struct, of a message, or the text of a string.

let g_gr_record: i64 = 0    // the path of --graph-record, or 0
let g_gr_replay: i64 = 0    // the path of --graph-replay, or 0
let g_gr_tap: i64 = 0       // 1 with --graph-tap (the live view)
let g_gr_rbuf: *Buf = 0     // what goes into the record, under the lock
let g_gr_rlock: i64 = 0     //   g_gr_rlock (a word of the heap)
let g_gr_rfd: i64 = -1   // the record, open for writing
let g_gr_rdata: *Buf = 0    // the record of --graph-replay

// The edge e cannot go into a record (the compiler says so for slices,
// addresses and the structs that hold them).
fn graph_no_record(e: i64) (r: i64) {
    let edge = graph_e(e)
    mut edge.norec = 1
    mut r = 0
}

// Before the copies are counted: the edges that only sources write, and
// with --graph-replay the sources that do not start.
fn graph_rec_prepare() (r: i64) {
    mut r = 0
    if g_gr_part != 0 || __target_os() == TARGET_WEB { mut r = graph_fail("--graph-record and --graph-replay are for a graph that runs in one process") }
    // for each edge: 1 when a source writes it, 2 when another node does
    let w: i64 = __malloc(g_gr_edges * 8 + 8)
    for k in 0..g_gr_edges { __mem_store(w + k * 8, 0) }
    for i in 0..g_gr_nodes {
        let n = &g_gr_node[i]
        let how: i64 = 2
        if n.reads == 0 { mut how = 1 }
        let p: i64 = n.writes
        while p != 0 {
            let port = graph_p(p)
            __mem_store(w + port.edge * 8, __mem_load(w + port.edge * 8) | how)
            mut p = port.next
        }
    }
    for k in 0..g_gr_edges {
        let e = &g_gr_edge[k]
        if __mem_load(w + k * 8) == 1 {
            if e.norec == 1 { mut r = graph_fail(__str_cat(__str_cat("--graph-record: the values of the edge ", graph_end_of(k, 0)), " are slices or addresses, which mean nothing in another run")) }
            mut e.rec = 1
        }
        if __mem_load(w + k * 8) == 3 && g_gr_replay != 0 {
            mut r = graph_fail(__str_cat(__str_cat("--graph-replay: a source and another node write one edge, which ", graph_end_of(k, 0)), " writes"))
        }
    }
    if g_gr_replay != 0 {
        for i in 0..g_gr_nodes {
            let n = &g_gr_node[i]
            if n.reads == 0 && n.writes != 0 { mut n.skip = 1 }
        }
        mut r = graph_rec_read()
    }
    if g_gr_record != 0 {
        mut g_gr_rfd = __os_create(g_gr_record, 420)
        if g_gr_rfd < 0 { mut r = graph_fail(__str_cat("--graph-record: cannot write the file ", g_gr_record)) }
        mut g_gr_rbuf = __malloc(24)
        mut r = buf_init(g_gr_rbuf, 65536)
        mut r = buf_str(g_gr_rbuf, "AGR1")
        mut r = graph_rec_u32(g_gr_rbuf, g_gr_edges)
        mut g_gr_rlock = __malloc(8)
        __mem_store(g_gr_rlock, 0)
    }
    mut r = __release(w, g_gr_edges * 8 + 8)
}

// 4 bytes of v, the lowest first, into b.
fn graph_rec_u32(b: *Buf, v: i64) (r: i64) {
    for k in 0..4 { mut r = buf_byte(b, (v >> (k * 8)) & 255) }
}
fn graph_rec_get32(p: i64) (r: i64) {
    mut r = 0
    for k in 0..4 { mut r = r | (__byte_load(p, k) << (k * 8)) }
}

// The record of --graph-replay into memory; the graph has as many edges.
fn graph_rec_read() (r: i64) {
    let fd: i64 = __os_open(g_gr_replay, 0)
    if fd < 0 { mut r = graph_fail(__str_cat("--graph-replay: cannot open the file ", g_gr_replay)) }
    mut g_gr_rdata = __malloc(24)
    mut r = buf_init(g_gr_rdata, 65536)
    let n: i64 = 1
    while n > 0 {
        if buf_room(g_gr_rdata, 65536) == 0 { mut r = graph_fail("not enough memory") }
        mut n = __os_read(fd, buf_ptr(g_gr_rdata) + buf_len(g_gr_rdata), 65536)
        if n > 0 { mut g_gr_rdata.len = buf_len(g_gr_rdata) + n }
    }
    mut r = __os_close(fd)
    let p: i64 = buf_ptr(g_gr_rdata)
    if buf_len(g_gr_rdata) < 8 || __byte_load(p, 0) != 'A' || __byte_load(p, 1) != 'G' || __byte_load(p, 2) != 'R' || __byte_load(p, 3) != '1' {
        mut r = graph_fail(__str_cat(g_gr_replay, ": no record of a graph (--graph-record)"))
    }
    if graph_rec_get32(p + 4) != g_gr_edges {
        mut r = graph_fail(__str_cat(g_gr_replay, ": the record is of another graph"))
    }
    mut r = 0
}

// When the scheduler is there: a recorder or a replayer for each edge
// that only sources write.
fn graph_rec_start() (r: i64) {
    mut r = 0
    for k in 0..g_gr_edges {
        let e = &g_gr_edge[k]
        if e.rec == 1 {
            let c: i64 = 0
            if g_gr_replay != 0 {
                mut c = __coro_create(graph_replayer, e, k)
            } else {
                let tap: i64 = __chan_create(e.size)
                if tap == 0 { mut r = graph_fail("not enough memory") }
                mut e.wr = tap
                mut c = __coro_create(graph_recorder, e, k, tap)
            }
            mut g_gr_left = g_gr_left + 1
            mut r = graph_help(c)
        }
    }
}

// The values at p (m of them) of the edge e, number k, into the record.
fn graph_rec_put(e: *GraphEdge, k: i64, p: i64, m: i64) (r: i64) {
    while __atomic_swap(g_gr_rlock, 1) != 0 { }
    let b = g_gr_rbuf
    mut r = 0
    for i in 0..m {
        let v: i64 = __mem_load(p + i * 8)
        mut r = graph_rec_u32(b, k)
        if e.is_msg == 1 {
            let n: i64 = 0
            if v != 0 { mut n = msg_len(v) }
            mut r = graph_rec_u32(b, n)
            if n > 0 { mut r = buf_add(b, msg_bytes(v)) }
        } else if e.box > 0 {
            mut r = graph_rec_u32(b, e.box)
            mut r = buf_add(b, view([u8], v, e.box))
        } else if graph_same(e.type, "string") == 1 {
            let n: i64 = 0
            if v != 0 { mut n = __str_len(v) }
            mut r = graph_rec_u32(b, n)
            if n > 0 { mut r = buf_add(b, view([u8], v, n)) }
        } else {
            mut r = graph_rec_u32(b, 8)
            __mem_store(p + i * 8, v)
            mut r = buf_add(b, view([u8], p + i * 8, 8))
        }
    }
    if buf_len(b) > 1048576 { mut r = graph_rec_flush(0) }
    __atomic_store(g_gr_rlock, 0)
}

// What the record has so far into its file; at the end (last 1) it is
// closed.  The caller holds the lock, or the graph has ended.
fn graph_rec_flush(last: i64) (r: i64) {
    mut r = graph_bytes_out(g_gr_rfd, 0, buf_ptr(g_gr_rbuf), buf_len(g_gr_rbuf))
    if r != 0 { mut r = graph_fail(__str_cat("--graph-record: cannot write to the file ", g_gr_record)) }
    mut r = buf_clear(g_gr_rbuf)
    if last == 1 { mut r = __os_close(g_gr_rfd) }
}

// --graph-record: what the sources send to the channel tap goes into the
// record and on to the edge e, number k.
coro graph_recorder(e: *GraphEdge, k: i64, tap: i64) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let buf: i64 = __malloc(512)
    let to: i64 = e.rd
    let s: i64 = 0
    let open: i64 = 1
    while __chan_wait_recv(tap) == 1 {
        let m: i64 = __chan_recv_n(tap, buf, 64)
        mut s = graph_rec_put(e, k, buf, m)
        let sent: i64 = 0
        while sent < m {
            let w: i64 = 0
            if open == 1 { mut w = __chan_send_n(to, buf + sent * 8, m - sent) } else { mut w = -1 }
            if w > 0 {
                mut sent = sent + w
            } else if w < 0 {
                // nobody reads the edge: the sources hear it too
                for i in sent..m { mut s = graph_free(e, __mem_load(buf + i * 8)) }
                mut sent = m
                if open == 1 { mut s = __chan_close(tap) }
                mut open = 0
            } else {
                __mem_store(me + 40, to)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
    }
    mut s = __chan_close(to)
    mut s = __release(buf, 512)
}

// --graph-replay: the values of the edge e, number k, from the record,
// and then its end.
coro graph_replayer(e: *GraphEdge, k: i64) (r: stream<i32>) {
    let p: i64 = buf_ptr(g_gr_rdata) + 8
    let end: i64 = buf_ptr(g_gr_rdata) + buf_len(g_gr_rdata)
    let s: i64 = 0
    let open: i64 = 1
    while open == 1 && p + 8 <= end {
        let j: i64 = graph_rec_get32(p)
        let n: i64 = graph_rec_get32(p + 4)
        if p + 8 + n > end { mut n = end - p - 8 }
        if j == k {
            let v: i64 = 0
            if e.is_msg == 1 {
                mut v = i64(msg_new(n))
                if v == 0 { mut s = graph_fail("not enough memory") }
                mut s = msg_move(v + 16, p + 8, n)
            } else if e.box > 0 {
                mut v = graph_box(p + 8, e.box)
            } else if graph_same(e.type, "string") == 1 {
                mut v = __malloc(n + 1)
                mut s = msg_move(v, p + 8, n)
                __byte_store(v, n, 0)
            } else {
                mut v = __mem_load(p + 8)
            }
            if __chan_send_b(e.wr, v) != 1 {
                mut s = graph_free(e, v)
                mut open = 0
            }
        }
        mut p = p + 8 + n
    }
    mut s = __chan_close(e.wr)
}
