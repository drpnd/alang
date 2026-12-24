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
let g_gp_edges: i64 = 0     //   nodes), +8 the type of the values (0: not
                            //   known yet), +16 the line, +24 the nodes
                            //   that write it, +32 those that read it,
                            //   +40 its size, an expression; 0 for a
                            //   parameter of the graph
let g_gp_node: i64 = 0      // nodes of 96 bytes: the name, +8 the host
let g_gp_nodes: i64 = 0     //   (0: none), +16 the line, +24 how many
                            //   copies (0: one), +32 the arguments, +40
                            //   and +48 the ports read and written, +56
                            //   1 when the host is a group, + 2 for
                            //   spawn NAME, +64 the names in the arguments
                            //   (clo_free_names), +72 the graph that
                            //   the node is, plus 1 (0: none), +80 the
                            //   part of the library that it is
                            //   (gp_part_kind), 11 for a route of the
                            //   program, 0 for a coroutine, a function
                            //   or a graph, +88 the number of that
                            //   route; for a coroutine that yields its
                            //   form, and for spawn the graph that it
                            //   starts, plus 1 (0: a coroutine)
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
let g_gp_nopt: i64 = 0      // for each node its options (NAME[N, OPTION]),
                            //   64 bytes: +0 ORDER_..., +8 F of by F, +16
                            //   FAIL_..., +24 K and +32 MS of restart(K,
                            //   MS), +40 the edge of fail: EDGE, +48 1 for
                            //   state, +56 then the arguments as written
                            //   (+32 of the node has graph_state() behind
                            //   them)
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

// A program may have several graphs.  The variables above and the places
// below are those of one of them, the open one; the others wait in records
// of 256 bytes (gp_keep writes one, gp_open reads it):
//   +0 name, +8 line, +16 where, +24 edge, +32 edges, +40 node, +48 nodes,
//   +56 st, +64 nst, +72 nat, +80 eat, +88 use, +96 nuse, +104 kw,
//   +112 open, +120 close, +128 code, +136 last, +144 params, +152 ecall,
//   +160 pat, +168 npat, +176 din, +184 dout, +192 efirst,
//   +200 how many nodes of graphs it is,
//   +208 for gp_walk: 1 while its nodes are looked at, 2 afterwards,
//   +216 efull, +224 nopt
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
    mut g_gp_pat = malloc(1024)
    mut g_gp_npat = 0
    mut g_gp_kw = 0
    mut g_gp_open = 0
    mut g_gp_close = 0
    mut g_gp_code = 0
    mut g_gp_last = 0
    mut g_gp_params = 0
    mut g_gp_din = 0 - 1
    mut g_gp_dout = 0 - 1
    mut r = gp_keep()
    mut r = g_gp_cur
}

// The graph with this name, or -1.
fn gp_find(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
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
    if __mem_load(g_gp_edge + e * 48 + 40) == 0 { mut r = __mem_load(g_gp_edge + e * 48) }
}
fn gp_node_var(i: i64) (r: string)
{
    mut r = str_join("graph.n", int_text(i))
}

