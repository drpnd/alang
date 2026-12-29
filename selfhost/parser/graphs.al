// alang self-hosting compiler (selfhost/parser.al): graphs.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Graphs ===
//
//   graph NAME {
//       jobs = chan<i64>(8)                          an edge
//       let n: i64 = graph_num(0, 100)               a value for the nodes
//       rows(n) |> jobs |> @left/compute[4] |> done  nodes between edges
//       (a, b) |> merge |> @page/draw
//   }
//
// Its nodes are coroutines, functions, routes, other graphs and the parts
// of lib/graph.al (source, sink, map, ...), its edges channels.  A
// coroutine gets the channels it reads, then those it writes, then the
// arguments in its parentheses.  @HOST/ names the host that runs it and
// [N] how many copies run there; @HOST[]/ names a group of hosts, which all
// run the node, and which may come and go.  Between two nodes |> is an edge
// without a name.
//
//   graph NAME(from: chan<i64>, to: chan<i64>, k: i64) { ... }
//
// A graph with parameters is a node of other graphs: the edges it reads,
// then those it writes, then its arguments.
//
// Every graph becomes a function, NAME.graph: calls of lib/graph.al that
// describe its edges and its nodes, with a closure for every node that
// makes the coroutine of a copy.  A node that is a graph is a call of the
// function of that graph.  The function main of the program calls the
// function of the graph without parameters that no graph uses as a node
// (gp_lower).

let g_gp_name: string = 0      // the name of the graph, 0 without one
let g_gp_line: i64 = 0
let g_gp_edge: i64 = 0      // edges of 48 bytes: the name (0: between two
let g_gp_edges: i64 = 0     //   nodes), then the fields GE_...
const GE_TYPE = 8           // the type of the values (0: not known yet)
const GE_LINE = 16          // the line
const GE_WRITERS = 24       // the nodes that write it
const GE_READERS = 32       // those that read it
const GE_SIZE = 40          // its size, an expression; 0 for a parameter
                            //   of the graph
let g_gp_node: i64 = 0      // nodes of 96 bytes: the name, then the
let g_gp_nodes: i64 = 0     //   fields GN_...
const GN_HOST = 8           // the host (0: none)
const GN_LINE = 16          // the line
const GN_COPIES = 24        // how many copies (0: one)
const GN_ARGS = 32          // the arguments
const GN_READS = 40         // the ports read
const GN_WRITES = 48        // the ports written
const GN_FLAGS = 56         // NODE_GROUP when the host is a group, +
                            //   NODE_SPAWN for spawn NAME, + NODE_MEMO for
                            //   NAME[memo]
const GN_NAMES = 64         // the names in the arguments (clo_free_names)
const GN_GRAPH = 72         // the graph that the node is, plus 1 (0: none)
const GN_PART = 80          // the part of the library that it is
                            //   (gp_part_kind), 11 for a route of the
                            //   program, 0 for a coroutine, a function or
                            //   a graph
const GN_EXTRA = 88         // the number of that route; for a coroutine
                            //   that yields its form, and for spawn the
                            //   graph that it starts, plus 1 (0: a
                            //   coroutine)
let g_gp_port: i64 = 0      // ports of 16 bytes, the edge and the next
let g_gp_ports: i64 = 1     //   port of the node; 0 ends a list.  One
                            //   table for all graphs
let g_gp_pname: i64 = 0     // for each port the name it has in the chain
let g_gp_pnext: i64 = 0     //   (NAME: EDGE), 0 for none; the name of the
                            //   port that gp_port_add adds next
let g_gp_code: i64 = 0      // the statements of its function so far, and
let g_gp_last: i64 = 0      //   the last
let g_gp_ecall: i64 = 0     // for every edge the call of graph_edge that
                            //   describes it (0 for a parameter)
let g_gp_params: i64 = 0    // the parameters of the graph (parse_params);
                            //   for one with ports, those that are edges
                            //   first: its streams, its results, then the
                            //   values (gp_parse_params)
let g_gp_efirst: i64 = 0    // for each edge the list of its first values
                            //   (NAME = chan<T>(SIZE, first: [V, ...])),
                            //   0 for none
let g_gp_nneed: i64 = 0     // for each node what needs(...) in its
                            //   brackets says, a text, or 0 (=== Hosts that
                            //   a node needs ===)
let g_gp_nopt: i64 = 0      // for each node its options (NAME[N, OPTION]),
                            //   64 bytes: +0 ORDER_..., +8 F of by F, +16
                            //   FAIL_..., +24 K and +32 MS of restart(K,
                            //   MS), +40 the edge of fail: EDGE, +48 1 for
                            //   state, +56 then the arguments as written
                            //   (GN_ARGS of the node has graph_state()
                            //   behind them)
let g_gp_efull: i64 = 0     // for each edge what it does when it is full
                            //   (FULL_...), 0: its writers wait
let g_gp_din: i64 = 0       // a graph with ports (stream<T> parameters
let g_gp_dout: i64 = 0      //   and results): how many edges it reads and
                            //   writes; -1 for a graph of chan<T>
let g_gp_pck: i64 = 0       // the closures of parts, 48 bytes each: the
let g_gp_pcks: i64 = 0      //   call of graph_part, the closure, the kind
let g_gp_pck_cap: i64 = 0   //   of the part, the types of the edges it
                            //   reads and writes, the line (gp_ck_part)
let g_gp_rcoro: i64 = 0     // for every route two words: 1 when its
                            //   coroutine as a node is written, with one
                            //   edge and with one for each arm
let g_gp_store: i64 = 0     // 1 when a graph of the program has a node
                            //   with memo, or a source or a sink of a
                            //   name of the store: do_parse takes
                            //   lib/graph_store.al in (=== Memo ===)
let g_gp_omemo: i64 = 0     // gp_parse_opts: 1 when the options had memo

// A program may have several graphs.  The variables above and the places
// below are those of one of them, the open one; the others wait in records
// of 256 bytes (gp_keep writes one, gp_open reads it):
//   +0 name, +8 line, +16 where, +24 edge, +32 edges, +40 node, +48 nodes,
//   +56 st, +64 nst, +72 nat, +80 eat, +88 use, +96 nuse, +104 kw,
//   +112 open, +120 close, +128 code, +136 last, +144 params, +152 ecall,
//   +160 pat, +168 npat, +176 din, +184 dout, +192 efirst,
//   +200 how many nodes of graphs it is,
//   +208 for gp_walk: 1 while its nodes are looked at, 2 afterwards,
//   +216 efull, +224 nopt, +232 nneed
let g_gp_graph: i64 = 0
let g_gp_graphs: i64 = 0
let g_gp_cur: i64 = 0       // the open one
let g_gp_main: i64 = 0      // the graph of the program, plus 1; 0: none

// Where the parts of the graph are in its file, for --emit-graph: a place
// is two words, its first byte and the byte after it, both 0 when the
// part is left out.
let g_gp_kw: i64 = 0        // the token of the word graph
let g_gp_open: i64 = 0      // the byte after { and the first byte of }
let g_gp_close: i64 = 0
let g_gp_st: i64 = 0        // statements, 24 bytes each: the kind (1 let,
let g_gp_nst: i64 = 0       //   2 edge, 3 chain) and its place
let g_gp_nat: i64 = 0       // nodes, 88 bytes each: the statement, the
                            //   node, @HOST/, the name, [COPIES] and
                            //   (ARGUMENTS)
