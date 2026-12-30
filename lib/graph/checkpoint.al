// lib/graph/checkpoint.al: a file of lib/graph.al, which imports it:
// checkpoints of a whole graph, and a graph that goes on from its last one.

// --- checkpoints ---------------------------------------------------------------
//
// let k: i64 = graph_checkpoint(PLACE, SECONDS) in the block graph, or
// PROGRAM --graph-checkpoint=PLACE[,SECONDS] ARGUMENTS (which wins, and
// =off turns them off), keeps the state of the whole graph in PLACE every
// SECONDS: "file:PATH", a file of this machine, which each checkpoint
// replaces in one step.  A program that finds a checkpoint there when it
// starts goes on from it; when the graph has ended well, the checkpoint is
// removed.  SYNTAX.md, "Checkpoints", has the rules.
//
// A checkpoint is taken at a quiet moment (graph_ckpointer).  The sources
// hold: each waits at the place where all that it sent is on its edge,
// and what it keeps says where it goes on (the byte of its file, the next
// tick, the state of a source with state).  The other nodes take what is
// on the edges until each one waits for a value, between two values.
// Then nothing runs: the scheduler has no coroutine to run, no worker
// runs one but the worker of the checkpoint, and none waits for a
// descriptor or the time (graph_ck_idle).  The checkpoint takes what the
// edges hold, the state of each copy of a node that has one, and where
// each source and each sink of a file is; the counts of the steps of the
// workers show that nothing ran while it read.  Then the sources go on,
// and the checkpoint goes to its place.  A source that waits for room in
// its edge is at such a place too; any other node that waits for room, or
// for a value in the middle of its work, keeps the moment from coming, and
// after three looks at a graph in which nothing runs the checkpoint is
// left for the next time.
//
// The library knows the state of its parts, of a node with state
// (NAME[state]), and of a coroutine of the program that keeps nothing from
// one value to the next (the compiler says so: graph_keeps).  A graph with
// any other node has no checkpoints, and says which node it is.  The
// program that goes on from a checkpoint may be another build of the same
// graph: what is compared is its shape (the nodes with their copies and
// the sizes of their state, the edges with their types and sizes) and its
// arguments.
//
// The checkpoint, all numbers with the lowest byte first:
//
//   "AGC1", 4 bytes the version (1), 8 bytes its number
//   the shape of the graph: 4 bytes its length, the text
//   4 bytes how many arguments, and each: 4 bytes its length, the text
//   4 bytes how many entries, and each: 1 byte its kind, 3 bytes 0, 4
//   bytes a, 4 bytes b, 4 bytes length, and that many bytes
//
// The entries: 'E' what the edge a holds, b values, each its length in 4
// bytes and its bytes (as the record of --graph-record has them); 'S' the
// state of copy b of node a, its bytes; 'P' what copy b of node a, a part
// of the library, keeps (graph_ck_part).

const GRAPH_CK_EDGE = 'E'           // the values that an edge holds
const GRAPH_CK_STATE = 'S'          // the state of a copy of a node
const GRAPH_CK_PART = 'P'           // what a copy of a part keeps
const GRAPH_CK_SEND = 'Q'           // what a copy of a part sends next
const GRAPH_CK_ZIP = 'Z'            // what a copy of zip has in its hands
const GRAPH_CK_CAME = 'R'           // a part: what came over an edge
const GRAPH_CK_GOES = 'W'           // a part: what goes over an edge
const GRAPH_CK_OBJ = 80             // the bytes of a StoreObj (lib/store.al)
const GRAPH_CK_BATCH = 64           // the values of a batch at most, for
                                    // which a part has room (GRAPH_BATCH)

// The words of the scheduler that say whether something runs
// (selfhost/dfvm_rt.al, "The scheduler": SC_QUEUE, SC_QUEUE_COUNT,
// SC_BUSY, SC_STARTED, SC_IO_COUNT, SC_WORKERS), and in the record of a
// worker its count of coroutines in its queue and of its steps
// (WK_COUNT, WK_STEPS).
const GRAPH_SC_QUEUE = 24
const GRAPH_SC_QUEUE_COUNT = 40
const GRAPH_SC_BUSY = 104
const GRAPH_SC_STARTED = 112
const GRAPH_SC_IO_COUNT = 2192
const GRAPH_SC_WORKERS = 4096
const GRAPH_WK_SIZE = 128
const GRAPH_WK_COUNT = 24
const GRAPH_WK_STEPS = 32
// The words of a coroutine (CO_WAIT, CO_WAIT_FOR, CO_LINK, CO_SLOTS): why
// it waits (1 for room in a channel, 2 for a value), for what, its worker
// while it runs (or the next one of the queue that it is in), and its
// parameters.
const GRAPH_CO_WAIT = 32
const GRAPH_CO_WAIT_FOR = 40
const GRAPH_CO_LINK = 56
const GRAPH_CO_SLOTS = 72
// The words of a channel (CH_TAIL, CH_COUNT, CH_CLOSED, CH_SLOTS; the
// first word is how many values it holds): where the next value to read
// is, how many there are, whether it is closed, and the slots.
const GRAPH_CH_TAIL = 16
const GRAPH_CH_COUNT = 24
const GRAPH_CH_CLOSED = 40
const GRAPH_CH_SLOTS = 80

let g_gr_ck: string = 0     // the place of the checkpoints, or 0: none
let g_gr_ck_ms: i64 = 60000 // the time between two, in milliseconds
let g_gr_ck_cli: i64 = 0    // 1 when --graph-checkpoint said so
let g_gr_ckw: i64 = 0       // with checkpoints four words: 1 while the
                            // sources hold, the channel that they wait on
                            // then (it is closed when they go on), how long
                            // graph_ck_clock sleeps (ms), and 1 when it is
                            // to end
let g_gr_ck_old: i64 = 0    // the channels of the two holds before: freed
let g_gr_ck_old2: i64 = 0   //   when nobody can wait for them any more
let g_gr_ck_in: *Buf = 0    // the checkpoint that the graph goes on from
let g_gr_ck_ents: i64 = 0   //   where its entries begin, how many there
let g_gr_ck_nents: i64 = 0  //   are
let g_gr_ck_lim: i64 = 0    //   and where what is read of it ends: the
                            //   checkpoint, or the entry that is read
let g_gr_ck_seq: i64 = 0    // the number of the last checkpoint
let g_gr_ck_tick: i64 = 0  // the channel that graph_ck_clock sends to
let g_gr_ck_bell: i64 = -1  // a socket pair: graph_ck_clock waits on the
let g_gr_ck_ring: i64 = -1  //   one, and a byte to the other makes it look
                            //   at the time again (graph_ck_sleep)
let g_gr_ck_shape: *Buf = 0 // the shape of the graph
let g_gr_ck_why: *Buf = 0   // why there was no quiet moment
let g_gr_ck_told: i64 = 0   // 1 when that was said
let g_gr_ck_made: i64 = 0   // how many checkpoints were written
let g_gr_ck_from: i64 = 0   // the number of the one the graph went on from
let g_gr_ck_held: i64 = 0   // how long the sources held, in all and at
let g_gr_ck_most: i64 = 0   //   most (ns)
let g_gr_ck_bytes: i64 = 0  // the bytes of the last one

// Keep the graph in place every seconds (SYNTAX.md, "Checkpoints").  In
// the block graph: let k: i64 = graph_checkpoint("file:run.ck", 60).
// --graph-checkpoint on the command line wins.
fn graph_checkpoint(place: string, seconds: i64) (r: i64) {
    mut r = 0
    if seconds < 1 { mut r = graph_fail("graph_checkpoint(PLACE, SECONDS): a checkpoint every SECONDS, which is 1 or more") }
    if g_gr_ck_cli == 0 {
        mut r = graph_ck_place(place)
        mut g_gr_ck = place
        mut g_gr_ck_ms = seconds * 1000
    }
}

// The place of checkpoints is "file:PATH".
fn graph_ck_place(place: string) (r: i64) {
    mut r = 0
    if graph_starts(place + 0, "file:") == 0 || __byte_load(place, 5) == 0 { mut r = graph_fail(__str_cat("the place of checkpoints is file:PATH, a file of this machine, not ", place)) }
}

// --graph-checkpoint=PLACE[,SECONDS], or =off.
fn graph_ck_option(t: i64) (r: i64) {
    mut r = 0
    mut g_gr_ck_cli = 1
    if graph_same(t, "off") == 1 {
        mut g_gr_ck = 0
    } else {
        let n: i64 = __str_len(t)
        let comma: i64 = -1
        for i in 0..n {
            if __byte_load(t, i) == ',' { mut comma = i }
        }
        let len: i64 = n
        if comma > 0 && comma + 1 < n {
            let secs: i64 = 0
            let good: i64 = 1
            for i in comma + 1..n {
                let c: i64 = __byte_load(t, i)
                if c < '0' || c > '9' { mut good = 0 } else { mut secs = secs * 10 + c - '0' }
            }
            if good == 1 {
                if secs < 1 { mut r = graph_fail("--graph-checkpoint=PLACE,SECONDS: a checkpoint every SECONDS, which is 1 or more") }
                mut g_gr_ck_ms = secs * 1000
                mut len = comma
            }
        }
        let place: i64 = __malloc(len + 1)
        if place == 0 { mut r = graph_fail("not enough memory") }
        mut r = msg_move(place, t, len)
        __byte_store(place, len, 0)
        mut r = graph_ck_place(place)
        mut g_gr_ck = place
    }
}

