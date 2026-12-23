// alang self-hosting compiler (selfhost/parser.al): methods, the functions
// of impl blocks.  One of the files that parser.al takes in with import;
// its header says how they go together.

// === Methods ===
//
// impl T { fn f(self, a: i64) ... } holds functions of the struct or the
// enum T (SYNTAX.md, "Methods").  Each is a function of the program named
// T.f, a name that no program can write, so it meets no other function;
// one whose first parameter is self is a method.  self without a type is
// a T, and the name Self is T in the block.  In impl<A, B> Pair<A, B> {
// ... } the type parameters of the block come before those of each
// function in it (type_params), so each is generic, and its copies are
// read with the block's type for their types (gn_fn_copy).
//
// x.f(a) is the node ND_METHOD.  The pass "Names and types" (ck_method)
// finds T.f for the type T of x, or for the type that x is the address
// of, gives it x, &x when self is an address and x a place in memory, or
// *x when self is a value and x an address, and makes the node a call of
// T.f, which it checks as any other call.  T::f(a) is a call of T.f that
// the parser writes.  Every call goes to one function that the compiler
// knows: there are no traits and no dynamic dispatch.

// The impl blocks: the name of the type (its hash), the token where the
// type stands after impl<...>, the line, the type that the block names,
// and its type parameters (an address of np hashes) with their
// constraints.
let g_im_n: i64 = 0
let g_im_cap: i64 = 0
let g_im_h: i64 = 0
let g_im_tok: i64 = 0
let g_im_line: i64 = 0
let g_im_ty: i64 = 0
let g_im_np: i64 = 0
let g_im_tp: i64 = 0
let g_im_cons: i64 = 0
let g_im_byfn: i64 = 0      // by syntax node of a function: its block + 1
// While a function of an impl block is read: 1, the number of the block,
// and the type that self and Self stand for (in a copy, that of the copy).
let g_impl_on: i64 = 0
let g_impl_cur: i64 = 0
let g_impl_ty: i64 = 0

// A new impl block of the type named h, whose type t starts at the token
// tok, with the type parameters in g_tp.  Returns its number.
fn im_add(h: i64, tok: i64, line: i64, t: i64) (r: i64)
{
    let tp: i64 = 0
    let cons: i64 = 0
    let i: i64 = 0
    if g_im_n >= g_im_cap {
        if g_im_cap == 0 {
            mut g_im_cap = 16
            mut g_im_h = malloc(128)
            mut g_im_tok = malloc(128)
            mut g_im_line = malloc(128)
            mut g_im_ty = malloc(128)
            mut g_im_np = malloc(128)
            mut g_im_tp = malloc(128)
            mut g_im_cons = malloc(128)
            mut g_im_byfn = eg_mnew()
        } else {
            mut g_im_h = grow_table(g_im_h, g_im_cap * 8)
            mut g_im_tok = grow_table(g_im_tok, g_im_cap * 8)
            mut g_im_line = grow_table(g_im_line, g_im_cap * 8)
            mut g_im_ty = grow_table(g_im_ty, g_im_cap * 8)
            mut g_im_np = grow_table(g_im_np, g_im_cap * 8)
            mut g_im_tp = grow_table(g_im_tp, g_im_cap * 8)
            mut g_im_cons = grow_table(g_im_cons, g_im_cap * 8)
            mut g_im_cap = g_im_cap * 2
        }
    }
    mut tp = malloc(g_tp_n * 8 + 8)
    mut cons = malloc(g_tp_n * 8 + 8)
    while i < g_tp_n {
        __mem_store(tp + i * 8, __mem_load(g_tp + i * 8))
        __mem_store(cons + i * 8, __mem_load(g_tp_cons + i * 8))
        mut i = i + 1
    }
    mut r = g_im_n
    __mem_store(g_im_h + r * 8, h)
    __mem_store(g_im_tok + r * 8, tok)
    __mem_store(g_im_line + r * 8, line)
    __mem_store(g_im_ty + r * 8, t)
    __mem_store(g_im_np + r * 8, g_tp_n)
    __mem_store(g_im_tp + r * 8, tp)
    __mem_store(g_im_cons + r * 8, cons)
    mut g_im_n = g_im_n + 1
}

