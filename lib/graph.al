// lib/graph.al: runs the graph of a program, on one host or as one part of
// a graph that several hosts run together.
//
//   import "lib/graph.al"
//
//   coro rows(out: chan<i64>, n: i64) { ... __chan_send_b(out, y) ... }
//   coro compute(rows: chan<i64>, done: chan<msg>) { for y in rows { ... } }
//   coro draw(done: chan<msg>) { for m in done { ...  msg_free(m) } }
//
//   graph main {
//       jobs = chan<i64>(8)
//       rows(480) |> jobs |> @left/compute[4] |> @page/draw
//       ...
//   }
//
// The compiler makes a function from every block graph (SYNTAX.md,
// "Graphs"): it describes the edges and nodes of the graph with the
// functions of "the description" below.  The function main of the program
// is graph_begin, the function of the graph without parameters, and
// graph_run.  A graph that stands in another one as a node is a call of
// its function between graph_enter and graph_leave: its nodes and edges
// are nodes and edges of the one graph that runs.
//
// A node finishes when its coroutine ends.  An edge ends when all nodes
// that write it have finished: its readers get what is left, and their
// loops end.  When all nodes that read an edge have finished, what comes
// is dropped, and __chan_send_b gives -1.  The graph ends with its last
// node.  When every node waits for an edge and nothing can come, the graph
// stops with status 1 and says who waits for what (graph_stuck).
//
// For the program: graph_arg(i) and graph_num(i, d) are the arguments of
// the graph, graph_copy() in the arguments of a node is the number of the
// copy, and graph_fail(text) stops the whole graph.
//
// Groups.  A node @HOST[]/NODE runs on every host of a group, and the
// hosts of a group may come and go while the graph runs.  Each value of
// the one edge that such a node reads is a piece of work: what the node
// sends before it asks for the next value belongs to it.  The daemon keeps
// the value until this work is done, and gives it to another host when
// the first one is lost, so every result comes once.  A node on a group
// must not keep anything from one value for the next one, and when it
// sends something before the first value or after the last one, the graph
// fails.  graph_copy() counts the copies of each host, and graph_place()
// says which host of the group this is.  spawn NAME on a group starts a
// copy for every value that comes here, and what the copy sends is the
// result of the value: it goes when the copy has ended (graph_job_new).
//
// Parts.  Started by its user, a program runs every node itself, whatever
// host it is for.  A daemon or a page (dfvm/daemon/DAEMON.md, "Graphs")
// starts it with the name part:HOST or part:HOST+HOST..., and then it runs
// the nodes of these hosts only; part:HOST[K] is number K of the hosts of a
// group.  Descriptor 0 is its link to the daemon,
// and the edges that have an end on another host go through it as frames:
//
//   4 bytes  length of the payload
//   1 byte   kind, a letter
//   1 byte   0
//   2 bytes  edge
//   4 bytes  count
//   4 bytes  0
//   ...      payload
//
// all numbers with the lowest byte first.  To the daemon:
//
//   G   the description of the graph, as JSON
//   R   the nodes here are ready to run; the payload has 8 bytes for each
//       edge, how many of them read it
//   D   count values that nodes here have sent
//   E   no more of them come
//   C   count more values may come: the nodes here have taken as many
//   K   the nodes here that read have finished
//   B   count values that came too late, for other readers
//   F   no more of these come
//   Z   the part has finished
//   V   one value of this edge is done; the payload is the number of the
//       value, 8 bytes, and for each of the count results the number of
//       its edge, 8 bytes, and the result as in D
//   N   the nodes here have finished, and the part waits for the word W:
//       it has names of the store to swap when the whole graph has ended
//       well (sink("store:NAME"), lib/graph_store.al); Z follows the swap
//
// and from it:
//
//   S   all parts are ready: run; the payload has 8 bytes for each edge,
//       how many values may be here that the nodes have not taken yet
//   D   count values for the nodes here that read
//   E   no more of them come
//   C   count more values may be sent
//   K   nobody reads this edge any more
//   W   every other part has ended well: swap the names
//
// The payload of D and B are the values: 8 bytes each, or for messages 4
// bytes length, 4 bytes 0, and the bytes with zeros up to a multiple of 8.
//
// The part of a host of a group sends G, R, V, K, E and Z only.  The
// values that come for an edge are counted from 0: this is their number
// in V, which takes the place of C too.
//
// Import it as import "lib/graph.al" (it imports lib/msg.al and
// lib/buf.al).

import "lib/target.al"
import "lib/buf.al"
import "lib/msg.al"

// The parts of the library, as the compiler numbers them in the calls of
// graph_part and graph_part3 (PART_... in selfhost/parser/names.al).
const GRAPH_PART_SOURCE = 1       // source(PLACE)
const GRAPH_PART_SINK = 2         // sink(PLACE)
const GRAPH_PART_MAP = 3          // map(F)
const GRAPH_PART_FILTER = 4       // filter(F)
const GRAPH_PART_REDUCE = 5       // reduce(F, FIRST)
const GRAPH_PART_BROADCAST = 6    // broadcast: every value to every edge
const GRAPH_PART_MERGE = 7        // merge: the values of several edges as they come
const GRAPH_PART_CONCAT = 8       // concat: one edge after the other
const GRAPH_PART_SPLIT = 9        // split(F): each value to the edge F names
const GRAPH_PART_ROUTE = 10       // route(R)
const GRAPH_PART_PROGRAM_ROUTE = 11 // a route of the program
const GRAPH_PART_EACH = 12        // a function at the end of a chain
const GRAPH_PART_DELAY = 13       // delay(V): V first, then what it reads
const GRAPH_PART_SCAN = 14        // scan(F, FIRST): reduce that sends every step
const GRAPH_PART_ZIP = 15         // zip(F): F of one value of each of two edges
const GRAPH_PART_COMBINE = 16     // combine_latest(F): F of the newest of each
const GRAPH_PART_JOIN = 17        // join(KA, KB, N, F): F of values with one key
const GRAPH_PART_TICKS = 18       // ticks(MS): 0, 1, 2, ... every MS ms
const GRAPH_PART_WINDOW = 19      // window(N): the values in slices of N
const GRAPH_PART_WINDOW_MS = 20   // window_ms(MS): a slice of every MS ms
const GRAPH_PART_TIMEOUT = 21     // timeout(MS, V): V when MS ms pass without one
const GRAPH_PART_DEBOUNCE = 22    // debounce(MS): the last value of each burst
const GRAPH_PART_RESULTS = 23     // a function that gives Result<T, E>
const GRAPH_PART_CHAIN = 24       // functions, map and filter run as one node

// What a failure in a copy of a node does (GraphNode.fail; 0 is
// GRAPH_FAIL_STOP too), and how its copies share the values (order).
const GRAPH_FAIL_STOP = 1         // the graph stops
const GRAPH_FAIL_SKIP = 2         // fail: skip, the value is left out
const GRAPH_FAIL_RESTART = 3      // fail: restart(K, MS), the copy starts again
const GRAPH_FAIL_EDGE = 4         // fail: EDGE, its text goes to an edge
const GRAPH_ORDERED = 1           // NAME[N, ordered]: results in the order of the values
const GRAPH_BY_KEY = 2            // NAME[N, by F]: each value to the copy of its key

// What a place of source and sink is (graph_uri_kind).
const GRAPH_URI_TCP_LISTEN = 1    // "tcp-listen:PORT": one connection that comes to the port
const GRAPH_URI_TCP = 2           // "tcp:PORT": a connection to the port
const GRAPH_URI_FILE = 3          // "file:PATH"
const GRAPH_URI_STDIN = 4         // "stdin"
const GRAPH_URI_STDOUT = 5        // "stdout"
const GRAPH_URI_UDP = 6           // "udp:PORT": datagrams
const GRAPH_URI_LISTEN = 7        // "listen:PORT": the descriptor of every connection

struct GraphEdge {
    name: string,       // "" for an edge between two nodes
    type: string,       // the type of its values
    size: i64,          // how many values fit
    is_msg: i64,        // 1 when its values are messages
    box: i64,           // for a struct or a slice the bytes of a value: it
                        // goes through the channel as the address of a
                        // copy on the heap.  0: a value is one word
    writers: i64,       // how many copies of nodes here write it
    readers: i64,       // and read it
    far_writers: i64,   // 1 when nodes of other hosts write it
    far_readers: i64,   // and read it
    rd: i64,            // the channel that nodes here read
    wr: i64,            // the channel that nodes here write
    came: i64,          // the channel of what came in, for graph_receiver
    may: i64,           // the channel of how much may go out, for
                        // graph_sender; on a host of a group 1 when nobody
                        // reads the edge any more
    gone: i64,          // 1 when the readers here have finished
    tell: i64,          // 1 when the daemon is to hear of that, +2 when
                        // the writers here have finished and it does not
                        // know it otherwise
    room: i64,          // how many values may be here at once
    count: i64,         // how many have come, on a host of a group
    tag: i64,           // the GraphTag of the graph whose block has it
                        // (0: the graph of the program), and its number
    at: i64,            // among the edges of the block, for the live view
    more: i64,          // on a host of a group: how many more values a
                        // spawn node that reads it works on at once than
                        // it has copies
    first: i64,         // its first values (first: [...], delay), in a
                        // channel of their own until its channel is made
    full: i64,          // what a send does when it is full: 0 it waits,
                        // 1 the new value is dropped, 2 the oldest one
                        // (full: drop_new, drop_oldest, latest)
    norec: i64,         // 1 when its values cannot go into a record
                        // (slices, addresses, structs that hold them)
    rec: i64            // 1 when sources alone write it, and --graph-record
                        // or --graph-replay is on: graph_recorder or
                        // graph_replayer stands between them and it
}

struct GraphNode {
    name: string,
    host: string,
    copies: i64,        // 0: one for each processor
    here: i64,          // how many copies run in this part
    started: i64,       // and how many of them are started
    reads: i64,         // its ports: the first of the edges it reads
    writes: i64,        // and of those it writes; 0 for none
    group: i64,         // 1 when its host is a group
    made: i64,          // the closure that makes the coroutine of a copy
    short: string,      // its name in its block, without the graphs around
    tag: i64,           // the GraphTag of the graph whose block has it
    at: i64,            // (0: the program's), and its number among the
                        // nodes of the block
    spawn: i64,         // for spawn NAME its GraphSpawn, else 0
    first: i64,         // in a new copy of a graph that spawn starts, the
                        // coroutine that is its first copy, or 0
    order: i64,         // 1: its copies give their results in the order
                        // of the values (NAME[N, ordered]), 2: each value
                        // goes to the copy of its key (NAME[N, by F])
    key: i64,           // F of by F
    seq: i64,           // ordered: the number of the next value, the
    lock: i64,          //   lock of taking one, the results of values
    done: i64,          //   (GraphOrder), a channel that the copies wait
    room: i64,          //   on until all is sent, and tokens for the
                        //   values that may be in work at once
    own: i64,           // by F: a channel for each copy; ordered: a
                        // channel that is closed when all is sent
    fail: i64,          // what a failure in a copy does (NAME[N, fail:
                        // ...]): 0 or 1 the graph stops, 2 skip, 3
                        // restart(K, MS), 4 its text goes to an edge
    flimit: i64,        // K and MS of restart(K, MS)
    fms: i64,
    fedge: i64,         // the edge of fail: EDGE, or -1
    fails: i64,         // how many failures it had, and when the first
    fsince: i64,        //   of those that count for restart(K, MS) was
    skip: i64,          // 1 for a source that --graph-replay leaves out
    stsize: i64,        // NAME[N, state]: the bytes of the state of a
                        // copy, 0 for a node without
    memo: i64,          // NAME[N, memo]: its record of lib/graph_store.al
                        // (GraphMemo), 0 for a node without
    hits: i64,          // memo: the calls that were not done again, and
    misses: i64         //   those that were done
}

// The results of one value of a node whose copies keep the order: its
// number (-1: a copy has ended), how many, and for each the edge and the
// value.
struct GraphOrder {
    seq: i64,
    count: i64
}

// Where a graph stands in another one, for the live view: the use of the
// graph name as the node number at of the block g, inside the use up (0:
// in the graph of the program).
struct GraphTag {
    up: i64,
    g: string,
    at: i64,
    name: string
}

// spawn NAME, a node that starts a new NAME for every value of the edge
// it reads (graph_spawner): a coroutine, or a copy of a graph.
struct GraphSpawn {
    node: i64,          // its number
    f: i64,             // the closure that makes a new one from a value
    kind: i64,          // 0: a coroutine, 1: a graph
    limit: i64,         // how many may run at once; 0: no limit
    room: i64,          // with a limit, a channel of so many tokens
    ended: i64,         // a token when one of them has ended
    outs: i64,          // the edges that they write: channel and size,
    nout: i64,          // 16 bytes each, and how many
    box: i64,           // the bytes of a value that is a struct or a slice
    made: i64,          // how many it has started
    live: i64,          // and how many of them run
    inst: i64,          // the GraphInst that it stands in, or 0
    mark: i64,          // for the live view: the line whose sums acc has,
    first: i64,         // the first copy of that line, and acc_room
    acc: i64,           // GraphLive from acc on
    acc_room: i64,
    group: i64          // 1 on a host of a group: the values come with
                        // their numbers, and every copy is a GraphJob
}

// The work of a copy that spawn started on a host of a group: one value,
// whose results go to the daemon with the word that it is done when the
// last coroutine of the copy has ended.  The edges of the spawn node are
// edges of the copy for it, and a coroutine for each, graph_collector,
// puts what comes there behind its results.
struct GraphJobOut {
    edge: i64,          // the edge of the spawn node
    mine: i64,          // the edge of the copy in its place
    res: Buf,           // its results so far: for each the edge, and the
                        // value as in the frame D
    count: i64          // how many
}
struct GraphJob {
    value: i64,         // the number of the value
    edge: i64,          // the edge that the spawn node reads
    nout: i64,          // how many edges it writes
    out: *GraphJobOut   // for each one
}

// A copy of a graph (or a coroutine) that spawn has started.  Its nodes,
// edges and ports have numbers of their own: (slot + 1) << 32 and the
// place in its tables (graph_e, graph_n, graph_p).  Its memory is an
// arena, which goes back when its last coroutine has ended.
struct GraphInst {
    slot: i64,
    spawn: *GraphSpawn,
    up: i64,            // the GraphInst of the spawn node, or 0
    k: i64,             // its number among those of the spawn node
    arena: i64,
    edge: *GraphEdge,
    edges: i64,
    edge_room: i64,
    node: *GraphNode,
    nodes: i64,
    node_room: i64,
    port: *GraphPort,
    ports: i64,
    port_room: i64,
    co: *GraphCopy,
    cos: i64,
    co_room: i64,
    left: i64,          // its coroutines that have not ended, and the
                        // copies that its spawn nodes started
    tag: i64,           // its GraphTag
    job: *GraphJob      // on a host of a group, its work, or 0
}

