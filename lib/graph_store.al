// lib/graph_store.al: the store (lib/store.al) in a graph.
//
//   rows |> render[4, memo] |> brightness |> sink("store:runs/brightness")
//   source("store:runs/brightness") |> show
//
// The compiler takes this file into a program whose graphs have a node
// with memo, or a source or a sink of a name of the store written as a
// string: no import is needed (it imports lib/graph.al and lib/store.al).
// SYNTAX.md, "The store in a graph", has the rules.
//
// source("store:NAME") gives what the name holds: on an edge of numbers,
// bool or structs of numbers the values of a blob, as a [T] holds them; on
// an edge of references (Ref<T>, StoreObj) the entries of a tree, in their
// order.  The name must be set, and hold a blob for the one and a tree for
// the other; a blob or an entry that has a type must have the type of the
// edge.
//
// sink("store:NAME") makes one object of all the values that reach it, a
// blob of values or a tree of references, whose entries are named "0",
// "1", ...  The name gets that object in one step when the graph has ended
// with status 0, and not before: a graph that fails or is stopped changes
// no name.  A program that its user starts swaps at the end of graph_run.
// A part that a daemon runs (dfvm/daemon/DAEMON.md) tells the daemon that
// it has names to swap (the frame N) and waits; the hub of the graph says
// W when every other part has ended well, and then the part swaps, in the
// store of the daemon that runs it.  A lost hub ends the part, and no name
// has changed.  A name that another writer changed meanwhile is read again
// and swapped: the sink is the one that writes it.
//
// NAME[memo]: a call of the node, its code and the value it read, that was
// done before is not done again.  The compiler takes memo for a function
// of one value, map(F) and filter(F) whose code gives the same result for
// the same value, and writes graph_memo(NODE, ID, CODE, FLOATS, ERR, REFS,
// REFS1) for the node (selfhost/parser/memo.al).  The key of a call is
// memo_key of lib/store.al: the id of the program and the name of the
// code, the processor when the code computes with floats, the type of the
// value and its bytes.  The memo table of the store keeps for it the blob
// of what the call gave: for each value sent, the number of the edge among
// those of the node, the bytes of the value and its length; a result of
// up to 1024 bytes is in the record itself.  A call that gave Err is not
// kept.  A hit gives the same values again without the
// call; a record whose result, or an object that the result names, is not
// in this store any more is no record, and the call runs.  When two copies
// get the same value at once, the second one waits for the first.
// --graph-stats and the live view say how many calls were hits and how
// many ran.  A node on a group of hosts that a daemon runs
// (@HOST[]/NAME[memo]) keeps nothing here: the daemon that runs the graph
// looks each value up before it gives it to a host, and keeps what the
// host sent for it, in its own store (dfvm/daemon/DAEMON.md, "The store
// in a graph").
//
// Import it as import "lib/graph_store.al" where a program wants it by
// hand.

import "lib/target.al"
import "lib/graph.al"
import "lib/store.al"

// What a value of an edge of a memo node is.
struct GraphMemoEdge {
    box: i64,           // the bytes of a struct; 0: one word
    is_msg: i64,        // 1 for a message
    is_str: i64,        // 1 for a string
    type: string,       // the name of the type
    refs: i64,          // where its references to objects are: 16 bytes
    nrefs: i64          //   each, the byte and what is there ('b' a Ref of
                        //   a blob, 't' of a tree, 'o' a StoreObj)
}

// A node that says memo.
struct GraphMemo {
    node: *GraphNode,
    code: string,       // the program and the code of the node
    at: string,         // the processor, when the code computes with
                        // floats; else ""
    err: i64,           // 1 for a function that gives a Result: a call
                        // that gave Err is not kept
    by: string,         // who computes here
    src: GraphMemoEdge, // the edge it reads
    out0: GraphMemoEdge, // the first and the second edge it writes
    out1: GraphMemoEdge,
    lock: i64,          // a word: 1 while a thread looks at busy
    gen: i64,           // counts the calls that have ended, for the calls
                        // that wait for one
    busy: i64,          // the calls that run now: 40 bytes each, the four
    nbusy: i64          //   words of the key and 1; and how many fit
}

