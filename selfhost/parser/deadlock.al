// alang self-hosting compiler (selfhost/parser.al): the check for graphs that wait for ever.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Graphs that wait for ever ===
//
// After the types are found, every graph that runs as a whole (the graph
// of the program, and a graph whose parameters are all values) is
// checked for a state in which every node waits and nothing will come:
// what the graph does when it runs into it is to stop with "every node
// waits" (lib/graph.al); the compiler says so before it runs, as a
// warning, with who would wait for what.
//
// The model: every node (every copy of it) is a small program of the
// steps that matter, sends and receives on the edges and choices; an edge
// is the number of values in it (up to its size) and whether it has
// ended.  A coroutine of channels is the steps of its body (a for over an
// edge, __chan_send_b, __chan_recv_b, __chan_wait_recv and __chan_recv,
// __chan_close, __io_wait), with a choice wherever its data decides (an
// if, a loop, a match); a function of a value is map, or sink when it
// gives nothing; the parts of lib/graph.al take up to 64 values at once
// and hand them on, as graph_flow does; merge has a helper for every edge
// it reads; a graph in the graph is its nodes and edges.  An edge ends
// when every node that writes it has ended (or a node closes it); a node
// that reads an ended edge goes on behind its loop; a node that sends to
// an edge that nobody reads any more drops the value.  Every order in
// which the nodes may run is tried, and every way of every choice (a
// search of the states, up to 200000 of them).  Three things keep the
// search small: a graph whose nodes and edges form no loop needs none
// (gw_forest says why it cannot wait for ever); a node whose next step
// touches no edge (and does not end it) takes it alone; the copies of a
// node share their steps, and a state is the same whichever copy is where.
//
// So a state found is one that the graph may come to for some values; it
// may need values that never come, which is why this is a warning (an
// error with --strict-proofs).  A coroutine that yields to the edges of its
// node sends there (in form 2 it takes a value of the edge it reads
// before it starts and after each yield); a plain yield of a coroutine
// with several results goes to the port it used last, which the model
// does not follow.  A graph that the model does not cover is not
// checked: spawn, a group of hosts, copies or sizes that are no constant,
// channels that go into calls or variables, graph_keep().

let g_gw_on: i64 = 0        // 1 while the graph can be modeled
let g_gw_op: i64 = 0        // the steps, 4 words each: what, the edge, a
let g_gw_nop: i64 = 0       //   step to go to, a second one
let g_gw_np: i64 = 0        // the nodes (processes): the first step, the
let g_gw_pstart: i64 = 0    //   name, the line of the node
let g_gw_pname: i64 = 0
let g_gw_pclass: i64 = 0    // the first copy of the node (the node itself)
let g_gw_ne: i64 = 0        // the edges: size, name, the reader and the
let g_gw_ecap: i64 = 0      //   writer of an edge without a name, how
let g_gw_ename: i64 = 0     //   many write it and read it, and who
let g_gw_eread: i64 = 0
let g_gw_ewrite: i64 = 0
let g_gw_efirst: i64 = 0    // the values in each edge when the graph starts
let g_gw_ew: i64 = 0        // the writers of each edge: 32 per edge
let g_gw_er: i64 = 0        // the readers
let g_gw_ewn: i64 = 0
let g_gw_ern: i64 = 0
let g_gw_cparam: i64 = 0    // a coroutine being read: the names of its
let g_gw_cedge: i64 = 0     //   channel parameters and their edges, how
let g_gw_cn: i64 = 0        //   many
let g_gw_yform: i64 = 0     // a coroutine that yields to the edges of its
let g_gw_yout: i64 = 0      //   node: its form (gp_yield_form), the edges
let g_gw_ynout: i64 = 0     //   of its results, how many, and the edge it
let g_gw_yin: i64 = 0       //   reads in form 2
let g_gw_brk: i64 = 0       // the loop being read: its jumps to patch at
let g_gw_cont: i64 = 0      //   a break, its head for continue
let g_gw_seen: i64 = 0      // the states seen: a table of addresses
let g_gw_seen_cap: i64 = 0
let g_gw_nseen: i64 = 0
let g_gw_w: i64 = 0         // the words of a state: one for each node, one
                            //   for each edge
let g_gw_stack: i64 = 0     // the states still to look at
let g_gw_nstack: i64 = 0

// what a step does
const GW_SEND = 1           // SEND e, gone: blocks while e is full; when
                            //   nobody reads e any more, jumps to gone
const GW_RECV = 2           // RECV e, end: takes a value, or jumps to end
                            //   when e has ended
const GW_CHOICE = 3         // goes on, or jumps
const GW_JMP = 4
const GW_END = 5
const GW_CLOSE = 6
const GW_WAIT = 7           // WAIT e, end: __chan_wait_recv: goes on when e
                            //   has a value (keeps it), jumps when it ended
const GW_TAKE = 8           // __chan_recv: takes a value if there is one
const GW_RECVB = 9          // RECVB e, end: takes up to 64 values (the batch)
const GW_HELD = 10          // HELD k: of the batch, k (1 all, 2 any number,
                            //   3 the rest) go to the next SENDH
const GW_SENDH = 11         // SENDH e: sends what is held, one at a time
const GW_IO = 12            // waits for a descriptor: goes on

// --- the steps --------------------------------------------------------------

fn gw_add(what: i64, e: i64, t1: i64, t2: i64) (r: i64)
{
    mut r = g_gw_nop
    if g_gw_nop >= 16384 {
        mut g_gw_on = 0
    } else {
        __mem_store(g_gw_op + r * 32, what)
        __mem_store(g_gw_op + r * 32 + 8, e)
        __mem_store(g_gw_op + r * 32 + 16, t1)
        __mem_store(g_gw_op + r * 32 + 24, t2)
        mut g_gw_nop = g_gw_nop + 1
    }
}

fn gw_set_t1(op: i64, t: i64) (r: i64)
{
    if op < 16384 { __mem_store(g_gw_op + op * 32 + 16, t) }
    mut r = 0
}

fn gw_set_t2(op: i64, t: i64) (r: i64)
{
    if op < 16384 { __mem_store(g_gw_op + op * 32 + 24, t) }
    mut r = 0
}

// A new node whose steps begin here.
fn gw_proc(name: string, line: i64) (r: i64)
{
    mut r = g_gw_np
    if g_gw_np >= 64 {
        mut g_gw_on = 0
    } else {
        __mem_store(g_gw_pstart + r * 8, g_gw_nop)
        __mem_store(g_gw_pname + r * 8, name)
        __mem_store(g_gw_pclass + r * 8, r)
        mut g_gw_np = g_gw_np + 1
    }
}

// A new edge of size cap.
fn gw_edge(cap: i64, name: string) (r: i64)
{
    mut r = g_gw_ne
    if g_gw_ne >= 128 || cap < 1 || cap > 4096 {
        mut g_gw_on = 0
        mut r = 0
    } else {
        __mem_store(g_gw_ecap + r * 8, cap)
        __mem_store(g_gw_efirst + r * 8, 0)
        __mem_store(g_gw_ename + r * 8, name)
        __mem_store(g_gw_ewn + r * 8, 0)
        __mem_store(g_gw_ern + r * 8, 0)
        mut g_gw_ne = g_gw_ne + 1
    }
}

// The node p writes (way 1) or reads (way 0) the edge e.
fn gw_uses(p: i64, e: i64, way: i64) (r: i64)
{
    let n: i64 = 0
    mut r = 0
    if way == 1 {
        mut n = __mem_load(g_gw_ewn + e * 8)
        if n >= 32 { mut g_gw_on = 0 } else {
            __mem_store(g_gw_ew + (e * 32 + n) * 8, p)
            __mem_store(g_gw_ewn + e * 8, n + 1)
        }
    } else {
        mut n = __mem_load(g_gw_ern + e * 8)
        if n >= 32 { mut g_gw_on = 0 } else {
            __mem_store(g_gw_er + (e * 32 + n) * 8, p)
            __mem_store(g_gw_ern + e * 8, n + 1)
        }
    }
}

