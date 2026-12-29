// alang self-hosting compiler (selfhost/parser.al): graphs, the parts of the library.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Graphs: parts of the library and routes as nodes ===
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

// What a URI that is written as a string names (URI_...): 1 tcp-listen:PORT,
// 2 tcp:PORT, 3 file:PATH, 4 stdin, 5 stdout, 6 udp:PORT, 7 listen:PORT,
// 8 store:NAME, 0 nothing.  -1 when the port is none, or the path or the
// name is empty.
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
        if __byte_load(uri, 5) == 0 { mut r = -1 }
    }
    if uri_starts_with(uri, "store:") == 1 {
        mut r = URI_STORE
        if __byte_load(uri, 6) == 0 { mut r = -1 }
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
        if c == 0 { mut r = -1 }
        while c != 0 {
            if c < '0' || c > '9' || i > 5 {
                mut r = -1
            } else {
                mut port = port * 10 + c - 48
            }
            mut i = i + 1
            mut c = __byte_load(uri, at + i)
        }
        if port > 65535 { mut r = -1 }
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
        if my_str_eq(ast_val(ast_a(p)), name) == 1 { mut r = 1 }
        mut p = ast_b(p)
    }
    mut p = g_gp_code
    while p > 0 {
        mut s = ast_a(p)
        if ast_kind(s) == ND_LET {
            if my_str_eq(ast_val(s), name) == 1 { mut r = 1 }
        }
        mut p = ast_b(p)
    }
}

// The function of the program that the expression e names, or 0: e is a
// closure, or any other value.
fn gp_named_fn(e: i64) (r: i64)
{
    mut r = 0
    if e > 0 {
        if ast_kind(e) == ND_IDENT {
            mut r = gp_function(ast_val(e))
            if r != 0 {
                if gp_local(ast_val(e)) == 1 { mut r = 0 }
            }
        }
    }
}

// The type of the first parameter of the list l (or of its first result),
// 0 when it says none; and of the second.
fn gp_type_1(l: i64) (r: i64)
{
    mut r = 0
    if l > 0 { mut r = ast_a(ast_a(l)) }
}
fn gp_type_2(l: i64) (r: i64)
{
    mut r = 0
    if l > 0 { mut r = gp_type_1(ast_b(l)) }
}