// The coroutine of node i keeps nothing from one value to the next, and
// its loop reads the channel of its parameter number k (the compiler
// writes this call; selfhost/parser/graph_parts.al, gp_keeps).
fn graph_keeps(i: i64, k: i64) (r: i64) {
    let n = graph_n(i)
    mut n.keeps = k + 1
    mut r = 0
}

// --- numbers and values ----------------------------------------------------------

// 8 bytes of v, the lowest first, into b; and back.
fn graph_ck_u64(b: *Buf, v: i64) (r: i64) {
    for k in 0..8 { mut r = buf_byte(b, (v >> (k * 8)) & 255) }
}
fn graph_ck_get64(p: i64) (r: i64) {
    mut r = 0
    for k in 0..8 { mut r = r | (__byte_load(p, k) << (k * 8)) }
}

// A text into b: 4 bytes its length, and the text.
fn graph_ck_text(b: *Buf, s: string) (r: i64) {
    let n: i64 = 0
    if s != 0 { mut n = __str_len(s) }
    mut r = graph_rec_u32(b, n)
    if n > 0 { mut r = buf_bytes(b, s, n) }
}

// For an edge of slices of numbers, [T], the bytes of a T; else 0.
fn graph_ck_esize(e: *GraphEdge) (r: i64) {
    let t: string = e.type
    mut r = 0
    if e.box == 16 && __byte_load(t, 0) == '[' {
        if graph_same(t, "[i64]") == 1 || graph_same(t, "[u64]") == 1 || graph_same(t, "[f64]") == 1 { mut r = 8 }
        if graph_same(t, "[i32]") == 1 || graph_same(t, "[u32]") == 1 || graph_same(t, "[f32]") == 1 { mut r = 4 }
        if graph_same(t, "[i16]") == 1 || graph_same(t, "[u16]") == 1 { mut r = 2 }
        if graph_same(t, "[i8]") == 1 || graph_same(t, "[u8]") == 1 || graph_same(t, "[bool]") == 1 { mut r = 1 }
    }
}

// The value v of the edge e into b: 4 bytes its length, and its bytes.  A
// slice of numbers is its count, 8 bytes, and its elements.
fn graph_ck_val(b: *Buf, e: *GraphEdge, v: i64) (r: i64) {
    mut r = 0
    let es: i64 = 0
    if e.norec == 1 { mut es = graph_ck_esize(e) }
    if es > 0 {
        let n: i64 = 0
        if v != 0 { mut n = __mem_load(v + 8) }
        mut r = graph_rec_u32(b, 8 + n * es)
        mut r = graph_ck_u64(b, n)
        if n > 0 { mut r = buf_bytes(b, __mem_load(v), n * es) }
    } else if e.is_msg == 1 {
        let n: i64 = 0
        if v != 0 { mut n = msg_len(v) }
        mut r = graph_rec_u32(b, n)
        if n > 0 { mut r = buf_add(b, msg_bytes(v)) }
    } else if e.box > 0 {
        mut r = graph_rec_u32(b, e.box)
        if v != 0 {
            mut r = buf_bytes(b, v, e.box)
        } else {
            for k in 0..e.box { mut r = buf_byte(b, 0) }
        }
    } else if graph_same(e.type, "string") == 1 {
        mut r = graph_ck_text(b, v)
    } else {
        mut r = graph_rec_u32(b, 8)
        mut r = graph_ck_u64(b, v)
    }
}

// The checkpoint to go on from is damaged: a part of it is missing, or a
// length or a count in it is not one that a checkpoint has.  The graph
// stops, and does not read with them.
fn graph_ck_bad() (r: i64) {
    if g_gr_ckpart == 1 {
        mut r = graph_fail("the checkpoint that the daemon gave is damaged, so the part cannot go on from it")
    } else {
        mut r = graph_ck_fail("the checkpoint ", " is damaged, a part of it is missing or not what it was: remove it, or give another place")
    }
}

// The n bytes at p are in the checkpoint, in the entry of it that is read
// (g_gr_ck_lim); else the graph stops.
fn graph_ck_in(p: i64, n: i64) (r: i64) {
    mut r = 0
    if n < 0 || n > g_gr_ck_lim - p { mut r = graph_ck_bad() }
}

// A length of 4 bytes at p in the checkpoint, and a number of 8.
fn graph_ck_in32(p: i64) (r: i64) {
    mut r = graph_ck_in(p, 4)
    mut r = graph_rec_get32(p)
}
fn graph_ck_in64(p: i64) (r: i64) {
    mut r = graph_ck_in(p, 8)
    mut r = graph_ck_get64(p)
}

// A count of 8 bytes at p in the checkpoint, which is 0 to most.
fn graph_ck_count(p: i64, most: i64) (r: i64) {
    mut r = graph_ck_in64(p)
    if r < 0 || r > most { mut r = graph_ck_bad() }
}

// The count entries at p are whole, each its head and its bytes, and end
// where the checkpoint ends.
fn graph_ck_entries(p: i64, count: i64, end: i64) (r: i64) {
    mut g_gr_ck_lim = end
    let at: i64 = p
    for k in 0..count {
        mut r = graph_ck_in(at, 16)
        let len: i64 = graph_rec_get32(at + 12)
        mut r = graph_ck_in(at + 16, len)
        mut at = at + 16 + len
    }
    if at != end { mut r = graph_ck_bad() }
    mut r = 0
}

// A value of the edge e from its n bytes at p: a new message, struct or
// string, or the number.  The bytes are in the checkpoint, and as many as
// a value of the edge has.
fn graph_ck_unval(e: *GraphEdge, p: i64, n: i64) (v: i64) {
    let s: i64 = graph_ck_in(p, n)
    let es: i64 = 0
    if e.norec == 1 { mut es = graph_ck_esize(e) }
    if es > 0 {
        // a slice: its elements in memory of their own, as window makes it
        if n < 8 { mut s = graph_ck_bad() }
        let count: i64 = graph_ck_get64(p)
        if count < 0 || count > (n - 8) / es || 8 + count * es != n { mut s = graph_ck_bad() }
        let size: i64 = count * es
        if size == 0 { mut size = 1 }
        let data: i64 = __malloc(size)
        mut v = __heap_alloc(16)
        if data == 0 || v == 0 { mut s = graph_fail("not enough memory") }
        if count > 0 { mut s = msg_move(data, p + 8, count * es) }
        __mem_store(v, data)
        __mem_store(v + 8, count)
    } else if e.is_msg == 1 {
        mut v = i64(msg_new(n))
        if v == 0 { mut s = graph_fail("not enough memory") }
        mut s = msg_move(v + 16, p, n)
    } else if e.box > 0 {
        if n != e.box { mut s = graph_ck_bad() }
        mut v = graph_box(p, e.box)
    } else if graph_same(e.type, "string") == 1 {
        mut v = __malloc(n + 1)
        if v == 0 { mut s = graph_fail("not enough memory") }
        mut s = msg_move(v, p, n)
        __byte_store(v, n, 0)
    } else {
        if n != 8 { mut s = graph_ck_bad() }
        mut v = graph_ck_get64(p)
    }
}

// The edge of the port number k of the list that begins with first.
fn graph_ck_port_edge(first: i64, k: i64) (e: *GraphEdge) {
    let p: i64 = first
    let j: i64 = 0
    while j < k && p != 0 {
        mut p = graph_p(p).next
        mut j = j + 1
    }
    mut e = graph_e(graph_p(p).edge)
}

// A hash of the n bytes at p, which a checkpoint compares.
fn graph_ck_hash(p: i64, n: i64) (r: i64) {
    mut r = n + 0x1B873593CC9E2D51
    for i in 0..n {
        mut r = (r ^ __byte_load(p, i)) * 0x100000001B3
    }
}

// The hash of n bytes of the file fd from the byte from on.
fn graph_ck_file_hash(fd: i64, from: i64, n: i64) (h: i64) {
    mut h = 0
    if n > 0 {
        let b: i64 = __malloc(n)
        if b == 0 { let f: i64 = graph_fail("not enough memory") }
        let s: i64 = __os_seek(fd, from, 0)
        let got: i64 = 0
        let k: i64 = 1
        while got < n && k > 0 {
            mut k = __os_read(fd, b + got, n - got)
            if k > 0 { mut got = got + k }
        }
        mut h = graph_ck_hash(b, got)
        mut s = __release(b, n)
    }
}

// A hash of the bytes of the file path before pos, the first 64 KiB of
// them and the last 64 KiB, and the size of the file: a source of a file
// goes on from a checkpoint only when they are the same.
fn graph_ck_file_mark(path: string, pos: i64) (h: i64, size: i64) {
    mut h = 0
    mut size = -1
    let fd: i64 = __os_open(path, 0)
    if fd >= 0 {
        mut size = __os_seek(fd, 0, 2)
        if size >= pos {
            let n: i64 = pos
            if n > 65536 { mut n = 65536 }
            let from: i64 = pos - 65536
            if from < n { mut from = n }
            mut h = graph_ck_file_hash(fd, 0, n) * 31 + graph_ck_file_hash(fd, from, pos - from)
        }
        let c: i64 = __os_close(fd)
    }
}

// --- the shape, and the checkpoint to go on from -------------------------------