// A copy of the nodes a to b - 1: the same steps on the same edges.
fn gw_copy(a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    let k: i64 = 0
    mut i = a
    while i < b && g_gw_on == 1 {
        mut p = gw_proc(__mem_load(g_gw_pname + i * 8), 0)
        if g_gw_on == 1 {
            __mem_store(g_gw_pstart + p * 8, __mem_load(g_gw_pstart + i * 8))
            __mem_store(g_gw_pclass + p * 8, __mem_load(g_gw_pclass + i * 8))
            mut e = 0
            while e < g_gw_ne {
                mut k = 0
                while k < __mem_load(g_gw_ewn + e * 8) {
                    if __mem_load(g_gw_ew + (e * 32 + k) * 8) == i { mut r = gw_uses(p, e, 1) }
                    mut k = k + 1
                }
                mut k = 0
                while k < __mem_load(g_gw_ern + e * 8) {
                    if __mem_load(g_gw_er + (e * 32 + k) * 8) == i { mut r = gw_uses(p, e, 0) }
                    mut k = k + 1
                }
                mut e = e + 1
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// --- the parts of the library -----------------------------------------------

// A flow from the edge i to the edges of the list outs (n of them), as
// graph_flow: a batch, then for each edge what of it goes there (how:
// GW_HELD 1 all of it, 2 any number of it, the last 3 the rest).
fn gw_flow(i: i64, outs: i64, n: i64, how: i64) (r: i64)
{
    let head: i64 = 0
    let recv: i64 = 0
    let k: i64 = 0
    let h: i64 = 0
    mut head = g_gw_nop
    mut recv = gw_add(GW_RECVB, i, 0, 0)
    if n == 0 { mut r = gw_set_t2(recv, 1) }
    while k < n {
        mut h = how
        if how == 2 && k == n - 1 { mut h = 3 }
        // the last edge spends the batch
        if h == 1 && k == n - 1 { mut h = 4 }
        mut r = gw_add(GW_HELD, h, 0, 0)
        mut r = gw_add(GW_SENDH, __mem_load(outs + k * 8), 0, 0)
        mut k = k + 1
    }
    mut r = gw_add(GW_JMP, 0, head, 0)
    mut r = gw_set_t1(recv, g_gw_nop)
}

// The edge e of the model holds n more values when the graph starts.
fn gw_first(e: i64, n: i64) (r: i64)
{
    mut n = n + __mem_load(g_gw_efirst + e * 8)
    if n > __mem_load(g_gw_ecap + e * 8) { mut g_gw_on = 0 }
    __mem_store(g_gw_efirst + e * 8, n)
    mut r = 0
}

// The node of the part kind (gp_part_kind; 11 a route of the program) that
// reads the edges ins (nin) and writes outs (nout).
fn gw_part(kind: i64, name: string, ins: i64, nin: i64, outs: i64, nout: i64) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    let head: i64 = 0
    let op: i64 = 0
    mut r = 0
    if gp_timed(kind) == 1 {
        // a part of time sends when the time comes: not checked
        mut g_gw_on = 0
    }
    if (kind == PART_MERGE || kind == PART_COMBINE || kind == PART_JOIN) && nin > 1 {
        // merge: a helper for every edge it reads; combine_latest and join
        // send any number of values for one that comes
        mut op = 1
        if kind != PART_MERGE { mut op = 2 }
        while k < nin {
            mut p = gw_proc(name, 0)
            mut r = gw_uses(p, __mem_load(ins + k * 8), 0)
            mut r = gw_uses(p, __mem_load(outs), 1)
            mut r = gw_flow(__mem_load(ins + k * 8), outs, 1, op)
            mut r = gw_add(GW_END, 0, 0, 0)
            mut k = k + 1
        }
    } else {
        mut p = gw_proc(name, 0)
        while k < nin {
            mut r = gw_uses(p, __mem_load(ins + k * 8), 0)
            mut k = k + 1
        }
        mut k = 0
        while k < nout {
            mut r = gw_uses(p, __mem_load(outs + k * 8), 1)
            mut k = k + 1
        }
        if kind == PART_SOURCE {
            // source: any number of values
            mut head = g_gw_nop
            mut op = gw_add(GW_CHOICE, 0, 0, 0)
            mut k = 0
            while k < nout {
                mut r = gw_add(GW_SEND, __mem_load(outs + k * 8), 0, 0)
                mut k = k + 1
            }
            mut r = gw_add(GW_JMP, 0, head, 0)
            mut r = gw_set_t1(op, g_gw_nop)
        }
        if kind == PART_SINK || (kind >= PART_MAP && nout == 0) {
            mut r = gw_flow(__mem_load(ins), outs, 0, 1)
        }
        if kind == PART_REDUCE {
            // reduce: all it reads, then one value
            mut head = g_gw_nop
            mut op = gw_add(GW_RECVB, __mem_load(ins), 0, 0)
            mut r = gw_add(GW_JMP, 0, head, 0)
            mut r = gw_set_t1(op, g_gw_nop)
            if nout > 0 { mut r = gw_add(GW_SEND, __mem_load(outs), g_gw_nop + 1, 0) }
        }
        if nout > 0 {
            // delay: its first value is in the edge it writes, and it passes
            // on what it reads; scan sends every step
            if kind == PART_DELAY { mut r = gw_first(__mem_load(outs), 1) }
            if kind == PART_MAP || kind == PART_MERGE || kind == PART_DELAY || kind == PART_SCAN { mut r = gw_flow(__mem_load(ins), outs, 1, 1) }
            if kind == PART_FILTER { mut r = gw_flow(__mem_load(ins), outs, 1, 2) }
            if kind == PART_BROADCAST { mut r = gw_flow(__mem_load(ins), outs, nout, 1) }
            if kind == PART_SPLIT || kind == PART_ROUTE || kind == PART_PROGRAM_ROUTE { mut r = gw_flow(__mem_load(ins), outs, nout, 2) }
            if kind == PART_WINDOW { mut r = gw_flow(__mem_load(ins), outs, 1, 2) }
            if kind == PART_ZIP && nin == 2 {
                // zip: a value of each edge, then one goes on
                mut head = g_gw_nop
                mut op = gw_add(GW_RECVB, __mem_load(ins), 0, 0)
                mut k = gw_add(GW_RECVB, __mem_load(ins + 8), 0, 0)
                mut r = gw_add(GW_SEND, __mem_load(outs), 0, 0)
                mut r = gw_add(GW_JMP, 0, head, 0)
                mut r = gw_set_t1(op, g_gw_nop)
                mut r = gw_set_t1(k, g_gw_nop)
            }
            if kind == PART_CONCAT {
                // concat: each edge it reads to the end, in turn
                mut k = 0
                while k < nin {
                    mut r = gw_flow(__mem_load(ins + k * 8), outs, 1, 1)
                    mut k = k + 1
                }
            }
        }
        mut r = gw_add(GW_END, 0, 0, 0)
    }
}

// --- coroutines of channels ---------------------------------------------------

// The edge of the expression nd when it is one of the channel parameters,
// -1 otherwise.
fn gw_chan(nd: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_IDENT {
            while i < g_gw_cn {
                if my_str_eq(__mem_load(g_gw_cparam + i * 8), ast_field(nd, g_ast_val)) == 1 { mut r = __mem_load(g_gw_cedge + i * 8) }
                mut i = i + 1
            }
        }
    }
}

// 1 when the expression nd may use a channel, or do what the model does
// not follow; then the graph is not checked.
fn gw_touches(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    let name: string = 0
    mut r = 0
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_IDENT {
            if gw_chan(nd) >= 0 { mut r = 1 }
        } else if k == ND_CALL {
            mut name = ast_field(nd, g_ast_val)
            if __byte_load(name, 0) == '_' && __byte_load(name, 1) == '_' {
                if vc_line_starts(name + 0, name + 8, "__chan_") + vc_line_starts(name + 0, name + 8, "__coro_") > 0 { mut r = 1 }
                if vc_line_starts(name + 0, name + 9, "__yield_") + vc_line_starts(name + 0, name + 9, "__sched_") > 0 { mut r = 1 }
                if vc_line_starts(name + 0, name + 10, "__thread_") + my_str_eq(name, "__par_for") > 0 { mut r = 1 }
                if my_str_eq(name, "__io_wait") + my_str_eq(name, "__io_wait_until") > 0 { mut r = 1 }
            }
            if my_str_eq(name, "graph_keep") == 1 { mut r = 1 }
            mut w = ast_field(nd, g_ast_a)
            while w > 0 {
                if gw_touches(ast_field(w, g_ast_a)) == 1 { mut r = 1 }
                mut w = ast_field(w, g_ast_b)
            }
        } else if k == ND_BINOP || k == ND_INDEX || k == ND_VIEW {
            mut r = gw_touches(ast_field(nd, g_ast_a)) | gw_touches(ast_field(nd, g_ast_b))
        } else if k == ND_UNOP || k == ND_FIELD || k == ND_MAKE_SLICE || k == ND_CONV || k == ND_DEREF || k == ND_ADDR || k == ND_HEAP_VALUE || k == ND_TRY {
            mut r = gw_touches(ast_field(nd, g_ast_a))
        } else if k == ND_SUBSLICE {
            mut r = gw_touches(ast_field(nd, g_ast_a)) | gw_touches(ast_field(nd, g_ast_b)) | gw_touches(ast_field(nd, g_ast_c))
        } else if k == ND_STRUCT_LIT || k == ND_SLICE_LIT {
            // a struct value (its fields, mut FIELD = VALUE) and [a, b, c]
            mut w = ast_field(nd, g_ast_a)
            while w > 0 {
                if k == ND_STRUCT_LIT {
                    if gw_touches(ast_field(ast_field(w, g_ast_a), g_ast_b)) == 1 { mut r = 1 }
                } else if gw_touches(ast_field(w, g_ast_a)) == 1 { mut r = 1 }
                mut w = ast_field(w, g_ast_b)
            }
        } else if k != ND_INT && k != ND_STR && k != ND_FLOAT && k != ND_CLOSURE && k != ND_MAKE && k != ND_SIZE_OF && k != ND_HEAP_COPY { mut r = 1 }
    }
}

// A send or a receive of a struct or a slice (ND_SEND_COPY, ND_HEAP_VALUE): its call.
fn gw_unbox(nd: i64) (r: i64)
{
    mut r = nd
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_HEAP_VALUE || ast_field(nd, g_ast_kind) == ND_SEND_COPY { mut r = ast_field(nd, g_ast_a) }
    }
}

