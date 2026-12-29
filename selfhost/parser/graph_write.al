// alang self-hosting compiler (selfhost/parser.al): graphs, their functions.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Graphs: the function of a graph ===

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
        mut k = ast_kind(i)
        if k == ND_PARAM || k == ND_LET {
            if my_str_eq(ast_val(i), name) == 1 { put_a(i, t) }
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
        if ast_kind(i) == ND_LET {
            if my_str_eq(ast_val(i), name) == 1 { put_b(i, x) }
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
    mut nd = g_gp_node + i * 96
    mut line = __mem_load(nd + GN_LINE)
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
    mut extra = ast_c(r)
    mut list = ast_b(extra)
    mut q = __mem_load(nd + GN_NAMES)
    while q > 0 {
        mut list = gp_free_add(list, ast_val(ast_a(q)))
        mut q = ast_b(q)
    }
    put_b(extra, list)
    // what the closure F gives is compared with the part (gp_ck_part)
    if fname == 0 && kind != PART_EACH {
        mut c = n0
        mut q = 0
        while c < g_ast_count {
            if ast_kind(c) == ND_CALL {
                if my_str_eq(ast_val(c), "graph_part") == 1 { mut q = c }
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
    mut kind = __mem_load(nd + GN_PART)
    mut nv = gp_node_var(i)
    mut fr = gp_free_add(__mem_load(nd + GN_NAMES), nv)
    mut args = __mem_load(nd + GN_ARGS)
    if args > 0 {
        mut a0 = ast_a(args)
        if ast_b(args) > 0 { mut a1 = ast_a(ast_b(args)) }
    }
    if gp_first_edge(nd, 0) >= 0 { mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE) }
    if gp_first_edge(nd, 1) >= 0 { mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE) }
    if kind == PART_MAP || kind == PART_FILTER || gp_fold(kind) == 1 || kind == PART_SPLIT || kind == PART_ROUTE {
        if code_is_wide(tin) + code_is_wide(tout) > 0 { mut p = 1 }
    }
    // delay(V): V is the first value of the edge it writes, and the node
    // passes on what it reads
    if kind == PART_DELAY {
        mut c = emit_stmtlist(a0, 0)
        mut c = gp_write_first(gp_first_edge(nd, 1), tout, c, __mem_load(nd + GN_LINE))
        mut a0 = 0
    }
    if mm_place(nd) == 1 {
        // a name of the store (=== Memo ===)
        mut r = mm_place_closure(i)
    } else if kind >= PART_ZIP {
        mut r = gp_new_closure(i)
    } else if p == 1 {
        mut p = 0
        if ast_kind(a0) != ND_CLOSURE { mut p = ast_val(a0) }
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
                __mem_store(g_ast_line + a1 * 8, __mem_load(nd + GN_LINE))
                mut a1 = emit_call("__f64_bits", gp_args(a1, 0, 0))
            }
            if tout == TY_MSG { mut a1 = emit_call("i64", gp_args(a1, 0, 0)) }
            __mem_store(g_ast_line + a1 * 8, __mem_load(nd + GN_LINE))
        }
        mut c = emit_stmtlist(emit_int(kind), gp_args(emit_ident(nv), a0, a1))
        mut c = emit_call("graph_part", c)
        if ast_kind(a0) == ND_CLOSURE {
            mut p = gp_pck_add(c, a0, kind, tin, tout, __mem_load(nd + GN_LINE))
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
    if gp_named_fn(a) != 0 { mut r = ast_val(a) }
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
    mut kind = __mem_load(nd + GN_PART)
    mut line = __mem_load(nd + GN_LINE)
    mut args = __mem_load(nd + GN_ARGS)
    if gp_first_edge(nd, 0) >= 0 { mut t0 = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE) }
    if gp_second_edge(nd) >= 0 { mut t1 = __mem_load(g_gp_edge + gp_second_edge(nd) * 48 + GE_TYPE) }
    if gp_first_edge(nd, 1) >= 0 { mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE) }
    mut w0 = code_is_wide(t0)
    mut w1 = code_is_wide(t1)
    mut wo = code_is_wide(tout)
    mut t = "|| (graph__r: i64) { "
    mut fx = "0"
    if gp_pair(kind) == 1 {
        mut fa = ast_a(args)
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
    mut extra = ast_c(r)
    mut list = ast_b(extra)
    mut q = __mem_load(nd + GN_NAMES)
    while q > 0 {
        mut list = gp_free_add(list, ast_val(ast_a(q)))
        mut q = ast_b(q)
    }
    put_b(extra, list)
    // what the closures give is compared with the part (gp_ck_part)
    if gp_pair(kind) == 1 {
        mut c = n0
        mut q = 0
        while c < g_ast_count {
            if ast_kind(c) == ND_CALL {
                if my_str_eq(ast_val(c), "graph_part3") == 1 { mut q = c }
            }
            mut c = c + 1
        }
        if ast_kind(fa) == ND_CLOSURE { mut c = gp_pck_add(q, fa, kind, t0, tout, line) }
        if kind == PART_JOIN {
            if ast_kind(gp_arg(args, 0)) == ND_CLOSURE { mut c = gp_pck_add(q, gp_arg(args, 0), -1, t0, 0, line) }
            if ast_kind(gp_arg(args, 1)) == ND_CLOSURE { mut c = gp_pck_add(q, gp_arg(args, 1), -1, t1, 0, line) }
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
    mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)
    mut res = gp_type_1(ast_b(gp_function(__mem_load(nd))))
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
    mut r = gp_text(t, __mem_load(nd + GN_LINE))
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
    mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)
    mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE)
    if gp_port_count(__mem_load(nd + GN_WRITES)) == 2 {
        mut r = gp_result_closure(i)
    } else if code_is_wide(tin) + code_is_wide(tout) > 0 {
        mut r = gp_wide_closure(i, PART_MAP, __mem_load(nd), 0, 0, tin, tout)
    } else {
        mut nv = gp_node_var(i)
        mut fr = gp_free_add(__mem_load(nd + GN_NAMES), nv)
        mut c = emit_stmtlist(emit_int(3), gp_args(emit_ident(nv), emit_ident(__mem_load(nd)), emit_int(0)))
        mut c = emit_call("graph_part", c)
        __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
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
            mut t = ty_at(ast_c(__mem_load(p + 8)))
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
        put_b(__mem_load(l + 8), w)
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
                if gp_type_1(ast_a(f)) != 0 { mut tin = gp_type_1(ast_a(f)) }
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
        if chain > 0 { mut c = gp_list_add(l, ast_a(chain)) }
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
                if gp_type_1(ast_b(f)) != 0 { mut t = gp_type_1(ast_b(f)) }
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
    mut host = __mem_load(nd + GN_HOST)
    if host == 0 { mut host = "" }
    while way < 2 {
        mut p = __mem_load(nd + GN_READS + way * 8)
        while p > 0 {
            mut w = emit_stmtlist(emit_ident(gp_edge_var(__mem_load(g_gp_port + p * 16))), 0)
            if head == 0 {
                mut head = w
            } else {
                put_b(last, w)
            }
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
    mut w = __mem_load(nd + GN_ARGS)
    if head == 0 {
        mut head = w
    } else {
        put_b(last, w)
    }
    mut c = emit_call(gp_fn_name(name), head)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
    mut cv = str_join("graph.c", int_text(i))
    mut mv = str_join("graph.m", int_text(i))
    mut xv = str_join("graph.x", int_text(i))
    mut r = gp_stmt(emit_let(xv, TY_I64, emit_int(0)))
    if __mem_load(nd + GN_COPIES) == 0 {
        mut r = gp_stmt(emit_call("graph_enter", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_int(0), emit_int(i)))))
        mut r = gp_stmt(gp_set(xv, c))
        mut r = gp_stmt(emit_call("graph_leave", 0))
    } else {
        mut r = gp_stmt(emit_let(mv, TY_I64, emit_call("graph_uses", gp_args(__mem_load(nd + GN_COPIES), 0, 0))))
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
    mut line = __mem_load(nd + GN_LINE)
    mut host = __mem_load(nd + GN_HOST)
    if host == 0 { mut host = "" }
    mut w = emit_call("graph_node", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_int(1), emit_int(i))))
    mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, w))
    if (__mem_load(nd + GN_FLAGS) & 1) == 1 {
        mut r = gp_stmt(emit_call("graph_group", gp_args(emit_ident(gp_node_var(i)), 0, 0)))
    }
    mut r = nd_write(i)
    mut r = gp_port_calls("graph_in", i, __mem_load(nd + GN_READS))
    mut r = gp_port_calls("graph_out", i, __mem_load(nd + GN_WRITES))
    if __mem_load(nd + GN_EXTRA) > 0 { mut kind = 1 }
    mut fr = __mem_load(nd + GN_NAMES)
    if kind == 0 {
        mut head = emit_stmtlist(emit_ident(name), 0)
        mut last = head
    }
    mut p = __mem_load(nd + GN_WRITES)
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
            put_b(last, w)
        }
        mut last = w
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    // the arguments, as new cells of a list: the list of the node stays
    // as it is, for --emit-graph
    mut p = __mem_load(nd + GN_ARGS)
    while p > 0 {
        mut w = emit_stmtlist(ast_a(p), 0)
        if head == 0 {
            mut head = w
        } else {
            put_b(last, w)
        }
        mut last = w
        mut p = ast_b(p)
    }
    mut tv = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)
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
        put_b(last, w)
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
    mut w = __mem_load(nd + GN_COPIES)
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
        if (__mem_load(nd + GN_FLAGS) & 2) == 2 {
            mut r = gp_write_spawn(i)
        }
        if __mem_load(nd + GN_GRAPH) != 0 {
            mut r = gp_write_use(i)
        }
        if gp_fuse_first(i) == 1 {
            // a run of functions, map and filter as one node
            mut r = gp_write_chain(i)
        } else if gp_fuse_prev(i) >= 0 {
            // inside a run: gp_write_chain wrote it
            mut r = 0
        } else if __mem_load(nd + GN_GRAPH) == 0 && (__mem_load(nd + GN_FLAGS) & 2) == 0 {
            mut host = __mem_load(nd + GN_HOST)
            if host == 0 { mut host = "" }
            mut copies = __mem_load(nd + GN_COPIES)
            if copies == 0 { mut copies = emit_int(1) }
            mut f = emit_call("graph_node", emit_stmtlist(emit_str(__mem_load(nd)), gp_args(emit_str(host), copies, emit_int(i))))
            mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, f))
            if (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 {
                mut r = gp_stmt(emit_call("graph_group", gp_args(emit_ident(gp_node_var(i)), 0, 0)))
            }
            // what its host must have (=== Hosts that a node needs ===)
            mut r = nd_write(i)
            if __mem_load(g_gp_nopt + i * 64) != 0 { mut r = gp_write_order(i) }
            if __mem_load(g_gp_nopt + i * 64 + 16) > FAIL_STOP { mut r = gp_write_policy(i) }
            if __mem_load(g_gp_nopt + i * 64 + 48) == 1 { mut r = gp_write_state(i) }
            mut r = gp_port_calls("graph_in", i, __mem_load(nd + GN_READS))
            mut r = gp_port_calls("graph_out", i, __mem_load(nd + GN_WRITES))
            if (__mem_load(nd + GN_FLAGS) & NODE_MEMO) != 0 { mut r = mm_write(i) }
            mut f = gp_function(__mem_load(nd))
            if __mem_load(nd + GN_PART) == 0 {
                mut w = 0
                if ast_kind(f) == ND_CORO { mut w = 1 }
                // a coroutine that keeps nothing from one value to the next,
                // and a function at the end of a chain, for checkpoints
                if w == 1 && __mem_load(g_gp_nopt + i * 64 + 48) != 1 {
                    mut ty = gp_keeps(f)
                    if ty >= 0 { mut r = gp_write_keeps(i, ty) }
                }
                if w == 0 && __mem_load(nd + GN_WRITES) == 0 { mut r = gp_write_keeps(i, 0) }
                if w == 0 && __mem_load(nd + GN_WRITES) != 0 {
                    // a function that gives a value is map(F)
                    mut f = gp_fn_closure(i)
                } else {
                    mut ty = 0
                    if w == 0 {
                        // a function at the end of a chain: what it takes,
                        // and what it gives, which nobody wants
                        mut ty = code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE))
                        mut ty = ty + code_is_wide(gp_type_1(ast_b(f)))
                    }
                    if ty > 0 {
                        mut f = gp_wide_closure(i, PART_EACH, __mem_load(nd), 0, 0, __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE), TY_I64)
                    } else if w == 1 && __mem_load(nd + GN_EXTRA) > 0 {
                        mut f = gp_yield_closure(i)
                    } else {
                        mut f = gp_closure(nd, __mem_load(nd), w)
                    }
                }
            } else if __mem_load(nd + GN_PART) == PART_PROGRAM_ROUTE {
                // a route keeps nothing from one value to the next
                mut r = gp_write_keeps(i, 0)
                mut w = 0
                if gp_port_count(__mem_load(nd + GN_WRITES)) != 1 { mut w = 1 }
                mut f = gp_closure(nd, gp_route_coro(__mem_load(nd + GN_EXTRA), w), 1)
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
        mut par = ast_a(p)
        mut ty = ast_a(par)
        if ty == 0 { mut ty = TY_I64 }
        if gp_is_edge(ty) == 1 { mut ty = TY_I64 }
        mut w = emit_stmtlist(emit_param(ast_val(par), ty), 0)
        if params == 0 {
            mut params = w
        } else {
            put_b(last, w)
        }
        mut last = w
        mut p = ast_b(p)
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
// each with one copy on the host of the graph, no options (memo is one), words on its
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
    mut k = __mem_load(nd + GN_PART)
    if g_gp_nofuse == 0 && __mem_load(nd + GN_HOST) == 0 && __mem_load(nd + GN_FLAGS) == 0 && __mem_load(nd + GN_GRAPH) == 0 {
        if gp_port_count(__mem_load(nd + GN_READS)) == 1 && gp_port_count(__mem_load(nd + GN_WRITES)) == 1 {
            mut r = 1
        }
    }
    mut c = __mem_load(nd + GN_COPIES)
    if r == 1 && c != 0 {
        mut r = 0
        if ast_kind(c) == ND_INT && ast_val(c) == 1 { mut r = 1 }
    }
    if r == 1 {
        mut a = 0
        while a < 56 {
            if __mem_load(g_gp_nopt + i * 64 + a) != 0 { mut r = 0 }
            mut a = a + 8
        }
    }
    if r == 1 {
        if code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE)) > 0 { mut r = 0 }
        if code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE)) > 0 { mut r = 0 }
        if __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE) == TY_MSG { mut r = 0 }
        if __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE) == TY_MSG { mut r = 0 }
    }
    if r == 1 {
        if k == 0 {
            mut f = gp_function(__mem_load(nd))
            mut r = 0
            if f != 0 {
                if ast_kind(f) != ND_CORO && __mem_load(nd + GN_ARGS) == 0 { mut r = 1 }
            }
        } else if k == PART_MAP || k == PART_FILTER {
            mut r = 0
            if __mem_load(nd + GN_ARGS) != 0 {
                mut a = ast_a(__mem_load(nd + GN_ARGS))
                if ast_kind(a) == ND_CLOSURE || gp_named_fn(a) != 0 { mut r = 1 }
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
    mut r = -1
    if gp_fusable(i) == 1 {
        mut e = gp_first_edge(g_gp_node + i * 96, 1)
        mut ed = g_gp_edge + e * 48
        if __mem_load(ed + GE_WRITERS) == 1 && __mem_load(ed + GE_READERS) == 1 && __mem_load(ed + GE_SIZE) != 0 {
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
        __mem_store(g_gp_fplan + i * 16, -1)
        __mem_store(g_gp_fplan + i * 16 + 8, -1)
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
        if __mem_load(nd + GN_PART) == 0 {
            mut f = emit_ident(__mem_load(nd))
            mut c = emit_stmtlist(emit_ident(cv), gp_args(emit_int(k), emit_int(PART_MAP), f))
        } else {
            mut f = ast_a(__mem_load(nd + GN_ARGS))
            mut c = emit_stmtlist(emit_ident(cv), gp_args(emit_int(k), emit_int(__mem_load(nd + GN_PART)), f))
        }
        mut c = emit_call("graph_chain_put", c)
        __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
        // what a closure of map or filter gives is checked (gp_ck_part)
        if __mem_load(nd + GN_PART) != 0 && ast_kind(f) == ND_CLOSURE {
            mut q = gp_pck_add(c, f, __mem_load(nd + GN_PART), __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + GE_TYPE), __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + GE_TYPE), __mem_load(nd + GN_LINE))
        }
        mut r = gp_stmt(c)
        mut k = k + 1
        mut j = __mem_load(g_gp_fplan + j * 16)
    }
    mut nd = g_gp_node + i * 96
    mut f = emit_call("graph_node", emit_stmtlist(emit_str(name), gp_args(emit_str(""), emit_int(1), emit_int(i))))
    mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, f))
    // what the nodes of the run need (=== Hosts that a node needs ===)
    mut q = nd_write(i)
    mut j = __mem_load(g_gp_fplan + i * 16)
    while j >= 0 {
        mut f = nd_write_also(j, q, g_nd_wlast)
        mut j = __mem_load(g_gp_fplan + j * 16)
    }
    mut r = gp_stmt(emit_call("graph_in", gp_args(emit_ident(gp_node_var(i)), emit_ident(gp_edge_var(gp_first_edge(nd, 0))), 0)))
    mut r = gp_stmt(emit_call("graph_out", gp_args(emit_ident(gp_node_var(i)), emit_ident(gp_edge_var(gp_first_edge(g_gp_node + last * 96, 1))), 0)))
    mut c = emit_stmtlist(emit_int(PART_CHAIN), gp_args(emit_ident(gp_node_var(i)), emit_ident(cv), emit_int(n)))
    put_b(ast_b(ast_b(ast_b(c))), gp_args(emit_int(0), emit_int(0), 0))
    mut c = emit_call("graph_part3", c)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
    mut fr = gp_free_add(__mem_load(nd + GN_NAMES), gp_node_var(i))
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
        mut f = ast_a(__mem_load(o + 8))
        mut t = __mem_load(g_gp_edge + gp_first_edge(g_gp_node + i * 96, 0) * 48 + GE_TYPE)
        if code_is_wide(t) > 0 {
            mut v = gp_fn_text(f, str_join("graph__by", int_text(i)))
            if gp_named_fn(f) == 0 {
                mut r = gp_stmt(emit_let(str_join("graph.by", int_text(i)), 0, f))
            }
            mut tx = str_join(str_join("|graph__p| ", v), "(*graph__p)")
            mut n0 = g_ast_count
            mut f = gp_text(tx, __mem_load(g_gp_node + i * 96 + GN_LINE))
            mut c = gp_ty_put(n0, "graph.p", gp_ptr_type(t))
        }
    }
    mut c = emit_call("graph_order", gp_args(emit_ident(gp_node_var(i)), emit_int(__mem_load(o)), f))
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + GN_LINE))
    mut r = gp_stmt(c)
    // what a closure F gives is checked: a whole number (gp_ck_part)
    if __mem_load(o) == ORDER_BY {
        mut f = ast_a(__mem_load(o + 8))
        if ast_kind(f) == ND_CLOSURE { mut r = gp_pck_add(c, f, -1, t, 0, __mem_load(g_gp_node + i * 96 + GN_LINE)) }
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
    mut e = emit_int(-1)
    if __mem_load(o + 16) == FAIL_RESTART {
        mut k = __mem_load(o + 24)
        mut ms = __mem_load(o + 32)
    }
    if __mem_load(o + 16) == FAIL_EDGE { mut e = emit_ident(gp_edge_var(__mem_load(o + 40))) }
    mut c = emit_stmtlist(emit_ident(gp_node_var(i)), emit_stmtlist(emit_int(__mem_load(o + 16)), gp_args(k, ms, e)))
    mut c = emit_call("graph_policy", c)
    __mem_store(g_ast_line + c * 8, __mem_load(g_gp_node + i * 96 + GN_LINE))
    mut r = gp_stmt(c)
}