let g_gp_eat: i64 = 0       // edges, 64 bytes each: the statement (-1:
                            //   none), the name, the type in < >, the size
                            //   in ( ), the byte after >
let g_gp_use: i64 = 0       // names of edges in chains, 24 bytes each:
let g_gp_nuse: i64 = 0      //   the edge and the place
let g_gp_pat: i64 = 0       // the names of the parameters, a place each
let g_gp_npat: i64 = 0      //   (the first 64)

// The place of the tokens t0 to t1 (both in it) at address a.
fn gp_span(a: i64, t0: i64, t1: i64) (r: i64)
{
    __mem_store(a, __mem_load(g_tok_pos + t0 * 8))
    __mem_store(a + 8, __mem_load(g_tok_end + t1 * 8))
    mut r = 0
}

// What the variables say about the open graph goes into its record.
fn gp_keep() (r: i64)
{
    let p: i64 = 0
    if g_gp_graphs > 0 {
        mut p = g_gp_graph + g_gp_cur * 256
        __mem_store(p, g_gp_name)
        __mem_store(p + 8, g_gp_line)
        __mem_store(p + 16, g_gp_where)
        __mem_store(p + 24, g_gp_edge)
        __mem_store(p + 32, g_gp_edges)
        __mem_store(p + 40, g_gp_node)
        __mem_store(p + 48, g_gp_nodes)
        __mem_store(p + 56, g_gp_st)
        __mem_store(p + 64, g_gp_nst)
        __mem_store(p + 72, g_gp_nat)
        __mem_store(p + 80, g_gp_eat)
        __mem_store(p + 88, g_gp_use)
        __mem_store(p + 96, g_gp_nuse)
        __mem_store(p + 104, g_gp_kw)
        __mem_store(p + 112, g_gp_open)
        __mem_store(p + 120, g_gp_close)
        __mem_store(p + 128, g_gp_code)
        __mem_store(p + 136, g_gp_last)
        __mem_store(p + 144, g_gp_params)
        __mem_store(p + 152, g_gp_ecall)
        __mem_store(p + 160, g_gp_pat)
        __mem_store(p + 168, g_gp_npat)
        __mem_store(p + 176, g_gp_din)
        __mem_store(p + 184, g_gp_dout)
        __mem_store(p + 192, g_gp_efirst)
        __mem_store(p + 216, g_gp_efull)
        __mem_store(p + 224, g_gp_nopt)
        __mem_store(p + 232, g_gp_nneed)
    }
    mut r = 0
}

// The graph g becomes the open one.
fn gp_open(g: i64) (r: i64)
{
    mut r = gp_keep()
    mut r = gp_load(g)
}

// The variables get what the record of the graph g says, and the open
// graph is not kept first (--emit-graph, which only reads them).
fn gp_load(g: i64) (r: i64)
{
    let p: i64 = 0
    mut p = g_gp_graph + g * 256
    mut g_gp_cur = g
    mut g_gp_name = __mem_load(p)
    mut g_gp_line = __mem_load(p + 8)
    mut g_gp_where = __mem_load(p + 16)
    mut g_gp_edge = __mem_load(p + 24)
    mut g_gp_edges = __mem_load(p + 32)
    mut g_gp_node = __mem_load(p + 40)
    mut g_gp_nodes = __mem_load(p + 48)
    mut g_gp_st = __mem_load(p + 56)
    mut g_gp_nst = __mem_load(p + 64)
    mut g_gp_nat = __mem_load(p + 72)
    mut g_gp_eat = __mem_load(p + 80)
    mut g_gp_use = __mem_load(p + 88)
    mut g_gp_nuse = __mem_load(p + 96)
    mut g_gp_kw = __mem_load(p + 104)
    mut g_gp_open = __mem_load(p + 112)
    mut g_gp_close = __mem_load(p + 120)
    mut g_gp_code = __mem_load(p + 128)
    mut g_gp_last = __mem_load(p + 136)
    mut g_gp_params = __mem_load(p + 144)
    mut g_gp_ecall = __mem_load(p + 152)
    mut g_gp_pat = __mem_load(p + 160)
    mut g_gp_npat = __mem_load(p + 168)
    mut g_gp_din = __mem_load(p + 176)
    mut g_gp_dout = __mem_load(p + 184)
    mut g_gp_efirst = __mem_load(p + 192)
    mut g_gp_efull = __mem_load(p + 216)
    mut g_gp_nopt = __mem_load(p + 224)
    mut g_gp_nneed = __mem_load(p + 232)
    mut r = 0
}

// A new graph, which is the open one now: its number.
fn gp_new(name: string, line: i64) (r: i64)
{
    mut r = gp_keep()
    if g_gp_graph == 0 {
        mut g_gp_graph = malloc(262144)
        mut g_gp_port = malloc(131072)
        mut g_gp_pname = malloc(65536)
    }
    if g_gp_graphs >= 1024 {
        mut r = error_at(line, "too many graphs in one program (limit 1024)", name)
        mut g_gp_graphs = 1023
    }
    mut g_gp_cur = g_gp_graphs
    mut g_gp_graphs = g_gp_graphs + 1
    mut g_gp_name = name
    mut g_gp_line = line
    mut g_gp_where = line
    mut g_gp_edge = malloc(49152)
    mut g_gp_edges = 0
    mut g_gp_node = malloc(98304)
    mut g_gp_nodes = 0
    mut g_gp_st = malloc(24576)
    mut g_gp_nst = 0
    mut g_gp_nat = malloc(90112)
    mut g_gp_eat = malloc(65536)
    mut g_gp_use = malloc(196608)
    mut g_gp_nuse = 0
    mut g_gp_ecall = malloc(8192)
    mut g_gp_efirst = malloc(8192)
    mut g_gp_efull = malloc(8192)
    mut g_gp_nopt = malloc(65536)
    mut g_gp_nneed = malloc(8192)
    mut g_gp_pat = malloc(1024)
    mut g_gp_npat = 0
    mut g_gp_kw = 0
    mut g_gp_open = 0
    mut g_gp_close = 0
    mut g_gp_code = 0
    mut g_gp_last = 0
    mut g_gp_params = 0
    mut g_gp_din = -1
    mut g_gp_dout = -1
    mut r = gp_keep()
    mut r = g_gp_cur
}

// The graph with this name, or -1.
fn gp_find(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    while i < g_gp_graphs {
        if my_str_eq(__mem_load(g_gp_graph + i * 256), name) == 1 { mut r = i }
        mut i = i + 1
    }
}

// The function that describes the graph with this name.
fn gp_fn_name(name: string) (r: string)
{
    mut r = str_join(name, ".graph")
}

// The variables of that function with the number of the edge e of the
// open graph, and of its node i.
fn gp_edge_var(e: i64) (r: string)
{
    mut r = str_join("graph.e", int_text(e))
    if __mem_load(g_gp_edge + e * 48 + GE_SIZE) == 0 { mut r = __mem_load(g_gp_edge + e * 48) }
}
fn gp_node_var(i: i64) (r: string)
{
    mut r = str_join("graph.n", int_text(i))
}

// The statement mut NAME = VALUE.
fn gp_set(name: string, value: i64) (r: i64)
{
    mut r = emit_let(name, 0, value)
    put_c(r, 1)
    mut r = r + 0
}

