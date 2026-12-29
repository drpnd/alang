// graph.al: graphs that run on several hosts (a part of dfvmd.al)
//
// A program with a graph of coroutines (lib/graph.al) runs as one part per
// host: a process of this daemon, a process of another daemon, or a page.
// Each part runs the nodes of its host.  The daemon that got the request
// is the hub: it starts the parts, and every edge that has ends on several
// of them goes through it.
//
//   POST /v1/programs/ID/graph     run a graph (the hub)
//   POST /v1/programs/ID/part      run one part of it, for another daemon
//   GET  /v1/graphs/KEY            what a page needs to know to take part
//   GET  /v1/graphs/KEY/program    the program
//   GET  /v1/graphs/KEY            as a WebSocket: take part
//
// A part sends and gets frames (lib/graph.al describes them).  Three more
// kinds say what else a part does, made by the daemon that runs it or by
// the page:
//
//   O   output of the program, X error output
//   Q   the part has ended: count is the status, or 256 and the signal;
//       a page adds the reason as text
//
// The hub keeps, for each edge, a queue of what came and was not passed on
// yet.  A part that writes the edge may have size values in the queue (the
// size of the edge); a part that reads it says how many values it can
// take.  So no host is flooded, and a slow reader slows the writers down.
// When nodes of several parts read one edge, its size is divided among
// them by the number of these nodes, but a part may always have one value
// more than it has nodes: the next one is there when a node is done.
//
// Any failure stops the whole graph: a part that ends too early, a lost
// connection, the time limit, or the client that goes away.
//
// Only the hosts of a group may be lost (nodes @HOST[]/NODE).  Each of
// them is a part of its own, and the hub keeps every value that it gave to
// such a part until the part says that the work on it is done; the results
// come with that word, all at once.  When the part is lost, its values go
// back to the front of the queue, for the others, and what it has sent
// before counts.  The hub tries again and again to reach a lost host; when
// it is back, it gets work like any other.

//
// With a standby the graph goes on when the hub itself is lost, and then
// also hosts outside groups may be lost for a while: standby.al and
// again.al.
//
// Values may name objects of the store (store.al).  The hub knows which
// daemon has which object, keeps the result of a host of a group until
// its objects are on more than that host (replicas.al), and looks up the
// values of a node on a group that says memo before it gives them to a
// host (memo.al).

import "lib/target.al"
import "lib/msg.al"

let g_graphs: *Graph = 0    // the graphs that run, a list through next
let g_group_wait: i64 = 60  // how many seconds a graph waits for a host of
                            // a group that has none left

// === What is to be sent ===
//
// A writer has a buffer, and a coroutine that sends it.
struct Writer {
    fd: i64,            // the socket
    buf: Buf,           // what is to be sent
    wake: i64,          // a channel that wakes the coroutine
    state: i64,         // 1: end when all is sent, 2: end now, 3: it
                        // has ended
    conn: *Http,        // the connection of lib/http.al whose buffer
                        // is sent instead, or 0
    ws: i64,            // 1: the buffer goes as a message of a
                        // WebSocket
    gr: *Graph,         // the graph
    ended: i64,         // a channel that gets 1 when it has ended
    sent: i64,          // how much of the buffer is sent
    secure: i64,        // the record of an encrypted connection
                        // (lib/secure.al), or 0
    part: *Part         // the part that it belongs to, or 0: to the
                        // client
}

// Bytes in a record: their address is i64(&p.field).
struct Id64 { w0: i64, w1: i64, w2: i64, w3: i64, w4: i64, w5: i64, w6: i64, w7: i64 }
struct Key40 { w0: i64, w1: i64, w2: i64, w3: i64, w4: i64 }
struct Fds4 { w0: i64, w1: i64, w2: i64, w3: i64 }

fn writer_new(g: *Graph, p: *Part, fd: i64, c: *Http, ws: i64) (r: *Writer) {
    mut r = __malloc(__size_of(Writer))
    mut r.fd = fd
    mut r.wake = __chan_create(1)
    mut r.conn = c
    mut r.ws = ws
    mut r.gr = g
    mut r.ended = __chan_create(1)
    mut r.part = p
    let e: i64 = buf_init(&r.buf, 16384)
    mut e = part_spawn(g, p, __coro_create(writer_run, r))
}

fn writer_wake(w: *Writer) (r: i64) {
    mut r = __chan_send(w.wake, 1)
}

fn writer_add(w: *Writer, p: i64, n: i64) (r: i64) {
    mut r = buf_bytes(&w.buf, p, n)
    mut r = writer_wake(w)
}

// How many bytes wait.
fn writer_left(w: *Writer) (r: i64) {
    mut r = buf_len(&w.buf) - w.sent
    if w.conn != 0 {
        mut r = r + buf_len(&w.conn.out) - w.conn.sent
    }
    if w.secure != 0 {
        mut r = r + secure_left(w.secure)
    }
}

// The coroutine ends: how is 1 after all is sent, 2 now.
fn writer_end(w: *Writer, how: i64) (r: i64) {
    if w != 0 {
        if w.state < how {
            mut w.state = how
        }
        mut r = writer_wake(w)
    }
    mut r = 0
}

// Send what can be sent at once: 1 when nothing is left, 0 when the rest
// must wait for room, -1 when the connection is broken.
fn writer_push(w: *Writer) (r: i64) {
    let c: *Http = w.conn
    let b: *Buf = &w.buf
    let e: i64 = 1
    mut r = 1
    if c != 0 {
        if buf_len(b) > 0 && w.ws == 1 {
            mut e = ws_put(&c.out, 2, buf_view(b))
            mut e = buf_clear(b)
        }
        mut r = conn_send(c)
    } else {
        let at: i64 = w.sent
        let s: i64 = w.secure
        while at < buf_len(b) && e > 0 {
            if s == 0 {
                mut e = net_send(w.fd, buf_ptr(b) + at, buf_len(b) - at)
            } else {
                mut e = secure_send(s, w.fd, buf_ptr(b) + at, buf_len(b) - at)
            }
            if e > 0 {
                mut at = at + e
            } else if s == 0 {
                mut r = net_again(e) - 1
            } else {
                mut r = e + 1
            }
        }
        if s != 0 && r == 1 {
            mut r = secure_push(s, w.fd)
        }
        // what is sent goes when it is most of the buffer
        if at * 2 > buf_len(b) {
            mut e = buf_drop(b, at)
            mut at = 0
        }
        mut w.sent = at
    }
    if r < 0 {
        // whoever reads from the connection sees its end
        mut w.state = 2
    }
}

coro writer_run(w: *Writer) {
    let e: i64 = 0
    let go: i64 = 1
    while go == 1 {
        while writer_left(w) > 0 && w.state < 2 {
            if writer_push(w) == 0 {
                mut e = io_wait_write(w.fd)
            }
            mut e = hub_next(w.gr)
        }
        if w.state > 0 {
            mut go = 0
        } else if __chan_wait_recv(w.wake) == 1 {
            mut e = __chan_recv(w.wake)
        }
    }
    mut w.state = 3
    if w.part != 0 {
        if w.part.kind == 4 {
            // the end of the link to a standby, after the last frame
            mut e = proc_shutdown(w.fd)
        }
    }
    mut e = hub_next(w.gr)
    mut e = __chan_send(w.ended, 1)
    mut e = part_end(w.gr, w.part)
}

fn writer_free(w: *Writer) (r: i64) {
    if w != 0 {
        mut r = buf_free(&w.buf)
        mut r = __chan_free(w.wake)
        mut r = __chan_free(w.ended)
        mut r = __release(w, __size_of(Writer))
    }
    mut r = 0
}

// === Graphs ===
//
// The record of a graph.  The fields from standby on are for a graph with
// a standby (standby.al and again.al); deps to edge_again are for groups.
struct Graph {
    run: *Run,          // its run (the table g_runs)
    next: *Graph,       // the next graph
    client: *Http,      // the connection of the client
    coros: i64,         // how many coroutines work for it
    nparts: i64,        // how many parts
    parts: *Part,       // the parts, 32 of them (hub_part)
    nedges: i64,        // how many edges
    edges: *Edge,       // the edges (edge_of)
    cells: *Cell,       // the cells: what part i does on edge e
                        // (hub_cell)
    state: i64,         // 0 the parts start, 1 it runs, 2 it is over
    why: i64,           // why it failed, a text, 0: it did not
    why_hosts: i64,     // the hosts of the part that failed, 0: none
    desc: Buf,          // the description of the graph, as the program
                        // gave it
    nended: i64,        // how many parts have ended
    args: i64,          // the arguments (a block of run_args)
    seconds: i64,       // the seconds that it may take
    writer: *Writer,    // the writer to the client
    only_part: i64,     // 1 when this is only a part, for another
                        // daemon: every frame goes there
    id: Id64,           // the id of the program
    timer: i64,         // the process of the timer
    timer_fd: i64,      // its socket pair
    timer_runs: i64,    // 1 while the coroutine of the timer runs
    wake: i64,          // a channel that wakes the coroutine of the
                        // client
    spare1: i64,
    looked: i64,        // 1 while somebody looks whether the client is
                        // still there
    time_over: i64,     // 1 when its time was over
    deps: *Dep,         // what nodes on groups do
                        // (hub_dep)
    ndeps: i64,         // how many
    groups_wake: i64,   // a channel that wakes hub_groups
    edge_busy: i64,     // 1 while hub_edge works
    edge_again: i64,    // how many edges it has to look at again
    standby: i64,       // standby.al: 1: it has a standby, or may get
                        // one
    key: Key40,         // its key, 32 digits and a zero byte
    standbys: *Standby, // the daemons that may be its standby, up to 8
    nstandbys: i64,     // how many
    standby_no: i64,    // the number of the one that is tried or
                        // follows
    standby_part: *Part, // the link to it, a part of the kind 4
    standby_state: i64, // 0 there is none, 1 it is called, 2 it has
                        // been sent the state, 3 it follows
    event: i64,         // the number of the last event
    event_had: i64,     // of the last one that the standby has
    in_event: i64,      // 1 while the steps of an event are done
    follows: i64,       // 1: this daemon only follows
    lines: Buf,         // the last lines for the client
    lines_gone: i64,    // how many lines before them are gone
    lines_bytes: i64,   // how many bytes
    lines_sent: i64,    // how far the client was sent them
    lines_may: i64,     // how far it may be, counted from the first
                        // line
    marks: Buf,         // up to where events go, 24 bytes each: the
                        // event, 0 for the lines or 1 + the number of
                        // a page, the position there
    marks_done: i64,    // how many bytes of it are done
    client_part: *Part, // the client, or 0
    client_away: i64,   // since when it is away
    record_bytes: i64,  // again.al: how many bytes all records take
    record_most: i64,   // how many they may take
    lines_at_event: i64, // the position in the lines at the last event
    last_line: i64,     // 1 when the last line is there
    call_at: i64,       // when to call a standby again
    calls_vain: i64,    // how many were called in vain
    hidden: i64,        // 1: nobody may see more, as the standby may
                        // be the hub by now
    handed_over: i64,   // 1: the standby runs the graph now, not this
                        // daemon
    behind_wake: i64,   // a channel that wakes who waits in hub_behind
    client_coros: i64,  // how many coroutines work for the client and
                        // the link to the standby
    nclients: i64,      // how many clients there are (an old one may
                        // still leave)
    follow: *Follow,    // on a standby: the record of stand_request
    nlines: i64,        // how many lines there were
    started: i64,       // when the graph was started (__clock_ns)
    told_none: i64,     // 1 when the client knows that no standby is
                        // there
    client_told: i64,   // when the client was sent something
    client_done: i64,   // 1 when the client has got all lines, or is
                        // not waited for
    standby_url: i64,   // the address of the standby, a text, or 0
    me: Key40,          // 32 digits and a zero byte by chance, to know
                        // this daemon when it calls itself as a
                        // standby
    taken_over: i64,    // how many times the graph was taken over:
                        // when it was, hosts may be away for a while
                        // also before it has started. Of two daemons
                        // that have the graph, the one with the larger
                        // number goes on with it
    looked_at: i64,     // when stand_look looked the last time
    pages_heard: i64,   // when the pages heard of this daemon
    me_no: i64,         // 1 + the number of this daemon in the list,
                        // or 0 when it does not know it
    ostore: *OStore,    // store.al: what the graph has of the store of
                        // objects, or 0
    direct: i64,        // direct.al: 1 when the request asked for edges
                        // directly between daemons
    dlinks: i64,        // the links of the edges that go so (DLink, 64
    ndlinks: i64,       //   at most), and how many
    droles: i64,        // on a part for another daemon: for each edge
                        // what it is (direct_role), 8 bytes each
    nwait: i64,         // how many parts wait with names of the store
                        // that they swap when the graph has ended well
                        // (the frame N; hub_names)
    named: i64,         // 1 when they have been told to (the frame W)
    replicas: i64,      // replicas.al: on how many daemons the objects of
                        // a result of a group must be before it counts
                        // ("replicas" of the request; 2 without)
    pend: Buf,          // the results that wait for that, on the hub: 24
                        // bytes each, the edge, the part and the number
                        // of the value (pend_look)
    pend_due: i64,      // 1 when pend_look has to look at them
    memo_due: i64,      // memo.al: 1 when memo_look has to look at the
                        // values of nodes that say memo
    after_busy: i64,    // 1 while hub_after does the two
    memos: *HMemo,      // the nodes on groups that say memo
    nmemos: i64,        // how many
    rec_foreign: i64,   // again.al, on a daemon that begins to follow: how
                        // many parts of the records are still to come
                        // from the store of the hub (rec_copier)
    ck_path: i64,       // checkpoint.al: the file of the checkpoints, or 0
    ck_ms: i64,         //   the time between two (ms)
    ck_state: i64,      //   0, 1 the sources hold, 2 T was said
    ck_seq: i64,        //   the number of the last checkpoint
    ck_from: i64,       //   the number of the one the graph went on from
    ck_made: i64,       //   how many were written
    ck_in: *Buf,        //   the checkpoint that the graph goes on from, or 0
    ck_q: *Buf,         //   what the queues held at the last T
    ck_bell: i64,       //   a socket pair that wakes hub_ckpoint
    ck_ring: i64,
    ck_told: i64        //   1 when the client heard that none came
}

// A part.  The fields from again on are for a graph with a standby.
struct Part {
    gr: *Graph,         // the graph
    no: i64,            // its number
    hosts: i64,         // its hosts, a text: "left+right"
    kind: i64,          // 1 a process here, 2 another daemon, 3 a
                        // page; standby.al: 4 the link to the standby,
                        // 5 a client
    proc: i64,          // the process, 0 when there is none
    writer: *Writer,    // the writer of its link, or 0
    streams: i64,       // how many of its streams are open (a process)
    how: i64,           // how it ended (a process; see proc_start)
    bits: i64,          // bits: 1 it has sent its description, 2 it is
                        // ready, 4 its nodes have finished, 8 it has
                        // ended, 16 a page has joined, 32 it is lost,
                        // 64 for good, 128 it waits with names of the
                        // store to swap (hub_names); a client: 0 it is
                        // there, 1 it has been sent all, 2 it is gone or
                        // another connection has come for it
    key: Key40,         // a page: its key, 32 digits and a zero byte
    ip: NetIp,          // a daemon: its address
    port: i64,          // its port
    token: i64,         // its token
    token_len: i64,     // the length
    url: i64,           // its address as a text
    got: Buf,           // what comes from the link
    fds: Fds4,          // the sockets of the pairs: the link, the
                        // output, the error output and the end (two
                        // pairs of lib/proc.al)
    sock: i64,          // the socket of another daemon; a client: its
                        // connection
    secure: i64,        // the encrypted connection on it
                        // (lib/secure.al)
    link: *Link,        // its link
    page_link: *Link,   // a page: its link
    group: i64,         // the group that it belongs to (the number of
                        // the first part of the group, from 1), or 0
    name: i64,          // its name for the client: "workers[1]", or
                        // its hosts
    coros: i64,         // how many coroutines work for it
    retry_at: i64,      // when to try again; a client: a channel that
                        // wakes its coroutine in serve
    lost_times: i64,    // how often it was lost in a row
    ready_since: i64,   // since when it is ready (__clock_ns)
    why_lost: i64,      // why it was lost, a text, or 0
    none_since: i64,    // the first part of a group: since when no
                        // host of it is ready; a part that starts
                        // again (again.al): since when it is not
    ov_name: i64,       // a node of an overlay network (net.al): its
                        // name, a string; 0 for a daemon with a token
    again: i64,         // again.al: 1 there is a record; 2 it was too
                        // long; 3 a page that can go on where it was
                        // (standby.al); 0 none of this
    frames: Buf,        // a page outside a group: the frames for it
                        // that it may not have yet
    frames_gone: i64,   // how many bytes went before them
    frames_sent: i64,   // how far it was sent them
    frames_may: i64,    // how far it may be
    came: i64,          // how many bytes came from it
    came_known: i64,    // how many it knows of
    away: i64,          // 1 when it is away
    away_since: i64,    // since when
    agreed: i64,        // 1 when the page and the hub have said to
                        // each other how far they are
    echo_out: *Echo,    // again.al: what is known of its output
    echo_err: *Echo,    // of its error output
    started_once: i64,  // 1 when it has started once
    running: i64,       // 1 while its nodes run (the frame S was sent)
    same_order: i64,    // 1 when everything comes again in the same
                        // order
    record_bytes: i64,  // how many bytes the record takes, about
    ov_relay: i64,      // 1 when its node of the overlay network is
                        // reached through the relay at url (relay.al)
    pos_at_event: i64,  // a page: the position at the last event
    known_when_lost: i64, // how many values and lines were known when it
                        // was lost
    lost_since: i64,    // how often it was lost since then and no more
                        // was known
    cpu: i64,           // the processor of its machine, a text as
                        // store_processor gives it, or 0 when it is not
                        // known: a part of the key of a call (memo.al)
    npend: i64,         // a host of a group: how many of its results wait
                        // until their objects are on more daemons
                        // (replicas.al)
    unprot: i64,        // 1 when the client was told that its results
                        // have fewer copies than asked
    needs: i64,         // what its nodes need, a text of the words of
                        // lib/host.al, or 0 (needs.al)
    ck_go: i64,         // checkpoint.al: 1 when it was told I and S
    ck_quiet: i64,      //   1 when its last frame was P
    ck_said: i64,       //   its answer to T: 1 what it keeps, 2 not
                        //   quiet, 3 it does not take part
    ck_blob: *Buf       //   what it keeps
}

// An edge.
struct Edge {
    name: i64,          // its name
    msgs: i64,          // 1 for messages
    size: i64,          // its size
    queue: Buf,         // the queue. A value is 8 bytes, the number of
                        // the part it came from << 32 | the length of
                        // a message, and then 8 bytes, or the bytes of
                        // the message and zeros up to a multiple of 8
    gone: i64,          // how much of the queue has gone
    count: i64,         // how many values are in it
    hub: i64,           // 1 when it goes over the hub
    last: i64,          // the part that got the last value
    nvalues: i64,       // how many values went over it
    nbytes: i64,        // how many bytes
    unread: i64,        // 1 when the writers know that nobody reads
    ended: i64,         // 1 when it has ended: the readers know that
                        // no more comes
    group: i64,         // 1 when nodes on a group write it, 2 when
                        // their work waits until there is room in the
                        // queue
    again: i64,         // 1 when hub_edge has to look at it again
    direct: i64,        // 1 + the number of its link when it goes
                        // directly between two daemons (direct.al)
    refs: i64,          // where a value names objects of the store, from
                        // the description: 16 bytes each, the byte in the
                        // value and what stands there ('b' a Ref<T> of a
                        // blob, 't' a Ref<Tree>, 'o' a StoreObj)
    nrefs: i64,         // how many
    memo: i64           // 1 + the number of the node on a group that
                        // reads it and says memo (g.memos), or 0
}