// The call nd as a step, when it is one: 1 when it was, 0 when it is a
// call that does nothing that matters, and the graph is not checked when
// it is one that the model does not follow.
fn gw_call(nd: i64, gone: i64) (r: i64)
{
    let name: string = 0
    let args: i64 = 0
    let e: i64 = 0
    let w: i64 = 0
    mut r = 0
    mut name = ast_field(nd, g_ast_val)
    mut args = ast_field(nd, g_ast_a)
    if args > 0 { mut e = gw_chan(ast_field(args, g_ast_a)) }
    if g_gw_yform > 0 && my_str_eq(name, "__yield_to") == 1 {
        // yield PORT <- VALUE
        mut r = 1
        mut w = gw_const(ast_field(args, g_ast_a), 0 - 1)
        if w < 0 || w >= g_gw_ynout || gw_touches(ast_field(ast_field(args, g_ast_b), g_ast_a)) == 1 { mut g_gw_on = 0 }
        if w < 0 || w >= g_gw_ynout { mut w = 0 }
        mut w = gw_yield(__mem_load(g_gw_yout + w * 8))
    } else if my_str_eq(name, "__chan_send_b") == 1 {
        mut r = 1
        if e < 0 || gw_touches(ast_field(ast_field(args, g_ast_b), g_ast_a)) == 1 { mut g_gw_on = 0 }
        mut w = gw_add(GW_SEND, e, gone, 0)
        if gone == 0 { mut w = gw_set_t1(w, g_gw_nop) }
    } else if my_str_eq(name, "__chan_recv_b") == 1 {
        mut r = 1
        if e < 0 { mut g_gw_on = 0 }
        mut w = gw_add(GW_RECV, e, 0, 0)
        mut w = gw_set_t1(w, g_gw_nop)
    } else if my_str_eq(name, "__chan_recv") == 1 {
        mut r = 1
        if e < 0 { mut g_gw_on = 0 }
        mut w = gw_add(GW_TAKE, e, 0, 0)
    } else if my_str_eq(name, "__chan_close") == 1 {
        mut r = 1
        if e < 0 { mut g_gw_on = 0 }
        mut w = gw_add(GW_CLOSE, e, 0, 0)
    } else if my_str_eq(name, "__io_wait") + my_str_eq(name, "__io_wait_until") > 0 {
        mut r = 1
        mut w = gw_add(GW_IO, 0, 0, 0)
    } else if gw_touches(nd) == 1 { mut g_gw_on = 0 }
}

// A step that goes to the end of the coroutine when the step k jumps:
// the jump at k + 2, and k + 1 goes on behind it.
fn gw_end_at(k: i64) (r: i64)
{
    mut r = gw_set_t1(k, k + 2)
    mut r = gw_add(GW_JMP, 0, k + 3, 0)
    mut r = gw_add(GW_JMP, 0, 0 - 2, 0)
}

// A yield to the edge e of the node: a send; when nobody reads e, the
// value goes nowhere, and a coroutine with one result ends.  In form 2
// the next value of the edge it reads comes before it goes on.
fn gw_yield(e: i64) (r: i64)
{
    let w: i64 = 0
    mut w = gw_add(GW_SEND, e, 0, 0)
    if g_gw_ynout == 1 {
        mut r = gw_end_at(w)
    } else {
        mut r = gw_set_t1(w, g_gw_nop)
    }
    if g_gw_yform == 2 { mut r = gw_ytake() }
}

// Form 2: the next value of the edge it reads, and the end when there is
// none.
fn gw_ytake() (r: i64)
{
    let w: i64 = 0
    mut w = gw_add(GW_RECV, g_gw_yin, 0, 0)
    mut r = gw_end_at(w)
}