// A coroutine of a GraphInst: copy k of it (-1: a helper of a part, -2:
// a graph_collector).
struct GraphLink {
    co: i64,
    inst: *GraphInst,
    k: i64,
    next: i64
}

// One edge of a node, and the next port of the node (0: the last).
struct GraphPort {
    edge: i64,
    next: i64
}

// A copy of a node that was started.
struct GraphCopy {
    co: i64,            // its coroutine
    node: i64,
    part: i64           // its GraphPart when the node is a part of the
                        // library, or 0
}

// A graph that stands in another one, while its function describes it.
struct GraphUse {
    prefix: string,     // in front of the names of its nodes and edges
    host: string,       // of the nodes that name none
    copy: i64,          // what graph_copy() was around it
    tag: i64            // its GraphTag
}

// What a copy of a node on a group of hosts writes to one edge.
struct GraphOut {
    edge: i64,          // -1 behind the last one
    ch: i64
}

// A copy of a node on a group of hosts (graph_worker).
struct GraphWork {
    co: i64,            // the coroutine of the copy
    rd: i64,            // the channel that it reads
    edge: i64,          // the edge that it reads
    value: i64,         // the number of the value that it works on, -1:
                        // none
    res: *Buf,          // the results so far
    count: i64,         // how many there are
    outs: *GraphOut     // the edges that it writes
}

let g_gr_name: string = 0      // the name of the graph
let g_gr_argc: i64 = 0
let g_gr_argv: i64 = 0
let g_gr_part: i64 = 0      // the hosts of this part, "left+right", or 0:
                            // all hosts are here
let g_gr_edge: *GraphEdge = 0
let g_gr_edges: i64 = 0
let g_gr_edge_room: i64 = 0
let g_gr_node: *GraphNode = 0
let g_gr_nodes: i64 = 0
let g_gr_node_room: i64 = 0
let g_gr_port: *GraphPort = 0   // port 0 is no port
let g_gr_ports: i64 = 1
let g_gr_port_room: i64 = 0
let g_gr_use: *GraphUse = 0     // the graphs around what is described now
let g_gr_depth: i64 = 0
let g_gr_co: *GraphCopy = 0     // the copies that were started
let g_gr_cos: i64 = 0
let g_gr_room: i64 = 0          // and how many fit
let g_gr_q: i64 = 0         // the scheduler
let g_gr_workers: i64 = 0   // how many threads; 0: as many as make sense
let g_gr_left: i64 = 0      // coroutines that graph_ends waits for
let g_gr_end: i64 = 0       // the channel that gets the finished ones
let g_gr_out: i64 = 0       // the channel of the frames to the daemon
let g_gr_in: *Buf = 0       // the buffer of what comes from it
let g_gr_run: i64 = 0       // 1 when the daemon has said S
let g_gr_busy: i64 = 0      // 1 while the scheduler runs (on a page)
let g_gr_keep: i64 = 0      // 1 when values come from outside the nodes
let g_gr_show: i64 = 0      // 1 to print the description (--graph)
let g_gr_group: i64 = 0     // 1 when this part is a host of a group
let g_gr_order: i64 = 0     // the GraphNode of the copy that starts, when
                            // its values are in order or by a key
let g_gr_work: *GraphWork = 0   // the copy that starts, for graph_reads
let g_gr_st: i64 = 0        // the GraphState of the copy with state that
                            // starts, for graph_reads and graph_state
let g_gr_made: i64 = 0      // the GraphPart of the copy that starts, or 0
                                // and graph_writes: see graph_worker
let g_gr_lockc: i64 = 0     // the lock of what follows, and of the tables
                            // while the graph runs: a channel with one
                            // token (graph_lock)
let g_gr_lockw: i64 = 0     // words for the live view: +8 the end is
                            // asked for, +16 its last line is written,
                            // +24 the lock of the tables against it
let g_gr_mk: *GraphInst = 0     // the copy that spawn describes now, or 0
let g_gr_insts: i64 = 0     // the GraphInst of each slot (0: free), 8
let g_gr_nslot: i64 = 0     //   bytes each: how many slots there are
let g_gr_free: i64 = 0      //   and the first free one, plus 1
let g_gr_links: i64 = 0     // 4096 lists of GraphLink, by coroutine
let g_gr_spawns: i64 = 0    // how many spawn nodes the program has
let g_gr_ebb: i64 = 0       // a token when fewer coroutines run than
                            // 65536, for spawn nodes that wait for it
let g_gr_freev: i64 = 0     // the free slots, 8 bytes each
let g_gr_slot_room: i64 = 0 // how many slots fit into the two tables
let g_gr_memo_f: i64 = 0    // lib/graph_store.al: the function that calls
                            //   F of a node that says memo, or gives what
                            //   the call gave before (graph_memo_call)
let g_gr_end_f: i64 = 0     // lib/graph_store.al: the function that swaps
                            //   the names of the sinks of the store when
                            //   the graph has ended well (graph_store_end)
let g_gr_names: i64 = 0     // how many names wait for that
let g_gr_word: i64 = 0      // a part with such names: the channel that
                            //   gets the word W of the daemon
let g_gr_dones: i64 = 0     // on a host of a group, the frames V of copies
let g_gr_dones_end: i64 = 0 //   that spawn started and that have ended, to
                            //   be sent: a list of 16 bytes each, the
                            //   frame and the next, and its last one

// --- for the program -------------------------------------------------------

// Stop the whole graph: the text goes to the error output, and the part
// ends with status 1.
fn graph_fail(text: string) (r: i64) {
    let b: *Buf = __malloc(24)
    let e: i64 = buf_init(b, 256)
    mut e = buf_str(b, "graph ")
    if g_gr_name != 0 { mut e = buf_str(b, g_gr_name) }
    mut e = buf_str(b, ": ")
    mut e = buf_str(b, text)
    mut e = buf_byte(b, '\n')
    // in a node of a graph whose failures may not stop it, the copy that
    // runs ends here (graph_failed)
    let g: i64 = graph_guard()
    if g != 0 {
        // the text without "graph NAME: ", which graph_failed puts in
        // front when it stops the graph (status 1)
        let t: i64 = __os_alloc(4096)
        let n: i64 = __str_len(text) + 1
        if n > 4096 { mut n = 4096 }
        mut e = msg_move(t, text + 0, n - 1)
        __byte_store(t, n - 1, '\n')
        mut e = buf_free(b)
        __mem_store(g + 176, t)
        __mem_store(g + 184, n)
        __mem_store(g + 192, 1)
        __catch_jump(g, 1)
    }
    mut e = __os_write(2, buf_ptr(b), buf_len(b))
    mut r = __os_exit(1)
}

// --- failures ----------------------------------------------------------------
//
// A node may say what a failure in it does (SYNTAX.md, "When a node
// fails"): a checked failure (an index, a division, make, a contract) or
// graph_fail.  Then the scheduler runs every coroutine under a guard
// (+2296 of the scheduler; rt_sched_guard in dfvm_rt.al): a failure ends
// that coroutine, with its text, instead of the program, and graph_ended
// sees it (graph_failed).  A part of the library and a function as a node
// call F for each value under a guard of their own (graph_try), so that a
// failure loses that value only.  A failure in a node that says nothing,
// or fail: stop, stops the graph as before.

let g_gr_guards: i64 = 0    // 1 when a node of the graph has a fail: option
let g_gr_texts: i64 = 0     // the texts of failures for edges (fail: EDGE)
let g_gr_texts_end: i64 = 0 //   that wait to be sent, 24 bytes each: the
                            //   edge, the string and the next; taken
                            //   under the lock g_gr_tlock
let g_gr_tlock: i64 = 0     // a word of the heap

// The texts of failures that wait, as a list for the caller, which sends
// them; 0 when there are none.
fn graph_texts() (r: i64) {
    mut r = 0
    if g_gr_texts != 0 {
        while __atomic_swap(g_gr_tlock, 1) != 0 { }
        mut r = g_gr_texts
        mut g_gr_texts = 0
        mut g_gr_texts_end = 0
        __atomic_store(g_gr_tlock, 0)
    }
}

// The guard that the running coroutine runs under, or 0 (rt_bounds_guard
// of dfvm_rt.al).
fn graph_guard() (r: i64) {
    let c: i64 = __coro_self()
    mut r = 0
    if c != 0 && g_gr_guards == 1 {
        let w: i64 = __mem_load(c + 56) - __mem_load(c + 48)
        if w >= 4096 && w < 12288 { mut r = __mem_load(__mem_load(c + 56) + 48) }
    }
}

// The node i says what a failure in it does: how (2 skip, 3 restart(K,
// MS), 4 to the edge e), K, MS.
fn graph_policy(i: i64, how: i64, k: i64, ms: i64, e: i64) (r: i64) {
    let n = graph_n(i)
    mut n.fail = how
    mut n.flimit = k
    mut n.fms = ms
    mut n.fedge = e
    if how > 1 { mut g_gr_guards = 1 }
    if how == 4 && g_gr_tlock == 0 {
        mut g_gr_tlock = __malloc(8)
        __mem_store(g_gr_tlock, 0)
    }
    mut r = 0
}

// F(v), or F(v, w) with two 1, under a guard of its own for the part p: a
// failure in it is the failure of this value, which graph_failed counts;
// then 0, with p.failed 1.
fn graph_try(p: *GraphPart, f: i64, v: i64, w: i64, two: i64) (r: i64) {
    let c: i64 = __coro_self()
    let rec: i64 = __mem_load(c + 56)
    let g: i64 = __alloca(208)
    mut r = 0
    mut p.failed = 0
    __mem_store(g + 200, __mem_load(rec + 48))
    if __catch_set(g) == 0 {
        __mem_store(rec + 48, g)
        if two == 1 { mut r = __call_fn(f, v, w) } else { mut r = __call_fn(f, v) }
        __mem_store(rec + 48, __mem_load(g + 200))
    } else {
        __mem_store(rec + 48, __mem_load(g + 200))
        mut p.failed = 1
        let n = graph_n(p.node)
        let s: i64 = graph_failed(n, __mem_load(g + 176), __mem_load(g + 184), __mem_load(g + 192), 0)
        mut r = 0
    }
}

// A failure of a copy of node n, with its text (t, len bytes, which
// __os_release(t, 4096) gives back) and the status it would stop with:
// counted, and what the node says is done.  1 when the copy is to start
// again (copy is 1: a coroutine ended; 0: one value of a part failed).
fn graph_failed(n: *GraphNode, t: i64, len: i64, status: i64, copy: i64) (r: i64) {
    let now: i64 = __clock_ns()
    let stop: i64 = 0
    let e: i64 = 0
    mut r = 0
    mut n.fails = n.fails + 1
    if n.fail <= GRAPH_FAIL_STOP { mut stop = 1 }
    if n.fail == GRAPH_FAIL_RESTART {
        // at most K in MS ms
        if n.fsince == 0 || now - n.fsince > n.fms * 1000000 {
            mut n.fsince = now
            mut n.fails = 1
        }
        if n.fails > n.flimit { mut stop = 2 }
    }
    if stop >= 1 {
        mut e = graph_fail_text(t, len, status)
        if stop == 2 {
            let b: *Buf = __malloc(24)
            mut e = buf_init(b, 256)
            mut e = buf_str(b, "graph ")
            mut e = buf_str(b, g_gr_name)
            mut e = buf_str(b, ": ")
            mut e = buf_str(b, n.name)
            mut e = buf_str(b, " failed more than ")
            mut e = buf_num(b, n.flimit)
            mut e = buf_str(b, " times in ")
            mut e = buf_num(b, n.fms)
            mut e = buf_str(b, " ms\n")
            mut e = __os_write(2, buf_ptr(b), buf_len(b))
        }
        mut e = __os_exit(status)
    }
    if n.fail == GRAPH_FAIL_EDGE {
        // the text, without its line end, as a string for the edge
        let k: i64 = len
        if k > 0 && __byte_load(t, k - 1) == '\n' { mut k = k - 1 }
        let name: string = n.short
        if i64(name) == 0 { mut name = n.name }
        let m: i64 = __str_len(name)
        let s: i64 = __malloc(m + 2 + k + 1)
        mut e = msg_move(s, name + 0, m)
        __byte_store(s, m, ':')
        __byte_store(s, m + 1, ' ')
        mut e = msg_move(s + m + 2, t, k)
        __byte_store(s, m + 2 + k, 0)
        // the coroutine of the part, or graph_ends, sends it when it may
        // wait (graph_texts)
        let q: i64 = __malloc(24)
        __mem_store(q, n.fedge)
        __mem_store(q + 8, s)
        __mem_store(q + 16, 0)
        while __atomic_swap(g_gr_tlock, 1) != 0 { }
        if g_gr_texts == 0 {
            mut g_gr_texts = q
        } else {
            __mem_store(g_gr_texts_end + 16, q)
        }
        mut g_gr_texts_end = q
        __atomic_store(g_gr_tlock, 0)
    }
    mut e = __os_release(t, 4096)
    if copy == 1 { mut r = 1 }
}

// A copy of node n has ended: one writer less of its edge of fail: EDGE.
fn graph_fail_edge_end(n: *GraphNode) (r: i64) {
    let e = graph_e(n.fedge)
    mut e.writers = e.writers - 1
    mut r = 0
    if e.writers == 0 { mut r = graph_no_writer(e, 0) }
}

// The text of a failure (graph_failed) to the error output: that of
// graph_fail (status 1) behind "graph NAME: ", as graph_fail writes it.
fn graph_fail_text(t: i64, len: i64, status: i64) (r: i64) {
    mut r = 0
    if status == 1 {
        let b: *Buf = __malloc(24)
        mut r = buf_init(b, 256)
        mut r = buf_str(b, "graph ")
        if g_gr_name != 0 { mut r = buf_str(b, g_gr_name) }
        mut r = buf_str(b, ": ")
        mut r = __os_write(2, buf_ptr(b), buf_len(b))
        mut r = buf_free(b)
    }
    mut r = __os_write(2, t, len)
}

// The copy k of a node of the graph, whose coroutine has failed and is to
// start again: a new coroutine in its place.
fn graph_restart(k: *GraphCopy) (r: i64) {
    let n = graph_n(k.node)
    mut g_gr_copy = 0
    mut g_gr_made = 0
    let c: i64 = __call_fn(n.made)
    if c == 0 { mut r = graph_fail("a node cannot start again: not enough memory") }
    mut k.co = c
    mut k.part = g_gr_made
    mut g_gr_made = 0
    mut g_gr_left = g_gr_left + 1
    __sched_spawn(g_gr_q, c)
    mut r = 0
}