// One more statement of the function of the open graph.
fn gp_stmt(s: i64) (r: i64)
{
    let w: i64 = 0
    mut w = emit_stmtlist(s, 0)
    if g_gp_code == 0 {
        mut g_gp_code = w
    } else {
        put_b(g_gp_last, w)
    }
    mut g_gp_last = w
    mut r = 0
}

// An argument list of up to three expressions; a and the rest are 0 when
// there are fewer.
fn gp_args(a: i64, b: i64, c: i64) (r: i64)
{
    mut r = 0
    if c != 0 { mut r = emit_stmtlist(c, 0) }
    if b != 0 { mut r = emit_stmtlist(b, r) }
    if a != 0 { mut r = emit_stmtlist(a, r) }
}

// The edge with this name, or -1.
fn gp_edge_find(name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    while i < g_gp_edges {
        if __mem_load(g_gp_edge + i * 48) != 0 {
            if my_str_eq(__mem_load(g_gp_edge + i * 48), name) == 1 { mut r = i }
        }
        mut i = i + 1
    }
}

// One more edge, and the statement that describes it; the size 0 is a
// parameter of the graph, which needs none.
fn gp_edge_add(name: string, el: i64, size: i64, line: i64) (r: i64)
{
    let e: i64 = 0
    let c: i64 = 0
    mut r = g_gp_edges
    if g_gp_edges >= 1024 {
        mut e = error_at(line, "too many edges in a graph (limit 1024)", 0)
        mut r = 0
    } else {
        mut e = g_gp_edge + g_gp_edges * 48
        __mem_store(e, name)
        __mem_store(e + GE_TYPE, el)
        __mem_store(e + GE_LINE, line)
        __mem_store(e + GE_SIZE, size)
        mut e = g_gp_eat + g_gp_edges * 64
        __mem_store(e, -1)
        __mem_store(e + 8, 0)
        __mem_store(e + 16, 0)
        __mem_store(e + 24, 0)
        __mem_store(e + 32, 0)
        __mem_store(e + 40, 0)
        __mem_store(e + 48, 0)
        __mem_store(e + 56, 0)
        __mem_store(g_gp_ecall + g_gp_edges * 8, 0)
        __mem_store(g_gp_efirst + g_gp_edges * 8, 0)
        __mem_store(g_gp_efull + g_gp_edges * 8, 0)
        mut g_gp_edges = g_gp_edges + 1
        if size != 0 {
            // the type may become known later only: gp_edge_types fills
            // it in
            if name == 0 { mut name = "" }
            mut c = emit_stmtlist(emit_str(name), emit_stmtlist(emit_str(ty_name(el)), gp_args(size, emit_int(0), emit_int(r))))
            mut c = emit_call("graph_edge", c)
            __mem_store(g_gp_ecall + r * 8, c)
            mut e = gp_stmt(emit_let(gp_edge_var(r), TY_I64, c))
        }
    }
}

// The edge e behind the list of ports at address a (GN_READS or GN_WRITES
// of a node).
fn gp_port_add(a: i64, e: i64) (r: i64)
{
    let p: i64 = 0
    mut p = __mem_load(a)
    if g_gp_ports >= 8192 {
        mut r = error_at(cur_line(), "too many connections in the graphs of a program (limit 8191)", 0)
    } else {
        __mem_store(g_gp_port + g_gp_ports * 16, e)
        __mem_store(g_gp_port + g_gp_ports * 16 + 8, 0)
        __mem_store(g_gp_pname + g_gp_ports * 8, g_gp_pnext)
        if p == 0 {
            __mem_store(a, g_gp_ports)
        } else {
            while __mem_load(g_gp_port + p * 16 + 8) != 0 { mut p = __mem_load(g_gp_port + p * 16 + 8) }
            __mem_store(g_gp_port + p * 16 + 8, g_gp_ports)
        }
        mut g_gp_ports = g_gp_ports + 1
    }
    mut g_gp_pnext = 0
    mut r = 0
}

// NAME = chan<T>(SIZE): the current token is NAME.
fn gp_parse_edge() (r: i64)
{
    let name: i64 = 0
    let line: i64 = 0
    let ty: i64 = 0
    let el: i64 = 0
    let size: i64 = 0
    let ok: i64 = 0
    let tn: i64 = 0
    let tt: i64 = 0
    let ts: i64 = 0
    let te: i64 = 0
    mut name = cur_val()
    mut line = cur_line()
    mut tn = g_tok_idx
    mut r = advance()
    mut r = advance()
    mut tt = g_tok_idx
    mut ty = parse_type_ext()
    if ty_kind(ty) == TYK_CHAN { mut ok = 1 }
    mut el = ty_of(ty)
    if ok == 0 {
        mut r = error_at(line, "an edge is declared as NAME = chan<TYPE>(SIZE)", name)
        mut el = TY_I64
    }
    if gp_type_ok(el) == 0 {
        mut r = error_at(line, "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(el))
    }
    mut te = g_tok_idx - 1
    let first: i64 = 0
    let full: i64 = 0
    let more: i64 = 0
    if is_op('(') == 1 && cur_line() == line {
        mut r = advance()
        mut ts = g_tok_idx
        if gp_first_word() == 0 && gp_full_word() == 0 { mut size = parse_expr() }
        if g_tok_idx > ts { mut ts = (ts << 20) + g_tok_idx - 1 } else { mut ts = 0 }
        // first: [V, ...], the values that are in the edge when the graph
        // starts, and full: HOW, what it does when it is full
        mut more = 1
        while more == 1 {
            if is_op(',') == 1 && (size != 0 || first != 0 || full != 0) {
                mut r = advance()
                if gp_first_word() == 0 && gp_full_word() == 0 {
                    mut r = unexpected("expected first: [VALUE, ...] or full: drop_oldest, drop_new or latest after the size of the edge")
                }
            }
            if gp_first_word() == 1 && first == 0 {
                mut first = gp_parse_first(line)
            } else if gp_full_word() == 1 && full == 0 {
                mut full = gp_parse_full(line)
            } else {
                mut more = 0
            }
        }
        mut r = expect_op(')', "expected ) after the size of the edge")
    }
    if full == FULL_LATEST {
        if size == 0 { mut size = emit_int(1) }
        if ast_kind(size) != ND_INT || ast_val(size) != 1 {
            mut r = error_at(line, "full: latest keeps one value, the newest: the size is 1 or left out", name)
        }
    }
    if full != 0 && el == TY_MSG {
        mut r = error_at(line, "an edge of messages cannot drop them (full: ...): their owner gives them back", name)
    }
    if size == 0 { mut size = emit_int(8) }
    if gp_edge_find(name) >= 0 { mut r = error_at(line, "this edge is declared twice", name) }
    mut ok = g_gp_edges
    mut r = gp_edge_add(name, el, size, line)
    if first != 0 && ast_kind(size) == ND_INT {
        if gp_count(first) > ast_val(size) {
            mut r = error_at(line, "an edge holds as many values as its size says, and this one has more first values", name)
        }
    }
    if first != 0 && g_gp_edges > ok {
        __mem_store(g_gp_efirst + ok * 8, first)
        mut r = gp_write_first(ok, el, first, line)
    }
    if full != 0 && g_gp_edges > ok {
        __mem_store(g_gp_efull + ok * 8, full)
        mut more = full
        if full == FULL_LATEST { mut more = FULL_DROP_OLDEST }
        mut more = emit_call("graph_edge_full", gp_args(emit_ident(gp_edge_var(ok)), emit_int(more), 0))
        __mem_store(g_ast_line + more * 8, line)
        mut r = gp_stmt(more)
    }
    if g_gp_edges > ok {
        // where it is: chan < TYPE > are the tokens tt to te
        mut ok = g_gp_eat + ok * 64
        __mem_store(ok, g_gp_nst)
        mut r = gp_span(ok + 8, tn, tn)
        if te >= tt + 3 { mut r = gp_span(ok + 24, tt + 2, te - 1) }
        if ts != 0 { mut r = gp_span(ok + 40, ts >> 20, ts & 1048575) }
        __mem_store(ok + 56, __mem_load(g_tok_end + te * 8))
    }
}

// --- first values on edges ---
//
// An edge may hold values when the graph starts: a loop of edges then
// begins with them instead of waiting for ever (doc 04, synchronous
// dataflow's initial tokens, Lustre's ->):
//   cache = chan<Cache>(1, first: [empty_cache()])
// and delay(V) is the same on a chain: a node that passes on what it
// reads, whose edge holds V first.  The function of the graph gives the
// values to lib/graph.al before its nodes start:
//   let graph.fE: chan<T> = graph_firsts(graph.eE, N)
//   __chan_send(graph.fE, V)  ...
// (a send on chan<T> takes a struct or a slice as the address of a copy),
// and the library puts them into the edge when its channel is made.

// 1 when the current token is full followed by :.
fn gp_full_word() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "full") == 1 && tok_is_op(g_tok_idx + 1, ':') == 1 { mut r = 1 }
    }
}