// impl [<A, B>] NAME [<A, B>] { fn ... }: 1 when the tokens are one.
// impl is no word of the language: only the name impl followed by a name
// or a < at the top of a file begins a block.
fn parse_impl() (r: i64)
{
    let h: i64 = 0
    let line: i64 = 0
    let tok: i64 = 0
    let t: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    let depth: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT && my_str_eq(cur_val(), "impl") == 1 {
        if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_IDENT || tok_is_op(g_tok_idx + 1, '<') == 1 {
            mut r = 1
            mut line = cur_line()
            mut e = advance()
            if g_prelude_on == 2 {
                // the prelude after its enums clashed: its impl blocks
                // are left out with its functions (prelude_skip_enum)
                while is_op('{') == 0 && cur_type() != TK_EOF {
                    mut e = advance()
                }
                mut depth = 0
                while cur_type() != TK_EOF && depth >= 0 {
                    if is_op('{') == 1 { mut depth = depth + 1 }
                    if is_op('}') == 1 {
                        mut depth = depth - 1
                        if depth == 0 { mut depth = -1 }
                    }
                    mut e = advance()
                }
            } else {
                mut e = type_params()
                mut tok = g_tok_idx
                if cur_type() == TK_IDENT {
                    mut h = str_hash(cur_val())
                    mut t = parse_type_ext()
                } else {
                    mut e = unexpected("expected the name of a struct or an enum after impl")
                }
                mut i = im_add(h, tok, line, t)
                mut e = expect_op('{', "expected { after the type of an impl block")
                while is_op('}') == 0 && cur_type() != TK_EOF {
                    if is_kw(KW_FN) == 1 {
                        mut g_impl_on = 1
                        mut g_impl_cur = i
                        mut g_impl_ty = t
                        mut e = parse_fn()
                        mut g_impl_on = 0
                    } else {
                        // on to the next fn of the block, or its end
                        mut e = unexpected("an impl block holds functions: expected fn or }")
                        mut depth = 0
                        while cur_type() != TK_EOF && (depth > 0 || is_kw(KW_FN) + is_op('}') == 0) {
                            if is_op('{') == 1 { mut depth = depth + 1 }
                            if is_op('}') == 1 { mut depth = depth - 1 }
                            mut e = advance()
                        }
                    }
                }
                mut e = expect_op('}', "expected } at the end of the impl block")
                mut g_tp_n = 0
            }
        }
    }
}

// The name Self in an impl block (Self { ... }, Self::f): the name of its
// type.  Any other name as it is.
fn im_self_name(name: i64) (r: i64)
{
    mut r = name
    if g_impl_on == 1 && my_str_eq(name, "Self") == 1 { mut r = __mem_load(g_im_h + g_impl_cur * 8) }
}

// The first parameter self, of the type t, of a function of an impl
// block: a value of the block's type or its address, else an error.
fn im_self_type(t: i64) (r: i64)
{
    mut r = 0
    if t != g_impl_ty && (ty_kind(t) != TYK_PTR || ty_of(t) != g_impl_ty) && g_impl_ty != 0 && t != 0 {
        mut r = error_at(cur_line(), "self is a value of the type of the impl block or its address: self, self: Self or self: *Self, and this is", ty_name(t))
    }
}

// The type parameters of the impl block i, which come before those of a
// function in it: into g_tp.  Returns their number.
fn im_type_params(i: i64) (r: i64)
{
    let tp: i64 = 0
    let cons: i64 = 0
    mut tp = __mem_load(g_im_tp + i * 8)
    mut cons = __mem_load(g_im_cons + i * 8)
    mut r = 0
    while r < __mem_load(g_im_np + i * 8) {
        __mem_store(g_tp + r * 8, __mem_load(tp + r * 8))
        __mem_store(g_tp_cons + r * 8, __mem_load(cons + r * 8))
        mut r = r + 1
    }
}

// The function node f, which parse_fn has just made, belongs to the
// block that is being read.
fn im_note_fn(f: i64) (r: i64)
{
    mut r = 0
    if g_impl_on == 1 && g_gx_on == 0 && f > 0 { mut r = eg_mput(g_im_byfn, f, g_impl_cur + 1) }
}