// A source or a sink of a name of the store.
struct GraphStoreIo {
    part: *GraphPart,
    name: string,       // the name
    form: i64,          // 0 a blob of values, 1 a tree of blobs, 2 of
                        // trees, 3 of any objects
    bytes: i64,         // the bytes of a value in the blob, of a reference
    num: i64,           // a value of a blob: 0 its bytes as they are, 1 a
                        // whole number with a sign, 2 without, 3 an f32
    type: string        // the type of the blob, or of the blobs of the
                        // entries ("": none)
}

// A name that waits for the end of the graph.
struct GraphStoreName {
    name: string,
    obj: StoreObj
}

let g_gs_names: *GraphStoreName = 0     // the names that wait, how many
let g_gs_n: i64 = 0                     //   there are and how many fit
let g_gs_room: i64 = 0
let g_gs_lock: i64 = 0                  // the address of a word: 1 while
                                        //   one is added

// "NODE: TEXT" stops the graph; e is the text of an Err of the store.
fn graph_store_fail(p: *GraphPart, e: string) (r: i64) {
    mut r = graph_part_fail(p, e, "")
}

// The folder of the store is there before the threads of a graph start:
// the compiler writes this call behind graph_begin in a program whose
// graphs use the store.  A program that only describes its graph
// (--graph) needs no store, and one whose store has no folder says so
// when it uses it.
fn graph_store_begin() (r: i64) {
    mut r = 0
    if g_gr_show == 0 && __target_os() != TARGET_WEB {
        if let Err(e) = store_dir() { str_free(e) }
    }
}

// === Source and sink ===

// The coroutine of a copy of node i, source("store:NAME") (kind 1) or
// sink("store:NAME") (kind 2): the compiler writes this call into the
// closure of the node.
fn graph_store_io(kind: i64, i: i64, uri: string, form: i64, bytes: i64, num: i64, type_text: string) (r: i64) {
    let p: *GraphPart = graph_part_new(kind, i, 0, i64(uri), 0, 0)
    let io: *GraphStoreIo = graph_mem(__size_of(GraphStoreIo))
    mut *io = GraphStoreIo { part: p, name: uri + 6, form: form, bytes: bytes, num: num, type: type_text }
    if __target_os() == TARGET_WEB { mut r = graph_part_fail(p, "a page has no store:", uri) }
    if g_gr_mk != 0 { mut r = graph_part_fail(p, "a source or a sink of the store does not run in a graph that spawn starts: it is for one object, not one for every value", uri) }
    if g_gs_lock == 0 {
        mut g_gs_lock = __malloc(8)
        __mem_store(g_gs_lock, 0)
    }
    if kind == 1 {
        mut r = __coro_create(graph_store_source, io)
    } else {
        mut g_gr_end_f = graph_store_end
        mut r = __coro_create(graph_store_sink, io)
    }
    mut g_gr_made = i64(p)
}

// The word that an edge carries for the value of a blob at the address
// at (io.num, io.bytes).
fn graph_store_word(io: *GraphStoreIo, at: i64) (v: i64) {
    let n: i64 = io.bytes
    if io.num == 3 {
        mut v = __f64_bits(f64(__mem_load_f32(at)))
    } else if io.num == 0 && n == 8 {
        mut v = __mem_load(at)
    } else if io.num == 0 {
        // a struct: the address of a copy on the heap
        mut v = graph_box(at, n)
    } else {
        mut v = 0
        for k in 0..n {
            mut v = v | (__byte_load(at, k) << (8 * k))
        }
        if io.num == 1 && n < 8 && (v >> (8 * n - 1)) != 0 {
            mut v = v - (1 << (8 * n))
        }
    }
}

// The bytes of the value v of an edge go to the address at, as a blob
// holds them.
fn graph_store_bytes(io: *GraphStoreIo, v: i64, at: i64) {
    let n: i64 = io.bytes
    if io.num == 3 {
        __mem_store_f32(at, __f64_from_bits(v))
    } else if io.num == 0 && n == 8 {
        __mem_store(at, v)
    } else if io.num == 0 {
        msg_move(at, v, n)
        __heap_free(v, n)
    } else {
        for k in 0..n {
            __byte_store(at, k, (v >> (8 * k)) & 255)
        }
    }
}