// full: drop_oldest, drop_new or latest: what a full edge does with a
// value sent to it (FULL_...).
fn gp_parse_full(line: i64) (r: i64)
{
    let w: i64 = 0
    mut w = advance()
    mut w = advance()
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "drop_new") == 1 { mut r = FULL_DROP_NEW }
        if my_str_eq(cur_val(), "drop_oldest") == 1 { mut r = FULL_DROP_OLDEST }
        if my_str_eq(cur_val(), "latest") == 1 { mut r = FULL_LATEST }
    }
    if r == 0 {
        mut w = unexpected("a full edge drops the new value (full: drop_new) or the oldest one (full: drop_oldest), or keeps the latest one (full: latest)")
        mut r = FULL_DROP_NEW
    }
    if cur_type() == TK_IDENT { mut w = advance() }
}

// 1 when the current token is first followed by :.
fn gp_first_word() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "first") == 1 && tok_is_op(g_tok_idx + 1, ':') == 1 { mut r = 1 }
    }
}

// first: [V, ...]: the list of the values.
fn gp_parse_first(line: i64) (r: i64)
{
    let last: i64 = 0
    let w: i64 = 0
    let more: i64 = 1
    mut r = advance()
    mut r = advance()
    mut r = 0
    if is_op('[') == 0 {
        mut w = unexpected("expected [ after first: the values are written first: [VALUE, ...]")
        mut more = 0
    } else {
        mut w = advance()
        if is_op(']') == 1 { mut more = 0 }
    }
    while more == 1 {
        mut w = emit_stmtlist(parse_expr(), 0)
        if r == 0 {
            mut r = w
        } else {
            put_b(last, w)
        }
        mut last = w
        if is_op(',') == 1 {
            mut w = advance()
        } else {
            mut more = 0
        }
    }
    if is_op(']') == 1 {
        mut w = advance()
    } else {
        mut w = unexpected("expected , or ] in the first values of the edge")
    }
    if r == 0 { mut w = error_at(line, "first: [...] has at least one value", 0) }
}

// The statements that give the edge e, whose values are of the type t,
// the first values of the list l.
fn gp_write_first(e: i64, t: i64, l: i64, line: i64) (r: i64)
{
    let v: string = 0
    let c: i64 = 0
    mut v = str_join("graph.f", int_text(e))
    mut c = emit_call("graph_firsts", gp_args(emit_ident(gp_edge_var(e)), emit_int(gp_count(l)), 0))
    __mem_store(g_ast_line + c * 8, line)
    mut r = gp_stmt(emit_let(v, gp_chan_type(t), c))
    while l > 0 {
        mut c = emit_call("__chan_send", gp_args(emit_ident(v), ast_a(l), 0))
        __mem_store(g_ast_line + c * 8, line)
        mut r = gp_stmt(c)
        mut l = ast_b(l)
    }
}

// 1 when values of the type t can go through an edge: every type that a
// channel carries, so all but the vectors.  What goes from one host to
// another is less (gp_flat).
fn gp_type_ok(t: i64) (r: i64)
{
    mut r = 1
    if code_is_vec(t) == 1 { mut r = 0 }
}

// 1 when a value of the type t means the same on every host as the bytes
// it is: a number, a bool, or a struct of those.  Otherwise 0, and
// g_gp_why_t is the type that is in the way and g_gp_why_f the field that
// has it (0: the value itself).
let g_gp_why_t: i64 = 0
let g_gp_why_f: i64 = 0
fn gp_flat_in(t: i64) (r: i64)
{
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut r = 0
    if t == TY_BOOL { mut r = 1 }
    if t >= TY_I8 && t <= TY_F64 { mut r = 1 }
    if code_is_struct(t) == 1 {
        mut r = 1
        mut st = ty_of(t)
        mut i = __mem_load(g_st_first + st * 8)
        mut n = i + __mem_load(g_st_n + st * 8)
        while i < n && r == 1 {
            if gp_flat_in(__mem_load(g_sf_ty + i * 8)) == 0 {
                mut r = 0
                // the way to the field: line.name
                if g_gp_why_f == 0 {
                    mut g_gp_why_f = __mem_load(g_sf_field + i * 8)
                } else {
                    mut g_gp_why_f = str_join(str_join(__mem_load(g_sf_field + i * 8), "."), g_gp_why_f) + 0
                }
            }
            mut i = i + 1
        }
    } else if r == 0 {
        mut g_gp_why_t = t
        mut g_gp_why_f = 0
    }
}

// 1 when a value of the type t can go from one host to another, into a
// file and through a connection: a number, a bool, a message, or a struct
// of numbers, bools and such structs.
fn gp_flat(t: i64) (r: i64)
{
    mut g_gp_why_t = 0
    mut g_gp_why_f = 0
    mut r = 1
    if t != TY_MSG { mut r = gp_flat_in(t) }
}

// "  it carries T, whose field F is a U" or "  it carries T", after
// gp_flat has said no to T.
fn gp_flat_why(t: i64) (r: i64)
{
    mut r = err_puts("  it carries ")
    mut r = err_puts(ty_name(t))
    if g_gp_why_f != 0 {
        mut r = err_puts(", whose field ")
        mut r = err_puts(g_gp_why_f)
        mut r = err_puts(" is of the type ")
        mut r = err_puts(ty_name(g_gp_why_t))
    }
    mut r = err_newline()
}

// 1 when one of the n nodes of the table at has the host, and as a group
// where group is 0 or the other way round.
fn gp_group_differs(at: i64, n: i64, host: i64, group: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = 0
    while i < n {
        mut p = at + i * 96
        if __mem_load(p + GN_HOST) != 0 && r == 0 {
            if my_str_eq(__mem_load(p + GN_HOST), host) == 1 {
                if (__mem_load(p + GN_FLAGS) & 1) != group { mut r = 1 }
            }
        }
        mut i = i + 1
    }
}

