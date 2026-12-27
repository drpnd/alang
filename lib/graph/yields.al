// lib/graph/yields.al: a file of lib/graph.al, which imports it:
// coroutines that yield as nodes.

// --- coroutines that yield as nodes ----------------------------------------
//
// A coroutine of the program whose results are the edges it writes runs
// as a node by itself: the compiler writes its yields so that they send
// to those edges (dfvm_node_yield in the compiler), and the closure of the
// node gives it this record at +64 of its frame, graph_yielder(C, NODE,
// PACE).  A yield to an edge that nobody reads any more drops the value
// (graph_yunsent); when that is so for all its edges, the coroutine ends.
// With PACE 1 the node reads one edge, and the coroutine yields once for
// each value of it: it takes the next value before it goes on after a
// yield, drops it (graph_ydrop), and ends at the end of that edge.
struct GraphYield {
    n: i64,             // how many edges it writes
    last: i64,          // the port of the last yield
    open: i64,          // how many of the edges are read
    pace: i64,          // with PACE 1 the channel it reads, else 0
    pbox: i64,          // what a value of that edge is: 0 a word, -1 a
                        // message, else the bytes of a struct or a slice
    node: i64
    // then for each edge 24 bytes: the channel, what its values are, 1
    // when nobody reads it
}

// What a value of the edge e is, for graph_drop_word.
fn graph_box_of(e: *GraphEdge) (r: i64) {
    mut r = e.box
    if e.is_msg == 1 { mut r = -1 }
}

// The value v, which is box (graph_box_of), is dropped.
fn graph_drop_word(box: i64, v: i64) (r: i64) {
    mut r = 0
    if v != 0 {
        if box < 0 { mut r = msg_free(v) }
        if box > 0 { mut r = __heap_free(v, box) }
    }
}

// The coroutine c of a copy of node i sends its yields to the edges of the
// node: c, or 0 when it could not be made.
fn graph_yielder(c: i64, i: i64, pace: i64) (r: i64) {
    let n = graph_n(i)
    let k: i64 = graph_ports(n.writes)
    mut r = c
    if c != 0 {
        let y: *GraphYield = graph_mem(__size_of(GraphYield) + k * 24)
        mut *y = GraphYield { n: k, open: k, node: i }
        let q: i64 = n.writes
        let j: i64 = 0
        while q != 0 {
            let port = graph_p(q)
            let at: i64 = i64(y) + __size_of(GraphYield) + j * 24
            __mem_store(at, graph_writes(port.edge))
            __mem_store(at + 8, graph_box_of(graph_e(port.edge)))
            mut j = j + 1
            mut q = port.next
        }
        if pace == 1 {
            let port = graph_p(n.reads)
            mut y.pace = graph_reads(port.edge)
            mut y.pbox = graph_box_of(graph_e(port.edge))
        }
        __mem_store(c + 64, i64(y))
    }
}

// The value v of a yield to the edge j of the record y went nowhere:
// nobody reads that edge.  How many edges are still read.
fn graph_yunsent(y: *GraphYield, j: i64, v: i64) (r: i64) {
    let at: i64 = i64(y) + __size_of(GraphYield) + j * 24
    mut r = graph_drop_word(__mem_load(at + 8), v)
    if __mem_load(at + 16) == 0 {
        __mem_store(at + 16, 1)
        mut y.open = y.open - 1
    }
    mut r = y.open
}

// A value that came in form 2 is dropped: the yield takes its place.
fn graph_ydrop(y: *GraphYield, v: i64) (r: i64) {
    mut r = graph_drop_word(y.pbox, v)
}

// __yield_to(j, v) with a port that is computed: the port, which is the
// last one when j is no port.
fn graph_yto(y: *GraphYield, j: i64) (r: i64) {
    mut r = j
    if r < 0 || r >= y.n { mut r = y.n - 1 }
    mut y.last = r
}