// The shape of the graph, which the checkpoint has and which a graph that
// goes on from it must have too.
fn graph_ck_shape_text() (r: i64) {
    let b: *Buf = __malloc(24)
    mut r = buf_init(b, 1024)
    for i in 0..g_gr_nodes {
        let n = &g_gr_node[i]
        mut r = buf_str(b, "node ")
        mut r = buf_str(b, n.name)
        mut r = buf_byte(b, ' ')
        mut r = buf_num(b, n.here)
        mut r = buf_byte(b, ' ')
        mut r = buf_num(b, n.stsize)
        mut r = buf_byte(b, ' ')
        mut r = buf_num(b, n.keeps)
        mut r = buf_byte(b, '\n')
    }
    for k in 0..g_gr_edges {
        let e = &g_gr_edge[k]
        mut r = buf_str(b, "edge ")
        mut r = buf_str(b, e.name)
        mut r = buf_byte(b, ' ')
        mut r = buf_str(b, e.type)
        mut r = buf_byte(b, ' ')
        mut r = buf_num(b, e.size)
        mut r = buf_byte(b, '\n')
    }
    mut g_gr_ck_shape = b
    mut r = 0
}

// "graph NAME: TEXT PLACE TEXT2" stops the graph.
fn graph_ck_fail(text: string, text2: string) (r: i64) {
    let b: *Buf = __malloc(24)
    mut r = buf_init(b, 256)
    mut r = buf_str(b, text)
    mut r = buf_str(b, g_gr_ck)
    mut r = buf_str(b, text2)
    mut r = buf_byte(b, 0)
    mut r = graph_fail(buf_ptr(b))
}

// After the channels of the edges are made (graph_link), in a graph that
// runs as one program: what cannot be in a graph with checkpoints, the
// shape, and the checkpoint that is there, if one is.  (A page and a part
// that a daemon runs keep none.)
fn graph_ck_prepare() (r: i64) {
    mut r = 0
    if g_gr_record != 0 || g_gr_replay != 0 { mut r = graph_fail("--graph-record and --graph-replay do not go with checkpoints") }
    for k in 0..g_gr_edges {
        let e = &g_gr_edge[k]
        if e.norec == 1 && e.writers + e.readers > 0 && graph_ck_esize(e) == 0 {
            mut r = graph_fail(__str_cat(__str_cat("a checkpoint cannot keep the values of the edge ", graph_end_of(k, 0)), " writes: they are slices or addresses, which mean nothing in another run"))
        }
    }
    mut r = graph_ck_setup()
    mut r = graph_ck_shape_text()
    mut r = graph_ck_read()
}

// The words of the hold, and the text of why there was no quiet moment.
fn graph_ck_setup() (r: i64) {
    mut g_gr_ckw = __malloc(32)
    if g_gr_ckw == 0 { mut r = graph_fail("not enough memory") }
    for k in 0..4 { __mem_store(g_gr_ckw + k * 8, 0) }
    mut g_gr_ck_why = __malloc(24)
    mut r = buf_init(g_gr_ck_why, 256)
}

// The bytes of the checkpoint at its place, or 0 when there is none.
fn graph_ck_bytes() (b: *Buf) {
    mut b = 0
    let s: i64 = 0
    let fd: i64 = __os_open(g_gr_ck + 5, 0)
    if fd >= 0 {
        mut b = __malloc(24)
        mut s = buf_init(b, 65536)
        let n: i64 = 1
        while n > 0 {
            if buf_room(b, 65536) == 0 { mut s = graph_fail("not enough memory") }
            mut n = __os_read(fd, buf_ptr(b) + buf_len(b), 65536)
            if n > 0 { mut b.len = buf_len(b) + n }
        }
        mut s = __os_close(fd)
    }
}

// The checkpoint at the place, if there is one: it is of this graph, and
// of these arguments.
fn graph_ck_read() (r: i64) {
    mut r = 0
    let b: *Buf = graph_ck_bytes()
    if b != 0 {
        let p: i64 = buf_ptr(b)
        let end: i64 = p + buf_len(b)
        if buf_len(b) < 20 || __byte_load(p, 0) != 'A' || __byte_load(p, 1) != 'G' || __byte_load(p, 2) != 'C' || __byte_load(p, 3) != '1' {
            mut r = graph_ck_fail("there is something at ", " that is no checkpoint of a graph: remove it, or give another place")
        }
        if graph_rec_get32(p + 4) != 1 { mut r = graph_ck_fail("the checkpoint ", " is of another version of the library") }
        mut g_gr_ck_seq = graph_ck_get64(p + 8)
        let at: i64 = p + 16
        let n: i64 = graph_rec_get32(at)
        if at + 4 + n > end || n != buf_len(g_gr_ck_shape) {
            mut r = graph_ck_fail("the checkpoint ", " is of another graph: remove it, or give another place")
        }
        for i in 0..n {
            if __byte_load(at + 4, i) != __byte_load(buf_ptr(g_gr_ck_shape), i) {
                mut r = graph_ck_fail("the checkpoint ", " is of another graph: remove it, or give another place")
            }
        }
        mut at = at + 4 + n
        mut g_gr_ck_lim = end
        let argc: i64 = graph_ck_in32(at)
        mut at = at + 4
        let same: i64 = 1
        if argc != g_gr_argc - 1 { mut same = 0 }
        for k in 0..argc {
            let len: i64 = graph_ck_in32(at)
            mut r = graph_ck_in(at + 4, len)
            if same == 1 {
                let a: i64 = __mem_load(g_gr_argv + (k + 1) * 8)
                if __str_len(a) != len { mut same = 0 }
                if same == 1 {
                    for i in 0..len {
                        if __byte_load(a, i) != __byte_load(at + 4, i) { mut same = 0 }
                    }
                }
            }
            mut at = at + 4 + len
        }
        if same == 0 { mut r = graph_ck_fail("the checkpoint ", " is of a run with other arguments: remove it, or give another place") }
        mut g_gr_ck_nents = graph_ck_in32(at)
        mut g_gr_ck_ents = at + 4
        mut r = graph_ck_entries(g_gr_ck_ents, g_gr_ck_nents, end)
        mut g_gr_ck_in = b
        mut g_gr_ck_from = g_gr_ck_seq
    }
}

// The entry of the kind for a and b in the checkpoint to go on from: the
// address of its bytes, and their length; 0 when there is none.  What is
// read then is in those bytes (graph_ck_in).
fn graph_ck_find(kind: i64, a: i64, b: i64) (p: i64, n: i64) {
    mut p = 0
    mut n = 0
    let at: i64 = g_gr_ck_ents
    let k: i64 = 0
    while k < g_gr_ck_nents && p == 0 {
        let len: i64 = graph_rec_get32(at + 12)
        if __byte_load(at, 0) == kind && graph_rec_get32(at + 4) == a && graph_rec_get32(at + 8) == b {
            mut p = at + 16
            mut n = len
            mut g_gr_ck_lim = p + n
        }
        mut at = at + 16 + len
        mut k = k + 1
    }
}

// The values that the edges held at the checkpoint go into them: the
// entries 'E', each of an edge of this graph.
fn graph_ck_edge_values() (r: i64) {
    let at: i64 = g_gr_ck_ents
    for k in 0..g_gr_ck_nents {
        let len: i64 = graph_rec_get32(at + 12)
        if __byte_load(at, 0) == GRAPH_CK_EDGE {
            let x: i64 = graph_rec_get32(at + 4)
            if x >= g_gr_edges { mut r = graph_ck_bad() }
            let e = graph_e(x)
            let m: i64 = graph_rec_get32(at + 8)
            let p: i64 = at + 16
            mut g_gr_ck_lim = p + len
            for j in 0..m {
                let n: i64 = graph_ck_in32(p)
                let v: i64 = graph_ck_unval(e, p + 4, n)
                if e.rd == 0 || __chan_send(e.rd, v) != 1 { mut r = graph_fail(__str_cat(e.name, ": no room for the values of the edge at the checkpoint")) }
                mut p = p + 4 + n
            }
        }
        mut at = at + 16 + len
    }
    mut r = 0
}

// In place of the first values of the edges (graph_firsts_in): what the
// edges held at the checkpoint.
fn graph_ck_edges_in() (r: i64) {
    for k in 0..g_gr_fpn {
        let e = graph_e(__mem_load(g_gr_fpend + k * 8))
        while __chan_len(e.first) > 0 { mut r = graph_free(e, __chan_recv(e.first)) }
        mut r = __chan_free(e.first)
        mut e.first = 0
    }
    mut g_gr_fpn = 0
    mut r = graph_ck_edge_values()
}

// --- the nodes ----------------------------------------------------------------------

// Why the copy c cannot be in a graph with checkpoints, or 0 when it can.
fn graph_ck_refused(c: *GraphCopy) (why: string) {
    let n = graph_n(c.node)
    mut why = 0
    if c.st != 0 || n.spawn != 0 {
        mut why = 0
    } else if c.work != 0 {
        if n.keeps == 0 { mut why = ": a coroutine whose values keep their order keeps nothing from one value to the next in a graph with checkpoints (the compiler sees that it reads one edge in a for loop that changes nothing outside it)" }
    } else if c.part != 0 {
        let p: *GraphPart = c.part
        let kind: i64 = p.kind
        if kind == GRAPH_PART_SOURCE {
            let u: i64 = graph_uri_kind(p.x)
            if u != GRAPH_URI_FILE && graph_starts(p.x, "store:") == 0 { mut why = ": a checkpoint cannot start this source again where it was; a source of a file, of the store, ticks, or a source with state can (NAME[state])" }
        } else if kind == GRAPH_PART_SINK {
            let u: i64 = graph_uri_kind(p.x)
            if graph_starts(p.x, "store:") == 1 {
                mut why = ": a sink of the store makes one object when the graph ends, and does not go on from a checkpoint; write the values to a file"
            } else if u != GRAPH_URI_FILE && u != GRAPH_URI_STDOUT {
                mut why = ": what went to this place after a checkpoint would go there once more; a checkpoint takes stdout and a file"
            }
        } else if kind == GRAPH_PART_WINDOW_MS || kind == GRAPH_PART_TIMEOUT || kind == GRAPH_PART_DEBOUNCE {
            mut why = ": a part of time does not go with checkpoints, whose pauses would change what it sends"
        }
    } else if n.keeps == 0 && n.reads == 0 {
        mut why = ": a source of the program goes on from a checkpoint when it has state (NAME[state]) that says what it sends next"
    } else if n.keeps == 0 {
        mut why = ": a coroutine that keeps what it knows in its own variables cannot go on from a checkpoint: give it state (NAME[state]), or let it read one edge in a for loop that changes nothing outside the loop"
    }
}