// The host is a group in all nodes of the graphs of a program or in none.
fn gp_check_group(nd: i64, host: i64, group: i64) (r: i64)
{
    let g: i64 = 0
    let rec: i64 = 0
    mut r = gp_group_differs(g_gp_node, g_gp_nodes, host, group)
    while g < g_gp_graphs {
        mut rec = g_gp_graph + g * 256
        if g != g_gp_cur && r == 0 {
            mut r = gp_group_differs(__mem_load(rec + 40), __mem_load(rec + 48), host, group)
        }
        mut g = g + 1
    }
    if r == 1 {
        mut r = error_at(__mem_load(nd + GN_LINE), "a host is a group (@HOST[]/) in all nodes or in none", host)
    }
    if group == 1 {
        if my_str_eq(host, "here") == 1 {
            mut r = error_at(__mem_load(nd + GN_LINE), "here is one host, not a group", 0)
        }
    }
}

// 1 when the current token is the word spawn in front of a node: spawn
// NAME, with the name on the same line.  spawn alone is a name.
fn gp_is_spawn() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "spawn") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_IDENT {
                if __mem_load(g_tok_line + (g_tok_idx + 1) * 8) == cur_line() { mut r = 1 }
            }
        }
    }
}

// [@HOST/][spawn ]NAME[[COPIES]][(ARGUMENTS)]: its number, or -1 after an
// error.  With spawn, GN_FLAGS of the node has 2 added, and [COPIES] is how
// many of what it starts may run at once (on each host of a group).
fn gp_parse_node() (r: i64)
{
    let host: i64 = 0
    let name: i64 = 0
    let line: i64 = 0
    let nd: i64 = 0
    let e: i64 = 0
    let ok: i64 = 0
    let group: i64 = 0
    let t0: i64 = 0
    let tn: i64 = 0
    let tc: i64 = 0
    let ta: i64 = 0
    let sp: i64 = 0
    let th: i64 = 0
    mut ok = 1
    mut group = 0
    mut t0 = g_tok_idx
    mut tc = -1
    mut ta = -1
    if is_op('@') == 1 {
        mut e = advance()
        mut ok = 0
        if cur_type() == TK_IDENT {
            mut host = cur_val()
            mut e = advance()
            if is_op('[') == 1 {
                mut e = advance()
                if is_op(']') == 1 {
                    mut e = advance()
                    mut group = 1
                }
            }
            if is_op('/') == 1 {
                mut e = advance()
                mut ok = 1
            }
        }
        if ok == 0 { mut e = error_at(cur_line(), "a node on a host is written @HOST/NODE, on a group of hosts @HOST[]/NODE", host) }
    }
    // spawn NAME: a new NAME for every value of the edge it reads
    mut th = g_tok_idx
    if ok == 1 && gp_is_spawn() == 1 {
        mut e = advance()
        mut sp = 1
    }
    if ok == 1 && cur_type() != TK_IDENT && is_kw(KW_ROUTE) == 0 {
        mut e = error_at(cur_line(), "expected a node or an edge of the graph (a name that is not a word of the language)", 0)
        mut ok = 0
    }
    if g_gp_nodes >= 1024 {
        mut e = error_at(cur_line(), "too many nodes in a graph (limit 1024)", 0)
        mut ok = 0
    }
    mut r = -1
    if ok == 1 {
        mut name = cur_val()
        // route(F), the part of the library
        if is_kw(KW_ROUTE) == 1 { mut name = "route" + 0 }
        mut line = cur_line()
        mut tn = g_tok_idx
        mut e = advance()
        if host != 0 {
            if gp_edge_find(name) >= 0 { mut e = error_at(line, "an edge belongs to no host, only a node does", name) }
        }
        mut nd = g_gp_node + g_gp_nodes * 96
        __mem_store(nd, name)
        __mem_store(nd + GN_HOST, host)
        __mem_store(nd + GN_LINE, line)
        __mem_store(nd + GN_FLAGS, group)
        if host != 0 { mut e = gp_check_group(nd, host, group) }
        if sp == 1 { __mem_store(nd + GN_FLAGS, group + 2) }
        mut e = 0
        while e < 64 {
            __mem_store(g_gp_nopt + g_gp_nodes * 64 + e, 0)
            mut e = e + 8
        }
        __mem_store(g_gp_nneed + g_gp_nodes * 8, 0)
        // on the same line: the next one may begin with a parenthesis
        if is_op('[') == 1 && cur_line() == line {
            mut tc = g_tok_idx
            mut e = advance()
            if gp_opt_word() == 0 { __mem_store(nd + GN_COPIES, parse_expr()) }
            mut g_gp_omemo = 0
            mut e = gp_parse_opts(g_gp_nopt + g_gp_nodes * 64, line, name)
            if g_gp_omemo == 1 {
                __mem_store(nd + GN_FLAGS, __mem_load(nd + GN_FLAGS) | NODE_MEMO)
                mut g_gp_store = 1
            }
            if is_op(']') == 1 {
                mut e = advance()
            } else {
                mut e = error_at(line, "expected ] after the number of copies and the options of the node", name)
            }
        }
        if tc >= 0 { mut tc = (tc << 20) + g_tok_idx - 1 }
        if is_op('(') == 1 && cur_line() == line {
            mut ta = g_tok_idx
            __mem_store(nd + GN_ARGS, gp_parse_args(name))
            __mem_store(nd + GN_NAMES, clo_free_names(ta, g_tok_idx, 0, 0))
            mut ta = (ta << 20) + g_tok_idx - 1
            // source("store:NAME") and sink("store:NAME") need the library
            // of the store
            if gp_store_place(nd) == 1 { mut g_gp_store = 1 }
        }
        // state: the library gives the last parameter, graph_state()
        if __mem_load(g_gp_nopt + g_gp_nodes * 64 + 48) == 1 {
            __mem_store(g_gp_nopt + g_gp_nodes * 64 + 56, __mem_load(nd + GN_ARGS))
            mut e = emit_call("graph_state", 0)
            __mem_store(g_ast_line + e * 8, line)
            __mem_store(nd + GN_ARGS, gp_args_plus(__mem_load(nd + GN_ARGS), e))
        }
        // where it is
        mut nd = g_gp_nat + g_gp_nodes * 88
        mut e = 8
        while e < 88 {
            __mem_store(nd + e, 0)
            mut e = e + 8
        }
        __mem_store(nd, g_gp_nst)
        mut r = gp_span(nd + 8, t0, g_tok_idx - 1)
        // @HOST/ ends before spawn
        if th > t0 { mut r = gp_span(nd + 24, t0, th - 1) }
        mut r = gp_span(nd + 40, tn, tn)
        if tc >= 0 { mut r = gp_span(nd + 56, tc >> 20, tc & 1048575) }
        if ta >= 0 { mut r = gp_span(nd + 72, ta >> 20, ta & 1048575) }
        mut r = g_gp_nodes
        mut g_gp_nodes = g_gp_nodes + 1
    }
}