// The steps of the statement nd of a coroutine.
fn gw_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    let c: i64 = 0
    let op: i64 = 0
    let j: i64 = 0
    let head: i64 = 0
    let saved_b: i64 = 0
    let saved_c: i64 = 0
    let w: i64 = 0
    let call: i64 = 0
    let e: i64 = 0
    mut r = 0
    if nd > 0 && g_gw_on == 1 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_LIST {
            mut cur = nd
            while cur > 0 {
                if ast_field(cur, g_ast_kind) == ND_LIST {
                    mut one = ast_field(cur, g_ast_a)
                    mut cur = ast_field(cur, g_ast_b)
                } else {
                    mut one = cur
                    mut cur = 0
                }
                mut r = gw_stmt(one)
            }
        } else if k == ND_CALL || k == ND_HEAP_VALUE || k == ND_SEND_COPY {
            mut r = gw_call(gw_unbox(nd), 0)
        } else if k == ND_LET || k == ND_ASSIGN {
            mut c = gw_unbox(ast_field(nd, g_ast_b))
            if c > 0 && ast_field(c, g_ast_kind) == ND_CALL {
                mut r = gw_call(c, 0)
            } else if gw_touches(c) == 1 { mut g_gw_on = 0 }
            if k == ND_ASSIGN && gw_touches(ast_field(nd, g_ast_a)) == 1 { mut g_gw_on = 0 }
        } else if k == ND_IF {
            mut r = gw_if(nd)
        } else if k == ND_WHILE {
            mut r = gw_while(nd)
        } else if k == ND_FOR {
            // for over a range or a slice: as many turns as the data say
            if gw_touches(ast_field(nd, g_ast_a)) + gw_touches(ast_field(nd, g_ast_b)) > 0 { mut g_gw_on = 0 }
            mut r = gw_loop(0 - 1, ast_field(nd, g_ast_c))
        } else if k == ND_RETURN {
            if gw_touches(ast_field(nd, g_ast_a)) == 1 { mut g_gw_on = 0 }
            mut r = gw_add(GW_JMP, 0, 0 - 2, 0)
        } else if k == ND_BREAK {
            mut op = gw_add(GW_JMP, 0, 0, 0)
            mut w = vc_alloc(16)
            __mem_store(w, op)
            __mem_store(w + 8, g_gw_brk)
            mut g_gw_brk = w
        } else if k == ND_CONTINUE {
            mut r = gw_add(GW_JMP, 0, g_gw_cont, 0)
        } else if k == ND_MATCH {
            mut r = gw_match(nd)
        } else if k == ND_REGION {
            mut r = gw_stmt(ast_field(nd, g_ast_a))
        } else if k == ND_YIELD && g_gw_yform > 0 {
            // a plain yield: to the one edge it writes
            if g_gw_ynout != 1 || gw_touches(ast_field(nd, g_ast_a)) == 1 { mut g_gw_on = 0 }
            mut r = gw_yield(__mem_load(g_gw_yout))
        } else if k == ND_YIELD || k == ND_CONTRACT || k == ND_FUNC || k == ND_CLOSURE {
            mut r = 0
        } else if gw_touches(nd) == 1 { mut g_gw_on = 0 }
    }
}

// if: a send whose answer decides (if __chan_send_b(c, v) != 1), a wait
// for a value, or a choice.
fn gw_if(nd: i64) (r: i64)
{
    let c: i64 = 0
    let call: i64 = 0
    let op: i64 = 0
    let j: i64 = 0
    let lit: i64 = 0
    let name: string = 0
    let neg: i64 = 0
    mut c = ast_field(nd, g_ast_a)
    mut r = 0
    if ast_field(c, g_ast_kind) == ND_BINOP {
        if ast_field(c, g_ast_val) == OP_NE || ast_field(c, g_ast_val) == OP_EQ {
            mut call = gw_unbox(ast_field(c, g_ast_a))
            mut lit = ast_field(c, g_ast_b)
            if ast_field(call, g_ast_kind) != ND_CALL || ast_field(lit, g_ast_kind) != ND_INT || ast_field(lit, g_ast_val) != 1 { mut call = 0 }
            if ast_field(c, g_ast_val) == OP_NE { mut neg = 1 }
        }
    }
    if call > 0 {
        mut name = ast_field(call, g_ast_val)
        if my_str_eq(name, "__chan_send_b") + my_str_eq(name, "__chan_wait_recv") == 0 { mut call = 0 }
    }
    if call > 0 {
        // the answer 1 goes on with the then (== 1) or the else (!= 1)
        if my_str_eq(name, "__chan_send_b") == 1 {
            mut op = gw_add(GW_SEND, 0, 0, 0)
            if gw_touches(ast_field(ast_field(ast_field(call, g_ast_a), g_ast_b), g_ast_a)) == 1 { mut g_gw_on = 0 }
        } else {
            mut op = gw_add(GW_WAIT, 0, 0, 0)
        }
        if op < 16384 { __mem_store(g_gw_op + op * 32 + 8, gw_chan(ast_field(ast_field(call, g_ast_a), g_ast_a))) }
        if gw_chan(ast_field(ast_field(call, g_ast_a), g_ast_a)) < 0 { mut g_gw_on = 0 }
        if neg == 1 {
            // the else: when it goes on; the then: when it did not
            mut j = gw_stmt(ast_field(nd, g_ast_c))
            mut j = gw_add(GW_JMP, 0, 0, 0)
            mut r = gw_set_t1(op, g_gw_nop)
            mut r = gw_stmt(ast_field(nd, g_ast_b))
            mut r = gw_set_t1(j, g_gw_nop)
        } else {
            mut j = gw_stmt(ast_field(nd, g_ast_b))
            mut j = gw_add(GW_JMP, 0, 0, 0)
            mut r = gw_set_t1(op, g_gw_nop)
            mut r = gw_stmt(ast_field(nd, g_ast_c))
            mut r = gw_set_t1(j, g_gw_nop)
        }
    } else {
        if gw_touches(c) == 1 { mut g_gw_on = 0 }
        mut op = gw_add(GW_CHOICE, 0, 0, 0)
        mut r = gw_stmt(ast_field(nd, g_ast_b))
        mut j = gw_add(GW_JMP, 0, 0, 0)
        mut r = gw_set_t1(op, g_gw_nop)
        mut r = gw_stmt(ast_field(nd, g_ast_c))
        mut r = gw_set_t1(j, g_gw_nop)
    }
}

// A loop: at its head the step recv (a for over an edge, -1: a choice
// whether to go on), then the body.  Its breaks go behind it.
fn gw_loop(e: i64, body: i64) (r: i64)
{
    let head: i64 = 0
    let op: i64 = 0
    let saved_b: i64 = 0
    let saved_c: i64 = 0
    let w: i64 = 0
    mut saved_b = g_gw_brk
    mut saved_c = g_gw_cont
    mut g_gw_brk = 0
    mut head = g_gw_nop
    mut g_gw_cont = head
    if e >= 0 {
        mut op = gw_add(GW_RECV, e, 0, 0)
    } else if e == 0 - 1 { mut op = gw_add(GW_CHOICE, 0, 0, 0) } else { mut op = 0 - 1 }
    mut r = gw_stmt(body)
    mut r = gw_add(GW_JMP, 0, head, 0)
    if op >= 0 { mut r = gw_set_t1(op, g_gw_nop) }
    mut w = g_gw_brk
    while w > 0 {
        mut r = gw_set_t1(__mem_load(w), g_gw_nop)
        mut w = __mem_load(w + 8)
    }
    mut g_gw_brk = saved_b
    mut g_gw_cont = saved_c
}

// while: a for over an edge (emit_for_chan), while true (a loop), or a
// condition of the data; a condition that waits for a value
// (__chan_wait_recv(c) == 1) is that wait.
fn gw_while(nd: i64) (r: i64)
{
    let one: i64 = 0
    let take: i64 = 0
    let body: i64 = 0
    let c: i64 = 0
    let e: i64 = 0
    mut r = 0
    mut one = eg_for_chan(nd)
    if one > 0 {
        mut take = eg_call_in(ast_field(one, g_ast_a), "__chan_take")
        mut e = gw_chan(ast_field(ast_field(take, g_ast_a), g_ast_a))
        if e < 0 { mut g_gw_on = 0 }
        // the body: behind the let of the value in the then of the if
        mut body = ast_field(one, g_ast_b)
        if ast_field(body, g_ast_kind) == ND_LIST { mut body = ast_field(body, g_ast_b) }
        mut r = gw_loop(e, body)
    } else {
        mut c = ast_field(nd, g_ast_a)
        if ast_field(c, g_ast_kind) == ND_BINOP && ast_field(c, g_ast_val) == OP_EQ && ast_field(ast_field(c, g_ast_a), g_ast_kind) == ND_INT && ast_field(ast_field(c, g_ast_b), g_ast_kind) == ND_INT {
            // loop { }, while 1 == 1
            mut r = gw_loop(0 - 2, ast_field(nd, g_ast_b))
        } else if ast_field(c, g_ast_kind) == ND_INT && ast_field(c, g_ast_val) != 0 {
            mut r = gw_loop(0 - 2, ast_field(nd, g_ast_b))
        } else {
            mut take = 0
            if ast_field(c, g_ast_kind) == ND_BINOP && ast_field(c, g_ast_val) == OP_EQ {
                if ast_field(ast_field(c, g_ast_a), g_ast_kind) == ND_CALL && my_str_eq(ast_field(ast_field(c, g_ast_a), g_ast_val), "__chan_wait_recv") == 1 {
                    if ast_field(ast_field(c, g_ast_b), g_ast_kind) == ND_INT && ast_field(ast_field(c, g_ast_b), g_ast_val) == 1 { mut take = ast_field(c, g_ast_a) }
                }
            }
            if take > 0 {
                mut e = gw_chan(ast_field(ast_field(take, g_ast_a), g_ast_a))
                if e < 0 { mut g_gw_on = 0 }
                mut r = gw_wait_loop(e, ast_field(nd, g_ast_b))
            } else {
                if gw_touches(c) == 1 { mut g_gw_on = 0 }
                mut r = gw_loop(0 - 1, ast_field(nd, g_ast_b))
            }
        }
    }
}