// The statement mut NAME = VALUE.
fn gp_set(name: string, value: i64) (r: i64)
{
    mut r = emit_let(name, 0, value)
    __mem_store(g_ast_c + r * 8, 1)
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
        __mem_store(g_ast_b + g_gp_last * 8, w)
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
    mut r = 0 - 1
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
        __mem_store(e + 8, el)
        __mem_store(e + 16, line)
        __mem_store(e + 40, size)
        mut e = g_gp_eat + g_gp_edges * 64
        __mem_store(e, 0 - 1)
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

// The edge e behind the list of ports at address a (+40 or +48 of a node).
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
        if __mem_load(g_ast_kind + size * 8) != ND_INT || __mem_load(g_ast_val + size * 8) != 1 {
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
    if first != 0 && __mem_load(g_ast_kind + size * 8) == ND_INT {
        if gp_count(first) > __mem_load(g_ast_val + size * 8) {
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
            __mem_store(g_ast_b + last * 8, w)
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
        mut c = emit_call("__chan_send", gp_args(emit_ident(v), __mem_load(g_ast_a + l * 8), 0))
        __mem_store(g_ast_line + c * 8, line)
        mut r = gp_stmt(c)
        mut l = __mem_load(g_ast_b + l * 8)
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
        if __mem_load(p + 8) != 0 && r == 0 {
            if my_str_eq(__mem_load(p + 8), host) == 1 {
                if (__mem_load(p + 56) & 1) != group { mut r = 1 }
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
        mut r = error_at(__mem_load(nd + 16), "a host is a group (@HOST[]/) in all nodes or in none", host)
    }
    if group == 1 {
        if my_str_eq(host, "here") == 1 {
            mut r = error_at(__mem_load(nd + 16), "here is one host, not a group", 0)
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
// error.  With spawn, +56 of the node has 2 added, and [COPIES] is how many
// of what it starts may run at once (on each host of a group).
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
    mut tc = 0 - 1
    mut ta = 0 - 1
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
    mut r = 0 - 1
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
        __mem_store(nd + 8, host)
        __mem_store(nd + 16, line)
        __mem_store(nd + 56, group)
        if host != 0 { mut e = gp_check_group(nd, host, group) }
        if sp == 1 { __mem_store(nd + 56, group + 2) }
        mut e = 0
        while e < 64 {
            __mem_store(g_gp_nopt + g_gp_nodes * 64 + e, 0)
            mut e = e + 8
        }
        // on the same line: the next one may begin with a parenthesis
        if is_op('[') == 1 && cur_line() == line {
            mut tc = g_tok_idx
            mut e = advance()
            if gp_opt_word() == 0 { __mem_store(nd + 24, parse_expr()) }
            mut e = gp_parse_opts(g_gp_nopt + g_gp_nodes * 64, line, name)
            if is_op(']') == 1 {
                mut e = advance()
            } else {
                mut e = error_at(line, "expected ] after the number of copies and the options of the node", name)
            }
        }
        if tc >= 0 { mut tc = (tc << 20) + g_tok_idx - 1 }
        if is_op('(') == 1 && cur_line() == line {
            mut ta = g_tok_idx
            __mem_store(nd + 32, gp_parse_args(name))
            __mem_store(nd + 64, clo_free_names(ta, g_tok_idx, 0, 0))
            mut ta = (ta << 20) + g_tok_idx - 1
        }
        // state: the library gives the last parameter, graph_state()
        if __mem_load(g_gp_nopt + g_gp_nodes * 64 + 48) == 1 {
            __mem_store(g_gp_nopt + g_gp_nodes * 64 + 56, __mem_load(nd + 32))
            mut e = emit_call("graph_state", 0)
            __mem_store(g_ast_line + e * 8, line)
            __mem_store(nd + 32, gp_args_plus(__mem_load(nd + 32), e))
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

// 1 when the current token begins an option of a node in its brackets:
// ordered, by F, fail: HOW.
fn gp_opt_word() (r: i64)
{
    let k: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT {
        mut k = __mem_load(g_tok_type + (g_tok_idx + 1) * 8)
        if my_str_eq(cur_val(), "ordered") == 1 || my_str_eq(cur_val(), "state") == 1 {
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
// fail: skip, fail: restart(K, MS), fail: EDGE.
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
                mut w = unexpected("an option of a node is ordered, by F, state or fail: stop, skip, restart(K, MS) or an edge")
                mut more = 0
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
    } else if __mem_load(g_ast_kind + l * 8) == ND_LIST {
        mut r = emit_stmtlist(__mem_load(g_ast_a + l * 8), gp_args_plus(__mem_load(g_ast_b + l * 8), x))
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
            __mem_store(g_ast_b + last * 8, w)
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
    mut prev = 0 - 1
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
        mut nd = 0 - 1
        __mem_store(here, 0)
        mut many = is_op('(')
        if many == 1 { mut r = advance() }
        mut e = 0 - 1
        if cur_type() == TK_IDENT && gp_is_spawn() == 0 { mut e = gp_edge_find(cur_val()) }
        if many == 1 || e >= 0 {
            mut p = 1
            while p == 1 {
                // (NAME: EDGE, ...): the port of the node that the edge is
                if many == 1 && cur_type() == TK_IDENT && tok_is_op(g_tok_idx + 1, ':') == 1 {
                    mut g_gp_pnext = cur_val()
                    mut r = advance()
                    mut r = advance()
                    mut e = 0 - 1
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
                    mut e = 0 - 1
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
                mut r = gp_port_add(g_gp_node + prev * 96 + 48, e)
                mut r = gp_port_add(g_gp_node + nd * 96 + 40, e)
            }
            if nd >= 0 && prev < 0 { __mem_store(g_gp_node + nd * 96 + 40, __mem_load(before)) }
            if nd < 0 && prev >= 0 { __mem_store(g_gp_node + prev * 96 + 48, __mem_load(here)) }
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
        mut p = __mem_load(nd + 40)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            __mem_store(e + 32, __mem_load(e + 32) + 1)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut p = __mem_load(nd + 48)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            __mem_store(e + 24, __mem_load(e + 24) + 1)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        // fail: EDGE writes the edge too
        if __mem_load(g_gp_nopt + i * 64 + 16) == FAIL_EDGE {
            mut e = g_gp_edge + __mem_load(g_gp_nopt + i * 64 + 40) * 48
            __mem_store(e + 24, __mem_load(e + 24) + 1)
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
    mut w = emit_stmtlist(__mem_load(g_ast_a + c * 8), 0)
    mut r = l
    if l == 0 {
        mut r = w
    } else {
        __mem_store(g_ast_b + __mem_load(a) * 8, w)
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
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty_kind(ty) == TYK_CHAN { mut chans = chans + 1 }
        if ty_kind(ty) == TYK_STREAM { mut streams = streams + 1 }
        mut p = __mem_load(g_ast_b + p * 8)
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
                mut par = __mem_load(g_ast_a + p * 8)
                mut ty = __mem_load(g_ast_a + par * 8)
                if way == 1 {
                    if ty_kind(ty) != TYK_STREAM {
                        mut r = error_at(line, "a result of a graph is an edge that it writes: NAME: stream<TYPE>", __mem_load(g_ast_val + par * 8))
                    }
                    mut list = gp_cell_add(list, at, p)
                    mut g_gp_dout = g_gp_dout + 1
                } else if way == 0 && ty_kind(ty) == TYK_STREAM {
                    mut list = gp_cell_add(list, at, p)
                    mut g_gp_din = g_gp_din + 1
                } else if way == 2 && ty_kind(ty) != TYK_STREAM {
                    mut list = gp_cell_add(list, at, p)
                }
                mut p = __mem_load(g_ast_b + p * 8)
            }
            mut way = way + 1
        }
        mut g_gp_params = list
    }
    mut p = g_gp_params
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty == 0 {
            mut r = error_at(line, "a parameter of a graph needs a type: stream<TYPE> or chan<TYPE> for an edge", __mem_load(g_ast_val + par * 8))
            mut ty = TY_I64
        }
        if gp_is_edge(ty) == 1 {
            if rest == 1 {
                mut r = error_at(line, "the edges come first among the parameters of a graph: those it reads, those it writes, then its arguments", __mem_load(g_ast_val + par * 8))
            }
            if gp_type_ok(ty_of(ty)) == 0 {
                mut r = error_at(line, "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(ty_of(ty)))
            }
            mut r = gp_edge_add(__mem_load(g_ast_val + par * 8), ty_of(ty), 0, line)
        } else {
            mut rest = 1
        }
        mut p = __mem_load(g_ast_b + p * 8)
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
                    __mem_store(seen + nseen * 24, __mem_load(g_ast_a + cell * 8))
                    mut r = gp_span(seen + nseen * 24 + 8, t, t)
                    mut nseen = nseen + 1
                    mut cell = __mem_load(g_ast_b + cell * 8)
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
            if __mem_load(seen + k * 24) == __mem_load(g_ast_a + p * 8) {
                __mem_store(g_gp_pat + g_gp_npat * 16, __mem_load(seen + k * 24 + 8))
                __mem_store(g_gp_pat + g_gp_npat * 16 + 8, __mem_load(seen + k * 24 + 16))
            }
            mut k = k + 1
        }
        mut g_gp_npat = g_gp_npat + 1
        mut p = __mem_load(g_ast_b + p * 8)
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
        mut nd = __mem_load(g_ast_a + l * 8)
        if my_str_eq(__mem_load(g_ast_val + nd * 8), name) == 1 { mut r = nd }
        mut l = __mem_load(g_ast_b + l * 8)
    }
}

// The length of a list of parameters or of arguments, or of ports.
fn gp_count(l: i64) (r: i64)
{
    mut r = 0
    while l > 0 {
        mut r = r + 1
        mut l = __mem_load(g_ast_b + l * 8)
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
    mut have = __mem_load(p + 8)
    if t != 0 {
        if have == 0 {
            __mem_store(p + 8, t)
            if gp_type_ok(t) == 0 {
                mut r = error_at(__mem_load(nd + 16), "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(t))
            }
        } else if have != t {
            mut r = error_at(__mem_load(nd + 16), "this node has another type for the values of an edge than the edge or its other end", __mem_load(nd))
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
    mut r = error_at(__mem_load(nd + 16), "the parameters of this node do not fit: first the channels it reads, then those it writes, then its arguments", __mem_load(nd))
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

// --- coroutines that yield as nodes ---
//
// A coroutine whose results are streams, stream<T> each, is a node whose
// results are the edges it writes, in their order: what it yields goes on
// the edge of its result (yield PORT <- v); a plain yield goes on that
// of the port it used last (the first one before).  Form 1: its parameters are the channels it reads, then
// its arguments.  Form 2: no channel among its parameters, and it reads
// one edge: for each value of that edge it yields one value, which takes
// the place of the value that came.  lib/graph.al resumes it
// (graph_part(11, ...), graph_yields) and closes the edges when it ends.

// The form of the node nd, the coroutine f with n parameters, that reads
// nin edges and writes nout: 0 when its results are not the edges it
// writes.
fn gp_yield_form(nd: i64, f: i64, n: i64, nin: i64, nout: i64) (r: i64)
{
    let rets: i64 = 0
    let l: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let nargs: i64 = 0
    let ok: i64 = 0
    mut r = 0
    mut nargs = gp_count(__mem_load(nd + 32))
    mut rets = __mem_load(g_ast_b + f * 8)
    mut ok = 0
    if nout > 0 && gp_count(rets) == nout && n != nin + nout + nargs { mut ok = 1 }
    mut l = rets
    while l > 0 && ok == 1 {
        mut par = __mem_load(g_ast_a + l * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty_kind(ty) != TYK_STREAM { mut ok = 0 }
        mut l = __mem_load(g_ast_b + l * 8)
    }
    if ok == 1 {
        if n == nin + nargs { mut r = 1 }
        if n == nargs && nin == 1 { mut r = 2 }
    }
}

// A coroutine with ports (form 3) reads the edges that are its parameters
// stream<T>, in their order, writes those that are its results stream<T>,
// and its other parameters are the arguments of the node, in their order,
// wherever they stand among the streams.  The node nd is the coroutine f
// and reads nin edges and writes nout: 3 when f has a parameter stream<T>
// (after a message when the ports do not fit), else 0.
fn gp_port_form(nd: i64, f: i64, nin: i64, nout: i64) (r: i64)
{
    let l: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let ns: i64 = 0
    let nc: i64 = 0
    let nv: i64 = 0
    let nres: i64 = 0
    let bad: i64 = 0
    let p: i64 = 0
    let line: i64 = 0
    mut line = __mem_load(nd + 16)
    mut r = 0
    mut l = __mem_load(g_ast_a + f * 8)
    while l > 0 {
        mut par = __mem_load(g_ast_a + l * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty_kind(ty) == TYK_STREAM {
            mut ns = ns + 1
        } else if ty_kind(ty) == TYK_CHAN {
            mut nc = nc + 1
        } else {
            mut nv = nv + 1
        }
        mut l = __mem_load(g_ast_b + l * 8)
    }
    if ns > 0 {
        mut r = 3
        if nc > 0 {
            mut bad = error_at(line, "a coroutine with ports gets the edges it reads as parameters stream<T> and writes its results stream<T>, so no parameter of it is a chan<T>", __mem_load(nd))
        }
        mut l = __mem_load(g_ast_b + f * 8)
        while l > 0 {
            mut par = __mem_load(g_ast_a + l * 8)
            if ty_kind(__mem_load(g_ast_a + par * 8)) != TYK_STREAM {
                mut bad = error_at(line, "a coroutine with ports writes the edges that are its results: NAME: stream<TYPE>", __mem_load(g_ast_val + par * 8))
            }
            mut nres = nres + 1
            mut l = __mem_load(g_ast_b + l * 8)
        }
        if ns != nin || nres != nout || nv != gp_count(__mem_load(nd + 32)) {
            mut bad = error_at(line, "the ports of this node do not fit: the edges it reads are the parameters stream<T> of the coroutine, those it writes its results, and its arguments the other parameters", __mem_load(nd))
            mut bad = err_puts("  the node reads ")
            mut bad = err_num(nin)
            mut bad = err_puts(", writes ")
            mut bad = err_num(nout)
            mut bad = err_puts(" and has ")
            mut bad = err_num(gp_count(__mem_load(nd + 32)))
            mut bad = err_puts(" arguments; the coroutine reads ")
            mut bad = err_num(ns)
            mut bad = err_puts(", writes ")
            mut bad = err_num(nres)
            mut bad = err_puts(" and has ")
            mut bad = err_num(nv)
            mut bad = err_puts(" other parameters\n")
        } else {
            // the types of the edges
            mut p = __mem_load(nd + 40)
            mut l = __mem_load(g_ast_a + f * 8)
            while l > 0 {
                mut par = __mem_load(g_ast_a + l * 8)
                mut ty = __mem_load(g_ast_a + par * 8)
                if ty_kind(ty) == TYK_STREAM {
                    mut bad = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut l = __mem_load(g_ast_b + l * 8)
            }
            mut p = __mem_load(nd + 48)
            mut l = __mem_load(g_ast_b + f * 8)
            while p > 0 && l > 0 {
                mut par = __mem_load(g_ast_a + l * 8)
                // a result that is no stream<T> was an error before
                mut ty = __mem_load(g_ast_a + par * 8)
                if ty_kind(ty) != TYK_STREAM { mut ty = 0 }
                if ty != 0 { mut ty = ty_of(ty) }
                mut bad = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty)
                mut l = __mem_load(g_ast_b + l * 8)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            }
        }
    }
}

// The coroutines whose yields send to the edges of their node
// (dfvm_func_body): by the syntax node of the coroutine, 1.
let g_gp_yfn: i64 = 0

// The coroutine f is a node whose results are the edges it writes: its
// yields send to them when it runs as a node (gp_yield_closure).  2 when
// no parameter of it is a channel, so that it may yield once for each
// value of an edge (form 2), else 1.
fn gp_yield_mark(f: i64) (r: i64)
{
    let l: i64 = 0
    let k: i64 = 0
    let v: i64 = 2
    if g_gp_yfn == 0 { mut g_gp_yfn = eg_mnew() }
    mut l = __mem_load(g_ast_a + f * 8)
    while l > 0 {
        mut k = ty_kind(__mem_load(g_ast_a + __mem_load(g_ast_a + l * 8) * 8))
        if k == TYK_CHAN || k == TYK_STREAM { mut v = 1 }
        mut l = __mem_load(g_ast_b + l * 8)
    }
    mut r = eg_mput(g_gp_yfn, f, v)
}

// The node nd is the coroutine f that yields, in form 1 or 2: its
// parameters and its results against the edges.
fn gp_check_yields(nd: i64, f: i64, form: i64) (r: i64)
{
    let params: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let t: i64 = 0
    let l: i64 = 0
    mut r = 0
    mut params = __mem_load(g_ast_a + f * 8)
    if form == 1 {
        mut p = __mem_load(nd + 40)
        while p > 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            mut ty = __mem_load(g_ast_a + par * 8)
            mut t = 0
            if ty_kind(ty) == TYK_CHAN {
                mut t = ty_of(ty)
            } else if ty != TY_I64 {
                mut r = error_at(__mem_load(nd + 16), "this parameter gets a channel of the graph, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
            }
            mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), t)
            mut params = __mem_load(g_ast_b + params * 8)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
    }
    while params != 0 {
        mut par = __mem_load(g_ast_a + params * 8)
        if ty_kind(__mem_load(g_ast_a + par * 8)) == TYK_CHAN {
            mut r = error_at(__mem_load(nd + 16), "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
        }
        mut params = __mem_load(g_ast_b + params * 8)
    }
    mut p = __mem_load(nd + 48)
    mut l = __mem_load(g_ast_b + f * 8)
    while p > 0 && l > 0 {
        mut par = __mem_load(g_ast_a + l * 8)
        mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(__mem_load(g_ast_a + par * 8)))
        mut l = __mem_load(g_ast_b + l * 8)
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    mut r = 0
}

// Compare the node nd with its function f, and note what that says about
// the types of its edges.
fn gp_check_node(nd: i64, f: i64) (r: i64)
{
    let params: i64 = 0
    let n: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let t: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let form: i64 = 0
    mut params = __mem_load(g_ast_a + f * 8)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    if __mem_load(nd + 56) == 1 && nin != 1 {
        mut r = error_at(__mem_load(nd + 16), "a node on a group of hosts reads one edge, whose values are the work that the hosts share", __mem_load(nd))
    }
    mut r = 0
    if __mem_load(g_ast_kind + f * 8) == ND_CORO {
        mut n = gp_count(params)
        // a coroutine with ports: parameters stream<T> and results
        // stream<T>; or one that yields: its results are the edges it
        // writes
        mut form = gp_port_form(nd, f, nin, nout)
        if form == 0 { mut form = gp_yield_form(nd, f, n, nin, nout) }
        __mem_store(nd + 88, form)
        if form == 1 || form == 2 {
            mut r = gp_check_yields(nd, f, form)
        }
        if form > 0 && nout > 0 { mut r = gp_yield_mark(f) }
        if form == 0 && n != nin + nout + gp_count(__mem_load(nd + 32)) {
            mut r = gp_count_error(nd, nin, nout, gp_count(__mem_load(nd + 32)), n)
            if gp_count(__mem_load(g_ast_b + f * 8)) > 0 {
                mut r = err_puts("  a coroutine that yields reads the channels among its parameters and writes one edge for each of its results stream<TYPE>, or, with no channel among its parameters, yields one value for each value of the one edge it reads; this one has ")
                mut r = err_num(gp_count(__mem_load(g_ast_b + f * 8)))
                mut r = err_puts(" results\n")
            }
        }
        if form == 0 && n == nin + nout + gp_count(__mem_load(nd + 32)) {
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + 40 + way * 8)
                while p > 0 {
                    mut par = __mem_load(g_ast_a + params * 8)
                    let ty: i64 = 0
                    mut ty = __mem_load(g_ast_a + par * 8)
                    let ok: i64 = 0
                    mut ok = 0
                    mut t = 0
                    if ty == TY_I64 { mut ok = 1 }
                    if ty_kind(ty) == TYK_CHAN {
                        mut ok = 1
                        mut t = ty_of(ty)
                    }
                    if ok == 0 {
                        mut r = error_at(__mem_load(nd + 16), "this parameter gets a channel of the graph, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
                    }
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), t)
                    mut params = __mem_load(g_ast_b + params * 8)
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            // the rest are its arguments
            while params != 0 {
                mut par = __mem_load(g_ast_a + params * 8)
                mut t = __mem_load(g_ast_a + par * 8)
                if ty_kind(t) == TYK_CHAN {
                    mut r = error_at(__mem_load(nd + 16), "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
                }
                mut params = __mem_load(g_ast_b + params * 8)
            }
        }
    } else {
        // a function of one value; only the last node of a chain may be one
        // that gives none
        let rets: i64 = 0
        mut rets = __mem_load(g_ast_b + f * 8)
        // a function that gives Result<T, E> may write two edges: the
        // payloads of Ok to the first, those of Err to the second
        mut t = 0
        if nout == 2 && gp_count(rets) == 1 { mut t = gp_result_types(gp_type_1(rets)) }
        if t == 0 && nout == 2 && gp_count(params) == 1 && gp_count(rets) == 1 && nin == 1 {
            mut r = error_at(__mem_load(nd + 16), "a function writes two edges when it gives a Result<T, E>: Ok to the first, Err to the second; this one gives", ty_name(gp_type_1(rets)))
        } else if gp_count(params) != 1 || gp_count(rets) > 1 || (gp_count(rets) < nout && t == 0) || gp_count(rets) < 1 && nout > 0 || nin != 1 || (nout > 1 && t == 0) || nout > 2 || __mem_load(nd + 32) != 0 {
            mut r = error_at(__mem_load(nd + 16), "a node is a coroutine (coro), or a function that takes one value from an edge and gives one", __mem_load(nd))
        } else {
            mut par = __mem_load(g_ast_a + params * 8)
            mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + 40) * 16), __mem_load(g_ast_a + par * 8))
            if nout == 1 {
                mut par = __mem_load(g_ast_a + rets * 8)
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + 48) * 16), __mem_load(g_ast_a + par * 8))
            }
            if nout == 2 {
                mut p = __mem_load(nd + 48)
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), g_gp_rok)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), g_gp_rerr)
            }
        }
    }
    mut r = 0
}

// Every edge that the open graph declares needs nodes at both ends, and
// its type in the call of graph_edge.
fn gp_edge_types() (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    while i < g_gp_edges {
        mut e = g_gp_edge + i * 48
        if __mem_load(e + 8) == 0 { __mem_store(e + 8, TY_I64) }
        if __mem_load(e + 40) != 0 {
            if __mem_load(e + 24) == 0 {
                mut r = error_at(__mem_load(e + 16), "no node writes this edge", __mem_load(e))
            }
            if __mem_load(e + 32) == 0 {
                mut r = error_at(__mem_load(e + 16), "no node reads this edge", __mem_load(e))
            }
            // graph_edge(NAME, TYPE, SIZE, BYTES): a struct or a slice goes
            // through the channel as the address of a copy of so many
            // bytes
            mut c = __mem_load(g_gp_ecall + i * 8)
            mut c = __mem_load(g_ast_b + __mem_load(g_ast_a + c * 8) * 8)
            mut t = emit_str(ty_name(__mem_load(e + 8)))
            __mem_store(g_ast_a + c * 8, t)
            if code_is_wide(__mem_load(e + 8)) > 0 {
                mut c = __mem_load(g_ast_b + __mem_load(g_ast_b + c * 8) * 8)
                mut t = emit_int(type_words(__mem_load(e + 8)) * 8)
                __mem_store(g_ast_a + c * 8, t)
            }
        }
        // the values of a slice, an address or a struct that holds one
        // mean nothing in a record of another run (--graph-record)
        if gp_flat(__mem_load(e + 8)) == 0 && __mem_load(e + 8) != TY_STR {
            mut r = gp_stmt(emit_call("graph_no_record", gp_args(emit_ident(gp_edge_var(i)), 0, 0)))
        }
        mut i = i + 1
    }
    mut r = 0
}

// The node nd is the graph g: compare its edges and its arguments with
// the parameters of the graph, which are the edges it reads, then those it
// writes, then its arguments.
fn gp_check_use(nd: i64, g: i64) (r: i64)
{
    let rec: i64 = 0
    let params: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    let ge: i64 = 0
    let ok: i64 = 0
    mut rec = g_gp_graph + g * 256
    mut params = __mem_load(rec + 144)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    if __mem_load(nd + 56) == 1 {
        mut r = error_at(__mem_load(nd + 16), "a graph does not run on a group of hosts as a whole (@HOST[]/); its nodes can", __mem_load(nd))
    }
    if gp_count(params) != nin + nout + gp_count(__mem_load(nd + 32)) {
        mut r = gp_count_error(nd, nin, nout, gp_count(__mem_load(nd + 32)), gp_count(params))
    } else {
        while way < 2 {
            mut p = __mem_load(nd + 40 + way * 8)
            while p > 0 {
                mut par = __mem_load(g_ast_a + params * 8)
                mut ty = __mem_load(g_ast_a + par * 8)
                if gp_is_edge(ty) == 1 {
                    // edge k of the graph: read there, or written
                    mut ge = __mem_load(rec + 24) + k * 48
                    mut ok = 0
                    if way == 0 {
                        if __mem_load(ge + 32) > 0 { mut ok = 1 }
                    } else if __mem_load(ge + 24) > 0 { mut ok = 1 }
                    if ok == 0 {
                        if way == 0 {
                            mut r = error_at(__mem_load(nd + 16), "the node reads an edge where the graph writes its parameter", __mem_load(g_ast_val + par * 8))
                        } else {
                            mut r = error_at(__mem_load(nd + 16), "the node writes an edge where the graph reads its parameter", __mem_load(g_ast_val + par * 8))
                        }
                    }
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
                } else {
                    mut r = error_at(__mem_load(nd + 16), "this parameter of the graph gets an edge of the node, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
                }
                mut k = k + 1
                mut params = __mem_load(g_ast_b + params * 8)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            }
            mut way = way + 1
        }
        // the rest are its arguments
        while params != 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            if gp_is_edge(__mem_load(g_ast_a + par * 8)) == 1 {
                mut r = error_at(__mem_load(nd + 16), "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
            }
            mut params = __mem_load(g_ast_b + params * 8)
        }
    }
    mut r = 0
}

// The node nd is spawn NAME: for every value of the one edge it reads it
// starts a new NAME, a coroutine of channels or a graph with parameters,
// which gets the edges that the node writes, then the arguments of the
// node, then the value.  +88 of the node gets the graph, plus 1.
fn gp_check_spawn(nd: i64) (r: i64)
{
    let f: i64 = 0
    let g: i64 = 0
    let rec: i64 = 0
    let params: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let nout: i64 = 0
    let nargs: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    let ge: i64 = 0
    let ok: i64 = 0
    let line: i64 = 0
    let name: string = 0
    mut name = __mem_load(nd)
    mut line = __mem_load(nd + 16)
    mut f = gp_function(name)
    mut g = gp_find(name)
    mut nout = gp_port_count(__mem_load(nd + 48))
    mut nargs = gp_count(__mem_load(nd + 32))
    mut r = 0
    if gp_port_count(__mem_load(nd + 40)) != 1 {
        mut r = error_at(line, "spawn reads one edge, and starts a new NAME for each of its values", name)
    }
    if f != 0 {
        if __mem_load(g_ast_kind + f * 8) == ND_CORO && gp_count(__mem_load(g_ast_b + f * 8)) == 0 {
            mut ok = 1
            mut params = __mem_load(g_ast_a + f * 8)
        }
    } else if g >= 0 {
        mut ok = 2
        mut rec = g_gp_graph + g * 256
        mut params = __mem_load(rec + 144)
        __mem_store(nd + 88, g + 1)
    }
    if ok == 0 {
        mut r = error_at(line, "spawn starts a coroutine of channels or a graph with parameters for every value (a coroutine that yields can be a node of such a graph)", name)
    }
    if ok > 0 && gp_count(params) != nout + nargs + 1 {
        mut r = error_at(line, "the parameters of what spawn starts do not fit: first the channels it writes, then its arguments, then the value", name)
        mut r = err_puts("  the node writes ")
        mut r = err_num(nout)
        mut r = err_puts(" edges and has ")
        mut r = err_num(nargs)
        mut r = err_puts(" arguments, with the value ")
        mut r = err_num(nout + nargs + 1)
        mut r = err_puts(", and the parameters are ")
        mut r = err_num(gp_count(params))
        mut r = err_newline()
        mut ok = 0
    }
    if ok > 0 {
        // the edges that it writes
        mut p = __mem_load(nd + 48)
        while p > 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            mut ty = __mem_load(g_ast_a + par * 8)
            if ty_kind(ty) == TYK_CHAN || (ok == 2 && ty_kind(ty) == TYK_STREAM) {
                if ok == 2 {
                    mut ge = __mem_load(rec + 24) + k * 48
                    if __mem_load(ge + 24) == 0 {
                        mut r = error_at(line, "the node writes an edge where the graph reads its parameter", __mem_load(g_ast_val + par * 8))
                    }
                }
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
            } else if ok == 2 || ty != TY_I64 {
                mut r = error_at(line, "this parameter gets an edge of the node, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
            }
            mut k = k + 1
            mut params = __mem_load(g_ast_b + params * 8)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        // its arguments, and last the value of the edge it reads
        while params != 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            mut ty = __mem_load(g_ast_a + par * 8)
            if gp_is_edge(ty) == 1 {
                mut r = error_at(line, "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
            }
            if __mem_load(g_ast_b + params * 8) == 0 {
                if ty == 0 { mut ty = TY_I64 }
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + 40) * 16), ty)
            }
            mut params = __mem_load(g_ast_b + params * 8)
        }
    }
    // the nodes of a graph that spawn starts run where spawn runs
    if ok == 2 {
        mut k = 0
        while k < __mem_load(rec + 48) {
            mut ge = __mem_load(rec + 40) + k * 96
            if __mem_load(ge + 8) != 0 {
                mut r = error_at(__mem_load(ge + 16), "a graph that spawn starts runs on the host of spawn, so its nodes name no host", __mem_load(ge))
            }
            mut k = k + 1
        }
    }
    mut r = 0
}

// --- ports by name ---
//
// In a chain (NAME: EDGE, ...) names the port of the node that each edge
// is: classify(5) |> (small: s, big: b).  The names are those of the
// node's coroutine or graph: the edges it reads are its parameters
// stream<T> (or its first parameters), those it writes its results (or
// the parameters after those it reads).  The ports of the node then go
// into the order of those names.

// The names of the parameters of the list l, from the k-th on, n of them;
// with streams 1 only those that are stream<T>.  Into the array at.
fn gp_names_of(l: i64, k: i64, n: i64, streams: i64, at: i64) (r: i64)
{
    let i: i64 = 0
    let par: i64 = 0
    mut r = 0
    while l > 0 && r < n && r < 64 {
        mut par = __mem_load(g_ast_a + l * 8)
        if streams == 0 || ty_kind(__mem_load(g_ast_a + par * 8)) == TYK_STREAM {
            if i >= k {
                __mem_store(at + r * 8, __mem_load(g_ast_val + par * 8))
                mut r = r + 1
            }
            mut i = i + 1
        }
        mut l = __mem_load(g_ast_b + l * 8)
    }
}

// 1 when a port of the list that begins with p has a name.
fn gp_named(p: i64) (r: i64)
{
    mut r = 0
    while p > 0 {
        if __mem_load(g_gp_pname + p * 8) != 0 { mut r = 1 }
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
}

// The ports at address a (+40 or +48 of the node nd) into the order of
// the n names at names.
fn gp_order_list(nd: i64, a: i64, names: i64, n: i64) (r: i64)
{
    let p: i64 = 0
    let arr: i64 = 0
    let pos: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let nm: i64 = 0
    let bad: i64 = 0
    mut r = 0
    mut arr = malloc(64 * 16)
    mut p = __mem_load(a)
    while p > 0 && m < 64 {
        mut nm = __mem_load(g_gp_pname + p * 8)
        mut k = 0 - 1
        if nm == 0 {
            mut r = error_at(__mem_load(nd + 16), "name every edge of the parentheses (NAME: EDGE) or none", __mem_load(nd))
            mut bad = 1
        } else {
            mut j = 0
            while j < n {
                if my_str_eq(__mem_load(names + j * 8), nm) == 1 { mut k = j }
                mut j = j + 1
            }
            if k < 0 {
                mut r = error_at(__mem_load(nd + 16), "the node has no port of this name: the edges it reads are its parameters stream<T>, those it writes its results", nm)
                mut bad = 1
            }
            mut i = 0
            while i < m {
                if __mem_load(arr + i * 16 + 8) == k && k >= 0 {
                    mut r = error_at(__mem_load(nd + 16), "two edges have the same port of the node", nm)
                    mut bad = 1
                }
                mut i = i + 1
            }
        }
        __mem_store(arr + m * 16, p)
        __mem_store(arr + m * 16 + 8, k)
        mut m = m + 1
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    if bad == 0 && m > 0 {
        // in the order of the names
        mut i = 1
        while i < m {
            mut j = i
            while j > 0 && __mem_load(arr + (j - 1) * 16 + 8) > __mem_load(arr + j * 16 + 8) {
                mut p = __mem_load(arr + j * 16)
                mut k = __mem_load(arr + j * 16 + 8)
                __mem_store(arr + j * 16, __mem_load(arr + (j - 1) * 16))
                __mem_store(arr + j * 16 + 8, __mem_load(arr + (j - 1) * 16 + 8))
                __mem_store(arr + (j - 1) * 16, p)
                __mem_store(arr + (j - 1) * 16 + 8, k)
                mut j = j - 1
            }
            mut i = i + 1
        }
        __mem_store(a, __mem_load(arr))
        mut i = 0
        while i < m {
            mut p = __mem_load(arr + i * 16)
            if i + 1 < m {
                __mem_store(g_gp_port + p * 16 + 8, __mem_load(arr + (i + 1) * 16))
            } else {
                __mem_store(g_gp_port + p * 16 + 8, 0)
            }
            mut i = i + 1
        }
    }
}

// The ports of the node nd by their names, when the chain names them; f is
// its function (0: none) and g its graph (-1: none).
fn gp_order_ports(nd: i64, f: i64, g: i64) (r: i64)
{
    let names: i64 = 0
    let n: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let streams: i64 = 0
    let way: i64 = 0
    let ok: i64 = 0
    mut r = 0
    if gp_named(__mem_load(nd + 40)) + gp_named(__mem_load(nd + 48)) > 0 {
        mut names = malloc(64 * 8)
        mut nin = gp_port_count(__mem_load(nd + 40))
        mut nout = gp_port_count(__mem_load(nd + 48))
        if (__mem_load(nd + 56) & 2) == 0 {
            if f > 0 {
                if __mem_load(g_ast_kind + f * 8) == ND_CORO {
                    mut ok = 1
                    mut params = __mem_load(g_ast_a + f * 8)
                    mut rets = __mem_load(g_ast_b + f * 8)
                    if gp_names_of(params, 0, 64, 1, names) > 0 { mut streams = 1 }
                }
            } else if g >= 0 {
                mut ok = 1
                mut params = __mem_load(g_gp_graph + g * 256 + 144)
            }
        }
        if ok == 0 {
            mut r = error_at(__mem_load(nd + 16), "only the edges of a coroutine or a graph have names in a chain (NAME: EDGE)", __mem_load(nd))
        }
        while way < 2 && ok == 1 {
            if gp_named(__mem_load(nd + 40 + way * 8)) == 1 {
                if way == 0 {
                    mut n = gp_names_of(params, 0, nin, streams, names)
                } else if rets != 0 {
                    mut n = gp_names_of(rets, 0, nout, 0, names)
                } else {
                    mut n = gp_names_of(params, nin, nout, 0, names)
                }
                mut r = gp_order_list(nd, nd + 40 + way * 8, names, n)
            }
            mut way = way + 1
        }
    }
}

// Look at the nodes of the open graph: what each one is, and what that
// says about the types of its edges.  Then the parameters that are edges:
// each is read or written, and those that are read come first.  before is
// how many errors the program had when it was read.
fn gp_check(before: i64) (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let f: i64 = 0
    let g: i64 = 0
    let e: i64 = 0
    let wrote: i64 = 0
    let bad: i64 = 0
    let k: i64 = 0
    mut bad = g_compile_errors
    if g_gp_nodes == 0 && before == 0 {
        mut r = error_at(g_gp_line, "this graph has no nodes", g_gp_name)
    }
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        mut f = gp_function(__mem_load(nd))
        mut g = gp_find(__mem_load(nd))
        mut r = gp_order_ports(nd, f, g)
        if (__mem_load(nd + 56) & 2) == 2 {
            mut r = gp_check_spawn(nd)
            mut f = 0 - 1
        }
        if f > 0 {
            mut r = gp_check_node(nd, f)
        }
        if f == 0 {
            if g >= 0 {
                __mem_store(nd + 72, g + 1)
                mut e = g_gp_graph + g * 256
                __mem_store(e + 200, __mem_load(e + 200) + 1)
                mut r = gp_check_use(nd, g)
            } else {
                mut k = eg_route_find(__mem_load(nd))
                if k >= 0 {
                    __mem_store(nd + 80, 11)
                    __mem_store(nd + 88, k)
                    mut r = gp_check_route(nd, k)
                } else {
                    mut k = gp_part_kind(__mem_load(nd))
                    if k > 0 {
                        __mem_store(nd + 80, k)
                        mut r = gp_check_part(nd, k)
                    } else {
                        mut r = error_at(__mem_load(nd + 16), "there is no edge, coroutine, function, route, graph or part of the library with this name", __mem_load(nd))
                    }
                }
            }
        }
        mut r = gp_check_opts(i)
        mut i = i + 1
    }
    mut i = 0
    while i < g_gp_edges {
        mut e = g_gp_edge + i * 48
        if __mem_load(e + 40) == 0 && g_gp_din >= 0 {
            // a graph with ports: it reads its streams, writes its results
            if i < g_gp_din {
                if __mem_load(e + 24) > 0 {
                    mut r = error_at(g_gp_line, "a graph reads the edges that are its parameters stream<T>, and this one is written in it (the edges it writes are its results)", __mem_load(e))
                } else if __mem_load(e + 32) == 0 {
                    mut r = error_at(g_gp_line, "no node of the graph uses this parameter", __mem_load(e))
                }
            } else {
                if __mem_load(e + 32) > 0 {
                    mut r = error_at(g_gp_line, "a graph writes the edges that are its results, and this one is read in it (the edges it reads are its parameters stream<T>)", __mem_load(e))
                } else if __mem_load(e + 24) == 0 {
                    mut r = error_at(g_gp_line, "no node of the graph writes this result", __mem_load(e))
                }
            }
        } else if __mem_load(e + 40) == 0 {
            if __mem_load(e + 24) > 0 {
                if __mem_load(e + 32) > 0 {
                    mut r = error_at(g_gp_line, "a graph reads an edge that is its parameter, or writes it, not both", __mem_load(e))
                }
                mut wrote = 1
            } else if __mem_load(e + 32) == 0 {
                mut r = error_at(g_gp_line, "no node of the graph uses this parameter", __mem_load(e))
            } else if wrote == 1 {
                mut r = error_at(g_gp_line, "the edges that a graph reads come first among its parameters, then those it writes", __mem_load(e))
            }
        }
        mut i = i + 1
    }
    mut r = gp_part_types()
    if g_compile_errors == bad { mut r = gp_edge_types() }
    if g_compile_errors == bad { mut r = gp_part_done() }
    mut r = 0
}

// No graph stands in itself: look at the graphs that are nodes of the
// graph g, and at theirs.
fn gp_walk(g: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let h: i64 = 0
    mut rec = g_gp_graph + g * 256
    __mem_store(rec + 208, 1)
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        mut h = __mem_load(nd + 72) - 1
        if h >= 0 {
            if __mem_load(g_gp_graph + h * 256 + 208) == 1 {
                mut r = error_at(__mem_load(nd + 16), "a graph cannot stand in itself, directly or through other graphs", __mem_load(nd))
            }
            if __mem_load(g_gp_graph + h * 256 + 208) == 0 { mut r = gp_walk(h) }
        }
        mut i = i + 1
    }
    __mem_store(rec + 208, 2)
    mut r = 0
}

// --- edges between hosts ---
//
// An edge whose nodes are all on one host, which is no group, carries
// every type.  One that goes from a host to another carries what means the
// same there: gp_flat.  The hosts are those that the program names; a node
// without one is on the host of the graph it stands in, and that of the
// graph of the program is a host of its own.

let g_gp_hn: i64 = 0        // how many different hosts the edge has so far
                            //   (0, 1, or 2 for more)
let g_gp_h1: i64 = 0        // the first one (0: that of the program) and a
let g_gp_n1: i64 = 0        //   node there
let g_gp_h2: i64 = 0        // another one
let g_gp_n2: i64 = 0
let g_gp_hg: i64 = 0        // a node of the edge on a group of hosts, or 0

// The node nd of an edge is on the host (0: that of the program).
fn gp_host_note(host: i64, nd: i64) (r: i64)
{
    let same: i64 = 0
    mut r = 0
    if (__mem_load(nd + 56) & 1) == 1 {
        if g_gp_hg == 0 { mut g_gp_hg = nd }
    } else if g_gp_hn == 0 {
        mut g_gp_hn = 1
        mut g_gp_h1 = host
        mut g_gp_n1 = nd
    } else if g_gp_hn == 1 {
        if host == 0 || g_gp_h1 == 0 {
            if host == g_gp_h1 { mut same = 1 }
        } else {
            mut same = my_str_eq(host, g_gp_h1)
        }
        if same == 0 {
            mut g_gp_hn = 2
            mut g_gp_h2 = host
            mut g_gp_n2 = nd
        }
    }
}

// Note the hosts of all nodes at the edge number e of the graph g, whose
// nodes without a host are on the host inh.  A node that is a graph has
// the edge as a parameter: its number there is the place of the port
// among those of the node.
fn gp_edge_hosts(g: i64, e: i64, inh: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let host: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        mut host = __mem_load(nd + 8)
        if host == 0 { mut host = inh }
        mut k = 0
        mut way = 0
        while way < 2 {
            mut p = __mem_load(nd + 40 + way * 8)
            while p > 0 {
                if __mem_load(g_gp_port + p * 16) == e {
                    if __mem_load(nd + 72) > 0 {
                        mut r = gp_edge_hosts(__mem_load(nd + 72) - 1, k, host)
                    } else {
                        mut r = gp_host_note(host, nd)
                    }
                }
                mut k = k + 1
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            }
            mut way = way + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// "NODE is on the host H" for a message.
fn gp_host_text(nd: i64, host: i64) (r: i64)
{
    mut r = err_puts(__mem_load(nd))
    if host == 0 {
        mut r = err_puts(" is on the host of the program")
    } else {
        mut r = err_puts(" is on the host ")
        mut r = err_puts(host)
    }
}

// The edges that the graph g declares, with inh as the host of its nodes
// that name none, and those of the graphs that are its nodes.
fn gp_far(g: i64, inh: i64) (r: i64)
{
    let p: i64 = 0
    let rec: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    let nd: i64 = 0
    let host: i64 = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 32) {
        mut e = __mem_load(rec + 24) + i * 48
        mut t = __mem_load(e + 8)
        if __mem_load(e + 40) != 0 {
            if gp_flat(t) == 0 {
                mut g_gp_hn = 0
                mut g_gp_hg = 0
                mut r = gp_edge_hosts(g, i, inh)
                if g_gp_hn == 2 || g_gp_hg != 0 {
                    mut r = error_at(__mem_load(e + 16), "this edge goes from one host to another, and what it carries cannot (numbers, bool, msg and structs of numbers can)", __mem_load(e))
                    mut r = gp_flat(t)
                    mut r = gp_flat_why(t)
                    mut r = err_puts("  ")
                    if g_gp_hg != 0 {
                        mut r = err_puts(__mem_load(g_gp_hg))
                        mut r = err_puts(" is on the group of hosts ")
                        mut r = err_puts(__mem_load(g_gp_hg + 8))
                    } else {
                        mut r = gp_host_text(g_gp_n1, g_gp_h1)
                        mut r = err_puts(", and ")
                        mut r = gp_host_text(g_gp_n2, g_gp_h2)
                    }
                    mut r = err_newline()
                }
            }
        }
        mut i = i + 1
    }
    // an edge with first values, and the edge that delay writes, have both
    // ends on one host
    mut i = 0
    while i < __mem_load(rec + 32) {
        mut e = __mem_load(rec + 24) + i * 48
        mut t = __mem_load(__mem_load(rec + 192) + i * 8)
        if __mem_load(__mem_load(rec + 216) + i * 8) != 0 { mut t = 0 - 1 }
        mut nd = 0
        while nd < __mem_load(rec + 48) && t == 0 {
            if __mem_load(__mem_load(rec + 40) + nd * 96 + 80) == PART_DELAY {
                mut p = __mem_load(__mem_load(rec + 40) + nd * 96 + 48)
                if p > 0 {
                    if __mem_load(g_gp_port + p * 16) == i { mut t = 1 }
                }
            }
            mut nd = nd + 1
        }
        if t != 0 && __mem_load(e + 40) != 0 {
            mut g_gp_hn = 0
            mut g_gp_hg = 0
            mut r = gp_edge_hosts(g, i, inh)
            if g_gp_hn == 2 || g_gp_hg != 0 {
                if t < 0 {
                    mut r = error_at(__mem_load(e + 16), "an edge that drops values (full: ...) has its writers and its readers on one host", __mem_load(e))
                } else {
                    mut r = error_at(__mem_load(e + 16), "an edge with first values (first: [...] or delay) has its writers and its readers on one host", __mem_load(e))
                }
            }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        if __mem_load(nd + 72) > 0 && g_compile_errors == 0 {
            mut host = __mem_load(nd + 8)
            if host == 0 { mut host = inh }
            mut r = gp_far(__mem_load(nd + 72) - 1, host)
        }
        mut i = i + 1
    }
    mut r = 0
}

// What the sources and sinks of the graph g give and take: the bytes of a
// file or a connection, and what prints.
fn gp_io_types(g: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    let bad: i64 = 0
    let a: i64 = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        mut kind = __mem_load(nd + 80)
        mut p = 0
        if kind == PART_SOURCE { mut p = __mem_load(nd + 48) }
        if kind == PART_SINK { mut p = __mem_load(nd + 40) }
        if p > 0 {
            mut t = __mem_load(__mem_load(rec + 24) + __mem_load(g_gp_port + p * 16) * 48 + 8)
            mut bad = 0
            if gp_flat(t) == 0 { mut bad = 1 }
            if t == TY_STR { mut bad = 0 }
            if bad == 1 {
                if kind == PART_SOURCE {
                    mut r = error_at(__mem_load(nd + 16), "a source gives numbers, bool, msg and structs of numbers, which are the bytes of a file or a connection, or strings, its lines", 0)
                } else {
                    mut r = error_at(__mem_load(nd + 16), "a sink takes numbers, bool, string, msg and structs of numbers", 0)
                }
                mut r = gp_flat_why(t)
            }
            if kind == PART_SOURCE && __mem_load(nd + 32) != 0 {
                mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
                if __mem_load(g_ast_kind + a * 8) == ND_STR {
                    if gp_uri_kind(__mem_load(g_ast_val + a * 8)) == 7 && gp_whole(t) != 1 {
                        mut r = error_at(__mem_load(nd + 16), "source(\"listen:PORT\") gives the descriptors of the connections, whole numbers, and its edge carries", ty_name(t))
                    }
                }
            }
            if kind == PART_SINK && code_is_struct(t) == 1 && bad == 0 && __mem_load(nd + 32) != 0 {
                mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
                if __mem_load(g_ast_kind + a * 8) == ND_STR {
                    if my_str_eq(__mem_load(g_ast_val + a * 8), "stdout") == 1 {
                        mut r = error_at(__mem_load(nd + 16), "a struct does not print: a function at the end of the chain can print its fields, and a file or a connection takes its bytes", ty_name(t))
                    }
                }
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// After the types of the program are found without an error (ck_program):
// what depends on the types of the edges.  An edge may have its type from
// a closure that says none, and then the message about that closure comes
// first.
fn gp_after_types() (r: i64)
{
    let g: i64 = 0
    while g < g_gp_graphs {
        mut r = gp_io_types(g)
        mut g = g + 1
    }
    if g_compile_errors == 0 && g_gp_main > 0 { mut r = gp_far(g_gp_main - 1, 0) }
    // globals that nodes share (=== Graphs that repeat ===)
    if g_compile_errors == 0 { mut r = rp_program() }
    // a graph that may wait for ever (=== Graphs that wait for ever ===)
    if g_compile_errors == 0 { mut r = gw_program() }
    mut r = 0
}

// The calls NAME(node i, edge) for the ports of the list p.
fn gp_port_calls(name: string, i: i64, p: i64) (r: i64)
{
    let a: i64 = 0
    while p > 0 {
        mut a = gp_args(emit_ident(gp_node_var(i)), emit_ident(gp_edge_var(__mem_load(g_gp_port + p * 16))), 0)
        mut r = gp_stmt(emit_call(name, a))
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    mut r = 0
}

// The name in front of the list of identifiers l, unless it is there: the
// list.
fn gp_free_add(l: i64, name: string) (r: i64)
{
    let q: i64 = 0
    let have: i64 = 0
    mut q = l
    while q > 0 {
        if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8), name) == 1 { mut have = 1 }
        mut q = __mem_load(g_ast_b + q * 8)
    }
    mut r = l
    if have == 0 { mut r = emit_stmtlist(emit_ident(name), l) }
}

// The closure that makes the coroutine of a copy of the node nd, which is
// the coroutine named name: || __coro_create(name, its channels, its
// arguments).  With co 0 the node is a function of one value that gives
// nothing, which a coroutine of the library calls.  The closure takes
// over the variables of its arguments and those with the numbers of its
// edges (as parse_closure notes them).
fn gp_closure(nd: i64, name: string, co: i64) (r: i64)
{
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let fr: i64 = 0
    let ev: string = 0
    let get: string = 0
    if co == 0 { mut name = "graph_each" }
    mut fr = __mem_load(nd + 64)
    mut head = emit_stmtlist(emit_ident(name), 0)
    mut last = head
    mut get = "graph_reads"
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
            mut fr = gp_free_add(fr, ev)
            mut w = emit_stmtlist(emit_call(get, gp_args(emit_ident(ev), 0, 0)), 0)
            __mem_store(g_ast_b + last * 8, w)
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut get = "graph_writes"
        mut way = way + 1
    }
    if co == 0 {
        mut w = emit_stmtlist(emit_ident(__mem_load(nd)), 0)
    } else {
        mut w = __mem_load(nd + 32)
    }
    __mem_store(g_ast_b + last * 8, w)
    mut w = emit_call("__coro_create", head)
    mut r = gp_closure_of(nd, w, fr)
}

// The closure that makes the coroutine of a copy of node i, a coroutine
// that yields (gp_yield_form) or one with ports (gp_port_form):
//   || graph_yielder(__coro_create(NAME, ...), graph.nI, PACE)
// The arguments of __coro_create: in form 1 the channels it reads, then
// the arguments of the node; in form 2 the arguments; in form 3 for each
// parameter stream<T> the channel of the next edge it reads, for each
// other one the next argument.  graph_yielder gives the coroutine the
// channels of the edges it writes (lib/graph.al): its yields send to them
// (dfvm_node_yield).  PACE is 1 in form 2, whose coroutine yields once for
// each value of the edge it reads.  A coroutine with ports that writes no
// edge is the coroutine alone.
fn gp_yield_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let p: i64 = 0
    let fr: i64 = 0
    let c: i64 = 0
    let nv: string = 0
    let ev: string = 0
    let form: i64 = 0
    let f: i64 = 0
    let l: i64 = 0
    let a: i64 = 0
    let par: i64 = 0
    mut nd = g_gp_node + i * 96
    mut form = __mem_load(nd + 88)
    mut nv = gp_node_var(i)
    mut fr = gp_free_add(__mem_load(nd + 64), nv)
    mut head = emit_stmtlist(emit_ident(__mem_load(nd)), 0)
    mut last = head
    if form == 1 || form == 3 {
        mut p = __mem_load(nd + 40)
        mut a = __mem_load(nd + 32)
        mut f = gp_function(__mem_load(nd))
        mut l = __mem_load(g_ast_a + f * 8)
        while (form == 1 && p > 0) || (form == 3 && l > 0) {
            mut par = 0
            if form == 3 { mut par = __mem_load(g_ast_a + l * 8) }
            if form == 1 || ty_kind(__mem_load(g_ast_a + par * 8)) == TYK_STREAM {
                mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
                mut fr = gp_free_add(fr, ev)
                mut w = emit_stmtlist(emit_call("graph_reads", gp_args(emit_ident(ev), 0, 0)), 0)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            } else {
                // a new cell: the list of the node stays as it is, for
                // --emit-graph
                mut w = emit_stmtlist(__mem_load(g_ast_a + a * 8), 0)
                mut a = __mem_load(g_ast_b + a * 8)
            }
            __mem_store(g_ast_b + last * 8, w)
            mut last = w
            if form == 3 { mut l = __mem_load(g_ast_b + l * 8) }
        }
    }
    if form != 3 { __mem_store(g_ast_b + last * 8, __mem_load(nd + 32)) }
    mut c = emit_call("__coro_create", head)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    if __mem_load(nd + 48) != 0 {
        mut w = 0
        if form == 2 { mut w = 1 }
        mut c = emit_call("graph_yielder", gp_args(c, emit_ident(nv), emit_int(w)))
    }
    mut r = gp_closure_of(nd, c, fr)
}

// --- parts of the library and routes as nodes ---
//
// A node whose name is no function, coroutine or graph of the program is a
// route of the program, or a part of lib/graph.al:
//   source(URI) sink(URI) map(F) filter(F) reduce(F, FIRST) broadcast
//   merge concat split(F) route(F)
// F is the name of a function, a closure, or any other value that is a
// function.  A part gets the closure || graph_part(KIND, its node, F,
// FIRST), a source or a sink || graph_io(KIND, its node, URI): the library
// has the coroutines.  A route gets a coroutine that the compiler writes
// (gp_route_coro).

// The kind of the part with this name, or 0.
fn gp_part_kind(name: string) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "source") == 1 { mut r = PART_SOURCE }
    if my_str_eq(name, "sink") == 1 { mut r = PART_SINK }
    if my_str_eq(name, "map") == 1 { mut r = PART_MAP }
    if my_str_eq(name, "filter") == 1 { mut r = PART_FILTER }
    if my_str_eq(name, "reduce") == 1 { mut r = PART_REDUCE }
    if my_str_eq(name, "broadcast") == 1 { mut r = PART_BROADCAST }
    if my_str_eq(name, "merge") == 1 { mut r = PART_MERGE }
    if my_str_eq(name, "concat") == 1 { mut r = PART_CONCAT }
    if my_str_eq(name, "split") == 1 { mut r = PART_SPLIT }
    if my_str_eq(name, "route") == 1 { mut r = PART_ROUTE }
    if my_str_eq(name, "delay") == 1 { mut r = PART_DELAY }
    if my_str_eq(name, "scan") == 1 { mut r = PART_SCAN }
    if my_str_eq(name, "zip") == 1 { mut r = PART_ZIP }
    if my_str_eq(name, "combine_latest") == 1 { mut r = PART_COMBINE }
    if my_str_eq(name, "join") == 1 { mut r = PART_JOIN }
    if my_str_eq(name, "ticks") == 1 { mut r = PART_TICKS }
    if my_str_eq(name, "window") == 1 { mut r = PART_WINDOW }
    if my_str_eq(name, "window_ms") == 1 { mut r = PART_WINDOW_MS }
    if my_str_eq(name, "timeout") == 1 { mut r = PART_TIMEOUT }
    if my_str_eq(name, "debounce") == 1 { mut r = PART_DEBOUNCE }
}

// 1 for a part that reads two edges with a function of a value of each:
// zip, combine_latest and join.
fn gp_pair(kind: i64) (r: i64)
{
    mut r = 0
    if kind == PART_ZIP || kind == PART_COMBINE || kind == PART_JOIN { mut r = 1 }
}

// 1 for a part that waits for time: ticks, window_ms, timeout, debounce.
fn gp_timed(kind: i64) (r: i64)
{
    mut r = 0
    if kind == PART_TICKS || kind == PART_WINDOW_MS || kind == PART_TIMEOUT || kind == PART_DEBOUNCE { mut r = 1 }
}

// 1 for a part that has a slice of what it reads on the edge it writes:
// window and window_ms.
fn gp_windows(kind: i64) (r: i64)
{
    mut r = 0
    if kind == PART_WINDOW || kind == PART_WINDOW_MS { mut r = 1 }
}

// 1 for a part that folds what it reads with F: reduce, and scan, which
// sends every step.
fn gp_fold(kind: i64) (r: i64)
{
    mut r = 0
    if kind == PART_REDUCE || kind == PART_SCAN { mut r = 1 }
}

// How a part is written, and what it reads and writes, for messages.
fn gp_part_form(kind: i64) (r: string)
{
    mut r = "source(URI)"
    if kind == PART_SINK { mut r = "sink(URI)" }
    if kind == PART_MAP { mut r = "map(F)" }
    if kind == PART_FILTER { mut r = "filter(F)" }
    if kind == PART_REDUCE { mut r = "reduce(F, FIRST)" }
    if kind == PART_BROADCAST { mut r = "broadcast" }
    if kind == PART_MERGE { mut r = "merge" }
    if kind == PART_CONCAT { mut r = "concat" }
    if kind == PART_SPLIT { mut r = "split(F)" }
    if kind == PART_ROUTE { mut r = "route(F)" }
    if kind == PART_DELAY { mut r = "delay(VALUE)" }
    if kind == PART_SCAN { mut r = "scan(F, FIRST)" }
    if kind == PART_ZIP { mut r = "zip(F)" }
    if kind == PART_COMBINE { mut r = "combine_latest(F)" }
    if kind == PART_JOIN { mut r = "join(KA, KB, N, F)" }
    if kind == PART_TICKS { mut r = "ticks(MS)" }
    if kind == PART_WINDOW { mut r = "window(N)" }
    if kind == PART_WINDOW_MS { mut r = "window_ms(MS)" }
    if kind == PART_TIMEOUT { mut r = "timeout(MS, VALUE)" }
    if kind == PART_DEBOUNCE { mut r = "debounce(MS)" }
}
fn gp_part_rule(kind: i64) (r: string)
{
    mut r = "a source reads no edge and writes one"
    if kind == PART_SINK { mut r = "a sink reads one edge and writes none" }
    if kind == PART_MAP { mut r = "map reads one edge and writes one" }
    if kind == PART_FILTER { mut r = "filter reads one edge and writes one" }
    if kind == PART_REDUCE { mut r = "reduce reads one edge and writes one" }
    if kind == PART_BROADCAST { mut r = "broadcast reads one edge and writes one or more" }
    if kind == PART_MERGE { mut r = "merge reads one or more edges and writes one" }
    if kind == PART_CONCAT { mut r = "concat reads one or more edges and writes one" }
    if kind == PART_SPLIT { mut r = "split reads one edge and writes two: the first for the values that fit" }
    if kind == PART_ROUTE { mut r = "route reads one edge and writes one or more" }
    if kind == PART_DELAY { mut r = "delay reads one edge and writes one" }
    if kind == PART_SCAN { mut r = "scan reads one edge and writes one" }
    if kind == PART_ZIP { mut r = "zip reads two edges and writes one" }
    if kind == PART_COMBINE { mut r = "combine_latest reads two edges and writes one" }
    if kind == PART_JOIN { mut r = "join reads two edges and writes one" }
    if kind == PART_TICKS { mut r = "ticks reads no edge and writes one" }
    if kind == PART_WINDOW { mut r = "window reads one edge and writes one" }
    if kind == PART_WINDOW_MS { mut r = "window_ms reads one edge and writes one" }
    if kind == PART_TIMEOUT { mut r = "timeout reads one edge and writes one" }
    if kind == PART_DEBOUNCE { mut r = "debounce reads one edge and writes one" }
}

// What a URI that is written as a string names: 1 tcp-listen:PORT,
// 2 tcp:PORT, 3 file:PATH, 4 stdin, 5 stdout, 6 udp:PORT, 7 listen:PORT,
// 0 nothing.  -1 when the port is none, or the path is empty.
fn gp_uri_kind(uri: string) (r: i64)
{
    let at: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let port: i64 = 0
    mut r = 0
    if uri_starts_with(uri, "tcp-listen:") == 1 {
        mut r = 1
        mut at = 11
    }
    if uri_starts_with(uri, "tcp:") == 1 {
        mut r = 2
        mut at = 4
    }
    if uri_starts_with(uri, "file:") == 1 {
        mut r = 3
        if __byte_load(uri, 5) == 0 { mut r = 0 - 1 }
    }
    if my_str_eq(uri, "stdin") == 1 { mut r = 4 }
    if my_str_eq(uri, "stdout") == 1 { mut r = 5 }
    if uri_starts_with(uri, "udp:") == 1 {
        mut r = 6
        mut at = 4
    }
    if uri_starts_with(uri, "listen:") == 1 {
        mut r = 7
        mut at = 7
    }
    if at > 0 {
        mut c = __byte_load(uri, at)
        if c == 0 { mut r = 0 - 1 }
        while c != 0 {
            if c < '0' || c > '9' || i > 5 {
                mut r = 0 - 1
            } else {
                mut port = port * 10 + c - 48
            }
            mut i = i + 1
            mut c = __byte_load(uri, at + i)
        }
        if port > 65535 { mut r = 0 - 1 }
    }
}

// 1 when name is a parameter of the open graph or a let of it.
fn gp_local(name: string) (r: i64)
{
    let p: i64 = 0
    let s: i64 = 0
    mut r = 0
    mut p = g_gp_params
    while p > 0 {
        if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + p * 8) * 8), name) == 1 { mut r = 1 }
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut p = g_gp_code
    while p > 0 {
        mut s = __mem_load(g_ast_a + p * 8)
        if __mem_load(g_ast_kind + s * 8) == ND_LET {
            if my_str_eq(__mem_load(g_ast_val + s * 8), name) == 1 { mut r = 1 }
        }
        mut p = __mem_load(g_ast_b + p * 8)
    }
}

// The function of the program that the expression e names, or 0: e is a
// closure, or any other value.
fn gp_named_fn(e: i64) (r: i64)
{
    mut r = 0
    if e > 0 {
        if __mem_load(g_ast_kind + e * 8) == ND_IDENT {
            mut r = gp_function(__mem_load(g_ast_val + e * 8))
            if r != 0 {
                if gp_local(__mem_load(g_ast_val + e * 8)) == 1 { mut r = 0 }
            }
        }
    }
}

// The type of the first parameter of the list l (or of its first result),
// 0 when it says none; and of the second.
fn gp_type_1(l: i64) (r: i64)
{
    mut r = 0
    if l > 0 { mut r = __mem_load(g_ast_a + __mem_load(g_ast_a + l * 8) * 8) }
}
fn gp_type_2(l: i64) (r: i64)
{
    mut r = 0
    if l > 0 { mut r = gp_type_1(__mem_load(g_ast_b + l * 8)) }
}

// The first edge of the node nd that it reads (way 0) or writes (1), -1
// when there is none.
fn gp_first_edge(nd: i64, way: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0 - 1
    mut p = __mem_load(nd + 40 + way * 8)
    if p > 0 { mut r = __mem_load(g_gp_port + p * 16) }
}

// 1 when t is a type of whole numbers, 2 when it is bool, 0 otherwise.
fn gp_whole(t: i64) (r: i64)
{
    mut r = 0
    if t >= TY_I8 && t <= TY_U64 { mut r = 1 }
    if t == TY_INT { mut r = 1 }
    if t == TY_BOOL { mut r = 2 }
}

// The function or closure e of the part nd, which reads the edge ein and
// writes eout: what it takes and gives says what the edges carry.
fn gp_check_f(nd: i64, kind: i64, e: i64, ein: i64, eout: i64) (r: i64)
{
    let f: i64 = 0
    let want: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let t: i64 = 0
    let line: i64 = 0
    let form: string = 0
    mut line = __mem_load(nd + 16)
    mut form = gp_part_form(kind)
    mut want = 1
    if gp_fold(kind) == 1 { mut want = 2 }
    mut r = 0
    if __mem_load(g_ast_kind + e * 8) == ND_CLOSURE {
        if __mem_load(g_ast_val + e * 8) != want {
            if gp_fold(kind) == 1 {
                mut r = error_at(line, str_join(str_join("the closure of ", __mem_load(nd)), " takes two parameters, the value and what the calls before gave"), 0)
            } else {
                mut r = error_at(line, "the closure of a part takes one parameter, the value", form)
            }
        } else {
            mut params = __mem_load(g_ast_a + e * 8)
            mut rets = __mem_load(g_ast_a + __mem_load(g_ast_c + e * 8) * 8)
            mut r = gp_edge_use(nd, ein, gp_type_1(params))
            if gp_fold(kind) == 1 { mut r = gp_edge_use(nd, eout, gp_type_2(params)) }
            if kind == PART_MAP || gp_fold(kind) == 1 {
                if rets > 0 { mut r = gp_edge_use(nd, eout, gp_type_1(rets)) }
            }
        }
    } else {
        mut f = gp_named_fn(e)
        if f != 0 {
            mut params = __mem_load(g_ast_a + f * 8)
            mut rets = __mem_load(g_ast_b + f * 8)
            if __mem_load(g_ast_kind + f * 8) == ND_CORO {
                mut r = error_at(line, "F is a function or a closure, and this is a coroutine", __mem_load(g_ast_val + f * 8))
                mut f = 0
            }
        }
        if f != 0 {
            if gp_count(params) != want || gp_count(rets) != 1 {
                if gp_fold(kind) == 1 {
                    mut r = error_at(line, str_join(str_join("the function of ", __mem_load(nd)), " takes two values, the value and what the calls before gave, and gives one"), __mem_load(g_ast_val + f * 8))
                } else {
                    mut r = error_at(line, str_join("the function of a part takes one value and gives one; the part is ", form), __mem_load(g_ast_val + f * 8))
                }
            } else {
                mut t = gp_type_1(rets)
                mut r = gp_edge_use(nd, ein, gp_type_1(params))
                if kind == PART_MAP { mut r = gp_edge_use(nd, eout, t) }
                if gp_fold(kind) == 1 {
                    mut r = gp_edge_use(nd, eout, gp_type_2(params))
                    if t != gp_type_2(params) {
                        mut r = error_at(line, str_join(str_join("the function of ", __mem_load(nd)), " gives what its second parameter takes: what the calls before gave"), __mem_load(g_ast_val + f * 8))
                    }
                }
                if kind == PART_FILTER || kind == PART_SPLIT {
                    if gp_whole(t) == 0 {
                        mut r = error_at(line, str_join(str_join("the function of ", form), " says yes or no: it gives a bool or a whole number, and this one gives"), ty_name(t))
                    }
                }
                if kind == PART_ROUTE {
                    if gp_whole(t) != 1 {
                        mut r = error_at(line, "the function of route(F) gives the number of an edge, a whole number, and this one gives", ty_name(t))
                    }
                }
            }
        }
    }
    mut r = 0
}

// The node nd is a part of the library of this kind: its edges and its
// arguments.
fn gp_check_part(nd: i64, kind: i64) (r: i64)
{
    let nin: i64 = 0
    let nout: i64 = 0
    let args: i64 = 0
    let want: i64 = 0
    let ok: i64 = 0
    let line: i64 = 0
    let a: i64 = 0
    let k: i64 = 0
    mut line = __mem_load(nd + 16)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    mut args = __mem_load(nd + 32)
    if kind == PART_SOURCE && nin == 0 && nout == 1 { mut ok = 1 }
    if kind == PART_SINK && nin == 1 && nout == 0 { mut ok = 1 }
    if kind >= PART_MAP && kind <= PART_REDUCE && nin == 1 && nout == 1 { mut ok = 1 }
    if (kind == PART_DELAY || kind == PART_SCAN) && nin == 1 && nout == 1 { mut ok = 1 }
    if kind == PART_BROADCAST && nin == 1 && nout >= 1 { mut ok = 1 }
    if (kind == PART_MERGE || kind == PART_CONCAT) && nin >= 1 && nout == 1 { mut ok = 1 }
    if kind == PART_SPLIT && nin == 1 && nout == 2 { mut ok = 1 }
    if kind == PART_ROUTE && nin == 1 && nout >= 1 { mut ok = 1 }
    if gp_pair(kind) == 1 && nin == 2 && nout == 1 { mut ok = 1 }
    if kind == PART_TICKS && nin == 0 && nout == 1 { mut ok = 1 }
    if kind >= PART_WINDOW && kind <= PART_DEBOUNCE && nin == 1 && nout == 1 { mut ok = 1 }
    if ok == 0 {
        mut r = error_at(line, gp_part_rule(kind), 0)
        mut r = err_puts("  here it reads ")
        mut r = err_num(nin)
        mut r = err_puts(" and writes ")
        mut r = err_num(nout)
        mut r = err_newline()
    }
    if __mem_load(nd + 56) == 1 {
        if nin != 1 {
            mut r = error_at(line, "a node on a group of hosts reads one edge, whose values are the work that the hosts share", __mem_load(nd))
            mut ok = 0
        }
        if gp_fold(kind) == 1 || kind >= PART_ZIP {
            mut r = error_at(line, str_join(__mem_load(nd), " keeps what it has from one value to the next, so it does not run on a group of hosts"), 0)
            mut ok = 0
        }
    }
    mut want = 1
    if gp_fold(kind) == 1 { mut want = 2 }
    if kind >= PART_BROADCAST && kind <= PART_CONCAT { mut want = 0 }
    if kind == PART_JOIN { mut want = 4 }
    if kind == PART_TIMEOUT { mut want = 2 }
    if gp_count(args) != want {
        mut r = error_at(line, "the arguments of this part do not fit: it is written", gp_part_form(kind))
        mut ok = 0
    }
    if ok == 1 && want > 0 {
        mut a = __mem_load(g_ast_a + args * 8)
        if kind <= PART_SINK {
            if __mem_load(g_ast_kind + a * 8) == ND_STR {
                mut k = gp_uri_kind(__mem_load(g_ast_val + a * 8))
                if k < 0 {
                    mut r = error_at(line, "tcp-listen:, tcp:, udp: and listen: need a port (a number up to 65535), and file: a path", __mem_load(g_ast_val + a * 8))
                } else {
                    if kind == PART_SOURCE && (k < 1 || k == 5) {
                        mut r = error_at(line, "a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT or stdin", __mem_load(g_ast_val + a * 8))
                    }
                    if kind == PART_SINK && k != 2 && k != 3 && k != 5 && k != 6 {
                        mut r = error_at(line, "a sink is stdout, file:PATH, tcp:PORT or udp:PORT", __mem_load(g_ast_val + a * 8))
                    }
                }
            }
            if __mem_load(g_ast_kind + a * 8) == ND_INT || __mem_load(g_ast_kind + a * 8) == ND_FLOAT {
                mut r = error_at(line, "the place of a source or a sink is a string, as in", "source(\"file:PATH\")")
            }
        } else if gp_pair(kind) == 1 {
            if kind == PART_JOIN {
                mut r = gp_check_key(nd, a, gp_first_edge(nd, 0))
                mut r = gp_check_key(nd, gp_arg(args, 1), gp_second_edge(nd))
                mut r = gp_check_count(nd, gp_arg(args, 2), "N of join(KA, KB, N, F)")
                mut a = gp_arg(args, 3)
            }
            mut r = gp_check_f2(nd, kind, a, gp_first_edge(nd, 0), gp_second_edge(nd), gp_first_edge(nd, 1))
        } else if kind >= PART_TICKS {
            if kind == PART_WINDOW {
                mut r = gp_check_count(nd, a, "N of window(N)")
            } else {
                mut r = gp_check_count(nd, a, str_join("MS of ", gp_part_form(kind)))
            }
        } else if kind != PART_DELAY {
            mut r = gp_check_f(nd, kind, a, gp_first_edge(nd, 0), gp_first_edge(nd, 1))
        }
    }
    mut r = 0
}

// Argument k of the list args (counted from 0), 0 when there is none.
fn gp_arg(args: i64, k: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    while args > 0 && i < k {
        mut args = __mem_load(g_ast_b + args * 8)
        mut i = i + 1
    }
    if args > 0 { mut r = __mem_load(g_ast_a + args * 8) }
}

// The second edge that the node nd reads, -1 when there is none.
fn gp_second_edge(nd: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0 - 1
    mut p = __mem_load(nd + 40)
    if p > 0 { mut p = __mem_load(g_gp_port + p * 16 + 8) }
    if p > 0 { mut r = __mem_load(g_gp_port + p * 16) }
}

// The argument a of the part nd is a whole number (what says what).
fn gp_check_count(nd: i64, a: i64, what: string) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    if a > 0 {
        mut k = __mem_load(g_ast_kind + a * 8)
        if k == ND_STR || k == ND_FLOAT || k == ND_CLOSURE {
            mut r = error_at(__mem_load(nd + 16), str_join(what, " is a whole number"), 0)
        }
    }
}

// The options of node i in its brackets (gp_parse_opts): ordered and by F
// are for the copies of a node that reads one edge, and by F gives a whole
// number for a value; state is for a coroutine whose last parameter is the
// address of a struct of values.
fn gp_check_opts(i: i64) (r: i64)
{
    let nd: i64 = 0
    let o: i64 = 0
    let line: i64 = 0
    mut r = 0
    mut nd = g_gp_node + i * 96
    mut o = g_gp_nopt + i * 64
    mut line = __mem_load(nd + 16)
    if __mem_load(o + 48) == 1 { mut r = gp_check_state(i) }
    if __mem_load(o) != 0 {
        if (__mem_load(nd + 56) & 2) == 2 {
            mut r = error_at(line, "spawn starts a copy for every value: ordered and by F are for the copies of a node", __mem_load(nd))
        } else if (__mem_load(nd + 56) & 1) == 1 {
            mut r = error_at(line, "a node on a group of hosts takes its values as its hosts come, not in order or by a key", __mem_load(nd))
        } else if __mem_load(nd + 72) != 0 {
            mut r = error_at(line, "the copies of a graph in a graph take no values in order or by a key; its nodes can", __mem_load(nd))
        } else if gp_port_count(__mem_load(nd + 40)) != 1 {
            mut r = error_at(line, "the copies of a node that take its values in order or by a key read one edge", __mem_load(nd))
        } else if __mem_load(o) == ORDER_BY {
            mut r = gp_check_key(nd, __mem_load(g_ast_a + __mem_load(o + 8) * 8), gp_first_edge(nd, 0))
        }
    }
    if __mem_load(o + 16) > FAIL_STOP {
        if (__mem_load(nd + 56) & 2) == 2 {
            mut r = error_at(line, "spawn starts a copy for every value: fail: is for a node that runs its copies itself, and for the nodes of what spawn starts", __mem_load(nd))
        } else if (__mem_load(nd + 56) & 1) == 1 {
            mut r = error_at(line, "a node on a group of hosts gives its values to another host when one is lost: fail: is for the nodes of one host", __mem_load(nd))
        } else if __mem_load(nd + 72) != 0 {
            mut r = error_at(line, "fail: is for a node: the nodes of the graph in the graph can say it", __mem_load(nd))
        } else if __mem_load(o) == ORDER_KEEP {
            mut r = error_at(line, "a node whose copies keep the order of the values stops the graph when it fails: fail: and ordered do not go together", __mem_load(nd))
        }
        if __mem_load(o + 16) == FAIL_RESTART {
            mut r = gp_check_count(nd, __mem_load(o + 24), "K of restart(K, MS)")
            mut r = gp_check_count(nd, __mem_load(o + 32), "MS of restart(K, MS)")
        }
        if __mem_load(o + 16) == FAIL_EDGE {
            if __mem_load(g_gp_edge + __mem_load(o + 40) * 48 + 8) != 0 && __mem_load(g_gp_edge + __mem_load(o + 40) * 48 + 8) != TY_STR {
                mut r = error_at(line, "fail: EDGE sends the text of a failure, so the edge carries strings, and this one carries", ty_name(__mem_load(g_gp_edge + __mem_load(o + 40) * 48 + 8)))
            } else {
                mut r = gp_edge_use(nd, __mem_load(o + 40), TY_STR)
            }
        }
    }
}

// Node i has state: a coroutine of the program, not spawn, not on a group,
// that reads one edge, whose last parameter is *S with S a struct of
// numbers and bools (gp_flat), which the library copies.
fn gp_check_state(i: i64) (r: i64)
{
    let nd: i64 = 0
    let line: i64 = 0
    let f: i64 = 0
    let l: i64 = 0
    let par: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut nd = g_gp_node + i * 96
    mut line = __mem_load(nd + 16)
    mut f = gp_function(__mem_load(nd))
    if (__mem_load(nd + 56) & 2) == 2 {
        mut r = error_at(line, "spawn starts a copy for every value: state is for the copies of a node", __mem_load(nd))
    } else if (__mem_load(nd + 56) & 1) == 1 {
        mut r = error_at(line, "a node on a group of hosts keeps no state: a host that is lost would take it along", __mem_load(nd))
    } else if __mem_load(nd + 72) != 0 {
        mut r = error_at(line, "the copies of a graph in a graph keep no state of their own; its nodes can", __mem_load(nd))
    } else if __mem_load(g_gp_nopt + i * 64) == ORDER_KEEP {
        mut r = error_at(line, "a node with state takes its values as they come or by a key: state and ordered do not go together", __mem_load(nd))
    } else if f <= 0 || __mem_load(nd + 80) != 0 {
        mut r = error_at(line, "state is for a coroutine of the program, whose last parameter *S is the address of its state", __mem_load(nd))
    } else if __mem_load(g_ast_kind + f * 8) != ND_CORO {
        mut r = error_at(line, "state is for a coroutine of the program, whose last parameter *S is the address of its state", __mem_load(nd))
    } else if gp_port_count(__mem_load(nd + 40)) != 1 {
        mut r = error_at(line, "a node with state reads one edge: the library hands its copies one value at a time", __mem_load(nd))
    } else {
        mut l = __mem_load(g_ast_a + f * 8)
        while l != 0 {
            mut par = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        }
        if par != 0 { mut t = __mem_load(g_ast_a + par * 8) }
        if ty_kind(t) != TYK_PTR || code_is_struct(ty_of(t)) == 0 {
            if par == 0 {
                mut r = error_at(line, "the last parameter of a coroutine with state is *S, the address of its state, a struct; this one has no parameter", __mem_load(nd))
            } else {
                mut r = error_at(line, "the last parameter of a coroutine with state is *S, the address of its state, a struct, and this one is", __mem_load(g_ast_val + par * 8))
            }
        } else if gp_flat(ty_of(t)) == 0 {
            mut r = error_at(line, "the library copies the state of a node as bytes, so its struct holds numbers, bools and such structs", __mem_load(nd))
            mut r = gp_flat_why(ty_of(t))
        }
    }
}

// The type S of the state of node i (gp_check_state): what its last
// parameter *S points at.
fn gp_state_type(i: i64) (r: i64)
{
    let f: i64 = 0
    let l: i64 = 0
    let par: i64 = 0
    mut r = 0
    mut f = gp_function(__mem_load(g_gp_node + i * 96))
    mut l = __mem_load(g_ast_a + f * 8)
    while l != 0 {
        mut par = __mem_load(g_ast_a + l * 8)
        mut l = __mem_load(g_ast_b + l * 8)
    }
    if par != 0 { mut r = ty_of(__mem_load(g_ast_a + par * 8)) }
}

// Node i keeps a state of S in each copy (NAME[N, state]):
//   graph_state_node(graph.nI, __size_of(S))
fn gp_write_state(i: i64) (r: i64)
{
    let c: i64 = 0
    mut c = emit_node(ND_SIZE_OF, gp_state_type(i), 0, 0, 0)
    mut c = emit_call("graph_state_node", gp_args(emit_ident(gp_node_var(i)), c, 0))
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + 16))
    mut r = gp_stmt(c)
}

// KA or KB of join, or F of by F: a function or closure e of a value of
// the edge ein, which gives its key, a whole number.
fn gp_check_key(nd: i64, e: i64, ein: i64) (r: i64)
{
    let f: i64 = 0
    let line: i64 = 0
    mut line = __mem_load(nd + 16)
    mut r = 0
    if e > 0 {
        if __mem_load(g_ast_kind + e * 8) == ND_CLOSURE {
            if __mem_load(g_ast_val + e * 8) != 1 {
                mut r = error_at(line, "the closure of a key takes one parameter, the value", 0)
            } else {
                mut r = gp_edge_use(nd, ein, gp_type_1(__mem_load(g_ast_a + e * 8)))
            }
        } else {
            mut f = gp_named_fn(e)
            if f != 0 {
                if __mem_load(g_ast_kind + f * 8) == ND_CORO {
                    mut r = error_at(line, "a key is a function or a closure, and this is a coroutine", __mem_load(g_ast_val + f * 8))
                } else if gp_count(__mem_load(g_ast_a + f * 8)) != 1 || gp_count(__mem_load(g_ast_b + f * 8)) != 1 {
                    mut r = error_at(line, "a key takes one value and gives one, a whole number", __mem_load(g_ast_val + f * 8))
                } else {
                    mut r = gp_edge_use(nd, ein, gp_type_1(__mem_load(g_ast_a + f * 8)))
                    if gp_whole(gp_type_1(__mem_load(g_ast_b + f * 8))) != 1 {
                        mut r = error_at(line, "a key gives a whole number, and this one gives", ty_name(gp_type_1(__mem_load(g_ast_b + f * 8))))
                    }
                }
            }
        }
    }
}

// F of zip, combine_latest and join: a function or closure e of a value of
// the edge e0 and one of e1, which gives a value for eout.
fn gp_check_f2(nd: i64, kind: i64, e: i64, e0: i64, e1: i64, eout: i64) (r: i64)
{
    let f: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let line: i64 = 0
    mut line = __mem_load(nd + 16)
    mut r = 0
    if e > 0 {
        if __mem_load(g_ast_kind + e * 8) == ND_CLOSURE {
            if __mem_load(g_ast_val + e * 8) != 2 {
                mut r = error_at(line, str_join(str_join("the closure of ", __mem_load(nd)), " takes two parameters, a value of each edge"), 0)
            } else {
                mut params = __mem_load(g_ast_a + e * 8)
                mut rets = __mem_load(g_ast_a + __mem_load(g_ast_c + e * 8) * 8)
                mut r = gp_edge_use(nd, e0, gp_type_1(params))
                mut r = gp_edge_use(nd, e1, gp_type_2(params))
                if rets > 0 { mut r = gp_edge_use(nd, eout, gp_type_1(rets)) }
            }
        } else {
            mut f = gp_named_fn(e)
            if f != 0 {
                mut params = __mem_load(g_ast_a + f * 8)
                mut rets = __mem_load(g_ast_b + f * 8)
                if __mem_load(g_ast_kind + f * 8) == ND_CORO {
                    mut r = error_at(line, "F is a function or a closure, and this is a coroutine", __mem_load(g_ast_val + f * 8))
                } else if gp_count(params) != 2 || gp_count(rets) != 1 {
                    mut r = error_at(line, str_join(str_join("the function of ", __mem_load(nd)), " takes two values, one of each edge, and gives one"), __mem_load(g_ast_val + f * 8))
                } else {
                    mut r = gp_edge_use(nd, e0, gp_type_1(params))
                    mut r = gp_edge_use(nd, e1, gp_type_2(params))
                    mut r = gp_edge_use(nd, eout, gp_type_1(rets))
                }
            }
        }
    }
}

// The node nd is the route number rt of the program: it reads one edge
// and writes one, or one for each arm.  The handlers say what the edges
// carry.
fn gp_check_route(nd: i64, rt: i64) (r: i64)
{
    let hands: i64 = 0
    let n: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let line: i64 = 0
    let j: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    mut line = __mem_load(nd + 16)
    mut hands = __mem_load(g_route_state + rt * 40 + 48)
    mut n = __mem_load(g_route_state + rt * 40 + 64)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    if __mem_load(nd + 32) != 0 {
        mut r = error_at(line, "a route as a node has no arguments", __mem_load(nd))
    }
    if nin != 1 || (nout != 1 && nout != n) {
        mut r = error_at(line, "a route as a node reads one edge, and writes one edge or one for each of its arms", __mem_load(nd))
        mut r = err_puts("  here it reads ")
        mut r = err_num(nin)
        mut r = err_puts(" and writes ")
        mut r = err_num(nout)
        mut r = err_puts(", and the route has ")
        mut r = err_num(n)
        mut r = err_puts(" arms")
        mut r = err_newline()
    } else {
        mut p = __mem_load(nd + 48)
        while j < n {
            mut h = __mem_load(hands + j * 8)
            mut f = 0
            if h != 0 { mut f = gp_function(h) }
            if f != 0 {
                if __mem_load(g_ast_kind + f * 8) == ND_CORO { mut f = 0 }
            }
            if f == 0 {
                mut r = error_at(line, "the handler of a route is not a function of the program", h)
            } else {
                // every handler takes the same (ck_route_type)
                if gp_count(__mem_load(g_ast_a + f * 8)) == 1 && j == 0 {
                    mut r = gp_edge_use(nd, gp_first_edge(nd, 0), gp_type_1(__mem_load(g_ast_a + f * 8)))
                }
                if gp_count(__mem_load(g_ast_b + f * 8)) != 1 {
                    mut r = error_at(line, "as a node a route sends on what its handlers give, and this handler does not give one value", h)
                } else {
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), gp_type_1(__mem_load(g_ast_b + f * 8)))
                }
            }
            if nout != 1 { mut p = __mem_load(g_gp_port + p * 16 + 8) }
            mut j = j + 1
        }
    }
    mut r = 0
}