// The impl block of the function node f, -1 when it is in none.
fn im_of_fn(f: i64) (r: i64)
{
    mut r = -1
    if g_im_n > 0 && f > 0 {
        mut r = eg_mget(g_im_byfn, f)
        if r > 0 { mut r = r - 1 } else { mut r = -1 }
    }
}

// While the copy of the generic function f is read: when f is in an impl
// block, the block's type for the types of the copy, which self and Self
// stand for.  The parser is at the start of the copy's text afterwards.
fn im_copy_begin(f: i64, tok: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut g_impl_on = 0
    mut i = im_of_fn(f)
    if i >= 0 {
        mut g_impl_on = 1
        mut g_impl_cur = i
        mut g_tok_idx = __mem_load(g_im_tok + i * 8)
        mut g_impl_ty = parse_type_ext()
    }
    mut g_tok_idx = tok
}

// The name of the struct or the enum t, or of the generic one that t is a
// copy of (Vec of Vec<i64>): the T of its functions T.f.  0 for any other
// type.
fn im_type_name(t: i64) (r: string)
{
    let k: i64 = 0
    let s: string = 0
    let i: i64 = 0
    mut r = 0
    mut k = ty_kind(t)
    if k == TYK_STRUCT || k == TYK_ENUM || k == TYK_APP {
        mut s = ty_name(t)
        while __byte_load(s, i) != 0 && __byte_load(s, i) != '<' {
            mut i = i + 1
        }
        if __byte_load(s, i) == '<' {
            mut r = str_dup_n(s, i)
        } else {
            mut r = s
        }
    }
}

// The first n bytes of s, as a new string.
fn str_dup_n(s: string, n: i64) (r: string)
{
    let p: i64 = 0
    let i: i64 = 0
    mut p = malloc(n + 1)
    while i < n {
        __byte_store(p, i, __byte_load(s, i))
        mut i = i + 1
    }
    __byte_store(p, n, 0)
    mut r = p
}

// The call of T.f, written T::f(...), when no impl block of T has f and T
// is a struct or an enum: the message.  1 then, else 0.
fn im_unknown(name: string, line: i64) (r: i64)
{
    let i: i64 = 0
    let dot: i64 = -1
    let t: string = 0
    let s: string = 0
    mut r = 0
    while __byte_load(name, i) != 0 {
        if __byte_load(name, i) == '.' && dot < 0 { mut dot = i }
        mut i = i + 1
    }
    if dot > 0 {
        mut t = str_dup_n(name, dot)
        if ty_decl(str_hash(t)) != 0 || gt_gen_named(str_hash(t)) >= 0 {
            mut r = 1
            mut s = str_join(str_join(str_join(str_join("the type ", t), " has no function "), name + dot + 1), " in an impl block (impl ")
            mut s = str_join(str_join(str_join(str_join(s, t), " { fn "), name + dot + 1), "(...) ... })")
            mut i = error_at(line, s, 0)
        }
    }
}

// The impl blocks, once the names of the types are known: the type of each
// is a struct or an enum of the program, and the block of a generic one
// has its type parameters, in their order (impl<T> Vec<T>).
fn im_check() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let h: i64 = 0
    let g: i64 = 0
    let t: i64 = 0
    let np: i64 = 0
    let ap: i64 = 0
    let a: i64 = 0
    let ok: i64 = 0
    let line: i64 = 0
    let e: i64 = 0
    mut r = 0
    while i < g_im_n {
        mut h = __mem_load(g_im_h + i * 8)
        mut t = __mem_load(g_im_ty + i * 8)
        mut np = __mem_load(g_im_np + i * 8)
        mut line = __mem_load(g_im_line + i * 8)
        mut g = gt_gen_named(h)
        if h == 0 {
            mut e = 0
        } else if g >= 0 {
            // impl<A, B> Pair<A, B>
            mut ok = 0
            mut ap = gt_app_of(t)
            if ap >= 0 && np > 0 && __mem_load(g_ap_np + ap * 8) == np {
                mut ok = 1
                mut a = __mem_load(g_ap_args + ap * 8)
                mut j = 0
                while j < np {
                    if ty_kind(__mem_load(a + j * 8)) != TYK_PARAM || ty_of(__mem_load(a + j * 8)) != __mem_load(__mem_load(g_im_tp + i * 8) + j * 8) { mut ok = 0 }
                    mut j = j + 1
                }
            }
            if ok == 0 {
                mut e = error_at(line, "the impl block of a generic struct or enum has its type parameters, and the type names them in their order: impl<T> NAME<T> { ... }", h)
            }
        } else if np > 0 {
            if ty_decl(h) != 0 {
                mut e = error_at(line, "this struct or enum has no type parameters, so its impl block has none", h)
            }
        } else if ty_kind(t) != TYK_STRUCT && ty_kind(t) != TYK_ENUM && ty_kind(t) != TYK_NAME && ty_decl(h) == 0 {
            mut e = error_at(line, "an impl block holds the functions of a struct or an enum of the program, and this is", ty_name(t))
        }
        mut i = i + 1
    }
}

