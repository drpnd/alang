// alang self-hosting compiler (selfhost/parser.al): graphs, their checks.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Graphs: checks, ports and hosts ===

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
    mut nargs = gp_count(__mem_load(nd + GN_ARGS))
    mut rets = ast_b(f)
    mut ok = 0
    if nout > 0 && gp_count(rets) == nout && n != nin + nout + nargs { mut ok = 1 }
    mut l = rets
    while l > 0 && ok == 1 {
        mut par = ast_a(l)
        mut ty = ast_a(par)
        if ty_kind(ty) != TYK_STREAM { mut ok = 0 }
        mut l = ast_b(l)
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
    mut line = __mem_load(nd + GN_LINE)
    mut r = 0
    mut l = ast_a(f)
    while l > 0 {
        mut par = ast_a(l)
        mut ty = ast_a(par)
        if ty_kind(ty) == TYK_STREAM {
            mut ns = ns + 1
        } else if ty_kind(ty) == TYK_CHAN {
            mut nc = nc + 1
        } else {
            mut nv = nv + 1
        }
        mut l = ast_b(l)
    }
    if ns > 0 {
        mut r = 3
        if nc > 0 {
            mut bad = error_at(line, "a coroutine with ports gets the edges it reads as parameters stream<T> and writes its results stream<T>, so no parameter of it is a chan<T>", __mem_load(nd))
        }
        mut l = ast_b(f)
        while l > 0 {
            mut par = ast_a(l)
            if ty_kind(ast_a(par)) != TYK_STREAM {
                mut bad = error_at(line, "a coroutine with ports writes the edges that are its results: NAME: stream<TYPE>", ast_val(par))
            }
            mut nres = nres + 1
            mut l = ast_b(l)
        }
        if ns != nin || nres != nout || nv != gp_count(__mem_load(nd + GN_ARGS)) {
            mut bad = error_at(line, "the ports of this node do not fit: the edges it reads are the parameters stream<T> of the coroutine, those it writes its results, and its arguments the other parameters", __mem_load(nd))
            mut bad = err_puts("  the node reads ")
            mut bad = err_num(nin)
            mut bad = err_puts(", writes ")
            mut bad = err_num(nout)
            mut bad = err_puts(" and has ")
            mut bad = err_num(gp_count(__mem_load(nd + GN_ARGS)))
            mut bad = err_puts(" arguments; the coroutine reads ")
            mut bad = err_num(ns)
            mut bad = err_puts(", writes ")
            mut bad = err_num(nres)
            mut bad = err_puts(" and has ")
            mut bad = err_num(nv)
            mut bad = err_puts(" other parameters\n")
        } else {
            // the types of the edges
            mut p = __mem_load(nd + GN_READS)
            mut l = ast_a(f)
            while l > 0 {
                mut par = ast_a(l)
                mut ty = ast_a(par)
                if ty_kind(ty) == TYK_STREAM {
                    mut bad = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut l = ast_b(l)
            }
            mut p = __mem_load(nd + GN_WRITES)
            mut l = ast_b(f)
            while p > 0 && l > 0 {
                mut par = ast_a(l)
                // a result that is no stream<T> was an error before
                mut ty = ast_a(par)
                if ty_kind(ty) != TYK_STREAM { mut ty = 0 }
                if ty != 0 { mut ty = ty_of(ty) }
                mut bad = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty)
                mut l = ast_b(l)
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
    mut l = ast_a(f)
    while l > 0 {
        mut k = ty_kind(ast_a(ast_a(l)))
        if k == TYK_CHAN || k == TYK_STREAM { mut v = 1 }
        mut l = ast_b(l)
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
    mut params = ast_a(f)
    if form == 1 {
        mut p = __mem_load(nd + GN_READS)
        while p > 0 {
            mut par = ast_a(params)
            mut ty = ast_a(par)
            mut t = 0
            if ty_kind(ty) == TYK_CHAN {
                mut t = ty_of(ty)
            } else if ty != TY_I64 {
                mut r = error_at(__mem_load(nd + GN_LINE), "this parameter gets a channel of the graph, so its type is chan<TYPE>", ast_val(par))
            }
            mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), t)
            mut params = ast_b(params)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
    }
    while params != 0 {
        mut par = ast_a(params)
        if ty_kind(ast_a(par)) == TYK_CHAN {
            mut r = error_at(__mem_load(nd + GN_LINE), "this parameter gets an argument of the node, not an edge: the edges come first", ast_val(par))
        }
        mut params = ast_b(params)
    }
    mut p = __mem_load(nd + GN_WRITES)
    mut l = ast_b(f)
    while p > 0 && l > 0 {
        mut par = ast_a(l)
        mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ast_a(par)))
        mut l = ast_b(l)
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
    mut params = ast_a(f)
    mut nin = gp_port_count(__mem_load(nd + GN_READS))
    mut nout = gp_port_count(__mem_load(nd + GN_WRITES))
    if (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 && (__mem_load(nd + GN_FLAGS) & NODE_SPAWN) == 0 && nin != 1 {
        mut r = error_at(__mem_load(nd + GN_LINE), "a node on a group of hosts reads one edge, whose values are the work that the hosts share", __mem_load(nd))
    }
    mut r = 0
    if ast_kind(f) == ND_CORO {
        mut n = gp_count(params)
        // a coroutine with ports: parameters stream<T> and results
        // stream<T>; or one that yields: its results are the edges it
        // writes
        mut form = gp_port_form(nd, f, nin, nout)
        if form == 0 { mut form = gp_yield_form(nd, f, n, nin, nout) }
        __mem_store(nd + GN_EXTRA, form)
        if form == 1 || form == 2 {
            mut r = gp_check_yields(nd, f, form)
        }
        if form > 0 && nout > 0 { mut r = gp_yield_mark(f) }
        if form == 0 && n != nin + nout + gp_count(__mem_load(nd + GN_ARGS)) {
            mut r = gp_count_error(nd, nin, nout, gp_count(__mem_load(nd + GN_ARGS)), n)
            if gp_count(ast_b(f)) > 0 {
                mut r = err_puts("  a coroutine that yields reads the channels among its parameters and writes one edge for each of its results stream<TYPE>, or, with no channel among its parameters, yields one value for each value of the one edge it reads; this one has ")
                mut r = err_num(gp_count(ast_b(f)))
                mut r = err_puts(" results\n")
            }
        }
        if form == 0 && n == nin + nout + gp_count(__mem_load(nd + GN_ARGS)) {
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + GN_READS + way * 8)
                while p > 0 {
                    mut par = ast_a(params)
                    let ty: i64 = 0
                    mut ty = ast_a(par)
                    let ok: i64 = 0
                    mut ok = 0
                    mut t = 0
                    if ty == TY_I64 { mut ok = 1 }
                    if ty_kind(ty) == TYK_CHAN {
                        mut ok = 1
                        mut t = ty_of(ty)
                    }
                    if ok == 0 {
                        mut r = error_at(__mem_load(nd + GN_LINE), "this parameter gets a channel of the graph, so its type is chan<TYPE>", ast_val(par))
                    }
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), t)
                    mut params = ast_b(params)
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            // the rest are its arguments
            while params != 0 {
                mut par = ast_a(params)
                mut t = ast_a(par)
                if ty_kind(t) == TYK_CHAN {
                    mut r = error_at(__mem_load(nd + GN_LINE), "this parameter gets an argument of the node, not an edge: the edges come first", ast_val(par))
                }
                mut params = ast_b(params)
            }
        }
    } else {
        // a function of one value; only the last node of a chain may be one
        // that gives none
        let rets: i64 = 0
        mut rets = ast_b(f)
        // a function that gives Result<T, E> may write two edges: the
        // payloads of Ok to the first, those of Err to the second
        mut t = 0
        if nout == 2 && gp_count(rets) == 1 { mut t = gp_result_types(gp_type_1(rets)) }
        if t == 0 && nout == 2 && gp_count(params) == 1 && gp_count(rets) == 1 && nin == 1 {
            mut r = error_at(__mem_load(nd + GN_LINE), "a function writes two edges when it gives a Result<T, E>: Ok to the first, Err to the second; this one gives", ty_name(gp_type_1(rets)))
        } else if gp_count(params) != 1 || gp_count(rets) > 1 || (gp_count(rets) < nout && t == 0) || gp_count(rets) < 1 && nout > 0 || nin != 1 || (nout > 1 && t == 0) || nout > 2 || __mem_load(nd + GN_ARGS) != 0 {
            mut r = error_at(__mem_load(nd + GN_LINE), "a node is a coroutine (coro), or a function that takes one value from an edge and gives one", __mem_load(nd))
        } else {
            mut par = ast_a(params)
            mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + GN_READS) * 16), ast_a(par))
            if nout == 1 {
                mut par = ast_a(rets)
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + GN_WRITES) * 16), ast_a(par))
            }
            if nout == 2 {
                mut p = __mem_load(nd + GN_WRITES)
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
    let refs: string = 0
    while i < g_gp_edges {
        mut e = g_gp_edge + i * 48
        if __mem_load(e + GE_TYPE) == 0 { __mem_store(e + GE_TYPE, TY_I64) }
        if __mem_load(e + GE_SIZE) != 0 {
            if __mem_load(e + GE_WRITERS) == 0 {
                mut r = error_at(__mem_load(e + GE_LINE), "no node writes this edge", __mem_load(e))
            }
            if __mem_load(e + GE_READERS) == 0 {
                mut r = error_at(__mem_load(e + GE_LINE), "no node reads this edge", __mem_load(e))
            }
            // graph_edge(NAME, TYPE, SIZE, BYTES): a struct or a slice goes
            // through the channel as the address of a copy of so many
            // bytes
            mut c = __mem_load(g_gp_ecall + i * 8)
            mut c = ast_b(ast_a(c))
            mut t = emit_str(ty_name(__mem_load(e + GE_TYPE)))
            put_a(c, t)
            if code_is_wide(__mem_load(e + GE_TYPE)) > 0 {
                mut c = ast_b(ast_b(c))
                mut t = emit_int(type_words(__mem_load(e + GE_TYPE)) * 8)
                put_a(c, t)
            }
        }
        // the values of a slice, an address or a struct that holds one
        // mean nothing in a record of another run (--graph-record)
        if gp_flat(__mem_load(e + GE_TYPE)) == 0 && __mem_load(e + GE_TYPE) != TY_STR {
            mut r = gp_stmt(emit_call("graph_no_record", gp_args(emit_ident(gp_edge_var(i)), 0, 0)))
        }
        // graph_edge_refs(EDGE, REFS): where a value of the edge names
        // objects of the store ("0b,48o,", mm_refs).  The daemon that
        // passes the values between hosts reads it in the description:
        // it knows which host has the objects, and keeps copies of them
        if __mem_load(e + GE_SIZE) != 0 {
            mut refs = mm_refs(__mem_load(e + GE_TYPE), 0, "")
            if my_str_eq(refs, "") == 0 {
                mut r = gp_stmt(emit_call("graph_edge_refs", gp_args(emit_ident(gp_edge_var(i)), emit_str(refs), 0)))
            }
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
    mut nin = gp_port_count(__mem_load(nd + GN_READS))
    mut nout = gp_port_count(__mem_load(nd + GN_WRITES))
    if (__mem_load(nd + GN_FLAGS) & (NODE_GROUP + NODE_SPAWN)) == NODE_GROUP {
        mut r = error_at(__mem_load(nd + GN_LINE), "a graph does not run on a group of hosts as a whole (@HOST[]/); its nodes can", __mem_load(nd))
    }
    if gp_count(params) != nin + nout + gp_count(__mem_load(nd + GN_ARGS)) {
        mut r = gp_count_error(nd, nin, nout, gp_count(__mem_load(nd + GN_ARGS)), gp_count(params))
    } else {
        while way < 2 {
            mut p = __mem_load(nd + GN_READS + way * 8)
            while p > 0 {
                mut par = ast_a(params)
                mut ty = ast_a(par)
                if gp_is_edge(ty) == 1 {
                    // edge k of the graph: read there, or written
                    mut ge = __mem_load(rec + 24) + k * 48
                    mut ok = 0
                    if way == 0 {
                        if __mem_load(ge + 32) > 0 { mut ok = 1 }
                    } else if __mem_load(ge + 24) > 0 { mut ok = 1 }
                    if ok == 0 {
                        if way == 0 {
                            mut r = error_at(__mem_load(nd + GN_LINE), "the node reads an edge where the graph writes its parameter", ast_val(par))
                        } else {
                            mut r = error_at(__mem_load(nd + GN_LINE), "the node writes an edge where the graph reads its parameter", ast_val(par))
                        }
                    }
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
                } else {
                    mut r = error_at(__mem_load(nd + GN_LINE), "this parameter of the graph gets an edge of the node, so its type is chan<TYPE>", ast_val(par))
                }
                mut k = k + 1
                mut params = ast_b(params)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            }
            mut way = way + 1
        }
        // the rest are its arguments
        while params != 0 {
            mut par = ast_a(params)
            if gp_is_edge(ast_a(par)) == 1 {
                mut r = error_at(__mem_load(nd + GN_LINE), "this parameter gets an argument of the node, not an edge: the edges come first", ast_val(par))
            }
            mut params = ast_b(params)
        }
    }
    mut r = 0
}

// The node nd is spawn NAME: for every value of the one edge it reads it
// starts a new NAME, a coroutine of channels or a graph with parameters,
// which gets the edges that the node writes, then the arguments of the
// node, then the value.  GN_EXTRA of the node gets the graph, plus 1.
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
    mut line = __mem_load(nd + GN_LINE)
    mut f = gp_function(name)
    mut g = gp_find(name)
    mut nout = gp_port_count(__mem_load(nd + GN_WRITES))
    mut nargs = gp_count(__mem_load(nd + GN_ARGS))
    mut r = 0
    if gp_port_count(__mem_load(nd + GN_READS)) != 1 {
        mut r = error_at(line, "spawn reads one edge, and starts a new NAME for each of its values", name)
    }
    if f != 0 {
        if ast_kind(f) == ND_CORO && gp_count(ast_b(f)) == 0 {
            mut ok = 1
            mut params = ast_a(f)
        }
    } else if g >= 0 {
        mut ok = 2
        mut rec = g_gp_graph + g * 256
        mut params = __mem_load(rec + 144)
        __mem_store(nd + GN_EXTRA, g + 1)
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
        mut p = __mem_load(nd + GN_WRITES)
        while p > 0 {
            mut par = ast_a(params)
            mut ty = ast_a(par)
            if ty_kind(ty) == TYK_CHAN || (ok == 2 && ty_kind(ty) == TYK_STREAM) {
                if ok == 2 {
                    mut ge = __mem_load(rec + 24) + k * 48
                    if __mem_load(ge + 24) == 0 {
                        mut r = error_at(line, "the node writes an edge where the graph reads its parameter", ast_val(par))
                    }
                }
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
            } else if ok == 2 || ty != TY_I64 {
                mut r = error_at(line, "this parameter gets an edge of the node, so its type is chan<TYPE>", ast_val(par))
            }
            mut k = k + 1
            mut params = ast_b(params)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        // its arguments, and last the value of the edge it reads
        while params != 0 {
            mut par = ast_a(params)
            mut ty = ast_a(par)
            if gp_is_edge(ty) == 1 {
                mut r = error_at(line, "this parameter gets an argument of the node, not an edge: the edges come first", ast_val(par))
            }
            if ast_b(params) == 0 {
                if ty == 0 { mut ty = TY_I64 }
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + GN_READS) * 16), ty)
            }
            mut params = ast_b(params)
        }
    }
    // the nodes of a graph that spawn starts run where spawn runs
    if ok == 2 {
        mut k = 0
        while k < __mem_load(rec + 48) {
            mut ge = __mem_load(rec + 40) + k * 96
            if __mem_load(ge + GN_HOST) != 0 {
                mut r = error_at(__mem_load(ge + GN_LINE), "a graph that spawn starts runs on the host of spawn, so its nodes name no host", __mem_load(ge))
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
        mut par = ast_a(l)
        if streams == 0 || ty_kind(ast_a(par)) == TYK_STREAM {
            if i >= k {
                __mem_store(at + r * 8, ast_val(par))
                mut r = r + 1
            }
            mut i = i + 1
        }
        mut l = ast_b(l)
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

// The ports at address a (GN_READS or GN_WRITES of the node nd) into the
// order of the n names at names.
fn gp_order_list(nd: i64, a: i64, names: i64, n: i64) (r: i64)
{
    let p: i64 = 0
    let arr: i64 = 0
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
        mut k = -1
        if nm == 0 {
            mut r = error_at(__mem_load(nd + GN_LINE), "name every edge of the parentheses (NAME: EDGE) or none", __mem_load(nd))
            mut bad = 1
        } else {
            mut j = 0
            while j < n {
                if my_str_eq(__mem_load(names + j * 8), nm) == 1 { mut k = j }
                mut j = j + 1
            }
            if k < 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), "the node has no port of this name: the edges it reads are its parameters stream<T>, those it writes its results", nm)
                mut bad = 1
            }
            mut i = 0
            while i < m {
                if __mem_load(arr + i * 16 + 8) == k && k >= 0 {
                    mut r = error_at(__mem_load(nd + GN_LINE), "two edges have the same port of the node", nm)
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
    if gp_named(__mem_load(nd + GN_READS)) + gp_named(__mem_load(nd + GN_WRITES)) > 0 {
        mut names = malloc(64 * 8)
        mut nin = gp_port_count(__mem_load(nd + GN_READS))
        mut nout = gp_port_count(__mem_load(nd + GN_WRITES))
        if (__mem_load(nd + GN_FLAGS) & 2) == 0 {
            if f > 0 {
                if ast_kind(f) == ND_CORO {
                    mut ok = 1
                    mut params = ast_a(f)
                    mut rets = ast_b(f)
                    if gp_names_of(params, 0, 64, 1, names) > 0 { mut streams = 1 }
                }
            } else if g >= 0 {
                mut ok = 1
                mut params = __mem_load(g_gp_graph + g * 256 + 144)
            }
        }
        if ok == 0 {
            mut r = error_at(__mem_load(nd + GN_LINE), "only the edges of a coroutine or a graph have names in a chain (NAME: EDGE)", __mem_load(nd))
        }
        while way < 2 && ok == 1 {
            if gp_named(__mem_load(nd + GN_READS + way * 8)) == 1 {
                if way == 0 {
                    mut n = gp_names_of(params, 0, nin, streams, names)
                } else if rets != 0 {
                    mut n = gp_names_of(rets, 0, nout, 0, names)
                } else {
                    mut n = gp_names_of(params, nin, nout, 0, names)
                }
                mut r = gp_order_list(nd, nd + GN_READS + way * 8, names, n)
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
        if (__mem_load(nd + GN_FLAGS) & 2) == 2 {
            mut r = gp_check_spawn(nd)
            mut f = -1
        }
        if f > 0 {
            mut r = gp_check_node(nd, f)
        }
        if f == 0 {
            if g >= 0 {
                __mem_store(nd + GN_GRAPH, g + 1)
                mut e = g_gp_graph + g * 256
                __mem_store(e + 200, __mem_load(e + 200) + 1)
                mut r = gp_check_use(nd, g)
            } else {
                mut k = eg_route_find(__mem_load(nd))
                if k >= 0 {
                    __mem_store(nd + GN_PART, 11)
                    __mem_store(nd + GN_EXTRA, k)
                    mut r = gp_check_route(nd, k)
                } else {
                    mut k = gp_part_kind(__mem_load(nd))
                    if k > 0 {
                        __mem_store(nd + GN_PART, k)
                        mut r = gp_check_part(nd, k)
                    } else {
                        mut r = error_at(__mem_load(nd + GN_LINE), "there is no edge, coroutine, function, route, graph or part of the library with this name", __mem_load(nd))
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
        if __mem_load(e + GE_SIZE) == 0 && g_gp_din >= 0 {
            // a graph with ports: it reads its streams, writes its results
            if i < g_gp_din {
                if __mem_load(e + GE_WRITERS) > 0 {
                    mut r = error_at(g_gp_line, "a graph reads the edges that are its parameters stream<T>, and this one is written in it (the edges it writes are its results)", __mem_load(e))
                } else if __mem_load(e + GE_READERS) == 0 {
                    mut r = error_at(g_gp_line, "no node of the graph uses this parameter", __mem_load(e))
                }
            } else if __mem_load(e + GE_READERS) > 0 {
                mut r = error_at(g_gp_line, "a graph writes the edges that are its results, and this one is read in it (the edges it reads are its parameters stream<T>)", __mem_load(e))
            } else if __mem_load(e + GE_WRITERS) == 0 {
                mut r = error_at(g_gp_line, "no node of the graph writes this result", __mem_load(e))
            }
        } else if __mem_load(e + GE_SIZE) == 0 {
            if __mem_load(e + GE_WRITERS) > 0 {
                if __mem_load(e + GE_READERS) > 0 {
                    mut r = error_at(g_gp_line, "a graph reads an edge that is its parameter, or writes it, not both", __mem_load(e))
                }
                mut wrote = 1
            } else if __mem_load(e + GE_READERS) == 0 {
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
        mut h = __mem_load(nd + GN_GRAPH) - 1
        if h >= 0 {
            if __mem_load(g_gp_graph + h * 256 + 208) == 1 {
                mut r = error_at(__mem_load(nd + GN_LINE), "a graph cannot stand in itself, directly or through other graphs", __mem_load(nd))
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
    if (__mem_load(nd + GN_FLAGS) & 1) == 1 {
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
        mut host = __mem_load(nd + GN_HOST)
        if host == 0 { mut host = inh }
        mut k = 0
        mut way = 0
        while way < 2 {
            mut p = __mem_load(nd + GN_READS + way * 8)
            while p > 0 {
                if __mem_load(g_gp_port + p * 16) == e {
                    if __mem_load(nd + GN_GRAPH) > 0 {
                        mut r = gp_edge_hosts(__mem_load(nd + GN_GRAPH) - 1, k, host)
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
        mut t = __mem_load(e + GE_TYPE)
        if __mem_load(e + GE_SIZE) != 0 {
            if gp_flat(t) == 0 {
                mut g_gp_hn = 0
                mut g_gp_hg = 0
                mut r = gp_edge_hosts(g, i, inh)
                if g_gp_hn == 2 || g_gp_hg != 0 {
                    mut r = error_at(__mem_load(e + GE_LINE), "this edge goes from one host to another, and what it carries cannot (numbers, bool, msg and structs of numbers can)", __mem_load(e))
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
        if __mem_load(__mem_load(rec + 216) + i * 8) != 0 { mut t = -1 }
        mut nd = 0
        while nd < __mem_load(rec + 48) && t == 0 {
            if __mem_load(__mem_load(rec + 40) + nd * 96 + GN_PART) == PART_DELAY {
                mut p = __mem_load(__mem_load(rec + 40) + nd * 96 + GN_WRITES)
                if p > 0 {
                    if __mem_load(g_gp_port + p * 16) == i { mut t = 1 }
                }
            }
            mut nd = nd + 1
        }
        if t != 0 && __mem_load(e + GE_SIZE) != 0 {
            mut g_gp_hn = 0
            mut g_gp_hg = 0
            mut r = gp_edge_hosts(g, i, inh)
            if g_gp_hn == 2 || g_gp_hg != 0 {
                if t < 0 {
                    mut r = error_at(__mem_load(e + GE_LINE), "an edge that drops values (full: ...) has its writers and its readers on one host", __mem_load(e))
                } else {
                    mut r = error_at(__mem_load(e + GE_LINE), "an edge with first values (first: [...] or delay) has its writers and its readers on one host", __mem_load(e))
                }
            }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        if __mem_load(nd + GN_GRAPH) > 0 && g_compile_errors == 0 {
            mut host = __mem_load(nd + GN_HOST)
            if host == 0 { mut host = inh }
            mut r = gp_far(__mem_load(nd + GN_GRAPH) - 1, host)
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
        mut kind = __mem_load(nd + GN_PART)
        mut p = 0
        if kind == PART_SOURCE { mut p = __mem_load(nd + GN_WRITES) }
        if kind == PART_SINK { mut p = __mem_load(nd + GN_READS) }
        if p > 0 {
            mut t = __mem_load(__mem_load(rec + 24) + __mem_load(g_gp_port + p * 16) * 48 + GE_TYPE)
            mut bad = 0
            if gp_flat(t) == 0 { mut bad = 1 }
            if t == TY_STR { mut bad = 0 }
            if bad == 1 {
                if kind == PART_SOURCE {
                    mut r = error_at(__mem_load(nd + GN_LINE), "a source gives numbers, bool, msg and structs of numbers, which are the bytes of a file or a connection, or strings, its lines", 0)
                } else {
                    mut r = error_at(__mem_load(nd + GN_LINE), "a sink takes numbers, bool, string, msg and structs of numbers", 0)
                }
                mut r = gp_flat_why(t)
            }
            // a name of the store: the values of a blob, or references
            if mm_place(nd) == 1 && bad == 0 { mut r = mm_place_type(nd, t) }
            if kind == PART_SOURCE && __mem_load(nd + GN_ARGS) != 0 {
                mut a = ast_a(__mem_load(nd + GN_ARGS))
                if ast_kind(a) == ND_STR {
                    if gp_uri_kind(ast_val(a)) == 7 && gp_whole(t) != 1 {
                        mut r = error_at(__mem_load(nd + GN_LINE), "source(\"listen:PORT\") gives the descriptors of the connections, whole numbers, and its edge carries", ty_name(t))
                    }
                }
            }
            if kind == PART_SINK && code_is_struct(t) == 1 && bad == 0 && __mem_load(nd + GN_ARGS) != 0 {
                mut a = ast_a(__mem_load(nd + GN_ARGS))
                if ast_kind(a) == ND_STR {
                    if my_str_eq(ast_val(a), "stdout") == 1 {
                        mut r = error_at(__mem_load(nd + GN_LINE), "a struct does not print: a function at the end of the chain can print its fields, and a file or a connection takes its bytes", ty_name(t))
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
    // the code of the nodes that say memo (=== Memo ===)
    if g_compile_errors == 0 { mut r = mm_after_types() }
    // what the hosts of the nodes must have (=== Hosts that a node needs ===)
    if g_compile_errors == 0 { mut r = nd_after_types() }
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
        if my_str_eq(ast_val(ast_a(q)), name) == 1 { mut have = 1 }
        mut q = ast_b(q)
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
    mut fr = __mem_load(nd + GN_NAMES)
    mut head = emit_stmtlist(emit_ident(name), 0)
    mut last = head
    mut get = "graph_reads"
    while way < 2 {
        mut p = __mem_load(nd + GN_READS + way * 8)
        while p > 0 {
            mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
            mut fr = gp_free_add(fr, ev)
            mut w = emit_stmtlist(emit_call(get, gp_args(emit_ident(ev), 0, 0)), 0)
            put_b(last, w)
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut get = "graph_writes"
        mut way = way + 1
    }
    if co == 0 {
        mut w = emit_stmtlist(emit_ident(__mem_load(nd)), 0)
    } else {
        mut w = __mem_load(nd + GN_ARGS)
    }
    put_b(last, w)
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
    mut form = __mem_load(nd + GN_EXTRA)
    mut nv = gp_node_var(i)
    mut fr = gp_free_add(__mem_load(nd + GN_NAMES), nv)
    mut head = emit_stmtlist(emit_ident(__mem_load(nd)), 0)
    mut last = head
    if form == 1 || form == 3 {
        mut p = __mem_load(nd + GN_READS)
        mut a = __mem_load(nd + GN_ARGS)
        mut f = gp_function(__mem_load(nd))
        mut l = ast_a(f)
        while (form == 1 && p > 0) || (form == 3 && l > 0) {
            mut par = 0
            if form == 3 { mut par = ast_a(l) }
            if form == 1 || ty_kind(ast_a(par)) == TYK_STREAM {
                mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
                mut fr = gp_free_add(fr, ev)
                mut w = emit_stmtlist(emit_call("graph_reads", gp_args(emit_ident(ev), 0, 0)), 0)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            } else {
                // a new cell: the list of the node stays as it is, for
                // --emit-graph
                mut w = emit_stmtlist(ast_a(a), 0)
                mut a = ast_b(a)
            }
            put_b(last, w)
            mut last = w
            if form == 3 { mut l = ast_b(l) }
        }
    }
    if form != 3 { put_b(last, __mem_load(nd + GN_ARGS)) }
    mut c = emit_call("__coro_create", head)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
    if __mem_load(nd + GN_WRITES) != 0 {
        mut w = 0
        if form == 2 { mut w = 1 }
        mut c = emit_call("graph_yielder", gp_args(c, emit_ident(nv), emit_int(w)))
    }
    mut r = gp_closure_of(nd, c, fr)
}