// The first type that an edge of the node nd has, or 0.
fn gp_part_type(nd: i64) (r: i64)
{
    let way: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    mut r = 0
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + 8)
            if r == 0 { mut r = t }
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
}

// The edges of the node nd that have no type yet get t: 1 when one did.
fn gp_part_spread(nd: i64, t: i64) (r: i64)
{
    let way: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    mut r = 0
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            if __mem_load(e + 8) == 0 {
                __mem_store(e + 8, t)
                mut r = 1
            }
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
}

// 1 when all edges of a part of this kind carry one type.
fn gp_one_type(kind: i64) (r: i64)
{
    mut r = 0
    if kind == PART_FILTER { mut r = 1 }
    if kind >= PART_BROADCAST && kind <= PART_ROUTE { mut r = 1 }
    if kind == PART_DELAY || kind == PART_TIMEOUT || kind == PART_DEBOUNCE { mut r = 1 }
}

// The types of the edges of window and window_ms, a slice of what they
// read, and of ticks, i64: 1 when an edge got its type.
fn gp_window_type(nd: i64) (r: i64)
{
    let ei: i64 = 0
    let eo: i64 = 0
    let ti: i64 = 0
    let to: i64 = 0
    mut r = 0
    mut eo = g_gp_edge + gp_first_edge(nd, 1) * 48
    mut to = __mem_load(eo + 8)
    if __mem_load(nd + 80) == PART_TICKS {
        if to == 0 {
            __mem_store(eo + 8, TY_I64)
            mut r = 1
        }
    } else {
        mut ei = g_gp_edge + gp_first_edge(nd, 0) * 48
        mut ti = __mem_load(ei + 8)
        if ti != 0 && to == 0 {
            __mem_store(eo + 8, ty_slice(ti))
            mut r = 1
        }
        if ti == 0 && to != 0 {
            if code_is_slice(to) == 1 {
                __mem_store(ei + 8, ty_of(to))
                mut r = 1
            }
        }
    }
}