// The entry of a tree as the word that an edge of references carries: the
// address of a Ref (form 1 and 2) or of a StoreObj (form 3) on the heap.
fn graph_store_ref(io: *GraphStoreIo, o: StoreObj) (v: i64) {
    mut v = __heap_alloc(io.bytes)
    if v == 0 { let f: i64 = graph_fail("not enough memory") }
    __mem_store(v, i64(o.h0))
    __mem_store(v + 8, i64(o.h1))
    __mem_store(v + 16, i64(o.h2))
    __mem_store(v + 24, i64(o.h3))
    __mem_store(v + 32, o.len)
    if io.form == 3 {
        __mem_store(v + 40, o.kind)
        __mem_store(v + 48, i64(o.t0))
        __mem_store(v + 56, i64(o.t1))
        __mem_store(v + 64, i64(o.t2))
        __mem_store(v + 72, i64(o.t3))
    }
}

// The reference at the address v as an object of the kind (io.form 3: a
// StoreObj as it is).
fn graph_store_obj(form: i64, v: i64) (o: StoreObj) {
    mut o.h0 = u64(__mem_load(v))
    mut o.h1 = u64(__mem_load(v + 8))
    mut o.h2 = u64(__mem_load(v + 16))
    mut o.h3 = u64(__mem_load(v + 24))
    mut o.len = __mem_load(v + 32)
    mut o.kind = STORE_BLOB
    if form == 2 { mut o.kind = STORE_TREE }
    if form == 3 {
        mut o.kind = __mem_load(v + 40)
        mut o.t0 = u64(__mem_load(v + 48))
        mut o.t1 = u64(__mem_load(v + 56))
        mut o.t2 = u64(__mem_load(v + 64))
        mut o.t3 = u64(__mem_load(v + 72))
    }
}

// What the name of the source holds, checked against its edge: an Err
// says what does not fit.
fn graph_store_open(io: *GraphStoreIo) (r: Result<StoreObj, string>) {
    let name: string = io.name
    let got: StoreName = name_get(name)?
    let o: StoreObj = got.obj
    if got.version == 0 || o.kind == STORE_NONE {
        return Err(format("the name {name} is not set in the store"))
    }
    if io.form == 0 {
        if o.kind != STORE_BLOB {
            return Err(format("the name {name} holds a tree, and the edge carries values: a blob has values, and an edge of references (Ref<T>, StoreObj) takes the entries of a tree"))
        }
        if store_typed(o) {
            let want: StoreObj = store_type(o, io.type)
            if want.t0 != o.t0 || want.t1 != o.t1 || want.t2 != o.t2 || want.t3 != o.t3 {
                return Err(format("the name {name} holds a blob of another type than {io.type}, which the edge carries"))
            }
        }
        if o.len % io.bytes != 0 {
            return Err(format("the name {name} holds a blob of {o.len} bytes, which are not whole values of {io.bytes} bytes"))
        }
    } else if o.kind != STORE_TREE {
        return Err(format("the name {name} holds a blob, and the edge carries references: a tree has entries, and an edge of numbers or structs takes the values of a blob"))
    }
    mut r = Ok(o)
}

// Entry i of the tree t as the word of the edge: an Err when it is not
// what the edge carries.
fn graph_store_entry(io: *GraphStoreIo, t: *Tree, i: i64) (r: Result<i64, string>) {
    let e: TreeEntry = t.at(i)?
    let o: StoreObj = e.obj
    let name: string = io.name
    if io.form == 1 {
        if o.kind != STORE_BLOB {
            return Err(format("entry {i} of the name {name} is a tree, and the edge carries references to blobs (Ref<Tree> or StoreObj takes it)"))
        }
        if store_typed(o) && str_len(io.type) > 0 {
            let want: StoreObj = store_type(o, io.type)
            if want.t0 != o.t0 || want.t1 != o.t1 || want.t2 != o.t2 || want.t3 != o.t3 {
                return Err(format("entry {i} of the name {name} is a blob of another type than {io.type}, which the edge carries"))
            }
        }
    }
    if io.form == 2 && o.kind != STORE_TREE {
        return Err(format("entry {i} of the name {name} is a blob, and the edge carries references to trees (Ref<T> or StoreObj takes it)"))
    }
    mut r = Ok(graph_store_ref(io, o))
}