// Argument i of the graph, counted from 0, or 0 when there is none.
fn graph_arg(i: i64) (r: i64) {
    mut r = 0
    if i >= 0 && i + 1 < g_gr_argc { mut r = __mem_load(g_gr_argv + (i + 1) * 8) }
}

// Argument i as a whole number, or d when there is none.
fn graph_num(i: i64, d: i64) (r: i64) {
    let p: i64 = graph_arg(i)
    mut r = d
    if p != 0 {
        let k: i64 = 0
        let c: i64 = __byte_load(p, 0)
        mut r = 0
        if c == '-' { mut k = 1 }
        mut c = __byte_load(p, k)
        if c == 0 { let e: i64 = graph_fail("an argument is no number") }
        while c != 0 {
            if c < '0' || c > '9' { let e: i64 = graph_fail("an argument is no number") }
            mut r = r * 10 + c - '0'
            mut k = k + 1
            mut c = __byte_load(p, k)
        }
        if __byte_load(p, 0) == '-' { mut r = 0 - r }
    }
}

// In the arguments of a node: the number of the copy that starts, from 0
// on each host.  In a let of a graph that stands in another one: the
// number of the copy of that graph.
let g_gr_copy: i64 = 0
fn graph_copy() (r: i64) {
    mut r = g_gr_copy
}

// Use n threads in this part.  Without it there are as many as there are
// nodes, but not more than processors.  In the block graph: let w: i64 =
// graph_threads(1).
fn graph_threads(n: i64) (r: i64) {
    mut g_gr_workers = n
    mut r = n
}

// The nodes may wait for values that come from outside of them: from
// functions that a page calls later (see graph_go), or from threads that
// a node has started.  Without it a graph in which every node waits is an
// error (graph_stuck).  In the block graph: let k: i64 = graph_keep().
fn graph_keep() (r: i64) {
    mut g_gr_keep = 1
    mut r = 1
}

// On a page: let the nodes run until every one waits or has finished.  A
// function that the page calls uses it after it has sent a value.  Gives
// how many coroutines have not finished.
fn graph_go() (r: i64) {
    mut r = 0
    if __target_os() == TARGET_WEB && g_gr_q != 0 {
        mut r = __mem_load(g_gr_q)
        if g_gr_busy == 0 && (g_gr_part == 0 || g_gr_run == 1) {
            mut g_gr_busy = 1
            mut r = __sched_run(g_gr_q)
            mut g_gr_busy = 0
        }
    }
}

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
    mut r = graph_firsts_in()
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
        mut r = buf_room(b, 16)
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
    if co == 0 { mut r = graph_fail("a node cannot start: not enough memory, or too many arguments") }
    if graph_worked(i) == 1 {
        mut g_gr_work.co = co
        mut co = __coro_create(graph_worker, g_gr_work)
        if co == 0 { mut r = graph_fail("not enough memory") }
    }
    if n.order == GRAPH_ORDERED {
        mut g_gr_work.co = co
        mut co = __coro_create(graph_oworker, g_gr_work, n)
        if co == 0 { mut r = graph_fail("not enough memory") }
    }
    if g_gr_st != 0 {
        let st: *GraphState = g_gr_st
        mut st.co = co
        mut co = __coro_create(graph_sworker, st)
        if co == 0 { mut r = graph_fail("not enough memory") }
        mut g_gr_st = 0
    }
    mut g_gr_order = 0
    mut n.started = n.started + 1
    if i < 4294967296 {
        let k = &g_gr_co[g_gr_cos]
        mut *k = GraphCopy { co: co, node: i, part: g_gr_made }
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
        if g_gr_part == 0 && g_gr_keep == 0 { __mem_store(g_gr_q + 88, 1) }
        mut r = graph_live_start()
        mut i = __sched_run(g_gr_q)
        mut r = graph_live_stop()
        if g_gr_record != 0 { mut r = graph_rec_flush(1) }
        mut r = 0
        if i > 0 && __mem_load(g_gr_q + 96) == 1 { mut r = graph_stuck() }
        // the graph has ended well: the names of its sinks of the store
        // (a part swaps them when its daemon says so, graph_ends)
        if g_gr_names > 0 && g_gr_end_f != 0 && g_gr_part == 0 { mut r = __call_fn(g_gr_end_f) }
    }
}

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