// The name of node i for a message: a source or a sink with its place.
fn graph_ck_name(c: *GraphCopy) (r: string) {
    let n = graph_n(c.node)
    mut r = n.name
    if c.part != 0 {
        let p: *GraphPart = c.part
        if (p.kind == GRAPH_PART_SOURCE || p.kind == GRAPH_PART_SINK) && p.x != 0 {
            mut r = __str_cat(__str_cat(__str_cat(n.name, "(\""), p.x), "\")")
        }
    }
}

// 1 when the coroutine co waits (why: 1 for room, 2 for a value) for the
// channel ch.
fn graph_ck_waits(co: i64, why: i64, ch: i64) (r: i64) {
    mut r = 0
    if __mem_load(co + GRAPH_CO_WAIT) == why && __mem_load(co + GRAPH_CO_WAIT_FOR) == ch { mut r = 1 }
}

// 1 when the coroutine co has finished, or waits for a value of the
// channel ch, which has none.
fn graph_ck_between(co: i64, ch: i64) (r: i64) {
    mut r = 0
    if __coro_done(co) == 1 {
        mut r = 1
    } else if graph_ck_waits(co, 2, ch) == 1 && __chan_len(ch) == 0 {
        mut r = 1
    }
}

// 1 when the part p, whose coroutine is co, is between two values: all
// that it keeps is in p, and all that it sent is on its edges.
fn graph_ck_part_between(p: *GraphPart, co: i64) (r: i64) {
    let kind: i64 = p.kind
    let hold: i64 = __mem_load(g_gr_ckw + 8)
    let in0: i64 = 0
    if p.nin > 0 { mut in0 = __mem_load(p.ins) }
    mut r = 0
    if kind == GRAPH_PART_SOURCE {
        // held, or waiting for room: what it keeps says where it goes on
        if graph_ck_waits(co, 2, hold) == 1 || graph_ck_waits(co, 1, __mem_load(p.outs)) == 1 { mut r = 1 }
    } else if kind == GRAPH_PART_TICKS {
        mut r = graph_ck_waits(co, 2, hold)
    } else if kind == GRAPH_PART_COMBINE || kind == GRAPH_PART_JOIN {
        mut r = graph_ck_between(co, p.mid)
        for k in 0..p.nin {
            if graph_ck_between(__mem_load(p.helpers + k * 8), __mem_load(p.ins + k * 8)) == 0 { mut r = 0 }
        }
    } else if kind == GRAPH_PART_MERGE && p.helpers != 0 {
        mut r = graph_ck_waits(co, 2, p.done)
        for k in 0..p.nin {
            if graph_ck_between(__mem_load(p.helpers + k * 8), __mem_load(p.ins + k * 8)) == 0 { mut r = 0 }
        }
    } else if kind == GRAPH_PART_SINK || kind == GRAPH_PART_REDUCE {
        mut r = graph_ck_waits(co, 2, in0)
    } else if kind == GRAPH_PART_ZIP {
        // between two batches, waiting for the second edge, or for room
        if p.pend == 0 { mut r = graph_ck_waits(co, 2, in0) }
        if p.pend == 1 { mut r = graph_ck_waits(co, 2, __mem_load(p.ins + 8)) }
        if p.pend == 2 { mut r = graph_ck_waits(co, 1, __mem_load(p.outs)) }
    } else if p.pend == 1 {
        // what a batch gave waits for room: p has it
        mut r = graph_ck_waits(co, 1, __mem_load(p.outs + p.pj * 8))
    } else if p.kin < p.nin {
        // map, filter, scan, window, concat and the others of graph_flow
        mut r = graph_ck_waits(co, 2, __mem_load(p.ins + p.kin * 8))
    }
}

// 1 when the copy c is between two values; else 0, and why goes into
// g_gr_ck_why.
fn graph_ck_clean(c: *GraphCopy) (r: i64) {
    let co: i64 = c.co
    let n = graph_n(c.node)
    mut r = 1
    if __coro_done(co) == 0 {
        if c.st != 0 {
            let st: *GraphState = c.st
            let sc: i64 = st.co
            if n.reads == 0 {
                // a source with state waits to send its next value, and its
                // worker is held
                mut r = graph_ck_waits(co, 2, __mem_load(g_gr_ckw + 8))
                if __coro_done(sc) == 0 && __mem_load(sc) != 0 {
                    if graph_ck_waits(sc, 1, st.rd) == 0 || __chan_len(st.rd) != 0 { mut r = 0 }
                }
            } else {
                mut r = 0
                if __coro_done(sc) == 1 {
                    mut r = 1
                } else if graph_ck_between(sc, st.rd) == 1 && graph_ck_waits(co, 2, st.src) == 1 {
                    mut r = 1
                }
            }
        } else if c.work != 0 {
            let w: *GraphWork = c.work
            mut r = graph_ck_between(w.co, w.rd)
            if w.value >= 0 { mut r = 0 }
            if n.helper != 0 && graph_ck_between(n.helper, n.done) == 0 { mut r = 0 }
        } else if c.part != 0 {
            mut r = graph_ck_part_between(c.part, co)
        } else if n.spawn != 0 {
            let s: *GraphSpawn = n.spawn
            mut r = 0
            if s.live == 0 && __mem_load(co + GRAPH_CO_WAIT) == 2 { mut r = 1 }
        } else if n.keeps > 0 {
            mut r = graph_ck_between(co, __mem_load(co + GRAPH_CO_SLOTS + (n.keeps - 1) * 8))
        } else {
            mut r = 0
        }
        // by F: the helper that gives each value to its copy
        if n.order == GRAPH_BY_KEY && n.helper != 0 {
            let e = graph_e(graph_p(n.reads).edge)
            if graph_ck_between(n.helper, e.rd) == 0 { mut r = 0 }
        }
        if r == 0 {
            let s: i64 = buf_clear(g_gr_ck_why)
            mut s = graph_wait_line(g_gr_ck_why, n, co, 1)
        }
    }
}

// 1 when every copy of a node is between two values.
fn graph_ck_clean_all() (r: i64) {
    mut r = 1
    let k: i64 = 0
    while k < g_gr_cos && r == 1 {
        mut r = graph_ck_clean(&g_gr_co[k])
        mut k = k + 1
    }
}

// -1 when a coroutine of the scheduler runs, may run, or waits for a
// descriptor or the time, besides the one whose worker is mine (and in a
// part graph_reader, which waits for the daemon); else the steps of the
// other workers so far, which change when one of them runs a coroutine or
// a builtin of channels.
fn graph_ck_idle(mine: i64) (r: i64) {
    let q: i64 = g_gr_q
    let io: i64 = 0
    if g_gr_part != 0 { mut io = 1 }
    mut r = -1
    if __atomic_load(q + GRAPH_SC_STARTED) == 0 {
        // one worker, which has no record: the scheduler runs the
        // coroutines on this thread in turn (rt_sched_run in
        // selfhost/dfvm_rt.al), and none of them runs while this one does
        mut r = graph_ck_in_turn(q)
    } else if __atomic_load(q + GRAPH_SC_BUSY) == 1 && __atomic_load(q + GRAPH_SC_QUEUE_COUNT) == 0 && __atomic_load(q + GRAPH_SC_IO_COUNT) == io {
        let sum: i64 = 0
        let ok: i64 = 1
        for k in 0..__atomic_load(q + GRAPH_SC_STARTED) {
            let rec: i64 = q + GRAPH_SC_WORKERS + k * GRAPH_WK_SIZE
            if __atomic_load(rec + GRAPH_WK_COUNT) != 0 { mut ok = 0 }
            if rec != mine { mut sum = sum + __atomic_load(rec + GRAPH_WK_STEPS) }
        }
        if ok == 1 { mut r = sum }
    }
}

// 0 when every coroutine of the shared queue of q, which has all of them
// but this one when they run in turn, waits for a channel that is still
// full, or still empty and open; else -1.  (They are not on the waiting
// lists of their channels then: each one looks again in its turn.)
fn graph_ck_in_turn(q: i64) (r: i64) {
    mut r = 0
    let c: i64 = __mem_load(q + GRAPH_SC_QUEUE)
    while c != 0 && r == 0 {
        let why: i64 = __mem_load(c + GRAPH_CO_WAIT)
        let waits: i64 = 0
        if __coro_done(c) == 1 {
            mut waits = 1
        } else if why == 1 || why == 2 {
            let ch: i64 = __mem_load(c + GRAPH_CO_WAIT_FOR)
            if __mem_load(ch + GRAPH_CH_CLOSED) == 0 {
                let n: i64 = __mem_load(ch + GRAPH_CH_COUNT)
                if why == 1 && n >= __mem_load(ch) { mut waits = 1 }
                if why == 2 && n == 0 { mut waits = 1 }
            }
        }
        if waits == 0 { mut r = -1 }
        mut c = __mem_load(c + GRAPH_CO_LINK)
    }
}

// --- what a checkpoint keeps ---------------------------------------------------------