// The types of the edges that only parts use.  A part that passes values
// on has one type on all its edges.  map and reduce have the types that
// their function says; where it says none, what they read and what they
// write is of one type.
fn gp_part_types() (r: i64)
{
    let again: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let t: i64 = 0
    mut again = 1
    while again == 1 {
        mut again = 0
        mut i = 0
        while i < g_gp_nodes {
            mut nd = g_gp_node + i * 96
            if gp_one_type(__mem_load(nd + 80)) == 1 {
                mut t = gp_part_type(nd)
                if t != 0 {
                    if gp_part_spread(nd, t) == 1 { mut again = 1 }
                }
            }
            mut i = i + 1
        }
        mut i = 0
        while i < g_gp_nodes && again == 0 {
            mut nd = g_gp_node + i * 96
            mut kind = __mem_load(nd + 80)
            if kind == PART_MAP || gp_fold(kind) == 1 {
                mut t = gp_part_type(nd)
                if t != 0 {
                    if gp_part_spread(nd, t) == 1 { mut again = 1 }
                }
            }
            if (gp_windows(kind) == 1 || kind == PART_TICKS) && gp_first_edge(nd, 1) >= 0 {
                if kind == PART_TICKS || gp_first_edge(nd, 0) >= 0 {
                    if gp_window_type(nd) == 1 { mut again = 1 }
                }
            }
            mut i = i + 1
        }
    }
    mut r = 0
}