// The copy c of a node in the sums a.
fn graph_live_count(a: *GraphLive, c: *GraphCopy) (r: i64) {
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
        // may run (the words of a channel: ASSEMBLY.md).  The thread
        // that looks every 2 ms (graph_sample) holds no lock, and the
        // word +40 may be a value already: it looks into the channel
        // only when it is one of an edge of the graph.
        let ch: i64 = __mem_load(co + 40)
        let look: i64 = 1
        if g_gr_sampling == 1 {
            if graph_main_chan(ch) == 0 { mut look = 0 }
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
    if n.memo != 0 {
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
            mut r = graph_live_count(a, c)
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
            if n.memo != 0 {
                // the calls that the memo table had, and those that ran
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
            if c.node == i { mut r = graph_live_count(a, c) }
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
                    mut r = graph_live_count(&sums[c.node & 4294967295], c)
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
                    mut s = __chan_recv_b(n.room)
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

// --- the state of a node ------------------------------------------------------
//
// NAME[N, state] (SYNTAX.md, "The state of a node"): the last parameter of
// the coroutine, *S, is a struct of this library, one for each copy, all
// 0 at the start (graph_state).  Each copy runs under graph_sworker, which
// hands it one value at a time through a channel of its own.  When the
// copy asks for the next value it is done with the last one, and the
// worker copies the bytes of its state aside.  A failure in the copy comes
// back to its worker (graph_sresume); when the node says that the copy
// starts again (fail: skip, restart(K, MS) or EDGE), the new coroutine
// gets the state as it was before the value that failed, and that value
// is lost.  What the copy sent for it stays sent.

struct GraphState {
    co: i64,            // the coroutine of the copy
    rd: i64,            // the channel that it reads, one value at a time
    src: i64,           // where the values come from: the edge, or the
                        // channel of the copy (by F)
    live: i64,          // the state that the copy changes
    saved: i64,         // its bytes when the copy last asked for a value
    size: i64,          // how many bytes
    node: *GraphNode,
    copy: i64,          // the number of the copy (graph_copy)
    ft: i64,            // a failure: its text, its length, and the status
    flen: i64,          //   that the program would end with
    fstatus: i64
}

// Node i keeps a state of size bytes in each copy (the compiler writes
// this for NAME[N, state]).
fn graph_state_node(i: i64, size: i64) (r: i64) {
    let n = graph_n(i)
    mut n.stsize = size
    if size < 8 { mut n.stsize = 8 }
    mut r = 0
}

// The state of the copy that starts: the last argument of its coroutine.
fn graph_state() (r: i64) {
    mut r = 0
    if g_gr_st == 0 { mut r = graph_fail("graph_state() is the argument that the library gives the last parameter of a node with state") }
    let st: *GraphState = g_gr_st
    mut r = st.live
}

// Before copy n.started of the node n starts: the record of its worker,
// which graph_reads, graph_state and graph_start take.
fn graph_state_start(n: *GraphNode) (r: i64) {
    if g_gr_mk != 0 { mut r = graph_fail(__str_cat(n.name, ": a node with state does not run in a graph that spawn starts")) }
    let st: *GraphState = __malloc(__size_of(GraphState))
    if st == 0 { mut r = graph_fail("not enough memory") }
    mut *st = GraphState { node: n, size: n.stsize, copy: n.started }
    mut st.rd = __chan_create(1)
    mut st.live = __malloc(st.size)
    mut st.saved = __malloc(st.size)
    if st.rd == 0 || st.live == 0 || st.saved == 0 { mut r = graph_fail("not enough memory") }
    for k in 0..st.size / 8 {
        __mem_store(st.live + k * 8, 0)
        __mem_store(st.saved + k * 8, 0)
    }
    if n.order == GRAPH_BY_KEY {
        mut st.src = __mem_load(n.own + n.started * 8)
    } else {
        mut st.src = graph_e(graph_p(n.reads).edge).rd
    }
    mut g_gr_st = i64(st)
    mut r = 0
}

// Run the copy of st until it waits or ends, under a guard of its own, on
// the worker of me (its worker coroutine).  1 when it failed: then the
// text, its length and the status are in st.
fn graph_sresume(st: *GraphState, me: i64) (r: i64) {
    let c: i64 = st.co
    let rec: i64 = __mem_load(me + 56)
    let g: i64 = __alloca(208)
    mut r = 0
    // the copy runs on the worker of me: rt_bounds_guard and graph_guard
    // find the guard there
    __mem_store(c + 48, __mem_load(me + 48))
    __mem_store(c + 56, rec)
    __mem_store(g + 200, __mem_load(rec + 48))
    if __catch_set(g) == 0 {
        __mem_store(rec + 48, g)
        let e: i64 = __coro_resume(c)
        __mem_store(rec + 48, __mem_load(g + 200))
    } else {
        __mem_store(rec + 48, __mem_load(g + 200))
        mut st.ft = __mem_load(g + 176)
        mut st.flen = __mem_load(g + 184)
        mut st.fstatus = __mem_load(g + 192)
        mut r = 1
    }
}

coro graph_sworker(st: *GraphState) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let n: *GraphNode = st.node
    let one: i64 = __malloc(8)
    let e: i64 = 0
    let c: i64 = 0
    let go: i64 = 1
    let open: i64 = 1
    let got: i64 = 0
    while go == 1 {
        mut c = st.co
        if graph_sresume(st, me) == 1 {
            // graph_failed ends the program unless the copy starts again
            mut e = graph_failed(n, st.ft, st.flen, st.fstatus, 1)
            // the text of the failure for an edge (fail: EDGE) goes before
            // the copy may end, which ends that edge
            if g_gr_texts != 0 {
                let q: i64 = graph_texts()
                while q != 0 {
                    let fe = graph_e(__mem_load(q))
                    if __chan_send_b(fe.wr, __mem_load(q + 8)) != 1 { mut e = __release(__mem_load(q + 8), __str_len(__mem_load(q + 8)) + 1) }
                    let next: i64 = __mem_load(q + 16)
                    mut e = __release(q, 24)
                    mut q = next
                }
            }
            // with the state from before the value that failed
            mut e = msg_move(st.live, st.saved, st.size)
            while __chan_recv_b(g_gr_lockc) != 1 { }
            mut g_gr_st = i64(st)
            mut g_gr_copy = st.copy
            mut g_gr_made = 0
            mut c = __call_fn(n.made)
            mut g_gr_st = 0
            mut g_gr_made = 0
            mut e = __chan_send(g_gr_lockc, 1)
            if c == 0 { mut e = graph_fail("a node cannot start again: not enough memory") }
            mut st.co = c
        } else if __coro_done(c) == 1 {
            mut go = 0
        } else {
            let why: i64 = __mem_load(c + 32)
            let ch: i64 = __mem_load(c + 40)
            if why == 2 && ch == st.rd && __chan_len(st.rd) == 0 {
                // it asks for the next value: it is done with the last one
                mut e = msg_move(st.saved, st.live, st.size)
                mut got = 0
                while got == 0 && open == 1 {
                    if __chan_wait_recv(st.src) == 1 {
                        if __chan_recv_n(st.src, one, 1) == 1 { mut got = 1 }
                    } else {
                        mut open = 0
                    }
                }
                if got == 1 {
                    mut e = __chan_send(st.rd, __mem_load(one))
                } else {
                    mut e = __chan_close(st.rd)
                }
            } else {
                // it waits for something else, or lets others run
                __mem_store(me + 32, why)
                __mem_store(me + 40, ch)
                yield 0
                __mem_store(me + 32, 0)
                __mem_store(me + 40, 0)
            }
        }
    }
    mut e = __release(one, 8)
}

// by F: every value of the channel from to the channel of the copy of its
// key; box says what a value is (graph_box_of).
coro graph_router(n: *GraphNode, from: i64, box: i64) (r: stream<i32>) {
    let buf: i64 = __malloc(512)
    let k: i64 = n.here
    let s: i64 = 0
    while __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, buf, 64)
        for i in 0..m {
            let v: i64 = __mem_load(buf + i * 8)
            let h: i64 = __call_fn(n.key, v) * 7046029254386353131
            let j: i64 = ((h >> 32) & 2147483647) % k
            if __chan_send_b(__mem_load(n.own + j * 8), v) != 1 { mut s = graph_drop_word(box, v) }
        }
    }
    for j in 0..k { mut s = __chan_close(__mem_load(n.own + j * 8)) }
    mut s = __release(buf, 512)
}

// --- nodes that are functions ----------------------------------------------

// NODE |> f: call f for every value.  (A function that gives a value is
// the part map: NODE |> f |> NODE is NODE |> map(f) |> NODE.)
coro graph_each(from: chan<i64>, f: i64) {
    let x: i64 = 0
    for v in from { mut x = __call_fn(f, v) }
}

// --- the parts of the library ----------------------------------------------
//
// Nodes that every graph may use (SYNTAX.md, "Parts of a graph"):
//
//   source(URI)        the values of a file, a connection or the input
//   sink(URI)          prints the values, or writes them
//   map(F)             F(v) for each value v
//   filter(F)          the values for which F(v) is not 0
//   reduce(F, FIRST)   one value at the end: F(v, r) for each value
//   broadcast          every value to every edge it writes
//   merge              the values of all edges it reads, as they come
//   concat             all values of the first edge it reads, then of the
//                      second, and so on
//   split(F)           to its first edge when F(v) is not 0, else to its
//                      second
//   route(F)           to its edge number F(v); -1 drops the value
//
// The compiler writes graph_part(KIND, NODE, F, X) into the closure of such
// a node, which gives the coroutine of a copy.  A value is one word here,
// whatever its type: a number, the bits of a float, a message, an address,
// and for a struct or a slice the address of its copy on the heap, as the
// channel has it.  For those the compiler wraps F, so that F gets the
// struct and the part the word.  The parts take what an edge has with one
// call, up to 64 values, and hand it on with one call.

struct GraphPart {
    kind: i64,          // 1 source, 2 sink, 3 map, 4 filter, 5 reduce,
                        // 6 broadcast, 7 merge, 8 concat, 9 split, 10 route,
                        // 13 delay, 14 scan, 15 zip, 16 combine_latest,
                        // 17 join, 18 ticks, 19 window, 20 window_ms,
                        // 21 timeout, 22 debounce, 23 a function that
                        // gives a Result to two edges, 24 a run of map and
                        // filter
    node: i64,
    f: i64,             // the function or the closure
    x: i64,             // FIRST of reduce and scan (what scan has so far),
                        // the URI of a source or a sink
    nin: i64,
    nout: i64,
    ins: i64,           // the channels it reads, 8 bytes each
    outs: i64,          // those it writes
    dead: i64,          // for each of them 1 when nobody reads it any more
    count: i64,         // and how many values of this batch are for it
    open: i64,          // how many of them are read
    in_msg: i64,        // 1 when it reads messages
    out_msg: i64,       // 1 when it writes them
    in_box: i64,        // the bytes of a struct or a slice that it reads
    out_box: i64,       // and writes; 0: one word
    type: string,       // the type of the values of its first edge
    buf: i64,           // 64 values that came, and behind them 64 for
                        // every edge it writes
    done: i64,          // merge: every helper says here that it has ended
    helpers: i64,       // merge: its helpers, coroutines, 8 bytes each
    name: string,       // the name of its node, for what it says
    y: i64,             // more arguments: KB and N of join, the bytes of
    z: i64,             //   an element of the slice of a window and 1 when
                        //   it is an f32, V of timeout
    in2: i64,           // what a value of the second edge it reads is
                        //   (graph_box_of), and of the second it writes
    out2: i64,
    win: i64,           // window: the values of the window that it fills,
    wn: i64,            //   how many they are, and how many fit
    wcap: i64,
    failed: i64,        // 1 when the last call of F failed (graph_try)
    guard: i64,         // 1 when F runs under a guard (graph_try)
    mid: i64,           // the batches of its helpers (graph_batcher)
    bell: i64,          // a part of time: the socket it waits on for a
    ring: i64,          //   batch or the time, and the one its helper
                        //   rings; 0 for none
    memo: i64           // the record of its node when that says memo
                        //   (lib/graph_store.al), or 0
}

// The channels of the ports that begin with first, from the address at
// on; way is 0 for the edges it reads.
fn graph_part_ends(first: i64, at: i64, way: i64) (r: i64) {
    let p: i64 = first
    mut r = 0
    while p != 0 {
        let port = graph_p(p)
        if way == 0 {
            __mem_store(at + r * 8, graph_reads(port.edge))
        } else {
            __mem_store(at + r * 8, graph_writes(port.edge))
        }
        mut r = r + 1
        mut p = port.next
    }
}

// How many ports the list has that begins with first.
fn graph_ports(first: i64) (r: i64) {
    let p: i64 = first
    mut r = 0
    while p != 0 {
        let port = graph_p(p)
        mut r = r + 1
        mut p = port.next
    }
}

// The coroutine of a copy of node i, which is a part of the library.
fn graph_part(kind: i64, i: i64, f: i64, x: i64) (r: i64) {
    mut r = graph_part3(kind, i, f, x, 0, 0)
}

// The same with two more arguments: join(KA, KB, N, F) has KA in x, KB in
// y and N in z; window(N) and window_ms(MS) the bytes of an element of
// their slices in y, and 1 in z when that is an f32; timeout(MS, V) V in y.
fn graph_part3(kind: i64, i: i64, f: i64, x: i64, y: i64, z: i64) (r: i64) {
    let n = graph_n(i)
    let p: *GraphPart = graph_part_new(kind, i, f, x, y, z)
    let nin: i64 = p.nin
    let nout: i64 = p.nout
    let room: i64 = (nin + nout * 3 + 2) * 8 + (nout + 1) * 512
    mut r = 0
    if kind == GRAPH_PART_SOURCE {
        if graph_uri_kind(x) == GRAPH_URI_LISTEN {
            mut r = __coro_create(graph_accepts, p)
        } else {
            mut r = __coro_create(graph_source, p)
        }
    }
    if kind == GRAPH_PART_SINK { mut r = __coro_create(graph_sink, p) }
    if kind == GRAPH_PART_REDUCE { mut r = __coro_create(graph_reduce, p) }
    if kind == GRAPH_PART_ZIP { mut r = __coro_create(graph_zip, p) }
    if kind == GRAPH_PART_COMBINE || kind == GRAPH_PART_JOIN {
        mut r = graph_paired(p, 0)
        mut r = __coro_create(graph_pairs, p)
    }
    if kind == GRAPH_PART_TICKS || (kind >= GRAPH_PART_WINDOW_MS && kind <= GRAPH_PART_DEBOUNCE) {
        mut r = graph_paired(p, 1)
        mut r = __coro_create(graph_timed, p)
    }
    if kind == GRAPH_PART_MERGE && nin > 1 {
        // a helper for every edge it reads, which all write its edge
        mut p.done = __chan_create(nin)
        mut p.helpers = graph_mem(nin * 8)
        for k in 0..nin {
            let h: *GraphPart = graph_mem(__size_of(GraphPart))
            let hm: i64 = graph_mem(room)
            mut *h = *p
            mut h.nin = 1
            mut h.ins = p.ins + k * 8
            mut h.dead = hm
            mut h.count = hm + nout * 8
            mut h.buf = h.count + (nout + 1) * 8
            mut h.helpers = 0
            for j in 0..nout { __mem_store(h.dead + j * 8, 0) }
            let c: i64 = __coro_create(graph_flow, h)
            __mem_store(p.helpers + k * 8, c)
            if g_gr_mk != 0 {
                mut r = graph_link_add(c, g_gr_mk, -1)
            } else {
                mut g_gr_left = g_gr_left + 1
            }
            mut r = graph_help(c)
        }
        mut r = __coro_create(graph_merge, p)
    }
    if r == 0 { mut r = __coro_create(graph_flow, p) }
    mut g_gr_made = i64(p)
}

// The record of a copy of node i, a part of this kind: its channels, what
// its edges carry, and room for the values of a batch.  The coroutine that
// runs it is the caller's to make (graph_part3; lib/graph_store.al).
fn graph_part_new(kind: i64, i: i64, f: i64, x: i64, y: i64, z: i64) (p: *GraphPart) {
    let n = graph_n(i)
    let nin: i64 = graph_ports(n.reads)
    let nout: i64 = graph_ports(n.writes)
    let r: i64 = 0
    mut p = graph_mem(__size_of(GraphPart))
    // the channels, the two words of each edge it writes, and the values
    let room: i64 = (nin + nout * 3 + 2) * 8 + (nout + 1) * 512
    let m: i64 = graph_mem(room)
    mut *p = GraphPart { kind: kind, node: i, f: f, x: x, nin: nin, nout: nout, open: nout, type: "i64", name: n.name, y: y, z: z, memo: n.memo }
    if n.fail > GRAPH_FAIL_STOP && __target_os() != TARGET_WEB { mut p.guard = 1 }
    mut p.ins = m
    mut p.outs = m + (nin + 1) * 8
    mut p.dead = p.outs + nout * 8
    mut p.count = p.dead + nout * 8
    mut p.buf = p.count + (nout + 1) * 8
    for k in 0..nout { __mem_store(p.dead + k * 8, 0) }
    mut r = graph_part_ends(n.reads, p.ins, 0)
    mut r = graph_part_ends(n.writes, p.outs, 1)
    if n.writes != 0 {
        let port = graph_p(n.writes)
        let e = graph_e(port.edge)
        mut p.out_msg = e.is_msg
        mut p.out_box = e.box
        mut p.type = e.type
        if port.next != 0 {
            let port2 = graph_p(port.next)
            mut p.out2 = graph_box_of(graph_e(port2.edge))
        }
    }
    if n.reads != 0 {
        let port = graph_p(n.reads)
        let e = graph_e(port.edge)
        mut p.in_msg = e.is_msg
        mut p.in_box = e.box
        mut p.type = e.type
        if port.next != 0 {
            let port2 = graph_p(port.next)
            mut p.in2 = graph_box_of(graph_e(port2.edge))
        }
    }
}

// source(URI) and sink(URI): the coroutine of a copy of node i.
fn graph_io(kind: i64, i: i64, uri: string) (r: i64) {
    mut r = graph_part(kind, i, 0, i64(uri))
}

// The value v, which the part read, is dropped; and one that it would
// have written.
fn graph_drop(p: *GraphPart, v: i64) (r: i64) {
    mut r = 0
    if v != 0 {
        if p.in_msg == 1 { mut r = msg_free(v) }
        if p.in_box > 0 { mut r = __heap_free(v, p.in_box) }
    }
}
fn graph_drop_out(p: *GraphPart, v: i64) (r: i64) {
    mut r = 0
    // the values of a slice of a window go with it
    if v != 0 && (p.kind == GRAPH_PART_WINDOW || p.kind == GRAPH_PART_WINDOW_MS) { mut r = graph_win_release(p, v) }
    if v != 0 {
        if p.out_msg == 1 { mut r = msg_free(v) }
        if p.out_box > 0 { mut r = __heap_free(v, p.out_box) }
    }
}

// The value v is for the edge number j that the part writes.
fn graph_put(p: *GraphPart, j: i64, v: i64) (r: i64) {
    let k: i64 = __mem_load(p.count + j * 8)
    mut r = 0
    if __mem_load(p.dead + j * 8) == 1 {
        mut r = graph_drop_out(p, v)
    } else {
        __mem_store(p.buf + (j + 1) * 512 + k * 8, v)
        __mem_store(p.count + j * 8, k + 1)
    }
}

// The m values that came, at p.buf, go where the part sends them: behind
// p.buf, 64 for each edge, p.count of them.
fn graph_step(p: *GraphPart, m: i64) (r: i64) {
    let kind: i64 = p.kind
    let f: i64 = p.f
    let at: i64 = p.buf
    let to: i64 = p.buf + 512
    let nout: i64 = p.nout
    let k: i64 = 0
    for j in 0..nout { __mem_store(p.count + j * 8, 0) }
    if p.guard == 1 {
        // a failure in F loses its value only
        mut r = graph_step_guarded(p, m)
        mut kind = 0
    }
    if p.memo != 0 && kind != 0 {
        // a node that says memo: a call that was done before is not done
        // again (lib/graph_store.al)
        mut r = graph_step_memo(p, m)
        mut kind = 0
    }
    if kind == GRAPH_PART_MAP {
        for i in 0..m { __mem_store(to + i * 8, __call_fn(f, __mem_load(at + i * 8))) }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_FILTER {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if __call_fn(f, v) != 0 {
                __mem_store(to + k * 8, v)
                mut k = k + 1
            } else {
                mut r = graph_drop(p, v)
            }
        }
        __mem_store(p.count, k)
    }
    if kind == GRAPH_PART_BROADCAST {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            for j in 1..nout {
                if __mem_load(p.dead + j * 8) == 0 {
                    let c: i64 = v
                    if p.in_msg == 1 && v != 0 { mut c = i64(msg_of(msg_bytes(v))) }
                    if p.in_box > 0 && v != 0 { mut c = graph_box(v, p.in_box) }
                    mut r = graph_put(p, j, c)
                }
            }
            mut r = graph_put(p, 0, v)
        }
    }
    if kind == GRAPH_PART_MERGE || kind == GRAPH_PART_CONCAT || kind == GRAPH_PART_DELAY {
        for i in 0..m { __mem_store(to + i * 8, __mem_load(at + i * 8)) }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_SCAN {
        // scan: every step goes on, a copy of what it keeps
        for i in 0..m {
            mut p.x = __call_fn(f, __mem_load(at + i * 8), p.x)
            let v: i64 = p.x
            if p.out_box > 0 && v != 0 { mut v = graph_box(v, p.out_box) }
            if p.out_msg == 1 && v != 0 { mut v = i64(msg_of(msg_bytes(v))) }
            __mem_store(to + i * 8, v)
        }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_SPLIT {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if __call_fn(f, v) != 0 { mut r = graph_put(p, 0, v) } else { mut r = graph_put(p, 1, v) }
        }
    }
    if kind == GRAPH_PART_CHAIN {
        // a run of functions, map and filter (the compiler's gp_fuse): each
        // step over the whole batch, at its place
        let n: i64 = m
        for s in 0..p.x {
            let sk: i64 = __mem_load(f + s * 16)
            let sf: i64 = __mem_load(f + s * 16 + 8)
            if sk == 3 {
                for i in 0..n { __mem_store(at + i * 8, __call_fn(sf, __mem_load(at + i * 8))) }
            } else {
                let kept: i64 = 0
                for i in 0..n {
                    let v: i64 = __mem_load(at + i * 8)
                    if __call_fn(sf, v) != 0 {
                        __mem_store(at + kept * 8, v)
                        mut kept = kept + 1
                    }
                }
                mut n = kept
            }
        }
        for i in 0..n { __mem_store(to + i * 8, __mem_load(at + i * 8)) }
        __mem_store(p.count, n)
    }
    if kind == GRAPH_PART_RESULTS {
        // a function that gives a Result: Ok to the first edge, Err to the
        // second
        for i in 0..m { mut r = graph_which_put(p, __call_fn(f, __mem_load(at + i * 8))) }
    }
    if kind == GRAPH_PART_WINDOW {
        // window(N): a slice for every N values
        for i in 0..m {
            mut r = graph_win_put(p, __mem_load(at + i * 8))
            if p.wn >= p.x { mut r = graph_put(p, 0, graph_win_take(p)) }
        }
    }
    if kind == GRAPH_PART_ROUTE {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            let j: i64 = __call_fn(f, v)
            if j >= 0 && j < nout {
                mut r = graph_put(p, j, v)
            } else {
                if j != -1 {
                    let b: *Buf = __malloc(24)
                    mut r = buf_init(b, 128)
                    mut r = buf_str(b, p.name)
                    mut r = buf_str(b, ": there is no edge number ")
                    mut r = buf_num(b, j)
                    mut r = buf_str(b, " (the node writes ")
                    mut r = buf_num(b, nout)
                    mut r = buf_str(b, ")")
                    mut r = buf_byte(b, 0)
                    mut r = graph_fail(buf_ptr(b))
                }
                mut r = graph_drop(p, v)
            }
        }
    }
    mut r = 0
}

// graph_step for a part whose node says memo: a function of one value,
// map(F) or filter(F).  g_gr_memo_f(RECORD, PART, F, v) gives what F(v)
// gives, from the memo table when the call was done before.
fn graph_step_memo(p: *GraphPart, m: i64) (r: i64) {
    let kind: i64 = p.kind
    let f: i64 = p.f
    let at: i64 = p.buf
    let to: i64 = p.buf + 512
    let k: i64 = 0
    mut r = 0
    if kind == GRAPH_PART_MAP {
        for i in 0..m { __mem_store(to + i * 8, __call_fn(g_gr_memo_f, p.memo, i64(p), f, __mem_load(at + i * 8))) }
        __mem_store(p.count, m)
    }
    if kind == GRAPH_PART_FILTER {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if __call_fn(g_gr_memo_f, p.memo, i64(p), f, v) != 0 {
                __mem_store(to + k * 8, v)
                mut k = k + 1
            } else {
                mut r = graph_drop(p, v)
            }
        }
        __mem_store(p.count, k)
    }
    if kind == GRAPH_PART_RESULTS {
        for i in 0..m { mut r = graph_which_put(p, __call_fn(g_gr_memo_f, p.memo, i64(p), f, __mem_load(at + i * 8))) }
    }
    mut r = 0
}