// A cell: what a part does on an edge.  The fields from send_all on are
// for a graph with a standby (again.al).
struct Cell {
    writes: i64,        // the part writes the edge: 1 it may, 2 it has
                        // finished, 3 it would, but this host of a
                        // group is not there
    reads: i64,         // the part reads the edge: 1 it does, 2 its
                        // nodes have finished and values may come
                        // back, 3 nothing comes back any more, 4 it
                        // knows that no more values come, 5 it would,
                        // but is not there
    can_take: i64,      // how many values it can take
    may_send: i64,      // how many values it may send
    unsaid: i64,        // how many of its values left the queue, and
                        // it does not know yet
    untaken: i64,       // how many values it may have that its nodes
                        // have not taken
    readers: i64,       // how many of its nodes read the edge
    work: i64,          // a part of a group: the values that it works
                        // on, a list of messages (lib/msg.al): WK_...
    work_last: i64,     // the last one
    work_no: i64,       // the number of the next one
    send_all: i64,      // again.al: how many values the part may send
                        // in all
    k: i64,             // 0, or 1 + how many had come from it when
                        // nobody read the edge any more (K)
    echo_sent: *Echo,   // what is known of the values that it sent
    echo_back: *Echo,   // of those that it gave back
    got: Buf,           // the last values that it got, as in the frame
                        // D: those that are not in the store yet
    ngot: i64,          // how many it got in all
    got_since: i64,     // how much of that it has got since it started
                        // the last time
    got_values: i64,    // how many values
    bits: i64,          // since it started the last time: 1 it knows
                        // K, 2 it knows E, 4 it has said K
    told_may: i64,      // how many values it was told that it may
                        // send, since it started the last time
    segs: Buf,          // the values that it got before those of got:
                        // parts of its record in the store of this
                        // daemon, REC_ENTRY bytes each (again.al, "The
                        // record in the store")
    seg_bytes: i64,     // the bytes of the values in them
    seg_values: i64     // how many values
}

// A value that a part of a group works on: a message (lib/msg.al) in
// the list of its cell, with these words.
const WK_NEXT = 16      // the next one of the list, or 0
const WK_PEND = 24      // 0, or its results, which wait until their
                        // objects are on more daemons (replicas.al): a
                        // message with the count of the frame V and its
                        // payload
const WK_TIME = 32      // when the value was given out (__clock_ns)
const WK_NO = 40        // the number of the value
const WK_HEAD = 48      // the word in front of it in the queue: its
                        // length, the part it came from << 32, how often
                        // a host that had it was lost << 40, Q_LOOKED
const WK_VALUE = 56     // the value as in the queue

const Q_LOST = 65535    // the most that a value counts lost hosts
const Q_LOOKED = 72057594037927936  // 1 << 56 in the word in front of a
                        // value: the hub has looked it up for a node that
                        // says memo, and it was not done before

// What a node on a group does.
struct Dep {
    group: i64,         // the group
    writes: i64,        // an edge that the node writes (-1: the entry
                        // is for the one it reads alone)
    reads: i64          // the edge that it reads
}

fn hub_cell(g: *Graph, e: i64, i: i64) (r: *Cell) {
    mut r = &g.cells[e * 32 + i]
}

fn edge_of(g: *Graph, e: i64) (r: *Edge) {
    mut r = &g.edges[e]
}

fn hub_part(g: *Graph, i: i64) (r: *Part) {
    mut r = &g.parts[i]
}

fn hub_wake(g: *Graph) (r: i64) {
    mut r = __chan_send(g.wake, 1)
}

// A coroutine of the graph g has ended.
fn hub_less(g: *Graph) (r: i64) {
    mut g.coros = g.coros - 1
    mut r = hub_wake(g)
}

// Start the coroutine c for the graph g.
fn hub_spawn(g: *Graph, c: i64) (r: i64) {
    mut g.coros = g.coros + 1
    mut r = spawn(g_q, c)
}

// Start the coroutine c for the part p of the graph g, or for the client
// (p is 0); it calls part_end at its end.
fn part_spawn(g: *Graph, p: *Part, c: i64) (r: i64) {
    if p != 0 {
        mut p.coros = p.coros + 1
        if p.kind > 3 {
            // not for the graph itself (standby.al)
            mut g.client_coros = g.client_coros + 1
        }
    }
    mut r = hub_spawn(g, c)
}
fn part_end(g: *Graph, p: *Part) (r: i64) {
    if p != 0 {
        mut p.coros = p.coros - 1
        if p.kind > 3 {
            mut g.client_coros = g.client_coros - 1
        }
        if p.kind == 5 {
            mut r = __chan_send(p.retry_at, 1)
        }
        mut r = hub_look(g)
    }
    mut r = hub_less(g)
}

// Wake hub_groups.
fn hub_look(g: *Graph) (r: i64) {
    mut r = 0
    if g.groups_wake != 0 {
        mut r = __chan_send(g.groups_wake, 1)
    }
}

// === Lines for the client ===

fn hub_line(g: *Graph, b: *Buf) (r: i64) {
    let c: *Http = g.client
    mut r = buf_byte(b, '\n')
    if g.standby == 1 {
        mut r = lines_add(g, b)
    } else {
        mut r = http_chunk(c, buf_view(b))
        mut r = writer_wake(g.writer)
    }
}

// The buffer in which a line is made.  A graph with a standby has a
// connection without a socket for that.
fn hub_scratch(g: *Graph) (r: *Buf) {
    mut r = http_scratch(g.client)
}

// {"host":NAME, and the rest of the line follows
fn hub_host(g: *Graph, p: *Part) (r: *Buf) {
    mut r = hub_scratch(g)
    let e: i64 = buf_clear(r)
    mut e = buf_str(r, "{\"host\":")
    mut e = json_put_cstr(r, p.name)
}

// Output of the part p: which is 79 or 88.
fn hub_text(g: *Graph, p: *Part, which: i64, s: [u8]) (r: i64) {
    let b = hub_host(g, p)
    let whole: i64 = utf8_whole(s)
    let name: string = "out"
    if which == 'X' {
        mut name = "err"
    }
    mut r = buf_str(b, ",\"")
    mut r = buf_str(b, name)
    if whole == s.len {
        mut r = buf_str(b, "\":")
        mut r = json_put_str(b, s)
    } else {
        mut r = buf_str(b, "64\":\"")
        mut r = ws_base64(b, s)
        mut r = buf_byte(b, '"')
    }
    mut r = buf_byte(b, '}')
    mut r = hub_line(g, b)
}

// {"host":NAME,"KEY":VALUE}
fn hub_event(g: *Graph, p: *Part, key: string, v: i64) (r: i64) {
    if g.only_part == 0 {
        let b = hub_host(g, p)
        mut r = put_num(b, 0, key, v)
        mut r = buf_byte(b, '}')
        mut r = hub_line(g, b)
    }
    mut r = 0
}

// === The end of a graph ===

// Everything that still works for the part q is stopped.  text is for a
// page: why; good is 1 when all went well, 2 when the graph goes on
// without this host of a group.
fn part_stop(q: *Part, good: i64, host: i64, text: string) (r: i64) {
    mut r = 0
    if q.proc > 0 {
        mut r = proc_stop(q.proc)
    }
    if q.writer != 0 {
        mut r = writer_end(q.writer, 2)
        if q.kind == 3 && q.writer.conn != 0 {
            mut r = page_bye(q.writer.conn, q.page_link, good, host, text)
        }
    }
    if q.kind == 2 && q.sock > 0 {
        // this also ends a connection that is not there yet
        mut r = proc_shutdown(q.sock)
    }
}

// The graph is over: why is a text, 0 when all went well, and p the part
// that failed, or 0.  Everything that still works for it is stopped.
fn hub_over(g: *Graph, why: string, p: *Part) (r: i64) {
    let host: i64 = 0
    if p != 0 {
        mut host = p.name
    }
    mut r = hub_over_at(g, why, host)
}
fn hub_over_at(g: *Graph, why: string, host: i64) (r: i64) {
    let i: i64 = 0
    let top: i64 = over_begin(g, why, host)
    mut r = 0
    if g.state < 2 {
        let good: i64 = i64(why == 0)
        mut g.state = 2
        // a graph that has ended well needs its checkpoint no more
        mut r = hub_ck_end(g, good)
        // a fetch that waits for the hub goes on (store.al)
        mut r = obj_over(g)
        if why != 0 {
            // copies: the texts may belong to a buffer
            mut g.why = cat(why, 0, 0)
            if host != 0 {
                mut g.why_hosts = cat(host, 0, 0)
            }
        }
        if g.handed_over == 1 {
            // only here: pages go to the other daemon
            mut good = 2
        }
        while i < g.nparts {
            mut r = part_stop(hub_part(g, i), good, g.why_hosts, g.why)
            mut i = i + 1
        }
        mut r = hub_look(g)
        if g.timer > 0 {
            mut r = proc_stop(g.timer)
        }
        mut r = hub_wake(g)
        mut r = hub_next(g)
    }
    mut r = event_end(g, top)
}

// The end as an event for the standby.
fn over_begin(g: *Graph, why: string, host: i64) (r: i64) {
    let b: i64 = __alloca(32)
    let e: i64 = 0
    mut r = 0
    if g.standby == 1 {
        mut e = buf_init(b, 256)
        if why != 0 { mut e = buf_str(b, why) }
        mut e = buf_byte(b, 0)
        if host != 0 { mut e = buf_str(b, host) }
        mut e = buf_byte(b, 0)
        mut r = event_begin(g, 'O', 0, g.time_over, buf_view(b))
        mut e = buf_free(b)
    }
}

// The part p is not there any more, for the reason "A B C": a lost host
// of a group, or the end of the graph.  With forever 1 nobody needs to try
// it again.
fn hub_fail(p: *Part, forever: i64, a: string, b: string, c: string) (r: i64) {
    let s: i64 = cat(a, b, c)
    mut r = part_lost(p, s, forever)
    mut r = cat_free(s)
}

// The part p has done its work: after the last one the graph is over.
fn part_over(p: *Part) (r: i64) {
    let g: *Graph = p.gr
    mut r = 0
    if (p.bits & 8) == 0 {
        if (p.bits & 128) != 0 {
            mut g.nwait = g.nwait - 1
        }
        mut p.bits = p.bits | 8
        mut g.nended = g.nended + 1
        // its daemon takes no copy for the hub any more (replicas.al)
        mut r = hold_lost(g, p, 0)
        if g.nended == g.nparts {
            mut r = hub_over(g, 0, 0)
        } else {
            mut r = hub_names(g)
        }
    }
}

// A part whose graph has a sink("store:NAME") (lib/graph_store.al) does
// not end when its nodes have finished: it says N and waits, with the
// objects that its sinks made.  When every other part has ended well, the
// graph has ended well but for the names: the parts that wait get the word
// W, swap their names, each in the store of the daemon that runs it, and
// end.  A graph that fails or is stopped before stops them, and no name
// has changed.
fn hub_names(g: *Graph) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if g.nwait > 0 && g.named == 0 && g.state < 2 && g.nended + g.nwait == g.nparts {
        mut g.named = 1
        while i < g.nparts {
            let p: *Part = hub_part(g, i)
            if (p.bits & 136) == 128 {
                mut r = hub_send(g, i, 'W', 0, 0)
            }
            mut i = i + 1
        }
    }
}

fn part_lost(p: *Part, why: string, forever: i64) (r: i64) {
    let g: *Graph = p.gr
    let bits: i64 = p.bits
    let keeps: i64 = p.again
    let e: i64 = 0
    let top: i64 = 0
    let moved: i64 = 0
    let often: i64 = 0
    mut r = 0
    if p.kind == 4 {
        mut r = stand_lost(p, why)
    } else {
        mut top = event_begin(g, 'L', p, forever, view([u8], why, buf_cstr_len(why) + 1))
        if g.state < 2 && (bits & 40) == 0 {
            if p.group == 0 {
                if keeps == 1 && g.state + g.taken_over > 0 && forever == 0 {
                    mut r = part_gone(p, why)
                } else if keeps == 2 {
                    let s: i64 = cat(why, "; ", again_long())
                    mut r = hub_over(g, s, p)
                    mut r = cat_free(s)
                } else {
                    mut r = hub_over(g, why, p)
                }
            } else if (bits & 4) != 0 && p.npend == 0 {
                // its work was done
                mut r = part_stop(p, 1, 0, 0)
                mut r = part_over(p)
            } else {
                // (also a host whose nodes have finished while results
                // of it wait for their copies: it is gone with their
                // objects, replicas.al)
                mut p.bits = (bits & (-5)) | 32 | (forever * 64)
                while e < g.nedges {
                    let cell: *Cell = hub_cell(g, e, p.no)
                    if cell.writes > 0 {
                        mut cell.writes = 3
                    }
                    if cell.reads > 0 {
                        mut r = hub_back(g, e, p.no, 1)
                        mut moved = moved + (r & 4294967295)
                        if (r >> 32) > often {
                            mut often = r >> 32
                        }
                        mut cell.reads = 5
                    }
                    mut cell.can_take = 0
                    mut cell.may_send = 0
                    mut cell.unsaid = 0
                    mut cell.untaken = 0
                    mut cell.readers = 0
                    mut cell.work_no = 0
                    mut e = e + 1
                }
                mut r = hold_lost(g, p, 1)
                mut r = part_miss(p, why, moved)
                if often >= 5 {
                    mut r = hub_over(g, "one value was on 5 hosts that were lost: the work on it may be the reason", p)
                }
                mut r = hub_edges_of(g, p)
                mut r = hub_spare(g)
                mut r = hub_look(g)
            }
        }
        mut r = event_end(g, top)
    }
}

// The lost part p will be tried again: say so, stop what is left of it, and
// note when.  moved is how many of its values are for others now, or -1.
fn part_miss(p: *Part, why: string, moved: i64) (r: i64) {
    let g: *Graph = p.gr
    if p.why_lost != 0 {
        mut r = cat_free(p.why_lost)
    }
    mut p.why_lost = cat(why, 0, 0)
    if g.follows == 0 {
        mut r = say("graph ")
        mut r = say_num(g.run.no)
        mut r = say(": ")
        mut r = say(p.name)
        mut r = say(" is lost: ")
        mut r = say(why)
        mut r = say("\n")
    }
    let b = hub_host(g, p)
    mut r = buf_str(b, ",\"lost\":")
    mut r = json_put_cstr(b, why)
    if moved >= 0 {
        mut r = put_num(b, 0, "moved", moved)
    }
    mut r = buf_byte(b, '}')
    mut r = hub_line(g, b)
    mut r = part_stop(p, 2, 0, why)
    // 1, 2, 4, ... 30 seconds, but several times in the time that it has
    // (--wait); from 1 again when it was there for a while
    let now: i64 = __clock_ns()
    if p.ready_since != 0 && now - p.ready_since > 30000000000 {
        mut p.lost_times = 0
    }
    let wait: i64 = 1 << p.lost_times
    if wait >= 30 {
        mut wait = 30
    } else {
        mut p.lost_times = p.lost_times + 1
    }
    if wait * 4 > g_group_wait {
        mut wait = g_group_wait / 4 + 1
    }
    mut p.ready_since = 0
    mut p.retry_at = now + wait * 1000000000
    mut r = 0
}

// The part p is not there any more but can start again: a host of a group,
// or one with a record (again.al).
fn part_gone(p: *Part, why: string) (r: i64) {
    let g: *Graph = p.gr
    if p.again == 1 {
        mut p.bits = p.bits | 32
        mut r = hold_lost(g, p, 1)
        if p.running == 1 {
            // its nodes ran: did they get further than the last time?
            mut p.lost_since = p.lost_since + 1
            if again_new(g, p) == 1 {
                mut p.lost_times = 0
                mut p.lost_since = 0
            }
        }
        mut r = part_miss(p, why, -1)
        mut r = again_lost(g, p)
        if p.lost_since >= 5 {
            mut r = hub_over(g, why, p)
        }
        mut r = hub_look(g)
    } else {
        mut r = part_lost(p, why, 0)
    }
}

// The lost part p starts from its beginning.
fn part_reset(p: *Part) (r: i64) {
    let g: *Graph = p.gr
    let top: i64 = event_begin(g, 'B', p, 0, view([u8], "", 0))
    mut p.bits = 0
    mut r = event_end(g, top)
}

// The part p has ended with the status k; text is what a page says.
fn hub_ended(g: *Graph, p: *Part, k: i64, text: [u8]) (r: i64) {
    let bits: i64 = p.bits
    let b: i64 = __alloca(32)
    let n: i64 = 0
    let again: i64 = p.group    // it may be lost
    mut r = 0
    if p.again == 1 {
        mut again = g.state + g.taken_over
        if again > 0 && (k == 257 || k == 258 || k == 265 || k == 271) {
            // its output comes again
        } else {
            let good: i64 = 0
            if k == 0 && (bits & 4) != 0 {
                mut good = 1
            }
            mut r = again_tail(g, p, 'O', good)
            mut r = again_tail(g, p, 'X', good)
        }
    }
    if (bits & 8) == 0 && g.state < 2 {
        if k == 0 && (bits & 4) != 0 {
            mut r = hub_event(g, p, "status", 0)
            mut r = writer_end(p.writer, 2)
            mut r = part_over(p)
        } else {
            // SIGHUP, SIGINT, SIGKILL and SIGTERM come from outside: the
            // machine goes down, or has too little memory
            if again != 0 && (k == 257 || k == 258 || k == 265 || k == 271) {
                mut r = buf_init(b, 32)
                mut r = buf_str(b, "ended by signal ")
                mut r = buf_num(b, k - 256)
                mut r = buf_byte(b, 0)
                mut r = part_lost(p, buf_ptr(b), 0)
                mut r = buf_free(b)
            } else if p.group != 0 && k == 127 && (bits & 1) == 0 && text.len == 0 {
                mut r = part_lost(p, "the program cannot start", 1)
            } else {
                mut r = buf_init(b, 256)
                if k < 256 {
                    mut r = hub_event(g, p, "status", k)
                    if text.len > 0 {
                        mut n = text.len
                        if n > 2000 {
                            mut n = 2000
                        }
                        mut r = buf_add(b, text[..n])
                    } else if k == 127 && (bits & 1) == 0 {
                        mut r = buf_str(b, "the program cannot start")
                    } else {
                        mut r = buf_str(b, "ended with status ")
                        mut r = buf_num(b, k)
                        mut r = buf_str(b, " before the graph was done")
                    }
                } else {
                    mut r = hub_event(g, p, "signal", k - 256)
                    if k == 256 + 14 {
                        mut g.time_over = 1
                        mut r = buf_str(b, "the time is over")
                    } else {
                        mut r = buf_str(b, "ended by signal ")
                        mut r = buf_num(b, k - 256)
                    }
                }
                mut r = buf_byte(b, 0)
                mut r = hub_over(g, buf_ptr(b), p)
                mut r = buf_free(b)
            }
        }
    }
    mut r = 0
}

// === Edges ===

// The header of a frame, at the end of the buffer b.
fn hub_head(b: *Buf, kind: i64, e: i64, count: i64, len: i64) (r: i64) {
    let h: i64 = __alloca(16)
    __mem_store(h, len | (kind << 32) | (e << 48))
    __mem_store(h + 8, count)
    mut r = buf_bytes(b, h, 16)
}