// source("store:NAME"): every value of the blob, or every entry of the
// tree, that the name holds when the node starts.
coro graph_store_source(io: *GraphStoreIo) {
    let p: *GraphPart = io.part
    let to: i64 = __mem_load(p.outs)
    let s: i64 = 0
    let o: StoreObj
    let open: bool = true
    if p.ckon == 1 && p.keep != 0 {
        // from a checkpoint (lib/graph/checkpoint.al): the object that the
        // name held then, on from the value that was not sent
        let was: *StoreObj = p.keep
        mut o = *was
    } else {
        match graph_store_open(io) {
            Ok(got) => { mut o = got },
            Err(e) => { mut s = graph_store_fail(p, e) },
        }
        // what a checkpoint keeps: the object, and in p.ckpos the number
        // of the next value
        let keep: *StoreObj = __malloc(__size_of(StoreObj))
        if keep == 0 { mut s = graph_fail("not enough memory") }
        mut *keep = o
        mut p.keep = i64(keep)
    }
    if io.form == 0 {
        let at: i64 = 0
        match store_view_bytes(o, 0, o.len) {
            Ok(a) => { mut at = a },
            Err(e) => { mut s = graph_store_fail(p, e) },
        }
        let n: i64 = o.len / io.bytes
        let i: i64 = p.ckpos
        while i < n && open {
            // a checkpoint holds the sources here
            if g_gr_ckw != 0 {
                while __atomic_load(g_gr_ckw) != 0 { mut s = __chan_wait_recv(__mem_load(g_gr_ckw + 8)) }
            }
            let v: i64 = graph_store_word(io, at + i * io.bytes)
            if __chan_send_b(to, v) != 1 {
                mut s = graph_drop_out(p, v)
                mut open = false
            }
            mut i = i + 1
            mut p.ckpos = i
        }
        if o.len > 0 { store_unmap(o) }
    } else {
        let t: *Tree = 0
        match store_tree_read(o) {
            Ok(got) => { mut t = got },
            Err(e) => { mut s = graph_store_fail(p, e) },
        }
        let n: i64 = t.count()
        let i: i64 = p.ckpos
        while i < n && open {
            if g_gr_ckw != 0 {
                while __atomic_load(g_gr_ckw) != 0 { mut s = __chan_wait_recv(__mem_load(g_gr_ckw + 8)) }
            }
            let v: i64 = 0
            match graph_store_entry(io, t, i) {
                Ok(w) => { mut v = w },
                Err(e) => { mut s = graph_store_fail(p, e) },
            }
            if __chan_send_b(to, v) != 1 {
                mut s = graph_drop_out(p, v)
                mut open = false
            }
            mut i = i + 1
            mut p.ckpos = i
        }
        t.free()
    }
}

// One more name for the end of the graph.
fn graph_store_wait(name: string, o: StoreObj) {
    while __atomic_swap(g_gs_lock, 1) != 0 { }
    if g_gs_n >= g_gs_room {
        let room: i64 = g_gs_room * 2 + 8
        let more: *GraphStoreName = __malloc(room * __size_of(GraphStoreName))
        if more == 0 { let f: i64 = graph_fail("not enough memory") }
        for k in 0..g_gs_n {
            mut more[k] = g_gs_names[k]
        }
        mut g_gs_names = more
        mut g_gs_room = room
    }
    let w = &g_gs_names[g_gs_n]
    mut *w = GraphStoreName { name: name, obj: o }
    mut g_gs_n = g_gs_n + 1
    mut g_gr_names = g_gs_n
    __atomic_store(g_gs_lock, 0)
}

// What a sink has taken so far: the values of a blob, or the references of
// a tree.
struct GraphStoreTake {
    w: *StoreWriter,    // the blob: its writer, and the values that it has
    b: *Buf,            //   not got yet
    t: *Tree,           // the tree, and how many entries it has
    k: i64
}

// A sink starts.
fn graph_store_take(io: *GraphStoreIo) (r: Result<*GraphStoreTake, string>) {
    let st = make(GraphStoreTake)
    if io.form == 0 {
        mut st.w = store_writer()?
        mut st.b = make(Buf)
        buf_init(st.b, 65536 + io.bytes)
    } else {
        mut st.t = tree_new()
    }
    mut r = Ok(st)
}