// while __chan_wait_recv(c) == 1 { BODY }
fn gw_wait_loop(e: i64, body: i64) (r: i64)
{
    let head: i64 = 0
    let op: i64 = 0
    let saved_b: i64 = 0
    let saved_c: i64 = 0
    let w: i64 = 0
    mut saved_b = g_gw_brk
    mut saved_c = g_gw_cont
    mut g_gw_brk = 0
    mut head = g_gw_nop
    mut g_gw_cont = head
    mut op = gw_add(GW_WAIT, e, 0, 0)
    mut r = gw_stmt(body)
    mut r = gw_add(GW_JMP, 0, head, 0)
    mut r = gw_set_t1(op, g_gw_nop)
    mut w = g_gw_brk
    while w > 0 {
        mut r = gw_set_t1(__mem_load(w), g_gw_nop)
        mut w = __mem_load(w + 8)
    }
    mut g_gw_brk = saved_b
    mut g_gw_cont = saved_c
}

// match: any arm, or none.
fn gw_match(nd: i64) (r: i64)
{
    let w: i64 = 0
    let op: i64 = 0
    let ends: i64 = 0
    let j: i64 = 0
    let l: i64 = 0
    if gw_touches(ast_field(nd, g_ast_a)) == 1 { mut g_gw_on = 0 }
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut op = gw_add(GW_CHOICE, 0, 0, 0)
        mut r = gw_stmt(ast_field(ast_field(w, g_ast_a), g_ast_b))
        mut j = gw_add(GW_JMP, 0, 0, 0)
        mut l = vc_alloc(16)
        __mem_store(l, j)
        __mem_store(l + 8, ends)
        mut ends = l
        mut r = gw_set_t1(op, g_gw_nop)
        mut w = ast_field(w, g_ast_b)
    }
    while ends > 0 {
        mut r = gw_set_t1(__mem_load(ends), g_gw_nop)
        mut ends = __mem_load(ends + 8)
    }
    mut r = 0
}

// The node of the coroutine f, which reads the edges ins and writes outs
// (in the order of its channel parameters).
fn gw_coro(f: i64, name: string, ins: i64, nin: i64, outs: i64, nout: i64, form: i64) (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let first: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let ret: i64 = 0
    let tk: i64 = 0
    mut p = gw_proc(name, 0)
    mut g_gw_cn = 0
    // a coroutine that yields to the edges of its node: its parameters
    // chan<T> (form 1) or stream<T> (form 3) are the edges it reads
    mut g_gw_yform = 0
    if form > 0 && nout > 0 { mut g_gw_yform = form }
    mut tk = TYK_CHAN
    if form == 3 { mut tk = TYK_STREAM }
    if g_gw_yform > 0 {
        mut g_gw_yout = outs
        mut g_gw_ynout = nout
        mut k = 0
        while k < nout {
            mut r = gw_uses(p, __mem_load(outs + k * 8), 1)
            mut k = k + 1
        }
        mut nout = 0
    }
    if form == 2 {
        mut g_gw_yin = __mem_load(ins)
        mut r = gw_uses(p, g_gw_yin, 0)
        mut nin = 0
    }
    mut q = ast_field(f, g_ast_a)
    while q > 0 {
        if ty_kind(extract_type(q)) == tk {
            if n < nin {
                __mem_store(g_gw_cedge + g_gw_cn * 8, __mem_load(ins + n * 8))
                mut r = gw_uses(p, __mem_load(ins + n * 8), 0)
            } else if n - nin < nout {
                __mem_store(g_gw_cedge + g_gw_cn * 8, __mem_load(outs + (n - nin) * 8))
                mut r = gw_uses(p, __mem_load(outs + (n - nin) * 8), 1)
            } else {
                mut g_gw_on = 0
            }
            __mem_store(g_gw_cparam + g_gw_cn * 8, extract_name(q))
            mut g_gw_cn = g_gw_cn + 1
            mut n = n + 1
            if g_gw_cn >= 64 { mut g_gw_on = 0 }
        }
        mut q = extract_next(q)
    }
    if n != nin + nout { mut g_gw_on = 0 }
    mut first = g_gw_nop
    mut g_gw_brk = 0
    mut g_gw_cont = 0
    if g_gw_yform == 2 { mut r = gw_ytake() }
    mut r = gw_stmt(ast_field(f, g_ast_c))
    mut ret = gw_add(GW_END, 0, 0, 0)
    // a return goes to the end
    mut k = first
    while k < g_gw_nop {
        if __mem_load(g_gw_op + k * 32) == GW_JMP && __mem_load(g_gw_op + k * 32 + 16) == 0 - 2 {
            mut r = gw_set_t1(k, ret)
        }
        mut k = k + 1
    }
    mut g_gw_cn = 0
    mut g_gw_yform = 0
}

// --- a graph and its nodes ---------------------------------------------------

// The number of the constant expression nd, or -1.
fn gw_const(nd: i64, none: i64) (r: i64)
{
    mut r = none
    if nd > 0 {
        mut g_const_bad = 0
        mut g_const_limit = g_glob_count
        mut r = const_eval(nd)
        if g_const_bad != 0 { mut r = 0 - 1 }
    }
}

// The size of an edge, the expression nd: a constant, or the name of a let
// of the graph rec whose value is a constant; -1 otherwise.
fn gw_size(nd: i64, rec: i64) (r: i64)
{
    let w: i64 = 0
    let s: i64 = 0
    mut r = gw_const(nd, 0 - 1)
    if r < 0 && ast_field(nd, g_ast_kind) == ND_IDENT {
        mut w = __mem_load(rec + 128)
        while w > 0 {
            mut s = w
            if ast_field(w, g_ast_kind) == ND_LIST {
                mut s = ast_field(w, g_ast_a)
                mut w = ast_field(w, g_ast_b)
            } else {
                mut w = 0
            }
            if s > 0 {
                if ast_field(s, g_ast_kind) == ND_LET && my_str_eq(ast_field(s, g_ast_val), ast_field(nd, g_ast_val)) == 1 {
                    mut r = gw_const(ast_field(s, g_ast_b), 0 - 1)
                }
            }
        }
    }
}