// 1 when the node nd is source("store:NAME") or sink("store:NAME"), with
// the place written as a string.
fn gp_store_place(nd: i64) (r: i64)
{
    let a: i64 = 0
    mut r = 0
    if my_str_eq(__mem_load(nd), "source") == 1 || my_str_eq(__mem_load(nd), "sink") == 1 {
        mut a = __mem_load(nd + GN_ARGS)
        if a > 0 { mut a = ast_a(a) }
        if a > 0 {
            if ast_kind(a) == ND_STR {
                if uri_starts_with(ast_val(a), "store:") == 1 { mut r = 1 }
            }
        }
    }
}

// 1 when the current token begins an option of a node in its brackets:
// ordered, by F, state, memo, fail: HOW, needs(...).
fn gp_opt_word() (r: i64)
{
    let k: i64 = 0
    mut r = 0
    if nd_is_needs() == 1 { mut r = 1 }
    if cur_type() == TK_IDENT {
        mut k = __mem_load(g_tok_type + (g_tok_idx + 1) * 8)
        if my_str_eq(cur_val(), "ordered") == 1 || my_str_eq(cur_val(), "state") == 1 || my_str_eq(cur_val(), "memo") == 1 {
            if tok_is_op(g_tok_idx + 1, ',') == 1 || tok_is_op(g_tok_idx + 1, ']') == 1 { mut r = 1 }
        }
        if my_str_eq(cur_val(), "by") == 1 {
            if k == TK_IDENT || tok_is_op(g_tok_idx + 1, '|') == 1 || tok_is_op(g_tok_idx + 1, OP_OR_OR) == 1 { mut r = 1 }
        }
        if my_str_eq(cur_val(), "fail") == 1 && tok_is_op(g_tok_idx + 1, ':') == 1 { mut r = 1 }
    }
}

// The options of a node behind its number of copies, each behind a comma,
// into the 64 bytes at o (g_gp_nopt): ordered, by F, state, fail: stop,
// fail: skip, fail: restart(K, MS), fail: EDGE.  memo sets g_gp_omemo: it
// is a bit of GN_FLAGS of the node; needs(...) goes into g_gp_nneed of the
// node that is read (g_gp_nodes).
fn gp_parse_opts(o: i64, line: i64, name: i64) (r: i64)
{
    let more: i64 = 1
    let w: i64 = 0
    let first: i64 = 1
    mut r = 0
    while more == 1 {
        mut more = 0
        if is_op(',') == 1 {
            mut w = advance()
            mut more = 1
        } else if first == 1 && gp_opt_word() == 1 {
            mut more = 1
        }
        mut first = 0
        if more == 1 {
            if gp_opt_word() == 0 {
                mut w = unexpected("an option of a node is ordered, by F, state, memo, needs(...) or fail: stop, skip, restart(K, MS) or an edge")
                mut more = 0
            } else if nd_is_needs() == 1 {
                if __mem_load(g_gp_nneed + g_gp_nodes * 8) != 0 { mut w = error_at(line, "a node says needs once", name) }
                __mem_store(g_gp_nneed + g_gp_nodes * 8, parse_needs())
            } else if my_str_eq(cur_val(), "memo") == 1 {
                mut w = advance()
                if g_gp_omemo != 0 { mut w = error_at(line, "a node says memo once", name) }
                mut g_gp_omemo = 1
            } else if my_str_eq(cur_val(), "state") == 1 {
                mut w = advance()
                if __mem_load(o + 48) != 0 { mut w = error_at(line, "a node says state once", name) }
                __mem_store(o + 48, 1)
            } else if my_str_eq(cur_val(), "ordered") == 1 {
                mut w = advance()
                if __mem_load(o) != 0 { mut w = error_at(line, "a node takes its values in order or by a key, not both", name) }
                __mem_store(o, ORDER_KEEP)
            } else if my_str_eq(cur_val(), "by") == 1 {
                mut w = advance()
                if __mem_load(o) != 0 { mut w = error_at(line, "a node takes its values in order or by a key, not both", name) }
                __mem_store(o, ORDER_BY)
                __mem_store(o + 8, emit_stmtlist(parse_expr(), 0))
            } else {
                mut w = advance()
                mut w = advance()
                if __mem_load(o + 16) != 0 { mut w = error_at(line, "a node has one fail: option", name) }
                if cur_type() == TK_IDENT && my_str_eq(cur_val(), "stop") == 1 {
                    __mem_store(o + 16, FAIL_STOP)
                    mut w = advance()
                } else if cur_type() == TK_IDENT && my_str_eq(cur_val(), "skip") == 1 {
                    __mem_store(o + 16, FAIL_SKIP)
                    mut w = advance()
                } else if cur_type() == TK_IDENT && my_str_eq(cur_val(), "restart") == 1 && tok_is_op(g_tok_idx + 1, '(') == 1 {
                    __mem_store(o + 16, FAIL_RESTART)
                    mut w = advance()
                    mut w = advance()
                    __mem_store(o + 24, parse_expr())
                    mut w = expect_op(',', "restart(K, MS) starts a copy again K times in MS ms at most")
                    __mem_store(o + 32, parse_expr())
                    mut w = expect_op(')', "restart(K, MS) starts a copy again K times in MS ms at most")
                } else if cur_type() == TK_IDENT && gp_edge_find(cur_val()) >= 0 {
                    __mem_store(o + 16, FAIL_EDGE)
                    __mem_store(o + 40, gp_edge_find(cur_val()))
                    mut w = advance()
                } else {
                    mut w = unexpected("fail: is stop, skip, restart(K, MS) or the name of an edge of strings, which gets the text of a failure")
                    if cur_type() == TK_IDENT { mut w = advance() }
                }
            }
        }
    }
}

// A new list of the expressions of the list l (0: none, or one
// expression alone) and x behind them; l stays as it is.
fn gp_args_plus(l: i64, x: i64) (r: i64)
{
    if l == 0 {
        mut r = emit_stmtlist(x, 0)
    } else if ast_kind(l) == ND_LIST {
        mut r = emit_stmtlist(ast_a(l), gp_args_plus(ast_b(l), x))
    } else {
        mut r = emit_stmtlist(l, emit_stmtlist(x, 0))
    }
}

// The arguments in the parentheses, as a list of expressions.
fn gp_parse_args(name: i64) (r: i64)
{
    let e: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let more: i64 = 0
    mut e = advance()
    mut r = 0
    if is_op(')') == 0 { mut more = 1 }
    while more == 1 {
        mut w = emit_stmtlist(parse_expr(), 0)
        if r == 0 {
            mut r = w
        } else {
            put_b(last, w)
        }
        mut last = w
        if is_op(',') == 1 {
            mut e = advance()
        } else {
            mut more = 0
        }
    }
    if is_op(')') == 1 {
        mut e = advance()
    } else {
        mut e = error_at(cur_line(), "expected , or ) in the arguments of", name)
    }
}