// The m values at the address at, a word each, came to the sink.
fn graph_store_add(io: *GraphStoreIo, st: *GraphStoreTake, at: i64, m: i64) (r: Result<i64, string>) {
    if io.form == 0 {
        let b: *Buf = st.b
        for i in 0..m {
            if buf_room(b, io.bytes) == 0 { let f: i64 = graph_fail("not enough memory") }
            graph_store_bytes(io, __mem_load(at + i * 8), buf_ptr(b) + buf_len(b))
            mut b.len = buf_len(b) + io.bytes
        }
        if buf_len(b) >= 65536 {
            st.w.write(buf_view(b))?
            buf_clear(b)
        }
    } else {
        for i in 0..m {
            let v: i64 = __mem_load(at + i * 8)
            let o: StoreObj = graph_store_obj(io.form, v)
            if io.form == 1 && str_len(io.type) > 0 {
                mut o = store_type(o, io.type)
            }
            let name: string = __str_fmt_int(st.k)
            st.t.add(name, o)
            str_free(name)
            __heap_free(v, io.bytes)
            mut st.k = st.k + 1
        }
    }
    mut r = Ok(m)
}

// The edge of the sink has ended: the blob of its values, or the tree of
// its references.
fn graph_store_made(io: *GraphStoreIo, st: *GraphStoreTake) (r: Result<StoreObj, string>) {
    if io.form == 0 {
        let b: *Buf = st.b
        if buf_len(b) > 0 {
            st.w.write(buf_view(b))?
        }
        buf_free(b)
        free(b)
        let made: Ref<u8> = st.w.finish()?
        mut r = Ok(store_type(made.obj(), io.type))
    } else {
        let made: Ref<Tree> = st.t.finish()?
        mut r = Ok(tree_obj(made))
    }
    free(st)
}

// sink("store:NAME"): one object of all the values, which the name gets
// when the graph has ended well (graph_store_end).  The wait for a value
// is here, in the coroutine: a function that waits for a channel keeps
// its thread, and as many sinks as the graph has threads would stop it.
coro graph_store_sink(io: *GraphStoreIo) {
    let p: *GraphPart = io.part
    let from: i64 = __mem_load(p.ins)
    let s: i64 = 0
    let st: *GraphStoreTake = 0
    if str_len(io.name) == 0 { mut s = graph_part_fail(p, "a name of the store is not empty", "") }
    match graph_store_take(io) {
        Ok(got) => { mut st = got },
        Err(e) => { mut s = graph_store_fail(p, e) },
    }
    while __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, p.buf, 64)
        match graph_store_add(io, st, p.buf, m) {
            Ok(n) => { mut s = n },
            Err(e) => { mut s = graph_store_fail(p, e) },
        }
    }
    match graph_store_made(io, st) {
        Ok(o) => { graph_store_wait(io.name, o) },
        Err(e) => { mut s = graph_store_fail(p, e) },
    }
}

// The graph has ended well: every name that a sink made gets its object.
// A name that another writer changed since it was read is read again.
fn graph_store_end() (r: i64) {
    mut r = 0
    for k in 0..g_gs_n {
        let w = &g_gs_names[k]
        let done: bool = false
        let tries: i64 = 0
        let why: string = "another writer changed the name every time"
        while !done && tries < 64 {
            mut tries = tries + 1
            match name_get(w.name) {
                Ok(old) => {
                    match name_swap(w.name, old, w.obj) {
                        Ok(ok) => { mut done = ok },
                        Err(e) => {
                            mut why = e
                            mut tries = 64
                        },
                    }
                },
                Err(e) => {
                    mut why = e
                    mut tries = 64
                },
            }
        }
        if !done {
            let name: string = w.name
            mut r = graph_fail(format("sink(\"store:{name}\"): the name did not get its object: {why}"))
        }
    }
    mut g_gs_n = 0
    mut g_gr_names = 0
}

// === Memo ===