// The edges of the port list p of a node, from the edges of its graph
// (map: the model's number of each edge of the graph) into at.
fn gw_ports(p: i64, map: i64, at: i64) (r: i64)
{
    mut r = 0
    while p > 0 {
        if r < 32 {
            __mem_store(at + r * 8, __mem_load(map + __mem_load(g_gp_port + p * 16) * 8))
        }
        mut r = r + 1
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    if r > 32 { mut g_gw_on = 0 }
}

// The nodes and edges of the graph g, whose parameter edges are the model's
// edges params (in their order); depth counts the graphs around it.
fn gw_graph(g: i64, params: i64, depth: i64) (r: i64)
{
    let rec: i64 = 0
    let ebase: i64 = 0
    let ne: i64 = 0
    let nbase: i64 = 0
    let nn: i64 = 0
    let map: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    let np: i64 = 0
    let nd: i64 = 0
    let ins: i64 = 0
    let outs: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let copies: i64 = 0
    let c: i64 = 0
    let f: i64 = 0
    let h: i64 = 0
    let sub: i64 = 0
    let kind: i64 = 0
    let name: string = 0
    let first: i64 = 0
    let last: i64 = 0
    mut rec = g_gp_graph + g * 256
    mut ebase = __mem_load(rec + 24)
    mut ne = __mem_load(rec + 32)
    mut nbase = __mem_load(rec + 40)
    mut nn = __mem_load(rec + 48)
    if depth > 8 { mut g_gw_on = 0 }
    mut map = vc_alloc(ne * 8 + 8)
    // the edges: its own, and those of its parameters, in their order
    while i < ne && g_gw_on == 1 {
        mut e = ebase + i * 48
        if __mem_load(e + 40) == 0 {
            if params == 0 || np >= 64 {
                mut g_gw_on = 0
            } else {
                __mem_store(map + i * 8, __mem_load(params + np * 8))
            }
            mut np = np + 1
        } else {
            mut c = gw_size(__mem_load(e + 40), rec)
            if c < 1 { mut g_gw_on = 0 }
            __mem_store(map + i * 8, gw_edge(c, __mem_load(e)))
            mut f = __mem_load(__mem_load(rec + 192) + i * 8)
            if f != 0 && g_gw_on == 1 { mut r = gw_first(__mem_load(map + i * 8), gp_count(f)) }
            // an edge that drops values never makes its writers wait: not
            // checked
            if __mem_load(__mem_load(rec + 216) + i * 8) != 0 { mut g_gw_on = 0 }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < nn && g_gw_on == 1 {
        mut nd = nbase + i * 96
        mut name = __mem_load(nd)
        mut ins = vc_alloc(32 * 8)
        mut outs = vc_alloc(32 * 8)
        mut nin = gw_ports(__mem_load(nd + 40), map, ins)
        mut nout = gw_ports(__mem_load(nd + 48), map, outs)
        mut copies = 1
        if __mem_load(nd + 24) != 0 { mut copies = gw_const(__mem_load(nd + 24), 0 - 1) }
        if copies < 1 || copies > 4 { mut g_gw_on = 0 }
        if (__mem_load(nd + 56) & 3) != 0 { mut g_gw_on = 0 }
        mut h = __mem_load(nd + 72) - 1
        mut kind = __mem_load(nd + 80)
        mut c = 0
        mut first = g_gw_np
        while c < copies && g_gw_on == 1 {
            if c > 0 && h < 0 {
                // a copy: the nodes of the first one again, with its steps
                mut r = gw_copy(first, last)
            } else if h >= 0 {
                // a graph: its parameters are the edges it reads, then those
                // it writes
                mut sub = vc_alloc((nin + nout) * 8 + 8)
                mut f = 0
                while f < nin + nout {
                    if f < nin { __mem_store(sub + f * 8, __mem_load(ins + f * 8)) } else { __mem_store(sub + f * 8, __mem_load(outs + (f - nin) * 8)) }
                    mut f = f + 1
                }
                mut r = gw_graph(h, sub, depth + 1)
            } else if kind > 0 {
                mut r = gw_part(kind, name, ins, nin, outs, nout)
            } else {
                mut f = eg_mget(g_ck_fns, str_hash(name))
                if f <= 0 {
                    mut g_gw_on = 0
                } else if ast_field(f, g_ast_kind) == ND_CORO {
                    mut r = gw_coro(f, name, ins, nin, outs, nout, __mem_load(nd + 88))
                } else {
                    // a function of a value: map, or sink without a result;
                    // one that gives a Result to two edges sends to one of
                    // them, as split does
                    if nin != 1 || nout > 2 { mut g_gw_on = 0 }
                    if nout == 2 {
                        mut r = gw_part(PART_SPLIT, name, ins, nin, outs, nout)
                    } else {
                        mut r = gw_part(PART_MAP, name, ins, nin, outs, nout)
                    }
                }
            }
            if c == 0 { mut last = g_gw_np }
            mut c = c + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// --- the search -------------------------------------------------------------
//
// A state is g_gw_w words: for each node its step, the values it holds
// and the values of its batch (step + held * 2^16 + batch * 2^32), then for
// each edge its values and whether a node closed it (values + closed *
// 2^32).

fn gw_pc(s: i64, p: i64) (r: i64)
{
    mut r = __mem_load(s + p * 8) & 65535
}

fn gw_ended(s: i64, p: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_gw_op + gw_pc(s, p) * 32) == GW_END { mut r = 1 }
}

// 1 when the edge e has ended in the state s: a node closed it, or every
// node that writes it has ended.
fn gw_edge_ended(s: i64, e: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut r = 0
    if (__mem_load(s + (g_gw_np + e) * 8) >> 32) != 0 {
        mut r = 1
    } else {
        mut n = __mem_load(g_gw_ewn + e * 8)
        mut r = 1
        while i < n {
            if gw_ended(s, __mem_load(g_gw_ew + (e * 32 + i) * 8)) == 0 { mut r = 0 }
            mut i = i + 1
        }
    }
}

// 1 when nobody reads the edge e any more.
fn gw_edge_gone(s: i64, e: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut n = __mem_load(g_gw_ern + e * 8)
    mut r = 1
    while i < n {
        if gw_ended(s, __mem_load(g_gw_er + (e * 32 + i) * 8)) == 0 { mut r = 0 }
        mut i = i + 1
    }
}

fn gw_count(s: i64, e: i64) (r: i64)
{
    mut r = __mem_load(s + (g_gw_np + e) * 8) & 4294967295
}

fn gw_put_count(s: i64, e: i64, v: i64) (r: i64)
{
    let w: i64 = 0
    mut w = __mem_load(s + (g_gw_np + e) * 8)
    __mem_store(s + (g_gw_np + e) * 8, (w & (0 - 4294967296)) | v)
    mut r = 0
}

// A copy of the state s whose node p is at step pc, holds held and has the
// batch b.
fn gw_next(s: i64, p: i64, pc: i64, held: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    mut r = vc_alloc(g_gw_w * 8)
    while i < g_gw_w {
        __mem_store(r + i * 8, __mem_load(s + i * 8))
        mut i = i + 1
    }
    __mem_store(r + p * 8, pc + (held << 16) + (b << 32))
}

// The state t to look at, unless it was seen.
fn gw_push(t: i64) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    let q: i64 = 0
    let same: i64 = 0
    if g_gw_nseen >= 200000 || g_gw_nstack >= 200000 {
        // too many: the search stops without an answer
        mut g_gw_nseen = 200000
        return
    }
    // copies of a node are alike: their words in order
    while i < g_gw_np {
        mut k = i + 1
        while k < g_gw_np {
            if __mem_load(g_gw_pclass + k * 8) == __mem_load(g_gw_pclass + i * 8) && __mem_load(t + k * 8) < __mem_load(t + i * 8) {
                mut q = __mem_load(t + k * 8)
                __mem_store(t + k * 8, __mem_load(t + i * 8))
                __mem_store(t + i * 8, q)
            }
            mut k = k + 1
        }
        mut i = i + 1
    }
    mut i = 0
    mut h = 0 - 3750763034362895579
    while i < g_gw_w {
        mut h = (h ^ __mem_load(t + i * 8)) * 1099511628211
        mut i = i + 1
    }
    mut k = (h >> 3) & (g_gw_seen_cap - 1)
    mut r = 0
    while r == 0 {
        mut q = __mem_load(g_gw_seen + k * 8)
        if q == 0 {
            __mem_store(g_gw_seen + k * 8, t)
            mut g_gw_nseen = g_gw_nseen + 1
            __mem_store(g_gw_stack + g_gw_nstack * 8, t)
            mut g_gw_nstack = g_gw_nstack + 1
            mut r = 1
        } else {
            mut same = 1
            mut i = 0
            while i < g_gw_w && same == 1 {
                if __mem_load(q + i * 8) != __mem_load(t + i * 8) { mut same = 0 }
                mut i = i + 1
            }
            if same == 1 { mut r = 2 }
            mut k = (k + 1) & (g_gw_seen_cap - 1)
        }
    }
}

// The steps that the node p can take in the state s, pushed; how many.
fn gw_steps(s: i64, p: i64) (r: i64)
{
    let w: i64 = 0
    let pc: i64 = 0
    let held: i64 = 0
    let b: i64 = 0
    let op: i64 = 0
    let e: i64 = 0
    let t1: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let k: i64 = 0
    let x: i64 = 0
    mut r = 0
    mut w = __mem_load(s + p * 8)
    mut pc = w & 65535
    mut held = (w >> 16) & 65535
    mut b = w >> 32
    mut op = __mem_load(g_gw_op + pc * 32)
    mut e = __mem_load(g_gw_op + pc * 32 + 8)
    mut t1 = __mem_load(g_gw_op + pc * 32 + 16)
    if op == GW_JMP {
        mut x = gw_push(gw_next(s, p, t1, held, b))
        mut r = 1
    }
    if op == GW_CHOICE {
        mut x = gw_push(gw_next(s, p, pc + 1, held, b))
        mut x = gw_push(gw_next(s, p, t1, held, b))
        mut r = 1
    }
    if op == GW_IO || op == GW_CLOSE {
        mut t = gw_next(s, p, pc + 1, held, b)
        if op == GW_CLOSE { __mem_store(t + (g_gw_np + e) * 8, __mem_load(t + (g_gw_np + e) * 8) | 4294967296) }
        mut x = gw_push(t)
        mut r = 1
    }
    if op == GW_SEND {
        if gw_edge_gone(s, e) == 1 {
            mut x = gw_push(gw_next(s, p, t1, held, b))
            mut r = 1
        } else {
            mut n = gw_count(s, e)
            if n < __mem_load(g_gw_ecap + e * 8) {
                mut t = gw_next(s, p, pc + 1, held, b)
                mut x = gw_put_count(t, e, n + 1)
                mut x = gw_push(t)
                mut r = 1
            }
        }
    }
    if op == GW_RECV || op == GW_RECVB || op == GW_WAIT {
        mut n = gw_count(s, e)
        if n > 0 {
            if op == GW_WAIT {
                mut x = gw_push(gw_next(s, p, pc + 1, held, b))
            } else {
                mut k = 1
                if op == GW_RECVB {
                    mut k = n
                    if k > 64 { mut k = 64 }
                }
                // a batch that goes nowhere is dropped at once
                if __mem_load(g_gw_op + pc * 32 + 24) == 1 {
                    mut t = gw_next(s, p, pc + 1, held, 0)
                } else {
                    mut t = gw_next(s, p, pc + 1, held, k)
                }
                mut x = gw_put_count(t, e, n - k)
                mut x = gw_push(t)
            }
            mut r = 1
        } else if gw_edge_ended(s, e) == 1 {
            mut x = gw_push(gw_next(s, p, t1, held, 0))
            mut r = 1
        }
    }
    if op == GW_TAKE {
        mut n = gw_count(s, e)
        mut t = gw_next(s, p, pc + 1, held, b)
        if n > 0 { mut x = gw_put_count(t, e, n - 1) }
        mut x = gw_push(t)
        mut r = 1
    }
    if op == GW_HELD {
        // e: 1 all of the batch, 2 any number of it, 3 the rest, 4 all of
        // it for the last time
        if e == 1 { mut x = gw_push(gw_next(s, p, pc + 1, b, b)) }
        if e == 3 || e == 4 { mut x = gw_push(gw_next(s, p, pc + 1, b, 0)) }
        if e == 2 {
            while k <= b {
                mut x = gw_push(gw_next(s, p, pc + 1, k, b - k))
                mut k = k + 1
            }
        }
        mut r = 1
    }
    if op == GW_SENDH {
        if held == 0 {
            mut x = gw_push(gw_next(s, p, pc + 1, 0, b))
            mut r = 1
        } else if gw_edge_gone(s, e) == 1 {
            mut x = gw_push(gw_next(s, p, pc + 1, 0, b))
            mut r = 1
        } else {
            mut n = gw_count(s, e)
            if n < __mem_load(g_gw_ecap + e * 8) {
                mut t = gw_next(s, p, pc, held - 1, b)
                mut x = gw_put_count(t, e, n + 1)
                mut x = gw_push(t)
                mut r = 1
            }
        }
    }
}

// The first node whose next step touches no edge (a jump, a choice, what
// a batch holds, a wait for a descriptor), -1 when there is none.
fn gw_local(s: i64) (r: i64)
{
    let p: i64 = 0
    let op: i64 = 0
    let pc: i64 = 0
    mut r = 0 - 1
    while p < g_gw_np && r < 0 {
        mut pc = gw_pc(s, p)
        mut op = __mem_load(g_gw_op + pc * 32)
        if op == GW_JMP || op == GW_CHOICE || op == GW_HELD || op == GW_IO {
            // but not one to its end: that the others see
            mut r = p
            if op == GW_JMP || op == GW_CHOICE {
                if __mem_load(g_gw_op + __mem_load(g_gw_op + pc * 32 + 16) * 32) == GW_END { mut r = 0 - 1 }
            }
            if op != GW_JMP {
                if __mem_load(g_gw_op + (pc + 1) * 32) == GW_END { mut r = 0 - 1 }
            }
        }
        mut p = p + 1
    }
}

// What the node p waits for in the state s, on the standard error.
fn gw_say_wait(s: i64, p: i64) (r: i64)
{
    let op: i64 = 0
    let e: i64 = 0
    let w: i64 = 0
    mut op = __mem_load(g_gw_op + gw_pc(s, p) * 32)
    mut e = __mem_load(g_gw_op + gw_pc(s, p) * 32 + 8)
    // for the graph of the program (--emit-graph): who waits for what
    if g_gw_wait == 0 { mut g_gw_wait = malloc(1024 * 56) }
    if g_gw_nwait < 1024 {
        mut w = g_gw_wait + g_gw_nwait * 56
        __mem_store(w, g_gw_gname)
        __mem_store(w + 8, g_gw_gline)
        __mem_store(w + 16, __mem_load(g_gw_pname + p * 8))
        __mem_store(w + 24, 2)
        if op == GW_SEND || op == GW_SENDH { __mem_store(w + 24, 1) }
        __mem_store(w + 32, __mem_load(g_gw_ename + e * 8))
        __mem_store(w + 40, 0)
        __mem_store(w + 48, 0)
        if __mem_load(g_gw_ewn + e * 8) > 0 { __mem_store(w + 40, __mem_load(g_gw_pname + __mem_load(g_gw_ew + e * 32 * 8) * 8)) }
        if __mem_load(g_gw_ern + e * 8) > 0 { __mem_store(w + 48, __mem_load(g_gw_pname + __mem_load(g_gw_er + e * 32 * 8) * 8)) }
        mut g_gw_nwait = g_gw_nwait + 1
    }
    mut r = err_puts("  ")
    mut r = err_puts(__mem_load(g_gw_pname + p * 8))
    if op == GW_SEND || op == GW_SENDH {
        mut r = err_puts(" waits for room in ")
    } else {
        mut r = err_puts(" waits for a value of ")
    }
    if __mem_load(g_gw_ename + e * 8) != 0 {
        mut r = err_puts("the edge ")
        mut r = err_puts(__mem_load(g_gw_ename + e * 8))
    } else {
        mut r = err_puts("the edge from ")
        if __mem_load(g_gw_ewn + e * 8) > 0 { mut r = err_puts(__mem_load(g_gw_pname + __mem_load(g_gw_ew + e * 32 * 8) * 8)) }
        mut r = err_puts(" to ")
        if __mem_load(g_gw_ern + e * 8) > 0 { mut r = err_puts(__mem_load(g_gw_pname + __mem_load(g_gw_er + e * 32 * 8) * 8)) }
    }
    mut r = err_newline()
}

// 1 when the nodes and edges of the model, as a graph of their own (a node
// and an edge meet where the node reads or writes the edge; the copies of
// a node are one), have no loop.  Such a graph cannot come to wait for
// ever: a node that waits for a value of an edge waits for its writers,
// which wait for other edges (the edge is empty, so not for room in it); a
// node that waits for room waits for the readers, which wait for other
// edges; so the nodes that wait form a path that never goes back the way
// it came, which in a graph without loops ends at a node that does not
// wait.
fn gw_forest() (r: i64)
{
    let up: i64 = 0
    let seen: i64 = 0
    let e: i64 = 0
    let k: i64 = 0
    let p: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let way: i64 = 0
    let n: i64 = 0
    // union-find over the nodes (0 to 63) and the edges (64 on)
    mut up = vc_alloc(8 * 256)
    mut seen = vc_alloc(64 * 128 + 8)
    while k < 192 {
        __mem_store(up + k * 8, k)
        mut k = k + 1
    }
    mut r = 1
    while e < g_gw_ne {
        while way < 2 {
            if way == 0 { mut n = __mem_load(g_gw_ewn + e * 8) } else { mut n = __mem_load(g_gw_ern + e * 8) }
            mut k = 0
            while k < n {
                if way == 0 { mut p = __mem_load(g_gw_ew + (e * 32 + k) * 8) } else { mut p = __mem_load(g_gw_er + (e * 32 + k) * 8) }
                mut p = __mem_load(g_gw_pclass + p * 8)
                if __byte_load(seen, p * 128 + e) == 0 {
                    __byte_store(seen, p * 128 + e, way + 1)
                    mut a = gw_root(up, p)
                    mut b = gw_root(up, 64 + e)
                    if a == b {
                        mut r = 0
                    } else {
                        __mem_store(up + a * 8, b)
                    }
                } else {
                    // a node that reads the edge it writes: a loop
                    if __byte_load(seen, p * 128 + e) != way + 1 { mut r = 0 }
                }
                mut k = k + 1
            }
            mut way = way + 1
        }
        mut way = 0
        mut e = e + 1
    }
}

fn gw_root(up: i64, k: i64) (r: i64)
{
    mut r = k
    while __mem_load(up + r * 8) != r { mut r = __mem_load(up + r * 8) }
}

// Looks at the states of the model from the start; says when one is found
// in which every node that has not ended waits.
fn gw_search(name: string, line: i64) (r: i64)
{
    let s: i64 = 0
    let p: i64 = 0
    let moved: i64 = 0
    let open: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let dup: i64 = 0
    mut g_gw_w = g_gw_np + g_gw_ne
    mut g_gw_seen_cap = 524288
    mut g_gw_seen = malloc(g_gw_seen_cap * 8)
    mut g_gw_stack = malloc(200008 * 8)
    mut g_gw_nseen = 0
    mut g_gw_nstack = 0
    mut s = vc_alloc(g_gw_w * 8)
    while p < g_gw_np {
        __mem_store(s + p * 8, __mem_load(g_gw_pstart + p * 8))
        mut p = p + 1
    }
    // the first values of the edges are there
    mut p = 0
    while p < g_gw_ne {
        __mem_store(s + (g_gw_np + p) * 8, __mem_load(g_gw_efirst + p * 8))
        mut p = p + 1
    }
    mut r = gw_push(s)
    mut r = 0
    while g_gw_nstack > 0 && r == 0 && g_gw_nseen < 200000 {
        mut g_gw_nstack = g_gw_nstack - 1
        mut s = __mem_load(g_gw_stack + g_gw_nstack * 8)
        mut moved = 0
        mut open = 0
        // a node at a step that touches no edge takes it alone: the other
        // nodes cannot see it, and it changes nothing for them, so the
        // orders with the others in between come to the same states
        mut p = gw_local(s)
        if p >= 0 {
            mut open = 1
            mut moved = gw_steps(s, p)
        } else {
        mut p = 0
        while p < g_gw_np {
            if gw_ended(s, p) == 0 {
                mut open = 1
                mut moved = moved + gw_steps(s, p)
            }
            mut p = p + 1
        }
        }
        if moved == 0 && open == 1 {
            mut g_gw_gname = name + 0
            mut g_gw_gline = line
            if g_vc_strict == 1 {
                mut r = error_at(line, vc_cat3("the graph ", name, " may come to wait for ever: every node waits, and nothing will come"), 0)
            } else {
                mut r = warn_at(line, vc_cat3("the graph ", name, " may come to wait for ever: every node waits, and nothing will come"), 0)
            }
            mut p = 0
            while p < g_gw_np {
                if gw_ended(s, p) == 0 {
                    // the copies that wait for the same are one line
                    mut dup = 0
                    mut j = 0
                    while j < p {
                        if gw_ended(s, j) == 0 && my_str_eq(__mem_load(g_gw_pname + j * 8), __mem_load(g_gw_pname + p * 8)) == 1 {
                            if __mem_load(g_gw_op + gw_pc(s, j) * 32 + 8) == __mem_load(g_gw_op + gw_pc(s, p) * 32 + 8) { mut dup = 1 }
                        }
                        mut j = j + 1
                    }
                    if dup == 0 { mut i = gw_say_wait(s, p) }
                }
                mut p = p + 1
            }
            mut r = 1
        }
    }
}

// The graph g, which runs as a whole: its model, and the search.
fn gw_check(g: i64) (r: i64)
{
    let rec: i64 = 0
    let w: i64 = 0
    let s: i64 = 0
    mut rec = g_gp_graph + g * 256
    mut g_gw_on = 1
    // graph_keep(): its nodes get values from outside
    mut w = __mem_load(rec + 128)
    while w > 0 {
        mut s = w
        if ast_field(w, g_ast_kind) == ND_LIST {
            mut s = ast_field(w, g_ast_a)
            mut w = ast_field(w, g_ast_b)
        } else {
            mut w = 0
        }
        if s > 0 {
            if ast_field(s, g_ast_kind) == ND_LET && ast_field(s, g_ast_b) > 0 {
                if ast_field(ast_field(s, g_ast_b), g_ast_kind) == ND_CALL && my_str_eq(ast_field(ast_field(s, g_ast_b), g_ast_val), "graph_keep") == 1 { mut g_gw_on = 0 }
            }
        }
    }
    mut g_gw_nop = 0
    mut g_gw_np = 0
    mut g_gw_ne = 0
    mut r = gw_graph(g, 0, 0)
    if g_gw_on == 1 && g_gw_np > 0 && g_gw_nop < 16384 {
        if gw_forest() == 0 { mut r = gw_search(__mem_load(rec), __mem_load(rec + 8)) }
    }
    mut r = 0
}

// Every graph that runs as a whole: the graph of the program, and those
// whose parameters are all values.
fn gw_program() (r: i64)
{
    let g: i64 = 0
    let p: i64 = 0
    let ok: i64 = 0
    mut g_gw_op = malloc(16384 * 32)
    mut g_gw_pstart = malloc(64 * 8)
    mut g_gw_pname = malloc(64 * 8)
    mut g_gw_pclass = malloc(64 * 8)
    mut g_gw_ecap = malloc(128 * 8)
    mut g_gw_efirst = malloc(128 * 8)
    mut g_gw_ename = malloc(128 * 8)
    mut g_gw_ewn = malloc(128 * 8)
    mut g_gw_ern = malloc(128 * 8)
    mut g_gw_ew = malloc(128 * 32 * 8)
    mut g_gw_er = malloc(128 * 32 * 8)
    mut g_gw_cparam = malloc(64 * 8)
    mut g_gw_cedge = malloc(64 * 8)
    while g < g_gp_graphs {
        mut ok = 1
        mut p = __mem_load(g_gp_graph + g * 256 + 144)
        while p > 0 {
            if ty_kind(extract_type(p)) == TYK_CHAN { mut ok = 0 }
            mut p = extract_next(p)
        }
        if ok == 1 { mut r = gw_check(g) }
        mut g = g + 1
    }
    mut r = 0
}