// The head of an entry into b, of len bytes that follow.
fn graph_ck_entry(b: *Buf, kind: i64, a: i64, x: i64, len: i64) (r: i64) {
    mut r = buf_byte(b, kind)
    for k in 0..3 { mut r = buf_byte(b, 0) }
    mut r = graph_rec_u32(b, a)
    mut r = graph_rec_u32(b, x)
    mut r = graph_rec_u32(b, len)
}

// The length of an entry that begins at the length at in b, written now
// that its bytes are there.
fn graph_ck_entry_end(b: *Buf, at: i64) (r: i64) {
    let n: i64 = buf_len(b) - at - 4
    let p: i64 = buf_ptr(b) + at
    for k in 0..4 { __byte_store(p, k, (n >> (k * 8)) & 255) }
    mut r = 0
}

// What copy k of node i keeps, a part p of the library, into b (an entry
// 'P'), when it keeps something.
fn graph_ck_part(b: *Buf, i: i64, k: i64, p: *GraphPart) (r: i64) {
    let kind: i64 = p.kind
    let n = graph_n(i)
    mut r = 0
    let keeps: i64 = 0
    if kind == GRAPH_PART_REDUCE || kind == GRAPH_PART_SCAN || kind == GRAPH_PART_CONCAT || kind == GRAPH_PART_WINDOW || kind == GRAPH_PART_COMBINE || kind == GRAPH_PART_JOIN || kind == GRAPH_PART_TICKS || kind == GRAPH_PART_SOURCE { mut keeps = 1 }
    if kind == GRAPH_PART_SINK && graph_uri_kind(p.x) == GRAPH_URI_FILE { mut keeps = 1 }
    if keeps == 1 {
        mut r = graph_ck_entry(b, GRAPH_CK_PART, i, k, 0)
        let at: i64 = buf_len(b) - 4
        if kind == GRAPH_PART_REDUCE || kind == GRAPH_PART_SCAN {
            mut r = graph_ck_val(b, graph_ck_port_edge(n.writes, 0), p.x)
        } else if kind == GRAPH_PART_CONCAT {
            mut r = graph_ck_u64(b, p.kin)
        } else if kind == GRAPH_PART_WINDOW {
            let e = graph_ck_port_edge(n.reads, 0)
            mut r = graph_ck_u64(b, p.wn)
            for j in 0..p.wn {
                if p.in_msg == 1 && p.in_box == 0 {
                    mut r = graph_ck_val(b, e, __mem_load(p.win + j * 8))
                } else {
                    mut r = buf_bytes(b, p.win + j * p.y, p.y)
                }
            }
        } else if kind == GRAPH_PART_COMBINE {
            mut r = graph_ck_u64(b, p.have)
            for j in 0..2 {
                if (p.have >> j) & 1 == 1 { mut r = graph_ck_val(b, graph_ck_port_edge(n.reads, j), __mem_load(p.keep + j * 8)) }
            }
        } else if kind == GRAPH_PART_JOIN {
            let size: i64 = p.z
            for j in 0..2 {
                let cnt: i64 = 0
                let next: i64 = 0
                if p.keep != 0 {
                    mut cnt = __mem_load(p.keep + 16 + j * 8)
                    mut next = __mem_load(p.keep + 32 + j * 8)
                }
                mut r = graph_ck_u64(b, cnt)
                mut r = graph_ck_u64(b, next)
                let e = graph_ck_port_edge(n.reads, j)
                for m in 0..cnt {
                    let slot: i64 = p.keepr + (j * size + m) * 16
                    mut r = graph_ck_u64(b, __mem_load(slot + 8))
                    mut r = graph_ck_val(b, e, __mem_load(slot))
                }
            }
        } else if kind == GRAPH_PART_SOURCE && graph_uri_kind(p.x) == GRAPH_URI_FILE {
            mut r = graph_ck_u64(b, p.ckpos)
            let (h, size) = graph_ck_file_mark(p.x + 5, p.ckpos)
            mut r = graph_ck_u64(b, h)
        } else if kind == GRAPH_PART_SOURCE {
            // a source of the store: the number of the next value, and the
            // object that it reads (lib/graph_store.al keeps it in p.keep)
            mut r = graph_ck_u64(b, p.ckpos)
            if p.keep != 0 { mut r = buf_bytes(b, p.keep, GRAPH_CK_OBJ) }
        } else {
            // the sink of a file, ticks
            mut r = graph_ck_u64(b, p.ckpos)
        }
        mut r = graph_ck_entry_end(b, at)
    }
}

// What copy k of node i, a part p of the library, has to send and has not
// sent, into b: an entry 'Q' when it waits for room, and for zip an entry
// 'Z' with the values it has taken: where it is (p.pend), the values of the
// first edge (p.pm), of the second (p.pgot), or the results not sent.
fn graph_ck_send(b: *Buf, i: i64, k: i64, p: *GraphPart) (r: i64) {
    let n = graph_n(i)
    mut r = 0
    if p.kind == GRAPH_PART_ZIP && p.pend > 0 {
        mut r = graph_ck_entry(b, GRAPH_CK_ZIP, i, k, 0)
        let at: i64 = buf_len(b) - 4
        mut r = graph_ck_u64(b, p.pend)
        if p.pend == 1 {
            mut r = graph_ck_u64(b, p.pm)
            mut r = graph_ck_u64(b, p.pgot)
            let ea = graph_ck_port_edge(n.reads, 0)
            let eb = graph_ck_port_edge(n.reads, 1)
            for j in 0..p.pm { mut r = graph_ck_val(b, ea, __mem_load(p.buf + j * 8)) }
            for j in 0..p.pgot { mut r = graph_ck_val(b, eb, __mem_load(p.buf + 512 + j * 8)) }
        } else {
            let eo = graph_ck_port_edge(n.writes, 0)
            mut r = graph_ck_u64(b, p.pgot - p.psent)
            for j in p.psent..p.pgot { mut r = graph_ck_val(b, eo, __mem_load(p.buf + j * 8)) }
        }
        mut r = graph_ck_entry_end(b, at)
    } else if p.kind != GRAPH_PART_ZIP && p.pend == 1 {
        mut r = graph_ck_entry(b, GRAPH_CK_SEND, i, k, 0)
        let at: i64 = buf_len(b) - 4
        for j in 0..p.nout {
            let first: i64 = 0
            let last: i64 = __mem_load(p.count + j * 8)
            if j < p.pj { mut first = last }
            if j == p.pj { mut first = p.psent }
            mut r = graph_ck_u64(b, last - first)
            let e = graph_ck_port_edge(n.writes, j)
            for m in first..last { mut r = graph_ck_val(b, e, __mem_load(p.buf + (j + 1) * 512 + m * 8)) }
        }
        mut r = graph_ck_entry_end(b, at)
    }
}

// Copy k of node i, a part p, goes on with what it had to send (graph_ck_send).
fn graph_ck_resend(i: i64, k: i64, p: *GraphPart) (r: i64) {
    let n = graph_n(i)
    mut r = 0
    let (at, len) = graph_ck_find(GRAPH_CK_SEND, i, k)
    if at != 0 {
        if p.kind == GRAPH_PART_ZIP { mut r = graph_ck_bad() }
        let q: i64 = at
        for j in 0..p.nout {
            let m: i64 = graph_ck_count(q, GRAPH_CK_BATCH)
            mut q = q + 8
            let e = graph_ck_port_edge(n.writes, j)
            for x in 0..m {
                let vn: i64 = graph_ck_in32(q)
                __mem_store(p.buf + (j + 1) * 512 + x * 8, graph_ck_unval(e, q + 4, vn))
                mut q = q + 4 + vn
            }
            __mem_store(p.count + j * 8, m)
        }
        mut p.pj = 0
        mut p.psent = 0
        mut p.pend = 1
    }
    let (za, zlen) = graph_ck_find(GRAPH_CK_ZIP, i, k)
    if za != 0 {
        mut p.pend = graph_ck_in64(za)
        if p.kind != GRAPH_PART_ZIP || p.pend < 1 || p.pend > 2 { mut r = graph_ck_bad() }
        let q: i64 = za + 8
        if p.pend == 1 {
            mut p.pm = graph_ck_count(q, GRAPH_CK_BATCH)
            mut p.pgot = graph_ck_count(q + 8, GRAPH_CK_BATCH)
            mut q = q + 16
            let ea = graph_ck_port_edge(n.reads, 0)
            let eb = graph_ck_port_edge(n.reads, 1)
            for j in 0..p.pm {
                let vn: i64 = graph_ck_in32(q)
                __mem_store(p.buf + j * 8, graph_ck_unval(ea, q + 4, vn))
                mut q = q + 4 + vn
            }
            for j in 0..p.pgot {
                let vn: i64 = graph_ck_in32(q)
                __mem_store(p.buf + 512 + j * 8, graph_ck_unval(eb, q + 4, vn))
                mut q = q + 4 + vn
            }
        } else {
            let eo = graph_ck_port_edge(n.writes, 0)
            mut p.pgot = graph_ck_count(q, GRAPH_CK_BATCH)
            mut p.psent = 0
            mut q = q + 8
            for j in 0..p.pgot {
                let vn: i64 = graph_ck_in32(q)
                __mem_store(p.buf + j * 8, graph_ck_unval(eo, q + 4, vn))
                mut q = q + 4 + vn
            }
        }
    }
}