// What a value of the edge e is, with its references as the text refs
// spells them ("8b,56o,").
fn graph_memo_edge(e: *GraphEdge, refs: string) (r: GraphMemoEdge) {
    mut r.box = e.box
    mut r.is_msg = e.is_msg
    mut r.is_str = graph_same(e.type, "string")
    mut r.type = e.type
    let n: i64 = 0
    for c in str_bytes(refs) {
        if c == ',' { mut n = n + 1 }
    }
    mut r.nrefs = n
    if n > 0 {
        mut r.refs = graph_mem(n * 16)
        let k: i64 = 0
        let v: i64 = 0
        for c in str_bytes(refs) {
            if c >= '0' && c <= '9' {
                mut v = v * 10 + (c - '0')
            } else if c == ',' {
                mut k = k + 1
                mut v = 0
            } else {
                __mem_store(r.refs + k * 16, v)
                __mem_store(r.refs + k * 16 + 8, c)
            }
        }
    }
}

// Node i says memo (the compiler writes this call for NAME[memo]): id is
// the id of the program, code the name of the code of the node in it,
// floats 1 when the code computes with floats, err 1 for a function that
// gives a Result, refs and refs1 where the references are in a value of
// the first and the second edge that the node writes.
fn graph_memo(i: i64, id: string, code: string, floats: i64, err: i64, refs: string, refs1: string) (r: i64) {
    let n = graph_n(i)
    let m: *GraphMemo = graph_mem(__size_of(GraphMemo))
    if __target_os() == TARGET_WEB { mut r = graph_fail(__str_cat(n.name, ": a page has no store, so no node of it says memo")) }
    mut m.node = n
    mut m.code = graph_keep_str(__str_cat(__str_cat(id, "/"), code))
    mut m.at = ""
    mut m.err = err
    mut m.by = os_env("USER")
    if m.by == 0 { mut m.by = "?" }
    let rd = graph_p(n.reads)
    mut m.src = graph_memo_edge(graph_e(rd.edge), "")
    let wr = graph_p(n.writes)
    mut m.out0 = graph_memo_edge(graph_e(wr.edge), refs)
    if wr.next != 0 {
        let wr1 = graph_p(wr.next)
        mut m.out1 = graph_memo_edge(graph_e(wr1.edge), refs1)
    }
    mut m.nbusy = 64
    mut m.busy = graph_mem(m.nbusy * 40)
    if graph_here(n.host) == 1 && g_gr_show == 0 {
        // the folder of the store, before the threads of the graph start
        // (not for --graph, which only describes the graph)
        if let Err(e) = store_dir() { mut r = graph_fail(__str_cat(__str_cat(n.name, ": "), e)) }
        if floats == 1 {
            mut m.at = store_processor()
            mut m.by = graph_keep_str(__str_cat(__str_cat(m.by, " on "), m.at))
        }
    }
    // for the description of the graph
    mut n.mcode = m.code
    mut n.mfloats = floats
    mut n.merr = err
    // On a host of a group that a daemon runs, the calls are not kept
    // here: the daemon that runs the graph looks a value up before it
    // gives it to a host, and keeps what came back.
    if n.group == 0 || g_gr_part == 0 {
        mut n.memo = i64(m)
        mut g_gr_memo_f = graph_memo_call
    }
    mut r = 0
}

// The n bytes at the address at are the value v of an edge of the kind e
// (the address and the count as the two results).
fn graph_memo_bytes(e: *GraphMemoEdge, v: i64, w: i64) (at: i64, n: i64) {
    mut at = w
    mut n = 8
    __mem_store(w, v)
    if e.box > 0 {
        mut at = v
        mut n = e.box
    } else if e.is_msg == 1 {
        mut at = v + 16
        mut n = 0
        if v != 0 { mut n = msg_len(v) }
    } else if e.is_str == 1 {
        mut at = v
        mut n = 0
        if v != 0 { mut n = __str_len(v) }
    }
    return
}

// The word that an edge of the kind e carries for the n bytes at the
// address at: a new value.  ok is false when the bytes are not a value of
// that edge.
fn graph_memo_word(e: *GraphMemoEdge, at: i64, n: i64) (v: i64, ok: bool) {
    mut ok = true
    mut v = 0
    if e.box > 0 {
        if n == e.box {
            mut v = graph_box(at, n)
        } else {
            mut ok = false
        }
    } else if e.is_msg == 1 {
        let m: msg = msg_new(n)
        if m == 0 { let f: i64 = graph_fail("not enough memory") }
        if n > 0 { msg_move(i64(m) + 16, at, n) }
        mut v = i64(m)
    } else if e.is_str == 1 {
        mut v = __malloc(n + 1)
        if v == 0 { let f: i64 = graph_fail("not enough memory") }
        if n > 0 { msg_move(v, at, n) }
        __byte_store(v, n, 0)
    } else if n == 8 {
        mut v = __mem_load(at)
    } else {
        mut ok = false
    }
    return
}