// Edges and nodes with |> between them.
fn gp_parse_chain() (r: i64)
{
    let prev: i64 = 0       // the node before this item, or -1
    let nd: i64 = 0
    let more: i64 = 0
    let first: i64 = 0
    let e: i64 = 0
    let p: i64 = 0
    let line: i64 = 0
    let many: i64 = 0
    mut prev = -1
    mut more = 1
    mut first = 1
    // the edges of this item and of the item before it (their lists are
    // kept at the end of the table of ports)
    let here: i64 = 0
    let before: i64 = 0
    mut here = malloc(16)
    mut before = malloc(16)
    while more == 1 {
        mut line = cur_line()
        mut nd = -1
        __mem_store(here, 0)
        mut many = is_op('(')
        if many == 1 { mut r = advance() }
        mut e = -1
        if cur_type() == TK_IDENT && gp_is_spawn() == 0 { mut e = gp_edge_find(cur_val()) }
        if many == 1 || e >= 0 {
            mut p = 1
            while p == 1 {
                // (NAME: EDGE, ...): the port of the node that the edge is
                if many == 1 && cur_type() == TK_IDENT && tok_is_op(g_tok_idx + 1, ':') == 1 {
                    mut g_gp_pnext = cur_val()
                    mut r = advance()
                    mut r = advance()
                    mut e = -1
                    if cur_type() == TK_IDENT { mut e = gp_edge_find(cur_val()) }
                }
                if e < 0 {
                    mut g_gp_pnext = 0
                    if cur_type() == TK_IDENT {
                        mut r = error_at(line, "there is no edge with this name (NAME = chan<TYPE>(SIZE) declares one)", cur_val())
                    } else {
                        mut r = error_at(line, "expected the name of an edge", 0)
                    }
                    mut more = 0
                } else {
                    mut r = gp_port_add(here, e)
                    if g_gp_nuse < 8192 {
                        __mem_store(g_gp_use + g_gp_nuse * 24, e)
                        mut r = gp_span(g_gp_use + g_gp_nuse * 24 + 8, g_tok_idx, g_tok_idx)
                        mut g_gp_nuse = g_gp_nuse + 1
                    }
                }
                mut r = advance()
                mut p = 0
                if many == 1 && is_op(',') == 1 && more == 1 {
                    mut r = advance()
                    mut p = 1
                    mut e = -1
                    if cur_type() == TK_IDENT { mut e = gp_edge_find(cur_val()) }
                }
            }
            if many == 1 && more == 1 {
                if is_op(')') == 1 {
                    mut r = advance()
                } else {
                    mut r = error_at(line, "expected , or ) between the edges", 0)
                    mut more = 0
                }
            }
        } else {
            mut nd = gp_parse_node()
            if nd < 0 { mut more = 0 }
        }
        if more == 1 && first == 0 {
            if nd >= 0 && prev >= 0 {
                // an edge without a name, with the line of its reader
                mut e = gp_edge_add(0, 0, emit_int(8), line)
                mut r = gp_port_add(g_gp_node + prev * 96 + GN_WRITES, e)
                mut r = gp_port_add(g_gp_node + nd * 96 + GN_READS, e)
            }
            if nd >= 0 && prev < 0 { __mem_store(g_gp_node + nd * 96 + GN_READS, __mem_load(before)) }
            if nd < 0 && prev >= 0 { __mem_store(g_gp_node + prev * 96 + GN_WRITES, __mem_load(here)) }
            if nd < 0 && prev < 0 {
                mut r = error_at(line, "two edges follow each other: a node must stand between them", 0)
            }
        }
        mut prev = nd
        __mem_store(before, __mem_load(here))
        if more == 1 {
            if is_op(OP_PIPE) == 1 {
                mut r = advance()
            } else {
                mut more = 0
                if first == 1 && prev < 0 {
                    mut r = error_at(line, "an edge alone does nothing: connect it to a node with |>", 0)
                }
            }
        } else {
            // after an error: on to the next line
            while cur_type() != TK_EOF && is_op('}') == 0 && cur_line() == line { mut r = advance() }
        }
        mut first = 0
    }
    mut r = 0
}