// The values in the channels ch1 and then ch2 (0: none) of the edge k, e,
// as an entry of the kind into b: 1 when there are any, else nothing.
fn graph_ck_chans(b: *Buf, kind: i64, k: i64, e: *GraphEdge, ch1: i64, ch2: i64) (r: i64) {
    let m: i64 = 0
    mut r = 0
    if ch1 != 0 { mut m = __mem_load(ch1 + GRAPH_CH_COUNT) }
    if ch2 != 0 { mut m = m + __mem_load(ch2 + GRAPH_CH_COUNT) }
    if m > 0 {
        mut r = graph_ck_entry(b, kind, k, m, 0)
        let at: i64 = buf_len(b) - 4
        for w in 0..2 {
            let ch: i64 = ch1
            if w == 1 { mut ch = ch2 }
            if ch != 0 {
                let cap: i64 = __mem_load(ch)
                let tail: i64 = __mem_load(ch + GRAPH_CH_TAIL)
                for j in 0..__mem_load(ch + GRAPH_CH_COUNT) {
                    mut r = graph_ck_val(b, e, __mem_load(ch + GRAPH_CH_SLOTS + ((tail + j) % cap) * 8))
                }
            }
        }
        mut r = graph_ck_entry_end(b, at)
        mut r = 1
    }
}

// What the edges hold, into b: how many entries.  In a part, an edge with
// an end on another host has what came and its nodes have not taken
// ('R', which the daemon puts in front of what it holds) and what its
// nodes sent and did not go yet ('W', behind it).
fn graph_ck_edges(b: *Buf) (count: i64) {
    mut count = 0
    for k in 0..g_gr_edges {
        let e = &g_gr_edge[k]
        if e.far_writers + e.far_readers == 0 {
            mut count = count + graph_ck_chans(b, GRAPH_CK_EDGE, k, e, e.rd, 0)
        } else {
            if e.readers > 0 { mut count = count + graph_ck_chans(b, GRAPH_CK_CAME, k, e, e.rd, e.came) }
            if e.writers > 0 { mut count = count + graph_ck_chans(b, GRAPH_CK_GOES, k, e, e.wr, 0) }
        }
    }
}

// What the copies keep, into b: how many entries.
fn graph_ck_copies(b: *Buf) (count: i64) {
    let r: i64 = 0
    mut count = 0
    // the number of each copy among those of its node is in seen
    let seen: i64 = __malloc(g_gr_nodes * 8 + 8)
    if seen == 0 { mut r = graph_fail("not enough memory") }
    for i in 0..g_gr_nodes { __mem_store(seen + i * 8, 0) }
    for k in 0..g_gr_cos {
        let c = &g_gr_co[k]
        let i: i64 = c.node
        let j: i64 = __mem_load(seen + i * 8)
        __mem_store(seen + i * 8, j + 1)
        if c.st != 0 {
            let st: *GraphState = c.st
            mut r = graph_ck_entry(b, GRAPH_CK_STATE, i, j, st.size)
            mut r = buf_bytes(b, st.live, st.size)
            mut count = count + 1
        } else if c.part != 0 {
            let before: i64 = buf_len(b)
            mut r = graph_ck_part(b, i, j, c.part)
            if buf_len(b) > before { mut count = count + 1 }
            let before2: i64 = buf_len(b)
            mut r = graph_ck_send(b, i, j, c.part)
            if buf_len(b) > before2 { mut count = count + 1 }
        }
    }
    mut r = __release(seen, g_gr_nodes * 8 + 8)
}

// The checkpoint of the graph as it is now, at a quiet moment.
fn graph_ck_take() (b: *Buf) {
    let r: i64 = 0
    mut b = __malloc(24)
    if b == 0 { mut r = graph_fail("not enough memory") }
    mut r = buf_init(b, 65536)
    mut r = buf_str(b, "AGC1")
    mut r = graph_rec_u32(b, 1)
    mut r = graph_ck_u64(b, g_gr_ck_seq + 1)
    mut r = graph_rec_u32(b, buf_len(g_gr_ck_shape))
    mut r = buf_add(b, buf_view(g_gr_ck_shape))
    mut r = graph_rec_u32(b, g_gr_argc - 1)
    for k in 1..g_gr_argc { mut r = graph_ck_text(b, __mem_load(g_gr_argv + k * 8)) }
    let count_at: i64 = buf_len(b)
    mut r = graph_rec_u32(b, 0)
    let count: i64 = graph_ck_edges(b) + graph_ck_copies(b)
    let p: i64 = buf_ptr(b) + count_at
    for k in 0..4 { __byte_store(p, k, (count >> (k * 8)) & 255) }
}

// --- going on from a checkpoint -------------------------------------------------------

// Copy k of node i, which is c, goes on from the checkpoint: its state,
// or what its part keeps.
fn graph_ck_restore(c: *GraphCopy, i: i64, k: i64) (r: i64) {
    let n = graph_n(i)
    mut r = 0
    if c.st != 0 {
        let st: *GraphState = c.st
        let (at, len) = graph_ck_find(GRAPH_CK_STATE, i, k)
        if at != 0 {
            if len != st.size { mut r = graph_ck_bad() }
            mut r = msg_move(st.live, at, len)
            mut r = msg_move(st.saved, at, len)
        }
    } else if c.part != 0 {
        let p: *GraphPart = c.part
        let kind: i64 = p.kind
        mut r = graph_ck_resend(i, k, p)
        let (at, len) = graph_ck_find(GRAPH_CK_PART, i, k)
        if at != 0 {
            if kind == GRAPH_PART_REDUCE || kind == GRAPH_PART_SCAN {
                mut p.x = graph_ck_unval(graph_ck_port_edge(n.writes, 0), at + 4, graph_ck_in32(at))
            } else if kind == GRAPH_PART_CONCAT {
                mut p.kin = graph_ck_count(at, p.nin)
            } else if kind == GRAPH_PART_WINDOW {
                let e = graph_ck_port_edge(n.reads, 0)
                // (a window has room for its N values, p.x, and no more)
                let wn: i64 = graph_ck_count(at, p.x)
                let q: i64 = at + 8
                for j in 0..wn {
                    if p.in_msg == 1 && p.in_box == 0 {
                        let m: i64 = graph_ck_in32(q)
                        let v: i64 = graph_ck_unval(e, q + 4, m)
                        let one: i64 = __malloc(8)
                        __mem_store(one, v)
                        mut r = graph_win_put(p, v)
                        mut r = __release(one, 8)
                        mut q = q + 4 + m
                    } else {
                        // the bytes of the element, as graph_win_put puts them
                        let v: i64 = 0
                        mut r = graph_ck_in(q, p.y)
                        if p.in_box > 0 {
                            mut r = graph_ck_in(q, p.in_box)
                            mut v = graph_box(q, p.in_box)
                        } else if p.z == 1 {
                            mut v = __f64_bits(f64(__mem_load_f32(q)))
                        } else {
                            for m in 0..p.y { mut v = v | (__byte_load(q, m) << (m * 8)) }
                        }
                        mut r = graph_win_put(p, v)
                        mut q = q + p.y
                    }
                }
            } else if kind == GRAPH_PART_COMBINE {
                mut p.keep = __malloc(48)
                if p.keep == 0 { mut r = graph_fail("not enough memory") }
                for j in 0..6 { __mem_store(p.keep + j * 8, 0) }
                mut p.have = graph_ck_count(at, 3)
                let q: i64 = at + 8
                for j in 0..2 {
                    if (p.have >> j) & 1 == 1 {
                        let m: i64 = graph_ck_in32(q)
                        __mem_store(p.keep + j * 8, graph_ck_unval(graph_ck_port_edge(n.reads, j), q + 4, m))
                        mut q = q + 4 + m
                    }
                }
            } else if kind == GRAPH_PART_JOIN {
                let size: i64 = p.z
                if size < 1 { mut size = 1 }
                mut p.keep = __malloc(48)
                mut p.keepr = __malloc(size * 32)
                if p.keep == 0 || p.keepr == 0 { mut r = graph_fail("not enough memory") }
                for j in 0..6 { __mem_store(p.keep + j * 8, 0) }
                let q: i64 = at
                for j in 0..2 {
                    // (a ring of the size values, and where its next one goes)
                    let cnt: i64 = graph_ck_count(q, size)
                    __mem_store(p.keep + 16 + j * 8, cnt)
                    __mem_store(p.keep + 32 + j * 8, graph_ck_count(q + 8, size - 1))
                    mut q = q + 16
                    let e = graph_ck_port_edge(n.reads, j)
                    for m in 0..cnt {
                        let slot: i64 = p.keepr + (j * size + m) * 16
                        __mem_store(slot + 8, graph_ck_in64(q))
                        let vn: i64 = graph_ck_in32(q + 8)
                        __mem_store(slot, graph_ck_unval(e, q + 12, vn))
                        mut q = q + 12 + vn
                    }
                }
            } else if kind == GRAPH_PART_SOURCE && graph_uri_kind(p.x) == GRAPH_URI_FILE {
                mut p.ckpos = graph_ck_count(at, 0x7fffffffffffffff)
                mut p.ckon = 1
                let (h, size) = graph_ck_file_mark(p.x + 5, p.ckpos)
                if size < p.ckpos || h != graph_ck_in64(at + 8) {
                    mut r = graph_fail(__str_cat(__str_cat(__str_cat(n.name, ": the file "), p.x + 5), " is not what it was at the checkpoint, so the source cannot go on where it was"))
                }
            } else {
                mut p.ckpos = graph_ck_count(at, 0x7fffffffffffffff)
                mut p.ckon = 1
                if kind == GRAPH_PART_SOURCE && len >= 8 + GRAPH_CK_OBJ {
                    mut p.keep = __malloc(GRAPH_CK_OBJ)
                    if p.keep == 0 { mut r = graph_fail("not enough memory") }
                    mut r = msg_move(p.keep, at + 8, GRAPH_CK_OBJ)
                }
            }
        }
    }
}