// A run of k functions, map and filter as one node (PART_CHAIN of the
// compiler): for each step its kind, 3 map or 4 filter, and its function.
fn graph_chain(k: i64) (r: i64) {
    mut r = graph_mem(k * 16 + 16)
}
fn graph_chain_put(c: i64, j: i64, kind: i64, f: i64) (r: i64) {
    __mem_store(c + j * 16, kind)
    __mem_store(c + j * 16 + 8, f)
    mut r = 0
}

// The box of 16 bytes that the F of PART_RESULTS gives for a value: which
// edge, 0 Ok or 1 Err, and the payload as that edge carries it.
fn graph_which(k: i64, w: i64) (r: i64) {
    mut r = __heap_alloc(16)
    if r == 0 { let f: i64 = graph_fail("not enough memory") }
    __mem_store(r, k)
    __mem_store(r + 8, w)
}

// The box b of graph_which goes to its edge, or is dropped when nobody
// reads that edge.
fn graph_which_put(p: *GraphPart, b: i64) (r: i64) {
    let k: i64 = __mem_load(b)
    let w: i64 = __mem_load(b + 8)
    mut r = __heap_free(b, 16)
    if __mem_load(p.dead + k * 8) == 1 {
        if k == 0 {
            mut r = graph_drop_out(p, w)
        } else {
            mut r = graph_drop_word(p.out2, w)
        }
    } else {
        mut r = graph_put(p, k, w)
    }
}

// graph_step for a part whose node says what a failure does (p.guard):
// map, filter, split, route and scan call F under a guard, and a value
// whose call failed is dropped; the others take the values as they do.
fn graph_step_guarded(p: *GraphPart, m: i64) (r: i64) {
    let kind: i64 = p.kind
    let f: i64 = p.f
    let at: i64 = p.buf
    let to: i64 = p.buf + 512
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    if kind == GRAPH_PART_MAP || kind == GRAPH_PART_FILTER || kind == GRAPH_PART_SPLIT || kind == GRAPH_PART_ROUTE || kind == GRAPH_PART_SCAN || kind == GRAPH_PART_RESULTS {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            if kind == GRAPH_PART_RESULTS {
                mut w = graph_try(p, f, v, 0, 0)
                if p.failed == 0 { mut r = graph_which_put(p, w) }
            } else if kind == GRAPH_PART_SCAN {
                mut w = graph_try(p, f, v, p.x, 1)
                if p.failed == 0 {
                    mut p.x = w
                    if p.out_box > 0 && w != 0 { mut w = graph_box(w, p.out_box) }
                    if p.out_msg == 1 && w != 0 { mut w = i64(msg_of(msg_bytes(w))) }
                    __mem_store(to + k * 8, w)
                    mut k = k + 1
                }
            } else {
                mut w = graph_try(p, f, v, 0, 0)
                if kind == GRAPH_PART_MAP {
                    if p.failed == 0 {
                        __mem_store(to + k * 8, w)
                        mut k = k + 1
                    }
                } else if p.failed == 1 {
                    mut r = graph_drop(p, v)
                } else if kind == GRAPH_PART_FILTER {
                    if w != 0 {
                        __mem_store(to + k * 8, v)
                        mut k = k + 1
                    } else {
                        mut r = graph_drop(p, v)
                    }
                } else if kind == GRAPH_PART_SPLIT {
                    if w != 0 { mut r = graph_put(p, 0, v) } else { mut r = graph_put(p, 1, v) }
                } else if w >= 0 && w < p.nout {
                    mut r = graph_put(p, w, v)
                } else {
                    mut r = graph_drop(p, v)
                }
            }
        }
        if kind == GRAPH_PART_MAP || kind == GRAPH_PART_FILTER || kind == GRAPH_PART_SCAN { __mem_store(p.count, k) }
    } else {
        mut p.guard = 0
        mut r = graph_step(p, m)
        mut p.guard = 1
    }
}

// The values from at on, k of them, were not sent: nobody reads the edge
// j any more.
fn graph_unsent(p: *GraphPart, j: i64, at: i64, k: i64) (r: i64) {
    __mem_store(p.dead + j * 8, 1)
    mut p.open = p.open - 1
    if p.out_msg == 1 || p.out_box > 0 {
        for i in 0..k { mut r = graph_drop_out(p, __mem_load(at + i * 8)) }
    }
    mut r = 0
}

// map, filter, broadcast, concat, split, route, and merge with one edge to
// read (or one of its helpers): what comes from each edge it reads, one
// after the other, goes through graph_step to the edges it writes.  It
// ends when nobody reads them any more.
coro graph_flow(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let nout: i64 = p.nout
    for k in 0..p.nin {
        let from: i64 = __mem_load(p.ins + k * 8)
        while p.open > 0 && __chan_wait_recv(from) == 1 {
            let m: i64 = __chan_recv_n(from, p.buf, 64)
            if m > 0 {
                let s: i64 = graph_step(p, m)
                // the texts of failures for an edge (fail: EDGE)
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
                for j in 0..nout {
                    let to: i64 = __mem_load(p.outs + j * 8)
                    let n: i64 = __mem_load(p.count + j * 8)
                    let at: i64 = p.buf + (j + 1) * 512
                    let sent: i64 = 0
                    while sent < n {
                        let w: i64 = __chan_send_n(to, at + sent * 8, n - sent)
                        if w > 0 {
                            mut sent = sent + w
                        } else if w < 0 {
                            mut s = graph_unsent(p, j, at + sent * 8, n - sent)
                            mut sent = n
                        } else {
                            // wait for room in the edge
                            __mem_store(me + 40, to)
                            __mem_store(me + 32, 1)
                            yield 0
                            __mem_store(me + 32, 0)
                        }
                    }
                }
            }
        }
    }
    if p.done != 0 { let s: i64 = __chan_send(p.done, 1) }
    // what scan kept
    if p.kind == GRAPH_PART_SCAN { let d: i64 = graph_drop_out(p, p.x) }
    // the last window of window(N), which is shorter
    if p.kind == GRAPH_PART_WINDOW {
        if p.wn > 0 && p.open > 0 {
            let w: i64 = graph_win_take(p)
            if __chan_send_b(__mem_load(p.outs), w) != 1 { let d: i64 = graph_drop_out(p, w) }
        }
        let e: i64 = graph_win_free(p)
    }
}

// merge with several edges to read: its helpers do the work.
coro graph_merge(p: *GraphPart) {
    for k in 0..p.nin { let s: i64 = __chan_recv_b(p.done) }
}

// reduce(F, FIRST): F(v, r) for each value v, where r is what the call
// before gave and FIRST at the start; the last r goes on at the end.
coro graph_reduce(p: *GraphPart) {
    let from: i64 = __mem_load(p.ins)
    let f: i64 = p.f
    let acc: i64 = p.x
    while __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, p.buf, 64)
        for i in 0..m { mut acc = __call_fn(f, __mem_load(p.buf + i * 8), acc) }
    }
    if __chan_send_b(__mem_load(p.outs), acc) != 1 { let s: i64 = graph_drop_out(p, acc) }
}

// --- joins, windows and time ----------------------------------------------
//
// zip(F) takes one value of each of its two edges and sends F(a, b), and
// ends with the shorter edge.  combine_latest(F) sends F(a, b) of the
// newest value of each edge whenever one of them gives one, once both have.
// join(KA, KB, N, F) keeps the last N values of each edge and sends F(a, b)
// for every a and b whose keys KA(a) and KB(b) are the same, when the later
// of the two comes.  window(N) gives the values in slices of N, the last
// one shorter.  ticks(MS) gives 0, 1, 2, ... every MS ms, window_ms(MS) a
// slice of the values of every MS ms, timeout(MS, V) the values and V when
// MS ms pass without one, debounce(MS) a value when MS ms pass without a
// newer one: the last of every burst.
//
// combine_latest, join and the parts of time with an edge to read have a
// helper for each edge they read, graph_batcher, which hands what comes
// there on through a channel of their own, p.mid, in batches: 528 bytes
// of the heap with the number of the edge, how many values (-1: the edge
// has ended) and up to 64 values.  A part of time waits for a batch or for
// its time on one end of a socket pair, p.bell, and the helper writes a
// byte to the other end, p.ring, behind every batch.  A slice that window
// or window_ms sends is the reader's: free(xs) gives it back.

const GRAPH_BATCH = 528

// The value v of the edge with the number k that the part p reads is
// dropped.
fn graph_drop_in(p: *GraphPart, k: i64, v: i64) (r: i64) {
    mut r = 0
    if k == 0 {
        mut r = graph_drop(p, v)
    } else {
        mut r = graph_drop_word(p.in2, v)
    }
}

// window: the value v goes behind those of the window so far.  A struct is
// copied into the slice, a number takes the bytes of an element.
fn graph_win_put(p: *GraphPart, v: i64) (r: i64) {
    let size: i64 = p.y
    if p.wn >= p.wcap {
        let room: i64 = p.wcap * 2
        if room < 64 { mut room = 64 }
        if p.kind == GRAPH_PART_WINDOW && room > p.x { mut room = p.x }
        let w: i64 = __malloc(room * size)
        if w == 0 { mut r = graph_fail("not enough memory") }
        if p.wn > 0 { mut r = msg_move(w, p.win, p.wn * size) }
        if p.wcap > 0 { mut r = __release(p.win, p.wcap * size) }
        mut p.win = w
        mut p.wcap = room
    }
    let at: i64 = p.win + p.wn * size
    if p.in_box > 0 {
        mut r = msg_move(at, v, size)
        mut r = __heap_free(v, p.in_box)
    } else if p.z == 1 {
        let fs: [f32] = view([f32], at, 1)
        mut fs[0] = f32(__f64_from_bits(v))
    } else {
        for k in 0..size { __byte_store(at, k, (v >> (k * 8)) & 255) }
    }
    mut p.wn = p.wn + 1
    mut r = 0
}

// window: the slice of the values so far, as make([T], n) would give it,
// in a box for the edge; the window starts again empty.
fn graph_win_take(p: *GraphPart) (r: i64) {
    let n: i64 = p.wn * p.y
    let s: i64 = 0
    if n == 0 { mut n = 1 }
    let data: i64 = __malloc(n)
    if data == 0 { mut s = graph_fail("not enough memory") }
    if p.wn > 0 { mut s = msg_move(data, p.win, p.wn * p.y) }
    mut r = __heap_alloc(16)
    if r == 0 { mut s = graph_fail("not enough memory") }
    __mem_store(r, data)
    __mem_store(r + 8, p.wn)
    mut p.wn = 0
}

// The slice in the box v, which window sent, goes back with the box.
fn graph_win_release(p: *GraphPart, v: i64) (r: i64) {
    let n: i64 = __mem_load(v + 8) * p.y
    if n == 0 { mut n = 1 }
    mut r = __release(__mem_load(v), n)
}

// The values of the window that were not sent go back, and its memory.
fn graph_win_free(p: *GraphPart) (r: i64) {
    mut r = 0
    if p.in_box == 0 && p.in_msg == 1 {
        for i in 0..p.wn { mut r = msg_free(__mem_load(p.win + i * 8)) }
    }
    if p.wcap > 0 { mut r = __release(p.win, p.wcap * p.y) }
    mut p.wcap = 0
    mut p.wn = 0
    mut r = 0
}

// The channel of batches of the part p and a helper for every edge it
// reads; with bell 1 also the socket pair it waits on.
fn graph_paired(p: *GraphPart, bell: i64) (r: i64) {
    mut p.mid = __chan_create(4)
    if p.mid == 0 { mut r = graph_fail("not enough memory") }
    if bell == 1 {
        if __target_os() == TARGET_WEB { mut r = graph_part_fail(p, "a page has no clock for parts of time such as", p.name) }
        let fds: i64 = __alloca(8)
        if __socket_pair(1, 1, 0, fds) != 0 { mut r = graph_fail("graph: no socket pair for a part of time") }
        mut p.bell = __mem_load(fds) & 4294967295
        mut p.ring = __mem_load(fds) >> 32
        mut r = __fcntl_set_nonblock(p.bell)
        mut r = __fcntl_set_nonblock(p.ring)
        // SO_NOSIGPIPE on macOS; MSG_NOSIGNAL does it elsewhere
        if __target_os() == TARGET_MACOS {
            let o: i64 = __alloca(8)
            __mem_store(o, 1)
            mut r = __socket_setsockopt(p.ring, 65535, 4130, o, 4)
        }
    }
    if p.nin > 0 {
        mut p.helpers = graph_mem(p.nin * 8)
        for k in 0..p.nin {
            let c: i64 = __coro_create(graph_batcher, p, k)
            __mem_store(p.helpers + k * 8, c)
            if g_gr_mk != 0 {
                mut r = graph_link_add(c, g_gr_mk, -1)
            } else {
                mut g_gr_left = g_gr_left + 1
            }
            mut r = graph_help(c)
        }
    }
    mut r = 0
}

// The helper for the edge number k that the part p reads: batches of what
// comes there to p.mid, and a last one with -1 at its end.
coro graph_batcher(p: *GraphPart, k: i64) {
    let from: i64 = __mem_load(p.ins + k * 8)
    let go: i64 = 1
    let s: i64 = 0
    let flags: i64 = 0
    if __target_os() == TARGET_LINUX { mut flags = 16384 }
    if __target_os() == TARGET_FREEBSD { mut flags = 131072 }
    let one: i64 = __malloc(8)
    __mem_store(one, 1)
    while go == 1 {
        let b: i64 = __heap_alloc(GRAPH_BATCH)
        if b == 0 { mut s = graph_fail("not enough memory") }
        __mem_store(b, k)
        let m: i64 = -1
        if __chan_wait_recv(from) == 1 { mut m = __chan_recv_n(from, b + 16, 64) }
        __mem_store(b + 8, m)
        if m < 0 { mut go = 0 }
        if m == 0 {
            mut s = __heap_free(b, GRAPH_BATCH)
        } else if __chan_send_b(p.mid, b) != 1 {
            // the part has ended
            for i in 0..m { mut s = graph_drop_in(p, k, __mem_load(b + 16 + i * 8)) }
            mut s = __heap_free(b, GRAPH_BATCH)
            mut go = 0
        } else if p.ring > 0 { mut s = __socket_send(p.ring, one, 1, flags) }
    }
    if p.ring > 0 { mut s = __os_close(p.ring) }
    mut s = __release(one, 8)
}