// 1 when the first edge that the node nd reads carries a struct or a
// slice, or the first one it writes.
fn gp_part_wide(nd: i64) (r: i64)
{
    let e: i64 = 0
    mut r = 0
    mut e = gp_first_edge(nd, 0)
    if e >= 0 {
        if code_is_wide(__mem_load(g_gp_edge + e * 48 + 8)) > 0 { mut r = 1 }
    }
    mut e = gp_first_edge(nd, 1)
    if e >= 0 {
        if code_is_wide(__mem_load(g_gp_edge + e * 48 + 8)) > 0 { mut r = 1 }
    }
}

// The types of all edges are known.  A part that passes values on has one
// type on all its edges, and a parameter of the closure of a part that
// names no type has the type of the values.  A source and a sink have
// their types, and F is one that the compiler can put a closure around
// when the values are structs (gp_wide_closure).
fn gp_part_done() (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    let t0: i64 = 0
    let bad: i64 = 0
    let a: i64 = 0
    let par: i64 = 0
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        mut kind = __mem_load(nd + 80)
        if gp_one_type(kind) == 1 {
            mut t0 = 0
            mut bad = 0
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + 40 + way * 8)
                while p > 0 {
                    mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + 8)
                    if t0 == 0 { mut t0 = t }
                    if t != t0 { mut bad = t }
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            if bad != 0 {
                mut r = error_at(__mem_load(nd + 16), "this part passes values on, so all its edges carry one type", __mem_load(nd))
                mut r = err_puts("  one carries ")
                mut r = err_puts(ty_name(t0))
                mut r = err_puts(", another ")
                mut r = err_puts(ty_name(bad))
                mut r = err_newline()
            }
        }
        if ((kind >= PART_MAP && kind <= PART_ROUTE) || kind == PART_SCAN) && __mem_load(nd + 32) != 0 {
            mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
            if __mem_load(g_ast_kind + a * 8) != ND_CLOSURE && gp_named_fn(a) == 0 {
                if gp_part_wide(nd) == 1 {
                    mut r = error_at(__mem_load(nd + 16), "with a struct or a slice on its edges, F is the name of a function or a closure", gp_part_form(kind))
                }
            }
            if __mem_load(g_ast_kind + a * 8) == ND_CLOSURE {
                mut p = __mem_load(g_ast_a + a * 8)
                if p > 0 && gp_first_edge(nd, 0) >= 0 {
                    mut par = __mem_load(g_ast_a + p * 8)
                    if __mem_load(g_ast_a + par * 8) == 0 {
                        __mem_store(g_ast_a + par * 8, __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8))
                    }
                    mut p = __mem_load(g_ast_b + p * 8)
                }
                if gp_fold(kind) == 1 && p > 0 && gp_first_edge(nd, 1) >= 0 {
                    mut par = __mem_load(g_ast_a + p * 8)
                    if __mem_load(g_ast_a + par * 8) == 0 {
                        __mem_store(g_ast_a + par * 8, __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8))
                    }
                }
            }
        }
        if gp_pair(kind) == 1 && __mem_load(nd + 32) != 0 && gp_second_edge(nd) >= 0 {
            mut t = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
            mut t0 = __mem_load(g_gp_edge + gp_second_edge(nd) * 48 + 8)
            mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
            if kind == PART_JOIN {
                mut r = gp_part_fn_done(nd, kind, a, t, 0)
                mut r = gp_part_fn_done(nd, kind, gp_arg(__mem_load(nd + 32), 1), t0, 0)
                mut a = gp_arg(__mem_load(nd + 32), 3)
            }
            mut r = gp_part_fn_done(nd, kind, a, t, t0)
        }
        if __mem_load(g_gp_nopt + i * 64) == ORDER_BY && gp_first_edge(nd, 0) >= 0 {
            mut t = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
            mut r = gp_part_fn_done(nd, 0 - 1, __mem_load(g_ast_a + __mem_load(g_gp_nopt + i * 64 + 8) * 8), t, 0)
        }
        if gp_windows(kind) == 1 && gp_first_edge(nd, 0) >= 0 && gp_first_edge(nd, 1) >= 0 {
            mut t = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
            mut t0 = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8)
            if code_is_slice(t0) == 0 || ty_of(t0) != t {
                mut r = error_at(__mem_load(nd + 16), str_join(__mem_load(nd), " gives a slice of the values it reads, [T] of T"), 0)
                mut r = err_puts("  it reads ")
                mut r = err_puts(ty_name(t))
                mut r = err_puts(", and its edge carries ")
                mut r = err_puts(ty_name(t0))
                mut r = err_newline()
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// A function of a part with two edges to read, a: with a struct or a slice
// on an edge, it is the name of a function or a closure; a parameter of a
// closure that names no type gets t1, the second one t2.
fn gp_part_fn_done(nd: i64, kind: i64, a: i64, t1: i64, t2: i64) (r: i64)
{
    let p: i64 = 0
    let par: i64 = 0
    mut r = 0
    if a > 0 {
        if __mem_load(g_ast_kind + a * 8) != ND_CLOSURE && gp_named_fn(a) == 0 {
            if kind < 0 && code_is_wide(t1) > 0 {
                mut r = error_at(__mem_load(nd + 16), "with a struct or a slice on its edge, F of by F is the name of a function or a closure", __mem_load(nd))
            } else if kind >= 0 && (gp_part_wide(nd) == 1 || code_is_wide(t1) + code_is_wide(t2) > 0) {
                mut r = error_at(__mem_load(nd + 16), "with a struct or a slice on its edges, F is the name of a function or a closure", gp_part_form(kind))
            }
        }
        if __mem_load(g_ast_kind + a * 8) == ND_CLOSURE {
            mut p = __mem_load(g_ast_a + a * 8)
            if p > 0 {
                mut par = __mem_load(g_ast_a + p * 8)
                if __mem_load(g_ast_a + par * 8) == 0 { __mem_store(g_ast_a + par * 8, t1) }
                mut p = __mem_load(g_ast_b + p * 8)
            }
            if p > 0 && t2 != 0 {
                mut par = __mem_load(g_ast_a + p * 8)
                if __mem_load(g_ast_a + par * 8) == 0 { __mem_store(g_ast_a + par * 8, t2) }
            }
        }
    }
}

// The closure of the call c for the node nd, which takes over the
// variables in the list fr.
fn gp_closure_of(nd: i64, c: i64, fr: i64) (r: i64)
{
    let x: i64 = 0
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    mut x = emit_node(ND_CLOSURE_INFO, 0, 0, fr, 0)
    mut r = emit_node(ND_CLOSURE, 0, 0, c, x)
    __mem_store(g_ast_line + r * 8, __mem_load(nd + 16))
    mut r = r + 0
}

// --- nodes whose values are structs or slices ---

// The name of a variable of a graph as the text for gp_text has it: a
// name of the compiler, graph.X, is written graph__X there.
fn gp_tname(name: string) (r: string)
{
    mut r = name
    if uri_starts_with(name, "graph.") == 1 { mut r = str_join("graph__", name + 6) }
}

// The expression that the text says, as a syntax tree.  The text is alang
// on one line.  A name in it that begins with graph__ becomes a name of
// the compiler, graph.NAME, which no program can write, and every node
// gets the place line.
fn gp_text(text: string, line: i64) (r: i64)
{
    let src: i64 = 0
    let size: i64 = 0
    let pos: i64 = 0
    let tok: i64 = 0
    let l1: i64 = 0
    let l2: i64 = 0
    let sp: i64 = 0
    let start: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    mut src = g_src
    mut size = g_size
    mut pos = g_pos
    mut tok = g_tok_idx
    mut l1 = g_line
    mut l2 = g_tok_start_line
    mut sp = g_tok_start_pos
    mut start = g_tok_count
    mut g_src = text + 0
    mut g_size = 0
    while __byte_load(text, g_size) != 0 { mut g_size = g_size + 1 }
    mut g_pos = 0
    mut r = lex()
    mut i = start
    while i < g_tok_count {
        __mem_store(g_tok_line + i * 8, line)
        if __mem_load(g_tok_type + i * 8) == TK_IDENT {
            mut v = __mem_load(g_tok_val + i * 8)
            if uri_starts_with(v, "graph__") == 1 {
                mut v = str_join("graph.", v + 7) + 0
                __mem_store(g_tok_val + i * 8, v)
            }
        }
        mut i = i + 1
    }
    mut g_tok_idx = start
    // the text is the compiler's, which calls builtins (builtin_warn)
    let warned: i64 = 0
    mut warned = g_bi_warned
    mut g_bi_warned = 1
    mut v = parse_expr()
    mut g_bi_warned = warned
    mut g_src = src
    mut g_size = size
    mut g_pos = pos
    mut g_tok_idx = tok
    mut g_line = l1
    mut g_tok_start_line = l2
    mut g_tok_start_pos = sp
    mut r = v
}

// Among the nodes from n0 on: the parameters, results and lets with this
// name get the type t; and the let with this name gets the value x.
fn gp_ty_put(n0: i64, name: string, t: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    mut i = n0
    while i < g_ast_count {
        mut k = __mem_load(g_ast_kind + i * 8)
        if k == ND_PARAM || k == ND_LET {
            if my_str_eq(__mem_load(g_ast_val + i * 8), name) == 1 { __mem_store(g_ast_a + i * 8, t) }
        }
        mut i = i + 1
    }
    mut r = 0
}
fn gp_let_put(n0: i64, name: string, x: i64) (r: i64)
{
    let i: i64 = 0
    mut i = n0
    while i < g_ast_count {
        if __mem_load(g_ast_kind + i * 8) == ND_LET {
            if my_str_eq(__mem_load(g_ast_val + i * 8), name) == 1 { __mem_store(g_ast_b + i * 8, x) }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The type *t.
fn gp_ptr_type(t: i64) (r: i64)
{
    mut r = ty_make(TYK_PTR, t, str_join("*", ty_name(t)))
}

// The closure that makes the coroutine of a copy of node i, whose
// function takes or gives a struct or a slice.  Such a value goes through
// its edge as the address of a copy on the heap, and the parts of the
// library hand that word on.  So the compiler writes a closure around the
// function, which takes the words and gives one; here for map(F) with a
// struct on both edges:
//   || (graph.r: i64) {
//       let graph.f = F                             when F is a closure
//       mut graph.r = graph_part(3, graph.nI,
//           |graph.v: *A| (graph.o: *B) {
//               let graph.t = *graph.v   free(graph.v)
//               mut graph.o = __heap_alloc(BYTES)
//               mut *graph.o = graph.f(graph.t)
//           }, 0)
//   }
// filter, split and route(F) hand the value on, so their closure only
// looks at it: |graph.v: *A| F(*graph.v).  reduce keeps what it has in a
// copy of its own, which FIRST fills.  kind is that of the part, and 12
// for a function at the end of a chain (graph_each).  fname is the
// function of the program, or 0 when F is the closure fc; first is FIRST
// of reduce; tin and tout are the types of the edges.  The closure is
// written as text and read by the parser; then come the types, F and
// FIRST.
fn gp_wide_closure(i: i64, kind: i64, fname: string, fc: i64, first: i64, tin: i64, tout: i64) (r: i64)
{
    let nd: i64 = 0
    let line: i64 = 0
    let win: i64 = 0
    let wout: i64 = 0
    let call: string = 0
    let pre: string = 0
    let val: string = 0
    let bytes: string = 0
    let t: string = 0
    let head: string = 0
    let xarg: string = 0
    let n0: i64 = 0
    let tv: i64 = 0
    let to: i64 = 0
    let extra: i64 = 0
    let list: i64 = 0
    let q: i64 = 0
    let c: i64 = 0
    let p: i64 = 0
    mut nd = g_gp_node + i * 96
    mut line = __mem_load(nd + 16)
    mut win = code_is_wide(tin)
    mut wout = code_is_wide(tout)
    mut call = "graph__f"
    if fname != 0 { mut call = fname }
    mut pre = ""
    mut val = "graph__v"
    if win > 0 {
        mut pre = "let graph__t = *graph__v free(graph__v) "
        mut val = "graph__t"
    }
    mut bytes = int_text(type_words(tout) * 8)
    // the closure around the function
    if kind == PART_FILTER || kind == PART_SPLIT || kind == PART_ROUTE {
        mut t = str_join("|graph__v| ", call)
        mut t = str_join(t, "(*graph__v)")
    }
    if kind == PART_MAP {
        mut t = str_join("|graph__v| (graph__o: i64) { ", pre)
        if wout > 0 {
            mut t = str_join(t, "mut graph__o = __heap_alloc(")
            mut t = str_join(t, bytes)
            mut t = str_join(t, ") mut *graph__o = ")
        } else {
            mut t = str_join(t, "mut graph__o = ")
        }
        mut t = str_join(t, call)
        mut t = str_join(t, "(")
        mut t = str_join(t, val)
        mut t = str_join(t, ") }")
    }
    if gp_fold(kind) == 1 {
        mut t = str_join("|graph__v, graph__a| (graph__o: i64) { ", pre)
        if wout > 0 {
            mut t = str_join(t, "mut *graph__a = ")
        } else {
            mut t = str_join(t, "mut graph__o = ")
        }
        mut t = str_join(t, call)
        mut t = str_join(t, "(")
        mut t = str_join(t, val)
        if wout > 0 {
            mut t = str_join(t, ", *graph__a) mut graph__o = graph__a }")
        } else {
            mut t = str_join(t, ", graph__a) }")
        }
    }
    if kind == PART_EACH {
        mut t = str_join("|graph__v| (graph__o: i64) { ", pre)
        mut t = str_join(t, call)
        mut t = str_join(t, "(")
        mut t = str_join(t, val)
        mut t = str_join(t, ") mut graph__o = 0 }")
    }
    // the closure of the node
    if kind == PART_EACH {
        mut head = str_join("|| __coro_create(graph_each, graph_reads(", gp_tname(gp_edge_var(gp_first_edge(nd, 0))))
        mut head = str_join(head, "), ")
        mut t = str_join(head, t)
        mut t = str_join(t, ")")
    } else {
        mut head = "|| (graph__r: i64) { "
        if fname == 0 { mut head = str_join(head, "let graph__f = graph__F ") }
        mut xarg = "0"
        if gp_fold(kind) == 1 {
            mut head = str_join(head, "let graph__x = graph__X ")
            mut xarg = "i64(graph__x)"
            if gp_whole(tout) == 1 { mut xarg = "graph__x" }
            if tout == TY_F64 || tout == TY_F32 { mut xarg = "__f64_bits(f64(graph__x))" }
            if wout > 0 {
                mut head = str_join(head, "let graph__b: i64 = __heap_alloc(")
                mut head = str_join(head, bytes)
                mut head = str_join(head, ") mut *graph__b = graph__x ")
                mut xarg = "i64(graph__b)"
            }
        }
        mut head = str_join(head, "mut graph__r = graph_part(")
        mut head = str_join(head, int_text(kind))
        mut head = str_join(head, ", ")
        mut head = str_join(head, gp_tname(gp_node_var(i)))
        mut head = str_join(head, ", ")
        mut t = str_join(head, t)
        mut t = str_join(t, ", ")
        mut t = str_join(t, xarg)
        mut t = str_join(t, ") }")
    }
    mut n0 = g_ast_count
    mut r = gp_text(t, line)
    // the types: a struct comes and goes as its address
    mut tv = tin
    if win > 0 { mut tv = gp_ptr_type(tin) }
    mut to = tout
    if wout > 0 { mut to = gp_ptr_type(tout) }
    mut c = gp_ty_put(n0, "graph.v", tv)
    if kind == PART_MAP || gp_fold(kind) == 1 { mut c = gp_ty_put(n0, "graph.o", to) }
    if gp_fold(kind) == 1 {
        mut c = gp_ty_put(n0, "graph.a", to)
        if wout > 0 { mut c = gp_ty_put(n0, "graph.b", to) }
        mut c = gp_let_put(n0, "graph.x", first)
    }
    if fname == 0 { mut c = gp_let_put(n0, "graph.f", fc) }
    // the closure also takes over what F and FIRST use
    mut extra = __mem_load(g_ast_c + r * 8)
    mut list = __mem_load(g_ast_b + extra * 8)
    mut q = __mem_load(nd + 64)
    while q > 0 {
        mut list = gp_free_add(list, __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8))
        mut q = __mem_load(g_ast_b + q * 8)
    }
    __mem_store(g_ast_b + extra * 8, list)
    // what the closure F gives is compared with the part (gp_ck_part)
    if fname == 0 && kind != PART_EACH {
        mut c = n0
        mut q = 0
        while c < g_ast_count {
            if __mem_load(g_ast_kind + c * 8) == ND_CALL {
                if my_str_eq(__mem_load(g_ast_val + c * 8), "graph_part") == 1 { mut q = c }
            }
            mut c = c + 1
        }
        mut c = gp_pck_add(q, fc, kind, tin, tout, line)
    }
    mut r = r + 0
}

// One more closure of a part for gp_ck_part: the call of graph_part, the
// closure, the kind of the part, the types of the edges, the line.
fn gp_pck_add(c: i64, clo: i64, kind: i64, tin: i64, tout: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    if g_gp_pcks >= g_gp_pck_cap {
        if g_gp_pck_cap == 0 {
            mut g_gp_pck_cap = 256
            mut g_gp_pck = malloc(256 * 48)
        } else {
            mut g_gp_pck = grow_table(g_gp_pck, g_gp_pck_cap * 48)
            mut g_gp_pck_cap = g_gp_pck_cap * 2
        }
    }
    mut p = g_gp_pck + g_gp_pcks * 48
    __mem_store(p, c)
    __mem_store(p + 8, clo)
    __mem_store(p + 16, kind)
    __mem_store(p + 24, tin)
    __mem_store(p + 32, tout)
    __mem_store(p + 40, line)
    mut g_gp_pcks = g_gp_pcks + 1
    mut r = 0
}

// The closure that makes the coroutine of a copy of the node number i,
// a part of the library:
//   || graph_io(KIND, graph.nI, URI)         a source or a sink
//   || graph_part(KIND, graph.nI, F, FIRST)  the others, with 0 for what
//                                            they do not have
// FIRST goes as the word that an edge carries for it.  The closure of a
// part is noted for gp_ck_part.
fn gp_part_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let kind: i64 = 0
    let nv: string = 0
    let fr: i64 = 0
    let args: i64 = 0
    let a0: i64 = 0
    let a1: i64 = 0
    let c: i64 = 0
    let tin: i64 = 0
    let tout: i64 = 0
    let p: i64 = 0
    mut nd = g_gp_node + i * 96
    mut kind = __mem_load(nd + 80)
    mut nv = gp_node_var(i)
    mut fr = gp_free_add(__mem_load(nd + 64), nv)
    mut args = __mem_load(nd + 32)
    if args > 0 {
        mut a0 = __mem_load(g_ast_a + args * 8)
        if __mem_load(g_ast_b + args * 8) > 0 { mut a1 = __mem_load(g_ast_a + __mem_load(g_ast_b + args * 8) * 8) }
    }
    if gp_first_edge(nd, 0) >= 0 { mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8) }
    if gp_first_edge(nd, 1) >= 0 { mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8) }
    if kind == PART_MAP || kind == PART_FILTER || gp_fold(kind) == 1 || kind == PART_SPLIT || kind == PART_ROUTE {
        if code_is_wide(tin) + code_is_wide(tout) > 0 { mut p = 1 }
    }
    // delay(V): V is the first value of the edge it writes, and the node
    // passes on what it reads
    if kind == PART_DELAY {
        mut c = emit_stmtlist(a0, 0)
        mut c = gp_write_first(gp_first_edge(nd, 1), tout, c, __mem_load(nd + 16))
        mut a0 = 0
    }
    if kind >= PART_ZIP {
        mut r = gp_new_closure(i)
    } else if p == 1 {
        mut p = 0
        if __mem_load(g_ast_kind + a0 * 8) != ND_CLOSURE { mut p = __mem_load(g_ast_val + a0 * 8) }
        mut r = gp_wide_closure(i, kind, p, a0, a1, tin, tout)
    } else {
    if kind <= PART_SINK {
        mut c = emit_call("graph_io", gp_args(emit_int(kind), emit_ident(nv), a0))
    } else {
        if a0 == 0 { mut a0 = emit_int(0) }
        if a1 == 0 {
            mut a1 = emit_int(0)
        } else {
            if tout == TY_F64 || tout == TY_F32 {
                mut a1 = emit_call("f64", gp_args(a1, 0, 0))
                __mem_store(g_ast_line + a1 * 8, __mem_load(nd + 16))
                mut a1 = emit_call("__f64_bits", gp_args(a1, 0, 0))
            }
            if tout == TY_MSG { mut a1 = emit_call("i64", gp_args(a1, 0, 0)) }
            __mem_store(g_ast_line + a1 * 8, __mem_load(nd + 16))
        }
        mut c = emit_stmtlist(emit_int(kind), gp_args(emit_ident(nv), a0, a1))
        mut c = emit_call("graph_part", c)
        if __mem_load(g_ast_kind + a0 * 8) == ND_CLOSURE {
            mut p = gp_pck_add(c, a0, kind, tin, tout, __mem_load(nd + 16))
        }
    }
    mut r = gp_closure_of(nd, c, fr)
    }
}