// The first edge of the node nd that it reads (way 0) or writes (1), -1
// when there is none.
fn gp_first_edge(nd: i64, way: i64) (r: i64)
{
    let p: i64 = 0
    mut r = -1
    mut p = __mem_load(nd + GN_READS + way * 8)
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
    mut line = __mem_load(nd + GN_LINE)
    mut form = gp_part_form(kind)
    mut want = 1
    if gp_fold(kind) == 1 { mut want = 2 }
    mut r = 0
    if ast_kind(e) == ND_CLOSURE {
        if ast_val(e) != want {
            if gp_fold(kind) == 1 {
                mut r = error_at(line, str_join(str_join("the closure of ", __mem_load(nd)), " takes two parameters, the value and what the calls before gave"), 0)
            } else {
                mut r = error_at(line, "the closure of a part takes one parameter, the value", form)
            }
        } else {
            mut params = ast_a(e)
            mut rets = ast_a(ast_c(e))
            mut r = gp_edge_use(nd, ein, gp_type_1(params))
            if gp_fold(kind) == 1 { mut r = gp_edge_use(nd, eout, gp_type_2(params)) }
            if kind == PART_MAP || gp_fold(kind) == 1 {
                if rets > 0 { mut r = gp_edge_use(nd, eout, gp_type_1(rets)) }
            }
        }
    } else {
        mut f = gp_named_fn(e)
        if f != 0 {
            mut params = ast_a(f)
            mut rets = ast_b(f)
            if ast_kind(f) == ND_CORO {
                mut r = error_at(line, "F is a function or a closure, and this is a coroutine", ast_val(f))
                mut f = 0
            }
        }
        if f != 0 {
            if gp_count(params) != want || gp_count(rets) != 1 {
                if gp_fold(kind) == 1 {
                    mut r = error_at(line, str_join(str_join("the function of ", __mem_load(nd)), " takes two values, the value and what the calls before gave, and gives one"), ast_val(f))
                } else {
                    mut r = error_at(line, str_join("the function of a part takes one value and gives one; the part is ", form), ast_val(f))
                }
            } else {
                mut t = gp_type_1(rets)
                mut r = gp_edge_use(nd, ein, gp_type_1(params))
                if kind == PART_MAP { mut r = gp_edge_use(nd, eout, t) }
                if gp_fold(kind) == 1 {
                    mut r = gp_edge_use(nd, eout, gp_type_2(params))
                    if t != gp_type_2(params) {
                        mut r = error_at(line, str_join(str_join("the function of ", __mem_load(nd)), " gives what its second parameter takes: what the calls before gave"), ast_val(f))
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
    mut line = __mem_load(nd + GN_LINE)
    mut nin = gp_port_count(__mem_load(nd + GN_READS))
    mut nout = gp_port_count(__mem_load(nd + GN_WRITES))
    mut args = __mem_load(nd + GN_ARGS)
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
    if (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 && (__mem_load(nd + GN_FLAGS) & NODE_SPAWN) == 0 {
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
        mut a = ast_a(args)
        if kind <= PART_SINK {
            if ast_kind(a) == ND_STR {
                mut k = gp_uri_kind(ast_val(a))
                if k < 0 {
                    mut r = error_at(line, "tcp-listen:, tcp:, udp: and listen: need a port (a number up to 65535), file: a path, and store: a name", ast_val(a))
                } else {
                    if kind == PART_SOURCE && (k < 1 || k == 5) {
                        mut r = error_at(line, "a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin", ast_val(a))
                    }
                    if kind == PART_SINK && k != 2 && k != 3 && k != 5 && k != 6 && k != URI_STORE {
                        mut r = error_at(line, "a sink is stdout, file:PATH, tcp:PORT, udp:PORT or store:NAME", ast_val(a))
                    }
                    // one object of all the values (=== Memo ===)
                    if k == URI_STORE { mut r = mm_check_place(nd) }
                }
            }
            if ast_kind(a) == ND_INT || ast_kind(a) == ND_FLOAT {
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
        mut args = ast_b(args)
        mut i = i + 1
    }
    if args > 0 { mut r = ast_a(args) }
}

// The second edge that the node nd reads, -1 when there is none.
fn gp_second_edge(nd: i64) (r: i64)
{
    let p: i64 = 0
    mut r = -1
    mut p = __mem_load(nd + GN_READS)
    if p > 0 { mut p = __mem_load(g_gp_port + p * 16 + 8) }
    if p > 0 { mut r = __mem_load(g_gp_port + p * 16) }
}

// The argument a of the part nd is a whole number (what says what).
fn gp_check_count(nd: i64, a: i64, what: string) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    if a > 0 {
        mut k = ast_kind(a)
        if k == ND_STR || k == ND_FLOAT || k == ND_CLOSURE {
            mut r = error_at(__mem_load(nd + GN_LINE), str_join(what, " is a whole number"), 0)
        }
    }
}

// The options of node i in its brackets (gp_parse_opts): ordered and by F
// are for the copies of a node that reads one edge, and by F gives a whole
// number for a value; state is for a coroutine whose last parameter is the
// address of a struct of values; memo is for a function of one value
// (=== Memo ===).
fn gp_check_opts(i: i64) (r: i64)
{
    let nd: i64 = 0
    let o: i64 = 0
    let line: i64 = 0
    mut r = 0
    mut nd = g_gp_node + i * 96
    mut o = g_gp_nopt + i * 64
    mut line = __mem_load(nd + GN_LINE)
    if (__mem_load(nd + GN_FLAGS) & NODE_MEMO) != 0 { mut r = mm_check_node(i) }
    if __mem_load(o + 48) == 1 { mut r = gp_check_state(i) }
    if __mem_load(o) != 0 {
        if (__mem_load(nd + GN_FLAGS) & 2) == 2 {
            mut r = error_at(line, "spawn starts a copy for every value: ordered and by F are for the copies of a node", __mem_load(nd))
        } else if (__mem_load(nd + GN_FLAGS) & 1) == 1 {
            mut r = error_at(line, "a node on a group of hosts takes its values as its hosts come, not in order or by a key", __mem_load(nd))
        } else if __mem_load(nd + GN_GRAPH) != 0 {
            mut r = error_at(line, "the copies of a graph in a graph take no values in order or by a key; its nodes can", __mem_load(nd))
        } else if gp_port_count(__mem_load(nd + GN_READS)) != 1 {
            mut r = error_at(line, "the copies of a node that take its values in order or by a key read one edge", __mem_load(nd))
        } else if __mem_load(o) == ORDER_BY {
            mut r = gp_check_key(nd, ast_a(__mem_load(o + 8)), gp_first_edge(nd, 0))
        }
    }
    if __mem_load(o + 16) > FAIL_STOP {
        if (__mem_load(nd + GN_FLAGS) & 2) == 2 {
            mut r = error_at(line, "spawn starts a copy for every value: fail: is for a node that runs its copies itself, and for the nodes of what spawn starts", __mem_load(nd))
        } else if (__mem_load(nd + GN_FLAGS) & 1) == 1 {
            mut r = error_at(line, "a node on a group of hosts gives its values to another host when one is lost: fail: is for the nodes of one host", __mem_load(nd))
        } else if __mem_load(nd + GN_GRAPH) != 0 {
            mut r = error_at(line, "fail: is for a node: the nodes of the graph in the graph can say it", __mem_load(nd))
        } else if __mem_load(o) == ORDER_KEEP {
            mut r = error_at(line, "a node whose copies keep the order of the values stops the graph when it fails: fail: and ordered do not go together", __mem_load(nd))
        }
        if __mem_load(o + 16) == FAIL_RESTART {
            mut r = gp_check_count(nd, __mem_load(o + 24), "K of restart(K, MS)")
            mut r = gp_check_count(nd, __mem_load(o + 32), "MS of restart(K, MS)")
        }
        if __mem_load(o + 16) == FAIL_EDGE {
            if __mem_load(g_gp_edge + __mem_load(o + 40) * 48 + GE_TYPE) != 0 && __mem_load(g_gp_edge + __mem_load(o + 40) * 48 + GE_TYPE) != TY_STR {
                mut r = error_at(line, "fail: EDGE sends the text of a failure, so the edge carries strings, and this one carries", ty_name(__mem_load(g_gp_edge + __mem_load(o + 40) * 48 + GE_TYPE)))
            } else {
                mut r = gp_edge_use(nd, __mem_load(o + 40), TY_STR)
            }
        }
    }
}

// Node i has state: a coroutine of the program, not spawn, not on a group,
// that reads one edge, or a source that yields to one edge, whose last
// parameter is *S with S a struct of numbers and bools (gp_flat), which
// the library copies.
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
    mut line = __mem_load(nd + GN_LINE)
    mut f = gp_function(__mem_load(nd))
    if (__mem_load(nd + GN_FLAGS) & 2) == 2 {
        mut r = error_at(line, "spawn starts a copy for every value: state is for the copies of a node", __mem_load(nd))
    } else if (__mem_load(nd + GN_FLAGS) & 1) == 1 {
        mut r = error_at(line, "a node on a group of hosts keeps no state: a host that is lost would take it along", __mem_load(nd))
    } else if __mem_load(nd + GN_GRAPH) != 0 {
        mut r = error_at(line, "the copies of a graph in a graph keep no state of their own; its nodes can", __mem_load(nd))
    } else if __mem_load(g_gp_nopt + i * 64) == ORDER_KEEP {
        mut r = error_at(line, "a node with state takes its values as they come or by a key: state and ordered do not go together", __mem_load(nd))
    } else if f <= 0 || __mem_load(nd + GN_PART) != 0 {
        mut r = error_at(line, "state is for a coroutine of the program, whose last parameter *S is the address of its state", __mem_load(nd))
    } else if ast_kind(f) != ND_CORO {
        mut r = error_at(line, "state is for a coroutine of the program, whose last parameter *S is the address of its state", __mem_load(nd))
    } else if gp_port_count(__mem_load(nd + GN_READS)) == 0 && (__mem_load(nd + GN_EXTRA) == 0 || gp_port_count(__mem_load(nd + GN_WRITES)) != 1) {
        mut r = error_at(line, "a source with state yields the values of one edge, and its state says what comes next", __mem_load(nd))
    } else if gp_port_count(__mem_load(nd + GN_READS)) > 1 {
        mut r = error_at(line, "a node with state reads one edge: the library hands its copies one value at a time", __mem_load(nd))
    } else {
        mut l = ast_a(f)
        while l != 0 {
            mut par = ast_a(l)
            mut l = ast_b(l)
        }
        if par != 0 { mut t = ast_a(par) }
        if ty_kind(t) != TYK_PTR || code_is_struct(ty_of(t)) == 0 {
            if par == 0 {
                mut r = error_at(line, "the last parameter of a coroutine with state is *S, the address of its state, a struct; this one has no parameter", __mem_load(nd))
            } else {
                mut r = error_at(line, "the last parameter of a coroutine with state is *S, the address of its state, a struct, and this one is", ast_val(par))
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
    mut l = ast_a(f)
    while l != 0 {
        mut par = ast_a(l)
        mut l = ast_b(l)
    }
    if par != 0 { mut r = ty_of(ast_a(par)) }
}

// Node i keeps a state of S in each copy (NAME[N, state]):
//   graph_state_node(graph.nI, __size_of(S))
fn gp_write_state(i: i64) (r: i64)
{
    let c: i64 = 0
    mut c = emit_node(ND_SIZE_OF, gp_state_type(i), 0, 0, 0)
    mut c = emit_call("graph_state_node", gp_args(emit_ident(gp_node_var(i)), c, 0))
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + GN_LINE))
    mut r = gp_stmt(c)
}

// The names that a coroutine declares outside its loop (gp_keeps), up to
// 256, and how many there are.
let g_gp_kn: i64 = 0
let g_gp_knn: i64 = 0

// 1 when the name is one of them.
fn gp_kn_outer(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if name != 0 {
        while i < g_gp_knn {
            if my_str_eq(__mem_load(g_gp_kn + i * 8), name) == 1 { mut r = 1 }
            mut i = i + 1
        }
    }
}

// One more of them: 1 when there is no room, and the caller says no.
fn gp_kn_add(name: string) (r: i64)
{
    mut r = 1
    if g_gp_knn < 256 {
        __mem_store(g_gp_kn + g_gp_knn * 8, name)
        mut g_gp_knn = g_gp_knn + 1
        mut r = 0
    }
}

// The variable at the root of the place nd (NAME, NAME.f, NAME[i], *NAME),
// or 0.
fn gp_kn_root(nd: i64) (r: string)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    mut w = nd
    while w > 0 && r == 0 {
        mut k = ast_kind(w)
        if k == ND_IDENT {
            mut r = ast_val(w)
        } else if k == ND_FIELD || k == ND_INDEX || k == ND_DEREF {
            mut w = ast_a(w)
        } else {
            mut w = 0
        }
    }
}

// 1 when the call nd takes a value of the channel named p.
fn gp_kn_takes(nd: i64, p: string) (r: i64)
{
    let name: string = 0
    let a: i64 = 0
    mut r = 0
    mut name = ast_val(nd)
    mut a = ast_a(nd)
    if a > 0 {
        if ast_kind(ast_a(a)) == ND_IDENT {
            if my_str_eq(ast_val(ast_a(a)), p) == 1 {
                if my_str_eq(name, "__chan_take") == 1 { mut r = 1 }
                if my_str_eq(name, "__chan_recv") == 1 { mut r = 1 }
                if my_str_eq(name, "__chan_recv_b") == 1 { mut r = 1 }
                if my_str_eq(name, "__chan_recv_n") == 1 { mut r = 1 }
                if my_str_eq(name, "__chan_wait_recv") == 1 { mut r = 1 }
                if my_str_eq(name, "chan_recv") == 1 { mut r = 1 }
                if my_str_eq(name, "chan_try_recv") == 1 { mut r = 1 }
            }
        }
    }
}

// 1 when the statements or the expression nd change no variable that is
// declared outside the loop, nor a place through one, and take no value
// of the channel named p; 0 when they do, or select.
fn gp_kn_walk(nd: i64, p: string) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = 1
    if nd > 0 {
        mut k = ast_kind(nd)
        if k == ND_LIST {
            mut w = nd
            while w > 0 && r == 1 {
                if ast_kind(w) == ND_LIST {
                    mut r = gp_kn_walk(ast_a(w), p)
                    mut w = ast_b(w)
                } else {
                    mut r = gp_kn_walk(w, p)
                    mut w = 0
                }
            }
        } else if k == ND_LET {
            if ast_c(nd) == 1 && gp_kn_outer(ast_val(nd)) == 1 { mut r = 0 }
            if r == 1 { mut r = gp_kn_walk(ast_b(nd), p) }
        } else if k == ND_ASSIGN {
            if gp_kn_outer(gp_kn_root(ast_a(nd))) == 1 { mut r = 0 }
            if r == 1 { mut r = gp_kn_walk(ast_b(nd), p) }
        } else if k == ND_LET_MULTI {
            if ast_val(nd) != 1 {
                mut w = ast_a(nd)
                while w > 0 {
                    if gp_kn_outer(ast_val(ast_a(w))) == 1 { mut r = 0 }
                    mut w = ast_b(w)
                }
            }
            if r == 1 { mut r = gp_kn_walk(ast_b(nd), p) }
        } else if k == ND_CALL {
            if gp_kn_takes(nd, p) == 1 { mut r = 0 }
            if r == 1 { mut r = gp_kn_walk(ast_a(nd), p) }
        } else if k == ND_SELECT {
            mut r = 0
        } else if k == ND_IF || k == ND_FOR {
            mut r = gp_kn_walk(ast_a(nd), p)
            if r == 1 { mut r = gp_kn_walk(ast_b(nd), p) }
            if r == 1 { mut r = gp_kn_walk(ast_c(nd), p) }
        } else if k == ND_WHILE || k == ND_BINOP || k == ND_INDEX {
            mut r = gp_kn_walk(ast_a(nd), p)
            if r == 1 { mut r = gp_kn_walk(ast_b(nd), p) }
        } else if k == ND_MATCH {
            mut r = gp_kn_walk(ast_a(nd), p)
            mut w = ast_b(nd)
            while w > 0 && r == 1 {
                mut r = gp_kn_walk(ast_b(ast_a(w)), p)
                mut w = ast_b(w)
            }
        } else if k == ND_UNOP || k == ND_RETURN || k == ND_YIELD || k == ND_TRY || k == ND_FIELD || k == ND_DEREF || k == ND_ADDR || k == ND_REGION || k == ND_CONV {
            mut r = gp_kn_walk(ast_a(nd), p)
        }
    }
}

// The name of the channel of the loop w, when it is for v in P as
// parse_for writes it (emit_for_chan):
//   while 1 == 1 { if __chan_take(P) == 1 { let v = ...  BODY } else { ... } }
// else 0.
fn gp_kn_loop(w: i64) (r: string)
{
    let c: i64 = 0
    let first: i64 = 0
    let call: i64 = 0
    mut r = 0
    mut c = ast_a(w)
    if ast_kind(c) == ND_BINOP && ast_val(c) == OP_EQ && ast_b(w) > 0 {
        if ast_kind(ast_a(c)) == ND_INT && ast_kind(ast_b(c)) == ND_INT {
            mut first = ast_a(ast_b(w))
            if ast_kind(first) == ND_IF {
                mut c = ast_a(first)
                if ast_kind(c) == ND_BINOP && ast_val(c) == OP_EQ {
                    mut call = ast_a(c)
                    if ast_kind(call) == ND_CALL && my_str_eq(ast_val(call), "__chan_take") == 1 && ast_a(call) > 0 {
                        if ast_kind(ast_a(ast_a(call))) == ND_IDENT { mut r = ast_val(ast_a(ast_a(call))) }
                    }
                }
            }
        }
    }
}

// The coroutine f keeps nothing from one value to the next, so that a
// checkpoint of its graph (lib/graph/checkpoint.al) may start it again
// between two values: its body is lets, then one loop for v in P over a
// parameter P, then anything, and what the loop does changes no variable
// declared outside it, nor a place through one, and takes no other value
// of P.  The number of P among the parameters, or -1.
fn gp_keeps(f: i64) (r: i64)
{
    let l: i64 = 0
    let st: i64 = 0
    let w: i64 = 0
    let k: i64 = 0
    let p: string = 0
    let bad: i64 = 0
    let lp: i64 = 0
    mut r = -1
    if g_gp_kn == 0 { mut g_gp_kn = malloc(256 * 8) }
    mut g_gp_knn = 0
    mut l = ast_a(f)
    while l > 0 {
        mut bad = bad + gp_kn_add(ast_val(ast_a(l)))
        mut l = ast_b(l)
    }
    mut l = ast_c(f)
    while l > 0 && lp == 0 && bad == 0 {
        mut st = ast_a(l)
        if ast_kind(st) == ND_LET && ast_c(st) != 1 {
            mut bad = bad + gp_kn_add(ast_val(st))
        } else if ast_kind(st) == ND_LET_MULTI && ast_val(st) == 1 {
            mut w = ast_a(st)
            while w > 0 {
                mut bad = bad + gp_kn_add(ast_val(ast_a(w)))
                mut w = ast_b(w)
            }
        } else if ast_kind(st) == ND_WHILE {
            mut p = gp_kn_loop(st)
            if p == 0 { mut bad = 1 } else { mut lp = st }
        } else {
            mut bad = 1
        }
        mut l = ast_b(l)
    }
    if lp > 0 && bad == 0 {
        // the place of P among the parameters
        mut l = ast_a(f)
        mut k = 0
        while l > 0 && r < 0 {
            if my_str_eq(ast_val(ast_a(l)), p) == 1 { mut r = k }
            mut k = k + 1
            mut l = ast_b(l)
        }
        // what the loop does with a value
        if r >= 0 {
            if gp_kn_walk(ast_b(ast_a(ast_b(lp))), p) == 0 { mut r = -1 }
        }
    }
}

// The coroutine of node i keeps nothing from one value to the next, and
// its loop reads the channel of parameter k (gp_keeps):
//   graph_keeps(graph.nI, K)
fn gp_write_keeps(i: i64, k: i64) (r: i64)
{
    let c: i64 = 0
    mut c = emit_call("graph_keeps", gp_args(emit_ident(gp_node_var(i)), emit_int(k), 0))
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + GN_LINE))
    mut r = gp_stmt(c)
}

// KA or KB of join, or F of by F: a function or closure e of a value of
// the edge ein, which gives its key, a whole number.
fn gp_check_key(nd: i64, e: i64, ein: i64) (r: i64)
{
    let f: i64 = 0
    let line: i64 = 0
    mut line = __mem_load(nd + GN_LINE)
    mut r = 0
    if e > 0 {
        if ast_kind(e) == ND_CLOSURE {
            if ast_val(e) != 1 {
                mut r = error_at(line, "the closure of a key takes one parameter, the value", 0)
            } else {
                mut r = gp_edge_use(nd, ein, gp_type_1(ast_a(e)))
            }
        } else {
            mut f = gp_named_fn(e)
            if f != 0 {
                if ast_kind(f) == ND_CORO {
                    mut r = error_at(line, "a key is a function or a closure, and this is a coroutine", ast_val(f))
                } else if gp_count(ast_a(f)) != 1 || gp_count(ast_b(f)) != 1 {
                    mut r = error_at(line, "a key takes one value and gives one, a whole number", ast_val(f))
                } else {
                    mut r = gp_edge_use(nd, ein, gp_type_1(ast_a(f)))
                    if gp_whole(gp_type_1(ast_b(f))) != 1 {
                        mut r = error_at(line, "a key gives a whole number, and this one gives", ty_name(gp_type_1(ast_b(f))))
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
    mut line = __mem_load(nd + GN_LINE)
    mut r = 0
    if e > 0 {
        if ast_kind(e) == ND_CLOSURE {
            if ast_val(e) != 2 {
                mut r = error_at(line, str_join(str_join("the closure of ", __mem_load(nd)), " takes two parameters, a value of each edge"), 0)
            } else {
                mut params = ast_a(e)
                mut rets = ast_a(ast_c(e))
                mut r = gp_edge_use(nd, e0, gp_type_1(params))
                mut r = gp_edge_use(nd, e1, gp_type_2(params))
                if rets > 0 { mut r = gp_edge_use(nd, eout, gp_type_1(rets)) }
            }
        } else {
            mut f = gp_named_fn(e)
            if f != 0 {
                mut params = ast_a(f)
                mut rets = ast_b(f)
                if ast_kind(f) == ND_CORO {
                    mut r = error_at(line, "F is a function or a closure, and this is a coroutine", ast_val(f))
                } else if gp_count(params) != 2 || gp_count(rets) != 1 {
                    mut r = error_at(line, str_join(str_join("the function of ", __mem_load(nd)), " takes two values, one of each edge, and gives one"), ast_val(f))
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
    mut line = __mem_load(nd + GN_LINE)
    mut hands = __mem_load(g_route_state + rt * 40 + 48)
    mut n = __mem_load(g_route_state + rt * 40 + 64)
    mut nin = gp_port_count(__mem_load(nd + GN_READS))
    mut nout = gp_port_count(__mem_load(nd + GN_WRITES))
    if __mem_load(nd + GN_ARGS) != 0 {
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
        mut p = __mem_load(nd + GN_WRITES)
        while j < n {
            mut h = __mem_load(hands + j * 8)
            mut f = 0
            if h != 0 { mut f = gp_function(h) }
            if f != 0 {
                if ast_kind(f) == ND_CORO { mut f = 0 }
            }
            if f == 0 {
                mut r = error_at(line, "the handler of a route is not a function of the program", h)
            } else {
                // every handler takes the same (ck_route_type)
                if gp_count(ast_a(f)) == 1 && j == 0 {
                    mut r = gp_edge_use(nd, gp_first_edge(nd, 0), gp_type_1(ast_a(f)))
                }
                if gp_count(ast_b(f)) != 1 {
                    mut r = error_at(line, "as a node a route sends on what its handlers give, and this handler does not give one value", h)
                } else {
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), gp_type_1(ast_b(f)))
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
        mut p = __mem_load(nd + GN_READS + way * 8)
        while p > 0 {
            mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + GE_TYPE)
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
        mut p = __mem_load(nd + GN_READS + way * 8)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            if __mem_load(e + GE_TYPE) == 0 {
                __mem_store(e + GE_TYPE, t)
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
    mut to = __mem_load(eo + GE_TYPE)
    if __mem_load(nd + GN_PART) == PART_TICKS {
        if to == 0 {
            __mem_store(eo + GE_TYPE, TY_I64)
            mut r = 1
        }
    } else {
        mut ei = g_gp_edge + gp_first_edge(nd, 0) * 48
        mut ti = __mem_load(ei + GE_TYPE)
        if ti != 0 && to == 0 {
            __mem_store(eo + GE_TYPE, ty_slice(ti))
            mut r = 1
        }
        if ti == 0 && to != 0 {
            if code_is_slice(to) == 1 {
                __mem_store(ei + GE_TYPE, ty_of(to))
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
            if gp_one_type(__mem_load(nd + GN_PART)) == 1 {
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
            mut kind = __mem_load(nd + GN_PART)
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
        if code_is_wide(__mem_load(g_gp_edge + e * 48 + GE_TYPE)) > 0 { mut r = 1 }
    }
    mut e = gp_first_edge(nd, 1)
    if e >= 0 {
        if code_is_wide(__mem_load(g_gp_edge + e * 48 + GE_TYPE)) > 0 { mut r = 1 }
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
        mut kind = __mem_load(nd + GN_PART)
        if gp_one_type(kind) == 1 {
            mut t0 = 0
            mut bad = 0
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + GN_READS + way * 8)
                while p > 0 {
                    mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + GE_TYPE)
                    if t0 == 0 { mut t0 = t }
                    if t != t0 { mut bad = t }
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            if bad != 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), "this part passes values on, so all its edges carry one type", __mem_load(nd))
                mut r = err_puts("  one carries ")
                mut r = err_puts(ty_name(t0))
                mut r = err_puts(", another ")
                mut r = err_puts(ty_name(bad))
                mut r = err_newline()
            }
        }
        if ((kind >= PART_MAP && kind <= PART_ROUTE) || kind == PART_SCAN) && __mem_load(nd + GN_ARGS) != 0 {
            mut a = ast_a(__mem_load(nd + GN_ARGS))
            if ast_kind(a) != ND_CLOSURE && gp_named_fn(a) == 0 {
                if gp_part_wide(nd) == 1 {
                    mut r = error_at(__mem_load(nd + GN_LINE), "with a struct or a slice on its edges, F is the name of a function or a closure", gp_part_form(kind))
                }
            }
            if ast_kind(a) == ND_CLOSURE {
                mut p = ast_a(a)
                if p > 0 && gp_first_edge(nd, 0) >= 0 {
                    mut par = ast_a(p)
                    if ast_a(par) == 0 {
                        put_a(par, __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE))
                    }
                    mut p = ast_b(p)
                }
                if gp_fold(kind) == 1 && p > 0 && gp_first_edge(nd, 1) >= 0 {
                    mut par = ast_a(p)
                    if ast_a(par) == 0 {
                        put_a(par, __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE))
                    }
                }
            }
        }
        if gp_pair(kind) == 1 && __mem_load(nd + GN_ARGS) != 0 && gp_second_edge(nd) >= 0 {
            mut t = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)
            mut t0 = __mem_load(g_gp_edge + gp_second_edge(nd) * 48 + GE_TYPE)
            mut a = ast_a(__mem_load(nd + GN_ARGS))
            if kind == PART_JOIN {
                mut r = gp_part_fn_done(nd, kind, a, t, 0)
                mut r = gp_part_fn_done(nd, kind, gp_arg(__mem_load(nd + GN_ARGS), 1), t0, 0)
                mut a = gp_arg(__mem_load(nd + GN_ARGS), 3)
            }
            mut r = gp_part_fn_done(nd, kind, a, t, t0)
        }
        if __mem_load(g_gp_nopt + i * 64) == ORDER_BY && gp_first_edge(nd, 0) >= 0 {
            mut t = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)
            mut r = gp_part_fn_done(nd, -1, ast_a(__mem_load(g_gp_nopt + i * 64 + 8)), t, 0)
        }
        if gp_windows(kind) == 1 && gp_first_edge(nd, 0) >= 0 && gp_first_edge(nd, 1) >= 0 {
            mut t = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)
            mut t0 = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE)
            if code_is_slice(t0) == 0 || ty_of(t0) != t {
                mut r = error_at(__mem_load(nd + GN_LINE), str_join(__mem_load(nd), " gives a slice of the values it reads, [T] of T"), 0)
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
        if ast_kind(a) != ND_CLOSURE && gp_named_fn(a) == 0 {
            if kind < 0 && code_is_wide(t1) > 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), "with a struct or a slice on its edge, F of by F is the name of a function or a closure", __mem_load(nd))
            } else if kind >= 0 && (gp_part_wide(nd) == 1 || code_is_wide(t1) + code_is_wide(t2) > 0) {
                mut r = error_at(__mem_load(nd + GN_LINE), "with a struct or a slice on its edges, F is the name of a function or a closure", gp_part_form(kind))
            }
        }
        if ast_kind(a) == ND_CLOSURE {
            mut p = ast_a(a)
            if p > 0 {
                mut par = ast_a(p)
                if ast_a(par) == 0 { put_a(par, t1) }
                mut p = ast_b(p)
            }
            if p > 0 && t2 != 0 {
                mut par = ast_a(p)
                if ast_a(par) == 0 { put_a(par, t2) }
            }
        }
    }
}

// The closure of the call c for the node nd, which takes over the
// variables in the list fr.
fn gp_closure_of(nd: i64, c: i64, fr: i64) (r: i64)
{
    let x: i64 = 0
    __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
    mut x = emit_node(ND_CLOSURE_INFO, 0, 0, fr, 0)
    mut r = emit_node(ND_CLOSURE, 0, 0, c, x)
    __mem_store(g_ast_line + r * 8, __mem_load(nd + GN_LINE))
    mut r = r + 0
}
