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
//   P   checkpoints: the part is quiet (checkpoint.al)
//   Y   checkpoints: what the part keeps (count 1), or that it is not
//       quiet any more (count 0)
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
//   I   before S, when the daemon keeps checkpoints: count 1 when the part
//       runs on the daemon of the hub, and what it kept at the checkpoint
//       that the graph goes on from, or nothing (checkpoint.al)
//   H   hold the sources, T say what you keep, L let the sources go on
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
//
// The library is this file, with the constants, the records and the
// globals, and the files of lib/graph/, which it imports at its end:
//
//   fail.al      what a node may ask and say (graph_arg, graph_copy,
//                graph_fail), and what a failure in a node does
//   describe.al  the description of a graph, which the function of a
//                graph block gives; graph_begin and graph_run
//   stuck.al     a graph that cannot go on: who waits for what
//   ends.al      values that are more than a word; the end of nodes and
//                edges (graph_ends)
//   spawn.al     spawn: a new coroutine or graph for every value
//   live.al      the live view (--graph-live) and the counters
//                (--graph-stats)
//   group.al     the copies of a node on a host of a group
//   record.al    record and replay (--graph-record, --graph-replay)
//   order.al     copies in the order of the values, and by a key
//   state.al     the state of a node (NAME[N, state])
//   parts.al     nodes that are functions, and the parts: map, filter,
//                reduce, scan, broadcast, merge, concat, split, route
//   joins.al     zip, combine_latest, join, ticks, windows, timeout,
//                debounce
//   yields.al    coroutines that yield as nodes
//   places.al    the places of source and sink: files, the standard
//                streams, TCP and UDP
//   link.al      the link of a part to its daemon: the frames; and what
//                web/graph.js calls
//   checkpoint.al  checkpoints of the whole graph (graph_checkpoint), and
//                a graph that goes on from its last one

import "lib/target.al"
import "lib/buf.al"
import "lib/msg.al"
import "lib/host.al"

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
    rec: i64,           // 1 when sources alone write it, and --graph-record
                        // or --graph-replay is on: graph_recorder or
                        // graph_replayer stands between them and it
    refs: string        // where a value names objects of the store
                        // (lib/store.al): "0b,48o," is the byte and b for
                        // a Ref<T> of a blob, t for a Ref<Tree>, o for a
                        // StoreObj; 0 for an edge without (graph_edge_refs)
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
    misses: i64,        //   those that were done
    mcode: string,      // memo: the name of its code, the id of the program
                        // and the function, for the description: on a
                        // group of hosts the daemon keeps the calls
    mfloats: i64,       //   1 when the code computes with floats
    merr: i64,          //   1 for a function that gives a Result
    needs: string,      // what its host must have, in the words of
                        // lib/host.al ("macos,aarch64,mlx"), or 0
    local: string,      // why it needs here, the machine that starts the
                        // graph ("__os_open in load_rows"), or 0
    mfar: i64,          // memo on another host (lib/graph_store.al): 1
                        // the node that runs F there, whose calls are
                        // kept here; 2 and 3 its nodes here that look a
                        // value up and keep what came (memo is then
                        // their GraphMemoFar); 0 for any other node
    keeps: i64,         // a coroutine of the program that keeps nothing
                        // from one value to the next (the compiler says
                        // so, graph_keeps): 1 + the number of the
                        // parameter whose channel its loop reads; 0 for
                        // any other node
    helper: i64         // ordered: graph_reorder; by F: graph_router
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
    part: i64,          // its GraphPart when the node is a part of the
                        // library, or 0
    st: i64,            // its GraphState when the node has state, or 0
    work: i64           // its GraphWork when its values keep their order
                        // (graph_oworker), or 0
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
let g_gr_memo_run: i64 = 0  //   the one that calls F of such a node on
                            //   another host (graph_memo_run)
let g_gr_memo_mk: i64 = 0   //   and the one that makes the coroutine of a
                            //   node of it here (graph_memo_make)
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

// The files of the library, in the order of what a graph does.
import "lib/graph/fail.al"
import "lib/graph/describe.al"
import "lib/graph/stuck.al"
import "lib/graph/ends.al"
import "lib/graph/spawn.al"
import "lib/graph/live.al"
import "lib/graph/group.al"
import "lib/graph/record.al"
import "lib/graph/order.al"
import "lib/graph/state.al"
import "lib/graph/parts.al"
import "lib/graph/joins.al"
import "lib/graph/yields.al"
import "lib/graph/places.al"
import "lib/graph/link.al"
import "lib/graph/checkpoint.al"