// What a message about the let name says, which may be one that the
// compiler wrote for an argument of a part (gp_new_closure).
fn gp_let_name(name: i64) (r: i64)
{
    mut r = name
    if my_str_eq(name, "graph.value") == 1 { mut r = "VALUE of timeout(MS, VALUE)" + 0 }
    if my_str_eq(name, "graph.ms") == 1 { mut r = "MS or N of the part, a whole number" + 0 }
    if my_str_eq(name, "graph.n") == 1 { mut r = "N of join(KA, KB, N, F)" + 0 }
}

// The text of a function of a part (gp_new_closure) for the argument a:
// the name of a function of the program, or the variable var, which a let
// of the closure gives the closure a.
fn gp_fn_text(a: i64, var: string) (r: string)
{
    mut r = var
    if gp_named_fn(a) != 0 { mut r = __mem_load(g_ast_val + a * 8) }
}

// The text of a value of the type t for an argument of graph_part3: as an
// edge carries it (gp_wide_closure).
fn gp_word_text(name: string, t: i64) (r: string)
{
    mut r = str_join(str_join("i64(", name), ")")
    if gp_whole(t) == 1 { mut r = name }
    if t == TY_F64 || t == TY_F32 { mut r = str_join(str_join("__f64_bits(f64(", name), "))") }
}

// The closure that makes the coroutine of a copy of node i, one of the
// parts from zip on, written as text as gp_wide_closure does:
//   || (graph.r: i64) {
//       let graph.f = F  let graph.ka = KA  let graph.kb = KB
//       let graph.n: i64 = N  let graph.m: i64 = MS  let graph.x = V
//       mut graph.r = graph_part3(KIND, graph.nI, F, X, Y, Z)
//   }
// with the lets that the part has.  F of zip, combine_latest and join gets
// the words of the edges: with a struct or a slice on an edge it is a
// closure around F, |graph.v: *A, graph.w: B| (graph.o: *C) { ... }, which
// for zip gives the structs that it reads back (combine_latest and join
// keep them).  X is KA of join and MS or N of the others, Y is KB of join,
// the bytes of an element of the slice of window and window_ms, and V of
// timeout, Z is N of join, and 1 for a window of f32.
fn gp_new_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let kind: i64 = 0
    let line: i64 = 0
    let args: i64 = 0
    let t: string = 0
    let fx: string = 0
    let xx: string = "0"
    let yx: string = "0"
    let zx: string = "0"
    let call: string = 0
    let pre: string = 0
    let va: string = 0
    let vb: string = 0
    let fa: i64 = 0
    let t0: i64 = 0
    let t1: i64 = 0
    let tout: i64 = 0
    let w0: i64 = 0
    let w1: i64 = 0
    let wo: i64 = 0
    let n0: i64 = 0
    let c: i64 = 0
    let q: i64 = 0
    let extra: i64 = 0
    let list: i64 = 0
    mut nd = g_gp_node + i * 96
    mut kind = __mem_load(nd + 80)
    mut line = __mem_load(nd + 16)
    mut args = __mem_load(nd + 32)
    if gp_first_edge(nd, 0) >= 0 { mut t0 = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8) }
    if gp_second_edge(nd) >= 0 { mut t1 = __mem_load(g_gp_edge + gp_second_edge(nd) * 48 + 8) }
    if gp_first_edge(nd, 1) >= 0 { mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8) }
    mut w0 = code_is_wide(t0)
    mut w1 = code_is_wide(t1)
    mut wo = code_is_wide(tout)
    mut t = "|| (graph__r: i64) { "
    mut fx = "0"
    if gp_pair(kind) == 1 {
        mut fa = __mem_load(g_ast_a + args * 8)
        if kind == PART_JOIN {
            mut fa = gp_arg(args, 3)
            if gp_named_fn(gp_arg(args, 0)) == 0 { mut t = str_join(t, "let graph__ka = graph__KA ") }
            if gp_named_fn(gp_arg(args, 1)) == 0 { mut t = str_join(t, "let graph__kb = graph__KB ") }
            mut t = str_join(t, "let graph__n: i64 = graph__N ")
            mut xx = gp_fn_text(gp_arg(args, 0), "graph__ka")
            if w0 > 0 { mut xx = str_join(str_join("|graph__p| ", xx), "(*graph__p)") }
            mut yx = gp_fn_text(gp_arg(args, 1), "graph__kb")
            if w1 > 0 { mut yx = str_join(str_join("|graph__q| ", yx), "(*graph__q)") }
            mut zx = "graph__n"
        }
        if gp_named_fn(fa) == 0 { mut t = str_join(t, "let graph__f = graph__F ") }
        mut call = gp_fn_text(fa, "graph__f")
        mut fx = call
        if w0 + w1 + wo > 0 {
            // the closure around F
            mut pre = ""
            mut va = "graph__v"
            mut vb = "graph__w"
            if w0 > 0 {
                mut pre = "let graph__t = *graph__v "
                if kind == PART_ZIP { mut pre = str_join(pre, "free(graph__v) ") }
                mut va = "graph__t"
            }
            if w1 > 0 {
                mut pre = str_join(pre, "let graph__u = *graph__w ")
                if kind == PART_ZIP { mut pre = str_join(pre, "free(graph__w) ") }
                mut vb = "graph__u"
            }
            mut fx = str_join("|graph__v, graph__w| (graph__o: i64) { ", pre)
            if wo > 0 {
                mut fx = str_join(fx, "mut graph__o = __heap_alloc(")
                mut fx = str_join(fx, int_text(type_words(tout) * 8))
                mut fx = str_join(fx, ") mut *graph__o = ")
            } else {
                mut fx = str_join(fx, "mut graph__o = ")
            }
            mut fx = str_join(str_join(str_join(fx, call), "("), va)
            mut fx = str_join(str_join(str_join(fx, ", "), vb), ") }")
        }
    } else {
        mut t = str_join(t, "let graph__ms: i64 = graph__M ")
        mut xx = "graph__ms"
        if gp_windows(kind) == 1 {
            mut yx = int_text(slice_elem_size(tout))
            if t0 == TY_F32 { mut zx = "1" }
        }
        if kind == PART_TIMEOUT {
            mut t = str_join(t, "let graph__value = graph__X ")
            if w0 > 0 {
                mut t = str_join(t, "let graph__b: i64 = __heap_alloc(")
                mut t = str_join(t, int_text(type_words(t0) * 8))
                mut t = str_join(t, ") mut *graph__b = graph__value ")
                mut yx = "i64(graph__b)"
            } else {
                mut yx = gp_word_text("graph__value", t0)
            }
        }
    }
    mut t = str_join(t, "mut graph__r = graph_part3(")
    mut t = str_join(str_join(t, int_text(kind)), ", ")
    mut t = str_join(str_join(t, gp_tname(gp_node_var(i))), ", ")
    mut t = str_join(str_join(t, fx), ", ")
    mut t = str_join(str_join(t, xx), ", ")
    mut t = str_join(str_join(t, yx), ", ")
    mut t = str_join(str_join(t, zx), ") }")
    mut n0 = g_ast_count
    mut r = gp_text(t, line)
    // the types: a struct comes and goes as its address
    if w0 > 0 {
        mut c = gp_ty_put(n0, "graph.v", gp_ptr_type(t0))
        mut c = gp_ty_put(n0, "graph.p", gp_ptr_type(t0))
        mut c = gp_ty_put(n0, "graph.b", gp_ptr_type(t0))
    } else {
        mut c = gp_ty_put(n0, "graph.v", t0)
    }
    if w1 > 0 {
        mut c = gp_ty_put(n0, "graph.w", gp_ptr_type(t1))
        mut c = gp_ty_put(n0, "graph.q", gp_ptr_type(t1))
    } else {
        mut c = gp_ty_put(n0, "graph.w", t1)
    }
    if wo > 0 { mut c = gp_ty_put(n0, "graph.o", gp_ptr_type(tout)) } else { mut c = gp_ty_put(n0, "graph.o", tout) }
    if kind == PART_TIMEOUT { mut c = gp_ty_put(n0, "graph.value", t0) }
    // the arguments of the node
    if gp_pair(kind) == 1 {
        mut c = gp_let_put(n0, "graph.f", fa)
        if kind == PART_JOIN {
            mut c = gp_let_put(n0, "graph.ka", gp_arg(args, 0))
            mut c = gp_let_put(n0, "graph.kb", gp_arg(args, 1))
            mut c = gp_let_put(n0, "graph.n", gp_arg(args, 2))
        }
    } else {
        mut c = gp_let_put(n0, "graph.ms", gp_arg(args, 0))
        if kind == PART_TIMEOUT { mut c = gp_let_put(n0, "graph.value", gp_arg(args, 1)) }
    }
    // the closure also takes over what the arguments use
    mut extra = __mem_load(g_ast_c + r * 8)
    mut list = __mem_load(g_ast_b + extra * 8)
    mut q = __mem_load(nd + 64)
    while q > 0 {
        mut list = gp_free_add(list, __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8))
        mut q = __mem_load(g_ast_b + q * 8)
    }
    __mem_store(g_ast_b + extra * 8, list)
    // what the closures give is compared with the part (gp_ck_part)
    if gp_pair(kind) == 1 {
        mut c = n0
        mut q = 0
        while c < g_ast_count {
            if __mem_load(g_ast_kind + c * 8) == ND_CALL {
                if my_str_eq(__mem_load(g_ast_val + c * 8), "graph_part3") == 1 { mut q = c }
            }
            mut c = c + 1
        }
        if __mem_load(g_ast_kind + fa * 8) == ND_CLOSURE { mut c = gp_pck_add(q, fa, kind, t0, tout, line) }
        if kind == PART_JOIN {
            if __mem_load(g_ast_kind + gp_arg(args, 0) * 8) == ND_CLOSURE { mut c = gp_pck_add(q, gp_arg(args, 0), 0 - 1, t0, 0, line) }
            if __mem_load(g_ast_kind + gp_arg(args, 1) * 8) == ND_CLOSURE { mut c = gp_pck_add(q, gp_arg(args, 1), 0 - 1, t1, 0, line) }
        }
    }
    mut r = r + 0
}

// The types of Ok and Err of t when it is a Result<T, E> (the enum of the
// prelude): 1, with T in g_gp_rok and E in g_gp_rerr (TY_I64 for a variant
// without a value); 0 for another type.
let g_gp_rok: i64 = 0
let g_gp_rerr: i64 = 0
fn gp_result_types(t: i64) (r: i64)
{
    let en: i64 = 0
    mut r = 0
    // an enum, or Result<A, B> of the generic enum, which ck_program
    // copies for its types later
    mut en = ck_try_enum(t)
    if en > 0 {
        if ck_try_shape(en) == 1 {
            mut r = 1
            mut g_gp_rok = TY_I64
            mut g_gp_rerr = TY_I64
            if __mem_load(g_enum_has_arg + g_try_ok * 8) != 0 { mut g_gp_rok = ck_try_value(en, g_try_ok, g_try_args) }
            if __mem_load(g_enum_has_arg + g_try_fail * 8) != 0 { mut g_gp_rerr = ck_try_value(en, g_try_fail, g_try_args) }
        }
    }
}

// The closure that makes the coroutine of a copy of node i, a function
// that gives Result<T, E> and writes two edges: the part with the kind
// PART_RESULTS of the library, whose F gives a word for the edge and the
// number of the edge in a box of 16 bytes (graph_which):
//   || (graph.r: i64) { mut graph.r = graph_part(23, graph.nI,
//       |graph.v: A| (graph.o: i64) {
//           let graph.x = NAME(graph.v)
//           mut graph.o = 0
//           match graph.x {
//               Ok(graph.a) => { mut graph.o = graph_which(0, WORD) },
//               Err(graph.b) => { mut graph.o = graph_which(1, WORD) },
//           }
//       }, 0) }
// where WORD is the payload as its edge carries it: a struct or a slice
// as the address of a copy on the heap (graph.c and graph.d).
fn gp_result_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let tin: i64 = 0
    let res: i64 = 0
    let t: string = 0
    let w: string = 0
    let n0: i64 = 0
    let c: i64 = 0
    mut nd = g_gp_node + i * 96
    mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
    mut res = gp_type_1(__mem_load(g_ast_b + gp_function(__mem_load(nd)) * 8))
    mut c = gp_result_types(res)
    mut t = "|| (graph__r: i64) { mut graph__r = graph_part(23, "
    mut t = str_join(str_join(t, gp_tname(gp_node_var(i))), ", |graph__v| (graph__o: i64) { ")
    if code_is_wide(tin) > 0 {
        mut t = str_join(t, "let graph__t = *graph__v free(graph__v) let graph__x = ")
        mut t = str_join(str_join(t, __mem_load(nd)), "(graph__t) ")
    } else {
        mut t = str_join(t, "let graph__x = ")
        mut t = str_join(str_join(t, __mem_load(nd)), "(graph__v) ")
    }
    mut t = str_join(t, "mut graph__o = 0 match graph__x { Ok(graph__a) => { ")
    if code_is_wide(g_gp_rok) > 0 {
        mut t = str_join(str_join(t, "let graph__c: i64 = __heap_alloc("), int_text(type_words(g_gp_rok) * 8))
        mut t = str_join(t, ") mut *graph__c = graph__a mut graph__o = graph_which(0, i64(graph__c)) }, ")
    } else {
        mut w = gp_word_text("graph__a", g_gp_rok)
        mut t = str_join(str_join(str_join(t, "mut graph__o = graph_which(0, "), w), ") }, ")
    }
    mut t = str_join(t, "Err(graph__b) => { ")
    if code_is_wide(g_gp_rerr) > 0 {
        mut t = str_join(str_join(t, "let graph__d: i64 = __heap_alloc("), int_text(type_words(g_gp_rerr) * 8))
        mut t = str_join(t, ") mut *graph__d = graph__b mut graph__o = graph_which(1, i64(graph__d)) }, ")
    } else {
        mut w = gp_word_text("graph__b", g_gp_rerr)
        mut t = str_join(str_join(str_join(t, "mut graph__o = graph_which(1, "), w), ") }, ")
    }
    mut t = str_join(t, "} }, 0) }")
    mut n0 = g_ast_count
    mut r = gp_text(t, __mem_load(nd + 16))
    if code_is_wide(tin) > 0 { mut c = gp_ty_put(n0, "graph.v", gp_ptr_type(tin)) } else { mut c = gp_ty_put(n0, "graph.v", tin) }
    mut c = gp_ty_put(n0, "graph.x", res)
    if code_is_wide(g_gp_rok) > 0 { mut c = gp_ty_put(n0, "graph.c", gp_ptr_type(g_gp_rok)) }
    if code_is_wide(g_gp_rerr) > 0 { mut c = gp_ty_put(n0, "graph.d", gp_ptr_type(g_gp_rerr)) }
    mut r = r + 0
}