// A graph whose parameters are all values (none is an edge) is also a
// function of that name, which runs it and gives what graph_run gives
// when the graph has ended:
//   fn NAME(PARAMETERS) (graph.r: i64) {
//       graph_begin(NAME, 0, 0)
//       graph_store_begin()      in a program whose graphs use the store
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
        mut par = ast_a(p)
        mut ty = ast_a(par)
        if ty == 0 { mut ty = TY_I64 }
        if gp_is_edge(ty) == 1 { mut ok = 0 }
        mut w = emit_stmtlist(emit_param(ast_val(par), ty), 0)
        if params == 0 {
            mut params = w
        } else {
            put_b(last, w)
        }
        mut last = w
        mut w = emit_stmtlist(emit_ident(ast_val(par)), 0)
        if args == 0 {
            mut args = w
        } else {
            put_b(alast, w)
        }
        mut alast = w
        mut p = ast_b(p)
    }
    if ok == 1 {
        mut body = emit_stmtlist(gp_set("graph.r", emit_call("graph_run", 0)), 0)
        mut body = emit_stmtlist(gp_set("graph.r", emit_call(gp_fn_name(g_gp_name), args)), body)
        // the folder of the store, before the threads of the graph start
        // (=== Memo ===)
        if g_gp_store == 1 { mut body = emit_stmtlist(emit_call("graph_store_begin", 0), body) }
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
        if __byte_load(name, i) != __byte_load(pre, i) { mut r = -1 }
        mut i = i + 1
    }
    if r == 0 {
        mut c = __byte_load(name, i)
        if c < '0' || c > '9' { mut r = -1 }
        while c >= '0' && c <= '9' {
            mut r = r * 10 + c - 48
            mut i = i + 1
            mut c = __byte_load(name, i)
        }
        if c != 0 { mut r = -1 }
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
            if g_gp_store == 1 { mut body = emit_stmtlist(emit_call("graph_store_begin", 0), body) }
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