// The copies of the nodes are there and have not run: none may be in a
// graph with checkpoints that cannot; a graph that goes on from a
// checkpoint gets what they kept; and the checkpoints begin.
fn graph_ck_start() (r: i64) {
    mut r = 0
    let seen: i64 = __malloc(g_gr_nodes * 8 + 8)
    if seen == 0 { mut r = graph_fail("not enough memory") }
    for i in 0..g_gr_nodes { __mem_store(seen + i * 8, 0) }
    for k in 0..g_gr_cos {
        let c = &g_gr_co[k]
        let i: i64 = c.node
        // the nodes of a host of a group keep nothing: the hub gives their
        // values to another host when this one is lost
        let why: string = 0
        if g_gr_group == 0 { mut why = graph_ck_refused(c) }
        if why == 0 && g_gr_part != 0 && g_gr_ck_here == 0 { mut why = graph_ck_far(c) }
        if why != 0 && g_gr_part != 0 { mut r = graph_fail(__str_cat(__str_cat(__str_cat("the node ", graph_ck_name(c)), " is in a graph whose daemon keeps checkpoints"), why)) }
        if why != 0 { mut r = graph_ck_fail(__str_cat(__str_cat("the node ", graph_ck_name(c)), " is in a graph with checkpoints in "), why) }
        let j: i64 = __mem_load(seen + i * 8)
        __mem_store(seen + i * 8, j + 1)
        if g_gr_ck_in != 0 { mut r = graph_ck_restore(c, i, j) }
    }
    mut r = __release(seen, g_gr_nodes * 8 + 8)
    // the time comes from a thread of its own: a coroutine that waits for
    // the time would make every worker look at the clock after every
    // coroutine that it runs
    if g_gr_ck_tick == 0 { mut g_gr_ck_tick = __chan_create(4) }
    if g_gr_ck_tick == 0 { mut r = graph_fail("not enough memory") }
    let fds: i64 = __malloc(8)
    if __socket_pair(1, 1, 0, fds) != 0 { mut r = graph_fail("graph: no socket pair for the clock of checkpoints") }
    mut g_gr_ck_bell = __mem_load(fds) & 4294967295
    mut g_gr_ck_ring = __mem_load(fds) >> 32
    mut r = __release(fds, 8)
    mut r = __fcntl_set_nonblock(g_gr_ck_bell)
    mut r = __fcntl_set_nonblock(g_gr_ck_ring)
    __mem_store(g_gr_ckw + 16, 100)
    if g_gr_part != 0 { __mem_store(g_gr_ckw + 16, 1000) }
    if __thread_spawn(graph_ck_clock, 0) != 1 { mut r = graph_fail("graph: no thread for the clock of checkpoints") }
    let c: i64 = 0
    if g_gr_part != 0 {
        mut c = __coro_create(graph_ckpart)
    } else {
        mut c = __coro_create(graph_ckpointer)
    }
    if c == 0 { mut r = graph_fail("not enough memory") }
    mut g_gr_left = g_gr_left + 1
    mut r = graph_help(c)
}

// The clock of the checkpoints, a thread: a word into g_gr_ck_tick after
// every so many milliseconds (g_gr_ckw + 16), until the graph ends.
fn graph_ck_clock(a: i64) (r: i64) {
    // the pollfd of the bell: the descriptor, POLLIN, and what came
    let pf: i64 = __malloc(64)
    let junk: i64 = pf + 8
    __mem_store(pf, g_gr_ck_bell | (1 << 32))
    mut r = 0
    while __atomic_load(g_gr_ckw + 24) == 0 {
        if __poll(pf, 1, __atomic_load(g_gr_ckw + 16)) > 0 {
            // the time to sleep has changed
            mut r = __os_read(g_gr_ck_bell, junk, 32)
        } else if __chan_len(g_gr_ck_tick) == 0 {
            mut r = __chan_send(g_gr_ck_tick, 1)
        }
    }
    mut r = 0
}

// The clock is to tick after ms milliseconds from now on.
fn graph_ck_sleep(ms: i64) (r: i64) {
    mut r = 0
    if __atomic_load(g_gr_ckw + 16) != ms {
        __atomic_store(g_gr_ckw + 16, ms)
        let one: i64 = __malloc(8)
        __mem_store(one, 1)
        mut r = __os_write(g_gr_ck_ring, one, 1)
        mut r = __release(one, 8)
    }
}

// The last node has ended (graph_ends): the checkpoints end too.
fn graph_ck_end() (r: i64) {
    __atomic_store(g_gr_ckw + 24, 1)
    mut r = __chan_send(g_gr_ck_tick, 1)
    mut r = graph_ck_sleep(1)
}

// The sources hold (on 1), or go on (on 0).
fn graph_ck_hold(on: i64) (r: i64) {
    mut r = 0
    if on == 1 {
        let h: i64 = __chan_create(1)
        if h == 0 { mut r = graph_fail("not enough memory") }
        __mem_store(g_gr_ckw + 8, h)
        __atomic_store(g_gr_ckw, 1)
    } else {
        let h: i64 = __mem_load(g_gr_ckw + 8)
        __atomic_store(g_gr_ckw, 0)
        mut r = __chan_close(h)
        // nobody waits for the channel of the hold before the last one
        if g_gr_ck_old2 != 0 { mut r = __chan_free(g_gr_ck_old2) }
        mut g_gr_ck_old2 = g_gr_ck_old
        mut g_gr_ck_old = h
    }
}

// The checkpoint b goes to its place, in place of the one before.
fn graph_ck_write(b: *Buf) (r: i64) {
    let path: string = g_gr_ck + 5
    let tmp: string = __str_cat(path, ".tmp")
    let fd: i64 = __os_create(tmp, 420)
    mut r = -1
    if fd >= 0 {
        mut r = graph_bytes_out(fd, 0, buf_ptr(b), buf_len(b))
        if r == 0 { mut r = __os_sync(fd) }
        let c: i64 = __os_close(fd)
        if r == 0 { mut r = __os_rename(tmp, path) }
        if r != 0 { mut c = __os_unlink(tmp) }
    }
    let f: i64 = __release(tmp, __str_len(tmp) + 1)
    if r == 0 {
        mut g_gr_ck_seq = g_gr_ck_seq + 1
        mut g_gr_ck_made = g_gr_ck_made + 1
        mut g_gr_ck_bytes = buf_len(b)
    } else {
        mut r = graph_ck_tell("cannot write the checkpoint")
    }
    mut r = buf_free(b)
    mut r = __release(b, 24)
}

// The graph has ended well: its checkpoint goes.
fn graph_ck_remove() (r: i64) {
    mut r = 0
    if g_gr_ck != 0 && g_gr_ckw != 0 { mut r = __os_unlink(g_gr_ck + 5) }
    mut r = 0
}

// Say once why a checkpoint was not taken: text, and what g_gr_ck_why has.
fn graph_ck_tell(text: string) (r: i64) {
    mut r = 0
    if g_gr_ck_told == 0 {
        mut g_gr_ck_told = 1
        let b: *Buf = __malloc(24)
        mut r = buf_init(b, 256)
        mut r = buf_str(b, "graph ")
        mut r = buf_str(b, g_gr_name)
        mut r = buf_str(b, ": no checkpoint in ")
        mut r = buf_str(b, g_gr_ck)
        mut r = buf_str(b, " this time: ")
        mut r = buf_str(b, text)
        mut r = buf_byte(b, '\n')
        mut r = buf_add(b, buf_view(g_gr_ck_why))
        mut r = __os_write(2, buf_ptr(b), buf_len(b))
        mut r = buf_free(b)
    }
}

// The checkpoints of the graph, every g_gr_ck_ms: hold the sources, wait
// for a quiet moment, take what the graph has, let the sources go on, and
// write it.  It also says when every node waits and nothing can come
// (graph_stuck), which the scheduler cannot see while this waits for the
// time.
coro graph_ckpointer() {
    let me: i64 = __coro_self()
    let s: i64 = 0
    let due: i64 = __clock_ns() + g_gr_ck_ms * 1000000
    let quiet: i64 = 0
    let last: i64 = -1
    let limit: i64 = g_gr_ck_ms * 1000000
    if limit < 5000000000 { mut limit = 5000000000 }
    while g_gr_left > 1 {
        // the next tick: in 1 ms while it looks at a graph that may be
        // stuck, else in 100 ms (or when the checkpoint is due)
        let ms: i64 = (due - __clock_ns()) / 1000000 + 1
        if ms > 100 { mut ms = 100 }
        if quiet > 0 || ms < 1 { mut ms = 1 }
        mut s = graph_ck_sleep(ms)
        while __chan_recv_b(g_gr_ck_tick) != 1 { }
        if g_gr_left > 1 && __clock_ns() >= due {
            // a checkpoint: the sources hold, and the others run dry
            mut s = graph_ck_hold(1)
            let t0: i64 = __clock_ns()
            let done: i64 = 0
            let unclean: i64 = 0
            let b: *Buf = 0
            mut s = graph_ck_sleep(1)
            while done == 0 {
                while __chan_recv_b(g_gr_ck_tick) != 1 { }
                if g_gr_left <= 1 {
                    mut done = 4
                } else {
                    let mine: i64 = __mem_load(me + GRAPH_CO_LINK)
                    let w1: i64 = graph_ck_idle(mine)
                    if w1 >= 0 {
                        if graph_ck_clean_all() == 1 {
                            mut b = graph_ck_take()
                            if graph_ck_idle(mine) == w1 {
                                mut done = 1
                            } else {
                                mut s = buf_free(b)
                                mut s = __release(b, 24)
                                mut b = 0
                            }
                        } else {
                            mut unclean = unclean + 1
                            if unclean >= 3 { mut done = 2 }
                        }
                    } else {
                        mut unclean = 0
                    }
                    if done == 0 && __clock_ns() - t0 > limit { mut done = 3 }
                }
            }
            mut s = graph_ck_hold(0)
            let held: i64 = __clock_ns() - t0
            mut g_gr_ck_held = g_gr_ck_held + held
            if held > g_gr_ck_most { mut g_gr_ck_most = held }
            if done == 1 { mut s = graph_ck_write(b) }
            if done == 2 { mut s = graph_ck_tell("this node does not get to the place between two values while the sources hold") }
            if done == 3 { mut s = graph_ck_tell("the graph did not come to a quiet moment while the sources held") }
            mut due = __clock_ns() + g_gr_ck_ms * 1000000
            mut quiet = 0
        } else if g_gr_left > 1 && g_gr_keep == 0 {
            // every node waits, and nothing can come
            let w: i64 = graph_ck_idle(__mem_load(me + GRAPH_CO_LINK))
            if w >= 0 && (quiet == 0 || w == last) {
                mut quiet = quiet + 1
                mut last = w
            } else {
                mut quiet = 0
            }
            if quiet >= 3 {
                // the copies wait: say for what
                mut s = graph_stuck()
            }
        }
    }
}