// The buffer for frames to the part p: that of its writer, or the one of a
// page that can go on where it was (standby.al).  When there is no
// writer, as for a graph that only follows another daemon, they go nowhere.
let g_sink: *Buf = 0
fn part_out(p: *Part) (r: *Buf) {
    let w: *Writer = p.writer
    let e: i64 = 0
    if p.again == 3 {
        mut r = &p.frames
    } else {
        mut r = &w.buf
        if w == 0 {
            if g_sink == 0 {
                mut g_sink = make(Buf)
                mut e = buf_init(g_sink, 4096)
            }
            mut e = buf_clear(g_sink)
            mut r = g_sink
        }
    }
}

// Something new is in it.  (For such a page event_end looks after that.)
fn part_wake(p: *Part) (r: i64) {
    mut r = 0
    if p.again != 3 && p.writer != 0 {
        mut r = writer_wake(p.writer)
    }
}

// A frame without a payload for part i.
fn hub_send(g: *Graph, i: i64, kind: i64, e: i64, count: i64) (r: i64) {
    let p: *Part = hub_part(g, i)
    if p.again == 1 {
        mut r = again_send(g, p, kind, e, count)
    } else {
        mut r = hub_head(part_out(p), kind, e, count, 0)
        mut r = part_wake(p)
    }
}

// Take the first value out of the queue of the edge x into the buffer b:
// it left the queue for good, so its writer may send one more.
fn hub_pop(g: *Graph, e: i64, b: *Buf) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let q: *Buf = &x.queue
    let at: i64 = x.gone
    let h: i64 = __mem_load(buf_ptr(q) + at)
    let len: i64 = 8
    let from: i64 = (h >> 32) & 255
    if x.msgs == 1 {
        mut len = ((h & 4294967295) + 7) / 8 * 8
        let n: i64 = __alloca(16)
        __mem_store(n, h & 4294967295)
        if b != 0 {
            mut r = buf_bytes(b, n, 8)
        }
    }
    if b != 0 {
        mut r = buf_bytes(b, buf_ptr(q) + at + 8, len)
        mut x.nvalues = x.nvalues + 1
        mut x.nbytes = x.nbytes + len
    }
    mut at = at + 8 + len
    mut x.count = x.count - 1
    if at * 2 > buf_len(q) {
        mut r = buf_drop(q, at)
        mut at = 0
    }
    mut x.gone = at
    // 255: it came from a group, or back from a reader, and its writer had this already
    if from < 32 {
        let cell: *Cell = hub_cell(g, e, from)
        mut cell.unsaid = cell.unsaid + 1
    }
    mut r = 0
}

// Values for part i: n of them, or what makes a frame of about 256 KiB.
fn hub_pass(g: *Graph, e: i64, i: i64, n: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, i)
    let p: *Part = hub_part(g, i)
    let group: i64 = p.group
    let again: i64 = 0
    let b: *Buf = 0
    let k: i64 = 0
    if p.again == 1 {
        // into its record, and from there to the part
        mut again = 1
        mut b = &cell.got
        mut r = again_buf(b)
    } else {
        mut b = part_out(p)
    }
    // the daemon of the part hears first who has the objects that the
    // values name (replicas.al)
    if x.nrefs > 0 {
        mut r = hold_hints(g, e, p, n)
    }
    let from: i64 = buf_len(b)
    if again == 0 {
        mut r = hub_head(b, 'D', e, 0, 0)
    }
    while k < n && buf_len(b) - from < 262144 {
        if group != 0 {
            mut r = hub_keep(x, cell)
        }
        mut r = hub_pop(g, e, b)
        mut k = k + 1
    }
    mut cell.can_take = cell.can_take - k
    mut x.last = i
    if again == 0 {
        let h: i64 = buf_ptr(b) + from
        __mem_store(h, (buf_len(b) - from - 16) | ('D' << 32) | (e << 48))
        __mem_store(h + 8, k)
        mut r = part_wake(p)
    } else {
        mut cell.ngot = cell.ngot + k
        mut r = again_more(g, p, buf_len(b) - from)
        mut r = again_feed(g, p, e)
        // what is in memory of the record goes to the store, a part of
        // REC_SEG bytes
        if buf_len(&cell.got) >= REC_SEG {
            mut r = again_seal(g, p, e)
        }
    }
    mut r = k
}

// Keep a copy of the first value in the queue of the edge x, which goes
// to a part of a group, the one of the cell.
fn hub_keep(x: *Edge, cell: *Cell) (r: i64) {
    let a: i64 = buf_ptr(&x.queue) + x.gone
    let h: i64 = __mem_load(a)
    let len: i64 = 8
    if x.msgs == 1 {
        mut len = ((h & 4294967295) + 7) / 8 * 8
    }
    let m: msg = msg_new(WK_VALUE - 16 + len)
    __mem_store(m + WK_NEXT, 0)
    __mem_store(m + WK_PEND, 0)
    __mem_store(m + WK_TIME, __clock_ns())
    __mem_store(m + WK_NO, cell.work_no)
    __mem_store(m + WK_HEAD, h)
    mut r = msg_move(m + WK_VALUE, a + 8, len)
    mut cell.work_no = cell.work_no + 1
    if cell.work == 0 {
        mut cell.work = i64(m)
    } else {
        __mem_store(cell.work_last + WK_NEXT, m)
    }
    mut cell.work_last = i64(m)
}

// The values on which the part i works go back to the front of the queue
// of the edge e, and lost (1 or 0) is added to the number of hosts that
// were lost with them: how many values | the largest such number << 32.
// A part that only reads no more (lost 0) keeps the values whose results
// wait for their copies (replicas.al): they are done.
fn hub_back(g: *Graph, e: i64, i: i64, lost: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, i)
    let p: *Part = hub_part(g, i)
    let m: i64 = cell.work
    let b: i64 = __alloca(32)
    let k: i64 = 0
    let most: i64 = 0
    let kept: i64 = 0       // the first and the last value that stays
    let kept_last: i64 = 0
    mut r = 0
    if m != 0 {
        mut r = buf_init(b, 4096)
        while m != 0 {
            let h: i64 = __mem_load(m + WK_HEAD)
            let n: i64 = ((h >> 40) & Q_LOST) + lost
            let next: i64 = __mem_load(m + WK_NEXT)
            let pend: i64 = __mem_load(m + WK_PEND)
            if pend != 0 && lost == 0 {
                __mem_store(m + WK_NEXT, 0)
                if kept == 0 {
                    mut kept = m
                } else {
                    __mem_store(kept_last + WK_NEXT, m)
                }
                mut kept_last = m
            } else {
                if pend != 0 {
                    mut r = msg_free(pend)
                    mut p.npend = p.npend - 1
                }
                if n > most {
                    mut most = n
                }
                if n > Q_LOST {
                    mut n = Q_LOST
                }
                __mem_store(m + WK_HEAD, (h & 4294967295) | (255 << 32) | (n << 40) | (h & Q_LOOKED))
                mut r = buf_bytes(b, m + WK_HEAD, msg_len(m) - (WK_HEAD - 16))
                mut x.nbytes = x.nbytes - (msg_len(m) - (WK_VALUE - 16))
                mut r = msg_free(m)
                mut k = k + 1
            }
            mut m = next
        }
        let q: [u8] = buf_view(&x.queue)
        mut r = buf_add(b, q[x.gone..])
        mut r = buf_free(&x.queue)
        mut r = buf_copy(i64(&x.queue), i64(b), 24)
        mut x.gone = 0
        mut x.count = x.count + k
        mut x.nvalues = x.nvalues - k
        mut cell.work = kept
        mut cell.work_last = kept_last
        mut r = k | (most << 32)
    }
}

// The value of the item m of the work of the part p on the edge e goes
// back to the front of the queue alone: the host that did it is gone with
// the objects of its results, before another daemon had a copy of them
// (replicas.al).
fn hub_unwork(g: *Graph, p: *Part, e: i64, m: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, p.no)
    let b: i64 = __alloca(32)
    let before: i64 = 0
    let at: i64 = cell.work
    let h: i64 = __mem_load(m + WK_HEAD)
    let n: i64 = ((h >> 40) & Q_LOST) + 1
    let pend: i64 = __mem_load(m + WK_PEND)
    while at != 0 && at != m {
        mut before = at
        mut at = __mem_load(at + WK_NEXT)
    }
    mut r = 0
    if at == m {
        if before == 0 {
            mut cell.work = __mem_load(m + WK_NEXT)
        } else {
            __mem_store(before + WK_NEXT, __mem_load(m + WK_NEXT))
        }
        if cell.work_last == m {
            mut cell.work_last = before
        }
        if pend != 0 {
            mut r = msg_free(pend)
            mut p.npend = p.npend - 1
        }
        __mem_store(m + WK_HEAD, (h & 4294967295) | (255 << 32) | (n << 40) | (h & Q_LOOKED))
        mut r = buf_init(b, 4096)
        mut r = buf_bytes(b, m + WK_HEAD, msg_len(m) - (WK_HEAD - 16))
        let q: [u8] = buf_view(&x.queue)
        mut r = buf_add(b, q[x.gone..])
        mut r = buf_free(&x.queue)
        mut r = buf_copy(i64(&x.queue), i64(b), 24)
        mut x.gone = 0
        mut x.count = x.count + 1
        mut x.nvalues = x.nvalues - 1
        mut x.nbytes = x.nbytes - (msg_len(m) - (WK_VALUE - 16))
        mut r = msg_free(m)
        // the part has it no more
        if cell.reads == 1 {
            mut cell.can_take = cell.can_take + 1
        }
        if n >= 5 {
            mut r = hub_over(g, "one value was on 5 hosts that were lost: the work on it may be the reason", p)
        } else if x.unread == 1 {
            mut r = hub_over(g, "this host was lost with the objects of a result before another host had a copy of them, and no host of its group reads the edge any more", p)
        }
        if p.npend == 0 {
            mut r = hub_edges_of(g, p)
        }
        mut r = hub_edge(g, e)
    }
}

// The part p of a group has done the value of the edge e that s names,
// and s has the count results too.  1, or 0 when this is not right.  When
// the results name objects of the store and the graph wants them on more
// than one daemon, they wait at the value until they are (replicas.al):
// the value is done when pend_look says so.
fn hub_commit(g: *Graph, p: *Part, e: i64, s: [u8], count: i64) (r: i64) {
    let cell: *Cell = hub_cell(g, e, p.no)
    let m: i64 = 0
    mut r = 0
    if s.len >= 8 {
        // the value is among the first ones that it has
        mut m = work_find(cell, __mem_load(s.ptr))
    }
    if m != 0 {
        if __mem_load(m + WK_PEND) == 0 && results_fit(g, p, s, count) == 1 {
            mut r = 1
            if g.replicas > 1 && results_refs(g, s, count, 0, -1) == 1 {
                let pend: msg = msg_new(8 + s.len)
                __mem_store(pend + 16, count)
                let v: i64 = msg_move(pend + 24, s.ptr, s.len)
                __mem_store(m + WK_PEND, pend)
                mut p.npend = p.npend + 1
                if g.follows == 0 {
                    mut v = results_refs(g, s, count, 1, hold_store(g, p))
                    mut v = pend_add(g, e, p, __mem_load(s.ptr))
                }
            } else {
                if g.follows == 0 {
                    let v: i64 = results_refs(g, s, count, 1, hold_store(g, p))
                }
                mut r = hub_commit_now(g, p, e, m, s, count)
            }
        }
    }
}

// The value of the item m of the work of the part p on the edge e is
// done, with the count results in s (the payload of its frame V; they
// fit): the results go to their edges, and the value is kept no more.
fn hub_commit_now(g: *Graph, p: *Part, e: i64, m: i64, s: [u8], count: i64) (r: i64) {
    let cell: *Cell = hub_cell(g, e, p.no)
    let before: i64 = 0
    let it: i64 = cell.work
    let at: i64 = 8
    let k: i64 = 0
    let last: i64 = -1
    let v: i64 = 0
    while it != 0 && it != m {
        mut before = it
        mut it = __mem_load(it + WK_NEXT)
    }
    if before == 0 {
        mut cell.work = __mem_load(m + WK_NEXT)
    } else {
        __mem_store(before + WK_NEXT, __mem_load(m + WK_NEXT))
    }
    if cell.work_last == m {
        mut cell.work_last = before
    }
    // a node that says memo: the call is kept (memo.al)
    if edge_of(g, e).memo != 0 && g.follows == 0 {
        mut v = memo_keep(g, p, e, m, s, count)
    }
    mut v = msg_free(m)
    if cell.reads == 1 {
        mut cell.can_take = cell.can_take + 1
    }
    mut r = 1
    while k < count && at + 16 <= s.len {
        let to: i64 = __mem_load(s.ptr + at)
        let x: *Edge = edge_of(g, to)
        let n: i64 = result_len(x, s.ptr + at + 8, s.ptr + s.len)
        if to != last && last >= 0 {
            mut v = hub_edge(g, last)
        }
        mut last = to
        if x.unread == 0 {
            mut v = hub_values(g, to, 255, s[at + 8..at + 8 + n], 1)
        }
        mut at = at + 8 + n
        mut k = k + 1
    }
    if last >= 0 {
        mut v = hub_edge(g, last)
    }
}

// 1 while the group has work to do, or may get some: an edge that its
// nodes read (for e: only those that write the edge e) has not ended.
fn hub_needs(g: *Graph, group: i64, e: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g.ndeps {
        let d: *Dep = &g.deps[i]
        if d.group == group && (d.writes == e || e < 0) {
            let x: *Edge = edge_of(g, d.reads)
            if x.ended + x.unread == 0 {
                mut r = 1
            }
        }
        mut i = i + 1
    }
}

// 1 when there is room for the results of the edge e that nodes of the
// group read.
fn hub_room(g: *Graph, group: i64, e: i64) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while i < g.ndeps {
        let d: *Dep = &g.deps[i]
        if d.group == group && d.reads == e && d.writes >= 0 {
            let x: *Edge = edge_of(g, d.writes)
            if x.count >= x.size && x.unread == 0 {
                mut x.group = 2
                mut r = 0
            }
        }
        mut i = i + 1
    }
}

// hub_edge is to look at the edge e again.
fn hub_again(g: *Graph, e: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    mut r = 0
    if x.again == 0 {
        mut x.again = 1
        mut g.edge_again = g.edge_again + 1
    }
}

// The same for the edges that nodes on groups read when they write the
// edge e (way 8), or that they write when they read it (way 16).
fn hub_again_for(g: *Graph, e: i64, way: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g.ndeps {
        let d: *Dep = &g.deps[i]
        let this: i64 = d.writes
        let other: i64 = d.reads
        if way == 16 {
            mut this = d.reads
            mut other = d.writes
        }
        if this == e && other >= 0 {
            mut r = hub_again(g, other)
        }
        mut i = i + 1
    }
}

// Something is new about the edge e: pass on what can go, and tell its
// ends.
fn hub_edge(g: *Graph, e: i64) (r: i64) {
    let i: i64 = 0
    if g.edge_busy == 1 {
        mut r = hub_again(g, e)
    } else {
        mut g.edge_busy = 1
        mut r = hub_edge_now(g, e)
        while g.edge_again > 0 {
            mut i = 0
            while i < g.nedges {
                let x: *Edge = edge_of(g, i)
                if x.again == 1 {
                    mut x.again = 0
                    mut g.edge_again = g.edge_again - 1
                    mut r = hub_edge_now(g, i)
                }
                mut i = i + 1
            }
        }
        mut g.edge_busy = 0
    }
}

// All edges of the part p.
fn hub_edges_of(g: *Graph, p: *Part) (r: i64) {
    let e: i64 = 0
    mut r = 0
    while e < g.nedges && g.state == 1 {
        let cell: *Cell = hub_cell(g, e, p.no)
        if cell.writes + cell.reads > 0 {
            mut r = hub_edge(g, e)
        }
        mut e = e + 1
    }
}

// The hosts of groups that are not there and have nothing to do any more
// have ended.
fn hub_spare(g: *Graph) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g.nparts && g.state == 1 {
        let p: *Part = hub_part(g, i)
        let bits: i64 = p.bits
        if p.group != 0 && (bits & 8) == 0 && ((bits & 2) == 0 || (bits & 32) != 0) {
            if hub_needs(g, p.group, -1) == 0 {
                mut r = part_stop(p, 1, 0, 0)
                mut r = part_over(p)
            }
        }
        mut i = i + 1
    }
}

fn hub_edge_now(g: *Graph, e: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let parts: i64 = g.nparts
    let i: i64 = 0
    let go: i64 = 1
    let writing: i64 = 0    // parts that still write
    let reading: i64 = 0    // parts that read
    let leaving: i64 = 0    // parts from which values may come back
    let holding: i64 = 0    // parts with values that no node has taken yet
    let working: i64 = 0    // parts of groups with values that are not done
    let away: i64 = 0       // hosts of groups that would read, but are lost
    let cell: *Cell = 0
    let group: i64 = 0
    mut r = 0
    while go == 1 {
        // the readers that can take something, and the next one of them
        // behind the one that got the last value
        let ready: i64 = 0
        let next: i64 = -1
        mut i = 1
        while i <= parts {
            let k: i64 = (x.last + i) % parts
            mut cell = hub_cell(g, e, k)
            if cell.reads == 1 && cell.can_take > 0 {
                mut group = hub_part(g, k).group
                if group != 0 {
                    mut group = 1 - hub_room(g, group, e)
                }
                if group == 0 {
                    mut ready = ready + 1
                    if next < 0 {
                        mut next = k
                    }
                }
            }
            mut i = i + 1
        }
        if x.memo != 0 && x.count > 0 {
            // a node that says memo reads it: a value goes to a host
            // when the hub has looked it up and it was not done before
            // (memo.al)
            if (__mem_load(buf_ptr(&x.queue) + x.gone) & Q_LOOKED) == 0 {
                mut g.memo_due = 1
                mut ready = 0
            }
        }
        if ready == 0 || x.count == 0 {
            mut go = 0
        } else {
            // all of it, or half of its share when others wait, too
            let n: i64 = x.count
            if ready > 1 {
                mut n = (n + ready * 2 - 1) / (ready * 2)
            }
            if n > hub_cell(g, e, next).can_take {
                mut n = hub_cell(g, e, next).can_take
            }
            if x.memo != 0 {
                mut n = 1
            }
            if x.nrefs > 0 && ready > 1 && g.standby == 0 {
                // work near the data: the value goes to a part whose
                // daemon has the objects that it names (replicas.al).
                // Not with a standby, which would not know why.
                let near: i64 = hold_near(g, e)
                if near >= 0 {
                    mut next = near
                }
                mut n = 1
            }
            mut r = hub_pass(g, e, next, n)
        }
    }
    mut i = 0
    while i < parts {
        mut cell = hub_cell(g, e, i)
        let writes: i64 = 0
        if cell.writes == 1 { mut writes = 1 }
        if cell.writes == 3 {
            mut writes = hub_needs(g, hub_part(g, i).group, e)
        }
        if cell.writes > 0 && hub_part(g, i).npend > 0 {
            // results of it wait for their copies (replicas.al)
            mut writes = 1
        }
        mut writing = writing + writes
        if cell.reads == 1 {
            mut reading = reading + 1
            if cell.can_take < cell.untaken { mut holding = holding + 1 }
        }
        if cell.work != 0 { mut working = working + 1 }
        if cell.reads == 2 { mut leaving = leaving + 1 }
        if cell.reads == 5 {
            // it counts while no other host of its group has finished
            // early
            mut group = hub_part(g, i).group
            let k: i64 = 0
            let early: i64 = 0
            while k < parts {
                if hub_part(g, k).group == group && hub_cell(g, e, k).reads == 3 {
                    mut early = 1
                }
                mut k = k + 1
            }
            if early == 0 {
                mut away = away + 1
            }
        }
        mut i = i + 1
    }
    let readers: i64 = reading + away
    // nobody reads it any more: the writers learn it, the values go
    if readers == 0 && x.unread == 0 {
        mut x.unread = 1
        mut r = hub_again_for(g, e, 8)
        mut r = hub_again_for(g, e, 16)
        mut reading = 0
        mut i = 0
        while i < parts {
            if hub_cell(g, e, i).writes == 1 {
                mut r = hub_send(g, i, 'K', e, 0)
            }
            mut i = i + 1
        }
    }
    if readers == 0 {
        while x.count > 0 {
            mut r = hub_pop(g, e, 0)
        }
    }
    // the end: with several readers only when all values are taken, as one
    // may still finish early and leave its values to the others
    if writing == 0 && leaving == 0 && working == 0 && x.count == 0 && (readers == 1 || holding == 0) {
        if x.ended == 0 {
            mut x.ended = 1
            mut r = hub_again_for(g, e, 16)
        }
        mut i = 0
        while i < parts {
            mut cell = hub_cell(g, e, i)
            if cell.reads == 1 {
                mut cell.reads = 4
                mut r = hub_send(g, i, 'E', e, 0)
            }
            mut i = i + 1
        }
    }
    // how many more the writers may send
    mut i = 0
    while i < parts {
        mut cell = hub_cell(g, e, i)
        let owed: i64 = cell.unsaid
        if owed > 0 {
            mut cell.unsaid = 0
            if cell.writes == 1 && readers > 0 {
                mut cell.may_send = cell.may_send + owed
                mut r = hub_send(g, i, 'C', e, owed)
            }
        }
        mut i = i + 1
    }
    // work that waits for room here goes on
    if x.group == 2 && (x.count < x.size || readers == 0) {
        mut x.group = 1
        mut r = hub_again_for(g, e, 8)
    }
    if x.ended + x.unread > 0 {
        mut r = hub_spare(g)
    }
    mut r = 0
}