// 1 when the call key runs now in this program; else it does from now on
// (0).
fn graph_memo_enter(m: *GraphMemo, key: StoreObj) (r: i64) {
    let free_at: i64 = -1
    mut r = 0
    while __atomic_swap(&m.lock, 1) != 0 { }
    for k in 0..m.nbusy {
        let s: i64 = m.busy + k * 40
        if __mem_load(s + 32) == 1 {
            if __mem_load(s) == i64(key.h0) && __mem_load(s + 8) == i64(key.h1) && __mem_load(s + 16) == i64(key.h2) && __mem_load(s + 24) == i64(key.h3) {
                mut r = 1
            }
        } else if free_at < 0 {
            mut free_at = k
        }
    }
    if r == 0 && free_at >= 0 {
        let s: i64 = m.busy + free_at * 40
        __mem_store(s, i64(key.h0))
        __mem_store(s + 8, i64(key.h1))
        __mem_store(s + 16, i64(key.h2))
        __mem_store(s + 24, i64(key.h3))
        __mem_store(s + 32, 1)
    }
    __atomic_store(&m.lock, 0)
}

// The call key has ended: those that wait for it look again.
fn graph_memo_leave(m: *GraphMemo, key: StoreObj) {
    while __atomic_swap(&m.lock, 1) != 0 { }
    for k in 0..m.nbusy {
        let s: i64 = m.busy + k * 40
        if __mem_load(s + 32) == 1 && __mem_load(s) == i64(key.h0) && __mem_load(s + 8) == i64(key.h1) && __mem_load(s + 16) == i64(key.h2) && __mem_load(s + 24) == i64(key.h3) {
            __mem_store(s + 32, 0)
        }
    }
    __atomic_store(&m.lock, 0)
    __atomic_add(&m.gen, 1)
    __thread_wake(&m.gen, 4096)
}

// What the record rec says the call gave, as F of the part p gives it: a
// word of the edge (map), 1 or 0 (filter), the box of graph_which (a
// function that gives a Result).  ok is false when the record does not fit
// the node, and then the call runs.
fn graph_memo_take(m: *GraphMemo, p: *GraphPart, rec: Memo) (v: i64, ok: bool) {
    mut ok = false
    mut v = 0
    let o: StoreObj = rec.result
    if o.len < 16 {
        return
    }
    // the bytes of the result: in the record, or a blob of the store
    let got: Result<i64, string> = Ok(i64(rec.data.ptr))
    if rec.data.len == 0 {
        mut got = store_view_bytes(o, 0, o.len)
    }
    if let Ok(at) = got {
        let port: i64 = __mem_load(at)
        let n: i64 = __mem_load(at + 8)
        if n >= 0 && 16 + n <= o.len && (port == 0 || (port == 1 && p.kind == 23)) {
            if p.kind == 4 {
                if n == 8 {
                    mut v = __mem_load(at + 16)
                    mut ok = true
                }
            } else if port == 0 {
                let (w, fine) = graph_memo_word(&m.out0, at + 16, n)
                mut v = w
                mut ok = fine
            } else {
                let (w, fine) = graph_memo_word(&m.out1, at + 16, n)
                mut v = w
                mut ok = fine
            }
            if ok && p.kind == 23 { mut v = graph_which(port, v) }
        }
        if rec.data.len == 0 { store_unmap(o) }
    }
    return
}