// x.f(ARGS), the node nd (ND_METHOD): the call of the function T.f of an
// impl block of the type T of x, or of the type that x is the address of,
// with x first, or &x when f takes self as an address (self: *T) and x is
// a place in memory, or *x when f takes a T and x is its address.  The
// node becomes that call (ND_CALL) for ck_expr_of to check.  0, or 1 after
// an error.
fn ck_method(nd: i64) (r: i64)
{
    let recv: i64 = 0
    let t: i64 = 0
    let base: i64 = 0
    let ptr: i64 = 0
    let tname: string = 0
    let fname: string = 0
    let f: i64 = 0
    let p: i64 = 0
    let pt: i64 = 0
    let line: i64 = 0
    let e: i64 = 0
    let s: string = 0
    let w: i64 = 0
    mut r = 0
    mut line = ast_line(nd)
    mut recv = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, recv)
    mut t = ty_at(recv)
    mut base = t
    if ty_kind(t) == TYK_PTR {
        mut base = ty_of(t)
        mut ptr = 1
    }
    mut tname = im_type_name(base)
    if tname == 0 {
        mut r = 1
        if ty_is_any(t) == 0 {
            mut s = str_join(str_join("x.", ast_field(nd, g_ast_val)), "(...) calls a function of the impl block of the type of x, a struct or an enum, and this is")
            mut e = error_at(line, s, ty_name(t))
        }
    } else {
        mut fname = str_join(str_join(tname, "."), ast_field(nd, g_ast_val))
        mut f = eg_mget(g_ck_fns, str_hash(fname))
        if f <= 0 {
            mut r = 1
            mut s = str_join(str_join(str_join(str_join("the type ", tname), " has no function "), ast_field(nd, g_ast_val)), " in an impl block (impl ")
            mut s = str_join(str_join(str_join(str_join(s, tname), " { fn "), ast_field(nd, g_ast_val)), "(self, ...) ... })")
            mut e = error_at(line, s, 0)
        } else {
            mut p = ast_field(f, g_ast_a)
            if p == 0 {
                mut r = 1
            } else if my_str_eq(extract_name(p), "self") == 0 {
                mut r = 1
            }
            if r == 1 {
                mut s = str_join(str_join(str_join(str_join(tname, "::"), ast_field(nd, g_ast_val)), " takes no self, so it is called as "), tname)
                mut s = str_join(str_join(str_join(s, "::"), ast_field(nd, g_ast_val)), "(...)")
                mut e = error_at(line, s, 0)
            } else {
                mut pt = extract_type(p)
                if ty_kind(pt) == TYK_PTR && ptr == 0 {
                    if ck_in_memory(recv) == 1 {
                        mut recv = ck_value(emit_node(ND_ADDR, 0, recv, 0, 0))
                    } else {
                        mut r = 1
                        mut s = str_join(str_join(str_join(str_join(fname, " takes self as an address, and this "), tname), " is a value with no address: call it on the address that make gave ("), "let p = make(T)), or on a field or an element behind an address")
                        mut e = error_at(line, s, 0)
                    }
                } else if ty_kind(pt) != TYK_PTR && ptr == 1 {
                    mut recv = ck_value(emit_node(ND_DEREF, 0, recv, 0, 0))
                }
                if r == 0 {
                    // the call T.f(x, ARGS)
                    mut w = emit_stmtlist(recv, ast_field(nd, g_ast_b))
                    __mem_store(g_ast_kind + nd * 8, ND_CALL)
                    mut e = put_name(nd, fname)
                    mut e = put_a(nd, w)
                    mut e = put_b(nd, 0)
                }
            }
        }
    }
}