// The count values of s come from part i (255: they come back) for the
// edge e: into the queue.  1, or 0 when they are not right.
fn hub_values(g: *Graph, e: i64, from: i64, s: [u8], count: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let q: *Buf = &x.queue
    let at: i64 = 0
    let h: i64 = __alloca(16)
    let k: i64 = 0
    mut r = 1
    while k < count && r == 1 {
        let len: i64 = 8
        __mem_store(h, from << 32)
        if x.msgs == 1 {
            if at + 8 > s.len {
                mut r = 0
            } else {
                mut len = __mem_load(s.ptr + at) & 4294967295
                __mem_store(h, (from << 32) | len)
                mut len = (len + 7) / 8 * 8
                mut at = at + 8
            }
        }
        if at + len > s.len {
            mut r = 0
        }
        if r == 1 {
            mut r = buf_bytes(q, h, 8)
            if r == 1 {
                mut r = buf_bytes(q, s.ptr + at, len)
            }
            mut x.count = x.count + 1
            mut at = at + len
        }
        mut k = k + 1
    }
    if at != s.len {
        mut r = 0
    }
}

// === Frames ===

// How many values of the edge e each part may have that its nodes have
// not taken; only: for this part alone, -1: for all.
fn hub_share(g: *Graph, e: i64, only: i64) (r: i64) {
    let size: i64 = edge_of(g, e).size
    let parts: i64 = g.nparts
    let i: i64 = 0
    let all: i64 = 0
    while i < parts {
        mut all = all + hub_cell(g, e, i).readers
        mut i = i + 1
    }
    mut i = 0
    while i < parts {
        let cell: *Cell = hub_cell(g, e, i)
        let nodes: i64 = cell.readers
        let n: i64 = 0
        if nodes > 0 {
            mut n = size * nodes / all
            if n <= nodes { mut n = nodes + 1 }
            if n > size { mut n = size }
            if hub_part(g, i).group != 0 {
                // a host of a group keeps a value until it is done
                mut n = n + nodes
            }
        }
        if i == only || only < 0 {
            mut cell.can_take = n
            mut cell.untaken = n
        }
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the part p is there: ready, and neither lost nor at its end.
fn part_there(p: *Part) (r: i64) {
    mut r = 0
    if (p.bits & 42) == 2 {
        mut r = 1
    }
}

// 1 when all parts are ready, or, of a group, one.
fn hub_all_there(g: *Graph) (r: i64) {
    let i: i64 = 0
    let k: i64 = 0
    mut r = 1
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        let group: i64 = p.group
        let there: i64 = part_there(p)
        if group == i + 1 {
            mut k = 0
            while k < g.nparts {
                if hub_part(g, k).group == group {
                    mut there = there + part_there(hub_part(g, k))
                }
                mut k = k + 1
            }
        }
        if there == 0 && (group == 0 || group == i + 1) {
            mut r = 0
        }
        mut i = i + 1
    }
}

// All parts are ready: the nodes may run.
fn hub_go(g: *Graph) (r: i64) {
    let i: i64 = 0
    let e: i64 = 0
    let edges: i64 = g.nedges
    let b = hub_scratch(g)
    mut g.state = 1
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"started\":true}")
    mut r = hub_line(g, b)
    // a graph that goes on from a checkpoint: what its edges held
    // (checkpoint.al)
    if g.ck_in != 0 {
        mut r = hub_ck_line(g)
        mut r = hub_ck_queues(g)
    }
    while e < edges {
        mut r = hub_share(g, e, -1)
        mut e = e + 1
    }
    while i < g.nparts {
        if part_there(hub_part(g, i)) == 1 {
            mut r = part_go(g, i)
        }
        mut i = i + 1
    }
    if g.ck_in != 0 {
        mut e = 0
        while e < edges {
            mut r = hub_edge(g, e)
            mut e = e + 1
        }
    }
    mut r = hub_ck_start(g)
}

// The nodes of part i may run.
fn part_go(g: *Graph, i: i64) (r: i64) {
    let edges: i64 = g.nedges
    let p: *Part = hub_part(g, i)
    let b = part_out(p)
    let group: i64 = p.group
    let e: i64 = 0
    // with checkpoints the frame I comes first (checkpoint.al)
    mut r = hub_ck_hello(g, p, b)
    mut r = hub_head(b, 'S', 0, 0, edges * 8)
    while e < edges {
        mut r = buf_bytes(b, i64(&hub_cell(g, e, i).untaken), 8)
        mut e = e + 1
    }
    mut e = 0
    if p.again == 1 {
        mut r = again_go(g, p)
        mut e = edges
    }
    while e < edges {
        let x: *Edge = edge_of(g, e)
        let cell: *Cell = hub_cell(g, e, i)
        if x.hub == 1 && cell.writes == 1 && group == 0 {
            mut cell.may_send = x.size
            mut r = hub_head(b, 'C', e, x.size, 0)
        }
        if group != 0 {
            if cell.writes == 3 {
                mut cell.writes = 1
                if x.unread == 1 {
                    mut r = hub_head(b, 'K', e, 0, 0)
                }
            }
            if cell.reads == 5 {
                mut cell.reads = 1
                if x.unread + x.ended > 0 {
                    mut cell.reads = 4
                    mut r = hub_head(b, 'E', e, 0, 0)
                }
            }
        }
        mut e = e + 1
    }
    mut r = part_wake(p)
}

// A host of a group is ready while the graph runs, or a part that started
// again.
fn part_join(g: *Graph, p: *Part) (r: i64) {
    let e: i64 = 0
    if p.again == 1 {
        mut e = g.nedges
    }
    while e < g.nedges {
        mut r = hub_share(g, e, p.no)
        mut e = e + 1
    }
    mut r = part_go(g, p.no)
    mut r = hub_edges_of(g, p)
}

fn hub_same(a: [u8], b: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 1
    if a.len != b.len {
        mut r = 0
    }
    while i < a.len && r == 1 {
        if a[i] != b[i] {
            mut r = 0
        }
        mut i = i + 1
    }
}

// A frame about an edge from part p: 0 when it is not right.
fn hub_about_edge(g: *Graph, p: *Part, kind: i64, e: i64, count: i64, s: [u8]) (r: i64) {
    let i: i64 = p.no
    mut r = 0
    if e < g.nedges && g.state == 1 {
        let x: *Edge = edge_of(g, e)
        let cell: *Cell = hub_cell(g, e, i)
        let writes: i64 = cell.writes
        let reads: i64 = cell.reads
        let group: i64 = p.group
        if group != 0 {
            if kind == 'V' && reads == 1 {
                mut r = hub_commit(g, p, e, s, count)
            }
            if kind == 'E' && writes == 1 {
                mut cell.writes = 2
                mut r = 1
            }
            if kind == 'K' && reads > 0 {
                mut r = 1
                if reads == 1 {
                    // it has finished early; what it did not do is for
                    // others
                    let b: i64 = hub_back(g, e, i, 0)
                    mut cell.reads = 3
                }
            }
            if r == 1 {
                let b: i64 = hub_edge(g, e)
            }
        }
        if x.hub == 1 && p.again == 1 {
            mut r = again_about(g, p, kind, e, count, s)
            if r == 1 {
                let b: i64 = hub_edge(g, e)
            }
        }
        if x.hub == 1 && group == 0 && p.again != 1 {
            if kind == 'D' && writes == 1 {
                mut r = 1
                // nobody reads: the part does not know it yet
                if x.unread == 0 {
                    mut cell.may_send = cell.may_send - count
                    if cell.may_send < 0 {
                        mut r = 0
                    } else {
                        mut r = hub_values(g, e, i, s, count)
                        if r == 1 && x.nrefs > 0 {
                            // its daemon is said to have the objects
                            // that the values name (replicas.al)
                            let b: i64 = hold_note(g, e, hold_store(g, p), s, count, 0)
                        }
                    }
                }
            }
            if kind == 'E' && writes == 1 {
                mut cell.writes = 2
                mut r = 1
            }
            if kind == 'C' && reads > 0 {
                mut cell.can_take = cell.can_take + count
                if cell.can_take <= cell.untaken {
                    mut r = 1
                }
            }
            if kind == 'K' && reads > 0 {
                if reads == 1 {
                    // no more for this part: it sends back what it has
                    mut cell.reads = 2
                    let b: i64 = hub_send(g, i, 'E', e, 0)
                }
                mut r = 1
            }
            if kind == 'B' && reads > 0 {
                // also a little before the K: the part sends from several
                // threads.  After the end of the edge nobody wants them.
                mut r = 1
                if reads <= 2 {
                    mut r = hub_values(g, e, 255, s, count)
                }
            }
            if kind == 'F' && reads > 0 {
                if reads == 2 {
                    mut cell.reads = 3
                }
                mut r = 1
            }
            if r == 1 {
                let b: i64 = hub_edge(g, e)
            }
        }
    }
}

// The part p says how many of its nodes read each edge.
fn hub_nodes(g: *Graph, p: *Part, s: [u8]) (r: i64) {
    let e: i64 = 0
    while e * 8 < s.len {
        let cell: *Cell = hub_cell(g, e, p.no)
        let n: i64 = __mem_load(s.ptr + e * 8)
        // only a page can be wrong here
        if n < 0 || n > 1048576 {
            mut n = 1
        }
        if p.group != 0 && n < 1 {
            // such a part may have at least one value
            mut n = 1
        }
        if cell.reads == 0 {
            mut n = 0
        }
        mut cell.readers = n
        mut e = e + 1
    }
    mut r = 0
}

// 1 when the part p is done with all its edges.
fn hub_done(g: *Graph, p: *Part) (r: i64) {
    let e: i64 = 0
    mut r = 1
    while e < g.nedges {
        let cell: *Cell = hub_cell(g, e, p.no)
        let reads: i64 = cell.reads
        if edge_of(g, e).hub == 1 {
            if cell.writes == 1 || reads == 1 || reads == 2 {
                mut r = 0
            }
        }
        mut e = e + 1
    }
}

// The frame of n bytes at address f from the part p.
fn hub_frame(p: *Part, f: i64, n: i64) (r: i64) {
    let g: *Graph = p.gr
    let kind: i64 = (__mem_load(f) >> 32) & 255
    let top: i64 = 0
    let s: [u8] = view([u8], f + 16, n - 16)
    mut r = 0
    if p.kind == 4 {
        mut r = stand_frame(p, kind, __mem_load(f + 8))
    } else if g.only_part == 1 {
        // for the other daemon, or over a link to a third (direct.al).
        // J and r are frames of this daemon itself (store.al,
        // replicas.al): a part does not send them
        if g.state < 2 && kind != 'J' && kind != 'r' {
            if g.ndlinks == 0 || direct_from_part(g, f, n) == 0 {
                mut r = writer_add(g.writer, f, n)
            }
        }
        if kind == 'Q' {
            mut r = hub_over(g, 0, 0)
        }
    } else if kind == 'J' && p.kind == 2 {
        // a daemon that cannot reach the others asks the hub for an
        // object (store.al)
        mut r = obj_relay_start(g, p, f, n)
    } else if kind == 'r' && p.kind == 2 {
        // a daemon has an object whole, or how a copy ended that the hub
        // asked it for (replicas.al)
        mut r = copy_said(g, p, f, n)
    } else {
        mut top = event_begin(g, 'F', p, 0, view([u8], f, n))
        if p.again != 3 || g.state == 2 {
            mut r = hub_step(g, p, f, n)
        } else {
            // a page that can go on where it was
            if p.agreed == 0 {
                mut r = page_hello(g, p, kind, s)
            } else {
                if kind == 'A' {
                    if s.len == 8 {
                        mut r = page_has(p, __mem_load(s.ptr))
                    }
                } else {
                    mut r = hub_step(g, p, f, n)
                }
                mut r = page_count(p, n)
            }
        }
        mut r = event_end(g, top)
    }
}

// The same for the hub: what it does.
fn hub_step(g: *Graph, p: *Part, f: i64, n: i64) (r: i64) {
    let kind: i64 = (__mem_load(f) >> 32) & 255
    let e: i64 = (__mem_load(f) >> 48) & 65535
    let count: i64 = __mem_load(f + 8) & 4294967295
    let s: [u8] = view([u8], f + 16, n - 16)
    let bits: i64 = p.bits
    let ok: i64 = 0
    mut r = 0
    if g.state < 2 && (bits & 40) == 0 {
        // checkpoints: P and Y, and any other frame says that the part
        // is not quiet (checkpoint.al)
        if g.ck_path != 0 {
            mut ok = hub_ck_frame(g, p, kind, count, s)
        }
        if kind == 'O' || kind == 'X' {
            if p.again == 1 {
                mut r = again_text(g, p, kind, s)
            } else {
                mut r = hub_text(g, p, kind, s)
            }
            mut ok = 1
        }
        if kind == 'Q' {
            mut r = hub_ended(g, p, count, s)
            mut ok = 1
        }
        if kind == 'G' && bits == bits & 16 {
            mut ok = 1
            mut p.bits = bits | 1
            if hub_same(s, buf_view(&g.desc)) == 0 {
                mut r = hub_over(g, "this host has another graph than the others (do its arguments depend on the machine?)", p)
            }
        }
        if kind == 'R' && (bits & 3) == 1 && s.len == g.nedges * 8 {
            mut ok = 1
            mut r = hub_nodes(g, p, s)
            mut p.bits = bits | 2
            mut p.ready_since = __clock_ns()
            mut r = hub_event(g, p, "ready", 1)
            if g.state == 1 {
                mut r = part_join(g, p)
            } else if hub_all_there(g) == 1 {
                mut r = hub_go(g)
            }
        }
        if kind == 'Z' && (bits & 6) == 2 && hub_done(g, p) == 1 {
            mut ok = 1
            mut p.bits = bits | 4
            if p.kind == 3 {
                // a page lives on
                mut r = hub_ended(g, p, 0, view([u8], "", 0))
            }
        }
        if kind == 'N' && (bits & 6) == 2 && hub_done(g, p) == 1 && p.kind != 3 && p.group == 0 {
            // its nodes have finished, and it waits with names of the
            // store (hub_names)
            mut ok = 1
            if g.standby == 1 {
                mut r = hub_over(g, "sink(\"store:NAME\") gives its name when the graph has ended well, which a graph with a standby cannot say yet: run it without a standby", p)
            } else {
                mut p.bits = bits | 4 | 128
                mut g.nwait = g.nwait + 1
                mut r = hub_names(g)
            }
        }
        if kind == 'Z' && (bits & 128) != 0 && g.named == 1 {
            // it has swapped its names: its end follows
            mut ok = 1
        }
        if ok == 0 {
            mut ok = hub_about_edge(g, p, kind, e, count, s)
        }
        if ok == 0 {
            mut r = hub_over(g, "this host sent something that does not fit the graph", p)
        }
    }
    mut r = 0
}

// Every whole frame in the buffer b, which came from the part p.
fn hub_frames(p: *Part, b: *Buf) (r: i64) {
    let at: i64 = 0
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if at + 16 <= buf_len(b) {
            let n: i64 = (__mem_load(buf_ptr(b) + at) & 4294967295) + 16
            if n > 268435456 {
                if p.kind == 4 {
                    mut r = hub_fail(p, 1, p.url, " sent a frame that is too long", 0)
                } else {
                    mut r = hub_over(p.gr, "a message is too long (over 256 MiB)", p)
                }
                mut at = buf_len(b)
            } else if at + n <= buf_len(b) {
                mut r = hub_frame(p, buf_ptr(b) + at, n)
                mut at = at + n
                mut go = 1
            }
        }
    }
    if at > 0 {
        mut r = buf_drop(b, at)
    }
    mut r = 0
}

// 1 when the client has not taken most of the output, although all that
// could be sent was sent: the caller then waits until there is room, and
// calls hub_next when there is.
//
//   while hub_behind(g) == 1 {
//       mut e = __chan_recv_b(__mem_load(g + 608))
//   }
//   mut e = hub_next(g)
//
// The standby may be behind, too.
fn hub_behind(g: *Graph) (r: i64) {
    let w: *Writer = g.writer
    let left: i64 = 0
    mut r = 0
    if g.state < 2 {
        if g.standby == 1 {
            let a: *Part = g.client_part
            let q: *Part = g.standby_part
            mut w = 0
            if a != 0 {
                mut w = a.writer
            }
            mut left = g.lines_bytes + buf_len(&g.lines) - g.lines_sent
            if g.standby_state >= 2 {
                if writer_left(q.writer) > q.none_since + 8388608 {
                    mut r = 1
                }
            }
        }
        if w != 0 {
            mut left = left + writer_left(w)
            if left > 1048576 && w.state < 2 {
                let e: i64 = writer_push(w)
                mut left = writer_left(w)
                if g.standby == 1 {
                    mut left = left + g.lines_bytes + buf_len(&g.lines) - g.lines_sent
                }
                if w.state == 2 && g.standby == 0 {
                    mut left = 0
                }
            }
        }
        if left > 1048576 {
            mut r = 1
        }
    }
}

// Wake who waits in hub_behind; they look again, one after the other.
fn hub_next(g: *Graph) (r: i64) {
    mut r = __chan_send(g.behind_wake, 1)
}

// === A part in a process of this daemon ===

// The frames from its link.
coro part_link(p: *Part) {
    let g: *Graph = p.gr
    let fd: i64 = proc_pair_fd(i64(&p.fds), 0)
    let b: *Buf = &p.got
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        mut e = io_wait_read(fd)
        mut e = buf_need(b, 131072)
        mut e = net_recv(fd, buf_ptr(b) + buf_len(b), 131072)
        if e > 0 {
            mut b.len = b.len + e
            mut e = hub_frames(p, b)
            while hub_behind(g) == 1 {
                mut e = __chan_recv_b(g.behind_wake)
            }
            mut e = hub_next(g)
        } else if e == 0 || net_again(e) == 0 {
            mut go = 0
        }
    }
    mut e = part_less(p)
}