// What is left in p.mid when the part has ended early: its batches go back,
// and their values.
fn graph_mid_drop(p: *GraphPart) (r: i64) {
    mut r = __chan_close(p.mid)
    while __chan_len(p.mid) > 0 {
        let b: i64 = __chan_recv(p.mid)
        if b != 0 {
            let m: i64 = __mem_load(b + 8)
            for i in 0..m { mut r = graph_drop_in(p, __mem_load(b), __mem_load(b + 16 + i * 8)) }
            mut r = __heap_free(b, GRAPH_BATCH)
        }
    }
    mut r = 0
}

// zip(F): one value of each edge, F(a, b) of them.
coro graph_zip(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let a: i64 = __mem_load(p.ins)
    let b: i64 = __mem_load(p.ins + 8)
    let to: i64 = __mem_load(p.outs)
    let f: i64 = p.f
    let va: i64 = p.buf
    let vb: i64 = p.buf + 512
    let open: i64 = 1
    let s: i64 = 0
    while open == 1 && __chan_wait_recv(a) == 1 {
        let m: i64 = __chan_recv_n(a, va, 64)
        let got: i64 = 0
        while got < m && open == 1 {
            if __chan_wait_recv(b) == 1 {
                mut got = got + __chan_recv_n(b, vb + got * 8, m - got)
            } else {
                mut open = 0
            }
        }
        for i in got..m { mut s = graph_drop_in(p, 0, __mem_load(va + i * 8)) }
        for i in 0..got { __mem_store(va + i * 8, __call_fn(f, __mem_load(va + i * 8), __mem_load(vb + i * 8))) }
        let sent: i64 = 0
        while sent < got {
            let w: i64 = __chan_send_n(to, va + sent * 8, got - sent)
            if w > 0 {
                mut sent = sent + w
            } else if w < 0 {
                for i in sent..got { mut s = graph_drop_out(p, __mem_load(va + i * 8)) }
                mut sent = got
                mut open = 0
            } else {
                __mem_store(me + 40, to)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
    }
}

// combine_latest(F) and join(KA, KB, N, F): the batches of both edges, as
// they come.
coro graph_pairs(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let to: i64 = __mem_load(p.outs)
    let f: i64 = p.f
    let left: i64 = p.nin
    let dead: i64 = 0
    let s: i64 = 0
    // combine_latest: the newest value of each edge
    let have: i64 = 0
    let late: i64 = __malloc(48)
    if late == 0 { mut s = graph_fail("not enough memory") }
    __mem_store(late, 0)
    __mem_store(late + 8, 0)
    // join: the last N values of each edge, and their keys: two rings of N
    // pairs, how many each has and where the next goes
    let n: i64 = p.z
    if p.kind == GRAPH_PART_JOIN && n < 1 { mut s = graph_part_fail(p, "join keeps N values of each edge, and N is 1 or more, not", __str_fmt_int(n)) }
    if p.kind == GRAPH_PART_COMBINE { mut n = 0 }
    let ring: i64 = 0
    if n > 0 {
        mut ring = __malloc(n * 32)
        if ring == 0 { mut s = graph_fail("not enough memory") }
    }
    let count: i64 = late + 16
    let next: i64 = late + 32
    __mem_store(count, 0)
    __mem_store(count + 8, 0)
    __mem_store(next, 0)
    __mem_store(next + 8, 0)
    // what it sends, up to 64 at once, and the matches of one value
    let out: i64 = __malloc((64 + n) * 8)
    if out == 0 { mut s = graph_fail("not enough memory") }
    let cnt: i64 = 0
    while left > 0 && dead == 0 {
        let b: i64 = __chan_recv_b(p.mid)
        let k: i64 = __mem_load(b)
        let m: i64 = __mem_load(b + 8)
        if m < 0 { mut left = left - 1 }
        for i in 0..m {
            let v: i64 = __mem_load(b + 16 + i * 8)
            if dead == 1 {
                mut s = graph_drop_in(p, k, v)
            } else {
                if p.kind == GRAPH_PART_COMBINE {
                    if (have >> k) & 1 == 1 { mut s = graph_drop_in(p, k, __mem_load(late + k * 8)) }
                    __mem_store(late + k * 8, v)
                    mut have = have | (1 << k)
                    if have == 3 {
                        __mem_store(out + cnt * 8, __call_fn(f, __mem_load(late), __mem_load(late + 8)))
                        mut cnt = cnt + 1
                    }
                } else {
                    let key: i64 = 0
                    if k == 0 { mut key = __call_fn(p.x, v) } else { mut key = __call_fn(p.y, v) }
                    // the other ring
                    let o: i64 = ring + (1 - k) * n * 16
                    for j in 0..__mem_load(count + (1 - k) * 8) {
                        if __mem_load(o + j * 16 + 8) == key {
                            let w: i64 = __mem_load(o + j * 16)
                            if k == 0 {
                                __mem_store(out + cnt * 8, __call_fn(f, v, w))
                            } else {
                                __mem_store(out + cnt * 8, __call_fn(f, w, v))
                            }
                            mut cnt = cnt + 1
                        }
                    }
                    // into its own ring, in the place of the oldest one
                    let mine: i64 = ring + k * n * 16
                    let at: i64 = __mem_load(next + k * 8)
                    if __mem_load(count + k * 8) == n {
                        mut s = graph_drop_in(p, k, __mem_load(mine + at * 16))
                    } else {
                        __mem_store(count + k * 8, __mem_load(count + k * 8) + 1)
                    }
                    __mem_store(mine + at * 16, v)
                    __mem_store(mine + at * 16 + 8, key)
                    mut at = at + 1
                    if at == n { mut at = 0 }
                    __mem_store(next + k * 8, at)
                }
                if cnt >= 64 || (i == m - 1 && cnt > 0) {
                    let sent: i64 = 0
                    while sent < cnt {
                        let w: i64 = __chan_send_n(to, out + sent * 8, cnt - sent)
                        if w > 0 {
                            mut sent = sent + w
                        } else if w < 0 {
                            for j in sent..cnt { mut s = graph_drop_out(p, __mem_load(out + j * 8)) }
                            mut sent = cnt
                            mut dead = 1
                        } else {
                            __mem_store(me + 40, to)
                            __mem_store(me + 32, 1)
                            yield 0
                            __mem_store(me + 32, 0)
                        }
                    }
                    mut cnt = 0
                }
            }
        }
        mut s = __heap_free(b, GRAPH_BATCH)
    }
    if dead == 1 { mut s = graph_mid_drop(p) }
    // what it kept
    for k in 0..2 {
        if (have >> k) & 1 == 1 { mut s = graph_drop_in(p, k, __mem_load(late + k * 8)) }
        for j in 0..__mem_load(count + k * 8) { mut s = graph_drop_in(p, k, __mem_load(ring + (k * n + j) * 16)) }
    }
    if ring != 0 { mut s = __release(ring, n * 32) }
    mut s = __release(out, (64 + n) * 8)
    mut s = __release(late, 48)
}

// ticks(MS), window_ms(MS), timeout(MS, V) and debounce(MS): what comes and
// the time.
coro graph_timed(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let to: i64 = __mem_load(p.outs)
    let kind: i64 = p.kind
    let s: i64 = 0
    if p.x < 1 { mut s = graph_part_fail(p, "the time is 1 ms or more, not", __str_fmt_int(p.x)) }
    let step: i64 = p.x * 1000000
    let now: i64 = __clock_ns()
    // when it acts next; 0: when a value comes
    let due: i64 = now + step
    if kind == GRAPH_PART_DEBOUNCE { mut due = 0 }
    let open: i64 = 1
    if kind == GRAPH_PART_TICKS { mut open = 0 }
    let dead: i64 = 0
    let tick: i64 = 0
    let held: i64 = 0
    let has: i64 = 0
    let out: i64 = p.buf + 512
    let cnt: i64 = 0
    let junk: i64 = __malloc(64)
    if junk == 0 { mut s = graph_fail("not enough memory") }
    while dead == 0 && (open == 1 || kind == GRAPH_PART_TICKS) {
        // what came
        while open == 1 && __chan_len(p.mid) > 0 {
            let b: i64 = __chan_recv(p.mid)
            if b != 0 {
                let m: i64 = __mem_load(b + 8)
                if m < 0 { mut open = 0 }
                for i in 0..m {
                    let v: i64 = __mem_load(b + 16 + i * 8)
                    if kind == GRAPH_PART_WINDOW_MS { mut s = graph_win_put(p, v) }
                    if kind == GRAPH_PART_TIMEOUT {
                        __mem_store(out + cnt * 8, v)
                        mut cnt = cnt + 1
                    }
                    if kind == GRAPH_PART_DEBOUNCE {
                        if has == 1 { mut s = graph_drop(p, held) }
                        mut held = v
                        mut has = 1
                    }
                }
                mut s = __heap_free(b, GRAPH_BATCH)
                if m > 0 {
                    if kind == GRAPH_PART_TIMEOUT { mut due = __clock_ns() + step }
                    if kind == GRAPH_PART_DEBOUNCE { mut due = __clock_ns() + step }
                }
            }
        }
        mut now = __clock_ns()
        if due != 0 && now >= due {
            if kind == GRAPH_PART_TICKS {
                __mem_store(out + cnt * 8, tick)
                mut cnt = cnt + 1
                mut tick = tick + 1
            }
            if kind == GRAPH_PART_WINDOW_MS {
                __mem_store(out + cnt * 8, graph_win_take(p))
                mut cnt = cnt + 1
            }
            if kind == GRAPH_PART_TIMEOUT {
                let v: i64 = p.y
                if p.in_box > 0 && v != 0 { mut v = graph_box(v, p.in_box) }
                if p.in_msg == 1 && v != 0 { mut v = i64(msg_of(msg_bytes(v))) }
                __mem_store(out + cnt * 8, v)
                mut cnt = cnt + 1
            }
            if kind == GRAPH_PART_DEBOUNCE {
                if has == 1 {
                    __mem_store(out + cnt * 8, held)
                    mut cnt = cnt + 1
                    mut has = 0
                }
                mut due = 0
            } else {
                mut due = due + step
                if due <= now { mut due = now + step }
            }
        }
        // at the end: the last window and the value held back
        if open == 0 && kind != GRAPH_PART_TICKS {
            if kind == GRAPH_PART_WINDOW_MS && p.wn > 0 {
                __mem_store(out + cnt * 8, graph_win_take(p))
                mut cnt = cnt + 1
            }
            if kind == GRAPH_PART_DEBOUNCE && has == 1 {
                __mem_store(out + cnt * 8, held)
                mut cnt = cnt + 1
                mut has = 0
            }
        }
        let sent: i64 = 0
        while sent < cnt {
            let w: i64 = __chan_send_n(to, out + sent * 8, cnt - sent)
            if w > 0 {
                mut sent = sent + w
            } else if w < 0 {
                for j in sent..cnt { mut s = graph_drop_out(p, __mem_load(out + j * 8)) }
                mut sent = cnt
                mut dead = 1
            } else {
                __mem_store(me + 40, to)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
        mut cnt = 0
        // wait for a batch or for the time
        if dead == 0 && (open == 1 || kind == GRAPH_PART_TICKS) && (kind == GRAPH_PART_TICKS || __chan_len(p.mid) == 0) {
            if due == 0 {
                mut s = io_wait_read(p.bell)
            } else {
                mut s = io_wait_read_until(p.bell, due)
            }
            mut s = __os_read(p.bell, junk, 64)
        }
    }
    if dead == 1 && kind != GRAPH_PART_TICKS { mut s = graph_mid_drop(p) }
    if has == 1 { mut s = graph_drop(p, held) }
    if kind == GRAPH_PART_WINDOW_MS { mut s = graph_win_free(p) }
    mut s = __os_close(p.bell)
    if kind == GRAPH_PART_TICKS { mut s = __os_close(p.ring) }
    mut s = __release(junk, 64)
}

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

// "NODE: TEXT NAME" stops the graph.
fn graph_part_fail(p: *GraphPart, text: string, name: string) (r: i64) {
    let b: *Buf = __malloc(24)
    mut r = buf_init(b, 128)
    mut r = buf_str(b, p.name)
    mut r = buf_str(b, ": ")
    mut r = buf_str(b, text)
    // an argument of the program that is not there is the address 0
    if i64(name) == 0 {
        mut r = buf_str(b, " nothing")
    } else if __byte_load(name, 0) != 0 {
        mut r = buf_byte(b, ' ')
        mut r = buf_str(b, name)
    }
    mut r = buf_byte(b, 0)
    mut r = graph_fail(buf_ptr(b))
}

// The number at the address s, or -1 when there is none or more follows.
fn graph_port_of(s: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while __byte_load(s, i) >= '0' && __byte_load(s, i) <= '9' && r < 65536 {
        mut r = r * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
    if i == 0 || __byte_load(s, i) != 0 || r > 65535 { mut r = -1 }
}

// A socket of this machine for the port, 127.0.0.1: connected to it, or
// with listen 1 one that waits there for connections.  A negative number
// when that fails.
fn graph_socket(port: i64, listen: i64) (r: i64) {
    let a: i64 = __alloca(16)
    let o: i64 = __alloca(16)
    let k: i64 = 0
    __mem_store(a + 8, 0)
    __mem_store(a, __socket_inet() | (((port >> 8) & 255) << 16) | ((port & 255) << 24) | (16777343 << 32))
    mut r = __socket_create(2, 1, 0)
    if r >= 0 {
        __mem_store(o, 1)
        if listen == 1 {
            // SO_REUSEADDR: 2 on Linux, 4 on macOS and FreeBSD
            if __target_os() == TARGET_LINUX {
                mut k = __socket_setsockopt(r, 1, 2, o, 4)
            } else {
                mut k = __socket_setsockopt(r, 65535, 4, o, 4)
            }
            mut k = __socket_bind(r, a, 16)
            if k >= 0 { mut k = __socket_listen(r, 16) }
        } else {
            // SO_NOSIGPIPE on macOS; MSG_NOSIGNAL does it elsewhere
            if __target_os() == TARGET_MACOS { mut k = __socket_setsockopt(r, 65535, 4130, o, 4) }
            mut k = __socket_connect(r, a, 16)
        }
        if k < 0 {
            let s: i64 = __os_close(r)
            mut r = k
        }
    }
}

// What a URI names: 1 "tcp-listen:PORT", 2 "tcp:PORT", 3 "file:PATH",
// 4 "stdin", 5 "stdout", 6 "udp:PORT", 7 "listen:PORT", 0 anything else.
fn graph_uri_kind(uri: i64) (r: i64) {
    mut r = 0
    if uri != 0 {
        if graph_starts(uri, "tcp-listen:") == 1 { mut r = GRAPH_URI_TCP_LISTEN }
        if graph_starts(uri, "tcp:") == 1 { mut r = GRAPH_URI_TCP }
        if graph_starts(uri, "file:") == 1 { mut r = GRAPH_URI_FILE }
        if graph_same(uri, "stdin") == 1 { mut r = GRAPH_URI_STDIN }
        if graph_same(uri, "stdout") == 1 { mut r = GRAPH_URI_STDOUT }
        if graph_starts(uri, "udp:") == 1 { mut r = GRAPH_URI_UDP }
        if graph_starts(uri, "listen:") == 1 { mut r = GRAPH_URI_LISTEN }
    }
}

// A socket for datagrams at the port of this machine (127.0.0.1): bound to
// it, or with listen 0 connected to it.  A negative number when that fails.
fn graph_udp(port: i64, listen: i64) (r: i64) {
    let a: i64 = __alloca(16)
    let k: i64 = 0
    __mem_store(a + 8, 0)
    __mem_store(a, __socket_inet() | (((port >> 8) & 255) << 16) | ((port & 255) << 24) | (16777343 << 32))
    mut r = __socket_create(2, 2, 0)
    if r >= 0 {
        if listen == 1 {
            mut k = __socket_bind(r, a, 16)
        } else {
            mut k = __socket_connect(r, a, 16)
        }
        if k < 0 {
            let s: i64 = __os_close(r)
            mut r = k
        }
    }
}

// source("listen:PORT"): every connection to the port of this machine
// (127.0.0.1), as its descriptor, which does not block: for spawn, whose
// copy serves it and closes it.
coro graph_accepts(p: *GraphPart) {
    let uri: i64 = p.x
    let to: i64 = __mem_load(p.outs)
    let s: i64 = 0
    if __target_os() == TARGET_WEB { mut s = graph_part_fail(p, "a page has no", "sockets") }
    if graph_port_of(uri + 7) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
    let l: i64 = graph_socket(graph_port_of(uri + 7), 1)
    if l < 0 { mut s = graph_part_fail(p, "cannot listen on", uri + 7) }
    let open: i64 = 1
    while open == 1 {
        mut s = io_wait_read(l)
        let fd: i64 = __socket_accept(l)
        if fd >= 0 {
            mut s = __fcntl_set_nonblock(fd)
            if __chan_send_b(to, fd) != 1 {
                mut s = __os_close(fd)
                mut open = 0
            }
        }
    }
    mut s = __os_close(l)
}

// source(URI): the bytes of a file ("file:PATH"), of one connection to a
// port of this machine ("tcp-listen:PORT") or of a connection to one
// ("tcp:PORT"), or of the standard input ("stdin").  For an edge of
// numbers 8 bytes are a value, lowest byte first, for an edge of structs
// the bytes of one, and what is left at the end is dropped; for an edge of
// messages every piece that is read, of up to 64 KiB, is a message.
coro graph_source(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let uri: i64 = p.x
    let kind: i64 = graph_uri_kind(uri)
    let to: i64 = __mem_load(p.outs)
    let fd: i64 = -1
    let s: i64 = 0
    let waits: i64 = 1
    let web: i64 = 0
    if __target_os() == TARGET_WEB { mut web = 1 }
    if web == 1 && (kind == GRAPH_URI_TCP_LISTEN || kind == GRAPH_URI_TCP) { mut s = graph_part_fail(p, "a page has no", "sockets") }
    if kind == GRAPH_URI_FILE {
        mut fd = __os_open(uri + 5, 0)
        mut waits = 0
        if fd < 0 { mut s = graph_part_fail(p, "cannot open the file", uri + 5) }
    }
    if kind == GRAPH_URI_STDIN {
        mut fd = 0
        // a page has its input whole
        if web == 1 { mut waits = 0 }
        if g_gr_part != 0 { mut s = graph_part_fail(p, "the standard input of a part of a graph is the link to its daemon", "") }
    }
    if kind == GRAPH_URI_TCP_LISTEN {
        if graph_port_of(uri + 11) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        let l: i64 = graph_socket(graph_port_of(uri + 11), 1)
        if l < 0 { mut s = graph_part_fail(p, "cannot listen on", uri + 11) }
        mut s = io_wait_read(l)
        mut fd = __socket_accept(l)
        mut s = __os_close(l)
        if fd < 0 { mut s = graph_part_fail(p, "no connection came on", uri + 11) }
    }
    if kind == GRAPH_URI_TCP {
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_socket(graph_port_of(uri + 4), 0)
        if fd < 0 { mut s = graph_part_fail(p, "cannot connect to", uri + 4) }
    }
    if kind == GRAPH_URI_UDP {
        if web == 1 { mut s = graph_part_fail(p, "a page has no", "sockets") }
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_udp(graph_port_of(uri + 4), 1)
        if fd < 0 { mut s = graph_part_fail(p, "cannot take datagrams on", uri + 4) }
    }
    if fd < 0 && uri != 0 {
        if graph_starts(uri, "store:") == 1 { mut s = graph_part_fail(p, "a name of the store is written as a string in the graph, source(\"store:NAME\"), so that the compiler takes the store in; this place is a value:", uri) }
    }
    if fd < 0 { mut s = graph_part_fail(p, "a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin, not", uri) }
    let open: i64 = 1
    let have: i64 = 0
    let m: msg = 0
    // the bytes come to raw, and the words that go on are at p.buf: the
    // numbers themselves, a message, or the addresses of structs
    let at: i64 = p.buf
    let raw: i64 = p.buf
    let size: i64 = 512
    let vs: i64 = 8
    if p.out_box > 0 {
        mut vs = p.out_box
        mut size = vs * 64
        mut raw = __malloc(size)
        if raw == 0 { mut s = graph_fail("not enough memory") }
    }
    // an edge of strings: a string for every line, from the bytes in line
    let lines: i64 = graph_same(p.type, "string")
    let line: *Buf = 0
    if lines == 1 {
        mut line = __malloc(24)
        mut s = buf_init(line, 256)
        mut size = 4096
        mut raw = __malloc(size)
        if raw == 0 { mut s = graph_fail("not enough memory") }
    }
    while open == 1 && lines == 1 {
        if waits == 1 { mut s = io_wait_read(fd) }
        let n: i64 = 0
        if kind == GRAPH_URI_FILE || kind == GRAPH_URI_STDIN {
            mut n = __os_read(fd, raw, size)
        } else {
            mut n = __socket_recv(fd, raw, size, 0)
        }
        if n == -4 { mut n = 0 } else if n <= 0 { mut open = 0 }
        // the lines, 64 at a time, and at the end what follows the last one
        let i: i64 = 0
        let more: i64 = 1
        while more == 1 {
            let k: i64 = 0
            while k < 64 && i < n {
                let c: i64 = __byte_load(raw, i)
                if c == '\n' {
                    __mem_store(at + k * 8, graph_line(line))
                    mut k = k + 1
                } else {
                    mut s = buf_byte(line, c)
                }
                mut i = i + 1
            }
            if i >= n {
                mut more = 0
                if open == 0 && buf_len(line) > 0 {
                    __mem_store(at + k * 8, graph_line(line))
                    mut k = k + 1
                }
            }
            for j in 0..k {
                if __chan_send_b(to, __mem_load(at + j * 8)) != 1 {
                    mut s = __release(__mem_load(at + j * 8), __str_len(__mem_load(at + j * 8)) + 1)
                    mut open = 0
                    mut more = 0
                }
            }
        }
    }
    if lines == 1 {
        mut s = buf_free(line)
        mut s = __release(raw, size)
        mut open = 0
    }
    while open == 1 {
        if p.out_msg == 1 {
            mut m = msg_new(65536)
            if m == 0 { mut s = graph_fail("not enough memory") }
            mut raw = i64(m) + 16
            mut size = 65536
            mut have = 0
        }
        if waits == 1 { mut s = io_wait_read(fd) }
        let n: i64 = 0
        if kind == GRAPH_URI_FILE || kind == GRAPH_URI_STDIN {
            mut n = __os_read(fd, raw + have, size - have)
        } else {
            mut n = __socket_recv(fd, raw + have, size - have, 0)
        }
        if n == -4 { mut n = -1 } else if n <= 0 { mut open = 0 }
        let k: i64 = 0
        if p.out_msg == 1 {
            if n > 0 {
                mut s = msg_cut(m, n)
                __mem_store(at, i64(m))
                mut k = 1
            } else {
                mut s = msg_free(m)
            }
        } else {
            if n > 0 { mut have = have + n }
            mut k = have / vs
            if p.out_box > 0 {
                for i in 0..k { __mem_store(at + i * 8, graph_box(raw + i * vs, vs)) }
            }
        }
        let sent: i64 = 0
        while sent < k {
            let w: i64 = __chan_send_n(to, at + sent * 8, k - sent)
            if w > 0 {
                mut sent = sent + w
            } else if w < 0 {
                for i in sent..k { mut s = graph_drop_out(p, __mem_load(at + i * 8)) }
                mut open = 0
                mut sent = k
            } else {
                __mem_store(me + 40, to)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
        if p.out_msg == 0 && k > 0 {
            // the bytes of a value that is not whole yet
            mut have = have - k * vs
            if have > 0 { mut s = msg_move(raw, raw + k * vs, have) }
        }
    }
    if kind != GRAPH_URI_STDIN { mut s = __os_close(fd) }
}

// The bytes in b as a new string, which str_free gives back; b is empty
// afterwards.  A carriage return at the end is left out.
fn graph_line(b: *Buf) (r: i64) {
    let n: i64 = buf_len(b)
    if n > 0 && __byte_load(buf_ptr(b), n - 1) == '\r' { mut n = n - 1 }
    mut r = __malloc(n + 1)
    if r == 0 { let f: i64 = graph_fail("not enough memory") }
    let s: i64 = msg_move(r, buf_ptr(b), n)
    __byte_store(r, n, 0)
    mut s = buf_clear(b)
}

// Write n bytes at address at to the descriptor fd, a socket when sock is
// 1: 0, or -1 when that fails.
fn graph_bytes_out(fd: i64, sock: i64, at: i64, n: i64) (r: i64) {
    let done: i64 = 0
    let flags: i64 = 0
    // MSG_NOSIGNAL
    if __target_os() == TARGET_LINUX { mut flags = 16384 }
    if __target_os() == TARGET_FREEBSD { mut flags = 131072 }
    mut r = 0
    while done < n && r == 0 {
        let k: i64 = 0
        if sock == 1 {
            mut k = __socket_send(fd, at + done, n - done, flags)
        } else {
            mut k = __os_write(fd, at + done, n - done)
        }
        if k > 0 {
            mut done = done + k
        } else if k != -4 { mut r = -1 }
    }
}

// The value v of the type named type as println writes it, into b.
fn graph_text(b: *Buf, type: string, v: i64) (r: i64) {
    let c: i64 = __byte_load(type, 0)
    if c == 'f' {
        if __byte_load(type, 1) == '3' {
            mut r = buf_str(b, __str_fmt_f32(f32(__f64_from_bits(v))))
        } else {
            mut r = buf_str(b, __str_fmt_f64(__f64_from_bits(v)))
        }
    } else if c == 'u' && __byte_load(type, 1) == '6' {
        mut r = buf_str(b, __str_fmt_u64(v))
    } else {
        mut r = buf_num(b, v)
    }
    mut r = buf_byte(b, '\n')
}

// sink(URI): "stdout" prints every value on a line of its own, as println
// does, and writes the bytes of a message as they are.  "file:PATH", a
// new file, and "tcp:PORT", a connection to a port of this machine, get
// the 8 bytes of every number, lowest byte first, the bytes of every
// struct and of every message.  A string goes as its text and a newline,
// wherever it goes.
coro graph_sink(p: *GraphPart) {
    let uri: i64 = p.x
    let kind: i64 = graph_uri_kind(uri)
    let from: i64 = __mem_load(p.ins)
    let fd: i64 = -1
    let sock: i64 = 0
    let s: i64 = 0
    let b: *Buf = __malloc(24)
    if b == 0 { mut s = graph_fail("not enough memory") }
    mut s = buf_init(b, 2048)
    if kind == GRAPH_URI_STDOUT { mut fd = 1 }
    if kind == GRAPH_URI_FILE {
        mut fd = __os_create(uri + 5, 420)
        if fd < 0 { mut s = graph_part_fail(p, "cannot write the file", uri + 5) }
    }
    if kind == GRAPH_URI_TCP {
        if __target_os() == TARGET_WEB { mut s = graph_part_fail(p, "a page has no", "sockets") }
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_socket(graph_port_of(uri + 4), 0)
        mut sock = 1
        if fd < 0 { mut s = graph_part_fail(p, "cannot connect to", uri + 4) }
    }
    if kind == GRAPH_URI_UDP {
        if __target_os() == TARGET_WEB { mut s = graph_part_fail(p, "a page has no", "sockets") }
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_udp(graph_port_of(uri + 4), 0)
        mut sock = 1
        if fd < 0 { mut s = graph_part_fail(p, "cannot send datagrams to", uri + 4) }
    }
    if fd < 0 && uri != 0 {
        if graph_starts(uri, "store:") == 1 { mut s = graph_part_fail(p, "a name of the store is written as a string in the graph, sink(\"store:NAME\"), so that the compiler takes the store in; this place is a value:", uri) }
    }
    if fd < 0 { mut s = graph_part_fail(p, "a sink is stdout, file:PATH, tcp:PORT, udp:PORT or store:NAME, not", uri) }
    // 1: the values go as println writes them, 2: they are strings
    let text: i64 = 0
    if kind == GRAPH_URI_STDOUT { mut text = 1 }
    if graph_same(p.type, "string") == 1 { mut text = 2 }
    if kind == GRAPH_URI_STDOUT && p.in_box > 0 {
        mut s = graph_part_fail(p, "a struct does not print; a function at the end of the chain can print its fields. The edge carries", p.type)
    }
    let open: i64 = 1
    while open == 1 && __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, p.buf, 64)
        let at: i64 = p.buf
        let n: i64 = m * 8
        if kind == GRAPH_URI_UDP {
            // a datagram for every value: its bytes, or the text of a string
            for i in 0..m {
                let v: i64 = __mem_load(p.buf + i * 8)
                mut s = buf_clear(b)
                if p.in_msg == 1 {
                    if v != 0 {
                        mut s = buf_add(b, msg_bytes(v))
                        mut s = msg_free(v)
                    }
                } else if p.in_box > 0 {
                    if buf_room(b, p.in_box) == 0 { mut s = graph_fail("not enough memory") }
                    mut s = msg_move(buf_ptr(b), v, p.in_box)
                    mut b.len = p.in_box
                    mut s = __heap_free(v, p.in_box)
                } else if text == 2 {
                    if v != 0 { mut s = buf_str(b, v) }
                } else {
                    __mem_store(at + i * 8, v)
                    mut s = buf_add(b, view([u8], at + i * 8, 8))
                }
                // a datagram that nobody takes is lost, as datagrams are
                mut s = graph_bytes_out(fd, 1, buf_ptr(b), buf_len(b))
            }
            mut n = 0
        } else if p.in_msg == 1 || p.in_box > 0 || text > 0 {
            mut s = buf_clear(b)
            for i in 0..m {
                let v: i64 = __mem_load(p.buf + i * 8)
                if p.in_msg == 1 {
                    if v != 0 {
                        mut s = buf_add(b, msg_bytes(v))
                        mut s = msg_free(v)
                    }
                } else if p.in_box > 0 {
                    if buf_room(b, p.in_box) == 0 { mut s = graph_fail("not enough memory") }
                    mut s = msg_move(buf_ptr(b) + buf_len(b), v, p.in_box)
                    mut b.len = buf_len(b) + p.in_box
                    mut s = __heap_free(v, p.in_box)
                } else if text == 2 {
                    if v != 0 { mut s = buf_str(b, v) }
                    mut s = buf_byte(b, '\n')
                } else {
                    mut s = graph_text(b, p.type, v)
                }
            }
            mut at = buf_ptr(b)
            mut n = buf_len(b)
        }
        if n > 0 && graph_bytes_out(fd, sock, at, n) != 0 {
            // a file that cannot be written is an error; a reader that is
            // gone ends the sink, and so the nodes that write to it
            if kind == GRAPH_URI_FILE { mut s = graph_part_fail(p, "cannot write to the file", uri + 5) }
            mut open = 0
        }
    }
    if kind != GRAPH_URI_STDOUT { mut s = __os_close(fd) }
    mut s = buf_free(b)
}

// --- the link to the daemon ------------------------------------------------

fn graph_again(n: i64) (r: i64) {
    mut r = 0
    if n == -4 { mut r = 1 }
    if __target_os() == TARGET_LINUX {
        if n == -11 { mut r = 1 }
    } else if n == -35 { mut r = 1 }
}

fn graph_lost() (r: i64) {
    mut r = graph_fail("the connection to the daemon is gone")
}

// The 16 bytes of a frame in front of its payload of len bytes.
fn graph_head(p: i64, kind: i64, e: i64, count: i64, len: i64) (r: i64) {
    __mem_store(p, len | (kind << 32) | (e << 48))
    __mem_store(p + 8, count)
    mut r = 0
}

// A frame with room for a payload of len bytes, as a message.
fn graph_frame(kind: i64, e: i64, count: i64, len: i64) (r: msg) {
    mut r = msg_new(16 + len)
    if r == 0 { let s: i64 = graph_fail("not enough memory") }
    let h: i64 = graph_head(r + 16, kind, e, count, len)
}

// How many bytes the message m takes in a frame, and put it there.
fn graph_item_size(n: i64) (r: i64) {
    mut r = 8 + (n + 7) / 8 * 8
}
fn graph_item_put(p: i64, m: msg) (r: i64) {
    let n: i64 = msg_len(m)
    __mem_store(p, n)
    if n % 8 != 0 { __mem_store(p + 8 + n / 8 * 8, 0) }
    let e: i64 = msg_move(p + 8, m + 16, n)
    mut e = msg_free(m)
    mut r = graph_item_size(n)
}

// A frame of the kind with values that wait in the channel c, at most max
// of them.
fn graph_batch(kind: i64, i: i64, c: i64, max: i64) (r: msg) {
    let e = &g_gr_edge[i]
    let n: i64 = __chan_len(c)
    let k: i64 = 0
    let p: i64 = 0
    if n > max { mut n = max }
    if graph_wide(e) == 0 {
        if n > 8192 { mut n = 8192 }
        mut r = graph_frame(kind, i, n, n * 8)
        while k < n {
            __mem_store(r + 32 + k * 8, __chan_recv(c))
            mut k = k + 1
        }
    } else {
        // whole messages, up to about 256 KiB
        if n > 64 { mut n = 64 }
        let list: i64 = __alloca(512)
        let size: i64 = 0
        while k < n {
            mut p = graph_far(e, __chan_recv(c))
            __mem_store(list + k * 8, p)
            mut size = size + graph_item_size(msg_len(p))
            mut k = k + 1
            if size >= 262144 { mut n = k }
        }
        mut r = graph_frame(kind, i, n, size)
        mut p = r + 32
        mut k = 0
        while k < n {
            mut p = p + graph_item_put(p, __mem_load(list + k * 8))
            mut k = k + 1
        }
    }
}

// One value as a frame.
fn graph_one(kind: i64, i: i64, v: i64) (r: msg) {
    let e = &g_gr_edge[i]
    if graph_wide(e) == 0 {
        mut r = graph_frame(kind, i, 1, 8)
        __mem_store(r + 32, v)
    } else {
        let m: i64 = graph_far(e, v)
        mut r = graph_frame(kind, i, 1, graph_item_size(msg_len(m)))
        let n: i64 = graph_item_put(r + 32, m)
    }
}

// Sends the values that nodes here write to edge i, as many as may go.
coro graph_sender(i: i64) {
    let e = &g_gr_edge[i]
    let c: i64 = e.wr
    let more: i64 = e.may
    let may: i64 = 0
    let open: i64 = 1
    let s: i64 = 0
    let f: msg = 0
    while __chan_wait_recv(c) == 1 {
        while may == 0 && open == 1 {
            if __chan_wait_recv(more) == 1 {
                mut may = may + __chan_recv(more)
            } else {
                // nobody reads the edge any more
                mut open = 0
                mut s = __chan_close(c)
            }
        }
        if open == 1 {
            mut f = graph_batch('D', i, c, may)
            mut may = may - (__mem_load(f + 24) & 4294967295)
            mut s = __chan_send_b(g_gr_out, f)
        } else {
            mut s = graph_free(e, __chan_recv(c))
        }
    }
    mut s = __chan_send_b(g_gr_out, graph_frame('E', i, 0, 0))
}

// Passes the values that came for the nodes here on to them, and says how
// many more may come: as many as the nodes have taken.  So the daemon
// knows when all values of an edge are taken, and not before that does it
// end the edge on several hosts: a node may finish early and leave its
// values to the others.
coro graph_receiver(i: i64) (r: stream<i32>) {
    let e = &g_gr_edge[i]
    let came: i64 = e.came
    let c: i64 = e.rd
    let size: i64 = e.room
    let me: i64 = __coro_self()
    let passed: i64 = 0
    let told: i64 = 0
    let left: i64 = 0
    let s: i64 = 0
    let v: i64 = 0
    let open: i64 = 1
    while open == 1 {
        // one look at what is left decides all: a node may take a value
        // at any time
        mut left = __chan_len(c)
        mut v = passed - left - told
        if __atomic_load(&e.gone) == 1 { mut v = 0 }
        if v > 0 && (left == 0 || v * 2 >= size) {
            mut s = __chan_send_b(g_gr_out, graph_frame('C', i, v, 0))
            mut told = told + v
        } else if __chan_len(came) == 0 && left > 0 && __atomic_load(&e.gone) == 0 {
            // wait until a node takes one
            __mem_store(me + 40, c)
            __mem_store(me + 32, 4)
            yield 0
            __mem_store(me + 32, 0)
        } else if __chan_wait_recv(came) == 1 {
            mut v = __chan_recv(came)
            if __chan_send_b(c, v) == 1 {
                mut passed = passed + 1
            } else {
                mut s = __chan_send_b(g_gr_out, graph_one('B', i, v))
            }
        } else {
            mut open = 0
        }
    }
    if __atomic_load(&e.gone) == 1 {
        while __chan_len(c) > 0 {
            mut s = __chan_send_b(g_gr_out, graph_batch('B', i, c, 8192))
        }
        mut s = __chan_send_b(g_gr_out, graph_frame('F', i, 0, 0))
    } else {
        mut s = __chan_close(c)
    }
}

// Writes the frames, several small ones at once.
coro graph_writer() {
    let b: *Buf = __malloc(24)
    let s: i64 = buf_init(b, 131072)
    let at: i64 = 0
    let k: i64 = 0
    while __chan_wait_recv(g_gr_out) == 1 {
        mut s = graph_gather(b)
        mut at = 0
        while at < buf_len(b) {
            mut k = __os_write(0, buf_ptr(b) + at, buf_len(b) - at)
            if k > 0 {
                mut at = at + k
            } else if graph_again(k) == 1 { mut s = io_wait_write(0) } else { mut s = graph_lost() }
        }
        mut s = buf_clear(b)
    }
    if __target_os() != TARGET_WEB { mut s = __os_exit(0) }
}
fn graph_gather(b: *Buf) (r: i64) {
    while __chan_len(g_gr_out) > 0 && buf_len(b) < 65536 {
        let f: msg = __chan_recv(g_gr_out)
        mut r = buf_bytes(b, f + 16, msg_len(f))
        if r == 0 { mut r = graph_fail("not enough memory") }
        mut r = msg_free(f)
    }
    mut r = 0
}

// Read what is there from the daemon: -1 when nothing is.
fn graph_read() (r: i64) {
    mut r = buf_room(g_gr_in, 65536)
    if r == 0 { mut r = graph_fail("not enough memory") }
    let n: i64 = __os_read(0, buf_ptr(g_gr_in) + buf_len(g_gr_in), 65536)
    mut r = 0
    if n > 0 {
        mut g_gr_in.len = buf_len(g_gr_in) + n
        mut r = graph_frames()
    } else if graph_again(n) == 1 { mut r = -1 } else { mut r = graph_lost() }
}
coro graph_reader() {
    let s: i64 = 0
    while 1 == 1 {
        mut s = io_wait_read(0)
        mut s = graph_read()
    }
}

// Every whole frame in the buffer g_gr_in.
fn graph_frames() (r: i64) {
    let p: i64 = buf_ptr(g_gr_in)
    let n: i64 = buf_len(g_gr_in)
    let at: i64 = 0
    let len: i64 = 0
    let more: i64 = 1
    while more == 1 {
        mut more = 0
        if at + 16 <= n {
            mut len = __mem_load(p + at) & 4294967295
            if at + 16 + len <= n {
                mut r = graph_got(p + at, len)
                mut at = at + 16 + len
                mut more = 1
            }
        }
    }
    if at > 0 { mut r = buf_drop(g_gr_in, at) }
    mut r = 0
}

// The frame at address p with len bytes of payload.  The channels have
// room for all the daemon may send, so nothing here waits.
fn graph_got(p: i64, len: i64) (r: i64) {
    let h: i64 = __mem_load(p)
    let kind: i64 = (h >> 32) & 255
    let i: i64 = (h >> 48) & 65535
    let count: i64 = __mem_load(p + 8) & 4294967295
    let e: *GraphEdge = 0
    let bad: i64 = 0
    if kind == 'S' {
        mut g_gr_run = 1
        if len != g_gr_edges * 8 { mut bad = 1 }
        while i < g_gr_edges && bad == 0 {
            let edge = &g_gr_edge[i]
            mut edge.room = __mem_load(p + 16 + i * 8)
            mut i = i + 1
        }
    } else if kind == 'W' {
        // every other part has ended well (graph_ends)
        if g_gr_word == 0 || __chan_send(g_gr_word, 1) != 1 { mut bad = 1 }
    } else if i >= g_gr_edges { mut bad = 1 } else { mut e = &g_gr_edge[i] }
    if e != 0 {
        let came: i64 = e.came
        let more: i64 = e.may
        if g_gr_group == 1 {
            // the values go to graph_worker at once
            mut came = e.rd
            mut more = 0
            if kind == 'K' && e.writers > 0 {
                __atomic_store(&e.may, 1)
                mut more = 1
            }
        }
        if kind == 'D' || kind == 'E' { if came == 0 { mut bad = 1 } }
        if kind == 'C' || kind == 'K' { if more == 0 { mut bad = 1 } }
        if kind < 'C' || kind > 'K' { mut bad = 1 }
        if bad == 0 {
            if kind == 'D' { mut bad = graph_values(e, p + 16, len, count) }
            if kind == 'E' { mut r = __chan_close(came) }
            if kind == 'C' { if __chan_send(more, count) != 1 { mut bad = 1 } }
            if kind == 'K' && g_gr_group == 0 { mut r = __chan_close(more) }
        }
    }
    if bad == 1 { mut r = graph_fail("the daemon sent something that does not fit this graph") }
    mut r = 0
}

// The count values at address p, len bytes, came for edge e: 0, or 1 when
// they are not right.
fn graph_values(e: *GraphEdge, p: i64, len: i64, count: i64) (r: i64) {
    let k: i64 = 0
    let at: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    let s: i64 = 0
    mut r = 0
    while k < count && r == 0 {
        if at + 8 > len {
            mut r = 1
        } else {
            mut v = __mem_load(p + at)
            mut at = at + 8
            if graph_wide(e) == 1 {
                mut n = v & 4294967295
                if at + n > len || (e.box > 0 && n != e.box) {
                    mut r = 1
                } else {
                    if e.box > 0 {
                        // a struct came as its bytes
                        mut v = graph_box(p + at, n)
                    } else {
                        mut v = i64(msg_new(n))
                        if v == 0 { mut s = graph_fail("not enough memory") }
                        mut s = msg_move(v + 16, p + at, n)
                    }
                    mut at = at + (n + 7) / 8 * 8
                }
            }
            if r == 0 && g_gr_group == 0 {
                if __chan_send(e.came, v) != 1 { mut r = 1 }
            }
            if r == 0 && g_gr_group == 1 {
                let t: msg = msg_new(16)
                if t == 0 { mut s = graph_fail("not enough memory") }
                __mem_store(t + 16, e.count)
                __mem_store(t + 24, v)
                mut e.count = e.count + 1
                // the copies may have finished: the daemon knows it soon
                mut s = __chan_send(e.rd, t)
            }
        }
        mut k = k + 1
    }
}

// --- for web/graph.js ------------------------------------------------------

// Bytes from the daemon came.  Gives how many coroutines have not
// finished.
export fn graph_page_in(data: [u8]) (r: i64) {
    if g_gr_in == 0 {
        mut r = -1
    } else {
        mut r = buf_bytes(g_gr_in, data.ptr, data.len)
        if r == 0 { mut r = graph_fail("not enough memory") }
        mut r = graph_frames()
        mut r = graph_go()
    }
}