// The line of --graph-stats: how many checkpoints, how long the sources
// held for them, and the one the graph went on from.
fn graph_ck_stats(b: *Buf) (r: i64) {
    mut r = buf_str(b, "  checkpoints in ")
    mut r = buf_str(b, g_gr_ck)
    mut r = buf_str(b, ": ")
    mut r = buf_num(b, g_gr_ck_made)
    mut r = buf_str(b, " written, the last of ")
    mut r = buf_num(b, g_gr_ck_bytes)
    mut r = buf_str(b, " bytes; the sources held ")
    mut r = buf_num(b, g_gr_ck_held / 1000000)
    mut r = buf_str(b, " ms in all, ")
    mut r = buf_num(b, g_gr_ck_most / 1000)
    mut r = buf_str(b, " us at most")
    if g_gr_ck_from > 0 {
        mut r = buf_str(b, "; it went on from number ")
        mut r = buf_num(b, g_gr_ck_from)
    }
    mut r = buf_byte(b, '\n')
}

// --- in a part of a graph that daemons run -------------------------------------
//
// A daemon that keeps checkpoints of a graph (dfvm/daemon/DAEMON.md,
// "Checkpoints") says so to each part with the frame I before S: its
// count is 1 when the part runs on the daemon of the hub, and its payload
// what the part kept at the last checkpoint ("AGP1", 4 bytes how many
// entries, and the entries of a checkpoint), or nothing.  Then:
//
//   H   hold the sources; the part says P (no payload) whenever nothing
//       runs and every node is between two values (graph_ckpart)
//   T   say what you keep: Y with count 1 and the payload of I, when
//       nothing has come since the last P but this T; else Y with count
//       0, and a new P when it is quiet again
//   L   let the sources go on
//
// The values on an edge to or from another host are not the part's own:
// what came and its nodes have not taken ('R') and what they sent that
// has not gone ('W') go to the hub, which puts them into its queue of the
// edge when the graph goes on from the checkpoint, the first in front of
// what it held and the second behind it.

let g_gr_ckpart: i64 = 0    // 1 in a part whose daemon keeps checkpoints
let g_gr_ck_here: i64 = 0   // 1 when it runs on the daemon of the hub
let g_gr_fin: i64 = 0       // how many frames came from the daemon
let g_gr_ck_ask: i64 = 0    // 1 when the daemon asked for what it keeps

// Why the copy c, in a part that does not run on the daemon of the hub,
// cannot be in a graph with checkpoints: its files and connections stay on
// the machine of the hub; or 0.
fn graph_ck_far(c: *GraphCopy) (why: string) {
    mut why = 0
    if c.part != 0 {
        let p: *GraphPart = c.part
        if (p.kind == GRAPH_PART_SOURCE || p.kind == GRAPH_PART_SINK) && graph_uri_kind(p.x) != GRAPH_URI_STDOUT {
            mut why = ": its files and connections stay on the host of the hub (here), where the checkpoints are"
        }
    }
}

// A frame of checkpoints came from the daemon (graph_got): I, H, T or L
// with count and the payload of len bytes at p.  0, or 1 when it does not
// fit.
fn graph_ck_frame(kind: i64, count: i64, p: i64, len: i64) (r: i64) {
    mut r = 0
    if kind == 'I' {
        if g_gr_run == 1 || g_gr_ckpart == 1 || g_gr_ckw != 0 {
            mut r = 1
        } else {
            mut g_gr_ckpart = 1
            mut g_gr_ck_here = count & 1
            let s: i64 = graph_ck_setup()
            mut g_gr_ck_tick = __chan_create(4)
            if g_gr_ck_tick == 0 { mut s = graph_fail("not enough memory") }
            if len > 0 {
                if len < 8 || __byte_load(p, 0) != 'A' || __byte_load(p, 1) != 'G' || __byte_load(p, 2) != 'P' || __byte_load(p, 3) != '1' {
                    mut r = 1
                } else {
                    let b: *Buf = __malloc(24)
                    mut s = buf_init(b, len)
                    mut s = buf_bytes(b, p, len)
                    mut g_gr_ck_in = b
                    mut g_gr_ck_nents = graph_rec_get32(buf_ptr(b) + 4)
                    mut g_gr_ck_ents = buf_ptr(b) + 8
                    mut s = graph_ck_entries(g_gr_ck_ents, g_gr_ck_nents, buf_ptr(b) + len)
                    mut s = graph_ck_part_edges_in()
                }
            }
        }
    } else if g_gr_ckpart == 0 {
        mut r = 1
    } else {
        if kind == 'H' && __atomic_load(g_gr_ckw) == 0 { mut r = graph_ck_hold(1) }
        if kind == 'L' && __atomic_load(g_gr_ckw) == 1 { mut r = graph_ck_hold(0) }
        if kind == 'T' { mut g_gr_ck_ask = 1 }
        if __chan_len(g_gr_ck_tick) == 0 { mut r = __chan_send(g_gr_ck_tick, 1) }
        mut r = 0
    }
}

// The part goes on from a checkpoint, before its nodes run: the edges of
// its own hold what they held, and those to and from other hosts nothing
// (the hub has their values).  The first values of the edges are in them
// already: they go.
fn graph_ck_part_edges_in() (r: i64) {
    for k in 0..g_gr_edges {
        let e = &g_gr_edge[k]
        if e.wr != 0 {
            while __chan_len(e.wr) > 0 { mut r = graph_free(e, __chan_recv(e.wr)) }
        }
        if e.rd != 0 {
            while __chan_len(e.rd) > 0 { mut r = graph_free(e, __chan_recv(e.rd)) }
        }
    }
    mut g_gr_fpn = 0
    mut r = graph_ck_edge_values()
}

// What this part keeps: the payload of the frame Y.
fn graph_ck_take_part() (b: *Buf) {
    let r: i64 = 0
    mut b = __malloc(24)
    if b == 0 { mut r = graph_fail("not enough memory") }
    mut r = buf_init(b, 65536)
    mut r = buf_str(b, "AGP1")
    mut r = graph_rec_u32(b, 0)
    let count: i64 = 0
    // a host of a group keeps nothing
    if g_gr_group == 0 { mut count = graph_ck_edges(b) + graph_ck_copies(b) }
    let p: i64 = buf_ptr(b) + 4
    for k in 0..4 { __byte_store(p, k, (count >> (k * 8)) & 255) }
}

// The checkpoints of a part: while the sources hold, say P when nothing
// runs and every node is between two values, and answer T.
coro graph_ckpart() {
    let me: i64 = __coro_self()
    let s: i64 = 0
    let said: i64 = -1         // how many frames had come when it said P
    while g_gr_left > 1 {
        if __atomic_load(g_gr_ckw) == 1 {
            mut s = graph_ck_sleep(1)
        } else {
            mut s = graph_ck_sleep(1000)
        }
        while __chan_recv_b(g_gr_ck_tick) != 1 { }
        if g_gr_left > 1 && __atomic_load(g_gr_ckw) == 1 {
            let mine: i64 = __mem_load(me + GRAPH_CO_LINK)
            if g_gr_ck_ask == 1 {
                // T: what it keeps, when nothing but T came since its P;
                // the coroutine that read T may still run, so the answer
                // waits until nothing runs
                let f: msg = 0
                if g_gr_fin != said + 1 {
                    mut f = graph_frame('Y', 0, 0, 0)
                } else {
                    let w1: i64 = graph_ck_idle(mine)
                    if w1 >= 0 && graph_ck_clean_all() == 1 {
                        let b: *Buf = graph_ck_take_part()
                        if graph_ck_idle(mine) == w1 {
                            mut f = graph_frame('Y', 0, 1, buf_len(b))
                            mut s = msg_move(i64(f) + 32, buf_ptr(b), buf_len(b))
                        }
                        mut s = buf_free(b)
                        mut s = __release(b, 24)
                    }
                }
                if f != 0 {
                    mut g_gr_ck_ask = 0
                    mut s = __chan_send_b(g_gr_out, f)
                    mut said = -1
                }
            } else if said != g_gr_fin {
                let w1: i64 = graph_ck_idle(mine)
                if w1 >= 0 && graph_ck_clean_all() == 1 && graph_ck_idle(mine) == w1 {
                    mut said = g_gr_fin
                    mut s = __chan_send_b(g_gr_out, graph_frame('P', 0, 0, 0))
                }
            }
        } else {
            mut said = -1
        }
    }
}