// Count for every edge of the open graph the nodes that write it and
// those that read it.
fn gp_directions() (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        mut p = __mem_load(nd + GN_READS)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            __mem_store(e + GE_READERS, __mem_load(e + GE_READERS) + 1)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut p = __mem_load(nd + GN_WRITES)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            __mem_store(e + GE_WRITERS, __mem_load(e + GE_WRITERS) + 1)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        // fail: EDGE writes the edge too
        if __mem_load(g_gp_nopt + i * 64 + 16) == FAIL_EDGE {
            mut e = g_gp_edge + __mem_load(g_gp_nopt + i * 64 + 40) * 48
            __mem_store(e + GE_WRITERS, __mem_load(e + GE_WRITERS) + 1)
        }
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the type t is an edge of a parameter: chan<T>, or stream<T> of
// a graph or a coroutine with ports.
fn gp_is_edge(t: i64) (r: i64)
{
    mut r = 0
    if ty_kind(t) == TYK_CHAN || ty_kind(t) == TYK_STREAM { mut r = 1 }
}

// The list l with the cell of the list item c behind it (c: a cell of
// a list of parameters); last is its last cell, at address a.
fn gp_cell_add(l: i64, a: i64, c: i64) (r: i64)
{
    let w: i64 = 0
    mut w = emit_stmtlist(ast_a(c), 0)
    mut r = l
    if l == 0 {
        mut r = w
    } else {
        put_b(__mem_load(a), w)
    }
    __mem_store(a, w)
}

// The parameters of the open graph: those that are edges come first, and
// are its first edges.  A graph with ports declares the edges it reads
// as parameters stream<T> and those it writes as results stream<T>: its
// list of parameters becomes the streams, the results, then the values,
// which is the order of the parameters of its function NAME.graph.
fn gp_parse_params(params: i64, rets: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let rest: i64 = 0
    let chans: i64 = 0
    let streams: i64 = 0
    let list: i64 = 0
    let at: i64 = 0
    let way: i64 = 0
    mut at = malloc(8)
    mut g_gp_params = params
    mut p = params
    while p > 0 {
        mut par = ast_a(p)
        mut ty = ast_a(par)
        if ty_kind(ty) == TYK_CHAN { mut chans = chans + 1 }
        if ty_kind(ty) == TYK_STREAM { mut streams = streams + 1 }
        mut p = ast_b(p)
    }
    if rets != 0 || streams > 0 {
        if chans > 0 {
            mut r = error_at(line, "a graph gets its edges as parameters stream<T> and results stream<T>, or all as parameters chan<T>, not both", g_gp_name)
        }
        // the streams, the results, then the values
        mut g_gp_din = 0
        mut g_gp_dout = 0
        while way < 3 {
            mut p = params
            if way == 1 { mut p = rets }
            while p > 0 {
                mut par = ast_a(p)
                mut ty = ast_a(par)
                if way == 1 {
                    if ty_kind(ty) != TYK_STREAM {
                        mut r = error_at(line, "a result of a graph is an edge that it writes: NAME: stream<TYPE>", ast_val(par))
                    }
                    mut list = gp_cell_add(list, at, p)
                    mut g_gp_dout = g_gp_dout + 1
                } else if way == 0 && ty_kind(ty) == TYK_STREAM {
                    mut list = gp_cell_add(list, at, p)
                    mut g_gp_din = g_gp_din + 1
                } else if way == 2 && ty_kind(ty) != TYK_STREAM {
                    mut list = gp_cell_add(list, at, p)
                }
                mut p = ast_b(p)
            }
            mut way = way + 1
        }
        mut g_gp_params = list
    }
    mut p = g_gp_params
    while p > 0 {
        mut par = ast_a(p)
        mut ty = ast_a(par)
        if ty == 0 {
            mut r = error_at(line, "a parameter of a graph needs a type: stream<TYPE> or chan<TYPE> for an edge", ast_val(par))
            mut ty = TY_I64
        }
        if gp_is_edge(ty) == 1 {
            if rest == 1 {
                mut r = error_at(line, "the edges come first among the parameters of a graph: those it reads, those it writes, then its arguments", ast_val(par))
            }
            if gp_type_ok(ty_of(ty)) == 0 {
                mut r = error_at(line, "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(ty_of(ty)))
            }
            mut r = gp_edge_add(ast_val(par), ty_of(ty), 0, line)
        } else {
            mut rest = 1
        }
        mut p = ast_b(p)
    }
    mut r = 0
}

// The places of the names of the parameters of the open graph, for
// --emit-graph, in the order of g_gp_params: after the word graph (the
// token kw) and the name comes ( NAME: TYPE, NAME: TYPE ), and for a
// graph with results a second ( ... ); a name is what follows ( or a
// comma that is in no other parentheses.  The K-th name of a list is that
// of its K-th parameter.
fn gp_param_places(kw: i64, params: i64, rets: i64) (r: i64)
{
    let t: i64 = 0
    let depth: i64 = 0
    let first: i64 = 1
    let ty: i64 = 0
    let v: i64 = 0
    let lists: i64 = 0
    let cell: i64 = 0
    let seen: i64 = 0
    let nseen: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    mut seen = malloc(64 * 24)
    mut t = kw + 1
    if __mem_load(g_tok_type + t * 8) == TK_IDENT { mut t = t + 1 }
    mut cell = params
    while lists < 2 {
        mut depth = 0
        if __mem_load(g_tok_type + t * 8) == TK_OP {
            if __mem_load(g_tok_val + t * 8) == '(' { mut depth = 1 }
        }
        if depth == 0 { mut lists = 2 }
        mut t = t + 1
        mut first = 1
        while depth > 0 {
            mut ty = __mem_load(g_tok_type + t * 8)
            mut v = __mem_load(g_tok_val + t * 8)
            if ty == TK_EOF { mut depth = 0 }
            if ty == TK_OP {
                if v == '(' || v == '[' { mut depth = depth + 1 }
                if v == ')' || v == ']' { mut depth = depth - 1 }
                if v == ',' && depth == 1 { mut first = 1 }
            }
            if ty == TK_IDENT && depth == 1 {
                if first == 1 && cell > 0 && nseen < 64 {
                    __mem_store(seen + nseen * 24, ast_a(cell))
                    mut r = gp_span(seen + nseen * 24 + 8, t, t)
                    mut nseen = nseen + 1
                    mut cell = ast_b(cell)
                }
                mut first = 0
            }
            mut t = t + 1
        }
        mut lists = lists + 1
        mut cell = rets
    }
    // in the order of the parameters of the graph
    mut p = g_gp_params
    while p > 0 && g_gp_npat < 64 {
        mut k = 0
        __mem_store(g_gp_pat + g_gp_npat * 16, 0)
        __mem_store(g_gp_pat + g_gp_npat * 16 + 8, 0)
        while k < nseen {
            if __mem_load(seen + k * 24) == ast_a(p) {
                __mem_store(g_gp_pat + g_gp_npat * 16, __mem_load(seen + k * 24 + 8))
                __mem_store(g_gp_pat + g_gp_npat * 16 + 8, __mem_load(seen + k * 24 + 16))
            }
            mut k = k + 1
        }
        mut g_gp_npat = g_gp_npat + 1
        mut p = ast_b(p)
    }
    mut r = 0
}

// The statements between the braces of the graph named name, whose word
// graph is the token kw.
fn gp_parse(name: string, line: i64, params: i64, rets: i64, kw: i64) (r: i64)
{
    let at: i64 = 0
    if gp_find(name) >= 0 {
        mut r = error_at(line, "there is a graph of this name already", name)
    }
    mut r = gp_new(name, line)
    mut g_gp_kw = kw
    mut r = gp_parse_params(params, rets, line)
    mut r = gp_param_places(kw, params, rets)
    mut g_gp_open = __mem_load(g_tok_end + (g_tok_idx - 1) * 8)
    let kind: i64 = 0
    while is_op('}') == 0 && cur_type() != TK_EOF {
        mut at = g_tok_idx
        if is_kw(KW_LET) == 1 {
            mut kind = 1
            mut r = gp_stmt(parse_let())
        } else if cur_type() == TK_IDENT && __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_OP && __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == '=' {
            mut kind = 2
            mut r = gp_parse_edge()
        } else {
            mut kind = 3
            mut r = gp_parse_chain()
        }
        if g_tok_idx == at {
            mut r = advance()
        } else if g_gp_nst < 1024 {
            __mem_store(g_gp_st + g_gp_nst * 24, kind)
            mut r = gp_span(g_gp_st + g_gp_nst * 24 + 8, at, g_tok_idx - 1)
            mut g_gp_nst = g_gp_nst + 1
        }
    }
    mut g_gp_close = __mem_load(g_tok_pos + g_tok_idx * 8)
    if is_op('}') == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "the graph has no closing brace", name)
    }
    mut r = gp_directions()
}

// The function named name, or 0.
fn gp_function(name: string) (r: i64)
{
    let l: i64 = 0
    let nd: i64 = 0
    mut l = g_func_list
    mut r = 0
    while l > 0 {
        mut nd = ast_a(l)
        if my_str_eq(ast_val(nd), name) == 1 { mut r = nd }
        mut l = ast_b(l)
    }
}

// The length of a list of parameters or of arguments, or of ports.
fn gp_count(l: i64) (r: i64)
{
    mut r = 0
    while l > 0 {
        mut r = r + 1
        mut l = ast_b(l)
    }
}
fn gp_port_count(p: i64) (r: i64)
{
    mut r = 0
    while p > 0 {
        mut r = r + 1
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
}

// Node nd uses the edge e with the type t (0: it does not say).
fn gp_edge_use(nd: i64, e: i64, t: i64) (r: i64)
{
    let p: i64 = 0
    let have: i64 = 0
    mut r = 0
    mut p = g_gp_edge + e * 48
    mut have = __mem_load(p + GE_TYPE)
    if t != 0 {
        if have == 0 {
            __mem_store(p + GE_TYPE, t)
            if gp_type_ok(t) == 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(t))
            }
        } else if have != t {
            mut r = error_at(__mem_load(nd + GN_LINE), "this node has another type for the values of an edge than the edge or its other end", __mem_load(nd))
            mut r = err_puts("  the values are ")
            mut r = err_puts(ty_name(have))
            mut r = err_puts(", the node has ")
            mut r = err_puts(ty_name(t))
            mut r = err_newline()
        }
    }
}

// "NODE gets N of the edges it reads, N ... and has N parameters".
fn gp_count_error(nd: i64, nin: i64, nout: i64, args: i64, params: i64) (r: i64)
{
    mut r = error_at(__mem_load(nd + GN_LINE), "the parameters of this node do not fit: first the channels it reads, then those it writes, then its arguments", __mem_load(nd))
    mut r = err_puts("  it reads ")
    mut r = err_num(nin)
    mut r = err_puts(", writes ")
    mut r = err_num(nout)
    mut r = err_puts(" and has ")
    mut r = err_num(args)
    mut r = err_puts(" more, and the parameters are ")
    mut r = err_num(params)
    mut r = err_newline()
}