// Its output (which is 79) and its error output (88).
coro part_text(p: *Part, fd: i64, which: i64) {
    let g: *Graph = p.gr
    let f: i64 = __malloc(16400)
    let have: i64 = 0       // the begin of a character that is not whole
    let whole: i64 = 0
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        mut e = io_wait_read(fd)
        mut e = net_recv(fd, f + 16 + have, 16384 - have)
        if e > 0 {
            mut have = have + e
        } else if e == 0 || net_again(e) == 0 {
            mut go = 0
        }
        mut whole = utf8_whole(view([u8], f + 16, have))
        if whole < 0 || go == 0 {
            mut whole = have
        }
        if whole > 0 {
            __mem_store(f, whole | (which << 32))
            __mem_store(f + 8, 0)
            mut e = hub_frame(p, f, whole + 16)
            mut e = buf_copy(f + 16, f + 16 + whole, have - whole)
            mut have = have - whole
        }
        while hub_behind(g) == 1 {
            mut e = __chan_recv_b(g.behind_wake)
        }
        mut e = hub_next(g)
    }
    mut e = __release(f, 16400)
    mut e = part_less(p)
}

// Its end.
coro part_exit(p: *Part) {
    let fd: i64 = proc_pair_fd(i64(&p.fds.w3), 0)
    let e: i64 = io_wait_read(fd)
    mut e = net_recv(fd, i64(&p.how), 8)
    while net_again(e) == 1 {
        mut e = io_wait_read(fd)
        mut e = net_recv(fd, i64(&p.how), 8)
    }
    mut e = proc_end(p.proc)
    mut p.proc = 0
    mut e = part_less(p)
}

// One of the four streams of the part p has ended: after the last one it
// is known how the part ended, and that nothing else comes from it.
fn part_less(p: *Part) (r: i64) {
    mut p.streams = p.streams - 1
    if p.streams == 0 {
        let f: i64 = __alloca(16)
        __mem_store(f, 'Q' << 32)
        __mem_store(f + 8, p.how)
        mut r = hub_frame(p, f, 16)
        mut r = writer_end(p.writer, 2)
    }
    mut r = part_end(p.gr, p)
}

// Start the process of the part p: 1, or 0 when there is no room.
fn part_start(p: *Part) (r: i64) {
    let g: *Graph = p.gr
    let pairs: i64 = i64(&p.fds)
    let fds: i64 = __alloca(32)
    let path: i64 = program_path(i64(&g.id))
    let args: i64 = g.args + 8
    let name: i64 = cat("part:", p.name, 0)
    let k: i64 = 0
    let e: i64 = 0
    mut r = 1
    while k < 4 {
        if r == 1 {
            if proc_pair(pairs + k * 8) < 0 {
                mut r = 0
            }
        }
        if r == 0 {
            // no pair: descriptors that do not exist
            __mem_store(pairs + k * 8, -1)
        }
        __mem_store(fds + k * 8, proc_pair_fd(pairs + k * 8, 1))
        mut k = k + 1
    }
    // room for larger frames in the link; SO_SNDBUF and SO_RCVBUF
    if r == 1 {
        let linux: i64 = __target_os()
        mut k = 0
        while k < 2 {
            if linux == TARGET_LINUX {
                mut e = net_opt(proc_pair_fd(pairs, k), 1, 7, 524288)
                mut e = net_opt(proc_pair_fd(pairs, k), 1, 8, 524288)
            } else {
                mut e = net_opt(proc_pair_fd(pairs, k), 65535, 4097, 524288)
                mut e = net_opt(proc_pair_fd(pairs, k), 65535, 4098, 524288)
            }
            mut k = k + 1
        }
    }
    // why it ended when nothing else is known: SIGKILL
    mut p.how = 256 + 9
    if r == 1 {
        __mem_store(args, name)
        // the store of the daemon, and whom the part asks for objects
        // of other daemons (store.al)
        let env: i64 = obj_env(g)
        let pid: i64 = proc_start_env(path, args, env, g_files, fds, g.seconds)
        mut e = obj_env_free(env)
        if pid < 0 {
            mut r = 0
        } else {
            mut p.proc = pid
        }
    }
    mut k = 0
    while k < 4 {
        mut e = part_close(pairs + k * 8, 1)
        mut k = k + 1
    }
    if r == 1 {
        mut p.streams = 4
        mut p.writer = writer_new(g, p, proc_pair_fd(pairs, 0), 0, 0)
        mut e = part_spawn(g, p, __coro_create(part_link, p))
        mut e = part_spawn(g, p, __coro_create(part_text, p, proc_pair_fd(pairs + 8, 0), 'O'))
        mut e = part_spawn(g, p, __coro_create(part_text, p, proc_pair_fd(pairs + 16, 0), 'X'))
        mut e = part_spawn(g, p, __coro_create(part_exit, p))
    }
    mut e = cat_free(name)
    mut e = cat_free(path)
}

// Close descriptor i of the pair at address a, once.
fn part_close(a: i64, i: i64) (r: i64) {
    let fd: i64 = proc_pair_fd(a, i)
    mut r = 0
    if fd != 4294967295 {
        mut r = net_close(fd)
        __mem_store(a, __mem_load(a) | (4294967295 << (i * 32)))
    }
}

// === A part on another daemon ===

let g_ans_at: i64 = 0       // the body of the answer that far_answer found
let g_ans_len: i64 = 0

// The answer of the other daemon in the buffer b: its status when it is
// whole, 0 when more must come, -1 when it is no answer.
fn far_answer(b: *Buf) (r: i64) {
    let s: [u8] = buf_view(b)
    let i: i64 = 0
    let end: i64 = -1
    mut r = 0
    while i + 4 <= s.len && end < 0 {
        if s[i] == '\r' && s[i + 2] == '\r' && s[i + 1] == '\n' && s[i + 3] == '\n' {
            mut end = i
        }
        mut i = i + 1
    }
    if end < 0 && s.len > 65536 {
        mut r = -1
    }
    if end >= 12 {
        mut r = -1
        mut g_ans_at = end + 4
        mut g_ans_len = 0
        if http_same(s.ptr, 9, "http/1.1 ") == 1 {
            mut r = number(s[9..12])
        }
        // Content-Length
        mut i = 0
        while i < end {
            if s[i] == '\n' && i + 17 < end {
                if http_same(s.ptr + i + 1, 15, "content-length:") == 1 {
                    let k: i64 = i + 16
                    while k < end && s[k] == ' ' {
                        mut k = k + 1
                    }
                    let from: i64 = k
                    while k < end && s[k] > 32 {
                        mut k = k + 1
                    }
                    mut g_ans_len = number(s[from..k])
                }
            }
            mut i = i + 1
        }
        if g_ans_len < 0 {
            mut r = -1
        } else if r > 0 && s.len < g_ans_at + g_ans_len {
            mut r = 0
        }
    }
}

// The request number step for the part p: 0 and 2 to run the part, 1 to
// send the program.  1, or 0 when this daemon does not have its text.
fn far_request(p: *Part, step: i64) (r: i64) {
    let g: *Graph = p.gr
    let b: *Buf = &p.writer.buf
    let body: [u8] = view([u8], "", 0)
    let what: string = "part"
    if p.kind == 4 {
        mut what = "standby"
    }
    mut r = buf_str(b, "POST /v1/programs")
    if step != 1 && p.kind == 4 {
        mut r = buf_byte(b, '/')
        mut r = buf_bytes(b, i64(&g.id), 64)
        mut r = buf_str(b, "/standby?key=")
        mut r = buf_str(b, i64(&g.key))
        mut r = buf_str(b, "&hub=")
        mut r = buf_str(b, i64(&g.me))
        mut r = buf_str(b, "&seconds=")
        mut r = buf_num(b, g.seconds)
        mut r = buf_str(b, "&takeovers=")
        mut r = buf_num(b, g.taken_over)
    }
    if step != 1 && p.kind != 4 {
        let args: i64 = g.args + 16
        mut r = buf_byte(b, '/')
        mut r = buf_bytes(b, i64(&g.id), 64)
        mut r = buf_str(b, "/part?hosts=")
        mut r = far_word(b, p.name)
        mut r = buf_str(b, "&seconds=")
        mut r = buf_num(b, g.seconds)
        while __mem_load(args) != 0 {
            mut r = buf_str(b, "&arg=")
            mut r = far_word(b, __mem_load(args))
            mut args = args + 8
        }
        // the edges that go directly to another daemon (direct.al)
        if g.ndlinks > 0 { mut r = direct_query(g, p, b) }
        // the link of the run for objects (store.al)
        mut r = obj_query_for(g, p, b)
        // what its nodes need, which the daemon checks (needs.al)
        if p.needs != 0 {
            mut r = buf_str(b, "&needs=")
            mut r = far_word(b, p.needs)
        }
    }
    // the token is not sent: the handshake has shown that this side has it
    mut r = buf_str(b, " HTTP/1.1\r\nHost: dfvmd")
    if step == 1 {
        let path: i64 = program_text(i64(&g.id))
        mut body = read_file(path)
        mut r = cat_free(path)
        mut r = buf_str(b, "\r\nContent-Length: ")
        mut r = buf_num(b, body.len)
    } else {
        mut r = buf_str(b, "\r\nConnection: Upgrade\r\nUpgrade: dfvm-")
        mut r = buf_str(b, what)
        mut r = buf_str(b, "\r\nContent-Length: 0")
    }
    mut r = buf_str(b, "\r\n\r\n")
    mut r = buf_add(b, body)
    mut r = writer_wake(p.writer)
    mut r = 1
    if step == 1 {
        if body.len == 0 {
            mut r = 0
        } else {
            let e: i64 = __os_release(body.ptr, body.len)
        }
    }
}

// The value of the header name (small letters, with its colon) in the
// head of the answer in b, which ends at end: a text of its own, or 0.
fn far_header(b: *Buf, end: i64, name: string) (r: i64) {
    let s: [u8] = buf_view(b)
    let n: i64 = buf_cstr_len(name)
    let i: i64 = 0
    mut r = 0
    while i + 1 + n < end && i + 1 + n < s.len && r == 0 {
        if s[i] == '\n' {
            if http_same(s.ptr + i + 1, n, name) == 1 {
                let k: i64 = i + 1 + n
                while k < end && s[k] == ' ' {
                    mut k = k + 1
                }
                let from: i64 = k
                while k < end && s[k] != '\r' && s[k] != '\n' {
                    mut k = k + 1
                }
                mut r = hub_copy(s[from..k])
            }
        }
        mut i = i + 1
    }
}