// The closure that makes the coroutine of a copy of node i, a function of
// one value that gives one: the part map with that function,
// || graph_part(3, graph.nI, NAME, 0).
fn gp_fn_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let nv: string = 0
    let fr: i64 = 0
    let c: i64 = 0
    let tin: i64 = 0
    let tout: i64 = 0
    mut nd = g_gp_node + i * 96
    mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
    mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8)
    if gp_port_count(__mem_load(nd + 48)) == 2 {
        mut r = gp_result_closure(i)
    } else if code_is_wide(tin) + code_is_wide(tout) > 0 {
        mut r = gp_wide_closure(i, PART_MAP, __mem_load(nd), 0, 0, tin, tout)
    } else {
        mut nv = gp_node_var(i)
        mut fr = gp_free_add(__mem_load(nd + 64), nv)
        mut c = emit_stmtlist(emit_int(3), gp_args(emit_ident(nv), emit_ident(__mem_load(nd)), emit_int(0)))
        mut c = emit_call("graph_part", c)
        __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
        mut r = gp_closure_of(nd, c, fr)
    }
}

// When the types are known (ck_call): c is a call of graph_part.  What
// the closure of a part gives must fit the part: map and reduce give a
// value for the edge they write, filter and split say yes or no, route
// gives the number of an edge.
fn gp_ck_part(c: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    let kind: i64 = 0
    let t: i64 = 0
    let want: i64 = 0
    let ok: i64 = 0
    mut r = 0
    while i < g_gp_pcks {
        mut p = g_gp_pck + i * 48
        if __mem_load(p) == c {
            mut kind = __mem_load(p + 16)
            mut want = __mem_load(p + 32)
            mut t = ty_at(__mem_load(g_ast_c + __mem_load(p + 8) * 8))
            mut ok = 0
            if t < 0 { mut t = TY_ANY }
            if t == TY_ANY { mut ok = 1 }
            if kind == PART_MAP || gp_fold(kind) == 1 || gp_pair(kind) == 1 {
                if t == want { mut ok = 1 }
                if gp_whole(t) == 1 && gp_whole(want) == 1 { mut ok = 1 }
                if t == TY_FLOAT && (want == TY_F64 || want == TY_F32) { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), str_join(str_join("the closure of ", gp_part_form(kind)), " gives a value for the edge that the part writes"), 0)
                    mut r = err_puts("  the closure gives ")
                    mut r = err_puts(ty_name(t))
                    mut r = err_puts(", and the edge carries ")
                    mut r = err_puts(ty_name(want))
                    mut r = err_newline()
                }
            }
            if kind == PART_FILTER || kind == PART_SPLIT {
                if gp_whole(t) > 0 { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), str_join(str_join("the closure of ", gp_part_form(kind)), " says yes or no: it gives a bool or a whole number, and this one gives"), ty_name(t))
                }
            }
            if kind == PART_ROUTE {
                if gp_whole(t) == 1 { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), "the closure of route(F) gives the number of an edge, a whole number, and this one gives", ty_name(t))
                }
            }
            if kind < 0 {
                // a key of join
                if gp_whole(t) == 1 { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), "the closure of a key gives a whole number, and this one gives", ty_name(t))
                }
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// What a message about an argument of the call of name says in place of
// the name: the compiler wrote the calls of graph_io and graph_part.
fn gp_ck_name(name: i64) (r: i64)
{
    mut r = name
    if g_gp_graphs > 0 {
        if my_str_eq(name, "graph_io") == 1 { mut r = "the place of a source or a sink" + 0 }
        if my_str_eq(name, "graph_part") == 1 { mut r = "an argument of a part of a graph" + 0 }
        if my_str_eq(name, "graph_part3") == 1 { mut r = "an argument of a part of a graph" + 0 }
    }
}

// The type chan<t>.
fn gp_chan_type(t: i64) (r: i64)
{
    mut r = ty_make(TYK_CHAN, t, ty_join("chan", t))
}

// One more item behind the list whose first and last items are at address
// l: the list is l[0].
fn gp_list_add(l: i64, x: i64) (r: i64)
{
    let w: i64 = 0
    mut w = emit_stmtlist(x, 0)
    if __mem_load(l) == 0 {
        __mem_store(l, w)
    } else {
        __mem_store(g_ast_b + __mem_load(l + 8) * 8, w)
    }
    __mem_store(l + 8, w)
    mut r = 0
}

// The coroutine of the route number rt as a node, which the compiler
// writes: its name.  With many 0 the node writes one edge, with many 1 one
// for each arm.
//   coro NAME.node(graph.from: chan<T>, graph.to0: chan<R>, ...) {
//       let graph.open: i64 = 1           how many of its edges are read
//       let graph.d0: i64 = 0             1 when nobody reads the edge
//       for p in graph.from {
//           if CONDITION {
//               if graph.d0 == 0 {
//                   if __chan_send_b(graph.to0, HANDLER(p)) != 1 {
//                       mut graph.d0 = 1   mut graph.open = graph.open - 1
//                   }
//               }
//           } else { the next arm }
//           if graph.open == 0 { break }
//       }
//   }
// The conditions are read once more from the tokens of the route, since
// a part of the syntax tree belongs to one function.
fn gp_route_coro(rt: i64, many: i64) (r: string)
{
    let base: i64 = 0
    let conds: i64 = 0
    let hands: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    let e: i64 = 0
    let tin: i64 = 0
    let t: i64 = 0
    let bind: string = 0
    let av: i64 = 0
    let saved: i64 = 0
    let chain: i64 = 0
    let st: i64 = 0
    let c: i64 = 0
    let dead: i64 = 0
    let tok: i64 = 0
    let body: i64 = 0
    let l: i64 = 0
    let nout: i64 = 0
    let tov: string = 0
    let dv: string = 0
    let was: i64 = 0
    mut base = g_route_state + rt * 40
    mut conds = __mem_load(base + 40)
    mut hands = __mem_load(base + 48)
    mut n = __mem_load(base + 64)
    mut r = str_join(__mem_load(base + 32), ".node")
    if many == 1 { mut r = str_join(__mem_load(base + 32), ".arms") }
    if g_gp_rcoro == 0 { mut g_gp_rcoro = malloc(128 * 16) }
    if __mem_load(g_gp_rcoro + rt * 16 + many * 8) == 0 {
        __mem_store(g_gp_rcoro + rt * 16 + many * 8, 1)
        mut nout = 1
        if many == 1 { mut nout = n }
        // the value has the name of the first variable an arm names
        mut tin = TY_I64
        mut j = n - 1
        while j >= 0 {
            mut av = __mem_load(conds + 512 + j * 8)
            if dfvm_route_var(av) == 1 { mut bind = av }
            mut h = __mem_load(hands + j * 8)
            mut f = gp_function(h)
            if f != 0 {
                if gp_type_1(__mem_load(g_ast_a + f * 8)) != 0 { mut tin = gp_type_1(__mem_load(g_ast_a + f * 8)) }
            }
            mut j = j - 1
        }
        if bind == 0 { mut bind = "graph.v" }
        // the arms, from the last one
        mut saved = g_tok_idx
        mut j = n - 1
        while j >= 0 {
            mut h = __mem_load(hands + j * 8)
            mut e = 0
            if many == 1 { mut e = j }
            mut tov = str_join("graph.to", int_text(e))
            mut dv = str_join("graph.d", int_text(e))
            mut c = emit_call(h, gp_args(emit_ident(bind), 0, 0))
            mut c = emit_call("__chan_send_b", gp_args(emit_ident(tov), c, 0))
            mut dead = emit_stmtlist(gp_set("graph.open", emit_binop('-', emit_ident("graph.open"), emit_int(1))), 0)
            mut dead = emit_stmtlist(gp_set(dv, emit_int(1)), dead)
            mut st = emit_if(emit_binop(OP_NE, c, emit_int(1)), dead, 0)
            mut st = emit_if(emit_binop(OP_EQ, emit_ident(dv), emit_int(0)), emit_stmtlist(st, 0), 0)
            mut tok = __mem_load(g_route_tok + rt * 512 + j * 8)
            if tok > 0 {
                mut g_tok_idx = tok
                mut c = parse_expr()
                mut chain = emit_stmtlist(emit_if(c, emit_stmtlist(st, 0), chain), 0)
            } else {
                mut chain = emit_stmtlist(st, 0)
            }
            mut j = j - 1
        }
        mut g_tok_idx = saved
        // the body of the loop: the other names of the value, the arms,
        // and the end when nobody reads any more
        mut l = malloc(16)
        mut j = 0
        while j < n {
            mut av = __mem_load(conds + 512 + j * 8)
            if dfvm_route_var(av) == 1 {
                mut c = 0
                if my_str_eq(av, bind) == 1 { mut c = 1 }
                mut k = 0
                while k < j {
                    if dfvm_route_var(__mem_load(conds + 512 + k * 8)) == 1 {
                        if my_str_eq(__mem_load(conds + 512 + k * 8), av) == 1 { mut c = 1 }
                    }
                    mut k = k + 1
                }
                if c == 0 { mut c = gp_list_add(l, emit_let(av, tin, emit_ident(bind))) }
            }
            mut j = j + 1
        }
        if chain > 0 { mut c = gp_list_add(l, __mem_load(g_ast_a + chain * 8)) }
        mut st = emit_if(emit_binop(OP_EQ, emit_ident("graph.open"), emit_int(0)), emit_stmtlist(emit_break(), 0), 0)
        mut c = gp_list_add(l, st)
        mut body = __mem_load(l)
        // the function: its variables, the loop
        __mem_store(l, 0)
        mut c = gp_list_add(l, emit_let("graph.open", TY_I64, emit_int(nout)))
        mut j = 0
        while j < nout {
            mut c = gp_list_add(l, emit_let(str_join("graph.d", int_text(j)), TY_I64, emit_int(0)))
            mut j = j + 1
        }
        mut c = gp_list_add(l, emit_for_chan(bind, emit_ident("graph.from"), tin, body))
        mut body = __mem_load(l)
        __mem_store(l, 0)
        mut c = gp_list_add(l, emit_param("graph.from", gp_chan_type(tin)))
        mut j = 0
        while j < nout {
            mut t = TY_I64
            mut f = gp_function(__mem_load(hands + j * 8))
            if f != 0 {
                if gp_type_1(__mem_load(g_ast_b + f * 8)) != 0 { mut t = gp_type_1(__mem_load(g_ast_b + f * 8)) }
            }
            mut c = gp_list_add(l, emit_param(str_join("graph.to", int_text(j)), gp_chan_type(t)))
            mut j = j + 1
        }
        mut was = g_is_coro
        mut g_is_coro = 1
        mut f = emit_func(r, __mem_load(l), 0, body)
        mut g_is_coro = was
        if f < g_ast_cap { __mem_store(g_fn_where + f * 8, __mem_load(g_route_where + rt * 8)) }
        mut g_func_list = emit_stmtlist(f, g_func_list)
    }
}

// The node i of the open graph is a graph: the call of its function for
// every copy, between graph_enter and graph_leave.
//   let graph.xI = 0
//   let graph.mI = graph_uses(COPIES)   let graph.cI = 0
//   while graph.cI < graph.mI {
//       graph_enter(NAME, HOST, graph.cI)
//       mut graph.xI = NAME.graph(the edges it reads, writes, the arguments)
//       graph_leave()
//       mut graph.cI = graph.cI + 1
//   }
// and without [COPIES] the three lines in the loop alone.
fn gp_write_use(i: i64) (r: i64)
{
    let nd: i64 = 0
    let host: string = 0
    let name: string = 0
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let c: i64 = 0
    let body: i64 = 0
    let cv: string = 0
    let mv: string = 0
    let xv: string = 0
    mut nd = g_gp_node + i * 96
    mut name = __mem_load(nd)
    mut host = __mem_load(nd + 8)
    if host == 0 { mut host = "" }
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut w = emit_stmtlist(emit_ident(gp_edge_var(__mem_load(g_gp_port + p * 16))), 0)
            if head == 0 {
                mut head = w
            } else {
                __mem_store(g_ast_b + last * 8, w)
            }
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
    mut w = __mem_load(nd + 32)
    if head == 0 {
        mut head = w
    } else {
        __mem_store(g_ast_b + last * 8, w)
    }
    mut c = emit_call(gp_fn_name(name), head)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    mut cv = str_join("graph.c", int_text(i))
    mut mv = str_join("graph.m", int_text(i))
    mut xv = str_join("graph.x", int_text(i))
    mut r = gp_stmt(emit_let(xv, TY_I64, emit_int(0)))
    if __mem_load(nd + 24) == 0 {
        mut r = gp_stmt(emit_call("graph_enter", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_int(0), emit_int(i)))))
        mut r = gp_stmt(gp_set(xv, c))
        mut r = gp_stmt(emit_call("graph_leave", 0))
    } else {
        mut r = gp_stmt(emit_let(mv, TY_I64, emit_call("graph_uses", gp_args(__mem_load(nd + 24), 0, 0))))
        mut r = gp_stmt(emit_let(cv, TY_I64, emit_int(0)))
        mut body = emit_stmtlist(gp_set(cv, emit_binop('+', emit_ident(cv), emit_int(1))), 0)
        mut body = emit_stmtlist(emit_call("graph_leave", 0), body)
        mut body = emit_stmtlist(gp_set(xv, c), body)
        mut body = emit_stmtlist(emit_call("graph_enter", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_ident(cv), emit_int(i)))), body)
        mut r = gp_stmt(emit_while(emit_binop('<', emit_ident(cv), emit_ident(mv)), body))
    }
    mut r = 0
}

// spawn NAME(ARGUMENTS), node i of the open graph, which reads the edge
// of the values and writes the edges out...:
//   let graph.nI: i64 = graph_node(NAME, HOST, 1, I)
//   graph_group(graph.nI)        on a group of hosts
//   graph_in(graph.nI, values)   graph_out(graph.nI, out)
//   graph_made(graph.nI, |graph.v: T| __coro_create(NAME,
//       graph_writes(out), ..., ARGUMENTS, graph.v))
//   graph_spawns(graph.nI, 0, LIMIT)
// lib/graph.al calls the closure for every value.  For a graph NAME the
// closure describes a new copy of it, |graph.v: T| NAME.graph(out, ...,
// ARGUMENTS, graph.v), and the kind is 1.  LIMIT is the number in
// [COPIES], 0 without one.  A struct or a slice comes as the address of
// its copy: graph.v: *T, and NAME gets *graph.v.
fn gp_write_spawn(i: i64) (r: i64)
{
    let nd: i64 = 0
    let host: string = 0
    let name: string = 0
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let p: i64 = 0
    let fr: i64 = 0
    let ev: string = 0
    let kind: i64 = 0
    let tv: i64 = 0
    let v: i64 = 0
    let c: i64 = 0
    let line: i64 = 0
    mut nd = g_gp_node + i * 96
    mut name = __mem_load(nd)
    mut line = __mem_load(nd + 16)
    mut host = __mem_load(nd + 8)
    if host == 0 { mut host = "" }
    mut w = emit_call("graph_node", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_int(1), emit_int(i))))
    mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, w))
    if (__mem_load(nd + 56) & 1) == 1 {
        mut r = gp_stmt(emit_call("graph_group", gp_args(emit_ident(gp_node_var(i)), 0, 0)))
    }
    mut r = gp_port_calls("graph_in", i, __mem_load(nd + 40))
    mut r = gp_port_calls("graph_out", i, __mem_load(nd + 48))
    if __mem_load(nd + 88) > 0 { mut kind = 1 }
    mut fr = __mem_load(nd + 64)
    if kind == 0 {
        mut head = emit_stmtlist(emit_ident(name), 0)
        mut last = head
    }
    mut p = __mem_load(nd + 48)
    while p > 0 {
        mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
        mut fr = gp_free_add(fr, ev)
        if kind == 0 {
            mut w = emit_stmtlist(emit_call("graph_writes", gp_args(emit_ident(ev), 0, 0)), 0)
        } else {
            mut w = emit_stmtlist(emit_ident(ev), 0)
        }
        if head == 0 {
            mut head = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    // the arguments, as new cells of a list: the list of the node stays
    // as it is, for --emit-graph
    mut p = __mem_load(nd + 32)
    while p > 0 {
        mut w = emit_stmtlist(__mem_load(g_ast_a + p * 8), 0)
        if head == 0 {
            mut head = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut tv = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
    if code_is_wide(tv) > 0 {
        mut v = gp_text("*graph__v", line)
        mut tv = gp_ptr_type(tv)
    } else {
        mut v = emit_ident("graph.v")
    }
    mut w = emit_stmtlist(v, 0)
    if head == 0 {
        mut head = w
    } else {
        __mem_store(g_ast_b + last * 8, w)
    }
    if kind == 0 {
        mut c = emit_call("__coro_create", head)
    } else {
        mut c = emit_call(gp_fn_name(name), head)
    }
    __mem_store(g_ast_line + c * 8, line)
    mut w = emit_node(ND_CLOSURE, 1, emit_stmtlist(emit_param("graph.v", tv), 0), c, emit_node(ND_CLOSURE_INFO, 0, 0, fr, 0))
    __mem_store(g_ast_line + w * 8, line)
    mut r = gp_stmt(emit_call("graph_made", gp_args(emit_ident(gp_node_var(i)), w, 0)))
    mut w = __mem_load(nd + 24)
    if w == 0 { mut w = emit_int(0) }
    mut r = gp_stmt(emit_call("graph_spawns", gp_args(emit_ident(gp_node_var(i)), emit_int(kind), w)))
    mut r = 0
}

// The function of the open graph: its lets and edges, which are there,
// then its nodes.
//   fn NAME.graph(PARAMETERS) (graph.r: i64) {
//       let size: i64 = 64
//       let graph.e2: i64 = graph_edge("mid", "i64", size, 0)
//       let graph.n0: i64 = graph_node("square", "", 1)
//       graph_in(graph.n0, from)   graph_out(graph.n0, graph.e2)
//       graph_made(graph.n0, || __coro_create(square, graph_reads(from), graph_writes(graph.e2)))
//       ...
//       mut graph.r = 0
//   }
// A parameter that is an edge has the number of the edge.
fn gp_write() (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let f: i64 = 0
    let host: string = 0
    let copies: i64 = 0
    let params: i64 = 0
    let last: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let w: i64 = 0
    mut r = gp_fuse_plan()
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        if (__mem_load(nd + 56) & 2) == 2 {
            mut r = gp_write_spawn(i)
        }
        if __mem_load(nd + 72) != 0 {
            mut r = gp_write_use(i)
        }
        if gp_fuse_first(i) == 1 {
            // a run of functions, map and filter as one node
            mut r = gp_write_chain(i)
        } else if gp_fuse_prev(i) >= 0 {
            // inside a run: gp_write_chain wrote it
            mut r = 0
        } else if __mem_load(nd + 72) == 0 && (__mem_load(nd + 56) & 2) == 0 {
            mut host = __mem_load(nd + 8)
            if host == 0 { mut host = "" }
            mut copies = __mem_load(nd + 24)
            if copies == 0 { mut copies = emit_int(1) }
            mut f = emit_call("graph_node", emit_stmtlist(emit_str(__mem_load(nd)), gp_args(emit_str(host), copies, emit_int(i))))
            mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, f))
            if __mem_load(nd + 56) == 1 {
                mut r = gp_stmt(emit_call("graph_group", gp_args(emit_ident(gp_node_var(i)), 0, 0)))
            }
            if __mem_load(g_gp_nopt + i * 64) != 0 { mut r = gp_write_order(i) }
            if __mem_load(g_gp_nopt + i * 64 + 16) > FAIL_STOP { mut r = gp_write_policy(i) }
            if __mem_load(g_gp_nopt + i * 64 + 48) == 1 { mut r = gp_write_state(i) }
            mut r = gp_port_calls("graph_in", i, __mem_load(nd + 40))
            mut r = gp_port_calls("graph_out", i, __mem_load(nd + 48))
            mut f = gp_function(__mem_load(nd))
            if __mem_load(nd + 80) == 0 {
                mut w = 0
                if __mem_load(g_ast_kind + f * 8) == ND_CORO { mut w = 1 }
                if w == 0 && __mem_load(nd + 48) != 0 {
                    // a function that gives a value is map(F)
                    mut f = gp_fn_closure(i)
                } else {
                    mut ty = 0
                    if w == 0 {
                        // a function at the end of a chain: what it takes,
                        // and what it gives, which nobody wants
                        mut ty = code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8))
                        mut ty = ty + code_is_wide(gp_type_1(__mem_load(g_ast_b + f * 8)))
                    }
                    if ty > 0 {
                        mut f = gp_wide_closure(i, PART_EACH, __mem_load(nd), 0, 0, __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8), TY_I64)
                    } else if w == 1 && __mem_load(nd + 88) > 0 {
                        mut f = gp_yield_closure(i)
                    } else {
                        mut f = gp_closure(nd, __mem_load(nd), w)
                    }
                }
            } else if __mem_load(nd + 80) == PART_PROGRAM_ROUTE {
                mut w = 0
                if gp_port_count(__mem_load(nd + 48)) != 1 { mut w = 1 }
                mut f = gp_closure(nd, gp_route_coro(__mem_load(nd + 88), w), 1)
            } else {
                mut f = gp_part_closure(i)
            }
            mut r = gp_stmt(emit_call("graph_made", gp_args(emit_ident(gp_node_var(i)), f, 0)))
        }
        mut i = i + 1
    }
    mut r = gp_stmt(gp_set("graph.r", emit_int(0)))
    mut p = g_gp_params
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty == 0 { mut ty = TY_I64 }
        if gp_is_edge(ty) == 1 { mut ty = TY_I64 }
        mut w = emit_stmtlist(emit_param(__mem_load(g_ast_val + par * 8), ty), 0)
        if params == 0 {
            mut params = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut g_is_coro = 0
    mut f = emit_func(gp_fn_name(g_gp_name), params, gp_args(emit_param("graph.r", TY_I64), 0, 0), g_gp_code)
    if f < g_ast_cap { __mem_store(g_fn_where + f * 8, g_gp_where) }
    mut g_func_list = emit_stmtlist(f, g_func_list)
    mut r = 0
}