// The call key of the part p gave x, in took nanoseconds: its record.
fn graph_memo_keep(m: *GraphMemo, p: *GraphPart, key: StoreObj, x: i64, took: i64) {
    let port: i64 = 0
    let v: i64 = x
    let e: *GraphMemoEdge = &m.out0
    let w: i64 = __alloca(8)
    if p.kind == 4 {
        mut v = 0
        if x != 0 { mut v = 1 }
    }
    if p.kind == 23 {
        mut port = __mem_load(x)
        mut v = __mem_load(x + 8)
        // a call that gave Err is done again the next time
        if port == 1 && m.err == 1 {
            return
        }
        if port == 1 { mut e = &m.out1 }
    }
    let at: i64 = w
    let n: i64 = 8
    __mem_store(w, v)
    if p.kind != 4 {
        let (a, k) = graph_memo_bytes(e, v, w)
        mut at = a
        mut n = k
    }
    let b = make(Buf)
    buf_init(b, 32 + n)
    let head: i64 = __alloca(16)
    __mem_store(head, port)
    __mem_store(head + 8, n)
    buf_add(b, view([u8], head, 16))
    if n > 0 { buf_add(b, view([u8], at, n)) }
    while buf_len(b) % 8 != 0 { buf_byte(b, 0) }
    // the objects that the value names
    let refs: [StoreObj] = make([StoreObj], e.nrefs)
    let nr: i64 = 0
    if p.kind != 4 {
        for k in 0..e.nrefs {
            let off: i64 = __mem_load(e.refs + k * 16)
            let what: i64 = __mem_load(e.refs + k * 16 + 8)
            if off + 40 <= n {
                let form: i64 = 1
                if what == 't' { mut form = 2 }
                if what == 'o' && off + 80 <= n { mut form = 3 }
                let o: StoreObj = graph_store_obj(form, at + off)
                if (o.h0 | o.h1 | o.h2 | o.h3) != 0 && o.kind != STORE_NONE {
                    mut refs[nr] = o
                    mut nr = nr + 1
                }
            }
        }
    }
    // a small result is in the record itself, a larger one a blob
    let data: [u8] = buf_view(b)
    let made: Result<StoreObj, string> = Ok(store_blob_id(buf_ptr(b), buf_len(b)))
    if buf_len(b) > MEMO_INLINE {
        mut data = data[0..0]
        mut made = store_put_bytes(buf_ptr(b), buf_len(b))
    }
    if let Ok(result) = made {
        let exact: [StoreObj] = make([StoreObj], nr)
        for k in 0..nr {
            mut exact[k] = refs[k]
        }
        if let Err(why) = memo_put(key, result, data, exact, m.code, m.by, took) {
            str_free(why)
        }
        if nr > 0 { free(exact) }
    }
    if e.nrefs > 0 { free(refs) }
    buf_free(b)
    free(b)
}

// F(v) for a part whose node says memo (graph_step_memo of lib/graph.al):
// what the call gave before when the memo table has it, else the call,
// whose result the table keeps.  A call that runs in another copy at this
// moment is waited for.
fn graph_memo_call(m: *GraphMemo, p: *GraphPart, f: i64, v: i64) (r: i64) {
    let n: *GraphNode = m.node
    let w: i64 = __alloca(8)
    let (at, len) = graph_memo_bytes(&m.src, v, w)
    let key: StoreObj = memo_key(m.code, m.at, m.src.type, at, len)
    let mine: bool = false
    let go: bool = true
    while go {
        // also once more when this call is the one that runs: the call
        // that it waited for, or that ended a moment ago, has its record
        if let Ok(rec) = memo_get(key) {
            let (x, ok) = graph_memo_take(m, p, rec)
            memo_free(rec)
            if ok {
                // the call is not done: what F would have taken goes back
                if p.kind != 4 {
                    if m.src.box > 0 && v != 0 { __heap_free(v, m.src.box) }
                    if m.src.is_msg == 1 && v != 0 { msg_free(v) }
                }
                if mine { graph_memo_leave(m, key) }
                __atomic_add(&n.hits, 1)
                return x
            }
        }
        if mine {
            mut go = false
        } else {
            let gen: i64 = __atomic_load(&m.gen)
            if graph_memo_enter(m, key) == 0 {
                mut mine = true
            } else {
                // the same call runs in another copy: wait until a call ends
                __thread_wait(&m.gen, gen)
            }
        }
    }
    let t0: i64 = __clock_ns()
    mut r = __call_fn(f, v)
    graph_memo_keep(m, p, key, r, __clock_ns() - t0)
    graph_memo_leave(m, key)
    __atomic_add(&n.misses, 1)
}