// The string s as a word of a query.
fn far_word(b: *Buf, s: i64) (r: i64) {
    let i: i64 = 0
    let c: i64 = __byte_load(s, 0)
    while c != 0 {
        if (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '-' || c == '.' {
            mut r = buf_byte(b, c)
        } else {
            mut r = buf_byte(b, '%')
            mut r = buf_hex(b, c, 2)
        }
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    mut r = 0
}

// Why the other daemon refused: the member "error" of its answer.  503
// is a matter of time; the rest would come again.
fn far_refused(p: *Part, status: i64) (r: i64) {
    let b: *Buf = &p.got
    let s: [u8] = view([u8], buf_ptr(b) + g_ans_at, g_ans_len)
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let text: [u8] = make([u8], s.len + 1)
    let n: i64 = -1
    let forever: i64 = 1
    if status >= 500 {
        mut forever = 0
    }
    if json_parse(s, tape) > 0 {
        mut n = json_member(s, tape, 0, "error")
        if n >= 0 {
            mut n = json_str(s, tape, n, text)
        }
    }
    if status == 409 && p.kind == 4 {
        // the standby was the hub when this daemon called it again
        mut r = stand_taken(p.gr, "the daemon that it called runs it now")
    }
    if status == 409 && p.kind == 2 && n >= 0 {
        // the daemon lacks what the nodes need (needs.al)
        let lacks: i64 = json_member(s, tape, 0, "lacks")
        let has: i64 = json_member(s, tape, 0, "has")
        if lacks >= 0 && has >= 0 {
            mut lacks = hub_string(s, tape, lacks)
            mut has = hub_string(s, tape, has)
            let why: i64 = hub_unfit_why(p, cs(lacks), p.url, cs(has))
            mut r = hub_fail(p, 1, why, 0, 0)
            mut r = cat_free(why)
            mut r = cat_free(lacks)
            mut r = cat_free(has)
            mut n = -2
        }
    }
    if n == -2 {
        // said
        mut r = 0
    } else if n > 0 {
        mut text[n] = 0
        mut r = hub_fail(p, forever, p.url, ": ", text.ptr)
    } else {
        mut r = hub_fail(p, 0, p.url, ": no daemon of this kind answers there", 0)
    }
    mut r = __release(tape.ptr, tape.len * 8)
    mut r = __release(text.ptr, text.len)
}

// The connection of the part p has ended: why, for the client.
fn far_gone(p: *Part) (r: i64) {
    let s: i64 = p.secure
    let url: i64 = p.url
    mut r = 0
    if (p.bits & 8) == 0 {
        if link_silent(p.link) == 1 {
            if secure_ready(s) == 1 {
                mut r = hub_fail(p, 0, "no sign of life from ", url, 0)
            } else {
                mut r = hub_fail(p, 0, "no daemon answers at ", url, 0)
            }
        } else if secure_refused(s) == 1 {
            // "HTTP/1.1 401": a daemon of this kind, see conn_ready
            let a: [u8] = buf_view(s + 296)
            mut r = -1
            if a.len >= 12 {
                if http_same(a.ptr, 12, "http/1.1 401") == 1 {
                    mut r = hub_fail(p, 1, url, " has another token", 0)
                }
            }
            if r == -1 {
                mut r = hub_fail(p, 1, url, ": no daemon of this version answers there", 0)
            }
        } else {
            mut r = hub_fail(p, 0, "the connection to ", url, " is gone")
        }
    }
}

coro part_far(p: *Part) {
    let g: *Graph = p.gr
    let fd: i64 = p.sock
    let b: *Buf = &p.got
    let step: i64 = -1   // -1 the handshake, then the request; 3: frames come
    let go: i64 = 1
    let k: i64 = 0
    let l = link_new(3, fd, 0)
    let s: i64 = 0
    let e: i64 = io_wait_write(fd)
    mut k = link_silent(l)
    mut e = link_drop(l)
    if net_connected(fd) < 0 || k == 1 {
        mut e = hub_fail(p, 0, "cannot connect to ", p.url, 0)
        mut go = 0
    }
    if part_stays(p) == 0 {
        mut go = 0
    }
    if go == 1 && p.ov_relay == 1 {
        // through a relay (relay.al): a ticket for a session with the
        // node, and the ticket on this connection to the relay
        let ask: *NAsk = ovd_relay_ask(cs(p.url)[7..], cs(p.ov_name))
        if ask == 0 {
            mut e = hub_fail(p, 0, "no connection to the relay at ", p.url, 0)
            mut go = 0
        } else {
            mut e = __chan_recv_b(ask.wake)
            if ask.state != 1 {
                mut e = hub_fail(p, 0, "the relay at ", p.url, " has no connection of the node")
                mut go = 0
            } else {
                let head: i64 = __malloc(40)
                mut e = buf_copy(head, "dfvm-r1\n", 8)
                mut e = buf_copy(head + 8, ask.ticket.ptr, 32)
                if net_send(fd, head, 40) != 40 {
                    mut e = hub_fail(p, 0, "the connection to the relay at ", p.url, " is gone")
                    mut go = 0
                }
                mut e = __release(head, 40)
            }
            mut e = ovd_ask_free(ask)
        }
    }
    if go == 1 {
        if p.ov_name != 0 {
            // a node of the overlay network (net.al): its hello shows who
            // it is
            mut s = i64(secure_new2(1, g_ov.psk))
        } else {
            mut s = i64(secure_new(1, view([u8], p.token, p.token_len)))
        }
        if s == 0 {
            mut e = hub_fail(p, 1, "no random numbers for an encrypted connection", 0, 0)
            mut go = 0
        } else {
            mut l = link_new(1, fd, s)
            mut p.secure = s
            mut p.link = l
            mut e = secure_push(s, fd)
            mut p.writer = writer_new(g, p, fd, 0, 0)
            mut p.writer.secure = s
        }
    }
    while go == 1 {
        mut e = link_reads(l, 1)
        mut e = io_wait_read(fd)
        mut e = secure_recv(s, fd, b)
        if step == -1 && secure_ready(s) == 1 {
            if p.ov_name != 0 {
                let hello: *Buf = cert_buf(16384)
                mut k = ov_hello(g_ov, s, 1, hello)
                let at2: i64 = 0
                mut k = 1
                while at2 < hello.len && k > 0 {
                    mut k = secure_send(s, fd, hello.ptr + at2, hello.len - at2)
                    if k > 0 {
                        mut at2 = at2 + k
                    }
                }
                cert_buf_free(hello)
                mut step = -2
            } else {
                mut step = 0
                mut k = far_request(p, 0)
            }
        }
        if step == -2 && e > 0 {
            mut k = ovd_far_hello(p, s)
            if k == 1 {
                mut step = 0
                mut k = far_request(p, 0)
                mut e = -1
            }
            if k < 0 {
                mut go = 0
                mut e = -1
            }
        }
        if e > 0 && step < 0 {
            // what comes after a hello comes with the answer
            mut e = -1
        }
        if e > 0 {
            if step < 3 {
                mut k = far_answer(b)
                if k < 0 {
                    mut e = hub_fail(p, 0, p.url, ": no daemon of this kind answers there", 0)
                }
                if k > 0 {
                    mut e = 0
                    if k == 101 && step != 1 {
                        mut step = 3
                        mut e = 1
                        if p.kind == 4 {
                            mut e = stand_begin(p)
                            mut e = 1
                        } else {
                            // it has the link of the run for objects
                            // now (store.al)
                            mut e = obj_there(g, p)
                            // its processor, for the calls that the
                            // hub keeps (memo.al)
                            if p.cpu != 0 {
                                mut e = cat_free(p.cpu)
                            }
                            mut p.cpu = far_header(b, g_ans_at, "x-processor:")
                            mut e = 1
                        }
                    }
                    if k == 404 && step == 0 && e == 0 {
                        // it does not have the program
                        mut step = 1
                        mut e = far_request(p, 1)
                        if e == 0 {
                            if p.kind == 4 {
                                mut e = hub_fail(p, 1, "this daemon has no text of the program: send it again (POST /v1/programs)", 0, 0)
                            } else {
                                mut e = hub_over(g, "this daemon has no text of the program: send it again (POST /v1/programs)", 0)
                            }
                            mut e = 1
                        }
                    }
                    if (k == 200 || k == 201) && step == 1 && e == 0 {
                        mut step = 2
                        mut e = far_request(p, 2)
                    }
                    if e == 0 {
                        mut e = far_refused(p, k)
                    }
                    mut e = buf_drop(b, g_ans_at + g_ans_len)
                }
            }
            if step == 3 {
                mut e = hub_frames(p, b)
                while hub_behind(g) == 1 && p.kind != 4 {
                    mut e = link_reads(l, 0)
                    mut e = __chan_recv_b(g.behind_wake)
                }
                mut e = hub_next(g)
            }
        } else if e != -1 {
            mut go = 0
            mut e = far_gone(p)
        }
        if part_stays(p) == 0 {
            mut go = 0
        }
    }
    mut e = part_end(g, p)
}

// 1 while the connection of the part p is needed.  The one to a standby
// ends by itself.
fn part_stays(p: *Part) (r: i64) {
    mut r = 1
    if (p.bits & 40) != 0 {
        mut r = 0
    }
    if p.gr.state == 2 && p.kind != 4 {
        mut r = 0
    }
    if p.kind == 4 && (p.bits & 8) != 0 {
        mut r = 1
    }
}

// === Hosts of groups ===

// Every coroutine of the part p has ended: give back what they used.
fn part_clear(p: *Part) (r: i64) {
    let k: i64 = 0
    mut r = 0
    while k < 4 && p.kind == 1 {
        mut r = part_close(i64(&p.fds) + k * 8, 0)
        mut r = part_close(i64(&p.fds) + k * 8, 1)
        mut k = k + 1
    }
    if (p.kind == 2 || p.kind == 4) && p.sock > 0 {
        mut r = link_drop(p.link)
        mut r = secure_free(p.secure)
        mut r = net_close(p.sock)
        mut p.sock = 0
        mut p.secure = 0
        mut p.link = 0
    }
    mut r = writer_free(p.writer)
    mut p.writer = 0
}

// Start the part p: its process, or the connection to the other daemon.
fn part_begin(p: *Part) (r: i64) {
    let g: *Graph = p.gr
    mut r = 0
    if p.kind == 1 {
        if part_start(p) == 0 {
            mut r = hub_fail(p, 0, "no process for this host", 0, 0)
        }
    }
    if p.kind == 2 || p.kind == 4 {
        let fd: i64 = net_connect(&p.ip, p.port)
        if fd < 0 {
            mut r = hub_fail(p, 0, "cannot connect to ", p.url, 0)
        } else {
            mut p.sock = fd
            mut r = part_spawn(g, p, __coro_create(part_far, p))
        }
    }
}

// The part p of a group or with a record, at the time now: a lost one
// starts again.
fn group_part(p: *Part, now: i64) (r: i64) {
    let bits: i64 = p.bits
    mut r = 0
    if (bits & 32) != 0 && (bits & 72) == 0 && p.coros == 0 {
        // the key of a page is good again at once
        if now >= p.retry_at || p.kind == 3 {
            mut r = part_clear(p)
            mut r = buf_clear(&p.got)
            mut r = part_reset(p)
            mut r = part_begin(p)
        }
    }
}

// The part p outside groups, at the time now: the graph is over when it is
// lost, or a page away, for too long.
fn single_look(p: *Part, now: i64) (r: i64) {
    let g: *Graph = p.gr
    let bits: i64 = p.bits
    mut r = 0
    if p.again == 1 && (bits & 8) == 0 {
        if part_there(p) == 1 || (p.started_once == 0 && (bits & 32) == 0) {
            mut p.none_since = 0
        } else {
            if p.none_since == 0 {
                mut p.none_since = now
            }
            if now - p.none_since > g_group_wait * 1000000000 {
                let why: string = p.why_lost
                if why == 0 {
                    mut why = "this host does not start"
                }
                mut r = hub_over(g, why, p)
            }
        }
    }
    if p.again == 3 && p.away == 1 && (bits & 8) == 0 {
        if now - p.away_since > g_group_wait * 1000000000 {
            mut r = hub_over(g, "the page went away", p)
        }
    }
}

// The group whose first part is p, at the time now: the graph is over when
// no host of it is there for too long.
fn group_look(p: *Part, now: i64) (r: i64) {
    let g: *Graph = p.gr
    let group: i64 = p.group
    let i: i64 = 0
    let there: i64 = 0      // hosts that are ready, or have done their work
    let open: i64 = 0       // places that a page may take
    let maybe: i64 = 0      // hosts that are not lost for good
    let fresh: i64 = 0      // hosts that were not lost yet
    let why: i64 = 0
    mut r = 0
    while i < g.nparts {
        let q: *Part = hub_part(g, i)
        if q.group == group {
            let bits: i64 = q.bits
            if part_there(q) == 1 || (bits & 8) != 0 {
                mut there = there + 1
            }
            if q.kind == 3 {
                mut open = open + 1
            }
            if (bits & 64) == 0 {
                mut maybe = maybe + 1
            }
            if q.why_lost == 0 {
                mut fresh = fresh + 1
            } else {
                mut why = q.why_lost
            }
        }
        mut i = i + 1
    }
    if there > 0 {
        mut p.none_since = 0
    } else {
        if p.none_since == 0 {
            mut p.none_since = now
        }
        let over: i64 = 0
        if g.state + g.taken_over == 0 {
            // before the start: every host was tried once
            if open == 0 && fresh == 0 {
                mut over = 1
            }
        } else if now - p.none_since > g_group_wait * 1000000000 || maybe == 0 {
            mut over = 1
        }
        if over == 1 && why != 0 {
            let s: i64 = cat("no host of this group is left: ", why, 0)
            mut r = hub_over_at(g, s, p.hosts)
            mut r = cat_free(s)
        }
    }
}

// Looks after the groups of the graph g, every second and when something
// happens.
coro hub_groups(g: *Graph) {
    let l = link_new(4, 0, g.groups_wake)
    let i: i64 = 0
    let e: i64 = 0
    while g.state < 2 {
        let now: i64 = __clock_ns()
        mut e = stand_slept(g, now)
        mut i = 0
        while i < g.nparts && g.state < 2 {
            let p: *Part = hub_part(g, i)
            if p.group != 0 || p.again == 1 {
                mut e = group_part(p, now)
            }
            if p.group == 0 && p.again > 0 {
                mut e = single_look(p, now)
            }
            if p.group == i + 1 {
                mut e = group_look(p, now)
            }
            mut i = i + 1
        }
        if g.standby == 1 && g.state < 2 {
            mut e = stand_look(g, now)
        }
        if g.state < 2 {
            if __chan_wait_recv(g.groups_wake) == 1 {
                mut e = __chan_recv(g.groups_wake)
            }
        }
    }
    mut e = link_drop(l)
    mut e = hub_less(g)
}

// === Starting a graph ===

// The time limit.
coro hub_timer(g: *Graph) {
    let fd: i64 = proc_pair_fd(i64(&g.timer_fd), 0)
    let e: i64 = io_wait_read(fd)
    let n: i64 = net_recv(fd, g.wake + 16, 0)
    mut e = proc_end(g.timer)
    mut g.timer = 0
    if g.state < 2 {
        mut g.time_over = 1
    }
    mut e = hub_over(g, "the time is over", 0)
    mut e = hub_less(g)
}

// The end of the client.
coro hub_watch(g: *Graph, cfd: i64) {
    let e: i64 = io_wait_read(cfd)
    if net_gone(cfd) == 1 {
        mut g.run.why = 2
        mut e = hub_over(g, "the client went away", 0)
    }
    mut g.looked = 0
    mut e = hub_wake(g)
}

// A new graph for the request of c with the program id.
fn hub_new(c: *Http, id: i64, args: i64, seconds: i64) (r: *Graph) {
    mut r = __malloc(__size_of(Graph))
    mut r.client = c
    mut r.parts = __malloc(32 * __size_of(Part))
    mut r.args = args
    mut r.seconds = seconds
    mut r.wake = __chan_create(1)
    mut r.behind_wake = __chan_create(1)
    mut r.timer_fd = -1
    mut r.ck_bell = -1
    mut r.ck_ring = -1
    let e: i64 = buf_init(&r.desc, 4096)
    mut e = buf_copy(i64(&r.id), id, 64)
    mut r.next = g_graphs
    mut g_graphs = r
}

// Every coroutine of the graph g has ended: give all back.
fn hub_free(g: *Graph) (r: i64) {
    let i: i64 = 0
    let k: i64 = 0
    // out of the list
    if g_graphs == g {
        mut g_graphs = g.next
    } else {
        let h: *Graph = g_graphs
        while h != 0 {
            if __mem_load(h + 8) == g {
                __mem_store(h + 8, g.next)
            }
            mut h = __mem_load(h + 8)
        }
    }
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        mut r = part_clear(p)
        mut r = buf_free(&p.got)
        if p.name != p.hosts {
            mut r = cat_free(p.name)
        }
        mut r = cat_free(p.hosts)
        if p.why_lost != 0 {
            mut r = cat_free(p.why_lost)
        }
        mut r = buf_free(&p.frames)
        if p.again == 1 {
            mut r = again_free(g, p)
        }
        if p.cpu != 0 {
            mut r = cat_free(p.cpu)
        }
        if p.needs != 0 {
            mut r = cat_free(p.needs)
        }
        mut k = 0
        while k < g.nedges {
            let m: i64 = hub_cell(g, k, i).work
            while m != 0 {
                let next: i64 = __mem_load(m + WK_NEXT)
                mut r = msg_free(__mem_load(m + WK_PEND))
                mut r = msg_free(m)
                mut m = next
            }
            mut k = k + 1
        }
        if p.url != 0 {
            mut r = cat_free(p.url)
            // (cat_free counts its bytes: the length may be known)
            mut r = cat_free(public(p.token))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g.nedges {
        mut r = buf_free(&edge_of(g, i).queue)
        mut r = cat_free(edge_of(g, i).name)
        if edge_of(g, i).nrefs > 0 {
            mut r = __release(edge_of(g, i).refs, edge_of(g, i).nrefs * 16)
        }
        mut i = i + 1
    }
    mut r = memo_free_all(g)
    mut r = buf_free(&g.pend)
    if g.nedges > 0 {
        mut r = __release(g.edges, g.nedges * __size_of(Edge))
        mut r = __release(g.cells, g.nedges * 32 * __size_of(Cell))
    }
    if g.deps != 0 {
        mut r = __release(g.deps, g_dep_room * __size_of(Dep))
    }
    if g.groups_wake != 0 {
        mut r = __chan_free(g.groups_wake)
    }
    mut r = part_close(i64(&g.timer_fd), 0)
    mut r = part_close(i64(&g.timer_fd), 1)
    // checkpoint.al
    mut r = hub_ck_free(g)
    mut r = __release(g.parts, 32 * __size_of(Part))
    mut r = __release(g.args, __mem_load(g.args))
    mut r = __chan_free(g.wake)
    mut r = __chan_free(g.behind_wake)
    if g.why != 0 {
        mut r = cat_free(g.why)
    }
    if g.why_hosts != 0 {
        mut r = cat_free(g.why_hosts)
    }
    if g.standby == 1 {
        // the file of the parts of its records in the store (again.al)
        mut r = rec_forget(g)
        mut r = stand_free(g)
        mut r = http_close(g.client)
    }
    if g.dlinks != 0 {
        mut r = direct_free(g)
    }
    mut r = obj_free(g)
    mut r = writer_free(g.writer)
    mut r = buf_free(&g.desc)
    mut r = __release(g, __size_of(Graph))
}

// The string in the node n of the JSON text s, as a string of its own.
fn hub_string(s: [u8], tape: [i64], n: i64) (r: i64) {
    let t: [u8] = make([u8], json_str_max(tape, n) + 1)
    let k: i64 = json_str(s, tape, n, t)
    if k < 0 {
        mut k = 0
    }
    mut t[k] = 0
    mut r = cat(t.ptr, 0, 0)
    mut k = __release(t.ptr, t.len)
}

// The arguments of the body of a request, as run_args gives them; the
// nodes of the array "args" are strings or numbers.
fn hub_args(s: [u8], tape: [i64]) (r: i64) {
    let list: i64 = json_member(s, tape, 0, "args")
    let n: i64 = 0
    let size: i64 = 8 + 1003 * 8 + s.len + 64
    let i: i64 = 0
    mut r = 0
    if list >= 0 {
        mut n = json_count(tape, list)
        if json_kind(tape, list) != JSON_ARRAY || n > 1000 {
            mut n = -1
        }
    }
    if n >= 0 {
        mut r = __malloc(size)
        __mem_store(r, size)
        // the name is filled in for each part
        __mem_store(r + 8, "program")
        let text: i64 = r + 8 + 1003 * 8
        let room: i64 = s.len + 64
        let ok: i64 = 1
        while i < n {
            let a: i64 = json_item(tape, list, i)
            let k: i64 = 0
            __mem_store(r + 16 + i * 8, text)
            if json_kind(tape, a) == JSON_STRING {
                mut k = json_str(s, tape, a, view([u8], text, room - 1))
            } else if json_kind(tape, a) == JSON_NUMBER {
                let from: i64 = tape[a * 4 + 1]
                mut k = tape[a * 4 + 2] - from
                let e: i64 = buf_copy(text, s.ptr + from, k)
            } else {
                mut ok = 0
            }
            if k < 0 {
                mut k = 0
            }
            __byte_store(text, k, 0)
            mut text = text + k + 1
            mut room = room - k - 1
            mut i = i + 1
        }
        if ok == 0 {
            mut r = __release(r, size)
            mut r = 0
        }
    }
}

// A new part of the graph g for the host named name.
fn hub_part_new(g: *Graph, name: i64, kind: i64) (r: *Part) {
    let n: i64 = g.nparts
    mut r = 0
    if n < 32 {
        mut r = hub_part(g, n)
        mut g.nparts = n + 1
        mut r.gr = g
        mut r.no = n
        mut r.hosts = cat(name, 0, 0)
        mut r.name = r.hosts
        mut r.kind = kind
        let k: i64 = 0
        while k < 4 {
            __mem_store(i64(&r.fds) + k * 8, -1)
            mut k = k + 1
        }
        mut r.sock = 0
        mut k = buf_init(&r.got, 4096)
    }
}

// The host named name is in the part p too.
fn hub_part_more(p: *Part, name: i64) (r: i64) {
    let old: i64 = p.hosts
    mut p.hosts = cat(old, "+", name)
    mut p.name = p.hosts
    mut r = cat_free(old)
}

// 1 when the part p has the host named name.
fn hub_part_has(p: *Part, name: [u8]) (r: i64) {
    let s: [u8] = cs(p.hosts)
    let i: i64 = 0
    let from: i64 = 0
    mut r = 0
    while i <= s.len {
        if at(s, i) == '+' || i == s.len {
            if hub_same(s[from..i], name) == 1 {
                mut r = 1
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// The part that has the host named name, or -1.
fn hub_find_host(g: *Graph, name: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = -1
    while i < g.nparts {
        if hub_part_has(hub_part(g, i), name) == 1 {
            mut r = i
        }
        mut i = i + 1
    }
}

// The part of the kind with the address text url (0: of this daemon), or
// 0.  A host of a group shares its part with no other one.
fn hub_find_kind(g: *Graph, kind: i64, url: i64) (r: *Part) {
    let i: i64 = 0
    mut r = 0
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if p.kind == kind && p.group == 0 && r == 0 {
            if url == 0 {
                mut r = p
            } else if same(cs(p.url), url) == 1 {
                mut r = p
            }
        }
        mut i = i + 1
    }
}

// The address "http://HOST:PORT" of a daemon goes into the part p: 1, or
// 0 when it is none.  HOST is an IP address or localhost.
fn far_url(p: *Part, url: i64) (r: i64) {
    let s: [u8] = cs(url)
    let end: i64 = 0
    let port: i64 = 0
    mut r = 0
    if s.len > 7 {
        if http_same(s.ptr, 7, "http://") == 1 {
            mut s = s[7..]
            if at(s, s.len - 1) == '/' {
                mut s = s[..s.len - 1]
            }
            mut end = s.len
            while end > 0 && at(s, end - 1) != ':' {
                mut end = end - 1
            }
            if end > 1 {
                mut port = number(s[end..])
                mut s = s[..end - 1]
                if at(s, 0) == '[' && at(s, s.len - 1) == ']' {
                    mut s = s[1..s.len - 1]
                }
                if same(s, "localhost") == 1 {
                    mut s = cs("127.0.0.1")
                }
                if port > 0 && port < 65536 {
                    if net_ip_parse(s, &p.ip) >= 0 {
                        mut p.port = port
                        mut r = 1
                    }
                }
            }
        }
    }
}

// The line of the daemon named name in the file DIR/hosts ("NAME URL
// TOKEN"): 1, and its address and its token are the strings g_host_url
// and g_host_token, or 0.
let g_host_url: i64 = 0
let g_host_token: i64 = 0
fn hosts_file(name: [u8]) (r: i64) {
    let path: i64 = cat(g_dir, "/hosts", 0)
    let s: [u8] = read_file(path)
    let i: i64 = 0
    let word: i64 = 0
    let from: i64 = 0
    let hit: i64 = 0
    let e: i64 = cat_free(path)
    mut r = 0
    while i <= s.len && r == 0 {
        let c: i64 = at(s, i)
        if c <= 32 {
            if i > from {
                let w: [u8] = s[from..i]
                if word == 0 {
                    mut hit = hub_same(w, name)
                }
                if hit == 1 && word == 1 {
                    mut g_host_url = hub_copy(w)
                }
                if hit == 1 && word == 2 {
                    mut g_host_token = hub_copy(w)
                    mut r = 1
                }
                mut word = word + 1
            }
            mut from = i + 1
            if c == '\n' {
                mut word = 0
                mut hit = 0
            }
        }
        mut i = i + 1
    }
    if s.len > 0 {
        mut e = __os_release(s.ptr, s.len)
    }
}

// The bytes of w as a string of its own.
fn hub_copy(w: [u8]) (r: i64) {
    mut r = __malloc(w.len + 1)
    let e: i64 = buf_copy(r, w.ptr, w.len)
    __byte_store(r, w.len, 0)
}

// The group named name runs on the hosts that the list v of the request s
// names: one part for each.  It may be one place without a list, or
// nothing (-1): here.  1, or 0 after an error.
fn hub_places(g: *Graph, c: *Http, name: i64, s: [u8], tape: [i64], v: i64) (r: i64) {
    let first: i64 = g.nparts + 1
    let n: i64 = 1
    let i: i64 = 0
    let list: i64 = 0
    let b: i64 = __alloca(32)
    let e: i64 = 0
    let members: *Buf = 0   // the nodes of a group of the overlay network
    if v >= 0 {
        if json_kind(tape, v) == JSON_ARRAY {
            mut list = 1
            mut n = json_count(tape, v)
        }
        if json_kind(tape, v) == JSON_STRING && g_ov != 0 {
            let w: i64 = hub_string(s, tape, v)
            let wv: [u8] = cs(w)
            if wv.len > 10 && same(wv[..10], "net:group:") == 1 {
                // every node of the group that the map has
                mut members = cert_buf(256)
                mut n = ov_map_group(g_ov, wv[10..], members)
                mut e = buf_byte(members, ',')
            }
            mut e = cat_free(w)
        }
    }
    mut r = 1
    if n < 1 {
        mut r = 0
        mut e = hub_refuse(c, 400, "hosts: the list of places is empty: ", name)
    }
    let from: i64 = 0
    while i < n && r == 1 {
        let o: i64 = v
        if list == 1 {
            mut o = json_item(tape, v, i)
        }
        if members != 0 {
            let mv: [u8] = buf_view(members)
            let to: i64 = from
            while to < mv.len && mv[to] != ',' {
                mut to = to + 1
            }
            mut r = hub_place_node(g, c, name, mv[from..to], first)
            mut from = to + 1
        } else {
            mut r = hub_place(g, c, name, s, tape, o, first)
        }
        if r == 1 {
            let p: *Part = hub_part(g, first - 1 + i)
            mut e = buf_init(b, 64)
            mut e = buf_str(b, name)
            mut e = buf_byte(b, '[')
            mut e = buf_num(b, i)
            mut e = buf_str(b, "]")
            mut e = buf_byte(b, 0)
            mut p.name = cat(buf_ptr(b), 0, 0)
            mut e = buf_free(b)
        }
        mut i = i + 1
    }
    if members != 0 {
        cert_buf_free(members)
    }
}

// The host named name runs where the node v of the request s says (-1:
// nothing is said, so here); group is that of the part, or 0.  1, or 0
// after the answer for c: an error.
fn hub_place(g: *Graph, c: *Http, name: i64, s: [u8], tape: [i64], v: i64, group: i64) (r: i64) {
    let p: *Part = 0
    let kind: i64 = 0
    let url: i64 = 0
    let token: i64 = 0
    let ov: i64 = 0         // a node of the overlay network: its name
    let relayed: i64 = 0    // 1: reached through a relay
    let e: i64 = 0
    if v < 0 {
        mut kind = 1
    } else {
        if json_kind(tape, v) == JSON_STRING {
            if json_str_is(s, tape, v, "here") == 1 {
                mut kind = 1
            } else if json_str_is(s, tape, v, "join") == 1 {
                mut kind = 3
            } else {
                let w: i64 = hub_string(s, tape, v)
                let wv: [u8] = cs(w)
                if wv.len > 4 && same(wv[..4], "net:") == 1 {
                    // a node of the overlay network (net.al), at the
                    // address that the map has for it
                    mut kind = -1
                    mut ov = hub_copy(wv[4..])
                    mut (url, relayed) = ovd_url(wv[4..])
                    if url != 0 {
                        mut kind = 2
                        mut token = cat("", 0, 0)
                    }
                } else if hosts_file(wv) == 1 {
                    mut kind = 2
                    mut url = g_host_url
                    mut token = g_host_token
                } else if g_ov != 0 {
                    // a name that the map has
                    mut (url, relayed) = ovd_url(wv)
                    if url != 0 {
                        mut kind = 2
                        mut ov = hub_copy(wv)
                        mut token = cat("", 0, 0)
                    }
                }
                mut e = cat_free(w)
            }
        }
        if json_kind(tape, v) == JSON_OBJECT {
            mut url = json_member(s, tape, v, "url")
            mut token = json_member(s, tape, v, "token")
            if url >= 0 && token >= 0 {
                mut url = hub_string(s, tape, url)
                mut token = hub_string(s, tape, token)
                mut kind = 2
            }
        }
    }
    mut r = hub_place_make(g, c, name, kind, url, token, ov, group, relayed)
}

// The node of the overlay network named node (net.al) as a place of the
// group (the number of its first part).  1, or 0 after the answer for c:
// an error.
fn hub_place_node(g: *Graph, c: *Http, name: i64, node: [u8], group: i64) (r: i64) {
    let (url, relayed) = ovd_url(node)
    let kind: i64 = -1
    let token: i64 = 0
    if url != 0 {
        mut kind = 2
        mut token = cat("", 0, 0)
    }
    mut r = hub_place_make(g, c, name, kind, url, token, hub_copy(node), group, relayed)
}

// The part of the host named name: kind 1 here, 2 another daemon at url
// with the token (or the node ov of the overlay network), 3 a page; -1 a
// node that the map does not have, 0 nothing that is known.  It frees url,
// token and ov.  1, or 0 after the answer for c: an error.
fn hub_place_make(g: *Graph, c: *Http, name: i64, kind: i64, url: i64, token: i64, ov: i64, group: i64, relayed: i64) (r: i64) {
    let p: *Part = 0
    let e: i64 = 0
    mut r = 0
    if kind == -1 {
        if g_ov == 0 {
            mut e = hub_refuse(c, 400, "hosts: this daemon is no node of an overlay network (--net): ", name)
        } else {
            mut e = hub_refuse(c, 400, "hosts: the map of the network has no address for the node of this host, and no relay that this daemon is attached to has it: ", name)
        }
    } else if kind == 0 {
        mut e = hub_refuse(c, 400, "hosts: a host is \"here\", \"join\", the name of a daemon in the file hosts, a node \"net:NAME\" of the overlay network, or {\"url\":...,\"token\":...}, and for a group a list of them (or \"net:group:NAME\"): ", name)
    } else {
        if kind != 3 && group == 0 {
            mut p = hub_find_kind(g, kind, url)
        }
        if p != 0 {
            mut r = hub_part_more(p, name)
            mut r = 1
        } else {
            mut p = hub_part_new(g, name, kind)
            if p == 0 {
                mut e = hub_refuse(c, 400, "more than 32 hosts in a graph", 0)
            } else {
                mut r = 1
                mut p.group = group
                if kind == 2 {
                    mut p.url = cat(url, 0, 0)
                    mut p.token = cat(token, 0, 0)
                    mut p.token_len = buf_cstr_len(token)
                    if ov != 0 {
                        mut p.ov_name = cat(ov, 0, 0)
                        mut p.ov_relay = relayed
                    }
                    if far_url(p, url) == 0 {
                        mut r = 0
                        mut e = hub_refuse(c, 400, "hosts: not an address like http://192.0.2.1:3386: ", url)
                    }
                }
                if kind == 3 {
                    mut r = hub_key(i64(&p.key))
                }
            }
        }
        if kind == 2 {
            mut e = cat_free(url)
            mut e = cat_free(token)
        }
    }
    if ov != 0 {
        mut e = cat_free(ov)
    }
}

// A key that nobody can guess: 32 digits and a zero byte at address a.
fn hub_key(a: i64) (r: i64) {
    let raw: i64 = __alloca(16)
    let n: i64 = __random(raw, 16)
    let i: i64 = 0
    while i < 16 {
        let v: i64 = __byte_load(raw, i)
        __byte_store(a, i * 2, __byte_load("0123456789abcdef", v >> 4))
        __byte_store(a, i * 2 + 1, __byte_load("0123456789abcdef", v & 15))
        mut i = i + 1
    }
    __byte_store(a, 32, 0)
    mut r = 1
    if n != 0 {
        // no random bytes: no page can join
        __byte_store(a, 0, 0)
        mut r = 0
    }
}

// The answer {"error":TEXT NAME}.
fn hub_refuse(c: *Http, status: i64, text: string, name: i64) (r: i64) {
    let t: i64 = cat(text, name, 0)
    mut r = refuse(c, status, t)
    mut r = cat_free(t)
}

// One more entry of the list g.deps: 1, or 0 when it is full.
let g_dep_room: i64 = 8192
fn hub_dep(g: *Graph, group: i64, writes: i64, reads: i64) (r: i64) {
    let n: i64 = g.ndeps
    mut r = 0
    if g.deps == 0 {
        mut g.deps = __malloc(g_dep_room * __size_of(Dep))
    }
    if n < g_dep_room {
        let d: *Dep = &g.deps[n]
        mut d.group = group
        mut d.writes = writes
        mut d.reads = reads
        mut g.ndeps = n + 1
        mut r = 1
    }
}

// The edges of the description d and the nodes at their ends, as cells.
// Every host has its part.  0 when the description is none.
fn hub_edges(g: *Graph, d: [u8], tape: [i64]) (r: i64) {
    let edges: i64 = json_member(d, tape, 0, "edges")
    let nodes: i64 = json_member(d, tape, 0, "nodes")
    let n: i64 = json_count(tape, edges)
    let i: i64 = 0
    let k: i64 = 0
    mut r = 1
    if n > 4096 {
        mut r = 0
        mut n = 0
    }
    if n > 0 {
        mut g.nedges = n
        mut g.edges = __malloc(n * __size_of(Edge))
        mut g.cells = __malloc(n * 32 * __size_of(Cell))
    }
    while i < n {
        let x: *Edge = edge_of(g, i)
        let o: i64 = json_item(tape, edges, i)
        mut x.name = hub_string(d, tape, json_member(d, tape, o, "name"))
        mut x.msgs = json_str_is(d, tape, json_member(d, tape, o, "type"), "msg")
        mut x.size = json_int(d, tape, json_member(d, tape, o, "size"))
        mut k = buf_init(&x.queue, 4096)
        if x.size < 1 || x.size > 1048576 {
            mut r = 0
        }
        // where its values name objects of the store (replicas.al)
        mut k = json_member(d, tape, o, "refs")
        if k >= 0 {
            let refs: i64 = hub_string(d, tape, k)
            mut k = edge_refs(x, cs(refs))
            mut k = cat_free(refs)
        }
        mut i = i + 1
    }
    mut i = 0
    while i < json_count(tape, nodes) {
        let o: i64 = json_item(tape, nodes, i)
        let host: i64 = hub_string(d, tape, json_member(d, tape, o, "host"))
        let part: i64 = hub_find_host(g, cs(host))
        let way: i64 = 0
        let group: i64 = 0
        let reads: i64 = -1
        if part >= 0 {
            mut group = hub_part(g, part).group
        }
        if group != 0 {
            mut k = json_member(d, tape, o, "reads")
            if json_count(tape, k) == 1 {
                mut reads = json_int(d, tape, json_item(tape, k, 0))
            }
            if reads < 0 || reads >= n || hub_dep(g, group, -1, reads) == 0 {
                mut r = 0
                mut group = 0
            }
        }
        if group != 0 && json_member(d, tape, o, "memo") >= 0 {
            // a node on a group that says memo: the hub keeps its calls
            // (memo.al)
            mut k = memo_node(g, d, tape, o, group, reads)
        }
        while way < 2 {
            let list: i64 = json_member(d, tape, o, "writes")
            if way == 1 {
                mut list = json_member(d, tape, o, "reads")
            }
            mut k = 0
            while k < json_count(tape, list) {
                let e: i64 = json_int(d, tape, json_item(tape, list, k))
                if e < 0 || e >= n || part < 0 {
                    mut r = 0
                } else if group == 0 {
                    __mem_store(hub_cell(g, e, part) + way * 8, 1)
                } else {
                    // for every host of the group: it is not there yet
                    let q: i64 = 0
                    while q < g.nparts {
                        if hub_part(g, q).group == group {
                            __mem_store(hub_cell(g, e, q) + way * 8, 3 + way * 2)
                        }
                        mut q = q + 1
                    }
                    let ex = edge_of(g, e)
                    mut ex.hub = 1
                    if way == 0 {
                        mut ex.group = 1
                        if hub_dep(g, group, e, reads) == 0 {
                            mut r = 0
                        }
                    }
                }
                mut k = k + 1
            }
            mut way = way + 1
        }
        mut k = cat_free(host)
        mut i = i + 1
    }
    // the edges with more than one part go over the hub
    mut i = 0
    while i < n {
        let used: i64 = 0
        mut k = 0
        while k < g.nparts {
            let cell: *Cell = hub_cell(g, i, k)
            if cell.writes + cell.reads > 0 {
                mut used = used + 1
            }
            mut k = k + 1
        }
        if used > 1 {
            let ex = edge_of(g, i)
            mut ex.hub = 1
        }
        mut i = i + 1
    }
    mut k = memo_edges(g, d, tape)
}

// POST /v1/programs/ID/graph, first step: start the program so that it
// describes its graph.  The record of that process, as of a translation,
// or 0 when the answer is an error.
fn hub_ask(c: *Http, id: i64) (r: *Load) {
    let s: [u8] = http_body(c)
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let path: i64 = program_path(id)
    let pair: i64 = __alloca(16)
    let fds: i64 = __alloca(32)
    let seconds: i64 = g_max_seconds
    let args: i64 = 0
    let e: i64 = 0
    mut r = 0
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else if json_parse(s, tape) < 1 {
        mut e = refuse(c, 400, "the body is no JSON object: {\"hosts\":{NAME:PLACE,...},\"args\":[...],\"seconds\":N}")
    } else if json_kind(tape, 0) != JSON_OBJECT {
        mut e = refuse(c, 400, "the body is no JSON object: {\"hosts\":{NAME:PLACE,...},\"args\":[...],\"seconds\":N}")
    } else {
        mut e = json_member(s, tape, 0, "seconds")
        if e >= 0 {
            mut seconds = json_int(s, tape, e)
            if json_kind(tape, e) != JSON_NUMBER || seconds < 1 || (g_max_seconds > 0 && seconds > g_max_seconds) {
                mut seconds = -1
            }
        }
        mut e = json_member(s, tape, 0, "hosts")
        if e >= 0 {
            if json_kind(tape, e) != JSON_OBJECT {
                mut seconds = -2
            }
        }
        mut args = hub_args(s, tape)
        if seconds == -1 {
            mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
        } else if seconds == -2 {
            mut e = refuse(c, 400, "hosts: not an object of names and places")
        } else if args == 0 {
            mut e = refuse(c, 400, "args: not a list of at most 1000 texts and numbers")
        } else if g_nruns >= g_max_runs {
            mut e = refuse(c, 503, "as many programs run as this daemon allows")
        } else {
            let pid: i64 = -1
            if proc_pair(pair) >= 0 {
                let fd: i64 = proc_pair_fd(pair, 1)
                let null: i64 = __os_open("/dev/null", 2)
                __mem_store(fds, null)
                __mem_store(fds + 8, fd)
                __mem_store(fds + 16, fd)
                __mem_store(fds + 24, fd)
                // program --graph ARGUMENT...
                let argv: i64 = __malloc(1008 * 8)
                __mem_store(argv, "program")
                __mem_store(argv + 8, "--graph")
                mut e = buf_copy(argv + 16, args + 16, 1002 * 8)
                mut pid = proc_start(path, argv, g_files, fds, 60)
                mut e = __release(argv, 1008 * 8)
                mut e = __os_close(null)
                mut e = net_close(fd)
                if pid < 0 {
                    mut e = net_close(proc_pair_fd(pair, 0))
                }
            }
            if pid < 0 {
                mut e = refuse(c, 500, "no room for the run (processes or descriptors)")
            } else {
                mut r = __malloc(__size_of(Load))
                mut r.proc = pid
                mut r.fd = proc_pair_fd(pair, 0)
                mut r.source = args
                mut r.out = seconds
                mut e = buf_init(&r.got, 4096)
            }
        }
        if r == 0 && args != 0 {
            mut e = __release(args, __mem_load(args))
        }
    }
    mut e = cat_free(path)
    mut e = __release(tape.ptr, tape.len * 8)
}

// The program has described its graph (t is the record of hub_ask): start
// the parts.  The graph, or 0 when the answer is an error.
fn hub_start(c: *Http, t: *Load, id: i64) (r: *Graph) {
    let s: [u8] = http_body(c)
    let b: *Buf = &t.got
    let k: i64 = -1
    let e: i64 = proc_end(t.proc)
    let i: i64 = 0
    let ok: i64 = 0
    mut e = net_close(t.fd)
    if buf_len(b) >= 8 {
        mut e = buf_cut(b, buf_len(b) - 8)
        mut k = __mem_load(buf_ptr(b) + buf_len(b))
    }
    // the line end behind the description
    if buf_len(b) > 0 {
        if __byte_load(buf_ptr(b), buf_len(b) - 1) == '\n' {
            mut e = buf_cut(b, buf_len(b) - 1)
        }
    }
    let g: *Graph = hub_new(c, id, t.source, t.out)
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let desc: [i64] = make([i64], json_tape_words(buf_len(b)))
    let d: [u8] = buf_view(b)
    mut e = json_parse(s, tape)
    let hosts: i64 = json_member(s, tape, 0, "hosts")
    let nodes: i64 = -1
    let version: i64 = 2
    mut r = 0
    if k == 0 {
        if json_parse(d, desc) > 0 {
            if json_kind(desc, 0) == JSON_OBJECT && json_member(d, desc, 0, "graph") > 0 {
                mut nodes = json_member(d, desc, 0, "nodes")
                mut version = json_member(d, desc, 0, "version")
                if version > 0 {
                    mut version = json_int(d, desc, version)
                }
            }
        }
    }
    if nodes < 0 {
        if k == 1 {
            // what the program said
            mut e = buf_byte(b, 0)
            mut e = refuse(c, 400, buf_ptr(b))
        } else {
            mut e = refuse(c, 400, "this program has no graph of coroutines (run it with /run)")
        }
    } else {
        mut e = buf_add(&g.desc, d)
        mut ok = 1
        if version != 2 {
            mut ok = 0
            mut e = refuse(c, 400, "lib/graph.al of this program and this daemon are not of the same version")
        }
        // a part for every host, in the order of the nodes
        while i < json_count(desc, nodes) && ok == 1 {
            let name: i64 = hub_string(d, desc, json_member(d, desc, json_item(desc, nodes, i), "host"))
            let group: i64 = json_member(d, desc, json_item(desc, nodes, i), "group")
            if hub_find_host(g, cs(name)) < 0 {
                let v: i64 = -1
                if hosts >= 0 {
                    mut v = json_member(s, tape, hosts, name)
                }
                if group >= 0 {
                    mut ok = hub_places(g, c, name, s, tape, v)
                } else {
                    mut ok = hub_place(g, c, name, s, tape, v, 0)
                }
            }
            mut e = cat_free(name)
            mut i = i + 1
        }
        if ok == 1 && hosts >= 0 {
            // a place for a host that no node has is a mistake
            let m: i64 = hosts + 1
            mut i = 0
            while i < json_count(tape, hosts) && ok == 1 {
                let name: i64 = hub_string(s, tape, m)
                if hub_find_host(g, cs(name)) < 0 {
                    mut ok = 0
                    mut e = hub_refuse(c, 400, "hosts: no node of the graph is on this host: ", name)
                }
                mut e = cat_free(name)
                mut m = json_next(tape, json_next(tape, m))
                mut i = i + 1
            }
        }
        if ok == 1 {
            mut ok = hub_edges(g, d, desc)
            if ok == 0 {
                mut e = refuse(c, 500, "the description of the graph makes no sense")
            }
        }
        // what the nodes of each part need (needs.al)
        if ok == 1 {
            mut ok = hub_part_needs(g, d, desc)
            if ok == 0 {
                mut e = refuse(c, 400, "the needs of a node make no sense")
            }
        }
        // references to the store stay on one machine (needs.al)
        if ok == 1 {
            let why: i64 = hub_refs(g, d, desc)
            if why != 0 {
                mut ok = 0
                mut e = refuse(c, 409, why)
                mut e = cat_free(why)
            }
        }
        let others: i64 = json_member(s, tape, 0, "standby")
        if ok == 1 && others >= 0 {
            mut ok = stand_places(g, c, s, tape, others)
            mut e = stand_setup(g)
            mut e = again_setup(g, d, desc)
            mut e = hub_key(i64(&g.key))
            mut g.client = http_open(-1, 65536)
        }
        // on how many daemons the objects of a result of a group are
        // before it counts (replicas.al)
        mut g.replicas = 2
        let copies: i64 = json_member(s, tape, 0, "replicas")
        if ok == 1 && copies >= 0 {
            mut g.replicas = json_int(s, tape, copies)
            if json_kind(tape, copies) != JSON_NUMBER || g.replicas < 1 || g.replicas > 8 {
                mut ok = 0
                mut e = refuse(c, 400, "replicas: on how many hosts the objects of a result of a group are before it counts, 1 to 8 (2 without it)")
            }
        }
        // the link of the run for objects, with the other daemons
        // (store.al)
        if ok == 1 {
            mut e = obj_plan(g)
        }
        // edges directly between daemons (direct.al)
        let direct: i64 = json_member(s, tape, 0, "direct")
        if ok == 1 && direct >= 0 {
            if json_bool(tape, direct) == 1 {
                mut g.direct = 1
                mut ok = direct_plan(g)
            }
        }
        // checkpoints (checkpoint.al)
        if ok == 1 {
            mut ok = hub_ck_ask(g, c, s, tape)
        }
    }
    mut e = buf_free(b)
    mut e = __release(t, __size_of(Load))
    mut e = __release(tape.ptr, tape.len * 8)
    mut e = __release(desc.ptr, desc.len * 8)
    if ok == 1 {
        mut r = g
        let j: *Run = run_new(c, id)
        mut g.run = j
        mut j.gr = g
        if g.standby == 0 {
            mut e = http_last(c)
            mut e = http_head(c, 200, "application/x-ndjson", -1, "Cache-Control: no-store\r\n")
            mut g.writer = writer_new(g, 0, http_fd(c), c, 0)
        }
        mut e = hub_first(g)
        mut e = hub_launch(g)
    } else {
        mut e = hub_free(g)
    }
}

// The first lines of the answer: the run, the keys for pages, and the
// graph.
fn hub_first(g: *Graph) (r: i64) {
    let b = hub_scratch(g)
    let i: i64 = 0
    let n: i64 = 0
    let open: i64 = 0       // the group whose list of keys is open
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"run\":")
    mut r = buf_num(b, g.run.no)
    if g.standby == 1 {
        mut r = buf_str(b, ",\"key\":")
        mut r = json_put_cstr(b, i64(&g.key))
    }
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if p.kind == 3 {
            let group: i64 = p.group
            if open != 0 && open != group { mut r = buf_byte(b, ']') }
            if n == 0 { mut r = buf_str(b, ",\"join\":{") } else { mut r = buf_byte(b, ',') }
            if group == 0 || group != open {
                mut r = json_put_cstr(b, p.hosts)
                mut r = buf_byte(b, ':')
                if group != 0 { mut r = buf_byte(b, '[') }
            }
            mut open = group
            mut r = json_put_cstr(b, i64(&p.key))
            mut n = n + 1
        }
        mut i = i + 1
    }
    if open != 0 { mut r = buf_byte(b, ']') }
    if n > 0 {
        mut r = buf_byte(b, '}')
    }
    mut r = buf_str(b, ",\"graph\":")
    mut r = buf_add(b, buf_view(&g.desc))
    mut r = buf_byte(b, '}')
    mut r = hub_say(g, b)
}

// Start the processes, connect to the other daemons, and start the timer
// and the look at the client.
fn hub_launch(g: *Graph) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if g.standby == 0 {
        mut g.looked = 1
        mut r = spawn(g_q, __coro_create(hub_watch, g, http_fd(g.client)))
    }
    mut r = hub_work(g)
    while i < g.nparts && g.state < 2 {
        let p: *Part = hub_part(g, i)
        // a place of this daemon or a page that lacks what the nodes of
        // the part need: lost for good (needs.al)
        if hub_fit(p) == 1 {
            mut r = part_begin(p)
        }
        mut i = i + 1
    }
}

// The timer and what else looks after the graph.  A graph that this daemon
// has followed until now starts with these, too.
fn hub_work(g: *Graph) (r: i64) {
    let ms: i64 = g.seconds * 1000
    mut r = 0
    if g.standby == 1 {
        mut r = spawn(g_q, __coro_create(hub_owner, g))
        if ms > 0 {
            mut ms = ms - (__clock_ns() - g.started) / 1000000
            if ms < 1 {
                mut ms = 1
            }
        }
    }
    if g.state == 2 {
        mut ms = 0
    }
    mut g.timer_fd = -1
    if ms > 0 {
        if proc_pair(i64(&g.timer_fd)) < 0 {
            mut r = hub_over(g, "no descriptor for the timer", 0)
        } else {
            let pid: i64 = proc_timer(ms, proc_pair_fd(i64(&g.timer_fd), 1))
            mut r = part_close(i64(&g.timer_fd), 1)
            if pid < 0 {
                mut r = hub_over(g, "no process for the timer", 0)
            } else {
                mut g.timer = pid
                mut r = hub_spawn(g, __coro_create(hub_timer, g))
            }
        }
    }
    if g.ndeps > 0 || g.standby == 1 {
        if g.groups_wake == 0 {
            mut g.groups_wake = __chan_create(1)
        }
        mut r = hub_spawn(g, __coro_create(hub_groups, g))
    }
}

// A graph with a standby does not end with the connection of the client:
// this coroutine waits for its end and gives everything back.
coro hub_owner(g: *Graph) {
    let e: i64 = 0
    let l: *Link = 0
    let end: i64 = 0
    while g.state < 2 || g.coros > g.client_coros {
        mut e = __chan_recv_b(g.wake)
    }
    if g.handed_over == 0 && g.last_line == 0 {
        mut e = hub_last(g, 0)
    }
    // the client may come back for the last lines
    mut l = link_new(4, 0, g.wake)
    mut end = __clock_ns() + g_group_wait * 1000000000
    while g.handed_over + g.client_done == 0 && __clock_ns() < end {
        mut e = __chan_recv_b(g.wake)
        if g.client_part != 0 {
            mut end = __clock_ns() + g_group_wait * 1000000000
        }
        if g.handed_over == 0 {
            mut e = stand_look(g, __clock_ns())
        }
    }
    mut e = link_drop(l)
    mut e = stand_close(g)
    while g.coros + g.nclients > 0 {
        mut e = __chan_recv_b(g.wake)
    }
    mut e = run_free(g.run)
    mut e = hub_free(g)
}

// The graph is over and nothing works for it but the writer to the
// client: the last line.
fn hub_last(g: *Graph, peer: *Peer) (r: i64) {
    let c: *Http = g.client
    let j: *Run = g.run
    let b = hub_scratch(g)
    let ms: i64 = (__clock_ns() - j.started) / 1000000
    let i: i64 = 0
    let n: i64 = 0
    if peer != 0 {
        mut r = log_peer(peer)
    }
    mut r = say("graph ")
    mut r = say_num(j.no)
    mut r = say(" of ")
    mut r = __os_write(2, i64(&j.id), 12)
    if g.why != 0 {
        mut r = say(": ")
        if g.why_hosts != 0 {
            mut r = say(g.why_hosts)
            mut r = say(": ")
        }
        mut r = say(g.why)
    }
    mut r = say(", ")
    mut r = say_num(ms)
    mut r = say(" ms\n")
    mut r = buf_clear(b)
    if g.why == 0 {
        mut r = buf_str(b, "{\"status\":0")
    } else {
        mut r = buf_str(b, "{\"error\":")
        mut r = json_put_cstr(b, g.why)
        if g.why_hosts != 0 {
            mut r = buf_str(b, ",\"host\":")
            mut r = json_put_cstr(b, g.why_hosts)
        }
        if g.time_over == 1 {
            mut r = buf_str(b, ",\"reason\":\"time\"")
        }
        if j.why == 1 {
            mut r = buf_str(b, ",\"reason\":\"stopped\"")
        }
    }
    mut r = put_num(b, 0, "ms", ms)
    // what went over the edges between hosts
    mut r = buf_str(b, ",\"edges\":[")
    while i < g.nedges {
        let x: *Edge = edge_of(g, i)
        if x.hub == 1 {
            if n > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = buf_byte(b, '{')
            mut r = put_num(b, 1, "edge", i)
            mut r = buf_str(b, ",\"name\":")
            mut r = json_put_cstr(b, x.name)
            mut r = put_num(b, 0, "values", x.nvalues)
            mut r = put_num(b, 0, "bytes", x.nbytes)
            mut r = buf_byte(b, '}')
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut r = buf_byte(b, ']')
    // the values of nodes on groups that say memo: how many were done
    // before, and how many hosts did (memo.al)
    mut r = memo_last(g, b)
    // the objects that this daemon fetched from the others for its parts
    // (store.al)
    if g.ostore != 0 {
        if g.ostore.asked > 0 {
            mut r = buf_str(b, ",\"objects\":{")
            mut r = put_num(b, 1, "asked", g.ostore.asked)
            mut r = put_num(b, 0, "bytes", g.ostore.fetched)
            mut r = buf_byte(b, '}')
        }
    }
    mut r = buf_byte(b, '}')
    if g.standby == 1 {
        mut r = hub_say(g, b)
        mut r = lines_last(g)
    } else {
        mut r = hub_line(g, b)
        mut r = http_chunk_end(c)
        mut r = writer_end(g.writer, 1)
    }
}

// === A part for another daemon ===

// The word NAME=VALUE of the query q as a string of its own, or 0.
fn query_find(q: [u8], name: string) (r: i64) {
    let i: i64 = 0
    let from: i64 = 0
    let n: i64 = buf_cstr_len(name)
    mut r = 0
    while i <= q.len {
        if at(q, i) == '&' || i == q.len {
            let w: [u8] = q[from..i]
            if w.len > n && r == 0 {
                if http_same(w.ptr, n, name) == 1 && w[n] == '=' {
                    let t: i64 = __malloc(w.len - n)
                    let k: i64 = query_word(w[n + 1..], t)
                    mut r = cat(t, 0, 0)
                    mut k = __release(t, w.len - n)
                }
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// POST /v1/programs/ID/part: start the part.  The graph, or 0 when the
// answer is an error.
fn part_request(c: *Http, id: i64) (r: *Graph) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let path: i64 = program_path(id)
    let e: i64 = 0
    mut r = 0
    if q.len > 0 {
        mut q = q[1..]
    }
    let seconds: i64 = run_seconds(q)
    let args: i64 = run_args(q)
    let hosts: i64 = query_find(q, "hosts")
    let direct: i64 = query_find(q, "direct")
    let store: i64 = query_find(q, "store")
    // what the nodes of the part need (needs.al)
    let needs: i64 = query_find(q, "needs")
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else if http_header_has(c, "upgrade", "dfvm-part") == 0 || hosts == 0 {
        mut e = refuse(c, 400, "this address is for other daemons (Upgrade: dfvm-part)")
    } else if conn_secure(c) == 0 {
        mut e = refuse(c, 403, "a part of a graph needs an encrypted connection (DAEMON.md)")
    } else if seconds < 0 {
        mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
    } else if args == 0 {
        mut e = refuse(c, 400, "more than 1000 arguments")
    } else if g_nruns >= g_max_runs {
        mut e = refuse(c, 503, "as many programs run as this daemon allows")
    } else if has_part(c, needs) == 0 {
        // this machine lacks what a node of the part needs: answered
        mut e = 0
    } else {
        mut r = hub_new(c, id, args, seconds)
        mut r.only_part = 1
        // edges directly to other daemons (direct.al)
        if direct != 0 {
            if direct_take(r, direct) == 0 { mut r.ndlinks = 0 }
        }
        // the link of the run for objects, and the other daemons
        // (store.al)
        if store != 0 {
            mut e = obj_take(r, c, store)
        }
        let j: *Run = run_new(c, id)
        mut r.run = j
        mut j.gr = r
        mut e = http_last(c)
        mut r.writer = writer_new(r, 0, http_fd(c), 0, 0)
        mut r.writer.secure = conn_secure(c)
        // (the processor is a part of the key of a call that computes
        // with floats, memo.al)
        mut e = buf_str(&r.writer.buf, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: dfvm-part\r\nX-Processor: ")
        mut e = buf_str(&r.writer.buf, store_processor())
        mut e = buf_str(&r.writer.buf, "\r\n\r\n")
        let part: *Part = hub_part_new(r, hosts, 1)
        if part_start(part) == 0 {
            // as an end of the part
            mut e = hub_head(&r.writer.buf, 'Q', 0, 127, 0)
            mut e = hub_over(r, 0, 0)
        } else if r.ndlinks > 0 { mut e = direct_start(r) }
    }
    if hosts != 0 {
        mut e = cat_free(hosts)
    }
    if direct != 0 {
        mut e = cat_free(direct)
    }
    if store != 0 {
        mut e = cat_free(store)
    }
    if needs != 0 {
        mut e = cat_free(needs)
    }
    if r == 0 && args != 0 {
        mut e = __release(args, __mem_load(args))
    }
    mut e = cat_free(path)
}

// The end of a part for another daemon, for the log.
fn part_last(g: *Graph, peer: *Peer) (r: i64) {
    let j: *Run = g.run
    mut r = log_peer(peer)
    mut r = say("run ")
    mut r = say_num(j.no)
    mut r = say(" of ")
    mut r = __os_write(2, i64(&j.id), 12)
    mut r = say(", part ")
    mut r = say(hub_part(g, 0).hosts)
    if g.why != 0 {
        mut r = say(": ")
        mut r = say(g.why)
    }
    mut r = say(", ")
    mut r = say_num((__clock_ns() - j.started) / 1000000)
    mut r = say(" ms\n")
}

// Frames from the other daemon go to the part as they come.
coro part_up(g: *Graph) {
    let c: *Http = g.client
    let fd: i64 = http_fd(c)
    let w: *Writer = hub_part(g, 0).writer
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        if buf_len(&c.got) > 0 && w != 0 {
            mut e = direct_from_hub(g, w, buf_ptr(&c.got), buf_len(&c.got))
            mut e = buf_clear(&c.got)
        }
        mut e = link_reads(conn_link(c), 1)
        mut e = io_wait_read(fd)
        mut e = conn_recv(c)
        if e == 0 || e < -1 {
            mut go = 0
        }
    }
    if link_silent(conn_link(c)) == 1 {
        mut e = hub_over(g, "no sign of life from the other daemon", 0)
    } else {
        mut e = hub_over(g, "the other daemon went away", 0)
    }
    mut g.looked = 0
    mut e = hub_wake(g)
}

// === Pages ===

// The part that waits for the page with the key at the end of the path p,
// or 0; 1 when another page has this part now, or had it a moment ago, or
// this daemon only follows the graph.
fn page_part(p: [u8]) (r: i64) {
    let g: *Graph = g_graphs
    mut r = 0
    let fits: i64 = 0
    if p.len == 43 { mut fits = 1 }
    if p.len == 51 { mut fits = same(p[43..], "/program") }
    if fits == 1 {
        let key: [u8] = p[11..43]
        while g != 0 {
            let i: i64 = 0
            while i < g.nparts {
                let q: *Part = hub_part(g, i)
                if q.kind == 3 && (q.bits & 8) == 0 && g.state < 2 {
                    if hub_same(cs(i64(&q.key)), key) == 1 {
                        mut r = i64(q)
                        if (q.bits & 16) != 0 || g.follows == 1 {
                            mut r = 1
                        }
                        if q.again == 3 && q.coros > 0 {
                            mut r = 1
                        }
                    }
                }
                mut i = i + 1
            }
            mut g = g.next
        }
    }
}

// GET /v1/graphs/KEY: the host and the arguments of the part that waits
// for a page.  With /program: the program.
fn page_about(c: *Http, p: *Part) (r: i64) {
    let g: *Graph = p.gr
    if http_path(c).len > 43 {
        let path: i64 = program_text(i64(&g.id))
        let s: [u8] = read_file(path)
        if s.len == 0 {
            mut r = refuse(c, 404, "this daemon has no text of the program")
        } else {
            mut r = http_respond(c, 200, "text/plain; charset=utf-8", s, 0)
            mut r = __os_release(s.ptr, s.len)
        }
        mut r = cat_free(path)
    } else {
        let b = http_scratch(c)
        let a: i64 = g.args + 16
        let n: i64 = 0
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"host\":")
        mut r = json_put_cstr(b, p.name)
        if p.group != 0 {
            mut r = buf_str(b, ",\"group\":true")
        }
        if g.standby == 1 {
            mut r = buf_str(b, ",\"standby\":")
            if g.standby_url == 0 {
                mut r = buf_str(b, "null")
            } else {
                mut r = json_put_cstr(b, g.standby_url)
            }
        }
        mut r = buf_str(b, ",\"args\":[")
        while __mem_load(a) != 0 {
            if n > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = json_put_cstr(b, __mem_load(a))
            mut a = a + 8
            mut n = n + 1
        }
        mut r = buf_str(b, "],\"program\":")
        mut r = json_put_str(b, view([u8], i64(&g.id), 64))
        mut r = buf_byte(b, '}')
        mut r = answer(c, 200, b)
    }
}

// The connection c becomes the link to the page: the part.
fn page_join(c: *Http) (r: *Part) {
    mut r = page_part(http_path(c))
    let g: *Graph = r.gr
    let e: i64 = ws_accept(c)
    mut e = http_next(c)
    if r.again == 3 {
        // the writer of an earlier connection
        mut e = writer_free(r.writer)
    }
    mut e = buf_clear(&r.got)
    mut r.writer = writer_new(g, r, http_fd(c), c, 1)
    mut e = page_enter(r)
    mut r.page_link = link_new(2, http_fd(c), i64(r.writer))
    mut g.coros = g.coros + 1
    mut r.coros = r.coros + 1
    mut e = writer_wake(r.writer)
}

// The page of the part p does not send any more; said is 1 when it has
// closed the connection itself.
fn page_left(p: *Part, said: i64) (r: i64) {
    let bits: i64 = p.bits
    mut r = 0
    if p.again == 3 && p.gr.state < 2 && (bits & 24) != 16 {
        // it was sent away, or has ended
        mut bits = 8
    }
    if p.again == 3 && said == 0 && (bits & 8) == 0 && p.gr.state < 2 {
        mut r = page_away(p)
        mut bits = 8
    }
    if (bits & 8) == 0 {
        if link_silent(p.page_link) == 1 {
            mut r = part_lost(p, "no sign of life from the page", 0)
        } else {
            mut r = part_lost(p, "the page went away", 0)
        }
    }
    mut r = writer_end(p.writer, 2)
}

// Tell the page at the connection c that it is over, and why (a text and
// the host, or 0).  l is the link of the page while somebody reads from
// the connection, else 0.  The page may be sending at this moment, and a
// connection that is closed with bytes on their way to it can take what
// was just sent with it: the page would not learn why.  So the one who
// reads goes on, drops what comes (page_take), and closes the connection
// when the page has answered or two seconds have passed (link_tick).
// Nothing else waits for the page.
fn page_bye(c: *Http, l: *Link, good: i64, host: i64, why: string) (r: i64) {
    let b: i64 = __alloca(32)
    let n: i64 = 0
    mut r = buf_init(b, 256)
    if good == 1 {
        // 1000: all is well
        mut r = buf_byte(b, 3)
        mut r = buf_byte(b, 232)
    } else {
        // 4000: it failed, 4001: the page may come again; a reason has at
        // most 123 bytes
        mut r = buf_byte(b, 15)
        mut r = buf_byte(b, 160 + good / 2)
        if host != 0 {
            mut r = buf_str(b, host)
            mut r = buf_str(b, ": ")
        }
        mut r = buf_str(b, why)
        if buf_len(b) > 125 {
            mut n = utf8_whole(view([u8], buf_ptr(b) + 2, 123))
            if n < 0 {
                mut n = 0
            }
            mut r = buf_cut(b, n + 2)
        }
    }
    mut r = ws_put(&c.out, 8, buf_view(b))
    mut r = conn_send(c)
    mut r = buf_free(b)
    if l == 0 {
        mut r = proc_shutdown(http_fd(c))
    } else {
        mut r = link_bye(l)
    }
}

// The messages of the page of the part p that are whole, from its
// connection c: 1, or 0 when the page is done with it.  g_page_said is 1
// when it has said so.
let g_page_said: i64 = 0
fn page_take(c: *Http, p: *Part) (r: i64) {
    let kind: i64 = ws_take(&c.got, 268435456)
    let b: *Buf = &p.got
    let e: i64 = 0
    // after the page was told that it is over, only its answer counts
    let bye: i64 = link_said_bye(p.page_link)
    mut g_page_said = 0
    mut r = 1
    while kind > 0 && r == 1 {
        let m: [u8] = view([u8], buf_ptr(&c.got) + g_ws_at, g_ws_len)
        if kind == 2 && bye == 0 {
            mut e = buf_add(b, m)
            mut e = hub_frames(p, b)
        }
        if kind == 9 && bye == 0 {
            mut e = ws_put(&c.out, 10, m)
            mut e = writer_wake(p.writer)
        }
        if kind == 8 {
            mut r = 0
            mut g_page_said = 1
            if m.len >= 2 {
                if m[0] == 15 && m[1] == 162 {
                    // 4002: it has heard nothing for a while and will come
                    // again
                    mut g_page_said = 0
                }
            }
        }
        mut e = ws_drop(&c.got)
        mut kind = ws_take(&c.got, 268435456)
    }
    if kind < 0 {
        mut r = 0
    }
    if bye == 1 {
        mut g_page_said = 0
    }
}