// --- runs of functions as one node ---
//
// A run of nodes that are functions of one value, map(F) or filter(F),
// each with one copy on the host of the graph, no options, words on its
// edges (no struct, slice or message), where each edge between two of
// them has the one as its only writer and the other as its only reader,
// is one node of the library (PART_CHAIN): it applies the steps in turn to
// each batch of values, so that the values make no hop between them (R7
// of the dataflow recommendations).  The graph of --emit-graph keeps every
// node and says which run it is in ("fused"); the edges between them have
// no channel.  --fuse=0 leaves the nodes as they are.
//   let graph.cI = graph_chain(K)
//   graph_chain_put(graph.cI, 0, KIND, F) ...
//   let graph.nI = graph_node("inc+map+filter", "", 1, I)
//   graph_made(graph.nI, || graph_part3(24, graph.nI, graph.cI, K, 0, 0))

let g_gp_nofuse: i64 = 0    // 1 with --fuse=0

// 1 when node i may be in a run: a function that gives one value, map or
// filter, one copy here, no options, words on its edges.
fn gp_fusable(i: i64) (r: i64)
{
    let nd: i64 = 0
    let k: i64 = 0
    let f: i64 = 0
    let c: i64 = 0
    let a: i64 = 0
    mut r = 0
    mut nd = g_gp_node + i * 96
    mut k = __mem_load(nd + 80)
    if g_gp_nofuse == 0 && __mem_load(nd + 8) == 0 && __mem_load(nd + 56) == 0 && __mem_load(nd + 72) == 0 {
        if gp_port_count(__mem_load(nd + 40)) == 1 && gp_port_count(__mem_load(nd + 48)) == 1 {
            mut r = 1
        }
    }
    mut c = __mem_load(nd + 24)
    if r == 1 && c != 0 {
        mut r = 0
        if __mem_load(g_ast_kind + c * 8) == ND_INT && __mem_load(g_ast_val + c * 8) == 1 { mut r = 1 }
    }
    if r == 1 {
        mut a = 0
        while a < 56 {
            if __mem_load(g_gp_nopt + i * 64 + a) != 0 { mut r = 0 }
            mut a = a + 8
        }
    }
    if r == 1 {
        if code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)) > 0 { mut r = 0 }
        if code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8)) > 0 { mut r = 0 }
        if __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8) == TY_MSG { mut r = 0 }
        if __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8) == TY_MSG { mut r = 0 }
    }
    if r == 1 {
        if k == 0 {
            mut f = gp_function(__mem_load(nd))
            mut r = 0
            if f != 0 {
                if __mem_load(g_ast_kind + f * 8) != ND_CORO && __mem_load(nd + 32) == 0 { mut r = 1 }
            }
        } else if k == PART_MAP || k == PART_FILTER {
            mut r = 0
            if __mem_load(nd + 32) != 0 {
                mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
                if __mem_load(g_ast_kind + a * 8) == ND_CLOSURE || gp_named_fn(a) != 0 { mut r = 1 }
            }
        } else {
            mut r = 0
        }
    }
}

// The node that reads the edge that node i writes, when the two are in one
// run; -1 otherwise.
fn gp_fuse_next(i: i64) (r: i64)
{
    let e: i64 = 0
    let j: i64 = 0
    let ed: i64 = 0
    mut r = 0 - 1
    if gp_fusable(i) == 1 {
        mut e = gp_first_edge(g_gp_node + i * 96, 1)
        mut ed = g_gp_edge + e * 48
        if __mem_load(ed + 24) == 1 && __mem_load(ed + 32) == 1 && __mem_load(ed + 40) != 0 {
            if __mem_load(g_gp_efirst + e * 8) == 0 && __mem_load(g_gp_efull + e * 8) == 0 {
                while j < g_gp_nodes {
                    if j != i && gp_first_edge(g_gp_node + j * 96, 0) == e && gp_fusable(j) == 1 { mut r = j }
                    mut j = j + 1
                }
            }
        }
    }
}

// The runs of the open graph: for each node the next one of its run and
// the one before it, -1 for none (16 bytes each).
let g_gp_fplan: i64 = 0
fn gp_fuse_plan() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    if g_gp_fplan == 0 { mut g_gp_fplan = malloc(1024 * 16 + 16) }
    while i < g_gp_nodes {
        __mem_store(g_gp_fplan + i * 16, 0 - 1)
        __mem_store(g_gp_fplan + i * 16 + 8, 0 - 1)
        mut i = i + 1
    }
    mut i = 0
    while i < g_gp_nodes {
        mut j = gp_fuse_next(i)
        __mem_store(g_gp_fplan + i * 16, j)
        if j >= 0 { __mem_store(g_gp_fplan + j * 16 + 8, i) }
        mut i = i + 1
    }
    mut r = 0
}

// The node before node i in its run, or -1 (gp_fuse_plan).
fn gp_fuse_prev(i: i64) (r: i64)
{
    mut r = __mem_load(g_gp_fplan + i * 16 + 8)
}

// 1 when node i begins a run of two nodes or more (gp_fuse_plan).
fn gp_fuse_first(i: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_gp_fplan + i * 16) >= 0 && __mem_load(g_gp_fplan + i * 16 + 8) < 0 { mut r = 1 }
}

// The run that begins at node i, as one node of the library.
fn gp_write_chain(i: i64) (r: i64)
{
    let j: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let nd: i64 = 0
    let last: i64 = 0
    let name: string = 0
    let cv: string = 0
    let f: i64 = 0
    let c: i64 = 0
    let fr: i64 = 0
    let q: i64 = 0
    mut cv = str_join("graph.c", int_text(i))
    mut j = i
    while j >= 0 {
        mut n = n + 1
        mut last = j
        mut j = __mem_load(g_gp_fplan + j * 16)
    }
    mut c = emit_call("graph_chain", gp_args(emit_int(n), 0, 0))
    mut r = gp_stmt(emit_let(cv, TY_I64, c))
    mut j = i
    while j >= 0 {
        mut nd = g_gp_node + j * 96
        if k == 0 {
            mut name = __mem_load(nd)
        } else {
            mut name = str_join(str_join(name, "+"), __mem_load(nd))
        }
        if __mem_load(nd + 80) == 0 {
            mut f = emit_ident(__mem_load(nd))
            mut c = emit_stmtlist(emit_ident(cv), gp_args(emit_int(k), emit_int(PART_MAP), f))
        } else {
            mut f = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
            mut c = emit_stmtlist(emit_ident(cv), gp_args(emit_int(k), emit_int(__mem_load(nd + 80)), f))
        }
        mut c = emit_call("graph_chain_put", c)
        __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
        // what a closure of map or filter gives is checked (gp_ck_part)
        if __mem_load(nd + 80) != 0 && __mem_load(g_ast_kind + f * 8) == ND_CLOSURE {
            mut q = gp_pck_add(c, f, __mem_load(nd + 80), __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8), __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8), __mem_load(nd + 16))
        }
        mut r = gp_stmt(c)
        mut k = k + 1
        mut j = __mem_load(g_gp_fplan + j * 16)
    }
    mut nd = g_gp_node + i * 96
    mut f = emit_call("graph_node", emit_stmtlist(emit_str(name), gp_args(emit_str(""), emit_int(1), emit_int(i))))
    mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, f))
    mut r = gp_stmt(emit_call("graph_in", gp_args(emit_ident(gp_node_var(i)), emit_ident(gp_edge_var(gp_first_edge(nd, 0))), 0)))
    mut r = gp_stmt(emit_call("graph_out", gp_args(emit_ident(gp_node_var(i)), emit_ident(gp_edge_var(gp_first_edge(g_gp_node + last * 96, 1))), 0)))
    mut c = emit_stmtlist(emit_int(PART_CHAIN), gp_args(emit_ident(gp_node_var(i)), emit_ident(cv), emit_int(n)))
    __mem_store(g_ast_b + __mem_load(g_ast_b + __mem_load(g_ast_b + __mem_load(g_ast_b + c * 8) * 8) * 8) * 8, gp_args(emit_int(0), emit_int(0), 0))
    mut c = emit_call("graph_part3", c)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    mut fr = gp_free_add(__mem_load(nd + 64), gp_node_var(i))
    mut fr = gp_free_add(fr, cv)
    mut r = gp_stmt(emit_call("graph_made", gp_args(emit_ident(gp_node_var(i)), gp_closure_of(nd, c, fr), 0)))
}

// The copies of node i take its values in order or by a key:
//   graph_order(graph.nI, ORDER_KEEP, 0)
//   graph_order(graph.nI, ORDER_BY, |graph.p: *A| F(*graph.p))
// with F of by F around the struct or slice that an edge carries as its
// address (a closure F first goes into a let, graph.byI).
fn gp_write_order(i: i64) (r: i64)
{
    let o: i64 = 0
    let f: i64 = 0
    let t: i64 = 0
    let n0: i64 = 0
    let tx: string = 0
    let v: string = 0
    let c: i64 = 0
    mut o = g_gp_nopt + i * 64
    mut f = emit_int(0)
    if __mem_load(o) == ORDER_BY {
        mut f = __mem_load(g_ast_a + __mem_load(o + 8) * 8)
        mut t = __mem_load(g_gp_edge + gp_first_edge(g_gp_node + i * 96, 0) * 48 + 8)
        if code_is_wide(t) > 0 {
            mut v = gp_fn_text(f, str_join("graph__by", int_text(i)))
            if gp_named_fn(f) == 0 {
                mut r = gp_stmt(emit_let(str_join("graph.by", int_text(i)), 0, f))
            }
            mut tx = str_join(str_join("|graph__p| ", v), "(*graph__p)")
            mut n0 = g_ast_count
            mut f = gp_text(tx, __mem_load(g_gp_node + i * 96 + 16))
            mut c = gp_ty_put(n0, "graph.p", gp_ptr_type(t))
        }
    }
    mut c = emit_call("graph_order", gp_args(emit_ident(gp_node_var(i)), emit_int(__mem_load(o)), f))
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + 16))
    mut r = gp_stmt(c)
    // what a closure F gives is checked: a whole number (gp_ck_part)
    if __mem_load(o) == ORDER_BY {
        mut f = __mem_load(g_ast_a + __mem_load(o + 8) * 8)
        if __mem_load(g_ast_kind + f * 8) == ND_CLOSURE { mut r = gp_pck_add(c, f, 0 - 1, t, 0, __mem_load(g_gp_node + i * 96 + 16)) }
    }
}

// What a failure in node i does (fail: in its brackets):
//   graph_policy(graph.nI, HOW, K, MS, graph.eE)
// with 0 for what the option has not, and -1 for no edge.
fn gp_write_policy(i: i64) (r: i64)
{
    let o: i64 = 0
    let k: i64 = 0
    let ms: i64 = 0
    let e: i64 = 0
    let c: i64 = 0
    mut o = g_gp_nopt + i * 64
    mut k = emit_int(0)
    mut ms = emit_int(0)
    mut e = emit_int(0 - 1)
    if __mem_load(o + 16) == FAIL_RESTART {
        mut k = __mem_load(o + 24)
        mut ms = __mem_load(o + 32)
    }
    if __mem_load(o + 16) == FAIL_EDGE { mut e = emit_ident(gp_edge_var(__mem_load(o + 40))) }
    mut c = emit_stmtlist(emit_ident(gp_node_var(i)), emit_stmtlist(emit_int(__mem_load(o + 16)), gp_args(k, ms, e)))
    mut c = emit_call("graph_policy", c)
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + 16))
    mut r = gp_stmt(c)
}

// A graph whose parameters are all values (none is an edge) is also a
// function of that name, which runs it and gives what graph_run gives
// when the graph has ended:
//   fn NAME(PARAMETERS) (graph.r: i64) {
//       graph_begin(NAME, 0, 0)
//       mut graph.r = NAME.graph(PARAMETERS)
//       mut graph.r = graph_run()
//   }
// So a program with a function main runs a graph from a function.
fn gp_write_call() (r: i64)
{
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let w: i64 = 0
    let params: i64 = 0
    let last: i64 = 0
    let args: i64 = 0
    let alast: i64 = 0
    let ok: i64 = 0
    let body: i64 = 0
    let f: i64 = 0
    mut r = 0
    mut p = g_gp_params
    if p > 0 { mut ok = 1 }
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty == 0 { mut ty = TY_I64 }
        if gp_is_edge(ty) == 1 { mut ok = 0 }
        mut w = emit_stmtlist(emit_param(__mem_load(g_ast_val + par * 8), ty), 0)
        if params == 0 {
            mut params = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut w = emit_stmtlist(emit_ident(__mem_load(g_ast_val + par * 8)), 0)
        if args == 0 {
            mut args = w
        } else {
            __mem_store(g_ast_b + alast * 8, w)
        }
        mut alast = w
        mut p = __mem_load(g_ast_b + p * 8)
    }
    if ok == 1 {
        mut body = emit_stmtlist(gp_set("graph.r", emit_call("graph_run", 0)), 0)
        mut body = emit_stmtlist(gp_set("graph.r", emit_call(gp_fn_name(g_gp_name), args)), body)
        mut body = emit_stmtlist(emit_call("graph_begin", gp_args(emit_str(g_gp_name), emit_int(0), emit_int(0))), body)
        mut g_is_coro = 0
        mut f = emit_func(g_gp_name, params, gp_args(emit_param("graph.r", TY_I64), 0, 0), body)
        if f < g_ast_cap { __mem_store(g_fn_where + f * 8, g_gp_where) }
        mut g_func_list = emit_stmtlist(f, g_func_list)
    }
}

// The number in the name graph.eN of a variable, or -1.
fn gp_edge_of_var(name: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let pre: string = 0
    mut pre = "graph.e"
    mut r = 0
    while i < 7 && r == 0 {
        if __byte_load(name, i) != __byte_load(pre, i) { mut r = 0 - 1 }
        mut i = i + 1
    }
    if r == 0 {
        mut c = __byte_load(name, i)
        if c < '0' || c > '9' { mut r = 0 - 1 }
        while c >= '0' && c <= '9' {
            mut r = r * 10 + c - 48
            mut i = i + 1
            mut c = __byte_load(name, i)
        }
        if c != 0 { mut r = 0 - 1 }
    }
}

// After the whole program is read: check the graphs, write the function
// of each, and the function main that runs the graph of the program:
//   fn main(graph.argc, graph.argv) (graph.r: i64) {
//       graph_begin(NAME, graph.argc, graph.argv)
//       mut graph.r = NAME.graph()
//       mut graph.r = graph_run()
//   }
// That is the graph without parameters that no graph uses as a node.
fn gp_lower() (r: i64)
{
    let g: i64 = 0
    let rec: i64 = 0
    let f: i64 = 0
    let params: i64 = 0
    let body: i64 = 0
    let bad: i64 = 0
    mut r = gp_keep()
    mut bad = g_compile_errors
    if gp_function("graph_run") == 0 {
        mut r = error_at(__mem_load(g_gp_graph + 8), "a graph needs lib/graph.al, which the compiler takes from the folder it runs in or from $ALANG_HOME, and it is in neither (set ALANG_HOME to the alang repository, as ~/.alang/env.sh does)", 0)
    }
    while g < g_gp_graphs {
        mut r = gp_open(g)
        if gp_function(g_gp_name) != 0 {
            mut r = error_at(g_gp_line, "a graph and a function or coroutine of the program have the same name", g_gp_name)
        }
        mut r = gp_check(bad)
        mut g = g + 1
    }
    mut r = gp_keep()
    mut g = 0
    while g < g_gp_graphs {
        if __mem_load(g_gp_graph + g * 256 + 208) == 0 { mut r = gp_walk(g) }
        mut g = g + 1
    }
    // the graph of the program
    mut g_gp_main = 0
    mut g = 0
    while g < g_gp_graphs {
        mut rec = g_gp_graph + g * 256
        if __mem_load(rec + 144) == 0 && __mem_load(rec + 200) == 0 {
            if g_gp_main == 0 {
                mut g_gp_main = g + 1
            } else {
                mut r = error_at(__mem_load(rec + 8), "a program has one graph that runs: the one without parameters that no graph uses as a node", __mem_load(rec))
            }
        }
        mut g = g + 1
    }
    // parser --test writes a main of its own (=== Test functions ===)
    if g_test_on == 1 { mut g_gp_main = 0 }
    if g_gp_main > 0 {
        if gp_function("main") != 0 {
            mut rec = g_gp_graph + (g_gp_main - 1) * 256
            mut r = error_at(__mem_load(rec + 8), "a program with a graph that runs (one without parameters) cannot have a function main", __mem_load(rec))
        }
    }
    if g_compile_errors == 0 {
        mut g = 0
        while g < g_gp_graphs {
            mut r = gp_open(g)
            mut r = gp_write()
            if g + 1 != g_gp_main { mut r = gp_write_call() }
            mut g = g + 1
        }
        if g_gp_main > 0 {
            mut r = gp_open(g_gp_main - 1)
            mut body = emit_stmtlist(gp_set("graph.r", emit_call("graph_run", 0)), 0)
            mut body = emit_stmtlist(gp_set("graph.r", emit_call(gp_fn_name(g_gp_name), 0)), body)
            mut f = gp_args(emit_str(g_gp_name), emit_ident("graph.argc"), emit_ident("graph.argv"))
            mut body = emit_stmtlist(emit_call("graph_begin", f), body)
            mut params = gp_args(emit_param("graph.argc", TY_I64), emit_param("graph.argv", TY_I64), 0)
            mut g_is_coro = 0
            mut f = emit_func("main", params, gp_args(emit_param("graph.r", TY_I64), 0, 0), body)
            if f < g_ast_cap { __mem_store(g_fn_where + f * 8, g_gp_where) }
            mut g_func_list = emit_stmtlist(f, g_func_list)
        }
    }
    // the graph of the program is the open one, when there is one
    if g_gp_main > 0 { mut r = gp_open(g_gp_main - 1) }
    mut r = gp_keep()
}

// graph [NAME] [(PARAMETERS)] { ... }
fn parse_graph() (r: i64)
{
    let line: i64 = 0
    let name: string = 0
    let t: i64 = 0
    let kw: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    mut line = cur_line()
    mut t = g_tok_idx + 1
    if __mem_load(g_tok_type + t * 8) == TK_IDENT {
        mut name = __mem_load(g_tok_val + t * 8)
        mut t = t + 1
    }
    if name == 0 { mut name = "main" }
    mut kw = g_tok_idx
    mut g_tok_idx = t
    mut g_bool_var_count = 0
    mut g_chan_var_n = 0
    if is_op('(') == 1 { mut params = parse_params() }
    // graph NAME(from: stream<T>, k: i64) (to: stream<T>) { ... }: the
    // results are the edges that it writes
    if is_op('(') == 1 {
        mut g_pp_rets = 1
        mut rets = parse_params()
        mut g_pp_rets = 0
    }
    if is_op('{') == 1 {
        mut r = advance()
        mut r = gp_parse(name, line, params, rets, kw)
    } else {
        mut r = error_at(line, "expected { after the name of the graph, its parameters or its results", name)
    }
}
